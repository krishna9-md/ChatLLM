import 'dart:async';
import 'package:dio/dio.dart';
import 'agent_tool.dart';

class WebSearchTool implements AgentTool {
  final Dio _dio;
  final String? tavilyApiKey;
  final String? exaApiKey;
  final String selectedEngine; // 'tavily' or 'exa'
  final String searchEffort; // 'standard' or 'deep'
  final String contextMode; // 'compact', 'balanced', or 'full'

  WebSearchTool({
    Dio? dio,
    this.tavilyApiKey,
    this.exaApiKey,
    this.selectedEngine = 'tavily',
    this.searchEffort = 'standard',
    this.contextMode = 'balanced',
  })  : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 28),
                headers: {
                  'User-Agent':
                      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
                },
              ),
            );

  @override
  String get name => 'web_search';

  @override
  String get description =>
      'Search the web for real-time information, current facts, and research data using Tavily Search API or Exa AI Neural Search.';

  @override
  Map<String, dynamic> get parametersSchema => {
        'type': 'object',
        'properties': {
          'query': {
            'type': 'string',
            'description': 'The topic or query to search on the live web.',
          },
          'max_results': {
            'type': 'integer',
            'description': 'Maximum number of search results to return (default 5).',
          }
        },
        'required': ['query'],
      };

  @override
  Map<String, dynamic> toOpenAISchema() => {
        'type': 'function',
        'function': {
          'name': name,
          'description': description,
          'parameters': parametersSchema,
        },
      };

  @override
  Map<String, dynamic> toAnthropicSchema() => {
        'name': name,
        'description': description,
        'input_schema': parametersSchema,
      };

  @override
  Future<String> execute(Map<String, dynamic> args) async {
    final query = args['query'] as String?;
    if (query == null || query.trim().isEmpty) {
      return 'Error: "query" parameter is required for web_search.';
    }

    final maxResults = (args['max_results'] as int?) ?? 5;
    final cleanQuery = query.trim();

    // Route directly to selected engine (Tavily or Exa)
    if (selectedEngine == 'exa') {
      if (exaApiKey == null || exaApiKey!.trim().isEmpty) {
        return 'Error: Exa AI API Key is not configured. Please set your API key in Settings -> Tools & Search Engine.';
      }
      return await _searchExa(cleanQuery, maxResults);
    } else {
      // Default: Tavily Search API
      if (tavilyApiKey == null || tavilyApiKey!.trim().isEmpty) {
        return 'Error: Tavily Search API Key is not configured. Please set your API key in Settings -> Tools & Search Engine.';
      }
      return await _searchTavily(cleanQuery, maxResults);
    }
  }

  String get _normalizedContextMode {
    switch (contextMode.trim().toLowerCase()) {
      case 'compact':
        return 'compact';
      case 'full':
        return 'full';
      default:
        return 'balanced';
    }
  }

  Future<String> _searchTavily(String query, int maxResults) async {
    final isDeep = searchEffort == 'deep';
    final depth = isDeep ? 'advanced' : 'basic';
    final mode = _normalizedContextMode;

    final int effectiveMaxResults;
    final int snippetLimit;
    final bool includeRawContent;
    final int maxPerDomain;

    switch (mode) {
      case 'compact':
        effectiveMaxResults = isDeep ? maxResults.clamp(1, 8) : (maxResults > 4 ? 4 : maxResults.clamp(1, 4));
        snippetLimit = isDeep ? 1500 : 800;
        includeRawContent = false;
        maxPerDomain = 2;
        break;
      case 'full':
        effectiveMaxResults = maxResults.clamp(1, 10);
        snippetLimit = isDeep ? 10000 : 5500;
        includeRawContent = true;
        maxPerDomain = 4;
        break;
      case 'balanced':
      default:
        effectiveMaxResults = isDeep ? maxResults.clamp(1, 10) : maxResults.clamp(1, 6);
        snippetLimit = isDeep ? 5500 : 2400;
        includeRawContent = isDeep;
        maxPerDomain = 3;
        break;
    }

    final payload = <String, dynamic>{
      'api_key': tavilyApiKey!.trim(),
      'query': query,
      'search_depth': depth,
      'max_results': effectiveMaxResults,
      'include_usage': true,
      'include_images': true,
      'include_answer': false,
      'include_raw_content': includeRawContent,
    };
    if (isDeep && mode != 'compact') {
      payload['chunks_per_source'] = 3;
    }

    try {
      final response = await _dio.post(
        'https://api.tavily.com/search',
        data: payload,
      ).timeout(const Duration(seconds: 28));

      if (response.statusCode == 200 && response.data is Map) {
        final results = response.data['results'] as List<dynamic>?;
        if (results == null || results.isEmpty) {
          return 'No results found on Tavily for "$query".';
        }

        final buffer = StringBuffer();
        buffer.writeln('Tavily Search Results ($depth effort, $mode context) for "$query":\n');

        // Extract clean product/web images (max 4 relevant images)
        final cleanImages = _extractCleanImages(response.data['images'], 4);
        if (cleanImages.isNotEmpty) {
          buffer.writeln('Images:');
          for (final img in cleanImages) {
            buffer.writeln('- $img');
          }
          buffer.writeln();
        }

        final domainCounts = <String, int>{};
        var rank = 1;

        for (var i = 0; i < results.length; i++) {
          final item = results[i] as Map<String, dynamic>;
          final rawUrl = (item['url'] ?? '').toString().trim();
          final cleanUrl = _cleanUrl(rawUrl);

          if (!_shouldIncludeResult(cleanUrl, domainCounts, maxPerDomain)) continue;

          final title = (item['title'] ?? 'Source $rank').toString().trim();
          final snippetContent = (item['content'] ?? '').toString().trim();
          final rawContent = (item['raw_content'] ?? '').toString().trim();
          final preferredRaw = rawContent.length > snippetContent.length ? rawContent : snippetContent;

          final cleanedFull = _cleanText(preferredRaw);
          final wasTruncated = cleanedFull.length > snippetLimit;
          final boundedContent = _truncateAtBoundary(cleanedFull, snippetLimit);

          buffer.writeln('$rank. **$title**');
          if (cleanUrl.isNotEmpty) buffer.writeln('   URL: $cleanUrl');
          if (boundedContent.isNotEmpty) {
            buffer.writeln('   Content: $boundedContent');
            if (wasTruncated && cleanUrl.isNotEmpty) {
              buffer.writeln(
                '   [Excerpt capped at $snippetLimit/${cleanedFull.length} chars; use web_fetch(url: "$cleanUrl", query: "...") or web_fetch(url: "$cleanUrl", offset: 0) for full page/datasheet]',
              );
            }
            buffer.writeln();
          }
          rank++;
        }
        return buffer.toString().trim();
      }

      return 'No valid response received from Tavily API.';
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401) {
        return 'Tavily Error (401): Invalid API Key. Please verify your key in Settings.';
      } else if (code == 429) {
        return 'Tavily Error (429): Monthly search limit or rate limit exceeded.';
      } else if (code == 402) {
        return 'Tavily Error (402): Account credits exhausted.';
      }
      return 'Tavily Request Error: ${e.message ?? e.toString()}';
    } catch (e) {
      return 'Tavily Search Failed: $e';
    }
  }

  Future<String> _searchExa(String query, int maxResults) async {
    final isDeep = searchEffort == 'deep';
    final searchType = isDeep ? 'neural' : 'fast';
    final mode = _normalizedContextMode;

    final int effectiveMaxResults;
    final int snippetLimit;
    final int maxPerDomain;

    switch (mode) {
      case 'compact':
        effectiveMaxResults = isDeep ? maxResults.clamp(1, 8) : (maxResults > 4 ? 4 : maxResults.clamp(1, 4));
        snippetLimit = isDeep ? 1800 : 900;
        maxPerDomain = 2;
        break;
      case 'full':
        effectiveMaxResults = maxResults.clamp(1, 10);
        snippetLimit = isDeep ? 12000 : 6000;
        maxPerDomain = 4;
        break;
      case 'balanced':
      default:
        effectiveMaxResults = isDeep ? maxResults.clamp(1, 10) : maxResults.clamp(1, 6);
        snippetLimit = isDeep ? 6500 : 2800;
        maxPerDomain = 3;
        break;
    }

    try {
      final response = await _dio.post(
        'https://api.exa.ai/search',
        data: {
          'query': query,
          'numResults': effectiveMaxResults,
          'type': searchType,
          'contents': {
            'text': {'maxCharacters': snippetLimit}
          }
        },
        options: Options(
          headers: {
            'x-api-key': exaApiKey!.trim(),
            'Content-Type': 'application/json',
          },
        ),
      ).timeout(const Duration(seconds: 28));

      if (response.statusCode == 200 && response.data is Map) {
        final results = response.data['results'] as List<dynamic>?;
        if (results == null || results.isEmpty) {
          return 'No results found on Exa AI for "$query".';
        }

        final buffer = StringBuffer();
        buffer.writeln('Exa AI Neural Search Results ($searchType effort, $mode context) for "$query":\n');

        final domainCounts = <String, int>{};
        var rank = 1;

        for (var i = 0; i < results.length; i++) {
          final item = results[i] as Map<String, dynamic>;
          final rawUrl = (item['url'] ?? '').toString().trim();
          final cleanUrl = _cleanUrl(rawUrl);

          if (!_shouldIncludeResult(cleanUrl, domainCounts, maxPerDomain)) continue;

          final title = (item['title'] ?? 'Source $rank').toString().trim();
          var rawText = (item['text'] ?? '').toString().trim();
          if (rawText.isEmpty && item['highlights'] is List) {
            rawText = (item['highlights'] as List).map((e) => e.toString()).join('\n');
          }

          final cleanedFull = _cleanText(rawText);
          final wasTruncated = cleanedFull.length > snippetLimit || rawText.length >= snippetLimit - 20;
          final boundedContent = _truncateAtBoundary(cleanedFull, snippetLimit);

          buffer.writeln('$rank. **$title**');
          if (cleanUrl.isNotEmpty) buffer.writeln('   URL: $cleanUrl');
          if (boundedContent.isNotEmpty) {
            buffer.writeln('   Content: $boundedContent');
            if (wasTruncated && cleanUrl.isNotEmpty) {
              buffer.writeln(
                '   [Excerpt capped at ~$snippetLimit chars; use web_fetch(url: "$cleanUrl", query: "...") or web_fetch(url: "$cleanUrl", offset: 0) for full page/datasheet]',
              );
            }
            buffer.writeln();
          }
          rank++;
        }
        return buffer.toString().trim();
      }

      return 'No valid response received from Exa AI.';
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401) {
        return 'Exa AI Error (401): Invalid API Key. Please verify your key in Settings.';
      } else if (code == 402) {
        return 'Exa AI Error (402): Account credit balance is exhausted. Please check dashboard.exa.ai or switch to Tavily.';
      } else if (code == 429) {
        return 'Exa AI Error (429): Rate limit reached. Please wait a moment.';
      }
      return 'Exa AI Request Error: ${e.message ?? e.toString()}';
    } catch (e) {
      return 'Exa AI Search Failed: $e';
    }
  }

  // --- Visible for testing helper delegates ---
  static String cleanUrl(String rawUrl) => _cleanUrl(rawUrl);
  static String cleanSnippet(String rawText, int maxChars) => _cleanSnippet(rawText, maxChars);
  static List<String> extractCleanImages(dynamic rawImages, int maxImages) => _extractCleanImages(rawImages, maxImages);
  static bool shouldIncludeResult(String url, Map<String, int> domainCounts, int maxPerDomain) =>
      _shouldIncludeResult(url, domainCounts, maxPerDomain);

  /// Cleans tracking query parameters from URLs (utm_*, gclid, fbclid, spm, etc.)
  /// to save valuable prompt tokens while keeping clean functional URLs.
  static String _cleanUrl(String rawUrl) {
    if (rawUrl.isEmpty) return rawUrl;
    try {
      final uri = Uri.parse(rawUrl);
      if (!uri.hasQuery) return rawUrl;

      final filtered = Map<String, String>.from(uri.queryParameters);
      const trackingKeys = {
        'utm_source', 'utm_medium', 'utm_campaign', 'utm_term', 'utm_content', 'utm_id',
        'fbclid', 'gclid', 'gclsrc', 'dclid', 'zanpid', 'msclkid',
        'spm', 'spm_id', 'scm', 'pvid', 'tracking_id', 'ref', 'ref_', 'ref_src',
        'source', '_hsenc', '_hsmi', 'mc_cid', 'mc_eid', 'igshid',
      };

      filtered.removeWhere((key, _) => trackingKeys.contains(key.toLowerCase()) || key.toLowerCase().startsWith('utm_'));

      if (filtered.isEmpty) {
        return uri.replace(query: '').toString().replaceAll(RegExp(r'\?$'), '');
      } else {
        return uri.replace(queryParameters: filtered).toString();
      }
    } catch (_) {
      return rawUrl;
    }
  }

  /// Removes common web noise, cookie banners, and excessive whitespace
  /// without destroying legitimate technical/prose lines.
  static String _cleanText(String rawText) {
    if (rawText.isEmpty) return '';

    var text = rawText;

    // Normalize newlines and spaces
    text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    text = text.replaceAll(RegExp(r'[ \t]+'), ' ');

    // Strip genuine boilerplate lines only (never eat technical sentences containing "manage" or "accept")
    final noiseRegexes = [
      RegExp(
        r'^\s*(?:accept|agree to|manage|reject|decline|we use|this (?:site|website) uses)[^\n]{0,160}\b(?:cookies?|consent)\b[^\n]*$',
        caseSensitive: false,
        multiLine: true,
      ),
      RegExp(
        r'^\s*(?:kebijakan privasi|privacy policy|cookie policy|terms of (?:service|use)|syarat dan ketentuan)\s*(?:[|\-·•].*)?$',
        caseSensitive: false,
        multiLine: true,
      ),
      RegExp(
        r'^\s*(?:menu|navigasi|skip to\s+(?:main\s+)?content|login|daftar|masuk|sign in|sign up|subscribe|newsletter|all rights reserved|hak cipta dilindungi)[\.\s]*$',
        caseSensitive: false,
        multiLine: true,
      ),
      RegExp(
        r'^\s*(?:share on|bagikan ke|follow us on|ikuti kami di)\s+(?:facebook|twitter|x|instagram|whatsapp|telegram|tiktok)[^\n]*$',
        caseSensitive: false,
        multiLine: true,
      ),
      RegExp(
        r'^\s*(?:iklan|advertisement|sponsored|promoted)\s*$',
        caseSensitive: false,
        multiLine: true,
      ),
    ];

    for (final reg in noiseRegexes) {
      text = text.replaceAll(reg, '');
    }

    // Collapse multiple consecutive newlines
    return text.replaceAll(RegExp(r'\n\s*\n\s*\n+'), '\n\n').trim();
  }

  static String _truncateAtBoundary(String text, int maxChars) {
    if (text.length <= maxChars) return text;
    var cut = text.substring(0, maxChars);
    final lastSentenceEnd = cut.lastIndexOf(RegExp(r'[\.\n\?!]'));
    if (lastSentenceEnd > maxChars * 0.65) {
      cut = cut.substring(0, lastSentenceEnd + 1);
    }
    return cut.trim();
  }

  /// Removes common web noise, cookie notices, and excessive whitespace,
  /// then truncates neatly to [maxChars] at sentence/line boundaries.
  static String _cleanSnippet(String rawText, int maxChars) {
    final cleaned = _cleanText(rawText);
    return _truncateAtBoundary(cleaned, maxChars);
  }

  /// Filters and extracts up to [maxImages] high-quality image URLs
  /// excluding SVG icons, logos, favicons, badges, and tracking pixels.
  static List<String> _extractCleanImages(dynamic rawImages, int maxImages) {
    if (rawImages == null || rawImages is! List) return const [];

    final validUrls = <String>[];
    final seen = <String>{};

    const noiseExtensions = {'.svg', '.ico', '.gif'};
    const noiseKeywords = {
      'favicon', 'logo', 'avatar', 'icon', 'pixel', '1x1', 'badge',
      'star', 'tracking', 'spacer', 'spinner', 'loading', 'placeholder',
    };

    for (final item in rawImages) {
      String? url;
      if (item is String) {
        url = item.trim();
      } else if (item is Map) {
        url = (item['url'] ?? item['image'] ?? item['src'])?.toString().trim();
      }

      if (url == null || url.isEmpty) continue;
      if (!url.startsWith('http://') && !url.startsWith('https://')) continue;

      final urlLower = url.toLowerCase();
      if (noiseExtensions.any((ext) => urlLower.contains(ext))) continue;
      if (noiseKeywords.any((kw) => urlLower.contains(kw))) continue;

      final clean = _cleanUrl(url);
      if (seen.add(clean)) {
        validUrls.add(clean);
        if (validUrls.length >= maxImages) break;
      }
    }

    return validUrls;
  }

  /// Enforces domain-level diversity, allowing at most [maxPerDomain] results.
  static bool _shouldIncludeResult(String url, Map<String, int> domainCounts, int maxPerDomain) {
    if (url.isEmpty) return true;
    try {
      final host = Uri.parse(url).host.toLowerCase();
      if (host.isEmpty) return true;
      final count = domainCounts[host] ?? 0;
      if (count >= maxPerDomain) return false;
      domainCounts[host] = count + 1;
      return true;
    } catch (_) {
      return true;
    }
  }

  /// Official Tavily Usage & Quota Query Endpoint (GET https://api.tavily.com/usage)
  static Future<Map<String, dynamic>?> fetchTavilyUsage(String apiKey, {Dio? dio}) async {
    if (apiKey.trim().isEmpty) return null;
    try {
      final client = dio ?? Dio();
      final response = await client.get<dynamic>(
        'https://api.tavily.com/usage',
        options: Options(
          headers: {
            'Authorization': 'Bearer ${apiKey.trim()}',
          },
        ),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200 && response.data is Map) {
        return Map<String, dynamic>.from(response.data as Map);
      }
    } catch (_) {}
    return null;
  }
}
