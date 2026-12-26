import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class WorkspaceFileEntry {
  final String name;
  final String path;
  final int sizeBytes;
  final DateTime lastModified;
  final int? lineCount;
  final bool isBinary;

  const WorkspaceFileEntry({
    required this.name,
    required this.path,
    required this.sizeBytes,
    required this.lastModified,
    this.lineCount,
    this.isBinary = false,
  });

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String get extension => name.contains('.') ? name.split('.').last.toLowerCase() : '';

  Map<String, dynamic> toMap() => {
    'name': name,
    'path': path,
    'sizeBytes': sizeBytes,
    'lastModified': lastModified.millisecondsSinceEpoch,
    'lineCount': lineCount,
    'isBinary': isBinary,
  };
}

class WorkspaceSearchResult {
  final String filename;
  final int lineNumber;
  final String lineText;

  const WorkspaceSearchResult({
    required this.filename,
    required this.lineNumber,
    required this.lineText,
  });

  Map<String, dynamic> toMap() => {
    'filename': filename,
    'lineNumber': lineNumber,
    'lineText': lineText,
  };
}

class WorkspaceService {
  static WorkspaceService? _instance;
  static WorkspaceService get instance => _instance ??= WorkspaceService();

  final Directory? _baseDirOverride;

  WorkspaceService({Directory? baseDir}) : _baseDirOverride = baseDir;

