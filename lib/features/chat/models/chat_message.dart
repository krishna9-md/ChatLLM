import 'dart:convert';

enum MessageRole {
  user,
  assistant,
  system,
  tool,
}

class ToolCall {
  final String id;
  final String name;
  final Map<String, dynamic> arguments;

  const ToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': 'function',
    'function': {
      'name': name,
      'arguments': arguments,
    },
  };
}

class ResolvedVideoMedia {
  final String videoId;
  final String fileName;
  final String mimeType;
  final bool sendAsNativeVideo;
  final String? videoBase64;
  final List<({String base64, int timestampMs})> keyframeImagesBase64;

  const ResolvedVideoMedia({
    required this.videoId,
    required this.fileName,
    required this.mimeType,
    required this.sendAsNativeVideo,
    this.videoBase64,
    this.keyframeImagesBase64 = const [],
  });
}

class ChatMessage {
  final String id;
  final String? sessionId;
  final MessageRole role;
  final String content;
  final String? thinkingContent; // Extended thinking/reasoning trace
  final List<String>? imagesBase64; // for multimodal vision
  final List<ResolvedVideoMedia>? transientVideoMedia; // runtime-only resolved video frames/stream (never stored in SQLite)
  final List<ToolCall>? toolCalls;
  final String? toolCallId;
  final DateTime timestamp;

  // Real-time Token & Prompt Cache Telemetry
  final int? inputTokens;
  final int? outputTokens;
  final int? totalTokens;
  final int? cachedTokens;
  final double? cacheHitRate;

  /// Whether this message is pinned as a permanent context anchor (never forgotten)
  final bool isAnchored;

  /// Whether this message is a compacted session checkpoint banner
  bool get isCompactedCheckpoint => content.startsWith('[COMPACTED_CHECKPOINT');

  /// Parse previous tokens from checkpoint header if available
  int? get checkpointPreviousTokens {
    if (!isCompactedCheckpoint) return null;
    final match = RegExp(r'previousTokens=(\d+)').firstMatch(content);
    return match != null ? int.tryParse(match.group(1)!) : null;
  }

  /// Parse new tokens from checkpoint header if available
  int? get checkpointNewTokens {
    if (!isCompactedCheckpoint) return null;
    final match = RegExp(r'newTokens=(\d+)').firstMatch(content);
    return match != null ? int.tryParse(match.group(1)!) : null;
  }

  /// Extract the clean summary content without delimiters
  String get checkpointSummary {
    if (!isCompactedCheckpoint) return content;
    var s = content;
    final headerEnd = s.indexOf(']\n');
    if (headerEnd != -1) {
      s = s.substring(headerEnd + 2);
    }
    final footerStart = s.indexOf('\n[END_COMPACTED_CHECKPOINT]');
    if (footerStart != -1) {
      s = s.substring(0, footerStart);
    } else if (s.endsWith('[END_COMPACTED_CHECKPOINT]')) {
      s = s.substring(0, s.length - '[END_COMPACTED_CHECKPOINT]'.length);
    }
    return s.trim();
  }

  /// Primary tool name if this message has associated tool call(s)
  String? get primaryToolName => (toolCalls != null && toolCalls!.isNotEmpty) ? toolCalls!.first.name : null;

  /// Primary tool arguments if this message has associated tool call(s)
  Map<String, dynamic>? get primaryToolArguments => (toolCalls != null && toolCalls!.isNotEmpty) ? toolCalls!.first.arguments : null;

  /// Extract a human-friendly command summary (e.g. JS code snippet, search query, or URL)
  String? get toolCommandSnippet {
    final args = primaryToolArguments;
    if (args == null || args.isEmpty) return null;
    if (args.containsKey('code')) {
      final code = args['code'].toString().trim();
      return code.isNotEmpty ? code : null;
    }
    if (args.containsKey('query')) {
      final query = args['query'].toString().trim();
      return query.isNotEmpty ? query : null;
    }
    if (args.containsKey('url')) {
      final url = args['url'].toString().trim();
      return url.isNotEmpty ? url : null;
    }
    return jsonEncode(args);
  }

  ChatMessage({
    required this.id,
    this.sessionId,
    required this.role,
    required this.content,
    this.thinkingContent,
    this.imagesBase64,
    this.transientVideoMedia,
    this.toolCalls,
    this.toolCallId,
    DateTime? timestamp,
    this.inputTokens,
    this.outputTokens,
    this.totalTokens,
    this.cachedTokens,
    this.cacheHitRate,
    this.isAnchored = false,
  }) : timestamp = timestamp ?? DateTime.now();

