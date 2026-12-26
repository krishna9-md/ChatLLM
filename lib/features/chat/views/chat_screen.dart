import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../core/constants/constants.dart';
import '../../../core/security/storage_service.dart';
import '../../../core/services/background_lock_service.dart';
import '../../../core/services/document_service.dart';
import '../../../core/services/thinking_transform.dart';
import '../../../core/services/video_processor_service.dart';
import '../../../core/services/workspace_service.dart';
import '../../../core/theme/cli_theme.dart';
import '../../../core/utils/latex_markdown_preprocessor.dart';
import '../../agents/models/agent_preset.dart';
import '../../settings/settings_screen.dart';
import '../models/chat_message.dart';
import '../models/chat_session.dart';
import '../providers/chat_provider.dart';

// --- Terminal CLI Theme Colors (Dynamic Theme Delegation) ---
typedef _CliColors = CliColors;

/// Opens a URL in the device's external browser (Chrome / default browser)
/// with fallback to copying the URL to the clipboard if opening fails.
Future<void> _openExternalUrl(BuildContext context, String urlString) async {
  final trimmed = urlString.trim();
  if (trimmed.isEmpty) return;

  Uri? uri;
  try {
    if (!trimmed.startsWith('http://') &&
        !trimmed.startsWith('https://') &&
        !trimmed.startsWith('mailto:') &&
        !trimmed.startsWith('tel:')) {
      uri = Uri.parse('https://$trimmed');
    } else {
      uri = Uri.parse(trimmed);
    }
  } catch (_) {
    uri = null;
  }

  if (uri == null) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Invalid URL: $urlString'),
          backgroundColor: _CliColors.accentRed,
        ),
      );
    }
    return;
  }

  try {
    final launched = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );
    if (!launched) {
      final fallback = await launchUrl(uri);
      if (!fallback) {
        await Clipboard.setData(ClipboardData(text: trimmed));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Could not open browser. Link copied: $trimmed'),
              backgroundColor: _CliColors.accentAmber,
            ),
          );
        }
      }
    }
  } catch (e) {
    await Clipboard.setData(ClipboardData(text: trimmed));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Link copied to clipboard: $trimmed'),
          backgroundColor: _CliColors.accentAmber,
        ),
      );
    }
  }
}

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();

  final List<XFile> _selectedImages = [];
  final List<StagedDocument> _selectedDocuments = [];

  bool _isAnchoredToBottom = true;
  bool _showJumpToBottom = false;
  bool _showSlashCommands = false;
  bool _isProcessingMedia = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _textController.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    final text = _textController.text;
    final shouldShow = text.startsWith('/') && !text.contains('\n') && !text.contains(' ');
    if (shouldShow != _showSlashCommands) {
      setState(() {
        _showSlashCommands = shouldShow;
      });
    } else if (shouldShow) {
      setState(() {});
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.position.pixels;
    final atBottom = currentScroll >= (maxScroll - 48);

    if (atBottom != _isAnchoredToBottom || (!atBottom != _showJumpToBottom)) {
      setState(() {
        _isAnchoredToBottom = atBottom;
        _showJumpToBottom = !atBottom;
      });
    }
  }

  void _smoothScrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _conditionallyScrollToBottom() {
    if (_isAnchoredToBottom) {
      _smoothScrollToBottom();
    }
  }

  // Unified Attachment Sheet
  void _showAttachmentSheet() {
    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      backgroundColor: _CliColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: _CliColors.border),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 16.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 32,
                    height: 3,
                    decoration: BoxDecoration(
                      color: _CliColors.borderLight,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'ATTACH CONTEXT',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: _CliColors.textSecondary,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  leading: Icon(Icons.photo_library_outlined, color: _CliColors.textPrimary, size: 20),
                  title: Text(
                    'Gallery (Multi-Select)',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Pick photos to include in multimodal vision context',
                    style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _pickMultiImages();
                  },
                ),
                ListTile(
                  leading: Icon(Icons.camera_alt_outlined, color: _CliColors.textPrimary, size: 20),
                  title: Text(
                    'Camera Capture',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Snap a photo directly with device camera',
                    style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _pickCameraImage();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.video_library_outlined, color: Color(0xFFA78BFA), size: 20),
                  title: Text(
                    'Video (Gallery)',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Attach video for Hybrid AI analysis (Native / Keyframes)',
                    style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _pickVideo(ImageSource.gallery);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.videocam_outlined, color: Color(0xFFA78BFA), size: 20),
                  title: Text(
                    'Record Video',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Capture a video clip directly with device camera',
                    style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _pickVideo(ImageSource.camera);
                  },
                ),
                ListTile(
                  leading: Icon(Icons.description_outlined, color: _CliColors.textPrimary, size: 20),
                  title: Text(
                    'Documents & Files',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Any file: code (.cpp, .h, .py), docs, video, audio, images',
                    style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _pickDocuments();
                  },
                ),
                ListTile(
                  leading: Icon(Icons.shopping_bag_outlined, color: _CliColors.accentAmber, size: 20),
                  title: Text(
                    'Shopping & Marketplace Intel (/shop)',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.textPrimary, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Audit prices, official store vs star, ratings & fraud detection',
                    style: TextStyle(fontSize: 11.5, color: _CliColors.textSecondary),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    ref.read(chatProvider.notifier).toggleShoppingMode();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _pickMultiImages() async {
    try {
      final List<XFile> pickedList = await _picker.pickMultiImage(
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 75,
      );
      if (pickedList.isNotEmpty) {
        setState(() {
          _selectedImages.addAll(pickedList);
        });
        HapticFeedback.lightImpact();
      }
    } catch (e) {
      _showToast('Failed to pick images: $e');
    }
  }

  Future<void> _pickCameraImage() async {
    try {
      final XFile? picked = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 75,
      );
      if (picked != null) {
        setState(() {
          _selectedImages.add(picked);
        });
        HapticFeedback.lightImpact();
      }
    } catch (e) {
      _showToast('Failed to capture photo: $e');
    }
  }

  Future<void> _pickVideo(ImageSource source) async {
    try {
      final XFile? picked = await _picker.pickVideo(source: source);
      if (picked != null) {
        await _stageVideoFile(File(picked.path));
        HapticFeedback.lightImpact();
      }
    } catch (e) {
      _showToast('Failed to pick video: $e');
    }
  }

  Future<void> _stageVideoFile(File file) async {
    if (!mounted) return;
    setState(() => _isProcessingMedia = true);
    try {
      if (ref.read(chatProvider).currentSession == null) {
        await ref.read(chatProvider.notifier).createNewSession();
      }
      final sessionId = ref.read(chatProvider).currentSession!.id;
      final maxFrames = await SettingsService.getInt(
        AppConstants.keyVideoKeyframeCount,
        defaultValue: AppConstants.defaultVideoKeyframeCount,
      );

      final videoInfo = await VideoProcessorService.stageVideo(
        sourceFile: file,
        sessionId: sessionId,
        maxFrames: maxFrames,
      );

      final doc = StagedDocument(
        path: file.path,
        name: videoInfo.fileName,
        sizeBytes: videoInfo.sizeBytes,
        fileType: DocumentType.video,
        videoInfo: videoInfo,
        extractedText:
            '[ATTACHED VIDEO: ${videoInfo.fileName} • ${videoInfo.formattedDuration} • ${videoInfo.resolutionLabel} • ${videoInfo.keyframes.length} keyframes]',
      );

      if (mounted) {
        setState(() {
          _selectedDocuments.add(doc);
        });
      }
    } catch (e) {
      _showToast('Failed to stage video: $e');
    } finally {
      if (mounted) {
        setState(() => _isProcessingMedia = false);
      }
    }
  }

  Future<void> _pickDocuments() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.any,
      );

      if (files.isNotEmpty) {
        for (final file in files) {
          if (file.path != null) {
            final f = File(file.path!);
            final detectedType = DocumentService.detectFileType(file.name);
            if (detectedType == DocumentType.video) {
              await _stageVideoFile(f);
            } else {
              final doc = await DocumentService.processFile(f);
              setState(() {
                _selectedDocuments.add(doc);
                // If file is a raster image, also make it available to vision models
                if (doc.fileType == DocumentType.image && !doc.name.toLowerCase().endsWith('.svg')) {
                  _selectedImages.add(XFile(file.path!));
                }
              });
            }
          }
        }
        HapticFeedback.lightImpact();
      }
    } catch (e) {
      _showToast('Failed to parse documents: $e');
    }
  }

  void _clearAllAttachments() {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedImages.clear();
      _selectedDocuments.clear();
    });
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: _CliColors.surfaceElevated,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: _CliColors.border),
        ),
        content: Text(
          message,
          style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textPrimary),
        ),
      ),
    );
  }

  void _sendMessage() {
    final text = _textController.text.trim();
    if (text.isEmpty && _selectedImages.isEmpty && _selectedDocuments.isEmpty) return;

    if (text == '/model') {
      _textController.clear();
      _showModelSelectorModal();
      return;
    }

    if (text.startsWith('/model ')) {
      _textController.clear();
      final targetModel = text.substring(7).trim();
      if (targetModel.isNotEmpty) {
        ref.read(chatProvider.notifier).selectModel(targetModel);
        _showToast('Active model set to: $targetModel');
      }
      return;
    }

    if (text == '/effort' || text == '/variant') {
      _textController.clear();
      _showEffortSelectorModal();
      return;
    }

    if (text.startsWith('/effort ') || text.startsWith('/variant ')) {
      _textController.clear();
      final rawArg = text.split(RegExp(r'\s+')).skip(1).join(' ').trim();
      if (rawArg.isNotEmpty) {
        final norm = ThinkingTransform.normalizeEffort(rawArg);
        ref.read(chatProvider.notifier).setModelEffort(norm);
        _showToast(
          'Effort for ${ref.read(chatProvider).activeModel}: ${ThinkingTransform.displayLabel(norm)}',
        );
      }
      return;
    }

    if (text == '/theme') {
      _textController.clear();
      _showThemeSelectorModal();
      return;
    }

    if (text.startsWith('/theme ')) {
      _textController.clear();
      final targetTheme = text.substring(7).trim();
      if (targetTheme.isNotEmpty) {
        final theme = CliTheme.getById(targetTheme);
        ref.read(cliThemeProvider.notifier).setTheme(theme.id);
        _showToast('Terminal theme set to: ${theme.name}');
      }
      return;
    }

    if (text.startsWith('/compact')) {
      _textController.clear();
      final customFocus = text.replaceFirst('/compact', '').trim();
      ref.read(chatProvider.notifier).compactCurrentSession(
            customFocus: customFocus.isNotEmpty ? customFocus : null,
          );
      return;
    }

    final imagesToSend = List<XFile>.from(_selectedImages);
    final docsToSend = List<StagedDocument>.from(_selectedDocuments);

    setState(() {
      _textController.clear();
      _selectedImages.clear();
      _selectedDocuments.clear();
    });

    ref.read(chatProvider.notifier).sendMessage(
          text: text,
          attachedImages: imagesToSend,
          attachedDocuments: docsToSend,
        );

    _smoothScrollToBottom();
  }

  void _exportSession() {
    HapticFeedback.selectionClick();
    final markdown = ref.read(chatProvider.notifier).exportSessionToMarkdown();
    final rawTitle = ref.read(chatProvider).currentSession?.title ?? 'Session';
    final cleanTitle = rawTitle
        .replaceAll(RegExp(r'[^\w\s\.-]'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .trim();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final defaultFileName = '${cleanTitle.isNotEmpty ? cleanTitle : "ChatLLM_Session"}_$timestamp.md';
    final bytes = Uint8List.fromList(utf8.encode(markdown));
    final fileSizeKb = (bytes.lengthInBytes / 1024).toStringAsFixed(1);

    showModalBottomSheet(
      context: context,
      backgroundColor: _CliColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: _CliColors.border),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14.0, horizontal: 16.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 32,
                    height: 3,
                    decoration: BoxDecoration(
                      color: _CliColors.borderLight,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'EXPORT SESSION (.md)',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                    color: _CliColors.accentGreen,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$defaultFileName • ~$fileSizeKb KB',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: _CliColors.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 16),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _CliColors.surface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _CliColors.border),
                    ),
                    child: Icon(Icons.folder_open_rounded, color: _CliColors.accentGreen, size: 20),
                  ),
                  title: Text(
                    'Save to Device / Folder',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                  ),
                  subtitle: Text(
                    'Direct save to Downloads/Documents (No zip/ZArchiver)',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    try {
                      final savedUri = await FilePicker.saveFile(
                        fileName: defaultFileName,
                        bytes: bytes,
                        mimeType: 'text/markdown',
                        dialogTitle: 'Save Session Markdown',
                      );
                      if (savedUri != null && mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Session exported and saved to device.'),
                            backgroundColor: _CliColors.accentGreen,
                          ),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Failed to save session: $e'), backgroundColor: _CliColors.accentRed),
                        );
                      }
                    }
                  },
                ),
                Divider(color: _CliColors.border, height: 16),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _CliColors.surface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _CliColors.border),
                    ),
                    child: Icon(Icons.share_outlined, color: _CliColors.accentAmber, size: 20),
                  ),
                  title: Text(
                    'Share File via Apps',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                  ),
                  subtitle: Text(
                    'Share .md document to Telegram, Drive, WhatsApp, etc.',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    try {
                      final tempDir = await getTemporaryDirectory();
                      final file = File('${tempDir.path}/$defaultFileName');
                      await file.writeAsString(markdown);
                      await SharePlus.instance.share(ShareParams(
                        files: [XFile(file.path, mimeType: 'text/markdown')],
                        subject: rawTitle,
                      ));
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Failed to share session: $e'), backgroundColor: _CliColors.accentRed),
                        );
                      }
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showSessionWorkspaceExplorerModal(ChatState chatState) {
    final currentSession = chatState.currentSession;
    if (currentSession == null) return;
    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _SessionWorkspaceExplorerSheet(
        sessionId: currentSession.id,
        sessionTitle: currentSession.title,
      ),
    );
  }

  Future<void> _togglePersistentWakeLock(BuildContext context) async {
    HapticFeedback.selectionClick();
    final isHeld = BackgroundLockService.persistentWakeLockNotifier.value;
    if (isHeld) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _CliColors.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: _CliColors.border),
          ),
          title: Row(
            children: [
              Icon(Icons.bolt_rounded, color: _CliColors.accentAmber, size: 20),
              const SizedBox(width: 8),
              Text(
                'Release WakeLock?',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: _CliColors.textPrimary,
                ),
              ),
            ],
          ),
          content: Text(
            'Termux-style WakeLock is currently keeping CPU and WiFi active to prevent connection drops while ChatLLM is minimized.\n\nDo you want to release the lock to save battery?',
            style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textSecondary, height: 1.35),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Cancel', style: TextStyle(fontFamily: 'monospace', color: _CliColors.textMuted, fontSize: 12)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _CliColors.accentAmber,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Release WakeLock', style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 12)),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await BackgroundLockService.releasePersistentWakeLock();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('WakeLock released. Normal power management restored.'),
              backgroundColor: _CliColors.surfaceElevated,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      }
    } else {
      // 1. Request Android 13+ Notification permission first so Foreground Service notification can be posted
      final hasNotif = await BackgroundLockService.hasNotificationPermission();
      if (!hasNotif) {
        final granted = await BackgroundLockService.requestNotificationPermission();
        if (!granted && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Notification permission is required so Android doesn\'t kill background sockets.'),
              backgroundColor: _CliColors.accentRed,
              duration: const Duration(seconds: 3),
            ),
          );
          return;
        }
      }

      if (!context.mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: _CliColors.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: _CliColors.border),
          ),
          title: Row(
            children: [
              Icon(Icons.bolt_rounded, color: _CliColors.accentAmber, size: 20),
              const SizedBox(width: 8),
              Text(
                'Acquire WakeLock (Termux Mode)',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: _CliColors.textPrimary,
                ),
              ),
            ],
          ),
          content: Text(
            'This holds CPU and low-latency WiFi lock indefinitely to guarantee 100% background streaming without "Connection Interrupted" errors when minimized.\n\n⚠️ Consequence: Battery consumption will increase while held. You can release it anytime from the status bar notification or this button.',
            style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textSecondary, height: 1.35),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Cancel', style: TextStyle(fontFamily: 'monospace', color: _CliColors.textMuted, fontSize: 12)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _CliColors.accentAmber,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Acquire WakeLock', style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 12)),
            ),
          ],
        ),
      );
      if (confirm == true) {
        await BackgroundLockService.acquirePersistentWakeLock();
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('⚡ WakeLock Acquired (Termux mode active • Background streaming protected)'),
              backgroundColor: _CliColors.accentAmber,
              duration: const Duration(seconds: 3),
            ),
          );
        }
      }
    }
  }

  void _showAgentPresetModal() {
    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _CliColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: _CliColors.border),
      ),
      builder: (context) {
        final chatState = ref.watch(chatProvider);
        final currentPreset = chatState.activePreset;
        final currentEngine = chatState.activeSearchEngine;

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 16.0),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 32,
                      height: 3,
                      decoration: BoxDecoration(
                        color: _CliColors.borderLight,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'SELECT AGENT PERSONA',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.textSecondary,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...AgentPreset.defaultPresets.map((preset) {
                    final isSelected = preset.id == currentPreset.id;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      decoration: BoxDecoration(
                        color: isSelected ? _CliColors.surface : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSelected ? _CliColors.accentGreen : _CliColors.border,
                        ),
                      ),
                      child: ListTile(
                        dense: true,
                        leading: Icon(
                          preset.icon,
                          color: isSelected ? _CliColors.accentGreen : _CliColors.textSecondary,
                          size: 18,
                        ),
                        title: Text(
                          preset.name,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: isSelected ? _CliColors.textPrimary : _CliColors.textSecondary,
                          ),
                        ),
                        subtitle: Text(
                          preset.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: _CliColors.textMuted),
                        ),
                        trailing: isSelected
                            ? Icon(Icons.check_rounded, color: _CliColors.accentGreen, size: 18)
                            : null,
                        onTap: () {
                          ref.read(chatProvider.notifier).selectPreset(preset);
                          Navigator.pop(context);
                        },
                      ),
                    );
                  }),
                  const SizedBox(height: 12),
                  Text(
                    'ACTIVE SEARCH ENGINE',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.textSecondary,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _buildEngineChoiceChip(
                        label: 'Tavily Search',
                        isSelected: currentEngine.startsWith('tavily'),
                        onTap: () {
                          ref.read(chatProvider.notifier).updateSearchEngine('tavily');
                          Navigator.pop(context);
                        },
                      ),
                      const SizedBox(width: 8),
                      _buildEngineChoiceChip(
                        label: 'Exa AI',
                        isSelected: currentEngine.startsWith('exa'),
                        onTap: () {
                          ref.read(chatProvider.notifier).updateSearchEngine('exa');
                          Navigator.pop(context);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEngineChoiceChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? _CliColors.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isSelected ? _CliColors.accentGreen : _CliColors.border,
            ),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.travel_explore_rounded,
                size: 13,
                color: isSelected ? _CliColors.accentGreen : _CliColors.textMuted,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: isSelected ? _CliColors.textPrimary : _CliColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showModelSelectorModal() {
    HapticFeedback.selectionClick();
    final newModelTextController = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _CliColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: _CliColors.border),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalContext, setModalState) {
            final chatState = ref.watch(chatProvider);
            final activeModel = chatState.activeModel;
            final models = chatState.configuredModels;

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 12,
                  left: 16,
                  right: 16,
                  top: 12,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 32,
                          height: 3,
                          decoration: BoxDecoration(
                            color: _CliColors.borderLight,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(Icons.memory_rounded, size: 16, color: Color(0xFF38BDF8)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'SELECT ACTIVE MODEL (/model)',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12.0,
                                fontWeight: FontWeight.bold,
                                color: _CliColors.textPrimary,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.close_rounded, size: 18, color: _CliColors.textMuted),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Active: $activeModel',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: _CliColors.accentGreen,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () {
                              Navigator.pop(ctx);
                              _showEffortSelectorModal();
                            },
                            borderRadius: BorderRadius.circular(4),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: _CliColors.surface,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: _CliColors.border),
                              ),
                              child: Text(
                                'effort: ${ThinkingTransform.shortLabel(chatState.activeEffort)}',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10,
                                  color: chatState.activeEffort == 'default'
                                      ? _CliColors.accentCyan
                                      : _CliColors.accentAmber,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Divider(color: _CliColors.border, height: 1),
                      const SizedBox(height: 10),
                      // List of configured models
                      if (models.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: _CliColors.surface,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: _CliColors.border),
                          ),
                          child: Column(
                            children: [
                              Icon(Icons.memory_outlined, size: 28, color: _CliColors.textMuted),
                              const SizedBox(height: 8),
                              Text(
                                'No custom models added yet',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12.0,
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Add your model ID below to enable quick switching.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11.0,
                                  color: _CliColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.of(ctx).size.height * 0.40,
                          ),
                          child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: models.length,
                          itemBuilder: (context, idx) {
                            final m = models[idx];
                            final isSelected = m == activeModel;
                            return Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(
                                color: isSelected ? const Color(0x2222C55E) : _CliColors.surface,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: isSelected ? _CliColors.accentGreen : _CliColors.border,
                                  width: isSelected ? 1.2 : 0.8,
                                ),
                              ),
                              child: ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                                leading: Icon(
                                  isSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                  size: 16,
                                  color: isSelected ? _CliColors.accentGreen : _CliColors.textMuted,
                                ),
                                title: Text(
                                  m,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12.5,
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                    color: isSelected ? _CliColors.accentGreen : _CliColors.textPrimary,
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: Icon(Icons.close_rounded, size: 14, color: _CliColors.textMuted),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  tooltip: 'Remove model',
                                  onPressed: () async {
                                    HapticFeedback.selectionClick();
                                    await ref.read(chatProvider.notifier).removeConfiguredModel(m);
                                    setModalState(() {});
                                  },
                                ),
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  ref.read(chatProvider.notifier).selectModel(m);
                                  Navigator.pop(ctx);
                                  _showToast('Active model set to: $m');
                                },
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      // Add new model row
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: newModelTextController,
                              style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textPrimary),
                              decoration: InputDecoration(
                                hintText: 'Enter model ID (e.g. your-model-id)',
                                hintStyle: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                                filled: true,
                                fillColor: _CliColors.surface,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                isDense: true,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: BorderSide(color: _CliColors.border),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: BorderSide(color: _CliColors.border),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: BorderSide(color: _CliColors.accentGreen),
                                ),
                              ),
                              onSubmitted: (val) {
                                final clean = val.trim();
                                if (clean.isNotEmpty) {
                                  HapticFeedback.selectionClick();
                                  ref.read(chatProvider.notifier).addConfiguredModel(clean);
                                  ref.read(chatProvider.notifier).selectModel(clean);
                                  newModelTextController.clear();
                                  Navigator.pop(ctx);
                                  _showToast('Switched to new model: $clean');
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            onPressed: () {
                              final clean = newModelTextController.text.trim();
                              if (clean.isNotEmpty) {
                                HapticFeedback.selectionClick();
                                ref.read(chatProvider.notifier).addConfiguredModel(clean);
                                ref.read(chatProvider.notifier).selectModel(clean);
                                newModelTextController.clear();
                                Navigator.pop(ctx);
                                _showToast('Switched to new model: $clean');
                              }
                            },
                            icon: const Icon(Icons.add_rounded, size: 14),
                            label: const Text('Add', style: TextStyle(fontFamily: 'monospace', fontSize: 11)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _CliColors.surface,
                              foregroundColor: _CliColors.accentGreen,
                              side: BorderSide(color: _CliColors.accentGreen, width: 0.8),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showEffortSelectorModal() {
    HapticFeedback.selectionClick();
    final initialState = ref.read(chatProvider);
    final budgetController = TextEditingController(
      text: initialState.activeThinkingBudget.toString(),
    );

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _CliColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: _CliColors.border),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalContext, setModalState) {
            final chatState = ref.watch(chatProvider);
            final activeModel = chatState.activeModel;
            final currentEffort = ThinkingTransform.normalizeEffort(chatState.activeEffort);
            final currentMode = ThinkingTransform.normalizeThinkingMode(chatState.activeThinkingMode);
            final isHardcoded = ThinkingTransform.isHardcodedEffortModel(activeModel);
            final showWireFormat = currentEffort != 'default' && currentEffort != 'none';

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 14,
                  left: 16,
                  right: 16,
                  top: 12,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 32,
                          height: 3,
                          decoration: BoxDecoration(
                            color: _CliColors.borderLight,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Icon(Icons.psychology_outlined, size: 17, color: _CliColors.accentAmber),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'THINKING & EFFORT VARIANT (/effort)',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12.0,
                                fontWeight: FontWeight.bold,
                                color: _CliColors.textPrimary,
                                letterSpacing: 0.7,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.close_rounded, size: 18, color: _CliColors.textMuted),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        activeModel.isNotEmpty
                            ? 'Model: $activeModel'
                            : 'Model: (not selected)',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: _CliColors.accentCyan,
                          fontWeight: FontWeight.bold,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (isHardcoded) ...[
                        const SizedBox(height: 6),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: _CliColors.accentGreen.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: _CliColors.accentGreen.withValues(alpha: 0.4)),
                          ),
                          child: Text(
                            'Upstream hardcoded effort detected in model ID. Keep "Default" so ChatLLM does not override it.',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10.5,
                              color: _CliColors.accentGreen,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Divider(color: _CliColors.border, height: 1),
                      const SizedBox(height: 10),

                      // Effort / Variant options (Default-first like Kilo)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.of(ctx).size.height * 0.42,
                        ),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: ThinkingTransform.allEfforts.length,
                          itemBuilder: (_, idx) {
                            final effortVal = ThinkingTransform.allEfforts[idx];
                            final isSelected = currentEffort == effortVal;
                            final label = ThinkingTransform.displayLabel(effortVal);
                            final badgeColor = effortVal == 'default'
                                ? _CliColors.accentCyan
                                : (effortVal == 'none'
                                    ? _CliColors.textSecondary
                                    : (effortVal == 'adaptive'
                                        ? const Color(0xFFA78BFA)
                                        : _CliColors.accentAmber));
                            final subtitle = switch (effortVal) {
                              'default' => 'Passthrough — do not inject parameters (respects model/router default)',
                              'none' => 'Disable reasoning (reasoning_effort: none / thinking: disabled)',
                              'adaptive' => 'Dynamic thinking (thinking: {type: adaptive})',
                              'low' => 'Light reasoning footprint, fastest response',
                              'medium' => 'Balanced reasoning depth & latency',
                              'high' => 'Deep multi-step reasoning',
                              'xhigh' => 'Maximum reasoning effort (sent directly without downgrade)',
                              'max' => 'Uncapped / max effort for Opus 4.6+, DeepSeek v4 & Gemini 2.5',
                              _ => '',
                            };

                            return Container(
                              margin: const EdgeInsets.only(bottom: 5),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? badgeColor.withValues(alpha: 0.14)
                                    : _CliColors.surface,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: isSelected ? badgeColor : _CliColors.border,
                                  width: isSelected ? 1.2 : 0.8,
                                ),
                              ),
                              child: ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                                leading: Icon(
                                  isSelected
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  size: 16,
                                  color: isSelected ? badgeColor : _CliColors.textMuted,
                                ),
                                title: Text(
                                  label,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: isSelected ? badgeColor : _CliColors.textPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  subtitle,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: _CliColors.textSecondary,
                                  ),
                                ),
                                onTap: () async {
                                  await ref.read(chatProvider.notifier).setModelEffort(
                                        effortVal,
                                        thinkingMode: currentMode,
                                      );
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  _showToast(
                                    '${activeModel.isNotEmpty ? activeModel : "Model"} effort: $label',
                                  );
                                },
                              ),
                            );
                          },
                        ),
                      ),

                      if (showWireFormat) ...[
                        const SizedBox(height: 10),
                        Divider(color: _CliColors.border, height: 1),
                        const SizedBox(height: 10),
                        Text(
                          'WIRE FORMAT',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: _CliColors.textMuted,
                            letterSpacing: 0.8,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final modeEntry in const [
                              ('auto', 'Auto (Native)'),
                              ('adaptive', 'Adaptive (9Router/Claude)'),
                              ('manual', 'Manual Budget'),
                            ])
                              ChoiceChip(
                                label: Text(
                                  modeEntry.$2,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10.5,
                                    fontWeight: currentMode == modeEntry.$1
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    color: currentMode == modeEntry.$1
                                        ? _CliColors.accentGreen
                                        : _CliColors.textSecondary,
                                  ),
                                ),
                                selected: currentMode == modeEntry.$1,
                                selectedColor: _CliColors.surface,
                                backgroundColor: _CliColors.background,
                                side: BorderSide(
                                  color: currentMode == modeEntry.$1
                                      ? _CliColors.accentGreen
                                      : _CliColors.border,
                                ),
                                showCheckmark: false,
                                onSelected: (_) async {
                                  final parsedBudget =
                                      int.tryParse(budgetController.text.trim()) ??
                                          chatState.activeThinkingBudget;
                                  await ref.read(chatProvider.notifier).setModelEffort(
                                        currentEffort,
                                        thinkingMode: modeEntry.$1,
                                        budgetTokens: parsedBudget,
                                      );
                                  setModalState(() {});
                                },
                              ),
                          ],
                        ),
                        if (currentMode == 'manual') ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: budgetController,
                                  keyboardType: TextInputType.number,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                    color: _CliColors.textPrimary,
                                  ),
                                  decoration: InputDecoration(
                                    labelText: 'Budget Tokens',
                                    labelStyle: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                      color: _CliColors.textMuted,
                                    ),
                                    filled: true,
                                    fillColor: _CliColors.surface,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(6),
                                      borderSide: BorderSide(color: _CliColors.border),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: () async {
                                  final val = int.tryParse(budgetController.text.trim()) ?? 4096;
                                  await ref.read(chatProvider.notifier).setModelEffort(
                                        currentEffort,
                                        thinkingMode: 'manual',
                                        budgetTokens: val > 0 ? val : 4096,
                                      );
                                  _showToast('Manual thinking budget set to ${val > 0 ? val : 4096}');
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _CliColors.surface,
                                  foregroundColor: _CliColors.accentGreen,
                                  side: BorderSide(color: _CliColors.accentGreen, width: 0.8),
                                ),
                                child: const Text(
                                  'Apply',
                                  style: TextStyle(fontFamily: 'monospace', fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(budgetController.dispose);
  }

  void _showThemeSelectorModal() {
    HapticFeedback.selectionClick();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _CliColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: _CliColors.border),
      ),
      builder: (ctx) {
        final activeTheme = ref.watch(cliThemeProvider);

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 32,
                      height: 3,
                      decoration: BoxDecoration(
                        color: _CliColors.borderLight,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Icon(Icons.palette_outlined, size: 16, color: Color(0xFFF472B6)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'TERMINAL CLI THEMES (/theme)',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12.0,
                            fontWeight: FontWeight.bold,
                            color: _CliColors.textPrimary,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, size: 18, color: _CliColors.textMuted),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Active Theme: ${activeTheme.name}',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: activeTheme.accentGreen,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Divider(color: _CliColors.border, height: 1),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(ctx).size.height * 0.50,
                    ),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: CliTheme.allThemes.length,
                      itemBuilder: (context, idx) {
                        final t = CliTheme.allThemes[idx];
                        final isSelected = t.id == activeTheme.id;

                        return Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: isSelected ? t.surfaceElevated : t.surface,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: isSelected ? t.accentGreen : t.border,
                              width: isSelected ? 1.4 : 0.8,
                            ),
                          ),
                          child: ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              ref.read(cliThemeProvider.notifier).setTheme(t.id);
                              Navigator.pop(ctx);
                              _showToast('Terminal theme set to: ${t.name}');
                            },
                            leading: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: t.background,
                                shape: BoxShape.circle,
                                border: Border.all(color: t.border, width: 1.2),
                              ),
                              child: Center(
                                child: Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: t.accentGreen,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                            ),
                            title: Row(
                              children: [
                                Text(
                                  t.name,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color: isSelected ? t.accentGreen : t.textPrimary,
                                  ),
                                ),
                                const Spacer(),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _buildThemeColorDot(t.background, border: t.border),
                                    const SizedBox(width: 3),
                                    _buildThemeColorDot(t.surface),
                                    const SizedBox(width: 3),
                                    _buildThemeColorDot(t.accentGreen),
                                    const SizedBox(width: 3),
                                    _buildThemeColorDot(t.accentAmber),
                                    const SizedBox(width: 3),
                                    _buildThemeColorDot(t.accentCyan),
                                    const SizedBox(width: 3),
                                    _buildThemeColorDot(t.accentPurple),
                                  ],
                                ),
                              ],
                            ),
                            subtitle: Text(
                              t.description,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                color: isSelected ? t.textSecondary : t.textMuted,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildThemeColorDot(Color color, {Color? border}) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: border != null ? Border.all(color: border, width: 0.8) : null,
      ),
    );
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _textController.removeListener(_onTextChanged);
    _scrollController.dispose();
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chatState = ref.watch(chatProvider);
    ref.watch(cliThemeProvider);

    ref.listen(chatProvider, (previous, next) {
      if (previous?.currentSession?.id != next.currentSession?.id) {
        // Reset scroll anchor when switching chat sessions
        _isAnchoredToBottom = true;
        _showJumpToBottom = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scrollController.hasClients) {
            _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
          }
        });
      } else {
        _conditionallyScrollToBottom();
      }
    });

    final int contextLimit = chatState.contextWindowLimit > 0 ? chatState.contextWindowLimit : 128000;
    final double tokenSaturation = (chatState.totalEstimatedTokens / contextLimit).clamp(0.0, 1.0);
    final String currentModel = chatState.currentSession?.agentPresetId ?? 'CLAUDE';

    return Scaffold(
      backgroundColor: _CliColors.background,
      appBar: AppBar(
        backgroundColor: _CliColors.background,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: Builder(
          builder: (ctx) => IconButton(
            icon: Icon(Icons.menu_rounded, color: _CliColors.textPrimary),
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        title: Text(
          chatState.currentSession?.title ?? 'Session',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: _CliColors.textPrimary,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: Icon(
              Icons.folder_open_rounded,
              size: 20,
              color: chatState.workspaceFilesCount > 0 ? _CliColors.accentCyan : _CliColors.textSecondary,
            ),
            tooltip: 'Session Workspace Files (${chatState.workspaceFilesCount})',
            onPressed: () => _showSessionWorkspaceExplorerModal(chatState),
          ),
          IconButton(
            icon: const Icon(Icons.call_split_rounded, size: 19, color: Color(0xFF818CF8)),
            tooltip: 'Fork Session (Branch)',
            onPressed: () async {
              HapticFeedback.selectionClick();
              final forked = await ref.read(chatProvider.notifier).forkSession();
              if (forked != null && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Forked to new session: "${forked.title}"'),
                    backgroundColor: _CliColors.accentGreen,
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
            },
          ),
          IconButton(
            icon: Icon(Icons.compress_rounded, size: 19, color: _CliColors.accentAmber),
            tooltip: 'Compact Session (/compact)',
            onPressed: () {
              ref.read(chatProvider.notifier).compactCurrentSession();
            },
          ),
          IconButton(
            icon: Icon(Icons.share_outlined, size: 19, color: _CliColors.textSecondary),
            tooltip: 'Export Session (.md)',
            onPressed: _exportSession,
          ),
          IconButton(
            icon: Icon(Icons.add_rounded, size: 21, color: _CliColors.textPrimary),
            tooltip: 'New Chat Session',
            onPressed: () {
              ref.read(chatProvider.notifier).createNewSession();
            },
          ),
          IconButton(
            icon: Icon(Icons.tune_rounded, size: 19, color: _CliColors.textSecondary),
            tooltip: 'Settings',
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              );
              ref.read(chatProvider.notifier).reloadModels();
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      drawer: _TerminalDrawer(
        sessions: chatState.sessions,
        currentSessionId: chatState.currentSession?.id,
        onSessionSelect: (id) {
          ref.read(chatProvider.notifier).switchSession(id);
          Navigator.pop(context);
        },
        onSessionDelete: (id) {
          ref.read(chatProvider.notifier).deleteSession(id);
        },
        onSessionFork: (id) async {
          Navigator.pop(context);
          final forked = await ref.read(chatProvider.notifier).forkSession(sourceSessionId: id);
          if (forked != null && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Forked session: "${forked.title}"'),
                backgroundColor: _CliColors.accentGreen,
                duration: const Duration(seconds: 2),
              ),
            );
          }
        },
        onNewChat: () {
          ref.read(chatProvider.notifier).createNewSession();
          Navigator.pop(context);
        },
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // 1. Tmux / Statusline HUD Pinned at Top
              _buildCleanStatusline(chatState, currentModel, tokenSaturation),

              // 2. Linear Context Saturation Line (Subtle)
              LinearProgressIndicator(
                value: tokenSaturation,
                backgroundColor: _CliColors.background,
                color: tokenSaturation > 0.85
                    ? _CliColors.accentRed
                    : (tokenSaturation > 0.6 ? _CliColors.accentAmber : _CliColors.accentGreen),
                minHeight: 1.5,
              ),

              // 3. Live Tool Status Banner (if executing)
              if (chatState.statusText != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: _CliColors.surface,
                    border: Border(bottom: BorderSide(color: _CliColors.border)),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: _CliColors.accentGreen,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          chatState.statusText!,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: _CliColors.accentGreen,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),

              // 4. Error state display with Settings Action Button
              if (chatState.error != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: const BoxDecoration(
                    color: Color(0xFF271313),
                    border: Border(bottom: BorderSide(color: Color(0xFF5A1E1E))),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(Icons.error_outline_rounded, color: _CliColors.accentRed, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          chatState.error!,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: Color(0xFFFCA5A5),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          backgroundColor: const Color(0xFF451A1A),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 12, color: Color(0xFFFCA5A5)),
                        label: const Text(
                          'Retry',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: Color(0xFFFCA5A5),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: () {
                          ref.read(chatProvider.notifier).clearError();
                          ref.read(chatProvider.notifier).retryLastTurn();
                        },
                      ),
                      const SizedBox(width: 6),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          backgroundColor: const Color(0xFF451A1A),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                        ),
                        onPressed: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const SettingsScreen()),
                          );
                          ref.read(chatProvider.notifier).reloadModels();
                        },
                        child: const Text(
                          'Settings',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: Color(0xFFFCA5A5),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () {
                          ref.read(chatProvider.notifier).clearError();
                        },
                        child: Icon(Icons.close_rounded, size: 15, color: _CliColors.textMuted),
                      ),
                    ],
                  ),
                ),

              // 5. Message Stream View (Aider / Claude Code Flat Terminal Buffer with Global Selection)
              Expanded(
                child: chatState.messages.isEmpty
                    ? _buildEmptyState(chatState)
                    : Theme(
                        data: Theme.of(context).copyWith(
                          textSelectionTheme: TextSelectionThemeData(
                            selectionColor: _CliColors.accentGreen.withValues(alpha: 0.25),
                            selectionHandleColor: _CliColors.accentGreen,
                          ),
                        ),
                        child: SelectionArea(
                          key: ValueKey('selection_${chatState.currentSession?.id ?? "none"}'),
                          child: ListView.builder(
                            key: ValueKey('list_${chatState.currentSession?.id ?? "none"}'),
                            controller: _scrollController,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            itemCount: chatState.messages.length,
                            itemBuilder: (context, index) {
                              final msg = chatState.messages[index];
                              final isLast = index == chatState.messages.length - 1;
                              ChatMessage? precedingAssistant;
                              if (msg.role == MessageRole.tool) {
                                for (int j = index - 1; j >= 0; j--) {
                                  if (chatState.messages[j].role == MessageRole.assistant) {
                                    precedingAssistant = chatState.messages[j];
                                    break;
                                  }
                                }
                              }
                              return _buildTerminalMessage(
                                msg,
                                isLast: isLast,
                                isStreaming: chatState.isLoading && isLast,
                                precedingAssistant: precedingAssistant,
                              );
                            },
                          ),
                        ),
                      ),
              ),

              // 6. Staging Bar for Attachments (if staged or processing media)
              if (_selectedImages.isNotEmpty || _selectedDocuments.isNotEmpty || _isProcessingMedia)
                _buildAttachmentStagingBar(),

              // Floating Slash Command Palette Popover
              if (_showSlashCommands)
                _buildSlashCommandPalette(chatState),

              // 7. CLI Prompt Input Dock
              _buildPromptInputDock(chatState),
            ],
          ),

          // 8. Floating Jump-to-Bottom Indicator
          if (_showJumpToBottom)
            Positioned(
              right: 16,
              bottom: 80,
              child: FloatingActionButton.small(
                backgroundColor: _CliColors.surfaceElevated,
                foregroundColor: _CliColors.textPrimary,
                shape: CircleBorder(side: BorderSide(color: _CliColors.border)),
                tooltip: 'Jump to Latest Output',
                onPressed: _smoothScrollToBottom,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    const Icon(Icons.arrow_downward_rounded, size: 18),
                    if (chatState.isLoading)
                      Positioned(
                        top: 2,
                        right: 2,
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: _CliColors.accentGreen,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  // --- Top Tmux Statusline HUD (2-Layer Developer Terminal Architecture) ---
  Widget _buildCleanStatusline(ChatState chatState, String model, double tokenSaturation) {
    final cacheRate = chatState.lastCacheHitRate != null
        ? '${chatState.lastCacheHitRate!.toStringAsFixed(0)}%'
        : '0%';

    final int maxTokens = chatState.contextWindowLimit > 0 ? chatState.contextWindowLimit : 128000;
    final String currentTokensK = (chatState.totalEstimatedTokens / 1000).toStringAsFixed(1);
    final String maxTokensK = (maxTokens / 1000).toStringAsFixed(0);
    final String percentVal = (tokenSaturation * 100).toStringAsFixed(0);

    final statusColor = tokenSaturation > 0.85
        ? _CliColors.accentRed
        : (tokenSaturation > 0.6 ? _CliColors.accentAmber : _CliColors.accentGreen);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: _CliColors.surface,
        border: Border(bottom: BorderSide(color: _CliColors.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Layer 1: Session, Model & Engine Control Bar ──
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 5, 10, 4),
            child: Row(
              children: [
                // Persona Chip
                InkWell(
                  onTap: _showAgentPresetModal,
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 85),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: _CliColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: _CliColors.border),
                    ),
                    child: Text(
                      chatState.activePreset.name.toUpperCase(),
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        color: _CliColors.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 6),

                // Active Model Chip
                Flexible(
                  child: InkWell(
                    onTap: _showModelSelectorModal,
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: _CliColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: chatState.activeModel.isEmpty
                              ? _CliColors.accentAmber
                              : _CliColors.accentCyan.withValues(alpha: 0.6),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.memory_rounded,
                            size: 10,
                            color: chatState.activeModel.isEmpty ? _CliColors.accentAmber : _CliColors.accentCyan,
                          ),
                          const SizedBox(width: 3.5),
                          Flexible(
                            child: Text(
                              chatState.activeModel.isNotEmpty ? chatState.activeModel : 'set model',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: chatState.activeModel.isEmpty ? _CliColors.accentAmber : _CliColors.accentCyan,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),

                // Web Search Engine Chip
                InkWell(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (context) => const SettingsScreen(initialTabIndex: 2)),
                    );
                  },
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: _CliColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: chatState.activeSearchEngine.contains('set key')
                            ? _CliColors.accentAmber
                            : _CliColors.accentGreen.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.travel_explore_rounded,
                          size: 10,
                          color: chatState.activeSearchEngine.contains('set key')
                              ? _CliColors.accentAmber
                              : _CliColors.accentGreen,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          chatState.activeSearchEngine.contains('set key')
                              ? 'web:set key'
                              : 'web:${chatState.activeSearchEngine}',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 9.5,
                            fontWeight: FontWeight.bold,
                            color: chatState.activeSearchEngine.contains('set key')
                                ? _CliColors.accentAmber
                                : _CliColors.accentGreen,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const Spacer(),

                // Workspace Files Chip [ 📁 X files ]
                InkWell(
                  onTap: () => _showSessionWorkspaceExplorerModal(chatState),
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                    decoration: BoxDecoration(
                      color: _CliColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(
                        color: chatState.workspaceFilesCount > 0
                            ? _CliColors.accentCyan.withValues(alpha: 0.6)
                            : _CliColors.border,
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.folder_open_rounded,
                          size: 10,
                          color: chatState.workspaceFilesCount > 0
                              ? _CliColors.accentCyan
                              : _CliColors.textMuted,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '${chatState.workspaceFilesCount} files',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 9.0,
                            fontWeight: FontWeight.bold,
                            color: chatState.workspaceFilesCount > 0
                                ? _CliColors.accentCyan
                                : _CliColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),

                // Active Mode Badges
                if (chatState.anchoredCount > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: _CliColors.accentAmber.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: _CliColors.accentAmber, width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.push_pin_rounded, size: 9.5, color: _CliColors.accentAmber),
                        const SizedBox(width: 2.5),
                        Text(
                          '${chatState.anchoredCount}',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 9.0,
                            fontWeight: FontWeight.bold,
                            color: _CliColors.accentAmber,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                if (chatState.isDeepResearchMode) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: _CliColors.accentGreen.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: _CliColors.accentGreen, width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.biotech_rounded, size: 9.5, color: _CliColors.accentGreen),
                        const SizedBox(width: 2.5),
                        Text(
                          'DEEP',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 8.5,
                            fontWeight: FontWeight.bold,
                            color: _CliColors.accentGreen,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                ] else if (chatState.isShoppingMode) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: _CliColors.accentAmber.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: _CliColors.accentAmber, width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.shopping_bag_outlined, size: 9.5, color: _CliColors.accentAmber),
                        const SizedBox(width: 2.5),
                        Text(
                          'SHOP',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 8.5,
                            fontWeight: FontWeight.bold,
                            color: _CliColors.accentAmber,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                ],

                // Termux-style Persistent WakeLock Chip
                ValueListenableBuilder<bool>(
                  valueListenable: BackgroundLockService.persistentWakeLockNotifier,
                  builder: (context, isWakeLockActive, _) {
                    return GestureDetector(
                      onTap: () => _togglePersistentWakeLock(context),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: isWakeLockActive
                              ? const Color(0x33F59E0B)
                              : _CliColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(
                            color: isWakeLockActive
                                ? _CliColors.accentAmber
                                : _CliColors.border,
                            width: isWakeLockActive ? 1.0 : 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.bolt_rounded,
                              size: 9.5,
                              color: isWakeLockActive
                                  ? _CliColors.accentAmber
                                  : _CliColors.textMuted,
                            ),
                            const SizedBox(width: 2.5),
                            Text(
                              isWakeLockActive ? 'WAKELOCK' : 'LOCK',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 8.5,
                                fontWeight: FontWeight.bold,
                                color: isWakeLockActive
                                    ? _CliColors.accentAmber
                                    : _CliColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),

          // Divider between Layer 1 and Layer 2
          Container(
            height: 0.6,
            color: _CliColors.border.withValues(alpha: 0.5),
          ),

          // ── Layer 2: Real-time Telemetry & Metrics Bar ──
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 3.5, 10, 4),
            child: Row(
              children: [
                // Prominent Context Token Meter
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: statusColor,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  'ctx: ',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.0,
                    fontWeight: FontWeight.bold,
                    color: _CliColors.textMuted,
                  ),
                ),
                Text(
                  '${currentTokensK}k / ${maxTokensK}k',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.0,
                    fontWeight: FontWeight.bold,
                    color: _CliColors.textPrimary,
                  ),
                ),
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0.5),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(2.5),
                  ),
                  child: Text(
                    '$percentVal%',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9.0,
                      fontWeight: FontWeight.bold,
                      color: statusColor,
                    ),
                  ),
                ),

                const Spacer(),

                // Interactive Per-Model Effort / Variant Chip (Kilo-style Default Passthrough)
                Builder(
                  builder: (context) {
                    final eff = ThinkingTransform.normalizeEffort(chatState.activeEffort);
                    final effLabel = ThinkingTransform.shortLabel(eff);
                    final effColor = eff == 'default'
                        ? _CliColors.accentCyan
                        : (eff == 'none'
                            ? _CliColors.textMuted
                            : (eff == 'adaptive'
                                ? const Color(0xFFA78BFA)
                                : _CliColors.accentAmber));
                    return InkWell(
                      onTap: _showEffortSelectorModal,
                      onLongPress: () async {
                        final next = await ref.read(chatProvider.notifier).cycleModelEffort();
                        _showToast('Effort: ${ThinkingTransform.displayLabel(next)}');
                      },
                      borderRadius: BorderRadius.circular(3),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
                        decoration: BoxDecoration(
                          color: eff == 'default'
                              ? _CliColors.surfaceElevated
                              : effColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(
                            color: eff == 'default'
                                ? _CliColors.border
                                : effColor.withValues(alpha: 0.65),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.psychology_outlined,
                              size: 10,
                              color: effColor,
                            ),
                            const SizedBox(width: 2.5),
                            Text(
                              'effort:$effLabel',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 9.2,
                                fontWeight: FontWeight.bold,
                                color: effColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(width: 6),

                // Cache Telemetry
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: chatState.lastCacheHitRate != null && chatState.lastCacheHitRate! > 0
                        ? _CliColors.accentGreen.withValues(alpha: 0.15)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(
                      color: chatState.lastCacheHitRate != null && chatState.lastCacheHitRate! > 0
                          ? _CliColors.accentGreen.withValues(alpha: 0.4)
                          : Colors.transparent,
                      width: 0.6,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.bolt_rounded,
                        size: 10,
                        color: chatState.lastCacheHitRate != null && chatState.lastCacheHitRate! > 0
                            ? _CliColors.accentGreen
                            : _CliColors.textMuted,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        'cache: $cacheRate',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9.5,
                          fontWeight: chatState.lastCacheHitRate != null && chatState.lastCacheHitRate! > 0
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: chatState.lastCacheHitRate != null && chatState.lastCacheHitRate! > 0
                              ? _CliColors.accentGreen
                              : _CliColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // --- Staging Bar for Attachments ---
  Widget _buildAttachmentStagingBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: _CliColors.surface,
        border: Border(top: BorderSide(color: _CliColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ..._selectedDocuments.map((doc) {
                    IconData chipIcon;
                    Color chipColor;
                    switch (doc.fileType) {
                      case DocumentType.code:
                        chipIcon = Icons.code_rounded;
                        chipColor = const Color(0xFF38BDF8);
                        break;
                      case DocumentType.pdf:
                        chipIcon = Icons.picture_as_pdf_rounded;
                        chipColor = _CliColors.accentAmber;
                        break;
                      case DocumentType.image:
                        chipIcon = Icons.image_rounded;
                        chipColor = const Color(0xFFF472B6);
                        break;
                      case DocumentType.video:
                        chipIcon = Icons.movie_rounded;
                        chipColor = const Color(0xFFA78BFA);
                        break;
                      case DocumentType.audio:
                        chipIcon = Icons.audiotrack_rounded;
                        chipColor = const Color(0xFFFB923C);
                        break;
                      case DocumentType.archive:
                      case DocumentType.binary:
                        chipIcon = Icons.folder_zip_rounded;
                        chipColor = const Color(0xFF94A3B8);
                        break;
                      case DocumentType.document:
                        chipIcon = Icons.description_outlined;
                        chipColor = _CliColors.accentGreen;
                        break;
                    }

                    if (doc.fileType == DocumentType.video && doc.videoInfo != null) {
                      final v = doc.videoInfo!;
                      return InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            enableDrag: false,
                            backgroundColor: Colors.transparent,
                            builder: (_) => _VideoPreviewSheet(
                              fileName: doc.name,
                              filePath: doc.path,
                              sessionId: ref.read(chatProvider).currentSession?.id,
                              videoId: v.videoId,
                              durationMs: v.durationMs,
                              width: v.width,
                              height: v.height,
                              hasAudio: v.hasAudio,
                              mimeType: v.mimeType,
                              timestampsMs: v.keyframes.map((k) => k.timestampMs).toList(),
                              fileSizeLabel: doc.formattedSize,
                              videoMode: v.analysisModeLabel,
                            ),
                          );
                        },
                        borderRadius: BorderRadius.circular(4),
                        child: Container(
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                            color: _CliColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFFA78BFA).withValues(alpha: 0.7)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (v.thumbnailPath != null && File(v.thumbnailPath!).existsSync())
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(2),
                                  child: Image.file(
                                    File(v.thumbnailPath!),
                                    width: 24,
                                    height: 18,
                                    cacheWidth: 64,
                                    fit: BoxFit.cover,
                                  ),
                                )
                              else
                                Icon(chipIcon, size: 12, color: chipColor),
                              const SizedBox(width: 5),
                              Text(
                                '${doc.name} • ${v.formattedDuration} • ${doc.formattedSize}'
                                '${v.keyframes.isNotEmpty ? ' • ${v.keyframes.length}f' : ''}',
                                style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, color: _CliColors.textPrimary),
                              ),
                              const SizedBox(width: 6),
                              GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _selectedDocuments.remove(doc);
                                  });
                                },
                                child: Icon(Icons.close, size: 12, color: _CliColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    return Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: _CliColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: _CliColors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(chipIcon, size: 12, color: chipColor),
                          const SizedBox(width: 5),
                          Text(
                            '${doc.name} (${doc.formattedSize})',
                            style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textPrimary),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedDocuments.remove(doc);
                                if (doc.fileType == DocumentType.image) {
                                  _selectedImages.removeWhere((img) => img.path == doc.path);
                                }
                              });
                            },
                            child: Icon(Icons.close, size: 12, color: _CliColors.textMuted),
                          ),
                        ],
                      ),
                    );
                  }),
                  if (_isProcessingMedia)
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: _CliColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: const Color(0xFFA78BFA).withValues(alpha: 0.6)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 10,
                            height: 10,
                            child: CircularProgressIndicator(strokeWidth: 1.5, color: Color(0xFFA78BFA)),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Extracting video keyframes...',
                            style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, color: const Color(0xFFA78BFA)),
                          ),
                        ],
                      ),
                    ),
                  ..._selectedImages.map((img) => Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: _CliColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: _CliColors.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.image_outlined, size: 12, color: _CliColors.textSecondary),
                            const SizedBox(width: 5),
                            Text(
                              'IMAGE',
                              style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textPrimary),
                            ),
                            const SizedBox(width: 6),
                            GestureDetector(
                              onTap: () {
                                setState(() {
                                  _selectedImages.remove(img);
                                });
                              },
                              child: Icon(Icons.close, size: 12, color: _CliColors.textMuted),
                            ),
                          ],
                        ),
                      )),
                ],
              ),
            ),
          ),
          if (_selectedImages.isNotEmpty || _selectedDocuments.isNotEmpty)
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(40, 24),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _clearAllAttachments,
              child: Text(
                'Clear',
                style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.accentRed),
              ),
            ),
        ],
      ),
    );
  }

  // --- Interactive Slash Command Palette Popover ---
  static final List<_SlashCommandItem> _allSlashCommands = [
    _SlashCommandItem(
      command: '/deep',
      label: '/deep <topic>',
      description: 'Autonomous 4-phase investigative deep research',
      icon: Icons.biotech_rounded,
      color: _CliColors.accentGreen,
    ),
    _SlashCommandItem(
      command: '/shop',
      label: '/shop <item>',
      description: 'Marketplace price comparison & anti-fraud audit',
      icon: Icons.shopping_bag_outlined,
      color: _CliColors.accentAmber,
    ),
    _SlashCommandItem(
      command: '/compact',
      label: '/compact',
      description: 'Technical session compaction & distillation (-97%)',
      icon: Icons.compress_rounded,
      color: Color(0xFF38BDF8),
    ),
    _SlashCommandItem(
      command: '/model',
      label: '/model [name]',
      description: 'Switch active LLM model directly or open model picker',
      icon: Icons.memory_rounded,
      color: Color(0xFF38BDF8),
    ),
    _SlashCommandItem(
      command: '/effort',
      label: '/effort [level]',
      description: 'Set model thinking/effort variant (default, off, adaptive, low..max)',
      icon: Icons.psychology_outlined,
      color: Color(0xFFF59E0B),
    ),
    _SlashCommandItem(
      command: '/theme',
      label: '/theme [name]',
      description: 'Switch terminal CLI theme (dracula, nord, monokai, solarized, neon, etc.)',
      icon: Icons.palette_outlined,
      color: Color(0xFFF472B6),
    ),
    _SlashCommandItem(
      command: '/clear',
      label: '/clear',
      description: 'Start a fresh new chat session',
      icon: Icons.refresh_rounded,
      color: Color(0xFFA78BFA),
    ),
    _SlashCommandItem(
      command: '/help',
      label: '/help',
      description: 'Show terminal command guide & cheat sheet',
      icon: Icons.help_outline_rounded,
      color: _CliColors.textSecondary,
    ),
  ];

  Widget _buildSlashCommandPalette(ChatState chatState) {
    final inputPrefix = _textController.text.trim().toLowerCase();
    final matching = _allSlashCommands.where((cmd) => cmd.command.startsWith(inputPrefix) || inputPrefix == '/').toList();

    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 4),
      decoration: BoxDecoration(
        color: _CliColors.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _CliColors.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 8,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: _CliColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(7)),
              border: Border(bottom: BorderSide(color: _CliColors.border, width: 0.8)),
            ),
            child: Row(
              children: [
                Icon(Icons.terminal_rounded, size: 12, color: _CliColors.accentGreen),
                const SizedBox(width: 5),
                Text(
                  'COMMAND PALETTE',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                    color: _CliColors.textSecondary,
                    letterSpacing: 0.8,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () {
                    setState(() => _showSlashCommands = false);
                  },
                  child: Icon(Icons.close_rounded, size: 14, color: _CliColors.textMuted),
                ),
              ],
            ),
          ),
          if (matching.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                'No matching command. Available: /deep, /shop, /compact, /model, /effort, /theme, /clear, /help',
                style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
              ),
            )
          else
            ...matching.map((cmd) => InkWell(
              onTap: () => _executeSlashCommand(cmd.command),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Row(
                  children: [
                    Icon(cmd.icon, size: 14, color: cmd.color),
                    const SizedBox(width: 8),
                    Text(
                      cmd.label,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: cmd.color,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        cmd.description,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: _CliColors.textSecondary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            )),
        ],
      ),
    );
  }

  void _executeSlashCommand(String cmd) {
    HapticFeedback.selectionClick();
    setState(() => _showSlashCommands = false);

    switch (cmd) {
      case '/deep':
        _textController.text = '/deep ';
        _textController.selection = const TextSelection.collapsed(offset: 6);
        break;
      case '/shop':
        _textController.text = '/shop ';
        _textController.selection = const TextSelection.collapsed(offset: 6);
        break;
      case '/compact':
        _textController.clear();
        ref.read(chatProvider.notifier).compactCurrentSession();
        break;
      case '/model':
        _textController.clear();
        _showModelSelectorModal();
        break;
      case '/effort':
        _textController.clear();
        _showEffortSelectorModal();
        break;
      case '/theme':
        _textController.clear();
        _showThemeSelectorModal();
        break;
      case '/clear':
        _textController.clear();
        ref.read(chatProvider.notifier).createNewSession();
        break;
      case '/help':
        _textController.clear();
        _showHelpModal();
        break;
    }
  }

  void _showHelpModal() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _CliColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
        side: BorderSide(color: _CliColors.border),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 32,
                  height: 3,
                  decoration: BoxDecoration(
                    color: _CliColors.borderLight,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(Icons.terminal_rounded, size: 16, color: _CliColors.accentGreen),
                  SizedBox(width: 8),
                  Text(
                    'TERMINAL COMMAND GUIDE',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.textPrimary,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ..._allSlashCommands.map((cmd) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 90,
                      child: Text(
                        cmd.command,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: cmd.color,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        cmd.description,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: _CliColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              )),
            ],
          ),
        ),
      ),
    );
  }

  // --- CLI Prompt Input Dock ---
  Widget _buildPromptInputDock(ChatState chatState) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        decoration: BoxDecoration(
          color: _CliColors.background,
          border: Border(top: BorderSide(color: _CliColors.border)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              icon: Icon(Icons.add, color: _CliColors.textSecondary, size: 22),
              tooltip: 'Attach Image / Document',
              onPressed: _showAttachmentSheet,
            ),
            IconButton(
              icon: Icon(
                Icons.biotech_rounded,
                color: chatState.isDeepResearchMode ? _CliColors.accentGreen : _CliColors.textSecondary,
                size: 20,
              ),
              tooltip: chatState.isDeepResearchMode
                  ? 'Deep Research Active (Tap to toggle)'
                  : 'Enable Deep Research Mode',
              onPressed: () => ref.read(chatProvider.notifier).toggleDeepResearchMode(),
            ),
            IconButton(
              icon: Icon(
                Icons.shopping_bag_outlined,
                color: chatState.isShoppingMode ? _CliColors.accentAmber : _CliColors.textSecondary,
                size: 20,
              ),
              tooltip: chatState.isShoppingMode
                  ? 'Shopping Intel Active (Tap to toggle)'
                  : 'Enable Shopping & Marketplace Intel (/shop)',
              onPressed: () => ref.read(chatProvider.notifier).toggleShoppingMode(),
            ),
            const SizedBox(width: 2),
            Padding(
              padding: EdgeInsets.only(bottom: 10.0),
              child: Text(
                '>',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: _CliColors.accentGreen,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _textController,
                minLines: 1,
                maxLines: 5,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13.5,
                  color: _CliColors.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: chatState.isDeepResearchMode
                      ? '🔬 Deep Research prompt...'
                      : (chatState.isShoppingMode
                          ? '🛒 Shopping Intel prompt...'
                          : 'Type a prompt (/shop, /deep, /compact)...'),
                  hintStyle: TextStyle(fontFamily: 'monospace', color: _CliColors.textMuted, fontSize: 13),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                ),
                onSubmitted: (_) => _sendMessage(),
              ),
            ),
            const SizedBox(width: 6),
            if (chatState.isLoading)
              IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: _CliColors.accentRed,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.all(8),
                ),
                icon: const Icon(Icons.stop_rounded, color: Colors.white, size: 18),
                tooltip: 'Stop Generation',
                onPressed: () {
                  ref.read(chatProvider.notifier).stopGeneration();
                },
              )
            else
              IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: _CliColors.surfaceElevated,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(color: _CliColors.border),
                  ),
                  padding: const EdgeInsets.all(8),
                ),
                icon: Icon(Icons.arrow_upward_rounded, color: _CliColors.textPrimary, size: 18),
                tooltip: 'Send',
                onPressed: _sendMessage,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(ChatState chatState) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: _CliColors.border),
              color: _CliColors.surface,
            ),
            child: Icon(chatState.activePreset.icon, size: 28, color: _CliColors.textSecondary),
          ),
          const SizedBox(height: 12),
          Text(
            chatState.activePreset.name.toUpperCase(),
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 14,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.1,
              color: _CliColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40.0),
            child: Text(
              chatState.activePreset.description,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: _CliColors.textSecondary, height: 1.4),
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: _CliColors.border),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            icon: Icon(Icons.swap_horiz_rounded, size: 15, color: _CliColors.textSecondary),
            label: Text(
              'SWITCH PERSONA',
              style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textSecondary),
            ),
            onPressed: _showAgentPresetModal,
          ),
        ],
      ),
    );
  }

  // --- Flat CLI Terminal Message Dispatcher ---
  Widget _buildTerminalMessage(
    ChatMessage msg, {
    required bool isLast,
    required bool isStreaming,
    ChatMessage? precedingAssistant,
  }) {
    if (msg.isCompactedCheckpoint) {
      return _TerminalCompactedCheckpointBanner(message: msg);
    } else if (msg.role == MessageRole.tool) {
      return _CliToolMessage(
        message: msg,
        isExecuting: isStreaming,
        precedingAssistant: precedingAssistant,
      );
    } else if (msg.role == MessageRole.user) {
      return _CliUserMessage(
        message: msg,
        onReusePrompt: (prompt) {
          _textController.text = prompt;
          _textController.selection = TextSelection.fromPosition(
            TextPosition(offset: prompt.length),
          );
        },
        onDelete: () => ref.read(chatProvider.notifier).deleteMessage(msg.id),
        onToggleAnchor: () => ref.read(chatProvider.notifier).toggleMessageAnchor(msg.id),
        onForkFromHere: () async {
          final forked = await ref.read(chatProvider.notifier).forkSession(upToMessageId: msg.id);
          if (forked != null && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Forked to new branch: "${forked.title}"'),
                backgroundColor: _CliColors.accentGreen,
              ),
            );
          }
        },
      );
    } else {
      final activeModel = ref.watch(chatProvider).activeModel;
      return _CliAssistantMessage(
        message: msg,
        isStreaming: isStreaming,
        activeModel: activeModel,
        onRetry: isLast ? () => ref.read(chatProvider.notifier).retryLastTurn() : null,
        onToggleAnchor: () => ref.read(chatProvider.notifier).toggleMessageAnchor(msg.id),
        onForkFromHere: () async {
          final forked = await ref.read(chatProvider.notifier).forkSession(upToMessageId: msg.id);
          if (forked != null && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Forked to new branch: "${forked.title}"'),
                backgroundColor: _CliColors.accentGreen,
              ),
            );
          }
        },
      );
    }
  }
}

