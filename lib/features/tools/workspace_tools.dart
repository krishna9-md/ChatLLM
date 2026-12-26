import '../../core/services/workspace_service.dart';
import 'agent_tool.dart';

/// Tool for listing files in the current session workspace
class ListWorkspaceFilesTool extends AgentTool {
  final String Function() sessionIdGetter;
  final WorkspaceService workspaceService;

  ListWorkspaceFilesTool({
    required this.sessionIdGetter,
    WorkspaceService? workspaceService,
  }) : workspaceService = workspaceService ?? WorkspaceService.instance;

  @override
  String get name => 'list_workspace_files';

  @override
  String get description =>
      'List all files in the current session workspace along with their filenames, sizes, and line counts.';

  @override
  Map<String, dynamic> get parametersSchema => {
        'type': 'object',
        'properties': {},
      };

  @override
  Future<String> execute(Map<String, dynamic> arguments) async {
    final sessionId = sessionIdGetter();
    if (sessionId.isEmpty) {
      return 'Error: No active session workspace.';
    }

    try {
      final files = await workspaceService.listFiles(sessionId);
      if (files.isEmpty) {
        return 'The session workspace is currently empty. No files attached or created yet.';
      }

      final buffer = StringBuffer();
      buffer.writeln('Workspace files (${files.length}):');
      for (final f in files) {
        final lineInfo = f.lineCount != null ? ' • ${f.lineCount} lines' : '';
        buffer.writeln('- ${f.name} (${f.formattedSize}$lineInfo)');
      }
      return buffer.toString().trimRight();
    } catch (e) {
      return 'Error listing workspace files: $e';
    }
  }
}

/// Tool for reading a workspace file (supports full read or targeted line slicing)
class ReadFileTool extends AgentTool {
  final String Function() sessionIdGetter;
  final WorkspaceService workspaceService;

  ReadFileTool({
    required this.sessionIdGetter,
    WorkspaceService? workspaceService,
  }) : workspaceService = workspaceService ?? WorkspaceService.instance;

  @override
  String get name => 'read_file';

  @override
  String get description =>
      'Read the contents of a file in the session workspace. '
      'Supports reading the entire file (omit offset and limit) or a specific line slice using offset (1-indexed start line) and limit (number of lines).';

  @override
  Map<String, dynamic> get parametersSchema => {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': 'The relative path or filename of the file to read (e.g. "App.jsx" or "laporan.md").',
          },
          'offset': {
            'type': 'integer',
            'description': 'Optional 1-indexed line number to start reading from.',
          },
          'limit': {
            'type': 'integer',
            'description': 'Optional maximum number of lines to read.',
          },
        },
        'required': ['path'],
      };

  @override
  Future<String> execute(Map<String, dynamic> arguments) async {
    final sessionId = sessionIdGetter();
    if (sessionId.isEmpty) return 'Error: No active session workspace.';

    final path = arguments['path']?.toString() ?? '';
    if (path.trim().isEmpty) return 'Error: "path" parameter is required.';

    final offset = arguments['offset'] is int
        ? arguments['offset'] as int
        : int.tryParse(arguments['offset']?.toString() ?? '');
    final limit = arguments['limit'] is int
        ? arguments['limit'] as int
        : int.tryParse(arguments['limit']?.toString() ?? '');

    try {
      return await workspaceService.readFile(
        sessionId,
        path.trim(),
        offset: offset,
        limit: limit,
      );
    } catch (e) {
      return 'Error reading "$path": $e';
    }
  }
}

/// Tool for editing a file in the session workspace via exact string replacement (Aider / Claude Code pattern)
class EditFileTool extends AgentTool {
  final String Function() sessionIdGetter;
  final WorkspaceService workspaceService;

  EditFileTool({
    required this.sessionIdGetter,
    WorkspaceService? workspaceService,
  }) : workspaceService = workspaceService ?? WorkspaceService.instance;

  @override
  String get name => 'edit_file';

  @override
  String get description =>
      'Performs targeted exact string replacement in a workspace file (Aider / Claude Code pattern). '
      'Does not require regenerating the entire file. Provide old_string (the exact block of lines to replace) '
      'and new_string (the replacement text).';