  ChatMessage copyWith({
    String? id,
    String? sessionId,
    MessageRole? role,
    String? content,
    String? thinkingContent,
    List<String>? imagesBase64,
    List<ResolvedVideoMedia>? transientVideoMedia,
    List<ToolCall>? toolCalls,
    String? toolCallId,
    DateTime? timestamp,
    int? inputTokens,
    int? outputTokens,
    int? totalTokens,
    int? cachedTokens,
    double? cacheHitRate,
    bool? isAnchored,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      sessionId: sessionId ?? this.sessionId,
      role: role ?? this.role,
      content: content ?? this.content,
      thinkingContent: thinkingContent ?? this.thinkingContent,
      imagesBase64: imagesBase64 ?? this.imagesBase64,
      transientVideoMedia: transientVideoMedia ?? this.transientVideoMedia,
      toolCalls: toolCalls ?? this.toolCalls,
      toolCallId: toolCallId ?? this.toolCallId,
      timestamp: timestamp ?? this.timestamp,
      inputTokens: inputTokens ?? this.inputTokens,
      outputTokens: outputTokens ?? this.outputTokens,
      totalTokens: totalTokens ?? this.totalTokens,
      cachedTokens: cachedTokens ?? this.cachedTokens,
      cacheHitRate: cacheHitRate ?? this.cacheHitRate,
      isAnchored: isAnchored ?? this.isAnchored,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'sessionId': sessionId,
      'role': role.name,
      'content': content,
      'thinkingContent': thinkingContent,
      'imagesBase64': imagesBase64 != null ? jsonEncode(imagesBase64) : null,
      'toolCalls': toolCalls != null ? jsonEncode(toolCalls!.map((tc) => tc.toJson()).toList()) : null,
      'toolCallId': toolCallId,
      'timestamp': timestamp.millisecondsSinceEpoch,
      'inputTokens': inputTokens,
      'outputTokens': outputTokens,
      'totalTokens': totalTokens,
      'cachedTokens': cachedTokens,
      'cacheHitRate': cacheHitRate,
      'isAnchored': isAnchored ? 1 : 0,
    };
  }

  factory ChatMessage.fromMap(Map<String, dynamic> map) {
    List<String>? images;
    if (map['imagesBase64'] != null && (map['imagesBase64'] as String).isNotEmpty) {
      try {
        images = List<String>.from(jsonDecode(map['imagesBase64'] as String));
      } catch (_) {}
    }

    List<ToolCall>? toolCalls;
    if (map['toolCalls'] != null && (map['toolCalls'] as String).isNotEmpty) {
      try {
        final decoded = jsonDecode(map['toolCalls'] as String) as List<dynamic>;
        toolCalls = decoded.map((tc) {
          final rawArgs = tc['function']?['arguments'] ?? tc['arguments'];
          Map<String, dynamic> parsedArgs = {};
          if (rawArgs is Map) {
            parsedArgs = Map<String, dynamic>.from(rawArgs);
          } else if (rawArgs is String && rawArgs.isNotEmpty) {
            try {
              final parsed = jsonDecode(rawArgs);
              if (parsed is Map) {
                parsedArgs = Map<String, dynamic>.from(parsed);
              }
            } catch (_) {}
          }
          return ToolCall(
            id: tc['id']?.toString() ?? '',
            name: tc['function']?['name']?.toString() ?? tc['name']?.toString() ?? '',
            arguments: parsedArgs,
          );
        }).toList();
      } catch (_) {}
    }

    int? parseInt(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    double? parseDouble(dynamic v) {
      if (v == null) return null;
      if (v is double) return v;
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v);
      return null;
    }

    DateTime parseDate(dynamic v) {
      if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
      if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt());
      if (v is String) {
        final asInt = int.tryParse(v);
        if (asInt != null) return DateTime.fromMillisecondsSinceEpoch(asInt);
        final asDate = DateTime.tryParse(v);
        if (asDate != null) return asDate;
      }
      return DateTime.now();
    }

    return ChatMessage(
      id: map['id']?.toString() ?? 'msg_${DateTime.now().millisecondsSinceEpoch}',
      sessionId: map['sessionId']?.toString(),
      role: MessageRole.values.firstWhere(
        (r) => r.name == map['role']?.toString(),
        orElse: () => MessageRole.user,
      ),
      content: map['content']?.toString() ?? '',
      thinkingContent: map['thinkingContent']?.toString(),
      imagesBase64: images,
      toolCalls: toolCalls,
      toolCallId: map['toolCallId']?.toString(),
      timestamp: parseDate(map['timestamp']),
      inputTokens: parseInt(map['inputTokens']),
      outputTokens: parseInt(map['outputTokens']),
      totalTokens: parseInt(map['totalTokens']),
      cachedTokens: parseInt(map['cachedTokens']),
      cacheHitRate: parseDouble(map['cacheHitRate']),
      isAnchored: map['isAnchored'] == 1 || map['isAnchored'] == true || map['isAnchored'] == '1',
    );
  }
}
