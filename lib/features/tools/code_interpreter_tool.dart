import 'dart:async';
import 'dart:convert';
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/services/document_service.dart';
import 'agent_tool.dart';

/// Persistent, pre-warmed headless JavaScript engine powered by Android Chromium WebView (V8).
/// Eliminates cold-start latency (reducing execution from ~1500ms to <15ms) across tool calls.
/// Includes lazy data synchronization, watchdog timeout protection, and auto-recovery from hangs.
class HeadlessJsEngine {
  static final HeadlessJsEngine instance = HeadlessJsEngine._internal();
  HeadlessJsEngine._internal();

  WebViewController? _controller;
  Completer<void>? _initCompleter;
  bool _isInitializing = false;
  int _lastSyncedFingerprint = -1;

  /// Sequential execution lock to prevent race conditions during concurrent tool calls.
  Future<void> _lock = Future.value();

  /// Optional factory for custom WebViewController creation (e.g. testing).
  WebViewController Function()? controllerFactory;

  /// Optional override for running execution without platform WebView (e.g. CLI unit tests).
  Future<String> Function(String script)? rawEvaluatorOverride;

  /// Indicates if the underlying WebViewController is currently initialized and warm.
  bool get isWarm => _controller != null && _initCompleter != null && _initCompleter!.isCompleted;

  /// Pre-warms the headless engine in the background before the first tool call is received.
  Future<void> warmUp() async {
    try {
      await _ensureInitialized();
    } catch (_) {
      // Non-fatal if platform channels are unavailable in current runtime
    }
  }

  /// Invalidates attached files cache so the next execution re-syncs active files.
  void invalidateFiles() {
    _lastSyncedFingerprint = -1;
  }

  /// Computes a fast deterministic fingerprint of attached files to detect changes.
  static int computeFilesFingerprint(Map<String, String> files) {
    if (files.isEmpty) return 0;
    var hash = files.length;
    for (final entry in files.entries) {
      hash = Object.hash(hash, entry.key, entry.value.length, entry.value.hashCode);
    }
    return hash;
  }

  /// Prepares code by auto-returning trailing expressions when return is omitted.
  static String prepareExecutableCode(String code) {
    var trimmed = code.trim();
    if (trimmed.isEmpty) return trimmed;

    // If code already contains an explicit return statement, keep as is
    if (trimmed.contains('return ') ||
        trimmed.contains('return\n') ||
        trimmed.contains('return\r') ||
        trimmed.contains('return;')) {
      return trimmed;
    }

    // Single-line expression without return or console
    if (!trimmed.contains('\n') && !trimmed.contains('console.')) {
      if (trimmed.endsWith(';')) {
        trimmed = trimmed.substring(0, trimmed.length - 1).trim();
      }
      return 'return ($trimmed);';
    }

    // Multi-line code: check if the last non-empty line should be returned
    final lines = trimmed.split('\n');
    int lastIdx = lines.length - 1;
    while (lastIdx >= 0 && lines[lastIdx].trim().isEmpty) {
      lastIdx--;
    }

    if (lastIdx >= 0) {
      final lastLine = lines[lastIdx].trim();
      final lower = lastLine.toLowerCase();
      final isStatement = lower.startsWith('const ') ||
          lower.startsWith('let ') ||
          lower.startsWith('var ') ||
          lower.startsWith('if ') ||
          lower.startsWith('if(') ||
          lower.startsWith('for ') ||
          lower.startsWith('for(') ||
          lower.startsWith('while ') ||
          lower.startsWith('while(') ||
          lower.startsWith('function ') ||
          lower.startsWith('class ') ||
          lower.startsWith('try') ||
          lower.startsWith('catch') ||
          lower.startsWith('throw ') ||
          lower.startsWith('console.') ||
          lower.startsWith('//') ||
          lower.startsWith('/*');

      if (!isStatement && !lower.startsWith('return')) {
        var cleanLast = lastLine;
        if (cleanLast.endsWith(';')) {
          cleanLast = cleanLast.substring(0, cleanLast.length - 1).trim();
        }
        lines[lastIdx] = 'return ($cleanLast);';
        return lines.join('\n');
      }
    }

    return trimmed;
  }

  /// Disposes the current controller and clears warm state.
  Future<void> dispose() async {
    _controller = null;
    _initCompleter = null;
    _isInitializing = false;
    _lastSyncedFingerprint = -1;
  }