  @override
  Map<String, dynamic> get parametersSchema => {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': 'The relative path or filename of the file to modify.',
          },
          'old_string': {
            'type': 'string',
            'description': 'The exact text to replace. Must match the file content exactly including indentation and newlines.',
          },
          'new_string': {
            'type': 'string',
            'description': 'The new text to replace old_string with.',
          },
          'replace_all': {
            'type': 'boolean',
            'description': 'Replace all occurrences of old_string (default false).',
          },
        },
        'required': ['path', 'old_string', 'new_string'],
      };

  @override
  Future<String> execute(Map<String, dynamic> arguments) async {
    final sessionId = sessionIdGetter();
    if (sessionId.isEmpty) return 'Error: No active session workspace.';

    final path = arguments['path']?.toString() ?? '';
    if (path.trim().isEmpty) return 'Error: "path" parameter is required.';

    final oldString = arguments['old_string']?.toString() ?? '';
    if (oldString.isEmpty) return 'Error: "old_string" parameter cannot be empty.';

    final newString = arguments['new_string']?.toString() ?? '';
    final replaceAll = arguments['replace_all'] == true ||
        arguments['replace_all'] == 'true' ||
        arguments['replace_all'] == 1;

    try {
      await workspaceService.editFile(
        sessionId,
        path.trim(),
        oldString: oldString,
        newString: newString,
        replaceAll: replaceAll,
      );
      return 'Successfully updated "$path" in session workspace.';
    } catch (e) {
      return 'Error editing "$path": $e';
    }
  }
}

/// Tool for writing or creating a file in the session workspace
class WriteFileTool extends AgentTool {
  final String Function() sessionIdGetter;
  final WorkspaceService workspaceService;

  WriteFileTool({
    required this.sessionIdGetter,
    WorkspaceService? workspaceService,
  }) : workspaceService = workspaceService ?? WorkspaceService.instance;

  @override
  String get name => 'write_file';

  @override
  String get description =>
      'Create a new file or completely overwrite an existing file in the session workspace with the specified content.';

  @override
  Map<String, dynamic> get parametersSchema => {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': 'Filename or relative path for the file.',
          },
          'content': {
            'type': 'string',
            'description': 'The full text content to write to the file.',
          },
        },
        'required': ['path', 'content'],
      };

  @override
  Future<String> execute(Map<String, dynamic> arguments) async {
    final sessionId = sessionIdGetter();
    if (sessionId.isEmpty) return 'Error: No active session workspace.';

    final path = arguments['path']?.toString() ?? '';
    if (path.trim().isEmpty) return 'Error: "path" parameter is required.';

    final content = arguments['content']?.toString() ?? '';

    try {
      final file = await workspaceService.saveFile(sessionId, path.trim(), content);
      final size = await file.length();
      return 'Successfully wrote "$path" ($size bytes) in session workspace.';
    } catch (e) {
      return 'Error writing "$path": $e';
    }
  }
}

/// Tool for searching across workspace files (grep / search)
class SearchFileTool extends AgentTool {
  final String Function() sessionIdGetter;
  final WorkspaceService workspaceService;

  SearchFileTool({
    required this.sessionIdGetter,
    WorkspaceService? workspaceService,
  }) : workspaceService = workspaceService ?? WorkspaceService.instance;

  @override
  String get name => 'search_file';

  @override
  String get description =>
      'Search across workspace file(s) for a keyword or phrase. Returns matching line numbers and line content to locate specific sections before reading.';

  @override
  Map<String, dynamic> get parametersSchema => {
        'type': 'object',
        'properties': {
          'query': {
            'type': 'string',
            'description': 'The text string or keyword to search for.',
          },
          'path': {
            'type': 'string',
            'description': 'Optional specific filename to search in. If omitted, searches all text files in the workspace.',
          },
        },
        'required': ['query'],
      };

  @override
  Future<String> execute(Map<String, dynamic> arguments) async {
    final sessionId = sessionIdGetter();
    if (sessionId.isEmpty) return 'Error: No active session workspace.';

    final query = arguments['query']?.toString() ?? '';
    if (query.trim().isEmpty) return 'Error: "query" parameter cannot be empty.';

    final path = arguments['path']?.toString().trim();

    try {
      final results = await workspaceService.searchFiles(
        sessionId,
        query.trim(),
        filename: (path != null && path.isNotEmpty) ? path : null,
      );

      if (results.isEmpty) {
        return 'No matches found for "$query"${path != null ? ' in "$path"' : ''}.';
      }

      final buffer = StringBuffer();
      buffer.writeln('Found ${results.length} matches for "$query":');
      for (final r in results) {
        buffer.writeln('${r.filename}:${r.lineNumber}: ${r.lineText}');
      }
      return buffer.toString().trimRight();
    } catch (e) {
      return 'Error searching files: $e';
    }
  }
}