// =============================================================================
// TRUE AIDER / CLAUDE CODE CLI TERMINAL MESSAGE TILES (FLAT, NO BUBBLES)
// =============================================================================

// --- Slash Command Model ---
class _SlashCommandItem {
  final String command;
  final String label;
  final String description;
  final IconData icon;
  final Color color;

  const _SlashCommandItem({
    required this.command,
    required this.label,
    required this.description,
    required this.icon,
    required this.color,
  });
}

// --- Parsed Document Attachment Model ---
class _ParsedDocumentAttachment {
  final String fileName;
  final String? fileSize;
  final String? filePath;
  final String content;
  final bool isSampled;
  final String? videoId;
  final int durationMs;
  final int width;
  final int height;
  final bool hasAudio;
  final String? mimeType;
  final int frameCount;
  final List<int> timestampsMs;
  final String? videoMode;

  _ParsedDocumentAttachment({
    required this.fileName,
    this.fileSize,
    this.filePath,
    required this.content,
    this.isSampled = false,
    this.videoId,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.hasAudio = false,
    this.mimeType,
    this.frameCount = 0,
    this.timestampsMs = const [],
    this.videoMode,
  });

  static final RegExp _xmlRegex = RegExp(
    r'<attachment\s+([^>]*?)>([\s\S]*?)</attachment>',
    caseSensitive: false,
  );

