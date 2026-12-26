import 'dart:async';
import 'dart:convert';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../features/chat/models/chat_message.dart';
import '../../features/chat/models/chat_session.dart';

class DatabaseService {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();

  Database? _db;
  Completer<Database>? _dbInitCompleter;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;

    if (_dbInitCompleter != null && !_dbInitCompleter!.isCompleted) {
      return await _dbInitCompleter!.future;
    }

    _dbInitCompleter = Completer<Database>();
    try {
      _db = await _initDatabase();
      _dbInitCompleter!.complete(_db);
      return _db!;
    } catch (e) {
      _dbInitCompleter!.completeError(e);
      _dbInitCompleter = null;
      rethrow;
    }
  }

  Future<Database> _initDatabase() async {
    final docsDir = await getApplicationDocumentsDirectory();
    final dbPath = join(docsDir.path, 'chatllm.db');

    return await openDatabase(
      dbPath,
      version: 3,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE sessions (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            agentPresetId TEXT,
            createdAt INTEGER NOT NULL,
            updatedAt INTEGER NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE messages (
            id TEXT PRIMARY KEY,
            sessionId TEXT NOT NULL,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            thinkingContent TEXT,
            imagesBase64 TEXT,
            toolCalls TEXT,
            toolCallId TEXT,
            timestamp INTEGER NOT NULL,
            inputTokens INTEGER,
            outputTokens INTEGER,
            totalTokens INTEGER,
            cachedTokens INTEGER,
            cacheHitRate REAL,
            isAnchored INTEGER DEFAULT 0,
            FOREIGN KEY (sessionId) REFERENCES sessions (id) ON DELETE CASCADE
          )
        ''');

        await db.execute('''
          CREATE INDEX idx_messages_sessionId ON messages(sessionId);
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE messages ADD COLUMN inputTokens INTEGER;');
          await db.execute('ALTER TABLE messages ADD COLUMN outputTokens INTEGER;');
          await db.execute('ALTER TABLE messages ADD COLUMN totalTokens INTEGER;');
          await db.execute('ALTER TABLE messages ADD COLUMN cachedTokens INTEGER;');
          await db.execute('ALTER TABLE messages ADD COLUMN cacheHitRate REAL;');
        }
        if (oldVersion < 3) {
          try {
            await db.execute('ALTER TABLE messages ADD COLUMN isAnchored INTEGER DEFAULT 0;');
          } catch (_) {}
        }
      },
    );
  }

  // --- Sessions CRUD ---
  Future<List<ChatSession>> getSessions({String? searchQuery}) async {
    try {
      final db = await database;
      List<Map<String, dynamic>> maps;

      if (searchQuery != null && searchQuery.trim().isNotEmpty) {
        maps = await db.query(
          'sessions',
          where: 'title LIKE ?',
          whereArgs: ['%${searchQuery.trim()}%'],
          orderBy: 'updatedAt DESC',
        );
      } else {
        maps = await db.query(
          'sessions',
          orderBy: 'updatedAt DESC',
        );
      }

      final sessions = <ChatSession>[];
      for (final m in maps) {
        try {
          sessions.add(ChatSession.fromMap(m));
        } catch (_) {}
      }
      return sessions;
    } catch (_) {
      return [];
    }
  }

  Future<ChatSession?> getSession(String id) async {
    try {
      final db = await database;
      final List<Map<String, dynamic>> maps = await db.query(
        'sessions',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (maps.isEmpty) return null;
      return ChatSession.fromMap(maps.first);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(ChatSession session) async {
    final db = await database;
    await db.insert(
      'sessions',
      session.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteSession(String id) async {
    final db = await database;
    await db.delete('sessions', where: 'id = ?', whereArgs: [id]);
    await db.delete('messages', where: 'sessionId = ?', whereArgs: [id]);
  }

  /// Clones a session and its message history atomically into a new session.
  /// If [upToMessageId] is provided, only messages up to and including that message
  /// will be cloned, creating a fresh branch from that specific conversation turn.
  Future<ChatSession> forkSession(
    String sourceSessionId, {
    String? upToMessageId,
    String? customTitle,
  }) async {
    final db = await database;
    final sourceSession = await getSession(sourceSessionId);
    if (sourceSession == null) {
      throw Exception('Source session not found: $sourceSessionId');
    }

    final newSessionId = const Uuid().v4();
    final now = DateTime.now();
    final newTitle = customTitle ??
        (sourceSession.title.startsWith('[Fork] ')
            ? sourceSession.title
            : '[Fork] ${sourceSession.title}');

    final newSession = ChatSession(
      id: newSessionId,
      title: newTitle,
      agentPresetId: sourceSession.agentPresetId,
      createdAt: now,
      updatedAt: now,
    );

    final sourceMessages = await getMessagesForSession(sourceSessionId);
    final messagesToCopy = <ChatMessage>[];
    for (final msg in sourceMessages) {
      messagesToCopy.add(msg);
      if (upToMessageId != null && msg.id == upToMessageId) {
        break;
      }
    }

    await db.transaction((txn) async {
      await txn.insert(
        'sessions',
        newSession.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      for (final msg in messagesToCopy) {
        final newMsgId = const Uuid().v4();
        final data = {
          'id': newMsgId,
          'sessionId': newSessionId,
          'role': msg.role.name,
          'content': msg.content,
          'thinkingContent': msg.thinkingContent,
          'imagesBase64': msg.imagesBase64 != null ? jsonEncode(msg.imagesBase64) : null,
          'toolCalls': msg.toolCalls != null ? jsonEncode(msg.toolCalls!.map((tc) => tc.toJson()).toList()) : null,
          'toolCallId': msg.toolCallId,
          'timestamp': msg.timestamp.millisecondsSinceEpoch,
          'inputTokens': msg.inputTokens,
          'outputTokens': msg.outputTokens,
          'totalTokens': msg.totalTokens,
          'cachedTokens': msg.cachedTokens,
          'cacheHitRate': msg.cacheHitRate,
          'isAnchored': msg.isAnchored ? 1 : 0,
        };
        await txn.insert(
          'messages',
          data,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });

    return newSession;
  }

  // --- Messages CRUD ---
  Future<List<ChatMessage>> getMessagesForSession(String sessionId) async {
    try {
      final db = await database;
      final List<Map<String, dynamic>> maps = await db.query(
        'messages',
        where: 'sessionId = ?',
        whereArgs: [sessionId],
        orderBy: 'timestamp ASC',
      );
      final messages = <ChatMessage>[];
      for (final m in maps) {
        try {
          messages.add(ChatMessage.fromMap(m));
        } catch (_) {}
      }
      return messages;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveMessage(ChatMessage msg, String sessionId) async {
    final db = await database;
    final data = {
      'id': msg.id,
      'sessionId': sessionId,
      'role': msg.role.name,
      'content': msg.content,
      'thinkingContent': msg.thinkingContent,
      'imagesBase64': msg.imagesBase64 != null ? jsonEncode(msg.imagesBase64) : null,
      'toolCalls': msg.toolCalls != null ? jsonEncode(msg.toolCalls!.map((tc) => tc.toJson()).toList()) : null,
      'toolCallId': msg.toolCallId,
      'timestamp': msg.timestamp.millisecondsSinceEpoch,
      'inputTokens': msg.inputTokens,
      'outputTokens': msg.outputTokens,
      'totalTokens': msg.totalTokens,
      'cachedTokens': msg.cachedTokens,
      'cacheHitRate': msg.cacheHitRate,
      'isAnchored': msg.isAnchored ? 1 : 0,
    };

    await db.insert(
      'messages',
      data,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    // Update session timestamp
    await db.update(
      'sessions',
      {'updatedAt': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<void> clearMessagesForSession(String sessionId) async {
    final db = await database;
    await db.delete('messages', where: 'sessionId = ?', whereArgs: [sessionId]);
  }

  Future<void> setMessageAnchored(String messageId, bool isAnchored) async {
    final db = await database;
    await db.update(
      'messages',
      {'isAnchored': isAnchored ? 1 : 0},
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  Future<void> deleteMessage(String id) async {
    final db = await database;
    await db.delete('messages', where: 'id = ?', whereArgs: [id]);
  }

  /// Deletes the last assistant message and any immediately preceding tool response
  /// message in that turn (used for retry / regenerate)
  Future<void> deleteLastAssistantAndToolMessages(String sessionId) async {
    final messages = await getMessagesForSession(sessionId);
    if (messages.isEmpty) return;

    final last = messages.last;
    if (last.role == MessageRole.assistant) {
      await deleteMessage(last.id);
      final remaining = messages.sublist(0, messages.length - 1);
      // If there is an immediately preceding tool message from this turn, remove it too
      if (remaining.isNotEmpty && remaining.last.role == MessageRole.tool) {
        await deleteMessage(remaining.last.id);
      }
    }
  }

  Future<List<ChatMessage>> getAllMessages() async {
    final maps = await getAllMessageMaps();
    return maps.map((m) => ChatMessage.fromMap(m)).toList();
  }

  /// Direct raw map queries for high-performance memory-efficient backup
  Future<List<Map<String, dynamic>>> getSessionMaps() async {
    final db = await database;
    return await db.query('sessions', orderBy: 'updatedAt DESC');
  }

  Future<List<Map<String, dynamic>>> getAllMessageMaps() async {
    final db = await database;
    return await db.query(
      'messages',
      orderBy: 'timestamp ASC',
    );
  }

  /// Atomic transactional replace of all database state (used in Restore: Replace All)
  /// Uses batched SQLite operations in 500-item chunks for ultra-fast restore without UI freeze.
  Future<void> replaceAllData({
    required List<ChatSession> sessions,
    required List<ChatMessage> messages,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('messages');
      await txn.delete('sessions');

      // 1. Batch insert sessions
      if (sessions.isNotEmpty) {
        final sessionBatch = txn.batch();
        for (final session in sessions) {
          sessionBatch.insert(
            'sessions',
            session.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await sessionBatch.commit(noResult: true);
      }

      // 2. Batch insert messages in 500-item chunks to avoid SQLite statement limits & memory spikes
      if (messages.isNotEmpty) {
        var msgBatch = txn.batch();
        var count = 0;
        for (final msg in messages) {
          if (msg.sessionId != null) {
            msgBatch.insert(
              'messages',
              msg.toMap(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            count++;
            if (count % 500 == 0) {
              await msgBatch.commit(noResult: true);
              msgBatch = txn.batch();
            }
          }
        }
        if (count % 500 != 0) {
          await msgBatch.commit(noResult: true);
        }
      }
    });
  }

  /// Atomic transactional merge of backup data with existing data (used in Restore: Merge / Append)
  /// Uses batched SQLite operations in 500-item chunks for high-throughput merging.
  Future<void> mergeData({
    required List<ChatSession> sessions,
    required List<ChatMessage> messages,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      if (sessions.isNotEmpty) {
        final sessionBatch = txn.batch();
        for (final session in sessions) {
          sessionBatch.insert(
            'sessions',
            session.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await sessionBatch.commit(noResult: true);
      }

      if (messages.isNotEmpty) {
        var msgBatch = txn.batch();
        var count = 0;
        for (final msg in messages) {
          if (msg.sessionId != null) {
            msgBatch.insert(
              'messages',
              msg.toMap(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            count++;
            if (count % 500 == 0) {
              await msgBatch.commit(noResult: true);
              msgBatch = txn.batch();
            }
          }
        }
        if (count % 500 != 0) {
          await msgBatch.commit(noResult: true);
        }
      }
    });
  }
}
