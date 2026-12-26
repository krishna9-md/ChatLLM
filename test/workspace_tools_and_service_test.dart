import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/core/services/workspace_service.dart';
import 'package:chat_llm/core/services/document_service.dart';
import 'package:chat_llm/features/tools/workspace_tools.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late WorkspaceService workspaceService;
  const testSessionId = 'session_test_123';

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('chatllm_ws_test_');
    workspaceService = WorkspaceService(baseDir: tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('WorkspaceService Lifecycle & File CRUD Tests', () {
    test('saveFile writes plain text and binary files correctly', () async {
      final f1 = await workspaceService.saveFile(
        testSessionId,
        'App.jsx',
        'export default function App() { return <div>Hello</div>; }',
      );
      expect(await f1.exists(), isTrue);
      expect(await f1.readAsString(), contains('Hello'));

      final binaryBytes = [0, 1, 2, 3, 4, 255];
      final f2 = await workspaceService.saveFile(
        testSessionId,
        'image.png',
        binaryBytes,
      );
      expect(await f2.exists(), isTrue);
      expect(await f2.readAsBytes(), equals(binaryBytes));
    });

    test('listFiles returns metadata with size, line count, and binary status', () async {
      await workspaceService.saveFile(
        testSessionId,
        'script.py',
        '# Line 1\n# Line 2\n# Line 3\nprint("Done")',
      );
      await workspaceService.saveFile(
        testSessionId,
        'logo.png',
        [137, 80, 78, 71],
      );

      final files = await workspaceService.listFiles(testSessionId);
      expect(files.length, 2);

      final pyEntry = files.firstWhere((f) => f.name == 'script.py');
      expect(pyEntry.isBinary, isFalse);
      expect(pyEntry.lineCount, 4);
      expect(pyEntry.formattedSize, contains('B'));

      final pngEntry = files.firstWhere((f) => f.name == 'logo.png');
      expect(pngEntry.isBinary, isTrue);
      expect(pngEntry.lineCount, isNull);
    });

    test('readFile supports full read, offset/limit slicing, and error handling', () async {
      const code = '''
1: const a = 1;
2: const b = 2;
3: const c = 3;
4: const d = 4;
5: const e = 5;
''';
      await workspaceService.saveFile(testSessionId, 'calc.js', code.trim());

      // 1. Full read
      final full = await workspaceService.readFile(testSessionId, 'calc.js');
      expect(full, equals(code.trim()));

      // 2. Targeted slice with offset & limit
      final slice = await workspaceService.readFile(testSessionId, 'calc.js', offset: 2, limit: 3);
      expect(slice, contains('2: 2: const b = 2;'));
      expect(slice, contains('3: 3: const c = 3;'));
      expect(slice, contains('4: 4: const d = 4;'));
      expect(slice, isNot(contains('1: const a')));

      // 3. Offset exceeding file length
      final outOfBounds = await workspaceService.readFile(testSessionId, 'calc.js', offset: 99);
      expect(outOfBounds, contains('exceeds total file length'));

      // 4. Missing file throws FileNotFoundException
      expect(
        () => workspaceService.readFile(testSessionId, 'missing.txt'),
        throwsA(isA<FileNotFoundException>()),
      );
    });

    test('editFile performs exact targeted string replacement without rewriting full file', () async {
      const original = '''
function calculateTotal(items) {
  let sum = 0;
  for (const item of items) {
    sum += item.price;
  }
  return sum;
}
''';
      await workspaceService.saveFile(testSessionId, 'cart.js', original.trim());

      // Replace tax calculation
      await workspaceService.editFile(
        testSessionId,
        'cart.js',
        oldString: 'return sum;',
        newString: 'const tax = sum * 0.11;\n  return sum + tax;',
      );

      final updated = await workspaceService.readFile(testSessionId, 'cart.js');
      expect(updated, contains('const tax = sum * 0.11;'));
      expect(updated, contains('return sum + tax;'));
      expect(updated, contains('function calculateTotal'));
    });

    test('editFile throws error if oldString is not found or ambiguous without replaceAll', () async {
      await workspaceService.saveFile(testSessionId, 'test.txt', 'foo bar foo baz');

      // 1. Not found
      expect(
        () => workspaceService.editFile(
          testSessionId,
          'test.txt',
          oldString: 'nonexistent',
          newString: 'abc',
        ),
        throwsA(isA<FormatException>()),
      );

      // 2. Ambiguous multiple occurrences
      expect(
        () => workspaceService.editFile(
          testSessionId,
          'test.txt',
          oldString: 'foo',
          newString: 'xyz',
          replaceAll: false,
        ),
        throwsA(isA<FormatException>()),
      );

      // 3. Succeeds with replaceAll: true
      await workspaceService.editFile(
        testSessionId,
        'test.txt',
        oldString: 'foo',
        newString: 'xyz',
        replaceAll: true,
      );
      final content = await workspaceService.readFile(testSessionId, 'test.txt');
      expect(content, 'xyz bar xyz baz');
    });

    test('searchFiles locates matching lines across workspace files', () async {
      await workspaceService.saveFile(
        testSessionId,
        'battery.md',
        '# Battery Management\nNominal voltage: 3.7V\nMax charge: 4.2V\nCutoff: 3.0V',
      );
      await workspaceService.saveFile(
        testSessionId,
        'motor.md',
        '# Motor Controller\nOperating voltage: 3.7V to 12V\nBrushless DC',
      );

      final results = await workspaceService.searchFiles(testSessionId, 'voltage');
      expect(results.length, 2);
      expect(results.any((r) => r.filename == 'battery.md' && r.lineNumber == 2), isTrue);
      expect(results.any((r) => r.filename == 'motor.md' && r.lineNumber == 2), isTrue);

      final targeted = await workspaceService.searchFiles(testSessionId, 'cutoff', filename: 'battery.md');
      expect(targeted.length, 1);
      expect(targeted.first.lineNumber, 4);
    });

    test('copyWorkspace forks entire directory to new target session', () async {
      await workspaceService.saveFile(testSessionId, 'report.md', '# Q3 Report');
      await workspaceService.saveFile(testSessionId, 'data.csv', 'id,val\n1,100');

      const forkedSessionId = 'session_forked_456';
      await workspaceService.copyWorkspace(testSessionId, forkedSessionId);

      final forkedFiles = await workspaceService.listFiles(forkedSessionId);
      expect(forkedFiles.length, 2);
      expect(forkedFiles.map((f) => f.name), containsAll(['report.md', 'data.csv']));

      final content = await workspaceService.readFile(forkedSessionId, 'report.md');
      expect(content, '# Q3 Report');
    });

    test('deleteWorkspace cleans up session directory recursively', () async {
      await workspaceService.saveFile(testSessionId, 'temp.txt', 'temporary');
      expect((await workspaceService.listFiles(testSessionId)).length, 1);

      await workspaceService.deleteWorkspace(testSessionId);
      final wsDir = Directory('${tempDir.path}/workspaces/$testSessionId');
      expect(await wsDir.exists(), isFalse);
    });

    test('exportAllWorkspaces and restoreWorkspaces backup serialization round-trip', () async {
      await workspaceService.saveFile('sess_A', 'App.jsx', 'const App = () => <h1>A</h1>;');
      await workspaceService.saveFile('sess_B', 'script.py', 'print("Hello from B")');

      final exported = await workspaceService.exportAllWorkspacesForBackup();
      expect(exported.containsKey('sess_A'), isTrue);
      expect(exported.containsKey('sess_B'), isTrue);
      expect(exported['sess_A']!['App.jsx'], isNotNull);

      // Clean workspace
      await workspaceService.deleteWorkspace('sess_A');
      await workspaceService.deleteWorkspace('sess_B');

      // Restore
      await workspaceService.restoreWorkspacesFromBackup(exported);

      final fileA = await workspaceService.readFile('sess_A', 'App.jsx');
      expect(fileA, contains('<h1>A</h1>'));

      final fileB = await workspaceService.readFile('sess_B', 'script.py');
      expect(fileB, contains('Hello from B'));
    });
  });

  group('Workspace Client-Side Agent Tools Tests', () {
    test('ListWorkspaceFilesTool schema and execution', () async {
      final tool = ListWorkspaceFilesTool(
        sessionIdGetter: () => testSessionId,
        workspaceService: workspaceService,
      );

      expect(tool.name, 'list_workspace_files');
      expect(tool.toOpenAISchema()['function']['name'], 'list_workspace_files');
      expect(tool.toAnthropicSchema()['name'], 'list_workspace_files');

      final emptyResult = await tool.execute({});
      expect(emptyResult, contains('workspace is currently empty'));

      await workspaceService.saveFile(testSessionId, 'diagram.svg', '<svg></svg>');
      final populatedResult = await tool.execute({});
      expect(populatedResult, contains('diagram.svg'));
    });

    test('ReadFileTool schema, full read and targeted slice execution', () async {
      final tool = ReadFileTool(
        sessionIdGetter: () => testSessionId,
        workspaceService: workspaceService,
      );

      expect(tool.name, 'read_file');
      expect(tool.parametersSchema['required'], contains('path'));

      await workspaceService.saveFile(
        testSessionId,
        'doc.txt',
        'Line A\nLine B\nLine C\nLine D',
      );

      // Full read
      final fullRes = await tool.execute({'path': 'doc.txt'});
      expect(fullRes, 'Line A\nLine B\nLine C\nLine D');

      // Sliced read
      final sliceRes = await tool.execute({
        'path': 'doc.txt',
        'offset': 2,
        'limit': 2,
      });
      expect(sliceRes, contains('2: Line B'));
      expect(sliceRes, contains('3: Line C'));
    });

    test('EditFileTool targeted patching and WriteFileTool complete overwrite', () async {
      final editTool = EditFileTool(
        sessionIdGetter: () => testSessionId,
        workspaceService: workspaceService,
      );
      final writeTool = WriteFileTool(
        sessionIdGetter: () => testSessionId,
        workspaceService: workspaceService,
      );

      // Write new file
      final writeRes = await writeTool.execute({
        'path': 'Widget.jsx',
        'content': 'function Widget() { return <button>Click</button>; }',
      });
      expect(writeRes, contains('Successfully wrote "Widget.jsx"'));

      // Edit file via exact patch
      final editRes = await editTool.execute({
        'path': 'Widget.jsx',
        'old_string': '<button>Click</button>',
        'new_string': '<button className="btn-primary">Click Me</button>',
      });
      expect(editRes, contains('Successfully updated "Widget.jsx"'));

      final finalContent = await workspaceService.readFile(testSessionId, 'Widget.jsx');
      expect(finalContent, contains('className="btn-primary"'));
    });

    test('SearchFileTool keyword search across files', () async {
      final searchTool = SearchFileTool(
        sessionIdGetter: () => testSessionId,
        workspaceService: workspaceService,
      );

      await workspaceService.saveFile(
        testSessionId,
        'spec.md',
        '# Motor Specification\nPeak Torque: 45 Nm\nMax RPM: 8000',
      );

      final searchRes = await searchTool.execute({'query': 'Torque'});
      expect(searchRes, contains('spec.md:2: Peak Torque: 45 Nm'));

      final noMatchRes = await searchTool.execute({'query': 'nonexistent_term'});
      expect(noMatchRes, contains('No matches found'));
    });
  });

  group('Detached Markdown Ingestion Tests', () {
    test('formatAttachmentPayload produces detached workspace tag for markdown documents', () {
      final stagedMd = StagedDocument(
        path: '/storage/emulated/0/Download/laporan.md',
        name: 'laporan.md',
        sizeBytes: 14500,
        extractedText: List.generate(350, (i) => 'Line $i of document content').join('\n'),
        fileType: DocumentType.document,
      );

      final payload = DocumentService.formatAttachmentPayload([stagedMd]);

      expect(payload, contains('<attachment filename="laporan.md"'));
      expect(payload, contains('workspace="true"'));
      expect(payload, contains('[Document file saved in local session workspace: laporan.md'));
      expect(payload, contains('Use `read_file(path: "laporan.md")` or `search_file(query: "...", path: "laporan.md")`'));

      // Verify the full 350-line text is NOT dumped into the payload
      expect(payload, isNot(contains('Line 300 of document content')));
      expect(payload.length, lessThan(600)); // Minimal token footprint (96%+ reduction)
    });
  });
}