  static final RegExp _legacyRegex = RegExp(
    r'\[ATTACHED FILE:\s*([^\r\n]+)\]\s*([\s\S]*?)\[END ATTACHED FILE\]',
    caseSensitive: false,
  );

  /// Robustly extracts all attachments from message content, leaving only clean user prompt text.
  /// Supports both standard XML tags `<attachment filename="...">` and legacy bracket delimiters.
  static ({String cleanPrompt, List<_ParsedDocumentAttachment> docs}) extractAttachments(String rawContent) {
    if (rawContent.isEmpty) {
      return (cleanPrompt: '', docs: const []);
    }

    final docs = <_ParsedDocumentAttachment>[];

    // 1. Match modern XML-style attachments <attachment filename="..." ...>...</attachment>
    var text = rawContent.replaceAllMapped(_xmlRegex, (match) {
      final attrs = match.group(1) ?? '';
      final fnMatch = RegExp(r'filename="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final sizeMatch = RegExp(r'size="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final pathMatch = RegExp(r'path="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final videoIdMatch = RegExp(r'videoId="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final durMatch = RegExp(r'durationMs="(\d+)"', caseSensitive: false).firstMatch(attrs);
      final wMatch = RegExp(r'width="(\d+)"', caseSensitive: false).firstMatch(attrs);
      final hMatch = RegExp(r'height="(\d+)"', caseSensitive: false).firstMatch(attrs);
      final audioMatch = RegExp(r'hasAudio="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final mimeMatch = RegExp(r'mimeType="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final framesMatch = RegExp(r'frames="(\d+)"', caseSensitive: false).firstMatch(attrs);
      final tsMatch = RegExp(r'timestamps="([^"]*)"', caseSensitive: false).firstMatch(attrs);
      final modeMatch = RegExp(r'mode="([^"]*)"', caseSensitive: false).firstMatch(attrs);

      final isSampledAttr = attrs.contains('sampled="true"');
      final fileName = fnMatch?.group(1)?.trim() ?? 'Document';
      final fileSize = sizeMatch?.group(1)?.trim();
      final filePath = pathMatch?.group(1)?.trim();
      final body = (match.group(2) ?? '').replaceAll('&lt;/attachment&gt;', '</attachment>');
      final isSampled = isSampledAttr || body.contains('Adaptive Sampled');

      final tsList = <int>[];
      final rawTs = tsMatch?.group(1)?.trim() ?? '';
      if (rawTs.isNotEmpty) {
        for (final part in rawTs.split(',')) {
          final v = int.tryParse(part.trim());
          if (v != null) tsList.add(v);
        }
      }

      docs.add(_ParsedDocumentAttachment(
        fileName: fileName.isNotEmpty ? fileName : 'Document',
        fileSize: fileSize,
        filePath: filePath,
        content: body.trim(),
        isSampled: isSampled,
        videoId: videoIdMatch?.group(1)?.trim(),
        durationMs: int.tryParse(durMatch?.group(1) ?? '') ?? 0,
        width: int.tryParse(wMatch?.group(1) ?? '') ?? 0,
        height: int.tryParse(hMatch?.group(1) ?? '') ?? 0,
        hasAudio: audioMatch?.group(1)?.toLowerCase() == 'true',
        mimeType: mimeMatch?.group(1)?.trim(),
        frameCount: int.tryParse(framesMatch?.group(1) ?? '') ?? tsList.length,
        timestampsMs: tsList,
        videoMode: modeMatch?.group(1)?.trim(),
      ));
      return '';
    });

    // 2. Match legacy bracket-style attachments [ATTACHED FILE: ...]...[END ATTACHED FILE]
    text = text.replaceAllMapped(_legacyRegex, (match) {
      final header = match.group(1)?.trim() ?? '';
      String fileName = header;
      String? fileSize;
      if (header.contains(' • ')) {
        final lastBulletIndex = header.lastIndexOf(' • ');
        fileName = header.substring(0, lastBulletIndex).trim();
        fileSize = header.substring(lastBulletIndex + 3).trim();
      }
      final body = match.group(2)?.trim() ?? '';
      final isSampled = body.contains('Adaptive Sampled');
      docs.add(_ParsedDocumentAttachment(
        fileName: fileName.isNotEmpty ? fileName : 'Document',
        fileSize: fileSize,
        content: body.trim(),
        isSampled: isSampled,
      ));
      return '';
    });

    return (cleanPrompt: text.trim(), docs: docs);
  }
}

// --- Terminal File Attachment Card (Clean UI Decoupled File View) ---
class _TerminalFileAttachmentCard extends StatelessWidget {
  final _ParsedDocumentAttachment doc;
  final String? sessionId;

  const _TerminalFileAttachmentCard({required this.doc, this.sessionId});

  (IconData, Color) _getIconAndColor() {
    final fileType = DocumentService.detectFileType(doc.fileName);
    switch (fileType) {
      case DocumentType.code:
        return (Icons.code_rounded, const Color(0xFF38BDF8));
      case DocumentType.pdf:
        return (Icons.picture_as_pdf_rounded, _CliColors.accentAmber);
      case DocumentType.image:
        return (Icons.image_rounded, const Color(0xFFF472B6));
      case DocumentType.video:
        return (Icons.movie_rounded, const Color(0xFFA78BFA));
      case DocumentType.audio:
        return (Icons.audiotrack_rounded, const Color(0xFFFB923C));
      case DocumentType.archive:
      case DocumentType.binary:
        return (Icons.folder_zip_rounded, const Color(0xFF94A3B8));
      case DocumentType.document:
        final ext = doc.fileName.contains('.') ? doc.fileName.split('.').last.toLowerCase() : '';
        if (ext == 'md' || ext == 'markdown') {
          return (Icons.description_rounded, const Color(0xFF818CF8));
        }
        return (Icons.text_snippet_rounded, _CliColors.accentGreen);
    }
  }

  void _showPreview(BuildContext context) {
    final (iconData, iconColor) = _getIconAndColor();
    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      backgroundColor: _CliColors.background,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        side: BorderSide(color: _CliColors.border),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.75,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          expand: false,
          builder: (context, scrollController) {
            return _DocumentPreviewSheetContent(
              doc: doc,
              iconData: iconData,
              iconColor: iconColor,
              scrollController: scrollController,
            );
          },
        );
      },
    );
  }

