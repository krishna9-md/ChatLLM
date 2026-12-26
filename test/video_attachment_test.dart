import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/core/constants/constants.dart';
import 'package:chat_llm/core/services/document_service.dart';
import 'package:chat_llm/core/services/video_processor_service.dart';
import 'package:chat_llm/core/services/workspace_service.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';
import 'package:chat_llm/features/providers/adapters/anthropic_adapter.dart';
import 'package:chat_llm/features/providers/adapters/openai_adapter.dart';

void main() {
  group('Hybrid Video Attachment & Analysis Tests', () {
    test('formatDuration and inferMimeType produce accurate outputs', () {
      expect(VideoProcessorService.formatDuration(0), '00:00');
      expect(VideoProcessorService.formatDuration(18400), '00:18');
      expect(VideoProcessorService.formatDuration(65000), '01:05');
      expect(VideoProcessorService.formatDuration(3661000), '01:01:01');

      expect(VideoProcessorService.inferMimeType('clip.mp4'), 'video/mp4');
      expect(VideoProcessorService.inferMimeType('clip.mov'), 'video/quicktime');
      expect(VideoProcessorService.inferMimeType('clip.webm'), 'video/webm');
      expect(VideoProcessorService.inferMimeType('clip.mkv'), 'video/x-matroska');
    });

    test('isNativeVideoCapableModel routes video-native vs vision-only models accurately', () {
      // Anthropic Messages API does not accept video_url
      expect(VideoProcessorService.isNativeVideoCapableModel(ProviderType.anthropic, 'claude-3-7-sonnet'), isFalse);
      expect(VideoProcessorService.isNativeVideoCapableModel(ProviderType.anthropic, 'gemini-2.5-pro'), isFalse);

      // Gemini & Qwen-VL on OpenAI/Custom gateways support native video
      expect(VideoProcessorService.isNativeVideoCapableModel(ProviderType.customGateway, 'gemini-2.5-pro'), isTrue);
      expect(VideoProcessorService.isNativeVideoCapableModel(ProviderType.customGateway, 'google/gemini-2.0-flash'), isTrue);
      expect(VideoProcessorService.isNativeVideoCapableModel(ProviderType.customGateway, 'qwen/qwen2.5-vl-72b-instruct'), isTrue);

      // Image-only / text models route to Smart Keyframes
      expect(VideoProcessorService.isNativeVideoCapableModel(ProviderType.openAI, 'gpt-4o'), isFalse);
      expect(VideoProcessorService.isNativeVideoCapableModel(ProviderType.openAI, 'o3'), isFalse);
      expect(VideoProcessorService.isNativeVideoCapableModel(ProviderType.customGateway, 'deepseek/deepseek-r1'), isFalse);
    });

    test('isMediaRejectionError detects gateway rejection signals accurately', () {
      expect(VideoProcessorService.isMediaRejectionError(Exception('DioException: status code of 413')), isTrue);
      expect(VideoProcessorService.isMediaRejectionError(Exception('status code of 400: unsupported video_url')), isTrue);
      expect(VideoProcessorService.isMediaRejectionError(Exception('Provider Error: video is not supported by this model')), isTrue);
      expect(VideoProcessorService.isMediaRejectionError(Exception('Payload too large for inline media')), isTrue);

      expect(VideoProcessorService.isMediaRejectionError(Exception('Authentication Error (401): invalid api key')), isFalse);
      expect(VideoProcessorService.isMediaRejectionError(Exception('Connection timeout')), isFalse);
    });

    test('DocumentService formats rich video metadata XML and VideoProcessorService parses it back', () {
      final info = StagedVideoInfo(
        videoId: 'vid_1001',
        originalPath: '/tmp/motor.mp4',
        fileName: 'motor.mp4',
        sizeBytes: 4200000,
        durationMs: 18400,
        width: 1280,
        height: 720,
        hasAudio: true,
        mimeType: 'video/mp4',
        cacheDirPath: '/tmp/.video_cache/vid_1001',
        keyframes: const [
          VideoKeyframe(path: '/tmp/frame_00.jpg', timestampMs: 0),
          VideoKeyframe(path: '/tmp/frame_01.jpg', timestampMs: 6000),
          VideoKeyframe(path: '/tmp/frame_02.jpg', timestampMs: 12000),
          VideoKeyframe(path: '/tmp/frame_03.jpg', timestampMs: 17600),
        ],
        analysisModeLabel: 'native',
      );

      final doc = StagedDocument(
        path: '/workspaces/sess1/motor.mp4',
        name: 'motor.mp4',
        sizeBytes: 4200000,
        fileType: DocumentType.video,
        extractedText: '[ATTACHED VIDEO: motor.mp4]',
        videoInfo: info,
      );

      final formatted = DocumentService.formatAttachmentPayload([doc]);
      expect(formatted, contains('type="video"'));
      expect(formatted, contains('videoId="vid_1001"'));
      expect(formatted, contains('durationMs="18400"'));
      expect(formatted, contains('width="1280"'));
      expect(formatted, contains('height="720"'));
      expect(formatted, contains('hasAudio="true"'));
      expect(formatted, contains('mode="native"'));

      final parsed = VideoProcessorService.extractVideoMetaFromContent('$formatted\n\nCek suara mesinnya');
      expect(parsed.length, 1);
      final meta = parsed.first;
      expect(meta.fileName, 'motor.mp4');
      expect(meta.videoId, 'vid_1001');
      expect(meta.durationMs, 18400);
      expect(meta.width, 1280);
      expect(meta.height, 720);
      expect(meta.hasAudio, isTrue);
      expect(meta.mimeType, 'video/mp4');
      expect(meta.frameCount, 4);
      expect(meta.timestampsMs, [0, 6000, 12000, 17600]);
      expect(meta.mode, 'native');
    });

    test('WorkspaceService copies binary video, hides .video_cache, preserves across fork, and resolves Hybrid Auto/Fallback', () async {
      final tempRoot = await Directory.systemTemp.createTemp('chatllm_vid_ws_');
      try {
        final ws = WorkspaceService(baseDir: tempRoot);
        const srcSession = 'session_alpha';
        const forkedSession = 'session_fork';

        // Create fake source video outside workspace
        final externalVideo = File('${tempRoot.path}/demo_clip.mp4');
        final fakeMp4Bytes = List<int>.generate(256, (i) => i % 255);
        await externalVideo.writeAsBytes(fakeMp4Bytes);

        // Copy physically into workspace
        final copied = await ws.copyFileToWorkspace(srcSession, externalVideo, 'demo_clip.mp4');
        expect(await copied.exists(), isTrue);
        expect(await copied.readAsBytes(), equals(fakeMp4Bytes));

        // Populate .video_cache with thumbnail and keyframes
        final cacheDir = await ws.getVideoCacheDir(srcSession, 'vid_42');
        await File('${cacheDir.path}/thumbnail.jpg').writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0]);
        await File('${cacheDir.path}/frame_00.jpg').writeAsBytes([0x01, 0x02, 0x03]);
        await File('${cacheDir.path}/frame_01.jpg').writeAsBytes([0x04, 0x05, 0x06]);

        // listFiles should only see top-level demo_clip.mp4, NOT .video_cache contents
        final files = await ws.listFiles(srcSession);
        expect(files.length, 1);
        expect(files.first.name, 'demo_clip.mp4');
        expect(files.first.isBinary, isTrue);

        // Fork workspace recursively
        await ws.copyWorkspace(srcSession, forkedSession);
        final forkedFiles = await ws.listFiles(forkedSession);
        expect(forkedFiles.length, 1);
        expect(forkedFiles.first.name, 'demo_clip.mp4');

        final forkedCacheDir = await ws.getVideoCacheDir(forkedSession, 'vid_42');
        expect(await File('${forkedCacheDir.path}/frame_00.jpg').exists(), isTrue);
        expect(await File('${forkedCacheDir.path}/frame_01.jpg').exists(), isTrue);

        // Message still contains old path, but resolution must find file inside forkedSession!
        final msg = ChatMessage(
          id: 'm1',
          sessionId: forkedSession,
          role: MessageRole.user,
          content: '<attachment filename="demo_clip.mp4" path="${copied.path}" size="256 B" type="video" '
              'videoId="vid_42" durationMs="5000" width="640" height="480" hasAudio="true" '
              'mimeType="video/mp4" frames="2" timestamps="0,2500" mode="native">\n'
              '[ATTACHED VIDEO]\n</attachment>\n\nJelaskan video ini',
        );

        // 1. Auto mode with Gemini -> Native MP4 passthrough
        final nativeRes = await VideoProcessorService.resolveHistoryVideos(
          history: [msg],
          sessionId: forkedSession,
          providerType: ProviderType.customGateway,
          model: 'gemini-2.5-flash',
          mode: VideoAnalysisMode.auto,
          maxFrames: 8,
          workspaceService: ws,
        );
        expect(nativeRes.hasNativeVideo, isTrue);
        expect(nativeRes.history.first.transientVideoMedia?.length, 1);
        final nativeMedia = nativeRes.history.first.transientVideoMedia!.first;
        expect(nativeMedia.sendAsNativeVideo, isTrue);
        expect(nativeMedia.videoBase64, base64Encode(fakeMp4Bytes));

        // 2. Auto-Fallback (forceKeyframesFallback: true) -> switches to Smart Keyframes!
        final fallbackRes = await VideoProcessorService.resolveHistoryVideos(
          history: [msg],
          sessionId: forkedSession,
          providerType: ProviderType.customGateway,
          model: 'gemini-2.5-flash',
          mode: VideoAnalysisMode.auto,
          maxFrames: 8,
          forceKeyframesFallback: true,
          workspaceService: ws,
        );
        expect(fallbackRes.hasNativeVideo, isFalse);
        final kfMedia = fallbackRes.history.first.transientVideoMedia!.first;
        expect(kfMedia.sendAsNativeVideo, isFalse);
        expect(kfMedia.keyframeImagesBase64.length, 2);
        expect(kfMedia.keyframeImagesBase64[0].timestampMs, 0);
        expect(kfMedia.keyframeImagesBase64[1].timestampMs, 2500);
        expect(kfMedia.keyframeImagesBase64[0].base64, base64Encode([0x01, 0x02, 0x03]));

        // 3. Anthropic provider -> always Smart Keyframes even if mode is native
        final claudeRes = await VideoProcessorService.resolveHistoryVideos(
          history: [msg],
          sessionId: forkedSession,
          providerType: ProviderType.anthropic,
          model: 'claude-3-7-sonnet',
          mode: VideoAnalysisMode.native,
          maxFrames: 8,
          workspaceService: ws,
        );
        expect(claudeRes.hasNativeVideo, isFalse);
        expect(claudeRes.history.first.transientVideoMedia!.first.sendAsNativeVideo, isFalse);
        expect(claudeRes.history.first.transientVideoMedia!.first.keyframeImagesBase64.length, 2);
      } finally {
        await tempRoot.delete(recursive: true);
      }
    });

    test('OpenAICompatibleAdapter & AnthropicAdapter serialize video_url and keyframe image blocks properly', () {
      const nativeMedia = ResolvedVideoMedia(
        videoId: 'v1',
        fileName: 'clip.mp4',
        mimeType: 'video/mp4',
        sendAsNativeVideo: true,
        videoBase64: 'AAAA',
      );
      const keyframeMedia = ResolvedVideoMedia(
        videoId: 'v2',
        fileName: 'clip.mp4',
        mimeType: 'video/mp4',
        sendAsNativeVideo: false,
        keyframeImagesBase64: [
          (base64: 'FRAME1', timestampMs: 0),
          (base64: 'FRAME2', timestampMs: 2500),
        ],
      );

      final nativeMsg = ChatMessage(
        id: 'u1',
        role: MessageRole.user,
        content: 'Analyze this',
        transientVideoMedia: const [nativeMedia],
      );
      final openAiNative = OpenAICompatibleAdapter.buildMessagesPayload(
        history: [nativeMsg],
        systemPrompt: '',
      );
      final nativeContent = openAiNative.first['content'] as List;
      expect(nativeContent.any((p) => p['type'] == 'video_url' && p['video_url']['url'] == 'data:video/mp4;base64,AAAA'), isTrue);

      final kfMsg = ChatMessage(
        id: 'u2',
        role: MessageRole.user,
        content: 'Analyze frames',
        transientVideoMedia: const [keyframeMedia],
      );
      final openAiKf = OpenAICompatibleAdapter.buildMessagesPayload(
        history: [kfMsg],
        systemPrompt: '',
      );
      final openAiKfContent = openAiKf.first['content'] as List;
      expect(openAiKfContent.any((p) => p['type'] == 'text' && p['text'] == 'Frame #2 (t=2.5s):'), isTrue);
      expect(openAiKfContent.any((p) => p['type'] == 'image_url' && p['image_url']['url'] == 'data:image/jpeg;base64,FRAME2'), isTrue);

      final anthropicKf = AnthropicAdapter.buildMessagesPayload(history: [kfMsg]);
      final anthropicContent = anthropicKf.first['content'] as List;
      expect(anthropicContent.any((p) => p['type'] == 'text' && p['text'] == 'Frame #1 (t=0.0s):'), isTrue);
      expect(anthropicContent.any((p) => p['type'] == 'image' && p['source']['data'] == 'FRAME1'), isTrue);
      expect(anthropicContent.any((p) => p['type'] == 'video_url'), isFalse);
    });

    test('ChatMessage.toMap() never persists transientVideoMedia to SQLite (CursorWindow safety)', () {
      final msg = ChatMessage(
        id: 'm_safe',
        sessionId: 's1',
        role: MessageRole.user,
        content: 'test',
        transientVideoMedia: const [
          ResolvedVideoMedia(
            videoId: 'v1',
            fileName: 'big.mp4',
            mimeType: 'video/mp4',
            sendAsNativeVideo: true,
            videoBase64: 'HUGE_BASE64_DATA',
          ),
        ],
      );
      final map = msg.toMap();
      expect(map.containsKey('transientVideoMedia'), isFalse);
      expect(jsonEncode(map).contains('HUGE_BASE64_DATA'), isFalse);
    });
  });
}