  Future<WebViewController> _ensureInitialized() async {
    if (_controller != null && _initCompleter != null && _initCompleter!.isCompleted) {
      return _controller!;
    }

    if (_isInitializing && _initCompleter != null) {
      await _initCompleter!.future;
      if (_controller != null) return _controller!;
    }

    _isInitializing = true;
    final completer = Completer<void>();
    _initCompleter = completer;

    try {
      final pageLoadedCompleter = Completer<void>();
      final controller = controllerFactory != null
          ? controllerFactory!()
          : (WebViewController()
            ..setJavaScriptMode(JavaScriptMode.unrestricted)
            ..setNavigationDelegate(
              NavigationDelegate(
                onPageFinished: (_) {
                  if (!pageLoadedCompleter.isCompleted) {
                    pageLoadedCompleter.complete();
                  }
                },
                onWebResourceError: (_) {},
              ),
            ));

      const baseHtml = '''
<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <script>
    window.__attachedFiles = {};
    window.getAttachedFile = function(name) {
      if (!name) return null;
      if (window.__attachedFiles[name]) return window.__attachedFiles[name];
      const lower = String(name).toLowerCase().trim();
      if (window.__attachedFiles[lower]) return window.__attachedFiles[lower];
      for (const k in window.__attachedFiles) {
        const kLower = k.toLowerCase().trim();
        if (kLower === lower || kLower.endsWith('/' + lower) || kLower.endsWith('\\\\' + lower) || kLower.includes(lower) || lower.includes(kLower)) {
          return window.__attachedFiles[k];
        }
      }
      return null;
    };
    window.parseCsv = function(text, options) {
      if (!text) return [];
      let delimiter = null;
      let rawStrings = false;
      if (typeof options === 'string') {
        delimiter = options;
      } else if (typeof options === 'object' && options !== null) {
        delimiter = options.delimiter || null;
        rawStrings = options.rawStrings === true;
      }
      const lines = text.trim().split(/\\r?\\n/).filter(function(l) { return l.trim().length > 0; });
      if (lines.length === 0) return [];
      const delim = delimiter || (lines[0].includes('\\t') ? '\\t' : (lines[0].includes(';') && !lines[0].includes(',') ? ';' : ','));
      function parseRow(line) {
        let vals = [], cur = '', inQ = false;
        for (let i = 0; i < line.length; i++) {
          const c = line[i];
          if (c === '"') {
            if (inQ && i + 1 < line.length && line[i+1] === '"') { cur += '"'; i++; }
            else { inQ = !inQ; }
          } else if (c === delim && !inQ) {
            vals.push(cur.trim()); cur = '';
          } else { cur += c; }
        }
        vals.push(cur.trim());
        return vals;
      }
      const headers = parseRow(lines[0]);
      const result = [];
      for (let i = 1; i < lines.length; i++) {
        const row = parseRow(lines[i]);
        const obj = {};
        for (let j = 0; j < headers.length; j++) {
          let val = j < row.length ? row[j] : '';
          if (!rawStrings && val !== '' && !isNaN(val)) {
            const num = Number(val);
            if (!isNaN(num)) val = num;
          }
          obj[headers[j]] = val;
        }
        result.push(obj);
      }
      return result;
    };
  </script>
</head>
<body></body>
</html>
''';

      await controller.loadHtmlString(baseHtml);
      await pageLoadedCompleter.future.timeout(
        const Duration(milliseconds: 1000),
        onTimeout: () {},
      );

      _controller = controller;
      _lastSyncedFingerprint = -1;
      completer.complete();
      return controller;
    } catch (e) {
      _controller = null;
      _initCompleter = null;
      rethrow;
    } finally {
      _isInitializing = false;
    }
  }