  void _openVideoPreview(BuildContext context) {
    HapticFeedback.selectionClick();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => _VideoPreviewSheet(
        fileName: doc.fileName,
        filePath: doc.filePath,
        sessionId: sessionId,
        videoId: doc.videoId,
        durationMs: doc.durationMs,
        width: doc.width,
        height: doc.height,
        hasAudio: doc.hasAudio,
        mimeType: doc.mimeType ?? VideoProcessorService.inferMimeType(doc.fileName),
        timestampsMs: doc.timestampsMs,
        fileSizeLabel: doc.fileSize,
        videoMode: doc.videoMode,
      ),
    );
  }

  Future<File?> _resolveThumbnailFile() async {
    if (sessionId == null || sessionId!.isEmpty || doc.videoId == null || doc.videoId!.isEmpty) {
      return null;
    }
    try {
      final cacheDir = await WorkspaceService.instance.getVideoCacheDir(sessionId!, doc.videoId!);
      final thumb = File(p.join(cacheDir.path, 'thumbnail.jpg'));
      if (await thumb.exists()) return thumb;
    } catch (_) {}
    return null;
  }

  Widget _buildVideoAttachmentCard(BuildContext context) {
    final durStr = doc.durationMs > 0 ? VideoProcessorService.formatDuration(doc.durationMs) : null;
    final resStr = (doc.width > 0 && doc.height > 0) ? '${doc.width}x${doc.height}' : null;
    final modeBadge = doc.videoMode == 'native'
        ? 'NATIVE MP4'
        : (doc.frameCount > 0 ? '${doc.frameCount} FRAMES' : 'VIDEO');

    final metaParts = <String>[
      ?durStr,
      ?resStr,
      ?doc.fileSize,
    ];

    return InkWell(
      onTap: () => _openVideoPreview(context),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6, left: 16),
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: _CliColors.surfaceElevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFA78BFA).withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FutureBuilder<File?>(
              future: _resolveThumbnailFile(),
              builder: (context, snap) {
                final thumbFile = snap.data;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: thumbFile != null
                          ? Image.file(
                              thumbFile,
                              width: 52,
                              height: 38,
                              cacheWidth: 120,
                              fit: BoxFit.cover,
                            )
                          : Container(
                              width: 52,
                              height: 38,
                              color: _CliColors.surface,
                              child: const Icon(Icons.movie_rounded, size: 18, color: Color(0xFFA78BFA)),
                            ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(
                        color: Color(0x99000000),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.play_arrow_rounded, size: 14, color: Colors.white),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    doc.fileName,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 5,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (metaParts.isNotEmpty)
                        Text(
                          metaParts.join(' • '),
                          style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: _CliColors.textSecondary),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0x26A78BFA),
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: const Color(0xFFA78BFA).withValues(alpha: 0.6), width: 0.6),
                        ),
                        child: Text(
                          modeBadge,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFFA78BFA),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: _CliColors.surface,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: _CliColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.play_circle_outline_rounded, size: 11, color: Color(0xFFA78BFA)),
                  const SizedBox(width: 3),
                  Text(
                    'play',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9.5,
                      color: _CliColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (DocumentService.detectFileType(doc.fileName) == DocumentType.video) {
      return _buildVideoAttachmentCard(context);
    }

    final (iconData, iconColor) = _getIconAndColor();

    final approxTokens = (doc.content.length / 4).round();
    final tokStr = approxTokens > 1000 ? '${(approxTokens / 1000).toStringAsFixed(1)}k' : '$approxTokens';

    return Container(
      margin: const EdgeInsets.only(bottom: 6, left: 16),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _CliColors.surfaceElevated,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: _CliColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(iconData, size: 14, color: iconColor),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '${doc.fileName} ${doc.fileSize != null ? '• ${doc.fileSize} ' : ''}• ~$tokStr tok${doc.isSampled ? ' • ⚡ sampled' : ''}',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                color: _CliColors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: () => _showPreview(context),
            borderRadius: BorderRadius.circular(3),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: _CliColors.surface,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: _CliColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.remove_red_eye_outlined, size: 10, color: _CliColors.textSecondary),
                  SizedBox(width: 3),
                  Text(
                    'preview',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9.5,
                      color: _CliColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- Interactive Document Preview Bottom Sheet Content ---
class _DocumentPreviewSheetContent extends StatefulWidget {
  final _ParsedDocumentAttachment doc;
  final IconData iconData;
  final Color iconColor;
  final ScrollController scrollController;

  const _DocumentPreviewSheetContent({
    required this.doc,
    required this.iconData,
    required this.iconColor,
    required this.scrollController,
  });

  @override
  State<_DocumentPreviewSheetContent> createState() => _DocumentPreviewSheetContentState();
}

class _DocumentPreviewSheetContentState extends State<_DocumentPreviewSheetContent> {
  late bool _renderMarkdown;
  bool _loadAll = false;
  bool _showFullRaw = false;

  @override
  void initState() {
    super.initState();
    final lower = widget.doc.fileName.toLowerCase();
    _renderMarkdown = lower.endsWith('.md') || lower.endsWith('.markdown');
  }

  @override
  Widget build(BuildContext context) {
    final lower = widget.doc.fileName.toLowerCase();
    final isMarkdownDoc = lower.endsWith('.md') || lower.endsWith('.markdown');

    final cachedFull = DocumentService.activeAttachedFiles[widget.doc.fileName] ??
        DocumentService.activeAttachedFiles[widget.doc.fileName.toLowerCase()];
    final hasFullRaw = widget.doc.isSampled && cachedFull != null && cachedFull != widget.doc.content;
    final activeText = (hasFullRaw && _showFullRaw) ? cachedFull : widget.doc.content;

    final totalLen = activeText.length;
    final isTruncated = !_loadAll && totalLen > 35000;
    final displayContent = isTruncated ? activeText.substring(0, 35000) : activeText;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(widget.iconData, size: 16, color: widget.iconColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.doc.fileName,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: _CliColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (hasFullRaw) ...[
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _showFullRaw = !_showFullRaw);
                  },
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: _showFullRaw ? const Color(0x3338BDF8) : _CliColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: _showFullRaw ? const Color(0xFF38BDF8) : _CliColors.border,
                        width: 0.8,
                      ),
                    ),
                    child: Text(
                      _showFullRaw ? 'Sample View' : 'Full Raw CSV',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: _showFullRaw ? const Color(0xFF38BDF8) : _CliColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
              if (isMarkdownDoc) ...[
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _renderMarkdown = !_renderMarkdown);
                  },
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: _renderMarkdown ? const Color(0x33818CF8) : _CliColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: _renderMarkdown ? const Color(0xFF818CF8) : _CliColors.border,
                        width: 0.8,
                      ),
                    ),
                    child: Text(
                      _renderMarkdown ? 'Markdown' : 'Raw Text',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: _renderMarkdown ? const Color(0xFF818CF8) : _CliColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
              _MorphingCopyButton(
                text: activeText,
                tooltip: 'Copy all document text',
              ),
              const SizedBox(width: 4),
              IconButton(
                icon: Icon(Icons.close_rounded, size: 18, color: _CliColors.textMuted),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          if (widget.doc.isSampled && !_showFullRaw) ...[
            Container(
              margin: const EdgeInsets.only(top: 6, bottom: 2),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0x2238BDF8),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: const Color(0xFF38BDF8), width: 0.8),
              ),
              child: Row(
                children: [
                  Icon(Icons.bolt_rounded, size: 12, color: Color(0xFF38BDF8)),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'Adaptive Sampled (5 head + 2 tail rows). Full dataset is active in memory for code_interpreter.',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: Color(0xFF38BDF8)),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            'Extracted Content (${widget.doc.fileSize ?? 'Local'}) • ~${(totalLen / 4).round()} tokens${isTruncated ? ' (Showing first 35k chars)' : ''}',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10.5,
              color: _CliColors.textMuted,
            ),
          ),
          const SizedBox(height: 10),
          Divider(color: _CliColors.border, height: 1),
          const SizedBox(height: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _CliColors.surface,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: _CliColors.border),
              ),
              child: SingleChildScrollView(
                controller: widget.scrollController,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_renderMarkdown)
                      MarkdownBody(
                        data: displayContent,
                        selectable: false,
                        extensionSet: md.ExtensionSet.gitHubFlavored,
                        onTapLink: (text, href, title) {
                          if (href != null && href.isNotEmpty) {
                            _openExternalUrl(context, href);
                          }
                        },
                        styleSheet: MarkdownStyleSheet(
                          p: TextStyle(fontSize: 13.0, height: 1.45, color: _CliColors.textPrimary),
                          h1: TextStyle(fontFamily: 'monospace', fontSize: 16, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                          h2: TextStyle(fontFamily: 'monospace', fontSize: 14.5, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                          h3: TextStyle(fontFamily: 'monospace', fontSize: 13.0, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                          code: TextStyle(fontFamily: 'monospace', backgroundColor: _CliColors.surfaceElevated, color: _CliColors.textPrimary, fontSize: 11.5),
                          codeblockDecoration: BoxDecoration(color: _CliColors.background, borderRadius: BorderRadius.circular(4), border: Border.all(color: _CliColors.border)),
                          blockquote: TextStyle(fontSize: 12.5, fontStyle: FontStyle.italic, color: _CliColors.textSecondary),
                        ),
                      )
                    else
                      SelectableText(
                        displayContent,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          color: _CliColors.textPrimary,
                          height: 1.4,
                        ),
                      ),
                    if (isTruncated) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: _CliColors.surfaceElevated,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: _CliColors.border),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline_rounded, size: 14, color: _CliColors.accentAmber),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Showing preview (~${(totalLen / 1024).toStringAsFixed(1)} KB total).',
                                style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                              ),
                            ),
                            InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _loadAll = true);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                                decoration: BoxDecoration(
                                  color: const Color(0x3322C55E),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: _CliColors.accentGreen, width: 0.8),
                                ),
                                child: Text(
                                  'Load Full File',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                    color: _CliColors.accentGreen,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- 1. User Message (Flat Terminal Input Line: "> prompt" + Quick Actions) ---
class _CliUserMessage extends StatelessWidget {
  final ChatMessage message;
  final ValueChanged<String>? onReusePrompt;
  final VoidCallback? onDelete;
  final VoidCallback? onToggleAnchor;
  final VoidCallback? onForkFromHere;

  const _CliUserMessage({
    required this.message,
    this.onReusePrompt,
    this.onDelete,
    this.onToggleAnchor,
    this.onForkFromHere,
  });

  void _showContextMenu(BuildContext context, String promptText) {
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: _CliColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
        side: BorderSide(color: _CliColors.border),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.symmetric(vertical: 8),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: _CliColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              ListTile(
                dense: true,
                leading: Icon(Icons.copy_rounded, size: 17, color: _CliColors.textPrimary),
                title: Text(
                  'Copy Prompt',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.textPrimary),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(text: promptText));
                  HapticFeedback.selectionClick();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Prompt copied.'), duration: Duration(seconds: 1)),
                  );
                },
              ),
              if (onToggleAnchor != null)
                ListTile(
                  dense: true,
                  leading: Icon(
                    message.isAnchored ? Icons.push_pin_outlined : Icons.push_pin_rounded,
                    size: 18,
                    color: _CliColors.accentAmber,
                  ),
                  title: Text(
                    message.isAnchored ? 'Unpin Context Anchor' : 'Pin to Context Anchor (Never Forget)',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.accentAmber),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onToggleAnchor!();
                  },
                ),
              if (onReusePrompt != null)
                ListTile(
                  dense: true,
                  leading: Icon(Icons.edit_note_rounded, size: 19, color: _CliColors.accentGreen),
                  title: Text(
                    'Edit in Input Dock',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.accentGreen),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onReusePrompt!(promptText);
                  },
                ),
              if (onForkFromHere != null)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.call_split_rounded, size: 18, color: Color(0xFF818CF8)),
                  title: const Text(
                    'Fork from here (New Branch)',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: Color(0xFF818CF8)),
                  ),
                  subtitle: Text(
                    'Branch conversation up to this turn into a fresh session',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, color: _CliColors.textMuted),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onForkFromHere!();
                  },
                ),
              if (onDelete != null)
                ListTile(
                  dense: true,
                  leading: Icon(Icons.delete_outline_rounded, size: 18, color: _CliColors.accentRed),
                  title: Text(
                    'Delete Turn',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: _CliColors.accentRed),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    onDelete!();
                  },
                ),
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final parsed = _ParsedDocumentAttachment.extractAttachments(message.content);
    final docs = parsed.docs;
    final cleanPrompt = parsed.cleanPrompt;

    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: GestureDetector(
        onLongPress: () => _showContextMenu(
          context,
          cleanPrompt.isNotEmpty ? cleanPrompt : (docs.isNotEmpty ? '' : message.content),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Context Anchor Indicator
            if (message.isAnchored) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(
                  color: const Color(0x22F59E0B),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: _CliColors.accentAmber, width: 0.8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.push_pin_rounded, size: 11, color: _CliColors.accentAmber),
                    SizedBox(width: 4),
                    Text(
                      'CONTEXT ANCHOR • NEVER FORGET',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        color: _CliColors.accentAmber,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            // Render decoupled file attachment cards
            if (docs.isNotEmpty) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: docs
                    .map((doc) => _TerminalFileAttachmentCard(
                          doc: doc,
                          sessionId: message.sessionId,
                        ))
                    .toList(),
              ),
            ],

            // Prompt Line: "> prompt"
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '> ',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: _CliColors.accentGreen,
                  ),
                ),
                Expanded(
                  child: cleanPrompt.isNotEmpty
                      ? Text(
                          cleanPrompt,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: _CliColors.textPrimary,
                            height: 1.35,
                          ),
                        )
                      : Text(
                          docs.isNotEmpty
                              ? '[Attached ${docs.length} document${docs.length > 1 ? 's' : ''}]'
                              : message.content,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12.5,
                            fontStyle: FontStyle.italic,
                            color: docs.isNotEmpty ? _CliColors.textMuted : _CliColors.textPrimary,
                          ),
                        ),
                ),
                const SizedBox(width: 6),
                // Timestamp
                Text(
                  '${message.timestamp.hour.toString().padLeft(2, '0')}:${message.timestamp.minute.toString().padLeft(2, '0')}',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: _CliColors.textMuted),
                ),
                const SizedBox(width: 4),
                // Quick Action: Copy Prompt
                _MorphingCopyButton(
                  text: cleanPrompt.isNotEmpty ? cleanPrompt : message.content,
                  tooltip: 'Copy prompt',
                ),
                if (onReusePrompt != null && cleanPrompt.isNotEmpty) ...[
                  IconButton(
                    icon: Icon(Icons.edit_note_rounded, size: 14, color: _CliColors.textMuted),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: 'Edit in dock',
                    onPressed: () => onReusePrompt!(cleanPrompt),
                  ),
                ],
              ],
            ),

            if (message.imagesBase64 != null && message.imagesBase64!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 18.0),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: message.imagesBase64!.map((b64) {
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Builder(
                        builder: (ctx) {
                          try {
                            final bytes = base64Decode(b64);
                            return Image.memory(
                              bytes,
                              width: 68,
                              height: 68,
                              cacheWidth: 150,
                              cacheHeight: 150,
                              fit: BoxFit.cover,
                              errorBuilder: (c, err, stack) => Container(
                                width: 68,
                                height: 68,
                                color: _CliColors.surfaceElevated,
                                child: Icon(Icons.broken_image, size: 20, color: _CliColors.textMuted),
                              ),
                            );
                          } catch (_) {
                            return Container(
                              width: 68,
                              height: 68,
                              color: _CliColors.surfaceElevated,
                              child: Icon(Icons.broken_image, size: 20, color: _CliColors.textMuted),
                            );
                          }
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// --- 1B. Session Compacted Checkpoint Divider Banner ---
class _TerminalCompactedCheckpointBanner extends StatefulWidget {
  final ChatMessage message;

  const _TerminalCompactedCheckpointBanner({required this.message});

  @override
  State<_TerminalCompactedCheckpointBanner> createState() => _TerminalCompactedCheckpointBannerState();
}

class _TerminalCompactedCheckpointBannerState extends State<_TerminalCompactedCheckpointBanner> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final prevTok = widget.message.checkpointPreviousTokens;
    final newTok = widget.message.checkpointNewTokens ?? widget.message.totalTokens;

    String tokenLabel = '';
    if (prevTok != null && newTok != null && prevTok > 0) {
      final prevStr = (prevTok >= 1000) ? '${(prevTok / 1000).toStringAsFixed(1)}k' : '$prevTok';
      final newStr = (newTok >= 1000) ? '${(newTok / 1000).toStringAsFixed(1)}k' : '$newTok';
      final percentSaved = ((1 - (newTok / prevTok)) * 100).clamp(0, 99).toStringAsFixed(0);
      tokenLabel = ' • $prevStr → $newStr tok (-$percentSaved%)';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Divider(color: _CliColors.border, thickness: 1)),
              const SizedBox(width: 8),
              InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _expanded = !_expanded;
                  });
                },
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _CliColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: const Color(0x88F59E0B)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.compress_rounded, size: 12, color: _CliColors.accentAmber),
                      const SizedBox(width: 5),
                      Text(
                        'SESSION COMPACTED$tokenLabel',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: _CliColors.accentAmber,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        _expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                        size: 14,
                        color: _CliColors.accentAmber,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: Divider(color: _CliColors.border, thickness: 1)),
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeInOutCubic,
            child: _expanded
                ? Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _CliColors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: _CliColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.fact_check_outlined, size: 13, color: _CliColors.accentAmber),
                            const SizedBox(width: 6),
                            Text(
                              'Distilled Session Checkpoint',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: _CliColors.accentAmber,
                              ),
                            ),
                            const Spacer(),
                            _MorphingCopyButton(
                              text: widget.message.checkpointSummary,
                              tooltip: 'Copy checkpoint summary',
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        MarkdownBody(
                          data: LatexMarkdownPreprocessor.process(widget.message.checkpointSummary),
                          selectable: false,
                          extensionSet: md.ExtensionSet.gitHubFlavored,
                          onTapLink: (text, href, title) {
                            if (href != null && href.isNotEmpty) {
                              _openExternalUrl(context, href);
                            }
                          },
                          builders: {
                            'code': _TerminalCodeBlockBuilder(),
                          },
                          styleSheet: MarkdownStyleSheet(
                            p: TextStyle(
                              fontSize: 12.0,
                              height: 1.4,
                              color: _CliColors.textSecondary,
                            ),
                            h3: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                              color: _CliColors.textPrimary,
                            ),
                            listBullet: TextStyle(
                              color: _CliColors.accentAmber,
                              fontSize: 12.0,
                            ),
                            code: TextStyle(
                              fontFamily: 'monospace',
                              backgroundColor: _CliColors.surfaceElevated,
                              color: _CliColors.textPrimary,
                              fontSize: 11.5,
                            ),
                            codeblockDecoration: BoxDecoration(
                              color: _CliColors.surface,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: _CliColors.border),
                            ),
                            codeblockPadding: EdgeInsets.zero,
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

// --- 2. Tool Execution Message (Claude Code Flat Tool Trace) ---
typedef _CliToolMessage = CliToolMessage;

class CliToolMessage extends StatefulWidget {
  final ChatMessage message;
  final bool isExecuting;
  final ChatMessage? precedingAssistant;

  const CliToolMessage({
    super.key,
    required this.message,
    this.isExecuting = false,
    this.precedingAssistant,
  });

  @override
  State<CliToolMessage> createState() => _CliToolMessageState();
}

class _CliToolMessageState extends State<CliToolMessage> {
  bool _expanded = false;
  bool _copiedCommand = false;
  bool _copiedOutput = false;

  @override
  Widget build(BuildContext context) {
    // 1. Resolve Tool Call Details
    String toolName = widget.message.primaryToolName ?? '';
    Map<String, dynamic> toolArgs = widget.message.primaryToolArguments ?? {};

    // Fallback: search preceding assistant message if toolCalls was not saved directly on toolMsg
    if (toolName.isEmpty && widget.precedingAssistant?.toolCalls != null) {
      final match = widget.precedingAssistant!.toolCalls!.firstWhere(
        (tc) => tc.id == widget.message.toolCallId,
        orElse: () => const ToolCall(id: '', name: '', arguments: {}),
      );
      if (match.name.isNotEmpty) {
        toolName = match.name;
        toolArgs = match.arguments;
      }
    }

    final rawId = widget.message.toolCallId ?? '';
    if (toolName.isEmpty) {
      if (rawId == 'code_interpreter' ||
          rawId.contains('code_interpreter') ||
          widget.message.content.contains('Console output:') ||
          widget.message.content.contains('Execution completed with no output') ||
          (widget.message.content.contains('Result:') && widget.message.content.contains('JavaScript'))) {
        toolName = 'code_interpreter';
      } else if (rawId.startsWith('web_search') ||
          widget.message.content.contains('Search results for') ||
          widget.message.content.contains('Tavily') ||
          widget.message.content.contains('Exa AI')) {
        toolName = 'web_search';
      } else if (rawId.startsWith('web_fetch') ||
          widget.message.content.contains('[ATTACHED FILE') ||
          widget.message.content.contains('Fetched URL')) {
        toolName = 'web_fetch';
      } else if (rawId.isNotEmpty) {
        toolName = rawId;
      } else {
        toolName = 'tool';
      }
    }

    // 2. Resolve Status & Error
    final content = widget.message.content.trim();
    final isError = content.startsWith('Error:') ||
        content.contains('Execution timed out') ||
        content.contains('Failed to execute') ||
        content.contains('[Error:');

    // 3. Resolve Intent Text
    String? intent;
    if (widget.precedingAssistant != null) {
      final assistantText = widget.precedingAssistant!.content.trim();
      if (assistantText.isNotEmpty) {
        final lines = assistantText.split('\n').where((l) => l.trim().isNotEmpty && !l.startsWith('#')).toList();
        if (lines.isNotEmpty) {
          final firstSentence = lines.first.trim();
          if (firstSentence.length > 140) {
            intent = '${firstSentence.substring(0, 140)}...';
          } else {
            intent = firstSentence;
          }
        }
      }
    }

    // Fallback intent if preceding assistant was empty
    if (intent == null || intent.isEmpty) {
      if (toolName == 'code_interpreter') {
        final code = toolArgs['code']?.toString() ?? '';
        final commentMatch = RegExp(r'^(?:\s*//\s*(.+?)$|\s*/\*\s*([\s\S]+?)\s*\*/)', multiLine: true).firstMatch(code);
        if (commentMatch != null) {
          final extracted = (commentMatch.group(1) ?? commentMatch.group(2) ?? '').trim();
          if (extracted.isNotEmpty) {
            intent = extracted.length > 120 ? '${extracted.substring(0, 120)}...' : extracted;
          }
        }
        intent ??= 'Mengeksekusi analisis JavaScript di sandbox lokal';
      } else if (toolName == 'web_search') {
        final q = toolArgs['query']?.toString() ?? '';
        intent = q.isNotEmpty ? 'Mencari web untuk "$q"' : 'Melakukan penelusuran web real-time';
      } else if (toolName == 'web_fetch') {
        final u = toolArgs['url']?.toString() ?? '';
        final q = toolArgs['query']?.toString().trim() ?? '';
        final off = toolArgs['offset']?.toString().trim() ?? '';
        if (u.isNotEmpty && q.isNotEmpty) {
          intent = 'Mencari "$q" di $u';
        } else if (u.isNotEmpty && off.isNotEmpty && off != '0') {
          intent = 'Melanjutkan membaca $u (offset: $off)';
        } else {
          intent = u.isNotEmpty ? 'Mengambil konten dari $u' : 'Mengekstrak halaman web';
        }
      } else if (toolName == 'write_file') {
        final p = toolArgs['path']?.toString() ?? '';
        intent = p.isNotEmpty ? 'Menyimpan berkas "$p" ke workspace lokal' : 'Menulis berkas ke workspace lokal';
      } else if (toolName == 'edit_file') {
        final p = toolArgs['path']?.toString() ?? '';
        intent = p.isNotEmpty ? 'Memperbarui berkas "$p" di workspace lokal' : 'Mengedit berkas workspace lokal';
      } else if (toolName == 'read_file') {
        final p = toolArgs['path']?.toString() ?? '';
        intent = p.isNotEmpty ? 'Membaca berkas "$p" dari workspace lokal' : 'Membaca berkas lokal';
      } else if (toolName == 'list_workspace_files') {
        intent = 'Memeriksa daftar berkas di workspace lokal';
      } else {
        intent = 'Menjalankan tool $toolName';
      }
    }

    // 4. Resolve Command / Input
    String? commandText;
    String commandBadge = 'input';
    if (toolName == 'code_interpreter' && toolArgs['code'] != null) {
      commandText = toolArgs['code'].toString().trim();
      commandBadge = 'javascript';
    } else if (toolName == 'web_search' && toolArgs['query'] != null) {
      commandText = toolArgs['query'].toString().trim();
      commandBadge = 'search';
    } else if (toolName == 'web_fetch' && toolArgs['url'] != null) {
      final urlText = toolArgs['url'].toString().trim();
      final q = toolArgs['query']?.toString().trim() ?? '';
      final off = toolArgs['offset']?.toString().trim() ?? '';
      if (q.isNotEmpty) {
        commandText = '$urlText\nquery: "$q"';
      } else if (off.isNotEmpty && off != '0') {
        commandText = '$urlText\noffset: $off';
      } else {
        commandText = urlText;
      }
      commandBadge = 'url';
    } else if (toolName == 'write_file' && toolArgs['path'] != null) {
      commandText = '// File: ${toolArgs['path']}\n${toolArgs['content'] ?? ''}';
      commandBadge = (toolArgs['path']?.toString().split('.').lastOrNull) ?? 'file';
    } else if (toolName == 'edit_file' && toolArgs['path'] != null) {
      commandText = '// Target: ${toolArgs['path']}\n<<<<<<< SEARCH\n${toolArgs['old_string'] ?? ''}\n=======\n${toolArgs['new_string'] ?? ''}\n>>>>>>> REPLACE';
      commandBadge = 'patch';
    } else if (toolArgs.isNotEmpty) {
      commandText = const JsonEncoder.withIndent('  ').convert(toolArgs);
      commandBadge = 'json';
    }

    // 5. Tool Icon & Color Theme
    IconData toolIcon = Icons.terminal_rounded;
    Color toolAccent = _CliColors.accentGreen;
    if (toolName == 'code_interpreter') {
      toolIcon = Icons.code_rounded;
      toolAccent = _CliColors.accentCyan;
    } else if (toolName == 'web_search') {
      toolIcon = Icons.search_rounded;
      toolAccent = _CliColors.accentPurple;
    } else if (toolName == 'web_fetch') {
      toolIcon = Icons.language_rounded;
      toolAccent = _CliColors.accentAmber;
    } else if (toolName == 'write_file') {
      toolIcon = Icons.note_add_rounded;
      toolAccent = _CliColors.accentGreen;
    } else if (toolName == 'edit_file') {
      toolIcon = Icons.edit_note_rounded;
      toolAccent = const Color(0xFF38BDF8);
    } else if (toolName == 'read_file' || toolName == 'list_workspace_files' || toolName == 'search_file') {
      toolIcon = Icons.folder_open_rounded;
      toolAccent = _CliColors.accentCyan;
    }

    final firstContentLine = content.split('\n').firstWhere((l) => l.trim().isNotEmpty, orElse: () => 'Done');
    final previewSnippet = firstContentLine.length > 85 ? '${firstContentLine.substring(0, 85)}...' : firstContentLine;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: _CliColors.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: widget.isExecuting
              ? _CliColors.accentGreen.withValues(alpha: 0.5)
              : isError
                  ? _CliColors.accentRed.withValues(alpha: 0.4)
                  : _CliColors.border,
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Bar (tap to toggle expanded)
          InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() {
                _expanded = !_expanded;
              });
            },
            borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  if (widget.isExecuting)
                    _BreathingDot(color: _CliColors.accentGreen, size: 9)
                  else if (isError)
                    Icon(Icons.error_outline_rounded, size: 13, color: _CliColors.accentRed)
                  else
                    Icon(Icons.check_circle_outline_rounded, size: 13, color: _CliColors.accentGreen),
                  const SizedBox(width: 7),

                  // Tool Badge Chip
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: toolAccent.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: toolAccent.withValues(alpha: 0.5), width: 0.7),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(toolIcon, size: 11, color: toolAccent),
                        const SizedBox(width: 4),
                        Text(
                          toolName,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            color: toolAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Status Chip
                  Text(
                    widget.isExecuting
                        ? 'Running...'
                        : isError
                            ? 'Failed'
                            : 'Completed',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: widget.isExecuting
                          ? _CliColors.accentGreen
                          : isError
                              ? _CliColors.accentRed
                              : _CliColors.textMuted,
                    ),
                  ),

                  const Spacer(),

                  // Inspect Evidence Button (for web search/fetch)
                  if (toolName == 'web_search' || toolName == 'web_fetch' || content.contains('http'))
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (ctx) => _EvidenceInspectorSheet(
                              content: widget.message.content,
                              toolLabel: 'tool: $toolName',
                            ),
                          );
                        },
                        borderRadius: BorderRadius.circular(4),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0x2238BDF8),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: const Color(0xFF38BDF8), width: 0.8),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.policy_outlined, size: 10, color: Color(0xFF38BDF8)),
                              SizedBox(width: 3),
                              Text(
                                'Evidence',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF38BDF8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Live Preview button for write_file and edit_file on visual artifacts (HTML / SVG / React)
                  if ((toolName == 'write_file' || toolName == 'edit_file') &&
                      ((toolArgs['path']?.toString().toLowerCase().endsWith('.html') == true) ||
                       (toolArgs['path']?.toString().toLowerCase().endsWith('.htm') == true) ||
                       (toolArgs['path']?.toString().toLowerCase().endsWith('.svg') == true) ||
                       (toolArgs['path']?.toString().toLowerCase().endsWith('.jsx') == true) ||
                       (toolArgs['path']?.toString().toLowerCase().endsWith('.tsx') == true)))
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InkWell(
                        onTap: () async {
                          HapticFeedback.selectionClick();
                          final path = toolArgs['path']?.toString().trim() ?? '';
                          String codeToPreview = '';
                          if (toolName == 'write_file' && toolArgs['content'] != null) {
                            codeToPreview = toolArgs['content'].toString();
                          }
                          if (codeToPreview.isEmpty && path.isNotEmpty) {
                            final sid = widget.message.sessionId;
                            if (sid != null && sid.isNotEmpty) {
                              try {
                                codeToPreview = await WorkspaceService.instance.readFile(sid, path);
                              } catch (_) {}
                            }
                          }
                          if (codeToPreview.isNotEmpty && context.mounted) {
                            final ext = path.toLowerCase().endsWith('.svg')
                                ? 'svg'
                                : (path.toLowerCase().endsWith('.jsx') || path.toLowerCase().endsWith('.tsx') ? 'jsx' : 'html');
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              enableDrag: false,
                              backgroundColor: Colors.transparent,
                              builder: (ctx) => _LiveArtifactSandboxSheet(code: codeToPreview, language: ext),
                            );
                          }
                        },
                        borderRadius: BorderRadius.circular(4),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0x3322C55E),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: _CliColors.accentGreen, width: 0.8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bolt_rounded, size: 10, color: _CliColors.accentGreen),
                              const SizedBox(width: 3),
                              Text(
                                'Live Preview',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.accentGreen,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Expand / Collapse Chevron
                  Icon(
                    _expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: _CliColors.textMuted,
                  ),
                ],
              ),
            ),
          ),

          // Intent Sub-Line
          if (intent.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 10, right: 10, bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '↳ ',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.accentGreen.withValues(alpha: 0.8),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      'Intent: $intent',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontStyle: FontStyle.italic,
                        color: _CliColors.textSecondary,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Divider if expanded
          if (_expanded)
            Divider(height: 1, color: _CliColors.border.withValues(alpha: 0.6)),

          // Body: Collapsed preview vs Expanded full view
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeInOutCubic,
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // --- Command / Input Box ---
                        if (commandText != null && commandText.isNotEmpty) ...[
                          Row(
                            children: [
                              Icon(Icons.terminal_rounded, size: 11, color: _CliColors.textMuted),
                              const SizedBox(width: 4),
                              Text(
                                '▼ Command (Input)',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.textSecondary,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: _CliColors.surfaceElevated,
                                  borderRadius: BorderRadius.circular(3),
                                  border: Border.all(color: _CliColors.border, width: 0.6),
                                ),
                                child: Text(
                                  commandBadge,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 9,
                                    color: _CliColors.textMuted,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              InkWell(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  Clipboard.setData(ClipboardData(text: commandText!));
                                  setState(() => _copiedCommand = true);
                                  Future.delayed(const Duration(milliseconds: 1500), () {
                                    if (mounted) setState(() => _copiedCommand = false);
                                  });
                                },
                                borderRadius: BorderRadius.circular(4),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  child: Text(
                                    _copiedCommand ? '✓ copied' : '⎘ copy',
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                      color: _copiedCommand ? _CliColors.accentGreen : _CliColors.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Container(
                            width: double.infinity,
                            constraints: const BoxConstraints(maxHeight: 220),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: _CliColors.background,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: _CliColors.border, width: 0.7),
                            ),
                            child: SingleChildScrollView(
                              child: SelectableText(
                                commandText,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10.5,
                                  color: _CliColors.textPrimary,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],

                        // --- Output / Result Box ---
                        Row(
                          children: [
                            Icon(
                              isError ? Icons.warning_amber_rounded : Icons.output_rounded,
                              size: 11,
                              color: isError ? _CliColors.accentRed : _CliColors.textMuted,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              isError ? '▲ Output (Error)' : '▲ Output (Result)',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: isError ? _CliColors.accentRed : _CliColors.textSecondary,
                              ),
                            ),
                            const Spacer(),
                            InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                Clipboard.setData(ClipboardData(text: content));
                                setState(() => _copiedOutput = true);
                                Future.delayed(const Duration(milliseconds: 1500), () {
                                  if (mounted) setState(() => _copiedOutput = false);
                                });
                              },
                              borderRadius: BorderRadius.circular(4),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                child: Text(
                                  _copiedOutput ? '✓ copied' : '⎘ copy',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                    color: _copiedOutput ? _CliColors.accentGreen : _CliColors.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Container(
                          width: double.infinity,
                          constraints: const BoxConstraints(maxHeight: 280),
                          padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: _CliColors.background,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: isError ? _CliColors.accentRed.withValues(alpha: 0.5) : _CliColors.border,
                                width: 0.7,
                              ),
                            ),
                          child: SingleChildScrollView(
                            child: SelectableText(
                              content,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                color: isError ? _CliColors.accentRed : _CliColors.textSecondary,
                                height: 1.35,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(left: 10, right: 10, bottom: 7),
                    child: Row(
                      children: [
                        Text(
                          '↳ ',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10,
                            color: _CliColors.textMuted,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            previewSnippet,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10,
                              color: isError ? _CliColors.accentRed : _CliColors.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'tap to view',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 9.5,
                            color: _CliColors.accentGreen.withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

// --- Assistant Content Blocks (Artifacts & Text Separation) ---
sealed class _AssistantContentBlock {}

class _TextContentBlock extends _AssistantContentBlock {
  final String text;
  _TextContentBlock(this.text);
}

class _ArtifactContentBlock extends _AssistantContentBlock {
  final String identifier;
  final String type;
  final String title;
  final String content;
  final bool isComplete;

  _ArtifactContentBlock({
    required this.identifier,
    required this.type,
    required this.title,
    required this.content,
    required this.isComplete,
  });
}

final RegExp _artifactXmlRegex = RegExp(
  r'<(?:antArtifact|artifact)\s+([^>]*?)>([\s\S]*?)(?:<\/(?:antArtifact|artifact)>|$)',
  caseSensitive: false,
);

List<_AssistantContentBlock> _parseAssistantContent(String rawContent) {
  if (!rawContent.contains('<antArtifact') && !rawContent.contains('<artifact')) {
    return [_TextContentBlock(rawContent)];
  }

  final blocks = <_AssistantContentBlock>[];
  int lastEnd = 0;

  for (final match in _artifactXmlRegex.allMatches(rawContent)) {
    if (match.start > lastEnd) {
      final preceding = rawContent.substring(lastEnd, match.start).trim();
      if (preceding.isNotEmpty) {
        blocks.add(_TextContentBlock(preceding));
      }
    }

    final attrString = match.group(1) ?? '';
    final body = match.group(2) ?? '';
    final fullMatch = match.group(0) ?? '';
    final isComplete = fullMatch.toLowerCase().contains('</antartifact>') ||
        fullMatch.toLowerCase().contains('</artifact>');

    final titleMatch = RegExp(r'title="([^"]*)"', caseSensitive: false).firstMatch(attrString);
    final typeMatch = RegExp(r'type="([^"]*)"', caseSensitive: false).firstMatch(attrString);
    final idMatch = RegExp(r'identifier="([^"]*)"', caseSensitive: false).firstMatch(attrString);

    final title = titleMatch?.group(1)?.trim() ?? '';
    final type = typeMatch?.group(1)?.trim() ?? '';
    final id = idMatch?.group(1)?.trim() ?? 'artifact';

    blocks.add(_ArtifactContentBlock(
      identifier: id,
      type: type,
      title: title.isNotEmpty ? title : id,
      content: body,
      isComplete: isComplete,
    ));

    lastEnd = match.end;
  }

  if (lastEnd < rawContent.length) {
    final trailing = rawContent.substring(lastEnd).trim();
    if (trailing.isNotEmpty) {
      blocks.add(_TextContentBlock(trailing));
    }
  }

  return blocks.isNotEmpty ? blocks : [_TextContentBlock(rawContent)];
}

// --- Terminal Artifact Box Widget (Claude Artifacts & File Deliverable Container) ---
class _TerminalArtifactBoxWidget extends StatefulWidget {
  final _ArtifactContentBlock artifact;
  final bool isStreaming;

  const _TerminalArtifactBoxWidget({
    required this.artifact,
    this.isStreaming = false,
  });

  @override
  State<_TerminalArtifactBoxWidget> createState() => _TerminalArtifactBoxWidgetState();
}

class _TerminalArtifactBoxWidgetState extends State<_TerminalArtifactBoxWidget> {
  bool _previewMarkdown = false;

  (IconData, Color, String) _getFormatDetails() {
    final titleLower = widget.artifact.title.toLowerCase();
    final typeLower = widget.artifact.type.toLowerCase();

    if (titleLower.endsWith('.md') || typeLower.contains('markdown')) {
      return (Icons.description_rounded, const Color(0xFF818CF8), 'Markdown');
    }
    if (titleLower.endsWith('.html') || titleLower.endsWith('.htm') || typeLower.contains('html')) {
      return (Icons.web_rounded, const Color(0xFFF97316), 'HTML');
    }
    if (titleLower.endsWith('.svg') || typeLower.contains('svg')) {
      return (Icons.brush_rounded, const Color(0xFFF472B6), 'SVG');
    }
    if (titleLower.endsWith('.py') || typeLower.contains('python')) {
      return (Icons.code_rounded, const Color(0xFF38BDF8), 'Python');
    }
    if (titleLower.endsWith('.dart')) {
      return (Icons.code_rounded, const Color(0xFF06B6D4), 'Dart');
    }
    if (titleLower.endsWith('.json') || typeLower.contains('json')) {
      return (Icons.data_object_rounded, const Color(0xFFFBBF24), 'JSON');
    }
    return (Icons.insert_drive_file_rounded, const Color(0xFF38BDF8), 'Artifact');
  }

  Future<void> _saveToFile() async {
    HapticFeedback.selectionClick();
    final title = widget.artifact.title.isNotEmpty ? widget.artifact.title : 'document.md';
    final bytes = Uint8List.fromList(utf8.encode(widget.artifact.content));
    String mime = 'text/plain';
    if (title.endsWith('.md')) {
      mime = 'text/markdown';
    } else if (title.endsWith('.html')) {
      mime = 'text/html';
    } else if (title.endsWith('.svg')) {
      mime = 'image/svg+xml';
    } else if (title.endsWith('.json')) {
      mime = 'application/json';
    }

    try {
      final savedUri = await FilePicker.saveFile(
        fileName: title,
        bytes: bytes,
        mimeType: mime,
        dialogTitle: 'Save File',
      );
      if (savedUri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('File saved to device: $title'),
            backgroundColor: _CliColors.accentGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save file: $e'),
            backgroundColor: _CliColors.accentRed,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final (iconData, iconColor, typeLabel) = _getFormatDetails();
    final titleLower = widget.artifact.title.toLowerCase();
    final typeLower = widget.artifact.type.toLowerCase();
    final isMarkdown = titleLower.endsWith('.md') || typeLower.contains('markdown');
    final isHtmlOrSvg = titleLower.endsWith('.html') ||
        titleLower.endsWith('.htm') ||
        titleLower.endsWith('.svg') ||
        typeLower.contains('html') ||
        typeLower.contains('svg');

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: _CliColors.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: _CliColors.border, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: _CliColors.surfaceElevated,
              borderRadius: BorderRadius.vertical(top: Radius.circular(5)),
              border: Border(
                bottom: BorderSide(color: _CliColors.border, width: 0.8),
              ),
            ),
            child: Row(
              children: [
                Icon(iconData, size: 14, color: iconColor),
                const SizedBox(width: 6),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          widget.artifact.title,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _CliColors.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: _CliColors.surface,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: _CliColors.border, width: 0.6),
                        ),
                        child: Text(
                          typeLabel,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 9,
                            color: _CliColors.textMuted,
                          ),
                        ),
                      ),
                      if (widget.isStreaming && !widget.artifact.isComplete) ...[
                        const SizedBox(width: 6),
                        _BreathingDot(color: _CliColors.accentGreen, size: 8),
                      ],
                    ],
                  ),
                ),
                // Action Buttons
                if (isHtmlOrSvg) ...[
                  InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      final isSvg = titleLower.endsWith('.svg') || typeLower.contains('svg');
                      showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        enableDrag: false,
                        backgroundColor: Colors.transparent,
                        builder: (ctx) => _LiveArtifactSandboxSheet(
                          code: widget.artifact.content,
                          language: isSvg ? 'svg' : 'html',
                        ),
                      );
                    },
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: const Color(0x22F97316),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: const Color(0xFFF97316), width: 0.8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.bolt_rounded, size: 12, color: Color(0xFFF97316)),
                          SizedBox(width: 3),
                          Text(
                            'Live Preview',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFF97316),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (isMarkdown) ...[
                  InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _previewMarkdown = !_previewMarkdown);
                    },
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        color: _previewMarkdown ? const Color(0x33818CF8) : _CliColors.surface,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: _previewMarkdown ? const Color(0xFF818CF8) : _CliColors.border,
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        _previewMarkdown ? 'Source' : 'Preview',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: _previewMarkdown ? const Color(0xFF818CF8) : _CliColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
                InkWell(
                  onTap: _saveToFile,
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: isMarkdown ? const Color(0x33818CF8) : const Color(0x2238BDF8),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: isMarkdown ? const Color(0xFF818CF8) : const Color(0xFF38BDF8),
                        width: 0.8,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.download_rounded,
                          size: 12,
                          color: isMarkdown ? const Color(0xFF818CF8) : const Color(0xFF38BDF8),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          isMarkdown
                              ? 'Save .md'
                              : 'Save .${widget.artifact.title.contains('.') ? widget.artifact.title.split('.').last : 'txt'}',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: isMarkdown ? const Color(0xFF818CF8) : const Color(0xFF38BDF8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                _TerminalCodeCopyButton(code: widget.artifact.content),
              ],
            ),
          ),
          // Body Area
          Container(
            padding: const EdgeInsets.all(12),
            child: _previewMarkdown
                ? MarkdownBody(
                    data: LatexMarkdownPreprocessor.process(widget.artifact.content),
                    selectable: false,
                    extensionSet: md.ExtensionSet.gitHubFlavored,
                    onTapLink: (text, href, title) {
                      if (href != null && href.isNotEmpty) {
                        _openExternalUrl(context, href);
                      }
                    },
                    builders: {
                      'code': _TerminalCodeBlockBuilder(),
                    },
                    styleSheet: MarkdownStyleSheet(
                      p: TextStyle(fontSize: 13.0, height: 1.45, color: _CliColors.textPrimary),
                      h1: TextStyle(fontFamily: 'monospace', fontSize: 16, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                      h2: TextStyle(fontFamily: 'monospace', fontSize: 14.5, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                      h3: TextStyle(fontFamily: 'monospace', fontSize: 13.0, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                      code: TextStyle(fontFamily: 'monospace', backgroundColor: _CliColors.surfaceElevated, color: _CliColors.textPrimary, fontSize: 11.5),
                    ),
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SelectableText(
                          widget.artifact.content.isNotEmpty ? widget.artifact.content : '(empty artifact)',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            color: _CliColors.textPrimary,
                            height: 1.4,
                          ),
                        ),
                      ),
                      if (widget.isStreaming && !widget.artifact.isComplete)
                        _BlinkingCursor(color: _CliColors.accentGreen),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// --- 3. Assistant Message (Flat Markdown Stream + Thinking + Token Telemetry) ---
class _CliAssistantMessage extends StatelessWidget {
  final ChatMessage message;
  final bool isStreaming;
  final VoidCallback? onRetry;
  final VoidCallback? onToggleAnchor;
  final VoidCallback? onForkFromHere;
  final String? activeModel;

  const _CliAssistantMessage({
    required this.message,
    this.isStreaming = false,
    this.onRetry,
    this.onToggleAnchor,
    this.onForkFromHere,
    this.activeModel,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Context Anchor Indicator
          if (message.isAnchored) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
              decoration: BoxDecoration(
                color: const Color(0x22F59E0B),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: _CliColors.accentAmber, width: 0.8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.push_pin_rounded, size: 11, color: _CliColors.accentAmber),
                  SizedBox(width: 4),
                  Text(
                    'CONTEXT ANCHOR • NEVER FORGET',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 9.5,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.accentAmber,
                      letterSpacing: 0.6,
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Extended Thinking Accordion (Flat)
          if (message.thinkingContent != null && message.thinkingContent!.isNotEmpty) ...[
            _TerminalThinkingBox(
              thinking: message.thinkingContent!,
              isStreaming: isStreaming && message.content.isEmpty,
            ),
            const SizedBox(height: 6),
          ],

          // Markdown Content Output (Flat, no card, no speech bubble)
          if (message.content.isNotEmpty) ...[
            Builder(
              builder: (ctx) {
                final blocks = _parseAssistantContent(message.content);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: blocks.map((block) {
                    if (block is _ArtifactContentBlock) {
                      return _TerminalArtifactBoxWidget(
                        artifact: block,
                        isStreaming: isStreaming && !block.isComplete,
                      );
                    } else if (block is _TextContentBlock) {
                      final isLastBlock = block == blocks.last;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: MarkdownBody(
                              data: LatexMarkdownPreprocessor.process(block.text),
                              selectable: false,
                              extensionSet: md.ExtensionSet.gitHubFlavored,
                              onTapLink: (text, href, title) {
                                if (href != null && href.isNotEmpty) {
                                  _openExternalUrl(context, href);
                                }
                              },
                              builders: {
                                'code': _TerminalCodeBlockBuilder(),
                              },
                              styleSheet: MarkdownStyleSheet(
                                p: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.45,
                                  color: _CliColors.textPrimary,
                                ),
                                h1: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.textPrimary,
                                ),
                                h2: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.textPrimary,
                                ),
                                h3: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.textPrimary,
                                ),
                                code: TextStyle(
                                  fontFamily: 'monospace',
                                  backgroundColor: _CliColors.surfaceElevated,
                                  color: _CliColors.textPrimary,
                                  fontSize: 12,
                                ),
                                codeblockDecoration: BoxDecoration(
                                  color: _CliColors.surface,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: _CliColors.border),
                                ),
                                codeblockPadding: EdgeInsets.zero,
                                blockquote: TextStyle(
                                  fontSize: 13.0,
                                  height: 1.45,
                                  fontStyle: FontStyle.italic,
                                  color: _CliColors.textSecondary,
                                ),
                                blockquoteDecoration: BoxDecoration(
                                  color: _CliColors.surfaceElevated,
                                  borderRadius: BorderRadius.only(
                                    topRight: Radius.circular(4),
                                    bottomRight: Radius.circular(4),
                                  ),
                                  border: Border(
                                    left: BorderSide(color: _CliColors.accentGreen, width: 3),
                                  ),
                                ),
                                blockquotePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                a: TextStyle(
                                  color: _CliColors.accentGreen,
                                  decoration: TextDecoration.underline,
                                  decorationColor: _CliColors.accentGreen,
                                ),
                                em: TextStyle(fontStyle: FontStyle.italic, color: _CliColors.textPrimary),
                                strong: TextStyle(fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                                del: TextStyle(decoration: TextDecoration.lineThrough, color: _CliColors.textMuted),
                                tableHead: TextStyle(
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.textPrimary,
                                  fontSize: 12.5,
                                ),
                                tableBody: TextStyle(
                                  fontFamily: 'monospace',
                                  color: _CliColors.textPrimary,
                                  fontSize: 12.0,
                                ),
                                tableBorder: TableBorder.all(
                                  color: _CliColors.border,
                                  width: 1,
                                ),
                                tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                tableCellsDecoration: BoxDecoration(
                                  color: _CliColors.surface,
                                ),
                                horizontalRuleDecoration: BoxDecoration(
                                  border: Border(
                                    top: BorderSide(color: _CliColors.border, width: 1),
                                  ),
                                ),
                                listBullet: TextStyle(
                                  color: _CliColors.textSecondary,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                          ),
                          if (isStreaming && isLastBlock)
                            _BlinkingCursor(color: _CliColors.accentGreen),
                        ],
                      );
                    }
                    return const SizedBox.shrink();
                  }).toList(),
                );
              },
            ),
          ] else if (message.thinkingContent == null || message.thinkingContent!.isEmpty)
            Row(
              children: [
                Text(
                  '...',
                  style: TextStyle(fontFamily: 'monospace', color: _CliColors.textMuted),
                ),
                if (isStreaming)
                  _BlinkingCursor(color: _CliColors.accentGreen),
              ],
            ),

          // Telemetry Footer (Always shown on every response!)
          const SizedBox(height: 6),
          _buildFooterTelemetry(context, message),
        ],
      ),
    );
  }

  Widget _buildFooterTelemetry(BuildContext context, ChatMessage msg) {
    final cacheInfo = (msg.cachedTokens != null && msg.cachedTokens! > 0)
        ? ' (cache: ${msg.cachedTokens} • ${msg.cacheHitRate?.toStringAsFixed(0) ?? '0'}%)'
        : '';

    final inTok = msg.inputTokens ?? 0;
    final outTok = msg.outputTokens ?? 0;
    final totalTok = msg.totalTokens ?? (inTok + outTok);
    final modelInfo = (activeModel != null && activeModel!.isNotEmpty)
        ? ' • $activeModel'
        : '';

    return Row(
      children: [
        Expanded(
          child: Text(
            'Tokens: $inTok in$cacheInfo • $outTok out • $totalTok total$modelInfo',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              color: (msg.cachedTokens != null && msg.cachedTokens! > 0)
                  ? _CliColors.accentGreen
                  : _CliColors.textMuted,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (onRetry != null) ...[
          InkWell(
            onTap: onRetry,
            borderRadius: BorderRadius.circular(3),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.refresh_rounded, size: 11, color: _CliColors.textMuted),
                  SizedBox(width: 3),
                  Text(
                    'retry',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      color: _CliColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (onToggleAnchor != null) ...[
          InkWell(
            onTap: onToggleAnchor,
            borderRadius: BorderRadius.circular(3),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    msg.isAnchored ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                    size: 11,
                    color: msg.isAnchored ? _CliColors.accentAmber : _CliColors.textMuted,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    msg.isAnchored ? 'anchored' : 'anchor',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      color: msg.isAnchored ? _CliColors.accentAmber : _CliColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (onForkFromHere != null) ...[
          InkWell(
            onTap: onForkFromHere,
            borderRadius: BorderRadius.circular(3),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.call_split_rounded, size: 11, color: Color(0xFF818CF8)),
                  SizedBox(width: 3),
                  Text(
                    'fork',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      color: Color(0xFF818CF8),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        _MorphingCopyButton(
          text: msg.content,
          tooltip: 'Copy response',
        ),
      ],
    );
  }
}

// --- Terminal Code Block with Direct Copy Button ---
class _TerminalCodeCopyButton extends StatefulWidget {
  final String code;

  const _TerminalCodeCopyButton({required this.code});

  @override
  State<_TerminalCodeCopyButton> createState() => _TerminalCodeCopyButtonState();
}

class _TerminalCodeCopyButtonState extends State<_TerminalCodeCopyButton> {
  bool _copied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.code));
    HapticFeedback.lightImpact();
    setState(() => _copied = true);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: _copy,
      borderRadius: BorderRadius.circular(3),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: _copied ? const Color(0x2222C55E) : _CliColors.surface,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(
            color: _copied ? _CliColors.accentGreen : _CliColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _copied ? Icons.check_rounded : Icons.copy_rounded,
              size: 11,
              color: _copied ? _CliColors.accentGreen : _CliColors.textSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              _copied ? 'copied!' : 'copy',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                fontWeight: _copied ? FontWeight.bold : FontWeight.normal,
                color: _copied ? _CliColors.accentGreen : _CliColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TerminalCodeBlockWidget extends StatelessWidget {
  final String code;
  final String language;

  const _TerminalCodeBlockWidget({
    required this.code,
    required this.language,
  });

  @override
  Widget build(BuildContext context) {
    final langLower = language.toLowerCase().trim();
    final trimmedCode = code.trim().toLowerCase();
    final isReactOrJsx = langLower == 'jsx' ||
        langLower == 'tsx' ||
        langLower == 'react' ||
        ((langLower == 'javascript' || langLower == 'js') &&
            (trimmedCode.contains('react') ||
                trimmedCode.contains('usestate') ||
                trimmedCode.contains('useeffect') ||
                trimmedCode.contains('createroot') ||
                trimmedCode.contains('<div') ||
                trimmedCode.contains('</')));

    final isArtifact = langLower == 'html' ||
        langLower == 'htm' ||
        langLower == 'svg' ||
        isReactOrJsx ||
        (langLower == 'xml' && trimmedCode.contains('<svg')) ||
        trimmedCode.startsWith('<!doctype html') ||
        trimmedCode.startsWith('<html') ||
        trimmedCode.startsWith('<svg');

    final isMermaid = langLower == 'mermaid' ||
        trimmedCode.startsWith('graph ') ||
        trimmedCode.startsWith('graph\n') ||
        trimmedCode.startsWith('flowchart ') ||
        trimmedCode.startsWith('flowchart\n') ||
        trimmedCode.startsWith('sequencediagram') ||
        trimmedCode.startsWith('classdiagram') ||
        trimmedCode.startsWith('statediagram') ||
        trimmedCode.startsWith('erdiagram') ||
        trimmedCode.startsWith('gantt') ||
        trimmedCode.startsWith('gitgraph') ||
        trimmedCode.startsWith('mindmap') ||
        trimmedCode.startsWith('pie title') ||
        trimmedCode.startsWith('journey');

    final isMarkdown = langLower == 'markdown' ||
        langLower == 'md' ||
        langLower.startsWith('markdown:') ||
        langLower.startsWith('md:');
    final isTxt = langLower == 'txt' || langLower == 'text';
    final canSaveAsFile = !isArtifact && !isMermaid && langLower.isNotEmpty && langLower != 'code';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top Header Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: _CliColors.surfaceElevated,
            border: Border(bottom: BorderSide(color: _CliColors.border, width: 1)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.code_rounded, size: 13, color: _CliColors.textSecondary),
                  const SizedBox(width: 5),
                  Text(
                    language.isNotEmpty ? language : 'code',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: _CliColors.textSecondary,
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isMermaid) ...[
                    InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          enableDrag: false,
                          backgroundColor: Colors.transparent,
                          builder: (ctx) => _LiveMermaidDiagramSheet(code: code),
                        );
                      },
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: const Color(0x3338BDF8),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFF38BDF8), width: 0.8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.account_tree_rounded, size: 12, color: Color(0xFF38BDF8)),
                            SizedBox(width: 3),
                            Text(
                              'View Diagram',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF38BDF8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (isArtifact) ...[
                    InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          enableDrag: false,
                          backgroundColor: Colors.transparent,
                          builder: (ctx) => _LiveArtifactSandboxSheet(code: code, language: language),
                        );
                      },
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: const Color(0x3322C55E),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: _CliColors.accentGreen, width: 0.8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.play_arrow_rounded, size: 12, color: _CliColors.accentGreen),
                            SizedBox(width: 3),
                            Text(
                              'Live Preview',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: _CliColors.accentGreen,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (canSaveAsFile) ...[
                    InkWell(
                      onTap: () => _saveCodeToFile(context, code, language),
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: isMarkdown
                              ? const Color(0x33818CF8)
                              : const Color(0x2238BDF8),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: isMarkdown
                                ? const Color(0xFF818CF8)
                                : const Color(0xFF38BDF8),
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.download_rounded,
                              size: 12,
                              color: isMarkdown
                                  ? const Color(0xFF818CF8)
                                  : const Color(0xFF38BDF8),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              isMarkdown
                                  ? 'Save .md'
                                  : isTxt
                                      ? 'Save .txt'
                                      : 'Save .${language.contains(':') ? language.split(':').first : language}',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: isMarkdown
                                    ? const Color(0xFF818CF8)
                                    : const Color(0xFF38BDF8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  _TerminalCodeCopyButton(code: code),
                ],
              ),
            ],
          ),
        ),
        // Code Text Body (wraps vertically without horizontal overflow)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: SelectableText(
            code,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.45,
              color: _CliColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }

  static String _extractFileName(String lang, String code) {
    final langLower = lang.toLowerCase().trim();
    // 1. Check if lang parameter specifies filename (e.g. markdown:laporan.md)
    if (langLower.contains(':')) {
      final candidate = lang.split(':').last.trim();
      if (candidate.isNotEmpty) return candidate;
    }
    // 2. Check if lang contains filename=
    if (langLower.contains('=')) {
      final candidate = lang.split('=').last.trim().replaceAll('"', '').replaceAll("'", '');
      if (candidate.isNotEmpty) return candidate;
    }
    // 3. Inspect first line for markdown heading or comment filename
    final lines = code.trim().split('\n');
    if (lines.isNotEmpty) {
      final first = lines.first.trim();
      if (first.startsWith('# ') && (langLower == 'markdown' || langLower == 'md')) {
        final title = first.substring(2).trim();
        final safe = title.replaceAll(RegExp(r'[^\w\s\-]'), '').trim().replaceAll(RegExp(r'\s+'), '_').toLowerCase();
        if (safe.isNotEmpty) return '$safe.md';
      }
      final fileCommentMatch = RegExp(r'(?://|#|<!--)\s*(?:filename|file):\s*([a-zA-Z0-9_\-\.]+)', caseSensitive: false).firstMatch(first);
      if (fileCommentMatch != null) {
        return fileCommentMatch.group(1)!;
      }
    }
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    String ext = 'md';
    if (langLower == 'markdown' || langLower == 'md') {
      ext = 'md';
    } else if (langLower == 'txt' || langLower == 'text') {
      ext = 'txt';
    } else if (langLower.isNotEmpty) {
      ext = langLower.contains(':') ? langLower.split(':').first : langLower;
    }
    return 'document_$timestamp.$ext';
  }

  static Future<void> _saveCodeToFile(BuildContext context, String code, String lang) async {
    HapticFeedback.selectionClick();
    final fileName = _extractFileName(lang, code);
    final bytes = Uint8List.fromList(utf8.encode(code));
    final langLower = lang.toLowerCase().trim();
    String mime = 'text/plain';
    if (langLower == 'markdown' || langLower == 'md' || fileName.endsWith('.md')) {
      mime = 'text/markdown';
    } else if (langLower == 'json' || fileName.endsWith('.json')) {
      mime = 'application/json';
    } else if (langLower == 'csv' || fileName.endsWith('.csv')) {
      mime = 'text/csv';
    }

    try {
      final savedUri = await FilePicker.saveFile(
        fileName: fileName,
        bytes: bytes,
        mimeType: mime,
        dialogTitle: 'Save File',
      );
      if (savedUri != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('File saved to device: $fileName'),
            backgroundColor: _CliColors.accentGreen,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save file: $e'),
            backgroundColor: _CliColors.accentRed,
          ),
        );
      }
    }
  }
}

// --- Live Interactive Artifacts Sandbox (Offline HTML/JS/CSS/SVG) ---
class _LiveArtifactSandboxSheet extends StatefulWidget {
  final String code;
  final String language;

  const _LiveArtifactSandboxSheet({
    required this.code,
    required this.language,
  });

  @override
  State<_LiveArtifactSandboxSheet> createState() => _LiveArtifactSandboxSheetState();
}

class _LiveArtifactSandboxSheetState extends State<_LiveArtifactSandboxSheet> {
  late final WebViewController _controller;
  final List<String> _consoleLogs = [];
  bool _showConsole = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _initWebView();
  }

  void _initWebView() {
    final cleanCode = widget.code;
    final langLower = widget.language.toLowerCase();
    final isSvg = langLower == 'svg' || cleanCode.trim().startsWith('<svg');

    final isReactSnippet = langLower == 'jsx' ||
        langLower == 'tsx' ||
        langLower == 'react' ||
        (!cleanCode.contains('<!DOCTYPE') &&
            !cleanCode.contains('<!doctype') &&
            !cleanCode.contains('<html') &&
            (cleanCode.contains('React.') ||
                cleanCode.contains('useState') ||
                cleanCode.contains('export default') ||
                cleanCode.contains('function App') ||
                cleanCode.contains('function Main')));

    final String htmlToLoad;
    if (isSvg) {
      htmlToLoad = '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=5.0, user-scalable=yes">
  <style>
    html, body {
      margin: 0;
      padding: 16px;
      background-color: #0F1117;
      display: flex;
      align-items: center;
      justify-content: center;
      min-height: 100vh;
      box-sizing: border-box;
      overflow: auto !important;
      -webkit-overflow-scrolling: touch !important;
      touch-action: pan-x pan-y pinch-zoom;
    }
    svg {
      max-width: 100%;
      height: auto;
    }
  </style>
</head>
<body>
  $cleanCode
</body>
</html>
''';
    } else {
      final attachedFilesJson = jsonEncode(DocumentService.activeAttachedFiles);

      // Detect which libraries are actually needed to avoid downloading MBs of unused scripts
      final needsBabel = isReactSnippet ||
          cleanCode.contains('type="text/babel"') ||
          langLower == 'jsx' ||
          langLower == 'tsx';

      final needsReact = needsBabel ||
          cleanCode.contains('React.') ||
          cleanCode.contains('ReactDOM') ||
          cleanCode.contains('useState(') ||
          cleanCode.contains('useEffect(') ||
          cleanCode.contains('useRef(') ||
          cleanCode.contains('useMemo(') ||
          cleanCode.contains('useCallback(');

      final needsChartJs = cleanCode.contains('Chart(') ||
          cleanCode.contains('new Chart') ||
          cleanCode.contains('chart.js') ||
          cleanCode.contains('Chart.register');

      final needsLucide = cleanCode.contains('lucide') || cleanCode.contains('data-lucide');

      // Only inject Tailwind if explicitly used, React snippet, or Tailwind classes present
      final alreadyHasTailwind = cleanCode.contains('tailwindcss.com');
      final needsTailwind = !alreadyHasTailwind &&
          (isReactSnippet ||
              cleanCode.contains('class="') ||
              cleanCode.contains("class='"));

      final scriptTags = StringBuffer();
      if (needsTailwind) {
        scriptTags.writeln('<!-- Tailwind CSS Play CDN -->\n<script src="https://cdn.tailwindcss.com"></script>');
      }
      if (needsLucide) {
        scriptTags.writeln('<!-- Lucide Icons -->\n<script src="https://unpkg.com/lucide@latest"></script>');
      }
      if (needsChartJs) {
        scriptTags.writeln('<!-- Chart.js Canvas -->\n<script src="https://cdn.jsdelivr.net/npm/chart.js"></script>');
      }
      if (needsReact) {
        scriptTags.writeln('<!-- React 18 & ReactDOM -->\n<script src="https://unpkg.com/react@18/umd/react.production.min.js"></script>');
        scriptTags.writeln('<script src="https://unpkg.com/react-dom@18/umd/react-dom.production.min.js"></script>');
      }
      if (needsBabel) {
        scriptTags.writeln('<!-- Babel Standalone for In-Browser JSX/TSX Compilation -->\n<script src="https://unpkg.com/@babel/standalone/babel.min.js"></script>');
      }

      final modernArtifactBundle = '''
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=5.0, user-scalable=yes">
$scriptTags
<style id="chatllm-injected-scroll-fix">
  html, body {
    width: 100%;
    min-height: 100%;
    margin: 0;
    padding: 0;
    touch-action: manipulation;
  }
</style>
<script>
(function(){
  // 1. Console interception
  var origLog = console.log, origErr = console.error, origWarn = console.warn;
  console.log = function(...args) {
    try { ChatLLMConsole.postMessage('[LOG] ' + args.join(' ')); } catch(_) {}
    origLog.apply(console, args);
  };
  console.error = function(...args) {
    try { ChatLLMConsole.postMessage('[ERR] ' + args.join(' ')); } catch(_) {}
    origErr.apply(console, args);
  };
  console.warn = function(...args) {
    try { ChatLLMConsole.postMessage('[WARN] ' + args.join(' ')); } catch(_) {}
    origWarn.apply(console, args);
  };

  // 2. Global Error Sniffer with non-intrusive UI error banner (prevent silent blank screen)
  window.addEventListener('error', function(e) {
    var msg = e && e.message ? e.message : String(e);
    try { ChatLLMConsole.postMessage('[ERR] ' + msg); } catch(_) {}
    if (document.body && !document.getElementById('chatllm-err-pill')) {
      var pill = document.createElement('div');
      pill.id = 'chatllm-err-pill';
      pill.style.cssText = 'position:fixed;bottom:10px;left:10px;right:10px;background:#dc2626;color:#ffffff;padding:8px 12px;border-radius:6px;font-size:11px;font-family:monospace;z-index:999999;box-shadow:0 4px 16px rgba(0,0,0,0.6);display:flex;justify-content:space-between;align-items:center;';
      pill.innerHTML = '<span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;margin-right:8px;">⚠️ ' + msg.replace(/</g, '&lt;') + '</span><span style="cursor:pointer;font-weight:bold;padding:2px 6px;background:rgba(0,0,0,0.25);border-radius:3px;" onclick="this.parentNode.remove()">✕</span>';
      document.body.appendChild(pill);
    }
  });
  window.addEventListener('unhandledrejection', function(e) {
    var reason = e && e.reason ? (e.reason.message || String(e.reason)) : 'Promise rejected';
    try { ChatLLMConsole.postMessage('[PROMISE ERR] ' + reason); } catch(_) {}
  });

  // 3. Bulletproof in-memory localStorage & sessionStorage Polyfill (Fixes SecurityError in sandboxed origin)
  function createMemStorage() {
    var store = {};
    return {
      getItem: function(k) { return Object.prototype.hasOwnProperty.call(store, k) ? store[k] : null; },
      setItem: function(k, v) { store[k] = String(v); },
      removeItem: function(k) { delete store[k]; },
      clear: function() { store = {}; },
      key: function(i) { return Object.keys(store)[i] || null; },
      get length() { return Object.keys(store).length; }
    };
  }
  var memLocal = createMemStorage();
  var memSession = createMemStorage();
  try {
    var testK = '__chatllm_test__';
    window.localStorage.setItem(testK, '1');
    window.localStorage.removeItem(testK);
  } catch(_) {
    try {
      Object.defineProperty(window, 'localStorage', { value: memLocal, configurable: true, writable: true });
      Object.defineProperty(globalThis, 'localStorage', { value: memLocal, configurable: true, writable: true });
    } catch(err) {
      try { window.localStorage = memLocal; } catch(_) {}
    }
  }
  try {
    var testS = '__chatllm_session_test__';
    window.sessionStorage.setItem(testS, '1');
    window.sessionStorage.removeItem(testS);
  } catch(_) {
    try {
      Object.defineProperty(window, 'sessionStorage', { value: memSession, configurable: true, writable: true });
      Object.defineProperty(globalThis, 'sessionStorage', { value: memSession, configurable: true, writable: true });
    } catch(err) {
      try { window.sessionStorage = memSession; } catch(_) {}
    }
  }

  // 4. Canvas ctx.ellipse Polyfill (Fixes crash on older Android WebViews when drawing ovals/birds)
  if (typeof CanvasRenderingContext2D !== 'undefined' && !CanvasRenderingContext2D.prototype.ellipse) {
    CanvasRenderingContext2D.prototype.ellipse = function(x, y, radiusX, radiusY, rotation, startAngle, endAngle, counterclockwise) {
      this.save();
      this.translate(x, y);
      this.rotate(rotation || 0);
      this.scale(radiusX, radiusY);
      this.arc(0, 0, 1, startAngle || 0, (endAngle !== undefined ? endAngle : 2 * Math.PI), !!counterclockwise);
      this.restore();
    };
  }

  // 5. AudioContext & requestAnimationFrame Mobile Compatibility
  if (typeof window !== 'undefined') {
    window.AudioContext = window.AudioContext || window.webkitAudioContext;
    window.requestAnimationFrame = window.requestAnimationFrame ||
      window.webkitRequestAnimationFrame ||
      window.mozRequestAnimationFrame ||
      function(cb) { return setTimeout(cb, 16); };
    window.cancelAnimationFrame = window.cancelAnimationFrame ||
      window.webkitCancelAnimationFrame ||
      window.mozCancelAnimationFrame ||
      function(id) { clearTimeout(id); };
  }

  // 6. Injected Attached Files & CSV Parsing Toolkit
  try {
    window.__attachedFiles = $attachedFilesJson;
    window.getAttachedFile = function(name) {
      if (!name) return null;
      if (window.__attachedFiles && window.__attachedFiles[name]) return window.__attachedFiles[name];
      var lower = String(name).toLowerCase().trim();
      for (var k in (window.__attachedFiles || {})) {
        var kLower = k.toLowerCase().trim();
        if (kLower === lower || kLower.endsWith('/' + lower) || kLower.endsWith('\\\\' + lower) || kLower.includes(lower) || lower.includes(kLower)) {
          return window.__attachedFiles[k];
        }
      }
      return null;
    };
    window.parseCsv = function(text, delimiter) {
      if (!text) return [];
      var lines = text.trim().split(/\\r?\\n/).filter(function(l) { return l.trim().length > 0; });
      if (lines.length === 0) return [];
      var delim = delimiter || (lines[0].includes('\\t') ? '\\t' : (lines[0].includes(';') && !lines[0].includes(',') ? ';' : ','));
      function parseRow(line) {
        var vals = [], cur = '', inQ = false;
        for (var i = 0; i < line.length; i++) {
          var c = line[i];
          if (c === '"') {
            if (inQ && i + 1 < line.length && line[i+1] === '"') { cur += '"'; i++; }
            else { inQ = !inQ; }
          } else if (c === delim && !inQ) {
            vals.push(cur.trim()); cur = '';
          } else { cur += c; }
        }
        vals.push(cur.trim());
        return vals;
      }
      var headers = parseRow(lines[0]);
      var result = [];
      for (var i = 1; i < lines.length; i++) {
        var row = parseRow(lines[i]);
        var obj = {};
        for (var j = 0; j < headers.length; j++) {
          var val = j < row.length ? row[j] : '';
          if (val !== '' && !isNaN(val)) {
            var num = Number(val);
            if (!isNaN(num)) val = num;
          }
          obj[headers[j]] = val;
        }
        result.push(obj);
      }
      return result;
    };

    window.loadAttachedFileIntoInput = function(fileName, inputSelector) {
      var input = document.querySelector(inputSelector || 'input[type="file"]');
      if (!input) return false;
      var fileKeys = Object.keys(window.__attachedFiles || {});
      var targetName = fileName || (fileKeys.length > 0 ? fileKeys[0] : null);
      if (!targetName) return false;
      var content = window.getAttachedFile(targetName);
      if (!content) return false;
      try {
        var blob = new Blob([content], { type: 'text/csv' });
        var file = new File([blob], targetName, { type: 'text/csv', lastModified: Date.now() });
        var dt = new DataTransfer();
        dt.items.add(file);
        input.files = dt.files;
        input.dispatchEvent(new Event('change', { bubbles: true }));
        input.dispatchEvent(new Event('input', { bubbles: true }));
        return true;
      } catch(e) {
        console.error('Failed to load file into input:', e);
        return false;
      }
    };
  } catch(_) {}

  window.addEventListener('DOMContentLoaded', function() {
    if (typeof lucide !== 'undefined' && lucide.createIcons) {
      try { lucide.createIcons(); } catch(_) {}
    }
    // Auto-feed attached file if input exists on page load
    setTimeout(function() {
      if (window.loadAttachedFileIntoInput) {
        window.loadAttachedFileIntoInput();
      }
    }, 450);
  });
})();
</script>
''';

      if (isReactSnippet) {
        var processedReactCode = cleanCode
            .replaceAll(RegExp(r'import\s+[\s\S]*?from\s+[\x22\x27][^\x22\x27]+[\x22\x27];?'), '')
            .replaceAll(RegExp(r'export\s+default\s+function\s+'), 'function ')
            .replaceAll(RegExp(r'export\s+default\s+'), '')
            .replaceAll(RegExp(r'export\s+const\s+'), 'const ')
            .replaceAll(RegExp(r'export\s+let\s+'), 'let ')
            .replaceAll(RegExp(r'export\s+var\s+'), 'var ');

        htmlToLoad = '''
<!DOCTYPE html>
<html>
<head>
  $modernArtifactBundle
</head>
<body class="bg-[#0F1117] text-slate-100 p-4 min-h-screen">
  <div id="root"></div>
  <script type="text/babel">
    const { useState, useEffect, useRef, useMemo, useCallback, createContext, useContext } = React;
    $processedReactCode

    window.addEventListener('DOMContentLoaded', function() {
      try {
        const comp = typeof App !== 'undefined' ? App :
          (typeof Main !== 'undefined' ? Main :
          (typeof Calculator !== 'undefined' ? Calculator :
          (typeof Dashboard !== 'undefined' ? Dashboard :
          (typeof Widget !== 'undefined' ? Widget : null))));
        if (comp && typeof ReactDOM !== 'undefined' && ReactDOM.createRoot) {
          const root = ReactDOM.createRoot(document.getElementById('root'));
          root.render(React.createElement(comp));
        }
      } catch(err) {
        console.error('React mounting error:', err);
      }
      if (typeof lucide !== 'undefined' && lucide.createIcons) {
        try { lucide.createIcons(); } catch(_) {}
      }
    });
  </script>
</body>
</html>
''';
      } else if (cleanCode.contains('<head>')) {
        htmlToLoad = cleanCode.replaceFirst('<head>', '<head>$modernArtifactBundle');
      } else if (cleanCode.contains('<html>')) {
        htmlToLoad = cleanCode.replaceFirst('<html>', '<html><head>$modernArtifactBundle</head>');
      } else {
        htmlToLoad = '''
<!DOCTYPE html>
<html>
<head>
  $modernArtifactBundle
</head>
<body style="margin:16px; font-family:sans-serif; background-color:#0F1117; color:#F1F5F9;">
$cleanCode
</body>
</html>
''';
      }
    }

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(_CliColors.background)
      ..enableZoom(true)
      ..addJavaScriptChannel(
        'ChatLLMConsole',
        onMessageReceived: (JavaScriptMessage msg) {
          if (mounted) {
            setState(() {
              _consoleLogs.add(msg.message);
            });
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (NavigationRequest request) {
            final url = request.url;
            if (url.startsWith('http://') ||
                url.startsWith('https://') ||
                url.startsWith('mailto:') ||
                url.startsWith('tel:')) {
              _openExternalUrl(context, url);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _isLoading = false);
          },
        ),
      );

    if (_controller.platform is AndroidWebViewController) {
      final androidController = _controller.platform as AndroidWebViewController;
      androidController.setAllowFileAccess(true);
      androidController.setAllowContentAccess(true);
      androidController.setOnShowFileSelector((FileSelectorParams params) async {
        try {
          FileType fileType = FileType.any;
          List<String>? allowedExtensions;

          if (params.acceptTypes.isNotEmpty) {
            final extensions = <String>[];
            for (final type in params.acceptTypes) {
              final cleaned = type.trim().toLowerCase();
              if (cleaned.startsWith('.')) {
                extensions.add(cleaned.substring(1));
              } else if (cleaned == 'text/csv' || cleaned.contains('csv')) {
                extensions.add('csv');
              } else if (cleaned.contains('json')) {
                extensions.add('json');
              } else if (cleaned.contains('pdf')) {
                extensions.add('pdf');
              } else if (cleaned.contains('tsv')) {
                extensions.add('tsv');
              }
            }
            if (extensions.isNotEmpty) {
              fileType = FileType.custom;
              allowedExtensions = extensions;
            }
          }

          final List<PlatformFile> files;
          if (params.mode == FileSelectorMode.openMultiple) {
            files = await FilePicker.pickFiles(
              type: fileType,
              allowedExtensions: allowedExtensions,
            );
          } else {
            final single = await FilePicker.pickFile(
              type: fileType,
              allowedExtensions: allowedExtensions,
            );
            files = single != null ? [single] : <PlatformFile>[];
          }

          if (files.isNotEmpty) {
            final uris = <String>[];
            for (final f in files) {
              if (f.path != null) {
                uris.add(Uri.file(f.path!).toString());
              }
            }
            return uris;
          }
        } catch (e) {
          debugPrint('LivePreview onShowFileSelector error: $e');
        }
        return <String>[];
      });
    }

    _controller.loadHtmlString(htmlToLoad, baseUrl: 'https://localhost/');
  }

  Future<void> _saveArtifactToFile() async {
    HapticFeedback.selectionClick();
    final isSvg = widget.language.toLowerCase() == 'svg' || widget.code.trim().startsWith('<svg');
    final ext = isSvg ? 'svg' : 'html';
    final mime = isSvg ? 'image/svg+xml' : 'text/html';
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final defaultFileName = 'artifact_$timestamp.$ext';
    final bytes = Uint8List.fromList(utf8.encode(widget.code));

    try {
      final savedUri = await FilePicker.saveFile(
        fileName: defaultFileName,
        bytes: bytes,
        mimeType: mime,
        dialogTitle: 'Save Artifact',
      );
      if (savedUri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Artifact saved to device: $defaultFileName'),
            backgroundColor: _CliColors.accentGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save artifact: $e'), backgroundColor: _CliColors.accentRed),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;

    return Container(
      height: screenHeight * 0.90,
      decoration: BoxDecoration(
        color: _CliColors.surfaceElevated,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(
          top: BorderSide(color: _CliColors.border, width: 1),
          left: BorderSide(color: _CliColors.border, width: 1),
          right: BorderSide(color: _CliColors.border, width: 1),
        ),
      ),
      child: Column(
        children: [
          // Drag handle & Header
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 16, right: 16, bottom: 8),
            child: Column(
              children: [
                Center(
                  child: Container(
                    width: 32,
                    height: 3,
                    decoration: BoxDecoration(
                      color: _CliColors.borderLight,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0x3322C55E),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: _CliColors.accentGreen, width: 0.8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.bolt_rounded, size: 12, color: _CliColors.accentGreen),
                          const SizedBox(width: 3),
                          Text(
                            widget.language.toUpperCase().isEmpty ? 'ARTIFACT' : widget.language.toUpperCase(),
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: _CliColors.accentGreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Live Sandbox',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: _CliColors.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    // Console toggle
                    IconButton(
                      icon: Icon(
                        Icons.terminal_rounded,
                        size: 18,
                        color: _consoleLogs.isNotEmpty ? _CliColors.accentAmber : _CliColors.textSecondary,
                      ),
                      tooltip: 'Console Logs (${_consoleLogs.length})',
                      onPressed: () {
                        setState(() => _showConsole = !_showConsole);
                        HapticFeedback.selectionClick();
                      },
                    ),
                    // Save to device via SAF
                    IconButton(
                      icon: Icon(Icons.download_rounded, size: 18, color: _CliColors.textSecondary),
                      tooltip: 'Save to Device (SAF)',
                      onPressed: _saveArtifactToFile,
                    ),
                    // Reload
                    IconButton(
                      icon: Icon(Icons.refresh_rounded, size: 18, color: _CliColors.textSecondary),
                      tooltip: 'Reload Sandbox',
                      onPressed: () {
                        setState(() {
                          _isLoading = true;
                          _consoleLogs.clear();
                        });
                        _initWebView();
                        HapticFeedback.selectionClick();
                      },
                    ),
                    // Close
                    IconButton(
                      icon: Icon(Icons.close_rounded, size: 19, color: _CliColors.textSecondary),
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                if (DocumentService.activeAttachedFiles.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: _CliColors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0x3322C55E), width: 0.8),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.attach_file_rounded, size: 13, color: _CliColors.accentGreen),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Attached: ${DocumentService.activeAttachedFiles.keys.first}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10.5,
                              color: _CliColors.textSecondary,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () async {
                            HapticFeedback.lightImpact();
                            await _controller.runJavaScript(
                              'if (window.loadAttachedFileIntoInput) { window.loadAttachedFileIntoInput(); }',
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: const Text('Attached file loaded into preview input!'),
                                  duration: const Duration(seconds: 1),
                                  backgroundColor: _CliColors.accentGreen,
                                ),
                              );
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0x3322C55E),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: _CliColors.accentGreen, width: 0.8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.bolt_rounded, size: 11, color: _CliColors.accentGreen),
                                const SizedBox(width: 3),
                                Text(
                                  'Feed Input',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: _CliColors.accentGreen,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          Divider(height: 1, color: _CliColors.border),
          // WebView Body
          Expanded(
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
                  child: WebViewWidget(
                    controller: _controller,
                    gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                      Factory<OneSequenceGestureRecognizer>(
                        () => EagerGestureRecognizer(),
                      ),
                    },
                  ),
                ),
                if (_isLoading)
                  Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _CliColors.accentGreen,
                    ),
                  ),
                // Console Drawer Overlay
                if (_showConsole)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 180,
                    child: Container(
                      decoration: BoxDecoration(
                        color: _CliColors.background,
                        border: Border(top: BorderSide(color: _CliColors.border, width: 1)),
                      ),
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'CONSOLE OUTPUT',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.accentAmber,
                                ),
                              ),
                              InkWell(
                                onTap: () => setState(() => _consoleLogs.clear()),
                                child: Text(
                                  'Clear',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10,
                                    color: _CliColors.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Expanded(
                            child: _consoleLogs.isEmpty
                                ? Text(
                                    'No console messages emitted.',
                                    style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                                  )
                                : ListView.builder(
                                    itemCount: _consoleLogs.length,
                                    itemBuilder: (context, i) => Text(
                                      _consoleLogs[i],
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 10.5,
                                        color: _consoleLogs[i].contains('[ERR]')
                                            ? _CliColors.accentRed
                                            : _CliColors.textPrimary,
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// --- Live Interactive Mermaid Diagram Sheet ---
class _LiveMermaidDiagramSheet extends StatefulWidget {
  final String code;

  const _LiveMermaidDiagramSheet({required this.code});

  @override
  State<_LiveMermaidDiagramSheet> createState() => _LiveMermaidDiagramSheetState();
}

class _LiveMermaidDiagramSheetState extends State<_LiveMermaidDiagramSheet> {
  late final WebViewController _controller;
  bool _isLoading = true;
  double _zoomLevel = 1.0;

  @override
  void initState() {
    super.initState();
    _initWebView();
  }

  void _initWebView() {
    final sanitizedCode = widget.code.trim();

    final htmlContent = '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=5.0, user-scalable=yes">
  <script src="https://cdn.jsdelivr.net/npm/mermaid@10.9.1/dist/mermaid.min.js"></script>
  <style>
    body {
      margin: 0;
      padding: 24px;
      background-color: #0F1117;
      color: #F1F5F9;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      min-height: 100vh;
      box-sizing: border-box;
      touch-action: pan-x pan-y pinch-zoom;
    }
    .mermaid {
      background-color: #161922;
      border: 1px solid #262C3D;
      border-radius: 8px;
      padding: 16px;
      max-width: 100%;
      overflow: auto;
      text-align: center;
    }
    svg {
      max-width: 100% !important;
      height: auto !important;
    }
  </style>
</head>
<body>
  <div class="mermaid" id="diagram">
$sanitizedCode
  </div>
  <script>
    try {
      mermaid.initialize({
        startOnLoad: true,
        theme: 'dark',
        themeVariables: {
          darkMode: true,
          background: '#161922',
          primaryColor: '#1E293B',
          primaryTextColor: '#F1F5F9',
          primaryBorderColor: '#22C55E',
          lineColor: '#38BDF8',
          secondaryColor: '#0F1117',
          tertiaryColor: '#1E2230',
          fontSize: '13px'
        }
      });
    } catch(err) {
      document.body.innerHTML += '<div style="color:#EF4444; font-family:monospace; margin-top:16px;">Render error: ' + err.message + '</div>';
    }
  </script>
</body>
</html>
''';

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(_CliColors.background)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted) setState(() => _isLoading = false);
          },
        ),
      )
      ..loadHtmlString(htmlContent);
  }

  void _adjustZoom(double factor) {
    setState(() {
      _zoomLevel = (_zoomLevel * factor).clamp(0.5, 3.0);
    });
    _controller.runJavaScript("document.body.style.zoom = '$_zoomLevel';");
  }

  Future<void> _saveDiagram() async {
    HapticFeedback.selectionClick();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final defaultFileName = 'diagram_$timestamp.mmd';
    final bytes = Uint8List.fromList(utf8.encode(widget.code));

    try {
      final savedUri = await FilePicker.saveFile(
        fileName: defaultFileName,
        bytes: bytes,
        mimeType: 'text/plain',
        dialogTitle: 'Save Mermaid Diagram',
      );
      if (savedUri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Diagram saved to device: $defaultFileName'),
            backgroundColor: _CliColors.accentGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save diagram: $e'), backgroundColor: _CliColors.accentRed),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;

    return Container(
      height: screenHeight * 0.90,
      decoration: BoxDecoration(
        color: _CliColors.surfaceElevated,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(
          top: BorderSide(color: _CliColors.border, width: 1),
          left: BorderSide(color: _CliColors.border, width: 1),
          right: BorderSide(color: _CliColors.border, width: 1),
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 16, right: 16, bottom: 8),
            child: Column(
              children: [
                Center(
                  child: Container(
                    width: 32,
                    height: 3,
                    decoration: BoxDecoration(
                      color: _CliColors.borderLight,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0x3338BDF8),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: const Color(0xFF38BDF8), width: 0.8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.account_tree_rounded, size: 12, color: Color(0xFF38BDF8)),
                          SizedBox(width: 3),
                          Text(
                            'MERMAID',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF38BDF8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Diagram Canvas',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: _CliColors.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: Icon(Icons.zoom_in_rounded, size: 18, color: _CliColors.textSecondary),
                      tooltip: 'Zoom In',
                      onPressed: () => _adjustZoom(1.25),
                    ),
                    IconButton(
                      icon: Icon(Icons.zoom_out_rounded, size: 18, color: _CliColors.textSecondary),
                      tooltip: 'Zoom Out',
                      onPressed: () => _adjustZoom(0.8),
                    ),
                    IconButton(
                      icon: Icon(Icons.download_rounded, size: 18, color: _CliColors.textSecondary),
                      tooltip: 'Save to Device (SAF)',
                      onPressed: _saveDiagram,
                    ),
                    IconButton(
                      icon: Icon(Icons.refresh_rounded, size: 18, color: _CliColors.textSecondary),
                      tooltip: 'Reload Diagram',
                      onPressed: () {
                        setState(() {
                          _isLoading = true;
                          _zoomLevel = 1.0;
                        });
                        _initWebView();
                        HapticFeedback.selectionClick();
                      },
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, size: 19, color: _CliColors.textSecondary),
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, color: _CliColors.border),
          Expanded(
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
                  child: WebViewWidget(
                    controller: _controller,
                    gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                      Factory<OneSequenceGestureRecognizer>(
                        () => EagerGestureRecognizer(),
                      ),
                    },
                  ),
                ),
                if (_isLoading)
                  const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF38BDF8),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// --- Evidence & Citation Inspector Model & Sheet ---
class _EvidenceItem {
  final int index;
  final String title;
  final String url;
  final String domain;
  final String snippet;
  final int estimatedTokens;

  _EvidenceItem({
    required this.index,
    required this.title,
    required this.url,
    required this.domain,
    required this.snippet,
    required this.estimatedTokens,
  });
}

class _EvidenceInspectorSheet extends StatefulWidget {
  final String content;
  final String toolLabel;

  const _EvidenceInspectorSheet({
    required this.content,
    required this.toolLabel,
  });

  @override
  State<_EvidenceInspectorSheet> createState() => _EvidenceInspectorSheetState();
}

class _EvidenceInspectorSheetState extends State<_EvidenceInspectorSheet> {
  final TextEditingController _searchController = TextEditingController();
  List<_EvidenceItem> _allItems = [];

  @override
  void initState() {
    super.initState();
    _parseEvidence();
  }

  void _parseEvidence() {
    final raw = widget.content;
    final items = <_EvidenceItem>[];

    final regex = RegExp(
      r'(\d+)\.\s+\*\*(.*?)\*\*(?:\r?\n\s*URL:\s*([^\r\n]+))?(?:\r?\n\s*Content:\s*([\s\S]*?))(?=\r?\n\s*\d+\.\s+\*\*|$)',
    );

    final matches = regex.allMatches(raw);
    if (matches.isNotEmpty) {
      for (final m in matches) {
        final idx = int.tryParse(m.group(1) ?? '') ?? (items.length + 1);
        final title = (m.group(2) ?? 'Source $idx').trim();
        final url = (m.group(3) ?? '').trim();
        final snippet = (m.group(4) ?? '').trim();
        String domain = '';
        if (url.isNotEmpty) {
          domain = Uri.tryParse(url)?.host ?? '';
        }

        items.add(_EvidenceItem(
          index: idx,
          title: title,
          url: url,
          domain: domain,
          snippet: snippet,
          estimatedTokens: (snippet.length / 3.8).ceil(),
        ));
      }
    } else {
      final urlMatch = RegExp(r'https?://[^\s\)\]]+').firstMatch(raw);
      final url = urlMatch?.group(0) ?? '';
      String domain = '';
      if (url.isNotEmpty) {
        domain = Uri.tryParse(url)?.host ?? '';
      }
      items.add(_EvidenceItem(
        index: 1,
        title: domain.isNotEmpty ? domain : 'Extracted Context',
        url: url,
        domain: domain,
        snippet: raw.trim(),
        estimatedTokens: (raw.length / 3.8).ceil(),
      ));
    }

    _allItems = items;
  }

  List<_EvidenceItem> get _filteredItems {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _allItems;
    return _allItems.where((item) {
      return item.title.toLowerCase().contains(query) ||
          item.domain.toLowerCase().contains(query) ||
          item.snippet.toLowerCase().contains(query);
    }).toList();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final filtered = _filteredItems;
    final totalTokens = _allItems.fold<int>(0, (sum, item) => sum + item.estimatedTokens);

    return Container(
      height: screenHeight * 0.88,
      decoration: BoxDecoration(
        color: _CliColors.surfaceElevated,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(
          top: BorderSide(color: _CliColors.border, width: 1),
          left: BorderSide(color: _CliColors.border, width: 1),
          right: BorderSide(color: _CliColors.border, width: 1),
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 16, right: 16, bottom: 8),
            child: Column(
              children: [
                Center(
                  child: Container(
                    width: 32,
                    height: 3,
                    decoration: BoxDecoration(
                      color: _CliColors.borderLight,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0x3338BDF8),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: const Color(0xFF38BDF8), width: 0.8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.policy_outlined, size: 12, color: Color(0xFF38BDF8)),
                          SizedBox(width: 3),
                          Text(
                            'EVIDENCE',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF38BDF8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${_allItems.length} Sources • ~${(totalTokens / 1000).toStringAsFixed(1)}k tok',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _CliColors.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: Icon(Icons.copy_all_rounded, size: 18, color: _CliColors.textSecondary),
                      tooltip: 'Copy all sources summary',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: widget.content));
                        HapticFeedback.selectionClick();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('All evidence sources copied to clipboard'),
                            backgroundColor: _CliColors.accentGreen,
                          ),
                        );
                      },
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, size: 19, color: _CliColors.textSecondary),
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _searchController,
                  style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Search cited facts & domains...',
                    hintStyle: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                    prefixIcon: Icon(Icons.search, size: 15, color: _CliColors.textMuted),
                    filled: true,
                    fillColor: _CliColors.surface,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: _CliColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: _CliColors.border),
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: _CliColors.border),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      'No matching evidence sources.',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textMuted),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: filtered.length,
                    itemBuilder: (context, idx) {
                      final item = filtered[idx];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _CliColors.surface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: _CliColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '#${item.index}',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: _CliColors.accentGreen,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                if (item.domain.isNotEmpty) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: _CliColors.surfaceElevated,
                                      borderRadius: BorderRadius.circular(3),
                                      border: Border.all(color: _CliColors.border),
                                    ),
                                    child: Text(
                                      item.domain,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF38BDF8),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Text(
                                  '~${item.estimatedTokens} tok',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 9.5,
                                    color: _CliColors.textMuted,
                                  ),
                                ),
                                const Spacer(),
                                _MorphingCopyButton(
                                  text: item.snippet,
                                  tooltip: 'Copy quote',
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              item.title,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: _CliColors.textPrimary,
                              ),
                            ),
                            if (item.url.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              InkWell(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  _openExternalUrl(context, item.url);
                                },
                                onLongPress: () {
                                  Clipboard.setData(ClipboardData(text: item.url));
                                  HapticFeedback.lightImpact();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('URL copied: ${item.url}')),
                                  );
                                },
                                child: Text(
                                  item.url,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 10,
                                    color: _CliColors.accentGreen,
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: _CliColors.surfaceElevated,
                                border: Border(left: BorderSide(color: _CliColors.accentGreen, width: 2)),
                              ),
                              child: Text(
                                item.snippet,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  color: _CliColors.textSecondary,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _TerminalCodeBlockBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => false;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final hasLanguage = element.attributes['class']?.startsWith('language-') ?? false;
    final isMultiLine = element.textContent.contains('\n');

    // If pure inline code without newline and without language attribute, let default inline markdown style handle it
    if (!hasLanguage && !isMultiLine) {
      return null;
    }

    String language = '';
    final className = element.attributes['class'] ?? '';
    if (className.startsWith('language-')) {
      language = className.substring('language-'.length).trim();
    }

    var codeText = element.textContent;
    if (codeText.endsWith('\n')) {
      codeText = codeText.substring(0, codeText.length - 1);
    }

    return _TerminalCodeBlockWidget(
      code: codeText,
      language: language,
    );
  }
}

