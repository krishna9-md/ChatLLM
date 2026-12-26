import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;

class _TerminalCodeCopyButton extends StatefulWidget {
  final String code;

  const _TerminalCodeCopyButton({required this.code});

  @override
  State<_TerminalCodeCopyButton> createState() => _TerminalCodeCopyButtonState();
}

class _TerminalCodeCopyButtonState extends State<_TerminalCodeCopyButton> {
  bool _copied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: widget.code));
    HapticFeedback.lightImpact();
    setState(() => _copied = true);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: _copy,
      borderRadius: BorderRadius.circular(3),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: _copied ? const Color(0x2222C55E) : const Color(0xFF161922),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(
            color: _copied ? const Color(0xFF22C55E) : const Color(0xFF262C3D),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _copied ? Icons.check_rounded : Icons.copy_rounded,
              size: 11,
              color: _copied ? const Color(0xFF22C55E) : const Color(0xFF94A3B8),
            ),
            const SizedBox(width: 4),
            Text(
              _copied ? 'copied!' : 'copy',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                fontWeight: _copied ? FontWeight.bold : FontWeight.normal,
                color: _copied ? const Color(0xFF22C55E) : const Color(0xFF94A3B8),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TerminalCodeBlockWidget extends StatelessWidget {
  final String code;
  final String language;

  const _TerminalCodeBlockWidget({required this.code, required this.language});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Top Header Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: const BoxDecoration(
            color: Color(0xFF1E2230),
            border: Border(bottom: BorderSide(color: Color(0xFF262C3D), width: 1)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.code_rounded, size: 13, color: Color(0xFF94A3B8)),
                  const SizedBox(width: 5),
                  Text(
                    language.isNotEmpty ? language : 'code',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                ],
              ),
              _TerminalCodeCopyButton(code: code),
            ],
          ),
        ),
        // Code Text
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Text(
            code,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              height: 1.45,
              color: Color(0xFFF1F5F9),
            ),
          ),
        ),
      ],
    );
  }
}

class _TerminalCodeBlockBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => false;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final hasLanguage = element.attributes['class']?.startsWith('language-') ?? false;
    final isMultiLine = element.textContent.contains('\n');

    if (!hasLanguage && !isMultiLine) {
      return null;
    }

    String language = '';
    final className = element.attributes['class'] ?? '';
    if (className.startsWith('language-')) {
      language = className.substring('language-'.length).trim();
    }

    var codeText = element.textContent;
    if (codeText.endsWith('\n')) {
      codeText = codeText.substring(0, codeText.length - 1);
    }

    return _TerminalCodeBlockWidget(
      code: codeText,
      language: language,
    );
  }
}

void main() {
  setUp(() {
    String clipboardData = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (MethodCall methodCall) async {
      if (methodCall.method == 'Clipboard.setData') {
        final args = methodCall.arguments as Map<dynamic, dynamic>?;
        clipboardData = args?['text'] as String? ?? '';
        return null;
      } else if (methodCall.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': clipboardData};
      } else if (methodCall.method == 'HapticFeedback.vibrate') {
        return null;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('Terminal Code Block renders language and copy button and copies on tap', (tester) async {
    const markdownData = '''
Berikut contoh kode:
```html
<div class="card">
  <h2>Profil</h2>
</div>
```
''';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownBody(
            data: markdownData,
            builders: {
              'code': _TerminalCodeBlockBuilder(),
            },
          ),
        ),
      ),
    );

    expect(find.text('html'), findsOneWidget);
    expect(find.text('copy'), findsOneWidget);
    expect(find.textContaining('<div class="card">'), findsOneWidget);

    // Tap copy button
    await tester.tap(find.text('copy'));
    await tester.pump();

    expect(find.text('copied!'), findsOneWidget);

    // Verify clipboard content
    final clipData = await Clipboard.getData(Clipboard.kTextPlain);
    expect(clipData?.text, contains('<div class="card">'));
    expect(clipData?.text, contains('<h2>Profil</h2>'));

    // Advance timer and verify button reverts to copy
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('copy'), findsOneWidget);
  });
}
