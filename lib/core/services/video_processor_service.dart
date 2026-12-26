import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../constants/constants.dart';
import '../../features/chat/models/chat_message.dart';
import 'workspace_service.dart';

enum VideoAnalysisMode {
  auto,
  keyframes,
  native;

  static VideoAnalysisMode fromString(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'keyframes':
        return VideoAnalysisMode.keyframes;
      case 'native':
        return VideoAnalysisMode.native;
      case 'auto':
      default:
        return VideoAnalysisMode.auto;
    }
  }
}

class VideoKeyframe {
  final String path;
  final int timestampMs;

  const VideoKeyframe({
    required this.path,
    required this.timestampMs,
  });

  String get fileName => p.basename(path);

  String get formattedTimestamp {
    final secs = timestampMs / 1000.0;
    return '${secs.toStringAsFixed(1)}s';
  }
}

class StagedVideoInfo {
  final String videoId;
  final String originalPath;
  final String fileName;
  final int sizeBytes;
  final int durationMs;
  final int width;
  final int height;
  final bool hasAudio;
  final String mimeType;
  final String cacheDirPath;
  final String? thumbnailPath;
  final List<VideoKeyframe> keyframes;
  String? compressedPath;
  int? compressedSizeBytes;
  String analysisModeLabel; // 'auto', 'native', 'keyframes'

  StagedVideoInfo({
    required this.videoId,
    required this.originalPath,
    required this.fileName,
    required this.sizeBytes,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.hasAudio,
    required this.mimeType,
    required this.cacheDirPath,
    this.thumbnailPath,
    this.keyframes = const [],
    this.compressedPath,
    this.compressedSizeBytes,
    this.analysisModeLabel = 'auto',
  });

  String get formattedDuration => VideoProcessorService.formatDuration(durationMs);

  String get resolutionLabel => (width > 0 && height > 0) ? '${width}x$height' : 'Video';

  String get timestampsCsv => keyframes.map((k) => k.timestampMs.toString()).join(',');

  String get timestampsSummary =>
      keyframes.map((k) => 't=${k.formattedTimestamp}').join(', ');
}

class ParsedVideoAttachmentMeta {
  final String fileName;
  final String? path;
  final String? sizeLabel;
  final String videoId;
  final int durationMs;
  final int width;
  final int height;
  final bool hasAudio;
  final String mimeType;
  final int frameCount;
  final List<int> timestampsMs;
  final String? mode;

  const ParsedVideoAttachmentMeta({
    required this.fileName,
    this.path,
    this.sizeLabel,
    required this.videoId,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.hasAudio = false,
    this.mimeType = 'video/mp4',
    this.frameCount = 0,
    this.timestampsMs = const [],
    this.mode,
  });
}

String _encodeBase64Bytes(Uint8List bytes) => base64Encode(bytes);

class VideoProcessorService {
  static const MethodChannel _channel = MethodChannel('chatllm/video_processor');

  /// Thresholds for Native Video inline base64 passthrough
  static const int maxNativeDirectBytes = 10 * 1024 * 1024; // 10 MB
  static const int maxNativeCompressedBytes = 14 * 1024 * 1024; // 14 MB
  static const int defaultMaxKeyframes = AppConstants.defaultVideoKeyframeCount;

  static bool get isSupportedNativePlatform => !kIsWeb && Platform.isAndroid;