// --- Terminal Thinking Box (Claude Code style accordion with smooth transition) ---
class _TerminalThinkingBox extends StatefulWidget {
  final String thinking;
  final bool isStreaming;

  const _TerminalThinkingBox({
    required this.thinking,
    this.isStreaming = false,
  });

  @override
  State<_TerminalThinkingBox> createState() => _TerminalThinkingBoxState();
}

class _TerminalThinkingBoxState extends State<_TerminalThinkingBox> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() {
              _expanded = !_expanded;
            });
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2.0),
            child: Row(
              children: [
                if (widget.isStreaming)
                  _BreathingDot(color: _CliColors.accentAmber, size: 9)
                else
                  Text(
                    _expanded ? '▼ ' : '▶ ',
                    style: TextStyle(fontSize: 10, color: _CliColors.accentAmber),
                  ),
                Text(
                  'Thought process',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: _CliColors.accentAmber,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _expanded ? '(tap to collapse)' : '(tap to expand)',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: _CliColors.textMuted),
                ),
                const Spacer(),
                _MorphingCopyButton(
                  text: widget.thinking,
                  tooltip: 'Copy reasoning trace',
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeInOutCubic,
          child: _expanded
              ? Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4, bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          widget.thinking,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            fontStyle: FontStyle.italic,
                            color: Color(0xFFD4D4D8),
                            height: 1.35,
                          ),
                        ),
                      ),
                      if (widget.isStreaming)
                        _BlinkingCursor(color: _CliColors.accentAmber),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