  /// Executes code in the warm JavaScript engine with sequential locking, lazy file injection,
  /// and watchdog timeout auto-recovery.
  Future<String> execute(String rawCode) async {
    final previousLock = _lock;
    final currentExecution = Completer<void>();
    _lock = currentExecution.future;

    await previousLock;

    try {
      if (rawEvaluatorOverride != null) {
        final raw = await rawEvaluatorOverride!(rawCode);
        return formatResultOutput(raw);
      }

      final controller = await _ensureInitialized();

      // Lazy Data Synchronization:
      // Only serialize and transfer full attached files if the code references them,
      // and only when activeAttachedFiles has actually changed since the last sync.
      final needsFiles = rawCode.contains('getAttachedFile') ||
          rawCode.contains('__attachedFiles') ||
          rawCode.contains('parseCsv');

      final currentFiles = DocumentService.activeAttachedFiles;
      final currentFp = computeFilesFingerprint(currentFiles);

      if (needsFiles) {
        if (_lastSyncedFingerprint != currentFp) {
          if (currentFiles.isEmpty) {
            await controller.runJavaScript('window.__attachedFiles = {};');
          } else {
            final filesJson = jsonEncode(currentFiles);
            await controller.runJavaScript('window.__attachedFiles = $filesJson;');
          }
          _lastSyncedFingerprint = currentFp;
        }
      } else if (currentFiles.isEmpty && _lastSyncedFingerprint > 0) {
        await controller.runJavaScript('window.__attachedFiles = {};');
        _lastSyncedFingerprint = 0;
      }

      final executableCode = prepareExecutableCode(rawCode);

      final wrappedScript = '''
(function() {
  const getAttachedFile = window.getAttachedFile;
  const parseCsv = window.parseCsv;

  const __logs = [];
  const __origLog = console.log;
  const __origWarn = console.warn;
  const __origErr = console.error;

  console.log = function(...args) {
    __logs.push(args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' '));
  };
  console.warn = function(...args) {
    __logs.push('[WARN] ' + args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' '));
  };
  console.error = function(...args) {
    __logs.push('[ERR] ' + args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' '));
  };

  try {
    const __evalResult = (function() {
      $executableCode
    })();
    return JSON.stringify({
      success: true,
      result: __evalResult !== undefined ? __evalResult : null,
      logs: __logs
    });
  } catch (err) {
    return JSON.stringify({
      success: false,
      error: String(err && err.message ? err.message : err),
      logs: __logs
    });
  } finally {
    console.log = __origLog;
    console.warn = __origWarn;
    console.error = __origErr;
  }
})();
''';

      final evalFuture = controller.runJavaScriptReturningResult(wrappedScript);
      final evalResult = await evalFuture.timeout(
        const Duration(seconds: 7),
        onTimeout: () {
          // Recycle hung engine so subsequent executions are never blocked
          dispose();
          throw TimeoutException('Execution timed out (exceeded 7 seconds limit). Avoid infinite loops.');
        },
      );

      return formatResultOutput(evalResult.toString());
    } on TimeoutException catch (e) {
      await dispose();
      return 'Error: ${e.message}';
    } catch (e) {
      return 'Error executing JavaScript: $e';
    } finally {
      currentExecution.complete();
    }
  }

  /// Parses raw JSON string returned from platform WebKit into structured output text.
  static String formatResultOutput(String rawResult) {
    String rawJson = rawResult;

    // Defensively unwrap single or double JSON quoting from platform WebKit
    if (rawJson.startsWith('"') && rawJson.endsWith('"') && rawJson.length > 1) {
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is String) rawJson = decoded;
      } catch (_) {}
    }

    try {
      dynamic data = jsonDecode(rawJson);
      if (data is String) {
        data = jsonDecode(data);
      }
      if (data is Map<String, dynamic>) {
        final success = data['success'] == true;
        final logs = (data['logs'] as List?)?.map((e) => e.toString()).toList() ?? [];
        final resultVal = data['result'];
        final error = data['error'];

        final buf = StringBuffer();
        if (logs.isNotEmpty) {
          buf.writeln('Console output:\n${logs.join('\n')}');
        }
        if (resultVal != null) {
          if (buf.isNotEmpty) buf.writeln();
          final formattedResult = resultVal is String ? resultVal : jsonEncode(resultVal);
          buf.writeln('Result: $formattedResult');
        }
        if (!success && error != null) {
          if (buf.isNotEmpty) buf.writeln();
          buf.writeln('Error: $error');
        }

        final output = buf.toString().trim();
        return output.isEmpty ? 'Execution completed with no output.' : output;
      }
      return 'Output: $rawJson';
    } catch (_) {
      return 'Output: $rawJson';
    }
  }
}

/// Client-side sandboxed JavaScript execution tool for mathematical precision,
/// statistical computations, financial calculations, and tabular/CSV data queries.
class CodeInterpreterTool extends AgentTool {
  /// Optional evaluator override for unit testing in non-Android environments.
  final Future<String> Function(String code)? evaluatorOverride;

  CodeInterpreterTool({this.evaluatorOverride});

  @override
  String get name => 'code_interpreter';

  @override
  String get description =>
      'Execute JavaScript code in a local sandboxed environment on the device. '
      'Ideal for exact mathematical calculations, financial modeling, statistical analysis, '
      'array manipulation, and querying/aggregating attached CSV/TSV data without LLM token hallucination. '
      'Built-in functions available in runtime: parseCsv(csvText, delimiter), getAttachedFile(fileName), and console.log(...).';

  @override
  Map<String, dynamic> get parametersSchema => {
        'type': 'object',
        'properties': {
          'code': {
            'type': 'string',
            'description':
                'JavaScript code to execute. Can return a value directly (e.g. `return total;`) or call console.log(...). '
                'Has built-in access to `getAttachedFile("filename.csv")` and `parseCsv(csvText)`.',
          },
        },
        'required': ['code'],
      };

  @override
  Future<String> execute(Map<String, dynamic> arguments) async {
    final rawCode = arguments['code']?.toString() ?? '';
    if (rawCode.trim().isEmpty) {
      return 'Error: No code provided to execute.';
    }

    if (evaluatorOverride != null) {
      return evaluatorOverride!(rawCode);
    }

    return HeadlessJsEngine.instance.execute(rawCode);
  }
}
