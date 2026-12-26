import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'agent_tool.dart';

class _CachedPage {
  final String content;
  final String sourceType;
  final DateTime fetchedAt;

  _CachedPage(this.content, this.sourceType, this.fetchedAt);
}

class WebFetchTool extends AgentTool {
  final Dio _dio;
  final String? tavilyApiKey;
  final String contextMode; // 'compact', 'balanced', or 'full'
  final int? defaultMaxChars;

  static const int _maxCacheEntries = 10;
  static const Duration _cacheTtl = Duration(minutes: 15);
  static const int _maxPdfBytes = 25 * 1024 * 1024; // 25 MB safety cap
  static const int _maxCachedChars = 1200000; // ~1.2M chars
  static final Map<String, _CachedPage> _pageCache = {};

  static void clearCache() => _pageCache.clear();

  WebFetchTool({
    Dio? dio,
    this.tavilyApiKey,
    this.contextMode = 'balanced',
    this.defaultMaxChars,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 25),
                headers: {
                  'User-Agent':
                      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
                  'Accept':
                      'text/html,application/xhtml+xml,application/xml;q=0.9,application/pdf;q=0.9,text/plain;q=0.8,*/*;q=0.7',
                  'Accept-Language': 'en-US,en;q=0.9',
                },
                followRedirects: true,
                maxRedirects: 5,
                validateStatus: (status) => status != null && status < 400,
              ),
            );

  @override
  String get name => 'web_fetch';

  @override
  String get description =>
      'Fetches the full content of a web page URL or PDF datasheet and converts it to clean markdown/text. '
      'Supports pagination via offset & max_chars for long documents, and targeted in-page search via query '
      '(ideal for jumping straight to sections like "Absolute Maximum Ratings" or "Pinout" inside large datasheets).';

  @override
  Map<String, dynamic> get parametersSchema => {
        'type': 'object',
        'properties': {
          'url': {
            'type': 'string',
            'description': 'The full HTTP or HTTPS URL of the web page or PDF datasheet to fetch.',
          },
          'offset': {
            'type': 'integer',
            'description':
                'Optional 0-indexed character offset to continue reading a long document from where the previous chunk stopped.',
          },
          'max_chars': {
            'type': 'integer',
            'description':
                'Optional maximum characters to return in this response (1000-60000). Omit to use the active context density default.',
          },
          'query': {
            'type': 'string',
            'description':
                'Optional keyword or section title to search inside the fetched page or PDF datasheet (e.g. "Pinout", "Electrical Characteristics"). Returns matching sections with page/offset markers.',
          },
        },
        'required': ['url'],
      };

  int _resolveDefaultMaxChars() {
    if (defaultMaxChars != null && defaultMaxChars! > 0) {
      return defaultMaxChars!.clamp(1000, 60000);
    }
    switch (contextMode.trim().toLowerCase()) {
      case 'compact':
        return 10000;
      case 'full':
        return 40000;
      case 'balanced':
      default:
        return 24000;
    }
  }

  static int? _parseInt(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw.toString());
  }

  @override
  Future<String> execute(Map<String, dynamic> arguments) async {
    try {
      return await _executeInternal(arguments).timeout(
        const Duration(seconds: 35),
        onTimeout: () => 'Fetch timed out after 35 seconds.',
      );
    } catch (e) {
      return 'Error fetching URL: $e';
    }
  }

  Future<String> _executeInternal(Map<String, dynamic> arguments) async {
    final url = arguments['url'] as String?;
    if (url == null || url.trim().isEmpty) {
      return 'Error: No URL provided for web_fetch.';
    }

    var trimmedUrl = url.trim();

    // URL Normalization: ensure proper protocol
    if (!trimmedUrl.startsWith('http://') && !trimmedUrl.startsWith('https://')) {
      if (trimmedUrl.contains('.') && !trimmedUrl.contains(' ')) {
        trimmedUrl = 'https://$trimmedUrl';
      } else {
        return 'Error: "$trimmedUrl" is not a valid web URL. Please provide a full URL like https://example.com or use web_search for keyword queries.';
      }
    }

    final requestedMax = _parseInt(arguments['max_chars']);
    final effectiveMaxChars = (requestedMax != null && requestedMax > 0)
        ? requestedMax.clamp(1000, 60000)
        : _resolveDefaultMaxChars();
    final offset = (_parseInt(arguments['offset']) ?? 0).clamp(0, _maxCachedChars);
    final query = arguments['query']?.toString().trim();

    final fetched = await _fetchOrGetCached(trimmedUrl);
    if (fetched.error != null) {
      return fetched.error!;
    }

    final fullText = fetched.content;
    if (fullText.isEmpty) {
      return 'Web page fetched successfully but contained no readable text.';
    }

    if (query != null && query.isNotEmpty) {
      return searchDocumentContent(
        fullText,
        query,
        effectiveMaxChars,
        url: trimmedUrl,
      );
    }

    return sliceDocumentWindow(
      fullText,
      trimmedUrl,
      offset,
      effectiveMaxChars,
      sourceType: fetched.sourceType,
    );
  }

  static bool _looksLikePdfUrl(String url) {
    try {
      final path = Uri.parse(url).path.toLowerCase();
      return path.endsWith('.pdf');
    } catch (_) {
      return url.toLowerCase().contains('.pdf');
    }
  }

  Future<({String content, String sourceType, String? error})> _fetchOrGetCached(String url) async {
    final now = DateTime.now();
    final cached = _pageCache[url];
    if (cached != null) {
      if (now.difference(cached.fetchedAt) <= _cacheTtl) {
        return (content: cached.content, sourceType: '${cached.sourceType} (cached)', error: null);
      } else {
        _pageCache.remove(url);
      }
    }

    String content = '';
    String sourceType = 'web';
    String? lastError;

    final isPdfUrl = _looksLikePdfUrl(url);

    // For direct PDF URLs (e.g. component datasheets), parse locally page-by-page first
    // to preserve every page completely without API truncation or wasting credits.
    if (isPdfUrl) {
      final direct = await _fetchDirect(url);
      if (direct.content.isNotEmpty) {
        content = direct.content;
        sourceType = direct.sourceType;
      } else {
        lastError = direct.error;
      }
    }

    // Standard pages (or PDF fallback if direct fetch was blocked by anti-bot)
    if (content.isEmpty && tavilyApiKey != null && tavilyApiKey!.trim().isNotEmpty) {
      try {
        final tavilyResult = await _fetchViaTavilyExtract(url).timeout(
          const Duration(seconds: 18),
          onTimeout: () => '',
        );
        if (tavilyResult.isNotEmpty) {
          content = tavilyResult;
          sourceType = 'tavily_extract';
        }
      } catch (_) {
        // Fallback to Jina Reader
      }
    }

    if (content.isEmpty) {
      try {
        final jinaResult = await _fetchViaJina(url).timeout(
          const Duration(seconds: 20),
          onTimeout: () => '',
        );
        if (jinaResult.isNotEmpty) {
          content = jinaResult;
          sourceType = 'jina_reader';
        }
      } catch (_) {
        // Fallback to direct HTTP fetch
      }
    }

    if (content.isEmpty && !isPdfUrl) {
      final direct = await _fetchDirect(url);
      if (direct.content.isNotEmpty) {
        content = direct.content;
        sourceType = direct.sourceType;
      } else {
        lastError = direct.error;
      }
    }

    if (content.isEmpty) {
      return (
        content: '',
        sourceType: sourceType,
        error: lastError ?? 'Failed to extract readable content from $url.',
      );
    }

    final boundedContent = content.length > _maxCachedChars
        ? '${content.substring(0, _maxCachedChars)}\n\n[Document capped at 1.2M characters]'
        : content;

    _putCache(url, boundedContent, sourceType);
    return (content: boundedContent, sourceType: sourceType, error: null);
  }

  static void _putCache(String url, String content, String sourceType) {
    if (_pageCache.length >= _maxCacheEntries && !_pageCache.containsKey(url)) {
      String? oldestKey;
      DateTime? oldestTime;
      for (final entry in _pageCache.entries) {
        if (oldestTime == null || entry.value.fetchedAt.isBefore(oldestTime)) {
          oldestTime = entry.value.fetchedAt;
          oldestKey = entry.key;
        }
      }
      if (oldestKey != null) {
        _pageCache.remove(oldestKey);
      }
    }
    _pageCache[url] = _CachedPage(content, sourceType, DateTime.now());
  }

  Future<String> _fetchViaJina(String targetUrl) async {
    final jinaUrl = 'https://r.jina.ai/$targetUrl';
    final response = await _dio.get<String>(
      jinaUrl,
      options: Options(
        responseType: ResponseType.plain,
        headers: {
          'X-Return-Format': 'markdown',
        },
      ),
    );

    if (response.statusCode == 200 && response.data != null) {
      final text = response.data!.trim();
      if (text.isNotEmpty) {
        return text;
      }
    }
    return '';
  }

  Future<String> _fetchViaTavilyExtract(String targetUrl) async {
    final response = await _dio.post(
      'https://api.tavily.com/extract',
      data: {
        'api_key': tavilyApiKey!.trim(),
        'urls': [targetUrl],
      },
      options: Options(
        headers: {'Content-Type': 'application/json'},
        responseType: ResponseType.json,
      ),
    );

    if (response.statusCode == 200 && response.data is Map) {
      final results = response.data['results'] as List<dynamic>?;
      if (results != null && results.isNotEmpty) {
        final item = results.first as Map<String, dynamic>;
        final rawContent = item['raw_content']?.toString().trim() ?? '';
        if (rawContent.isNotEmpty) {
          return rawContent;
        }
      }
    }
    return '';
  }

  Future<({String content, String sourceType, String? error})> _fetchDirect(String targetUrl) async {
    try {
      final response = await _dio
          .get<List<int>>(
            targetUrl,
            options: Options(responseType: ResponseType.bytes),
          )
          .timeout(
            const Duration(seconds: 22),
            onTimeout: () => throw TimeoutException('Connection timed out while loading $targetUrl'),
          );

      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) {
        return (content: '', sourceType: 'direct', error: 'Web page returned empty content.');
      }

      final contentType = (response.headers.value('content-type') ?? '').toLowerCase();
      final startsWithPdfMagic = bytes.length >= 4 &&
          bytes[0] == 0x25 && // %
          bytes[1] == 0x50 && // P
          bytes[2] == 0x44 && // D
          bytes[3] == 0x46;   // F

      if (contentType.contains('application/pdf') || startsWithPdfMagic) {
        if (bytes.length > _maxPdfBytes) {
          return (
            content: '',
            sourceType: 'pdf',
            error: 'PDF file exceeds 25 MB safety limit (${(bytes.length / (1024 * 1024)).toStringAsFixed(1)} MB).',
          );
        }
        final extracted = extractPdfText(bytes);
        if (extracted.isEmpty) {
          return (
            content: '',
            sourceType: 'pdf',
            error: 'PDF fetched but contained no extractable text layer (may be scanned images).',
          );
        }
        return (content: extracted, sourceType: 'pdf', error: null);
      }

      final decodedText = utf8.decode(bytes, allowMalformed: true);
      if (decodedText.trim().isEmpty) {
        return (content: '', sourceType: 'direct', error: 'Web page returned empty content.');
      }

      if (contentType.contains('text/plain') ||
          contentType.contains('text/markdown') ||
          contentType.contains('application/json')) {
        return (content: decodedText.trim(), sourceType: 'direct_text', error: null);
      }

      final structured = extractStructuredHtmlText(decodedText);
      if (structured.isEmpty) {
        return (
          content: '',
          sourceType: 'direct_html',
          error: 'Web page fetched successfully but contained no readable text.',
        );
      }
      return (content: structured, sourceType: 'direct_html', error: null);
    } on TimeoutException {
      return (
        content: '',
        sourceType: 'direct',
        error: 'Failed to load $targetUrl (Request timed out after 22s).',
      );
    } on DioException catch (e) {
      return (
        content: '',
        sourceType: 'direct',
        error: 'Failed to fetch $targetUrl: ${e.message ?? e.type.name}',
      );
    } catch (e) {
      return (content: '', sourceType: 'direct', error: 'Failed to fetch $targetUrl: $e');
    }
  }

  /// Extracts text page-by-page from a PDF byte buffer with explicit `[Page X/Y]` markers.
  static String extractPdfText(List<int> bytes) {
    final PdfDocument document = PdfDocument(inputBytes: bytes);
    try {
      final pageCount = document.pages.count;
      final extractor = PdfTextExtractor(document);
      final buf = StringBuffer();
      buf.writeln('[PDF Document • $pageCount pages]');
      for (int i = 0; i < pageCount; i++) {
        final pageText = extractor
            .extractText(startPageIndex: i, endPageIndex: i)
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n')
            .trim();
        if (pageText.isNotEmpty) {
          buf.writeln('\n--- [Page ${i + 1}/$pageCount] ---');
          buf.writeln(pageText);
        }
      }
      return buf.toString().trim();
    } finally {
      document.dispose();
    }
  }

  /// Extracts readable text from HTML while preserving headings, lists, and table rows (`|`).
  static String extractStructuredHtmlText(String htmlString) {
    final document = html_parser.parse(htmlString);

    document
        .querySelectorAll(
          'script, style, noscript, nav, footer, header, svg, iframe, form, button, aside',
        )
        .forEach((el) => el.remove());

    final title = document.querySelector('title')?.text.trim();
    final body = document.body;
    if (body == null) return '';

    final buf = StringBuffer();
    if (title != null && title.isNotEmpty) {
      buf.writeln('# $title\n');
    }

    _appendDomNode(body, buf);

    return buf
        .toString()
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n[ \t]+'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static void _appendDomNode(dom.Node node, StringBuffer buf) {
    if (node is dom.Text) {
      final normalized = node.text.replaceAll(RegExp(r'[ \t\r\n]+'), ' ');
      if (normalized.trim().isNotEmpty) {
        buf.write(normalized);
      }
      return;
    }

    if (node is! dom.Element) return;
    final tag = node.localName?.toLowerCase() ?? '';

    if (tag == 'br') {
      buf.write('\n');
      return;
    }

    if (tag == 'tr') {
      final cells = node.children
          .where((c) => c.localName == 'td' || c.localName == 'th')
          .map((c) => c.text.replaceAll(RegExp(r'\s+'), ' ').trim())
          .where((t) => t.isNotEmpty)
          .toList();
      if (cells.isNotEmpty) {
        buf.write('\n${cells.join(' | ')}\n');
      }
      return;
    }

    if (tag == 'pre') {
      final preText = node.text.trim();
      if (preText.isNotEmpty) {
        buf.write('\n$preText\n');
      }
      return;
    }

    final isHeading = tag == 'h1' || tag == 'h2' || tag == 'h3' || tag == 'h4' || tag == 'h5' || tag == 'h6';
    final isBlock = isHeading ||
        tag == 'p' ||
        tag == 'div' ||
        tag == 'section' ||
        tag == 'article' ||
        tag == 'blockquote' ||
        tag == 'table' ||
        tag == 'ul' ||
        tag == 'ol';

    if (isHeading) {
      final level = int.tryParse(tag.substring(1)) ?? 2;
      buf.write('\n${'#' * level} ');
    } else if (tag == 'li') {
      buf.write('\n- ');
    } else if (isBlock) {
      buf.write('\n');
    }

    for (final child in node.nodes) {
      _appendDomNode(child, buf);
    }

    if (isBlock || tag == 'li') {
      buf.write('\n');
    }
  }

  /// Slices a clean line-aligned character window with continuation metadata.
  static String sliceDocumentWindow(
    String fullText,
    String url,
    int offset,
    int maxChars, {
    String? sourceType,
  }) {
    final total = fullText.length;
    if (offset >= total) {
      return '[Offset $offset exceeds document length ($total total characters). Nothing more to read.]';
    }

    if (offset == 0 && total <= maxChars) {
      return fullText;
    }

    var end = (offset + maxChars).clamp(0, total);
    if (end < total) {
      final minBreak = offset + (maxChars * 0.8).round();
      final lastNewline = fullText.lastIndexOf('\n', end);
      if (lastNewline >= minBreak && lastNewline > offset) {
        end = lastNewline;
      }
    }

    final slice = fullText.substring(offset, end).trim();
    final pct = total > 0 ? ((end / total) * 100).round() : 100;
    final label = sourceType ?? 'web';

    final buf = StringBuffer();
    if (end < total) {
      buf.writeln('[Document Chunk ($label): chars $offset-$end of $total total ($pct%)]');
      buf.writeln();
      buf.writeln(slice);
      buf.writeln();
      buf.write(
        '[More content available (${total - end} chars remaining). To continue reading, call web_fetch(url: "$url", offset: $end) or search sections with web_fetch(url: "$url", query: "section or keyword").]',
      );
    } else {
      buf.writeln('[Document Chunk ($label): chars $offset-$total of $total total (100% • End of document)]');
      buf.writeln();
      buf.write(slice);
    }
    return buf.toString();
  }

  /// Searches inside a large fetched document/PDF for matching keywords or sections
  /// and returns merged contextual excerpts with page markers.
  static String searchDocumentContent(
    String fullText,
    String query,
    int maxChars, {
    required String url,
  }) {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) {
      return sliceDocumentWindow(fullText, url, 0, maxChars);
    }

    final lines = fullText.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final queryLower = cleanQuery.toLowerCase();
    final tokens = queryLower
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toList();

    final pageMarkers = List<String?>.filled(lines.length, null);
    String? currentPage;
    final pageRegex = RegExp(r'^---\s*\[Page\s+\d+/\d+\]\s*---$');

    final exactMatchLines = <int>[];
    final tokenMatchLines = <int>[];

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (pageRegex.hasMatch(line.trim())) {
        currentPage = line.trim();
      }
      pageMarkers[i] = currentPage;

      final lower = line.toLowerCase();
      if (lower.contains(queryLower)) {
        exactMatchLines.add(i);
      } else if (tokens.length >= 2) {
        final nextLineLower = (i + 1 < lines.length) ? lines[i + 1].toLowerCase() : '';
        final combined = '$lower $nextLineLower';
        if (tokens.every((t) => combined.contains(t))) {
          tokenMatchLines.add(i);
        }
      }
    }

    final matchedLines = exactMatchLines.isNotEmpty ? exactMatchLines : tokenMatchLines;
    if (matchedLines.isEmpty) {
      return 'No matches found for "$cleanQuery" in $url (${fullText.length} total characters). '
          'Try a shorter keyword or read sequentially with web_fetch(url: "$url", offset: 0).';
    }

    // Merge overlapping context windows (6 lines before, 22 lines after)
    final ranges = <({int start, int end})>[];
    for (final hit in matchedLines) {
      final s = (hit - 6).clamp(0, lines.length - 1);
      final e = (hit + 22).clamp(0, lines.length - 1);
      if (ranges.isNotEmpty && s <= ranges.last.end + 2) {
        final prev = ranges.removeLast();
        ranges.add((start: prev.start, end: e > prev.end ? e : prev.end));
      } else {
        ranges.add((start: s, end: e));
      }
    }

    final out = StringBuffer();
    out.writeln(
      '[In-Page Search for "$cleanQuery" in $url • ${matchedLines.length} hits across ${ranges.length} section(s) • Total document: ${fullText.length} chars]',
    );

    int includedSections = 0;
    for (final range in ranges) {
      final sectionBuf = StringBuffer();
      final pageTag = pageMarkers[range.start];
      sectionBuf.writeln();
      if (pageTag != null && !lines[range.start].contains(pageTag)) {
        sectionBuf.writeln('$pageTag (context)');
      }
      for (int i = range.start; i <= range.end; i++) {
        sectionBuf.writeln(lines[i]);
      }
      final sectionText = sectionBuf.toString().trimRight();
      if (out.length + sectionText.length + 120 > maxChars && includedSections > 0) {
        out.writeln();
        out.write(
          '[Remaining ${ranges.length - includedSections} matching section(s) omitted to fit $maxChars chars. Refine query for narrower results or read via offset.]',
        );
        break;
      }
      out.writeln(sectionText);
      includedSections++;
    }

    return out.toString().trim();
  }
}