// --- Reusable CLI Animation Widgets ---
class _BlinkingCursor extends StatefulWidget {
  final Color? color;
  const _BlinkingCursor({this.color});

  @override
  State<_BlinkingCursor> createState() => _BlinkingCursorState();
}

class _BlinkingCursorState extends State<_BlinkingCursor> with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 530),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _controller,
      child: Text(
        ' █',
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 13,
          fontWeight: FontWeight.w900,
          color: widget.color ?? _CliColors.accentGreen,
        ),
      ),
    );
  }
}

class _BreathingDot extends StatefulWidget {
  final Color? color;
  final double size;
  const _BreathingDot({this.color, this.size = 10});

  @override
  State<_BreathingDot> createState() => _BreathingDotState();
}

class _BreathingDotState extends State<_BreathingDot> with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1.0).animate(_controller),
      child: Text(
        '● ',
        style: TextStyle(fontSize: widget.size, color: widget.color ?? _CliColors.accentGreen),
      ),
    );
  }
}

class _MorphingCopyButton extends StatefulWidget {
  final String text;
  final String? tooltip;
  const _MorphingCopyButton({required this.text, this.tooltip});

  @override
  State<_MorphingCopyButton> createState() => _MorphingCopyButtonState();
}

class _MorphingCopyButtonState extends State<_MorphingCopyButton> {
  bool _copied = false;

