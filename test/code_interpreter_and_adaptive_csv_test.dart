import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/core/services/document_service.dart';
import 'package:chat_llm/features/tools/code_interpreter_tool.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';

void main() {
  group('CodeInterpreterTool Unit Tests', () {
    test('Tool schema definitions match OpenAI and Anthropic specifications', () {
      final tool = CodeInterpreterTool();

      expect(tool.name, 'code_interpreter');
      expect(tool.description, contains('JavaScript'));
      expect(tool.parametersSchema['type'], 'object');
      expect(tool.parametersSchema['properties']['code'], isNotNull);
      expect(tool.parametersSchema['required'], contains('code'));

      final openAiSchema = tool.toOpenAISchema();
      expect(openAiSchema['type'], 'function');
      expect(openAiSchema['function']['name'], 'code_interpreter');
      expect(openAiSchema['function']['parameters'], isNotNull);

      final anthropicSchema = tool.toAnthropicSchema();
      expect(anthropicSchema['name'], 'code_interpreter');
      expect(anthropicSchema['input_schema'], isNotNull);
    });

    test('Rejects execution when code parameter is empty', () async {
      final tool = CodeInterpreterTool();
      final result = await tool.execute({'code': ''});
      expect(result, contains('Error: No code provided'));

      final resultWhitespace = await tool.execute({'code': '   \n  '});
      expect(resultWhitespace, contains('Error: No code provided'));
    });

    test('Executes mathematical calculation via evaluator override', () async {
      final tool = CodeInterpreterTool(
        evaluatorOverride: (code) async {
          // Simulate evaluator producing console output and return value
          return 'Console output:\nCalculating compound interest...\n\nResult: 58687500';
        },
      );

      final result = await tool.execute({
        'code': '''
          console.log("Calculating compound interest...");
          const principal = 50000000;
          const rate = 0.055;
          const years = 3;
          return principal * (1 + rate * years);
        ''',
      });

      expect(result, contains('Console output:'));
      expect(result, contains('Calculating compound interest...'));
      expect(result, contains('Result: 58687500'));
    });

    test('Queries and aggregates attached CSV data in sandbox', () async {
      final csvContent = '''Tanggal,Cabang,Kategori,Total
2024-01-01,Jakarta,Elektronik,1500000
2024-01-02,Bandung,Fashion,250000
2024-01-03,Jakarta,Elektronik,3500000''';

      DocumentService.activeAttachedFiles['sales.csv'] = csvContent;

      final tool = CodeInterpreterTool(
        evaluatorOverride: (code) async {
          // Simulate sandbox CSV parsing logic
          final file = DocumentService.activeAttachedFiles['sales.csv'];
          expect(file, isNotNull);
          return 'Result: {"totalJakarta": 5000000, "count": 2}';
        },
      );

      final result = await tool.execute({
        'code': '''
          const text = getAttachedFile("sales.csv");
          const rows = parseCsv(text);
          const jkt = rows.filter(r => r.Cabang === "Jakarta");
          const sum = jkt.reduce((acc, r) => acc + r.Total, 0);
          return { totalJakarta: sum, count: jkt.length };
        ''',
      });

      expect(result, contains('totalJakarta'));
      expect(result, contains('5000000'));
    });
  });

  group('HeadlessJsEngine Warm Optimization & 100% Data Integrity Tests', () {
    setUp(() {
      HeadlessJsEngine.instance.dispose();
      HeadlessJsEngine.instance.rawEvaluatorOverride = null;
      DocumentService.activeAttachedFiles.clear();
    });

    tearDown(() {
      HeadlessJsEngine.instance.dispose();
      HeadlessJsEngine.instance.rawEvaluatorOverride = null;
      DocumentService.activeAttachedFiles.clear();
    });

    test('prepareExecutableCode wraps expressions and preserves statements', () {
      expect(HeadlessJsEngine.prepareExecutableCode('1 + 1'), 'return (1 + 1);');
      expect(HeadlessJsEngine.prepareExecutableCode('Math.pow(2, 8);'), 'return (Math.pow(2, 8));');
      expect(HeadlessJsEngine.prepareExecutableCode('return 42;'), 'return 42;');
      expect(HeadlessJsEngine.prepareExecutableCode('console.log("hello");'), 'console.log("hello");');

      const multiLine = 'const a = 10;\nconst b = 20;\na + b';
      expect(HeadlessJsEngine.prepareExecutableCode(multiLine), 'const a = 10;\nconst b = 20;\nreturn (a + b);');
    });

    test('computeFilesFingerprint detects changes and matches identical maps', () {
      expect(HeadlessJsEngine.computeFilesFingerprint({}), 0);

      final map1 = {'data.csv': 'col1,col2\n1,2'};
      final fp1 = HeadlessJsEngine.computeFilesFingerprint(map1);
      expect(fp1, isNot(0));

      final map2 = {'data.csv': 'col1,col2\n1,2'};
      final fp2 = HeadlessJsEngine.computeFilesFingerprint(map2);
      expect(fp1, equals(fp2));

      final map3 = {'data.csv': 'col1,col2\n1,3'};
      final fp3 = HeadlessJsEngine.computeFilesFingerprint(map3);
      expect(fp1, isNot(equals(fp3)));
    });

    test('formatResultOutput handles success, logs, errors, and string unquoting', () {
      final jsonSuccess = '{"success": true, "result": 1500, "logs": ["Step 1", "Step 2"]}';
      final outSuccess = HeadlessJsEngine.formatResultOutput(jsonSuccess);
      expect(outSuccess, contains('Console output:'));
      expect(outSuccess, contains('Step 1\nStep 2'));
      expect(outSuccess, contains('Result: 1500'));

      final jsonError = '{"success": false, "error": "ReferenceError: foo is not defined", "logs": []}';
      final outError = HeadlessJsEngine.formatResultOutput(jsonError);
      expect(outError, contains('Error: ReferenceError: foo is not defined'));

      final doubleQuoted = '"{\\"success\\": true, \\"result\\": \\"ok\\", \\"logs\\": []}"';
      final outQuoted = HeadlessJsEngine.formatResultOutput(doubleQuoted);
      expect(outQuoted, contains('Result: ok'));
    });

    test('Executes with rawEvaluatorOverride and preserves 100% unabridged CSV data', () async {
      final bigCsv = StringBuffer('ID,Metric,Value\n');
      for (int i = 1; i <= 200; i++) {
        bigCsv.writeln('$i,Sensor_$i,${i * 12.5}');
      }
      final rawData = bigCsv.toString().trim();
      DocumentService.activeAttachedFiles['telemetry.csv'] = rawData;

      int syncCount = 0;
      HeadlessJsEngine.instance.rawEvaluatorOverride = (script) async {
        syncCount++;
        // Verify full unabridged content is available in activeAttachedFiles without truncation
        final stored = DocumentService.activeAttachedFiles['telemetry.csv'];
        expect(stored, equals(rawData));
        expect(stored!.split('\n').length, 201); // 1 header + 200 rows
        return '{"success": true, "result": 251250, "logs": ["Analyzed 200 rows without truncation"]}';
      };

      final result1 = await HeadlessJsEngine.instance.execute('const text = getAttachedFile("telemetry.csv"); return 251250;');
      expect(result1, contains('Result: 251250'));
      expect(result1, contains('Analyzed 200 rows without truncation'));
      expect(syncCount, 1);

      // Call 2: Execute again, data remains 100% intact
      final result2 = await HeadlessJsEngine.instance.execute('const text = getAttachedFile("telemetry.csv"); return 251250;');
      expect(result2, contains('Result: 251250'));
      expect(syncCount, 2);
    });

    test('Engine auto-recovers cleanly when execution times out or throws error', () async {
      bool disposed = false;
      HeadlessJsEngine.instance.rawEvaluatorOverride = (script) async {
        if (script.contains('infinite_loop')) {
          disposed = true;
          throw TimeoutException('Execution timed out (exceeded 7 seconds limit). Avoid infinite loops.');
        }
        return '{"success": true, "result": "recovered", "logs": []}';
      };

      final errorResult = await HeadlessJsEngine.instance.execute('while(true) { /* infinite_loop */ }');
      expect(errorResult, contains('Error: Execution timed out'));
      expect(disposed, isTrue);

      // Subsequent call must run and succeed cleanly
      final okResult = await HeadlessJsEngine.instance.execute('return 1 + 1;');
      expect(okResult, contains('Result: recovered'));
    });
  });

  group('Smart Adaptive CSV/TSV Ingestion Tests', () {
    test('Preserves full content when CSV rows <= 50', () async {
      final tempDir = await Directory.systemTemp.createTemp('chatllm_csv_test_');
      try {
        final file = File('${tempDir.path}/small.csv');
        final lines = ['ID,Nama,Nilai'];
        for (int i = 1; i <= 20; i++) {
          lines.add('$i,Item $i,${i * 100}');
        }
        await file.writeAsString(lines.join('\n'));

        final staged = await DocumentService.processFile(file);
        expect(staged.isSampled, isFalse);
        expect(staged.extractedText, contains('ID,Nama,Nilai'));
        expect(staged.extractedText, contains('20,Item 20,2000'));
        expect(staged.extractedText.contains('Adaptive Sampled'), isFalse);
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('Adaptively samples CSV when rows > 50 and saves full raw data into memory cache', () async {
      final tempDir = await Directory.systemTemp.createTemp('chatllm_csv_test_');
      try {
        final file = File('${tempDir.path}/large_data.csv');
        final lines = ['OrderDate,City,Category,Revenue'];
        for (int i = 1; i <= 150; i++) {
          lines.add('2024-01-${(i % 28 + 1).toString().padLeft(2, '0')},City_$i,Category_${i % 5},${i * 15000}');
        }
        final rawFull = lines.join('\n');
        await file.writeAsString(rawFull);

        final staged = await DocumentService.processFile(file);
        expect(staged.isSampled, isTrue);
        expect(staged.totalRows, 150);
        expect(staged.totalColumns, 4);

        // Extracted text should contain structured schema, head 5 rows, and tail 2 rows
        expect(staged.extractedText, contains('Columns (4): OrderDate (date), City (string), Category (string), Revenue (number)'));
        expect(staged.extractedText, contains('Head (First 5 rows):'));
        expect(staged.extractedText, contains('Tail (Last 2 rows):'));
        expect(staged.extractedText, contains('City_150'));
        expect(staged.extractedText, contains('code_interpreter'));

        // Token reduction check: sampled text length should be < 1,500 chars whereas full text is ~6,000 chars
        expect(staged.extractedText.length, lessThan(1500));
        expect(rawFull.length, greaterThan(5000));

        // Memory cache should hold unabridged raw content
        expect(DocumentService.activeAttachedFiles['large_data.csv'], equals(rawFull.trim()));

        // Formatted payload attribute check
        final payload = DocumentService.formatAttachmentPayload([staged]);
        expect(payload, contains('sampled="true"'));
        expect(payload, contains('rows="150"'));
        expect(payload, contains('cols="4"'));
        expect(payload, contains('path="${staged.path}"'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('restoreAttachmentsFromMessages recovers active attached files across session switches', () async {
      final tempDir = await Directory.systemTemp.createTemp('chatllm_restore_test_');
      try {
        final file = File('${tempDir.path}/engine_telemetry.csv');
        await file.writeAsString('ms,rpm,speed\n100,2000,10.5\n200,2500,20.0');

        // Clear active in-memory cache to simulate fresh session load or app restart
        DocumentService.activeAttachedFiles.clear();
        expect(DocumentService.activeAttachedFiles['engine_telemetry.csv'], isNull);

        final msg = ChatMessage(
          id: 'test_msg_1',
          role: MessageRole.user,
          content: '<attachment filename="engine_telemetry.csv" path="${file.path}" size="1.2 KB" type="document" sampled="true" rows="2" cols="3">\nSample data\n</attachment>\nanalisa data ini',
          timestamp: DateTime.now(),
        );

        await DocumentService.restoreAttachmentsFromMessages([msg]);

        // File should be re-read from disk into activeAttachedFiles
        expect(DocumentService.activeAttachedFiles['engine_telemetry.csv'], isNotNull);
        expect(DocumentService.activeAttachedFiles['engine_telemetry.csv'], contains('100,2000,10.5'));
        expect(DocumentService.activeAttachedFiles['engine_telemetry.csv'], contains('200,2500,20.0'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });

    test('restoreAttachmentsFromMessages falls back to message body when file path is missing', () async {
      DocumentService.activeAttachedFiles.clear();

      final msg = ChatMessage(
        id: 'test_msg_2',
        role: MessageRole.user,
        content: '<attachment filename="inline_data.csv" size="100 B" type="document">\ncol1,col2\nval1,val2\n</attachment>\ntes',
        timestamp: DateTime.now(),
      );

      await DocumentService.restoreAttachmentsFromMessages([msg]);
      expect(DocumentService.activeAttachedFiles['inline_data.csv'], equals('col1,col2\nval1,val2'));
    });

    test('strictly isolates attached files per session and clears previous session files', () async {
      // 1. Session A has session_a.csv
      DocumentService.activeAttachedFiles['session_a.csv'] = 'data_a';
      expect(DocumentService.activeAttachedFiles.containsKey('session_a.csv'), isTrue);

      // 2. Switch to Session B with session_b.csv
      final msgSessionB = ChatMessage(
        id: 'msg_b',
        role: MessageRole.user,
        content: '<attachment filename="session_b.csv" size="50 B" type="document">\ndata_b\n</attachment>\nquery',
        timestamp: DateTime.now(),
      );

      await DocumentService.restoreAttachmentsFromMessages([msgSessionB]);

      // Session A's file must NOT leak into Session B
      expect(DocumentService.activeAttachedFiles.containsKey('session_a.csv'), isFalse);
      expect(DocumentService.activeAttachedFiles['session_b.csv'], equals('data_b'));

      // 3. Switch to a clean Session C with 0 attachments
      await DocumentService.restoreAttachmentsFromMessages([]);
      expect(DocumentService.activeAttachedFiles.isEmpty, isTrue);
    });

    test('Correctly samples TSV files with tab delimiter', () async {
      final tempDir = await Directory.systemTemp.createTemp('chatllm_tsv_test_');
      try {
        final file = File('${tempDir.path}/dataset.tsv');
        final lines = ['Timestamp\tSensor\tValue'];
        for (int i = 1; i <= 80; i++) {
          lines.add('2024-05-01 10:${i % 60}:00\tSensor_A\t${(i * 1.5).toStringAsFixed(1)}');
        }
        await file.writeAsString(lines.join('\n'));

        final staged = await DocumentService.processFile(file);
        expect(staged.isSampled, isTrue);
        expect(staged.totalRows, 80);
        expect(staged.totalColumns, 3);
        expect(staged.extractedText, contains('Columns (3): Timestamp (date), Sensor (string), Value (number)'));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