  /// Formats milliseconds to MM:SS or HH:MM:SS
  static String formatDuration(int durationMs) {
    if (durationMs <= 0) return '00:00';
    final totalSeconds = (durationMs / 1000).round();
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  static String inferMimeType(String fileName) {
    final ext = fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
    switch (ext) {
      case 'mp4':
      case 'm4v':
        return 'video/mp4';
      case 'webm':
        return 'video/webm';
      case 'mov':
        return 'video/quicktime';
      case 'mkv':
        return 'video/x-matroska';
      case 'avi':
        return 'video/x-msvideo';
      case '3gp':
        return 'video/3gpp';
      case 'flv':
        return 'video/x-flv';
      case 'mpeg':
      case 'mpg':
        return 'video/mpeg';
      default:
        return 'video/mp4';
    }
  }

  /// Determines whether the target provider + model supports native `video_url` payloads
  static bool isNativeVideoCapableModel(ProviderType providerType, String model) {
    // Anthropic Messages API (/v1/messages) only accepts image/document blocks, never raw video_url
    if (providerType == ProviderType.anthropic) {
      return false;
    }
    final m = model.trim().toLowerCase();
    if (m.isEmpty) return false;

    return m.contains('gemini') ||
        m.contains('qwen-vl') ||
        m.contains('qwen2-vl') ||
        m.contains('qwen2.5-vl') ||
        m.contains('qwen3-vl') ||
        m.contains('qvq') ||
        m.contains('internvl');
  }

  /// Checks whether an exception indicates the LLM gateway rejected native `video_url`
  /// (so the agent loop can automatically fall back to Smart Keyframes).
  static bool isMediaRejectionError(Object error) {
    final msg = error.toString().toLowerCase();
    // Check explicit HTTP status codes often returned for unsupported media / large payload
    if (msg.contains('status code of 413') ||
        msg.contains('status code of 415') ||
        msg.contains('status code of 422') ||
        msg.contains('status code of 400') ||
        msg.contains('413 payload') ||
        msg.contains('payload too large') ||
        msg.contains('request entity too large')) {
      return true;
    }

    const keywords = [
      'video_url',
      'video is not supported',
      'videos are not supported',
      'does not support video',
      'unsupported media',
      'unsupported content',
      'unsupported type',
      'invalid content type',
      'invalid image',
      'unknown variant',
      'multimodal',
      'too large',
      'exceeds maximum',
      'mime type',
      'mime_type',
    ];
    return keywords.any(msg.contains);
  }

  /// Stages a video file for preview & LLM analysis:
  /// - Inspects metadata (duration, resolution, audio track)
  /// - Generates thumbnail + evenly spaced JPEG keyframes in `.video_cache/{videoId}/`
  static Future<StagedVideoInfo> stageVideo({
    required File sourceFile,
    required String sessionId,
    int maxFrames = defaultMaxKeyframes,
    WorkspaceService? workspaceService,
  }) async {
    final ws = workspaceService ?? WorkspaceService.instance;
    final fileName = p.basename(sourceFile.path);
    final sizeBytes = await sourceFile.exists() ? await sourceFile.length() : 0;
    final videoId = 'vid_${DateTime.now().millisecondsSinceEpoch}_${fileName.hashCode.abs() % 10000}';
    final cacheDir = await ws.getVideoCacheDir(sessionId, videoId);
    final fallbackMime = inferMimeType(fileName);

    if (isSupportedNativePlatform && await sourceFile.exists()) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'inspectAndExtractKeyframes',
          {
            'videoPath': sourceFile.path,
            'outputDir': cacheDir.path,
            'maxFrames': maxFrames.clamp(2, 16),
            'maxDimension': 768,
            'quality': 72,
          },
        );

        if (raw != null) {
          final durationMs = (raw['durationMs'] as num?)?.toInt() ?? 0;
          final width = (raw['width'] as num?)?.toInt() ?? 0;
          final height = (raw['height'] as num?)?.toInt() ?? 0;
          final hasAudio = raw['hasAudio'] == true;
          final nativeMime = raw['mimeType']?.toString();
          final mimeType = (nativeMime != null && nativeMime.startsWith('video/'))
              ? nativeMime
              : fallbackMime;
          final thumbPath = raw['thumbnailPath']?.toString();
          final rawFrames = raw['frames'] as List<dynamic>? ?? const [];

          final keyframes = <VideoKeyframe>[];
          for (final f in rawFrames) {
            if (f is Map) {
              final fPath = f['path']?.toString() ?? '';
              final ts = (f['timestampMs'] as num?)?.toInt() ?? 0;
              if (fPath.isNotEmpty) {
                keyframes.add(VideoKeyframe(path: fPath, timestampMs: ts));
              }
            }
          }

          return StagedVideoInfo(
            videoId: videoId,
            originalPath: sourceFile.path,
            fileName: fileName,
            sizeBytes: sizeBytes,
            durationMs: durationMs,
            width: width,
            height: height,
            hasAudio: hasAudio,
            mimeType: mimeType,
            cacheDirPath: cacheDir.path,
            thumbnailPath: (thumbPath != null && thumbPath.isNotEmpty) ? thumbPath : null,
            keyframes: keyframes,
          );
        }
      } catch (e) {
        debugPrint('[VideoProcessorService] Native inspectAndExtractKeyframes failed: $e');
      }
    }

    return StagedVideoInfo(
      videoId: videoId,
      originalPath: sourceFile.path,
      fileName: fileName,
      sizeBytes: sizeBytes,
      durationMs: 0,
      width: 0,
      height: 0,
      hasAudio: false,
      mimeType: fallbackMime,
      cacheDirPath: cacheDir.path,
    );
  }

  /// Compresses/transcodes a video to 480p H.264/AAC MP4 on Android using Jetpack Media3 Transformer
  static Future<String?> compressVideo({
    required String inputPath,
    required String outputPath,
    int targetHeight = 480,
    int videoBitrate = 1100000,
  }) async {
    if (!isSupportedNativePlatform) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('compressVideo', {
        'inputPath': inputPath,
        'outputPath': outputPath,
        'targetHeight': targetHeight,
        'videoBitrate': videoBitrate,
      });
      if (res != null && res['success'] == true) {
        final outPath = res['outputPath']?.toString();
        if (outPath != null && await File(outPath).exists()) {
          return outPath;
        }
      }
    } catch (e) {
      debugPrint('[VideoProcessorService] Native compressVideo failed: $e');
    }
    return null;
  }

  /// Extracts `<attachment ... type="video" ...>` metadata entries from message content
  static List<ParsedVideoAttachmentMeta> extractVideoMetaFromContent(String content) {
    if (!content.contains('type="video"') && !content.contains("type='video'")) {
      return const [];
    }

    final results = <ParsedVideoAttachmentMeta>[];
    final xmlRegex = RegExp(r'<attachment\s+([^>]*?)>([\s\S]*?)</attachment>', caseSensitive: false);
    for (final match in xmlRegex.allMatches(content)) {
      final attrs = match.group(1) ?? '';
      final typeMatch = RegExp(r'type="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      if (typeMatch?.group(1)?.toLowerCase() != 'video') continue;

      final fnMatch = RegExp(r'filename="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final pathMatch = RegExp(r'path="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final sizeMatch = RegExp(r'size="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final videoIdMatch = RegExp(r'videoId="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final durMatch = RegExp(r'durationMs="(\d+)"', caseSensitive: false).firstMatch(attrs);
      final wMatch = RegExp(r'width="(\d+)"', caseSensitive: false).firstMatch(attrs);
      final hMatch = RegExp(r'height="(\d+)"', caseSensitive: false).firstMatch(attrs);
      final audioMatch = RegExp(r'hasAudio="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final mimeMatch = RegExp(r'mimeType="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final framesMatch = RegExp(r'frames="(\d+)"', caseSensitive: false).firstMatch(attrs);
      final tsMatch = RegExp(r'timestamps="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final modeMatch = RegExp(r'mode="([^"]*)"', caseSensitive: false).firstMatch(attrs);

      final fileName = fnMatch?.group(1)?.trim() ?? 'video.mp4';
      final tsList = <int>[];
      final rawTs = tsMatch?.group(1)?.trim() ?? '';
      if (rawTs.isNotEmpty) {
        for (final part in rawTs.split(',')) {
          final v = int.tryParse(part.trim());
          if (v != null) tsList.add(v);
        }
      }

      results.add(ParsedVideoAttachmentMeta(
        fileName: fileName,
        path: pathMatch?.group(1)?.trim(),
        sizeLabel: sizeMatch?.group(1)?.trim(),
        videoId: videoIdMatch?.group(1)?.trim() ?? '',
        durationMs: int.tryParse(durMatch?.group(1) ?? '') ?? 0,
        width: int.tryParse(wMatch?.group(1) ?? '') ?? 0,
        height: int.tryParse(hMatch?.group(1) ?? '') ?? 0,
        hasAudio: audioMatch?.group(1)?.toLowerCase() == 'true',
        mimeType: mimeMatch?.group(1)?.trim() ?? inferMimeType(fileName),
        frameCount: int.tryParse(framesMatch?.group(1) ?? '') ?? tsList.length,
        timestampsMs: tsList,
        mode: modeMatch?.group(1)?.trim(),
      ));
    }
    return results;
  }

  /// Resolves transient runtime video payloads (native MP4 base64 OR Smart Keyframes base64)
  /// from workspace storage prior to sending conversation history to LLM adapters.
  static Future<({List<ChatMessage> history, bool hasNativeVideo})> resolveHistoryVideos({
    required List<ChatMessage> history,
    required String sessionId,
    required ProviderType providerType,
    required String model,
    required VideoAnalysisMode mode,
    required int maxFrames,
    bool forceKeyframesFallback = false,
    void Function(String status)? onStatus,
    WorkspaceService? workspaceService,
  }) async {
    final ws = workspaceService ?? WorkspaceService.instance;
    final resolvedHistory = <ChatMessage>[];
    bool anyNativeVideo = false;

    for (final msg in history) {
      if (msg.role != MessageRole.user) {
        resolvedHistory.add(msg);
        continue;
      }

      final videoMetas = extractVideoMetaFromContent(msg.content);
      if (videoMetas.isEmpty) {
        resolvedHistory.add(msg);
        continue;
      }

      final resolvedMediaList = <ResolvedVideoMedia>[];
      for (final meta in videoMetas) {
        // Resolve physical video file in active session workspace (safe across session forks)
        File? videoFile;
        final wsFile = await ws.resolveFile(sessionId, meta.fileName);
        if (await wsFile.exists()) {
          videoFile = wsFile;
        } else if (meta.path != null && meta.path!.isNotEmpty) {
          final fallbackFile = File(meta.path!);
          if (await fallbackFile.exists()) {
            videoFile = fallbackFile;
          }
        }

        Directory? cacheDir;
        if (meta.videoId.isNotEmpty) {
          cacheDir = await ws.getVideoCacheDir(sessionId, meta.videoId);
        }

        // Determine whether to try Native Video passthrough
        bool tryNative = !forceKeyframesFallback &&
            providerType != ProviderType.anthropic &&
            (mode == VideoAnalysisMode.native ||
                (mode == VideoAnalysisMode.auto && isNativeVideoCapableModel(providerType, model)));

        String? nativeVideoBase64;
        String nativeMime = meta.mimeType;
        bool sentAsNative = false;

        if (tryNative && videoFile != null && await videoFile.exists()) {
          File? fileToEncode;
          final ext = meta.fileName.contains('.') ? meta.fileName.split('.').last.toLowerCase() : '';
          final isStandardNativeContainer = ext == 'mp4' || ext == 'webm' || ext == 'mov' || ext == 'm4v';
          final rawSize = await videoFile.length();

          // Check cached compressed file first
          final compressedFile = cacheDir != null ? File(p.join(cacheDir.path, 'compressed.mp4')) : null;
          if (compressedFile != null && await compressedFile.exists()) {
            final compSize = await compressedFile.length();
            if (compSize > 0 && compSize <= maxNativeCompressedBytes) {
              fileToEncode = compressedFile;
              nativeMime = 'video/mp4';
            }
          }

          if (fileToEncode == null) {
            if (isStandardNativeContainer && rawSize > 0 && rawSize <= maxNativeDirectBytes) {
              fileToEncode = videoFile;
            } else if (cacheDir != null && isSupportedNativePlatform) {
              onStatus?.call('🎬 Compressing ${meta.fileName} for Native AI passthrough...');
              final outPath = p.join(cacheDir.path, 'compressed.mp4');
              final compressedPath = await compressVideo(
                inputPath: videoFile.path,
                outputPath: outPath,
              );
              if (compressedPath != null) {
                final cFile = File(compressedPath);
                if (await cFile.exists() && await cFile.length() <= maxNativeCompressedBytes) {
                  fileToEncode = cFile;
                  nativeMime = 'video/mp4';
                }
              }
            }
          }

          if (fileToEncode != null && await fileToEncode.exists()) {
            try {
              final bytes = await fileToEncode.readAsBytes();
              if (bytes.isNotEmpty && bytes.length <= maxNativeCompressedBytes) {
                nativeVideoBase64 = bytes.length > 512 * 1024
                    ? await compute(_encodeBase64Bytes, bytes)
                    : base64Encode(bytes);
                sentAsNative = true;
                anyNativeVideo = true;
              }
            } catch (e) {
              debugPrint('[VideoProcessorService] Failed encoding native video: $e');
            }
          }
        }

        // Load Smart Keyframes (either as primary mode or fallback)
        final keyframeImages = <({String base64, int timestampMs})>[];
        if (!sentAsNative && cacheDir != null) {
          var frameFiles = await _loadCachedKeyframeFiles(cacheDir, meta.timestampsMs);

          // Lazy extraction if keyframes don't exist yet (e.g. after backup restore or direct workspace import)
          if (frameFiles.isEmpty && videoFile != null && await videoFile.exists() && isSupportedNativePlatform) {
            onStatus?.call('🎞 Extracting smart keyframes for ${meta.fileName}...');
            final staged = await stageVideo(
              sourceFile: videoFile,
              sessionId: sessionId,
              maxFrames: maxFrames,
              workspaceService: ws,
            );
            for (final kf in staged.keyframes) {
              frameFiles.add((file: File(kf.path), timestampMs: kf.timestampMs));
            }
          }

          for (final item in frameFiles) {
            try {
              if (await item.file.exists()) {
                final bytes = await item.file.readAsBytes();
                if (bytes.isNotEmpty) {
                  keyframeImages.add((
                    base64: base64Encode(bytes),
                    timestampMs: item.timestampMs,
                  ));
                }
              }
            } catch (_) {}
          }
        }

        if (sentAsNative || keyframeImages.isNotEmpty) {
          resolvedMediaList.add(ResolvedVideoMedia(
            videoId: meta.videoId,
            fileName: meta.fileName,
            mimeType: nativeMime,
            sendAsNativeVideo: sentAsNative,
            videoBase64: nativeVideoBase64,
            keyframeImagesBase64: keyframeImages,
          ));
        }
      }

      if (resolvedMediaList.isNotEmpty) {
        resolvedHistory.add(msg.copyWith(transientVideoMedia: resolvedMediaList));
      } else {
        resolvedHistory.add(msg);
      }
    }

    return (history: resolvedHistory, hasNativeVideo: anyNativeVideo);
  }

  static Future<List<({File file, int timestampMs})>> _loadCachedKeyframeFiles(
    Directory cacheDir,
    List<int> timestampsMs,
  ) async {
    if (!await cacheDir.exists()) return [];
    final entries = cacheDir
        .listSync(recursive: false)
        .whereType<File>()
        .where((f) {
          final name = p.basename(f.path).toLowerCase();
          return name.startsWith('frame_') && name.endsWith('.jpg');
        })
        .toList()
      ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));

    final results = <({File file, int timestampMs})>[];
    for (int i = 0; i < entries.length; i++) {
      final ts = i < timestampsMs.length ? timestampsMs[i] : 0;
      results.add((file: entries[i], timestampMs: ts));
    }
    return results;
  }
}