  void _copy() {
    HapticFeedback.selectionClick();
    Clipboard.setData(ClipboardData(text: widget.text));
    setState(() => _copied = true);
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: _copied
            ? Icon(Icons.check_rounded, key: ValueKey('check'), size: 13, color: _CliColors.accentGreen)
            : Icon(Icons.copy_rounded, key: ValueKey('copy'), size: 12, color: _CliColors.textMuted),
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(),
      tooltip: widget.tooltip ?? (_copied ? 'Copied!' : 'Copy to clipboard'),
      onPressed: _copy,
    );
  }
}

// --- Terminal Drawer ---
class _TerminalDrawer extends StatefulWidget {
  final List<ChatSession> sessions;
  final String? currentSessionId;
  final Function(String id) onSessionSelect;
  final Function(String id) onSessionDelete;
  final Function(String id)? onSessionFork;
  final VoidCallback onNewChat;

  const _TerminalDrawer({
    required this.sessions,
    required this.currentSessionId,
    required this.onSessionSelect,
    required this.onSessionDelete,
    this.onSessionFork,
    required this.onNewChat,
  });

  @override
  State<_TerminalDrawer> createState() => _TerminalDrawerState();
}

class _TerminalDrawerState extends State<_TerminalDrawer> {
  final TextEditingController _searchController = TextEditingController();

  List<ChatSession> _getFilteredSessions() {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return widget.sessions;
    return widget.sessions.where((s) => s.title.toLowerCase().contains(query)).toList();
  }

  Map<String, List<ChatSession>> _groupSessions(List<ChatSession> list) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final sevenDaysAgo = today.subtract(const Duration(days: 7));

    final Map<String, List<ChatSession>> groups = {
      'TODAY': [],
      'PREVIOUS 7 DAYS': [],
      'OLDER': [],
    };

    for (final s in list) {
      if (s.updatedAt.isAfter(today)) {
        groups['TODAY']!.add(s);
      } else if (s.updatedAt.isAfter(sevenDaysAgo)) {
        groups['PREVIOUS 7 DAYS']!.add(s);
      } else {
        groups['OLDER']!.add(s);
      }
    }

    return groups;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _getFilteredSessions();
    final grouped = _groupSessions(filtered);

