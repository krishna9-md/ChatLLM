import 'dart:io';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import '../../features/chat/models/chat_message.dart';
import 'video_processor_service.dart';

enum DocumentType {
  code,
  document,
  pdf,
  image,
  video,
  audio,
  archive,
  binary,
}

class StagedDocument {
  final String path;
  final String name;
  final int sizeBytes;
  final String extractedText;
  final DocumentType fileType;
  final bool isSampled;
  final int? totalRows;
  final int? totalColumns;
  final String? rawContent;
  final StagedVideoInfo? videoInfo;

  StagedDocument({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.extractedText,
    this.fileType = DocumentType.document,
    this.isSampled = false,
    this.totalRows,
    this.totalColumns,
    this.rawContent,
    this.videoInfo,
  });

  StagedDocument copyWith({
    String? path,
    String? name,
    int? sizeBytes,
    String? extractedText,
    DocumentType? fileType,
    bool? isSampled,
    int? totalRows,
    int? totalColumns,
    String? rawContent,
    StagedVideoInfo? videoInfo,
  }) {
    return StagedDocument(
      path: path ?? this.path,
      name: name ?? this.name,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      extractedText: extractedText ?? this.extractedText,
      fileType: fileType ?? this.fileType,
      isSampled: isSampled ?? this.isSampled,
      totalRows: totalRows ?? this.totalRows,
      totalColumns: totalColumns ?? this.totalColumns,
      rawContent: rawContent ?? this.rawContent,
      videoInfo: videoInfo ?? this.videoInfo,
    );
  }

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class DocumentService {
  static const Set<String> _codeExtensions = {
    'c', 'cpp', 'cc', 'cxx', 'c++', 'h', 'hpp', 'hh', 'hxx',
    'cs', 'java', 'kt', 'kts', 'rs', 'go', 'py', 'pyw',
    'dart', 'js', 'mjs', 'cjs', 'jsx', 'ts', 'tsx',
    'html', 'htm', 'css', 'scss', 'sass', 'less',
    'json', 'yaml', 'yml', 'xml', 'toml', 'ini', 'env',
    'sh', 'bash', 'zsh', 'fish', 'bat', 'cmd', 'ps1',
    'sql', 'php', 'rb', 'swift', 'm', 'mm',
    'gradle', 'properties', 'conf', 'proto', 'log',
    'tex', 'bib', 'asm', 's', 'cmake', 'r', 'lua',
    'pl', 'hs', 'scala', 'ex', 'exs', 'erl', 'clj',
    'v', 'sv', 'vhdl', 'mak', 'makefile', 'dockerfile',
  };

  static const Set<String> _documentExtensions = {
    'txt', 'md', 'markdown', 'rst', 'adoc', 'csv', 'tsv', 'rtf', 'doc', 'docx',
  };

  static const Set<String> _imageExtensions = {
    'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'svg', 'ico', 'heic', 'heif', 'tiff', 'tif',
  };

  static const Set<String> _videoExtensions = {
    'mp4', 'mkv', 'avi', 'mov', 'webm', '3gp', 'flv', 'wmv', 'm4v', 'mpg', 'mpeg',
  };

  static const Set<String> _audioExtensions = {
    'mp3', 'wav', 'm4a', 'ogg', 'flac', 'aac', 'opus', 'wma', 'aiff',
  };

  static const Set<String> _archiveExtensions = {
    'zip', 'tar', 'gz', '7z', 'rar', 'bz2', 'xz', 'apk', 'jar', 'iso', 'dmg',
  };

  static const Set<String> _binaryExtensions = {
    'bin', 'exe', 'so', 'a', 'o', 'dll', 'dylib', 'class', 'pyc',
  };

  // Generous 1,000,000 character limit (~1MB UTF-8 / ~250k tokens) to ensure
  // full document delivery for modern LLM context windows while safely staying
  // below Android SQLite CursorWindow 2MB per-row allocation boundaries.
  static const int maxExtractedCharacters = 1000000;

  /// In-memory cache of full attached file contents accessible by local tools (e.g. code_interpreter)
  static final Map<String, String> activeAttachedFiles = {};

  static DocumentType detectFileType(String fileName) {
    final lower = fileName.toLowerCase();
    final ext = lower.contains('.') ? lower.split('.').last : lower;

    if (ext == 'pdf') return DocumentType.pdf;
    if (_codeExtensions.contains(ext) || lower == 'makefile' || lower == 'dockerfile') return DocumentType.code;
    if (_documentExtensions.contains(ext)) return DocumentType.document;
    if (_imageExtensions.contains(ext)) return DocumentType.image;
    if (_videoExtensions.contains(ext)) return DocumentType.video;
    if (_audioExtensions.contains(ext)) return DocumentType.audio;
    if (_archiveExtensions.contains(ext)) return DocumentType.archive;
    if (_binaryExtensions.contains(ext)) return DocumentType.binary;

    return DocumentType.document;
  }

  static Future<StagedDocument> processFile(File file) async {
    final fileName = file.path.split(Platform.pathSeparator).last;
    final extension = fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
    final size = await file.length();
    final detectedType = detectFileType(fileName);

    String content = '';

    switch (detectedType) {
      case DocumentType.pdf:
        final bytes = await file.readAsBytes();
        final PdfDocument document = PdfDocument(inputBytes: bytes);
        try {
          content = PdfTextExtractor(document).extractText();
        } finally {
          document.dispose();
        }
        break;

      case DocumentType.code:
      case DocumentType.document:
        try {
          content = await file.readAsString();
        } catch (_) {
          // Fallback to latin1 if utf-8 fails
          final bytes = await file.readAsBytes();
          content = String.fromCharCodes(bytes);
        }
        break;

      case DocumentType.image:
        if (extension == 'svg') {
          try {
            content = await file.readAsString();
          } catch (_) {
            content = '[ATTACHED IMAGE: $fileName • ${_formatBytes(size)} • SVG vector markup]';
          }
        } else {
          content = '[ATTACHED IMAGE: $fileName • ${_formatBytes(size)} • Image file attached for multimodal visual analysis]';
        }
        break;

      case DocumentType.video:
        content = '[ATTACHED VIDEO: $fileName • ${_formatBytes(size)} • Video file attached from device storage (${file.path})]';
        break;

      case DocumentType.audio:
        content = '[ATTACHED AUDIO: $fileName • ${_formatBytes(size)} • Audio file attached from device storage (${file.path})]';
        break;

      case DocumentType.archive:
        content = '[ATTACHED ARCHIVE: $fileName • ${_formatBytes(size)} • Archive file attached (${file.path})]';
        break;

      case DocumentType.binary:
        content = '[ATTACHED BINARY: $fileName • ${_formatBytes(size)} • Binary executable or data file (${file.path})]';
        break;
    }

    // Safety fallback for unexpected file content
    if (content.isEmpty && detectedType != DocumentType.pdf) {
      try {
        final sampleBytes = await file.openRead(0, 1024).first;
        if (!sampleBytes.contains(0)) {
          content = await file.readAsString();
        } else {
          content = '[Binary file content omitted (${_formatBytes(size)})]';
        }
      } catch (_) {
        content = '[Local file attached: ${file.path} (${_formatBytes(size)})]';
      }
    }

    content = content.trim();

    // Cache full raw text into memory for tools (like code_interpreter)
    activeAttachedFiles[fileName] = content;
    activeAttachedFiles[fileName.toLowerCase()] = content;

    bool isSampled = false;
    int? totalRows;
    int? totalCols;
    String? rawFullContent;

    // Check if file is CSV or TSV and eligible for smart adaptive token optimization
    final isCsvOrTsv = extension == 'csv' ||
        extension == 'tsv' ||
        fileName.toLowerCase().endsWith('.csv') ||
        fileName.toLowerCase().endsWith('.tsv');

    if (isCsvOrTsv && content.isNotEmpty) {
      final sampleResult = _sampleCsvOrTsv(content, fileName, size, extension);
      if (sampleResult.isSampled) {
        isSampled = true;
        totalRows = sampleResult.totalRows;
        totalCols = sampleResult.totalCols;
        rawFullContent = content;
        content = sampleResult.sampledText;
      }
    }

    if (content.length > maxExtractedCharacters) {
      content = '${content.substring(0, maxExtractedCharacters)}\n\n[Document truncated at 1M characters to prevent SQLite CursorWindow overflow]';
    }

    return StagedDocument(
      path: file.path,
      name: fileName,
      sizeBytes: size,
      extractedText: content,
      fileType: detectedType,
      isSampled: isSampled,
      totalRows: totalRows,
      totalColumns: totalCols,
      rawContent: rawFullContent,
    );
  }

  static ({
    bool isSampled,
    String sampledText,
    int totalRows,
    int totalCols,
    List<String> headers,
  }) _sampleCsvOrTsv(String rawContent, String fileName, int sizeBytes, String extension) {
    final isTsv = extension == 'tsv' || (!rawContent.contains(',') && rawContent.contains('\t'));
    final delimiter = isTsv ? '\t' : (rawContent.contains(';') && !rawContent.contains(',') ? ';' : ',');

    // Split lines robustly handling \r\n and \n
    final rawLines = rawContent.split(RegExp(r'\r?\n')).where((line) => line.trim().isNotEmpty).toList();
    if (rawLines.isEmpty) {
      return (isSampled: false, sampledText: rawContent, totalRows: 0, totalCols: 0, headers: const []);
    }

    final headerLine = rawLines.first;
    final headers = _parseCsvRow(headerLine, delimiter);
    final totalRows = rawLines.length - 1; // excluding header row
    final totalCols = headers.length;

    // If 50 rows or fewer, keep full content
    if (totalRows <= 50) {
      return (
        isSampled: false,
        sampledText: rawContent,
        totalRows: totalRows,
        totalCols: totalCols,
        headers: headers,
      );
    }

    // Deduce column data types from first few sample rows
    final sampleRows = rawLines.skip(1).take(5).map((l) => _parseCsvRow(l, delimiter)).toList();
    final colTypes = List<String>.generate(headers.length, (i) {
      bool allNum = true;
      bool allDate = true;
      int samples = 0;
      for (final row in sampleRows) {
        if (i < row.length && row[i].trim().isNotEmpty) {
          samples++;
          final val = row[i].trim();
          if (num.tryParse(val.replaceAll(RegExp(r'[$,%]'), '')) == null) {
            allNum = false;
          }
          if (!RegExp(r'^\d{4}[-/.]\d{1,2}[-/.]\d{1,2}|\d{1,2}[-/.]\d{1,2}[-/.]\d{2,4}').hasMatch(val)) {
            allDate = false;
          }
        }
      }
      if (samples == 0) return 'string';
      if (allNum) return 'number';
      if (allDate) return 'date';
      return 'string';
    });

    final headRows = rawLines.skip(1).take(5).toList();
    final tailRows = rawLines.length > 7 ? rawLines.skip(rawLines.length - 2).toList() : <String>[];

    final buffer = StringBuffer();
    buffer.writeln('[ATTACHED CSV: $fileName • ${_formatBytes(sizeBytes)} • Total: $totalRows rows, $totalCols columns (Adaptive Sampled: 5 head + 2 tail)]');
    buffer.write('Columns ($totalCols): ');
    buffer.writeln(headers.asMap().entries.map((e) {
      final type = e.key < colTypes.length ? colTypes[e.key] : 'string';
      return '${e.value} ($type)';
    }).join(', '));
    buffer.writeln();
    buffer.writeln('Head (First 5 rows):');
    buffer.writeln(headerLine);
    for (final row in headRows) {
      buffer.writeln(row);
    }
    if (tailRows.isNotEmpty) {
      buffer.writeln('...');
      buffer.writeln('Tail (Last 2 rows):');
      for (final row in tailRows) {
        buffer.writeln(row);
      }
    }
    buffer.writeln();
    buffer.writeln('[Note: Full dataset has $totalRows rows and is loaded locally in device memory. Use `code_interpreter` to query, filter, aggregate, or compute accurate statistics over the full dataset without token hallucination.]');

    return (
      isSampled: true,
      sampledText: buffer.toString().trim(),
      totalRows: totalRows,
      totalCols: totalCols,
      headers: headers,
    );
  }

  static List<String> _parseCsvRow(String line, String delimiter) {
    final values = <String>[];
    final sb = StringBuffer();
    bool inQuotes = false;
    for (int i = 0; i < line.length; i++) {
      final char = line[i];
      if (char == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          sb.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (char == delimiter && !inQuotes) {
        values.add(sb.toString().trim());
        sb.clear();
      } else {
        sb.write(char);
      }
    }
    values.add(sb.toString().trim());
    return values;
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static String formatAttachmentPayload(List<StagedDocument> documents) {
    if (documents.isEmpty) return '';

    final buffer = StringBuffer();
    for (final doc in documents) {
      if (doc.fileType == DocumentType.video && doc.videoInfo != null) {
        final v = doc.videoInfo!;
        final safePath = doc.path;
        buffer.writeln(
          '<attachment filename="${doc.name}" path="$safePath" size="${doc.formattedSize}" type="video" '
          'videoId="${v.videoId}" durationMs="${v.durationMs}" width="${v.width}" height="${v.height}" '
          'hasAudio="${v.hasAudio}" mimeType="${v.mimeType}" frames="${v.keyframes.length}" '
          'timestamps="${v.timestampsCsv}" mode="${v.analysisModeLabel}">',
        );
        buffer.writeln(
          '[ATTACHED VIDEO: ${doc.name} • ${doc.formattedSize} • ${v.formattedDuration} • ${v.resolutionLabel} • audio: ${v.hasAudio ? "yes" : "no"}]',
        );
        if (v.keyframes.isNotEmpty) {
          buffer.writeln(
            'Extracted ${v.keyframes.length} sequential keyframes (${v.timestampsSummary}).',
          );
        }
        buffer.writeln('</attachment>\n');
        continue;
      }

      final safeText = doc.extractedText.replaceAll('</attachment>', '&lt;/attachment&gt;');
      final sampledAttr = doc.isSampled ? ' sampled="true" rows="${doc.totalRows ?? 0}" cols="${doc.totalColumns ?? 0}"' : '';

      final ext = doc.name.contains('.') ? doc.name.split('.').last.toLowerCase() : '';
      final isMarkdownOrLargeDoc = ext == 'md' || ext == 'markdown' || ((ext == 'txt' || ext == 'json' || ext == 'csv') && doc.sizeBytes > 8192);
      final workspaceAttr = isMarkdownOrLargeDoc ? ' workspace="true"' : '';

      buffer.writeln('<attachment filename="${doc.name}" path="${doc.path}" size="${doc.formattedSize}" type="${doc.fileType.name}"$sampledAttr$workspaceAttr>');
      if (isMarkdownOrLargeDoc) {
        final lineCount = doc.extractedText.split('\n').length;
        buffer.writeln('[Document file saved in local session workspace: ${doc.name} (${doc.formattedSize} • ~$lineCount lines)]');
        buffer.writeln('The complete file is stored in your local session workspace. Use `read_file(path: "${doc.name}")` or `search_file(query: "...", path: "${doc.name}")` to inspect full or targeted contents on demand.');
      } else {
        buffer.writeln(safeText);
      }
      buffer.writeln('</attachment>\n');
    }
    return buffer.toString().trim();
  }

  /// Restores attached file contents from conversation history or local file paths into memory cache
  /// exclusively for the active session (clears previous session's files to prevent cross-session leakage).
  static Future<void> restoreAttachmentsFromMessages(List<ChatMessage> messages) async {
    activeAttachedFiles.clear();
    for (final msg in messages) {
      if (msg.role != MessageRole.user) continue;

      final xmlMatches = RegExp(r'<attachment\s+([^>]*?)>([\s\S]*?)</attachment>', caseSensitive: false).allMatches(msg.content);
      for (final match in xmlMatches) {
        final attrs = match.group(1) ?? '';
        final fnMatch = RegExp(r'filename="([^"]*)"', caseSensitive: false).firstMatch(attrs);
        final pathMatch = RegExp(r'path="([^"]*)"', caseSensitive: false).firstMatch(attrs);
        final fileName = fnMatch?.group(1)?.trim();
        final filePath = pathMatch?.group(1)?.trim();
        final body = (match.group(2) ?? '').replaceAll('&lt;/attachment&gt;', '</attachment>').trim();

        if (fileName != null && fileName.isNotEmpty) {
          // If active memory cache already has full unabridged content, skip
          if (activeAttachedFiles.containsKey(fileName) && !activeAttachedFiles[fileName]!.contains('Adaptive Sampled')) {
            continue;
          }

          // Skip raw string loading for binary media/archive/pdf files to prevent huge UTF-8 OOM
          final detected = detectFileType(fileName);
          final isBinaryMedia = detected == DocumentType.video ||
              detected == DocumentType.audio ||
              detected == DocumentType.archive ||
              detected == DocumentType.binary ||
              detected == DocumentType.pdf ||
              (detected == DocumentType.image && !fileName.toLowerCase().endsWith('.svg'));

          // Try re-reading from original file on device if available
          if (!isBinaryMedia && filePath != null && filePath.isNotEmpty) {
            try {
              final file = File(filePath);
              if (await file.exists()) {
                final fullText = await file.readAsString();
                activeAttachedFiles[fileName] = fullText.trim();
                activeAttachedFiles[fileName.toLowerCase()] = fullText.trim();
                continue;
              }
            } catch (_) {}
          }

          // Fallback to message attachment body
          if (body.isNotEmpty && !activeAttachedFiles.containsKey(fileName)) {
            activeAttachedFiles[fileName] = body;
            activeAttachedFiles[fileName.toLowerCase()] = body;
          }
        }
      }
    }
  }
}
