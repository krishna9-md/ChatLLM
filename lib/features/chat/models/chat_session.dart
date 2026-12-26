class ChatSession {
  final String id;
  final String title;
  final String? agentPresetId;
  final DateTime createdAt;
  final DateTime updatedAt;

  ChatSession({
    required this.id,
    required this.title,
    this.agentPresetId,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  ChatSession copyWith({
    String? id,
    String? title,
    String? agentPresetId,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ChatSession(
      id: id ?? this.id,
      title: title ?? this.title,
      agentPresetId: agentPresetId ?? this.agentPresetId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'agentPresetId': agentPresetId,
      'createdAt': createdAt.millisecondsSinceEpoch,
      'updatedAt': updatedAt.millisecondsSinceEpoch,
    };
  }

  factory ChatSession.fromMap(Map<String, dynamic> map) {
    DateTime parseDate(dynamic val) {
      if (val is int) return DateTime.fromMillisecondsSinceEpoch(val);
      if (val is num) return DateTime.fromMillisecondsSinceEpoch(val.toInt());
      if (val is String) {
        final parsedInt = int.tryParse(val);
        if (parsedInt != null) return DateTime.fromMillisecondsSinceEpoch(parsedInt);
        final parsedDate = DateTime.tryParse(val);
        if (parsedDate != null) return parsedDate;
      }
      return DateTime.now();
    }

    return ChatSession(
      id: map['id']?.toString() ?? 'session_${DateTime.now().millisecondsSinceEpoch}',
      title: map['title']?.toString() ?? 'New Chat',
      agentPresetId: map['agentPresetId']?.toString(),
      createdAt: parseDate(map['createdAt']),
      updatedAt: parseDate(map['updatedAt']),
    );
  }
}