    return Drawer(
      backgroundColor: _CliColors.background,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
              child: Row(
                children: [
                  Text(
                    'SESSIONS',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.textPrimary,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.add_rounded, color: _CliColors.textPrimary, size: 20),
                    tooltip: 'New Chat',
                    onPressed: widget.onNewChat,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 4.0),
              child: TextField(
                controller: _searchController,
                style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Search sessions...',
                  hintStyle: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.textMuted),
                  prefixIcon: Icon(Icons.search, size: 15, color: _CliColors.textMuted),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: Icon(Icons.clear, size: 14, color: _CliColors.textMuted),
                          onPressed: () {
                            setState(() {
                              _searchController.clear();
                            });
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: _CliColors.surface,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: BorderSide(color: _CliColors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: BorderSide(color: _CliColors.border),
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(height: 6),
            Divider(color: _CliColors.border, height: 1),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        'No matching sessions.',
                        style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _CliColors.textMuted),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      children: [
                        for (final entry in grouped.entries) ...[
                          if (entry.value.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                              child: Text(
                                entry.key,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.textMuted,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                            for (final s in entry.value) ...[
                              _buildSessionItem(s),
                            ],
                          ],
                        ],
                      ],
                    ),
            ),
            Divider(color: _CliColors.border, height: 1),
            // Termux WakeLock Drawer Action
            ValueListenableBuilder<bool>(
              valueListenable: BackgroundLockService.persistentWakeLockNotifier,
              builder: (context, isHeld, _) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  color: isHeld ? const Color(0x18F59E0B) : _CliColors.surface,
                  child: Row(
                    children: [
                      Icon(
                        Icons.bolt_rounded,
                        color: isHeld ? _CliColors.accentAmber : _CliColors.textMuted,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'WakeLock (Termux Mode)',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: isHeld ? _CliColors.accentAmber : _CliColors.textPrimary,
                              ),
                            ),
                            Text(
                              isHeld ? 'Active • Background protected' : 'Disabled • Tap to acquire lock',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 9.5,
                                color: _CliColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: isHeld,
                        activeThumbColor: _CliColors.accentAmber,
                        onChanged: (val) async {
                          HapticFeedback.selectionClick();
                          if (isHeld) {
                            await BackgroundLockService.releasePersistentWakeLock();
                          } else {
                            final hasNotif = await BackgroundLockService.hasNotificationPermission();
                            if (!hasNotif) {
                              await BackgroundLockService.requestNotificationPermission();
                            }
                            await BackgroundLockService.acquirePersistentWakeLock();
                          }
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteSession(ChatSession session) {
    HapticFeedback.mediumImpact();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _CliColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: _CliColors.border),
        ),
        title: Row(
          children: [
            Icon(Icons.delete_outline_rounded, color: _CliColors.accentRed, size: 18),
            SizedBox(width: 8),
            Text(
              'DELETE SESSION',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: _CliColors.textPrimary,
                letterSpacing: 0.8,
              ),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to permanently delete "${session.title}" and its message history?',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12,
            color: _CliColors.textSecondary,
            height: 1.35,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: TextStyle(fontFamily: 'monospace', color: _CliColors.textMuted, fontSize: 12),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF451A1A),
              foregroundColor: const Color(0xFFFCA5A5),
              elevation: 0,
              side: const BorderSide(color: Color(0xFF5A1E1E)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              widget.onSessionDelete(session.id);
            },
            child: const Text(
              'Delete',
              style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionItem(ChatSession session) {
    final isSelected = session.id == widget.currentSessionId;
    return Container(
      margin: const EdgeInsets.only(bottom: 3),
      decoration: BoxDecoration(
        color: isSelected ? _CliColors.surfaceElevated : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isSelected ? _CliColors.borderLight : Colors.transparent,
        ),
      ),
      child: ListTile(
        dense: true,
        leading: Icon(
          Icons.chat_bubble_outline_rounded,
          size: 14,
          color: isSelected ? _CliColors.accentGreen : _CliColors.textMuted,
        ),
        title: Text(
          session.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            color: isSelected ? _CliColors.textPrimary : _CliColors.textSecondary,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.onSessionFork != null)
              IconButton(
                icon: const Icon(Icons.call_split_rounded, size: 13, color: Color(0xFF818CF8)),
                tooltip: 'Fork session',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: () => widget.onSessionFork!(session.id),
              ),
            const SizedBox(width: 8),
            IconButton(
              icon: Icon(Icons.close_rounded, size: 13, color: _CliColors.textMuted),
              tooltip: 'Delete session',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () => _confirmDeleteSession(session),
            ),
          ],
        ),
        onTap: () => widget.onSessionSelect(session.id),
      ),
    );
  }
}

// =============================================================================
// SESSION WORKSPACE FILE EXPLORER & VIEWER MODALS
// =============================================================================

class _SessionWorkspaceExplorerSheet extends ConsumerStatefulWidget {
  final String sessionId;
  final String sessionTitle;

  const _SessionWorkspaceExplorerSheet({
    required this.sessionId,
    required this.sessionTitle,
  });

  @override
  ConsumerState<_SessionWorkspaceExplorerSheet> createState() => _SessionWorkspaceExplorerSheetState();
}

class _SessionWorkspaceExplorerSheetState extends ConsumerState<_SessionWorkspaceExplorerSheet> {
  List<WorkspaceFileEntry> _files = [];
  bool _isLoading = true;
  String _searchFilter = '';

  @override
  void initState() {
    super.initState();
    _loadFiles();
  }

  Future<void> _loadFiles() async {
    setState(() => _isLoading = true);
    try {
      final list = await WorkspaceService.instance.listFiles(widget.sessionId);
      if (mounted) {
        setState(() {
          _files = list;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _importFiles() async {
    HapticFeedback.selectionClick();
    try {
      final files = await FilePicker.pickFiles(type: FileType.any);
      if (files.isNotEmpty) {
        int imported = 0;
        for (final pf in files) {
          if (pf.path != null) {
            await WorkspaceService.instance.copyFileToWorkspace(
              widget.sessionId,
              File(pf.path!),
              pf.name,
            );
            imported++;
          }
        }
        await _loadFiles();
        ref.read(chatProvider.notifier).refreshWorkspaceFilesCount(widget.sessionId);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Imported $imported file(s) into workspace'),
              backgroundColor: _CliColors.accentGreen,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to import files: $e'),
            backgroundColor: _CliColors.accentRed,
          ),
        );
      }
    }
  }

  Future<void> _deleteFile(WorkspaceFileEntry entry) async {
    HapticFeedback.selectionClick();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _CliColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: _CliColors.border),
        ),
        title: Text(
          'Delete Workspace File?',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: _CliColors.textPrimary,
          ),
        ),
        content: Text(
          'Are you sure you want to delete "${entry.name}" from this session workspace?',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12,
            color: _CliColors.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(fontFamily: 'monospace', color: _CliColors.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _CliColors.accentRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(fontFamily: 'monospace', color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await WorkspaceService.instance.deleteFile(widget.sessionId, entry.name);
      await _loadFiles();
      ref.read(chatProvider.notifier).refreshWorkspaceFilesCount(widget.sessionId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Deleted "${entry.name}"'),
            backgroundColor: _CliColors.accentRed,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _exportFileToSAF(WorkspaceFileEntry entry) async {
    HapticFeedback.selectionClick();
    try {
      final file = File(entry.path);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();

      String mime = 'text/plain';
      final ext = entry.extension;
      if (ext == 'md' || ext == 'markdown') {
        mime = 'text/markdown';
      } else if (ext == 'html' || ext == 'htm') {
        mime = 'text/html';
      } else if (ext == 'json') {
        mime = 'application/json';
      } else if (ext == 'csv') {
        mime = 'text/csv';
      } else if (ext == 'svg') {
        mime = 'image/svg+xml';
      } else if (ext == 'png') {
        mime = 'image/png';
      } else if (ext == 'jpg' || ext == 'jpeg') {
        mime = 'image/jpeg';
      } else if (ext == 'pdf') {
        mime = 'application/pdf';
      } else if (ext == 'mp4' || ext == 'm4v') {
        mime = 'video/mp4';
      } else if (ext == 'webm') {
        mime = 'video/webm';
      } else if (ext == 'mov') {
        mime = 'video/quicktime';
      } else if (ext == 'mkv') {
        mime = 'video/x-matroska';
      } else if (ext == 'avi') {
        mime = 'video/x-msvideo';
      } else if (ext == '3gp') {
        mime = 'video/3gpp';
      }

      final saved = await FilePicker.saveFile(
        fileName: entry.name,
        bytes: bytes,
        mimeType: mime,
        dialogTitle: 'Save to Device Storage',
      );

      if (saved != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved "${entry.name}" to device'),
            backgroundColor: _CliColors.accentGreen,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save error: $e'),
            backgroundColor: _CliColors.accentRed,
          ),
        );
      }
    }
  }

  Future<void> _viewFile(WorkspaceFileEntry entry) async {
    HapticFeedback.selectionClick();
    if (DocumentService.detectFileType(entry.name) == DocumentType.video) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _VideoPreviewSheet(
          fileName: entry.name,
          filePath: entry.path,
          sessionId: widget.sessionId,
          mimeType: VideoProcessorService.inferMimeType(entry.name),
          fileSizeLabel: entry.formattedSize,
        ),
      );
      return;
    }
    try {
      final content = await WorkspaceService.instance.readFile(widget.sessionId, entry.name);
      if (!mounted) return;
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _WorkspaceFileViewerSheet(
          entry: entry,
          content: content,
          sessionId: widget.sessionId,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to read file: $e'),
            backgroundColor: _CliColors.accentRed,
          ),
        );
      }
    }
  }

  Future<void> _runFileInSandbox(WorkspaceFileEntry entry) async {
    HapticFeedback.selectionClick();
    try {
      final content = await WorkspaceService.instance.readFile(widget.sessionId, entry.name);
      if (!mounted) return;
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        enableDrag: false,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _LiveArtifactSandboxSheet(
          code: content,
          language: entry.extension.isNotEmpty ? entry.extension : 'html',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sandbox error: $e'),
            backgroundColor: _CliColors.accentRed,
          ),
        );
      }
    }
  }

  (IconData, Color) _getFileIconAndColor(String filename) {
    final ext = filename.contains('.') ? filename.split('.').last.toLowerCase() : '';
    if (ext == 'jsx' || ext == 'tsx' || ext == 'react') {
      return (Icons.code_rounded, const Color(0xFF38BDF8));
    } else if (ext == 'html' || ext == 'htm') {
      return (Icons.language_rounded, const Color(0xFFF97316));
    } else if (ext == 'css') {
      return (Icons.style_rounded, const Color(0xFF06B6D4));
    } else if (ext == 'js' || ext == 'ts' || ext == 'py' || ext == 'dart' || ext == 'cpp' || ext == 'c') {
      return (Icons.terminal_rounded, const Color(0xFF22C55E));
    } else if (ext == 'md' || ext == 'markdown') {
      return (Icons.description_rounded, const Color(0xFF818CF8));
    } else if (ext == 'csv' || ext == 'tsv') {
      return (Icons.table_chart_rounded, const Color(0xFF34D399));
    } else if (ext == 'json' || ext == 'yaml' || ext == 'yml') {
      return (Icons.data_object_rounded, const Color(0xFFFBBF24));
    } else if (ext == 'svg') {
      return (Icons.polyline_rounded, const Color(0xFFF472B6));
    } else if (ext == 'pdf') {
      return (Icons.picture_as_pdf_rounded, const Color(0xFFEF4444));
    } else if (DocumentService.detectFileType(filename) == DocumentType.video) {
      return (Icons.movie_rounded, const Color(0xFFA78BFA));
    } else if (DocumentService.detectFileType(filename) == DocumentType.audio) {
      return (Icons.audiotrack_rounded, const Color(0xFFFB923C));
    } else if (DocumentService.detectFileType(filename) == DocumentType.image) {
      return (Icons.image_rounded, const Color(0xFFF472B6));
    }
    return (Icons.insert_drive_file_outlined, _CliColors.textSecondary);
  }

  bool _isRunnable(String ext) {
    return ext == 'html' || ext == 'htm' || ext == 'svg' || ext == 'jsx' || ext == 'tsx' || ext == 'react';
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _searchFilter.trim().isEmpty
        ? _files
        : _files.where((f) => f.name.toLowerCase().contains(_searchFilter.toLowerCase().trim())).toList();

    int totalBytes = 0;
    for (final f in _files) {
      totalBytes += f.sizeBytes;
    }
    final totalSizeStr = totalBytes < 1024
        ? '$totalBytes B'
        : (totalBytes < 1024 * 1024
            ? '${(totalBytes / 1024).toStringAsFixed(1)} KB'
            : '${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB');

    return Container(
      height: MediaQuery.of(context).size.height * 0.78,
      decoration: BoxDecoration(
        color: _CliColors.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(top: BorderSide(color: _CliColors.border)),
      ),
      child: Column(
        children: [
          // Drag handle
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 8, bottom: 6),
              width: 32,
              height: 3,
              decoration: BoxDecoration(
                color: _CliColors.borderLight,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Header Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: _CliColors.accentCyan.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: _CliColors.accentCyan.withValues(alpha: 0.6), width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.folder_open_rounded, size: 12, color: _CliColors.accentCyan),
                      const SizedBox(width: 4),
                      Text(
                        'WORKSPACE',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: _CliColors.accentCyan,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${_files.length} files • $totalSizeStr',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: _CliColors.textMuted,
                  ),
                ),
                const Spacer(),
                // Import file button
                InkWell(
                  onTap: _importFiles,
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: _CliColors.accentGreen.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: _CliColors.accentGreen.withValues(alpha: 0.6), width: 0.8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, size: 12, color: _CliColors.accentGreen),
                        const SizedBox(width: 3),
                        Text(
                          'Import',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                            color: _CliColors.accentGreen,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 18, color: _CliColors.textMuted),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),

          // Search Filter (if more than 3 files)
          if (_files.length > 3)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: _CliColors.surface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: _CliColors.border),
                ),
                child: TextField(
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: _CliColors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: '> filter workspace files...',
                    hintStyle: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: _CliColors.textMuted,
                    ),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 7),
                  ),
                  onChanged: (val) => setState(() => _searchFilter = val),
                ),
              ),
            ),

          const Divider(height: 12),

          // Files list
          Expanded(
            child: _isLoading
                ? Center(
                    child: CircularProgressIndicator(
                      color: _CliColors.accentGreen,
                      strokeWidth: 2,
                    ),
                  )
                : filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24.0),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.folder_open_rounded, size: 36, color: _CliColors.textMuted),
                              const SizedBox(height: 12),
                              Text(
                                _files.isEmpty
                                    ? 'No files in session workspace yet'
                                    : 'No files match "$_searchFilter"',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: _CliColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _files.isEmpty
                                    ? 'Files attached to chat or generated by AI (<antArtifact>) will appear here.\nTap "+ Import" above to add files from device.'
                                    : 'Clear filter to see all files.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10.5,
                                  color: _CliColors.textMuted,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final entry = filtered[index];
                          final (icon, iconColor) = _getFileIconAndColor(entry.name);
                          final runnable = _isRunnable(entry.extension);

                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: _CliColors.surface,
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: _CliColors.border, width: 0.8),
                            ),
                            child: Row(
                              children: [
                                Icon(icon, size: 16, color: iconColor),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        entry.name,
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.bold,
                                          color: _CliColors.textPrimary,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${entry.formattedSize}${entry.lineCount != null ? ' • ${entry.lineCount} lines' : ''}',
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 9.5,
                                          color: _CliColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 6),

                                // Actions
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // View Button
                                    InkWell(
                                      onTap: () => _viewFile(entry),
                                      borderRadius: BorderRadius.circular(3),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                        decoration: BoxDecoration(
                                          color: _CliColors.surfaceElevated,
                                          borderRadius: BorderRadius.circular(3),
                                          border: Border.all(color: _CliColors.border, width: 0.7),
                                        ),
                                        child: Text(
                                          '👁 view',
                                          style: TextStyle(
                                            fontFamily: 'monospace',
                                            fontSize: 9.5,
                                            color: _CliColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),

                                    // Run / Live Preview (if HTML/React/SVG)
                                    if (runnable) ...[
                                      InkWell(
                                        onTap: () => _runFileInSandbox(entry),
                                        borderRadius: BorderRadius.circular(3),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                          decoration: BoxDecoration(
                                            color: _CliColors.accentGreen.withValues(alpha: 0.15),
                                            borderRadius: BorderRadius.circular(3),
                                            border: Border.all(color: _CliColors.accentGreen.withValues(alpha: 0.6), width: 0.7),
                                          ),
                                          child: Text(
                                            '⚡ run',
                                            style: TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.bold,
                                              color: _CliColors.accentGreen,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                    ],

                                    // Save via SAF
                                    InkWell(
                                      onTap: () => _exportFileToSAF(entry),
                                      borderRadius: BorderRadius.circular(3),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                        decoration: BoxDecoration(
                                          color: _CliColors.surfaceElevated,
                                          borderRadius: BorderRadius.circular(3),
                                          border: Border.all(color: _CliColors.border, width: 0.7),
                                        ),
                                        child: Text(
                                          '💾 save',
                                          style: TextStyle(
                                            fontFamily: 'monospace',
                                            fontSize: 9.5,
                                            color: _CliColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),

                                    // Delete file
                                    InkWell(
                                      onTap: () => _deleteFile(entry),
                                      borderRadius: BorderRadius.circular(3),
                                      child: Padding(
                                        padding: const EdgeInsets.all(3.0),
                                        child: Icon(Icons.delete_outline_rounded, size: 14, color: _CliColors.accentRed.withValues(alpha: 0.7)),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _WorkspaceFileViewerSheet extends StatefulWidget {
  final WorkspaceFileEntry entry;
  final String content;
  final String sessionId;

  const _WorkspaceFileViewerSheet({
    required this.entry,
    required this.content,
    required this.sessionId,
  });

  @override
  State<_WorkspaceFileViewerSheet> createState() => _WorkspaceFileViewerSheetState();
}

class _WorkspaceFileViewerSheetState extends State<_WorkspaceFileViewerSheet> {
  bool _copied = false;
  late bool _isMarkdown;
  bool _renderMarkdown = false;

  @override
  void initState() {
    super.initState();
    final ext = widget.entry.extension;
    _isMarkdown = ext == 'md' || ext == 'markdown';
    _renderMarkdown = _isMarkdown;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: BoxDecoration(
        color: _CliColors.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(top: BorderSide(color: _CliColors.border)),
      ),
      child: Column(
        children: [
          // Drag handle
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 8, bottom: 6),
              width: 32,
              height: 3,
              decoration: BoxDecoration(
                color: _CliColors.borderLight,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Header Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.entry.name,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: _CliColors.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${widget.entry.formattedSize}${widget.entry.lineCount != null ? ' • ${widget.entry.lineCount} lines' : ''}',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          color: _CliColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),

                // Markdown toggle
                if (_isMarkdown) ...[
                  InkWell(
                    onTap: () => setState(() => _renderMarkdown = !_renderMarkdown),
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: _renderMarkdown ? _CliColors.accentGreen.withValues(alpha: 0.15) : _CliColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: _renderMarkdown ? _CliColors.accentGreen : _CliColors.border,
                          width: 0.7,
                        ),
                      ),
                      child: Text(
                        _renderMarkdown ? 'Markdown View' : 'Raw Text',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          color: _renderMarkdown ? _CliColors.accentGreen : _CliColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],

                // Copy button
                InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Clipboard.setData(ClipboardData(text: widget.content));
                    setState(() => _copied = true);
                    Future.delayed(const Duration(milliseconds: 1500), () {
                      if (mounted) setState(() => _copied = false);
                    });
                  },
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: _CliColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: _CliColors.border, width: 0.7),
                    ),
                    child: Text(
                      _copied ? '✓ copied' : '⎘ copy',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: _copied ? _CliColors.accentGreen : _CliColors.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                IconButton(
                  icon: Icon(Icons.close_rounded, size: 18, color: _CliColors.textMuted),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),

          const Divider(height: 1),

          // Content body
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: _renderMarkdown
                  ? MarkdownBody(
                      data: widget.content,
                      selectable: true,
                      extensionSet: md.ExtensionSet.gitHubFlavored,
                      styleSheet: MarkdownStyleSheet(
                        p: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: _CliColors.textPrimary, height: 1.4),
                        h1: TextStyle(fontFamily: 'monospace', fontSize: 16, fontWeight: FontWeight.bold, color: _CliColors.accentCyan),
                        h2: TextStyle(fontFamily: 'monospace', fontSize: 14, fontWeight: FontWeight.bold, color: _CliColors.accentGreen),
                        h3: TextStyle(fontFamily: 'monospace', fontSize: 12.5, fontWeight: FontWeight.bold, color: _CliColors.textPrimary),
                        code: TextStyle(fontFamily: 'monospace', fontSize: 11, color: _CliColors.accentGreen),
                      ),
                    )
                  : SelectableText(
                      widget.content,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: _CliColors.textPrimary,
                        height: 1.35,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// IN-APP VIDEO PLAYER & SMART KEYFRAMES INSPECTOR SHEET
// =============================================================================

class _VideoPreviewSheet extends StatefulWidget {
  final String fileName;
  final String? filePath;
  final String? sessionId;
  final String? videoId;
  final int durationMs;
  final int width;
  final int height;
  final bool hasAudio;
  final String mimeType;
  final List<int> timestampsMs;
  final String? fileSizeLabel;
  final String? videoMode;

  const _VideoPreviewSheet({
    required this.fileName,
    this.filePath,
    this.sessionId,
    this.videoId,
    this.durationMs = 0,
    this.width = 0,
    this.height = 0,
    this.hasAudio = false,
    this.mimeType = 'video/mp4',
    this.timestampsMs = const [],
    this.fileSizeLabel,
    this.videoMode,
  });

  @override
  State<_VideoPreviewSheet> createState() => _VideoPreviewSheetState();
}

class _VideoPreviewSheetState extends State<_VideoPreviewSheet> {
  WebViewController? _webController;
  File? _resolvedVideoFile;
  List<({File file, int timestampMs})> _keyframeFiles = [];
  bool _isInitializing = true;

  @override
  void initState() {
    super.initState();
    _initMedia();
  }

  Future<void> _initMedia() async {
    File? foundVideo;
    if (widget.sessionId != null && widget.sessionId!.isNotEmpty) {
      try {
        final wsFile = await WorkspaceService.instance.resolveFile(widget.sessionId!, widget.fileName);
        if (await wsFile.exists()) {
          foundVideo = wsFile;
        }
      } catch (_) {}
    }
    if (foundVideo == null && widget.filePath != null && widget.filePath!.isNotEmpty) {
      final f = File(widget.filePath!);
      if (await f.exists()) {
        foundVideo = f;
      }
    }

    // Load cached keyframes
    final frames = <({File file, int timestampMs})>[];
    if (widget.sessionId != null &&
        widget.sessionId!.isNotEmpty &&
        widget.videoId != null &&
        widget.videoId!.isNotEmpty) {
      try {
        final cacheDir = await WorkspaceService.instance.getVideoCacheDir(widget.sessionId!, widget.videoId!);
        if (await cacheDir.exists()) {
          final jpgs = cacheDir
              .listSync(recursive: false)
              .whereType<File>()
              .where((f) {
                final n = p.basename(f.path).toLowerCase();
                return n.startsWith('frame_') && n.endsWith('.jpg');
              })
              .toList()
            ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));

          for (int i = 0; i < jpgs.length; i++) {
            final ts = i < widget.timestampsMs.length ? widget.timestampsMs[i] : 0;
            frames.add((file: jpgs[i], timestampMs: ts));
          }
        }
      } catch (_) {}
    }

    WebViewController? controller;
    if (foundVideo != null && !kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final tempDir = await getTemporaryDirectory();
        final playerHtmlFile = File(p.join(tempDir.path, 'chatllm_video_player.html'));
        final fileUri = Uri.file(foundVideo.path).toString();
        final html = '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0">
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    html, body {
      width: 100%; height: 100%;
      background: #0F1117;
      display: flex; align-items: center; justify-content: center;
      overflow: hidden;
    }
    video {
      width: 100%; height: 100%; max-height: 100%;
      object-fit: contain;
      background: #000000;
      border-radius: 6px;
    }
  </style>
</head>
<body>
  <video controls playsinline preload="metadata">
    <source src="$fileUri" type="${widget.mimeType}">
    <source src="$fileUri">
  </video>
</body>
</html>
''';
        await playerHtmlFile.writeAsString(html, flush: true);

        controller = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setBackgroundColor(_CliColors.background);

        if (controller.platform is AndroidWebViewController) {
          final androidCtrl = controller.platform as AndroidWebViewController;
          await androidCtrl.setAllowFileAccess(true);
          await androidCtrl.setAllowContentAccess(true);
          await androidCtrl.setMediaPlaybackRequiresUserGesture(false);
        }

        await controller.loadFile(playerHtmlFile.path);
      } catch (e) {
        debugPrint('[VideoPreviewSheet] WebView init error: $e');
        controller = null;
      }
    }

    if (mounted) {
      setState(() {
        _resolvedVideoFile = foundVideo;
        _keyframeFiles = frames;
        _webController = controller;
        _isInitializing = false;
      });
    }
  }

  Future<void> _saveVideoToDevice() async {
    if (_resolvedVideoFile == null || !await _resolvedVideoFile!.exists()) return;
    HapticFeedback.selectionClick();
    try {
      final bytes = await _resolvedVideoFile!.readAsBytes();
      final saved = await FilePicker.saveFile(
        fileName: widget.fileName,
        bytes: bytes,
        mimeType: widget.mimeType,
        dialogTitle: 'Save Video to Device',
      );
      if (saved != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved "${widget.fileName}" to device'),
            backgroundColor: _CliColors.accentGreen,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save error: $e'), backgroundColor: _CliColors.accentRed),
        );
      }
    }
  }

  void _showZoomedKeyframe(File frameFile, int index, int timestampMs) {
    HapticFeedback.selectionClick();
    final secStr = (timestampMs / 1000.0).toStringAsFixed(1);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: _CliColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: _CliColors.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Text(
                    'Keyframe #${index + 1} • t=${secStr}s',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFFA78BFA),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.close_rounded, size: 18, color: _CliColors.textMuted),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            ClipRRect(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(10)),
              child: InteractiveViewer(
                child: Image.file(frameFile, fit: BoxFit.contain),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final durStr = widget.durationMs > 0 ? VideoProcessorService.formatDuration(widget.durationMs) : 'Unknown';
    final resStr = (widget.width > 0 && widget.height > 0) ? '${widget.width}x${widget.height}' : 'Unknown';
    final modeStr = widget.videoMode == 'native'
        ? 'Native Passthrough'
        : (_keyframeFiles.isNotEmpty ? 'Smart Keyframes (${_keyframeFiles.length}f)' : 'Hybrid Auto');

    return Container(
      height: screenHeight * 0.82,
      decoration: BoxDecoration(
        color: _CliColors.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(top: BorderSide(color: _CliColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 8, bottom: 6),
              width: 32,
              height: 3,
              decoration: BoxDecoration(
                color: _CliColors.borderLight,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0x26A78BFA),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: const Color(0xFFA78BFA).withValues(alpha: 0.7), width: 0.8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.movie_rounded, size: 12, color: Color(0xFFA78BFA)),
                      SizedBox(width: 4),
                      Text(
                        'VIDEO',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFA78BFA),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.fileName,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: _CliColors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_resolvedVideoFile != null)
                  IconButton(
                    icon: Icon(Icons.download_rounded, size: 18, color: _CliColors.textSecondary),
                    tooltip: 'Save Video to Device (SAF)',
                    onPressed: _saveVideoToDevice,
                  ),
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 18, color: _CliColors.textMuted),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Video Player Area
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 240,
                    decoration: BoxDecoration(
                      color: _CliColors.background,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: _CliColors.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: _isInitializing
                        ? const Center(
                            child: CircularProgressIndicator(color: Color(0xFFA78BFA), strokeWidth: 2),
                          )
                        : (_webController != null
                            ? WebViewWidget(
                                controller: _webController!,
                                gestureRecognizers: {
                                  Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
                                },
                              )
                            : Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.movie_filter_rounded, size: 36, color: Color(0xFFA78BFA)),
                                    const SizedBox(height: 8),
                                    Text(
                                      _resolvedVideoFile == null
                                          ? 'Video file not found in local workspace'
                                          : 'In-app player unavailable on this platform',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                        color: _CliColors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              )),
                  ),
                  const SizedBox(height: 12),

                  // Telemetry Pills
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _CliColors.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: _CliColors.border),
                    ),
                    child: Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        _buildTelemetryItem('DURATION', durStr),
                        _buildTelemetryItem('RESOLUTION', resStr),
                        if (widget.fileSizeLabel != null) _buildTelemetryItem('SIZE', widget.fileSizeLabel!),
                        _buildTelemetryItem('AUDIO', widget.hasAudio ? 'Yes' : 'No/Unknown'),
                        _buildTelemetryItem('PIPELINE', modeStr),
                      ],
                    ),
                  ),

                  if (_keyframeFiles.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      'EXTRACTED SMART KEYFRAMES (${_keyframeFiles.length} • tap to zoom)',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: _CliColors.textSecondary,
                        letterSpacing: 0.7,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 92,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _keyframeFiles.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, idx) {
                          final item = _keyframeFiles[idx];
                          final secStr = (item.timestampMs / 1000.0).toStringAsFixed(1);
                          return InkWell(
                            onTap: () => _showZoomedKeyframe(item.file, idx, item.timestampMs),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              width: 112,
                              decoration: BoxDecoration(
                                color: _CliColors.surface,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: _CliColors.border),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.file(
                                    item.file,
                                    cacheWidth: 240,
                                    fit: BoxFit.cover,
                                  ),
                                  Positioned(
                                    bottom: 4,
                                    left: 4,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xCC000000),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                      child: Text(
                                        '#${idx + 1} • ${secStr}s',
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTelemetryItem(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontFamily: 'monospace', fontSize: 9, color: _CliColors.textMuted),
        ),
        Text(
          value,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: _CliColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