  Future<Directory> _getWorkspacesRoot() async {
    if (_baseDirOverride != null) {
      final dir = Directory(p.join(_baseDirOverride.path, 'workspaces'));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
    final docsDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docsDir.path, 'workspaces'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> getWorkspaceDir(String sessionId) async {
    final root = await _getWorkspacesRoot();
    final dir = Directory(p.join(root.path, sessionId));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Resolve a safe file path inside session workspace, preventing path traversal attacks
  Future<File> _resolveSafeFile(String sessionId, String filename) async {
    final wsDir = await getWorkspaceDir(sessionId);
    final normalized = p.normalize(filename);
    final safeName = p.basename(normalized);
    final filePath = p.join(wsDir.path, safeName);
    return File(filePath);
  }

  /// Resolve public safe file path inside session workspace without creating/writing
  Future<File> resolveFile(String sessionId, String filename) => _resolveSafeFile(sessionId, filename);

  /// Hidden internal cache directory for extracted video thumbnails, keyframes, and compressed clips.
  /// Stored inside a subdirectory so `listFiles()` never exposes cache artifacts to Workspace Explorer.
  Future<Directory> getVideoCacheDir(String sessionId, String videoId) async {
    final wsDir = await getWorkspaceDir(sessionId);
    final safeVideoId = p.basename(p.normalize(videoId)).replaceAll(RegExp(r'[^a-zA-Z0-9_\-\.]'), '_');
    final dir = Directory(p.join(wsDir.path, '.video_cache', safeVideoId.isEmpty ? 'video' : safeVideoId));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Stream/copy a physical file directly into session workspace without loading large media into RAM.
  Future<File> copyFileToWorkspace(String sessionId, File sourceFile, String filename) async {
    final destFile = await _resolveSafeFile(sessionId, filename);
    if (p.normalize(sourceFile.path) == p.normalize(destFile.path)) {
      return destFile;
    }
    return await sourceFile.copy(destFile.path);
  }

  /// List all files in the current session workspace
  Future<List<WorkspaceFileEntry>> listFiles(String sessionId) async {
    final wsDir = await getWorkspaceDir(sessionId);
    if (!await wsDir.exists()) return [];

    final entries = <WorkspaceFileEntry>[];
    final list = wsDir.listSync(recursive: false);

    for (final entity in list) {
      if (entity is File) {
        final stat = entity.statSync();
        final name = p.basename(entity.path);
        final isBin = _isBinaryFile(name);
        int? lines;
        if (!isBin) {
          try {
            lines = _countLines(entity);
          } catch (_) {}
        }

        entries.add(WorkspaceFileEntry(
          name: name,
          path: entity.path,
          sizeBytes: stat.size,
          lastModified: stat.modified,
          lineCount: lines,
          isBinary: isBin,
        ));
      }
    }

    entries.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return entries;
  }

  /// Save or overwrite a file in the session workspace
  Future<File> saveFile(String sessionId, String filename, dynamic content) async {
    final file = await _resolveSafeFile(sessionId, filename);
    if (content is String) {
      await file.writeAsString(content, flush: true);
    } else if (content is List<int>) {
      await file.writeAsBytes(content, flush: true);
    } else {
      await file.writeAsString(content.toString(), flush: true);
    }
    return file;
  }

  /// Read a file from the session workspace with optional offset (1-indexed) and limit
  Future<String> readFile(String sessionId, String filename, {int? offset, int? limit}) async {
    final file = await _resolveSafeFile(sessionId, filename);
    if (!await file.exists()) {
      throw FileNotFoundException('File "$filename" does not exist in workspace.');
    }

    if (_isBinaryFile(filename)) {
      final size = await file.length();
      return '[Binary File: $filename • ${_formatBytes(size)} • Binary contents cannot be displayed as plain text]';
    }

    final rawLines = await file.readAsLines();

    if (offset == null && limit == null) {
      return rawLines.join('\n');
    }

    final startLine = (offset != null && offset > 0) ? offset - 1 : 0;
    if (startLine >= rawLines.length) {
      return '[Offset $offset exceeds total file length of ${rawLines.length} lines]';
    }

    final count = (limit != null && limit > 0) ? limit : (rawLines.length - startLine);
    final endLine = (startLine + count > rawLines.length) ? rawLines.length : (startLine + count);

    final buffer = StringBuffer();
    for (int i = startLine; i < endLine; i++) {
      buffer.writeln('${i + 1}: ${rawLines[i]}');
    }
    return buffer.toString().trimRight();
  }

  /// Edit a file in workspace using targeted exact string replacement (Aider / Claude Code pattern)
  Future<void> editFile(
    String sessionId,
    String filename, {
    required String oldString,
    required String newString,
    bool replaceAll = false,
  }) async {
    final file = await _resolveSafeFile(sessionId, filename);
    if (!await file.exists()) {
      throw FileNotFoundException('File "$filename" does not exist in workspace.');
    }

    final content = await file.readAsString();

    if (!content.contains(oldString)) {
      throw FormatException(
        'oldString not found in "$filename". Ensure exact character, newline, and indentation match.',
      );
    }

    if (!replaceAll) {
      final matches = oldString.allMatches(content).length;
      if (matches > 1) {
        throw FormatException(
          'Found $matches occurrences of oldString in "$filename". Provide more surrounding context lines to make it unique, or set replaceAll: true.',
        );
      }
    }

    final updatedContent = replaceAll
        ? content.replaceAll(oldString, newString)
        : content.replaceFirst(oldString, newString);

    await file.writeAsString(updatedContent, flush: true);
  }

  /// Search across workspace file(s) for matching text lines
  Future<List<WorkspaceSearchResult>> searchFiles(
    String sessionId,
    String query, {
    String? filename,
  }) async {
    final wsDir = await getWorkspaceDir(sessionId);
    if (!await wsDir.exists()) return [];

    final results = <WorkspaceSearchResult>[];
    final filesToSearch = <File>[];

    if (filename != null && filename.isNotEmpty) {
      final target = await _resolveSafeFile(sessionId, filename);
      if (await target.exists()) filesToSearch.add(target);
    } else {
      final list = wsDir.listSync(recursive: false);
      for (final e in list) {
        if (e is File && !_isBinaryFile(p.basename(e.path))) {
          filesToSearch.add(e);
        }
      }
    }

    final cleanQuery = query.toLowerCase();

    for (final file in filesToSearch) {
      final fname = p.basename(file.path);
      try {
        final lines = await file.readAsLines();
        for (int i = 0; i < lines.length; i++) {
          if (lines[i].toLowerCase().contains(cleanQuery)) {
            results.add(WorkspaceSearchResult(
              filename: fname,
              lineNumber: i + 1,
              lineText: lines[i].trim(),
            ));
            if (results.length >= 100) break; // defensive cap
          }
        }
      } catch (_) {}
    }

    return results;
  }

  /// Delete a file from workspace
  Future<bool> deleteFile(String sessionId, String filename) async {
    final file = await _resolveSafeFile(sessionId, filename);
    if (await file.exists()) {
      await file.delete();
      return true;
    }
    return false;
  }

  /// Completely delete workspace directory for a deleted session
  Future<void> deleteWorkspace(String sessionId) async {
    final root = await _getWorkspacesRoot();
    final dir = Directory(p.join(root.path, sessionId));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Copy entire workspace (including `.video_cache` subdirectories) when a session is forked
  Future<void> copyWorkspace(String sourceSessionId, String targetSessionId) async {
    final srcDir = Directory(p.join((await _getWorkspacesRoot()).path, sourceSessionId));
    if (!await srcDir.exists()) return;

    final tgtDir = await getWorkspaceDir(targetSessionId);
    await _copyDirectoryRecursive(srcDir, tgtDir);
  }

  Future<void> _copyDirectoryRecursive(Directory src, Directory dst) async {
    if (!await dst.exists()) {
      await dst.create(recursive: true);
    }
    final entities = src.listSync(recursive: false);
    for (final entity in entities) {
      final name = p.basename(entity.path);
      if (entity is File) {
        await entity.copy(p.join(dst.path, name));
      } else if (entity is Directory) {
        await _copyDirectoryRecursive(entity, Directory(p.join(dst.path, name)));
      }
    }
  }

  /// Export all workspaces into a map for backup: { sessionId: { filename: base64Content } }
  /// Skips internal `.video_cache` directories and binary files > 20 MB to prevent JSON OOM crashes.
  Future<Map<String, Map<String, String>>> exportAllWorkspacesForBackup() async {
    final root = await _getWorkspacesRoot();
    if (!await root.exists()) return {};

    final result = <String, Map<String, String>>{};
    final sessionDirs = root.listSync(recursive: false);

    for (final sDir in sessionDirs) {
      if (sDir is Directory) {
        final sessionId = p.basename(sDir.path);
        final fileMap = <String, String>{};
        final files = sDir.listSync(recursive: false);

        for (final f in files) {
          if (f is File) {
            final fname = p.basename(f.path);
            final size = await f.length();
            if (_isBinaryFile(fname) && size > 20 * 1024 * 1024) {
              continue;
            }
            final bytes = await f.readAsBytes();
            fileMap[fname] = base64Encode(bytes);
          }
        }

        if (fileMap.isNotEmpty) {
          result[sessionId] = fileMap;
        }
      }
    }

    return result;
  }

  /// Restore workspaces from backup payload
  Future<void> restoreWorkspacesFromBackup(Map<String, dynamic> workspacesMap) async {
    for (final entry in workspacesMap.entries) {
      final sessionId = entry.key;
      final fileMap = entry.value;
      if (fileMap is Map) {
        for (final fEntry in fileMap.entries) {
          final fname = fEntry.key.toString();
          final b64 = fEntry.value.toString();
          try {
            final bytes = base64Decode(b64);
            await saveFile(sessionId, fname, bytes);
          } catch (_) {}
        }
      }
    }
  }

  static bool _isBinaryFile(String filename) {
    final ext = filename.contains('.') ? filename.split('.').last.toLowerCase() : '';
    const binaryExts = {
      'png', 'jpg', 'jpeg', 'gif', 'webp', 'ico', 'bmp', 'tiff',
      'mp4', 'mkv', 'avi', 'mov', 'webm',
      'mp3', 'wav', 'ogg', 'm4a', 'flac',
      'zip', 'tar', 'gz', '7z', 'rar',
      'pdf', 'bin', 'exe', 'apk', 'iso', 'db', 'sqlite'
    };
    return binaryExts.contains(ext);
  }

  static int _countLines(File file) {
    int lines = 0;
    for (final _ in file.readAsLinesSync()) {
      lines++;
    }
    return lines;
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class FileNotFoundException implements Exception {
  final String message;
  FileNotFoundException(this.message);

  @override
  String toString() => message;
}
