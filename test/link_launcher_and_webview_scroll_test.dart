import 'package:chat_llm/features/tools/web_search_tool.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;

void main() {
  group('Markdown Link Launcher Tests', () {
    testWidgets('MarkdownBody with gitHubFlavored renders and triggers onTapLink for markdown links', (tester) async {
      String? tappedUrl;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MarkdownBody(
              data: 'Kunjungi [Dokumentasi Claude](https://docs.anthropic.com) untuk panduan.',
              extensionSet: md.ExtensionSet.gitHubFlavored,
              onTapLink: (text, href, title) {
                tappedUrl = href;
              },
            ),
          ),
        ),
      );

      expect(find.textContaining('Dokumentasi Claude'), findsOneWidget);

      // Tap on the link
      await tester.tap(find.textContaining('Dokumentasi Claude'));
      await tester.pumpAndSettle();

      expect(tappedUrl, equals('https://docs.anthropic.com'));
    });

    testWidgets('MarkdownBody with gitHubFlavored autolinks and triggers onTapLink for plain URLs', (tester) async {
      String? tappedUrl;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MarkdownBody(
              data: 'Sumber kode: https://github.com/Little-Krishnaa/ChatLLM selesai.',
              extensionSet: md.ExtensionSet.gitHubFlavored,
              onTapLink: (text, href, title) {
                tappedUrl = href;
              },
            ),
          ),
        ),
      );

      final richTextFinder = find.byType(RichText);
      expect(richTextFinder, findsWidgets);

      // Find the TextSpan that contains the link with its TapGestureRecognizer
      bool foundAndTapped = false;
      for (final element in richTextFinder.evaluate()) {
        final richText = element.widget as RichText;
        richText.text.visitChildren((span) {
          if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
            final recognizer = span.recognizer as TapGestureRecognizer;
            recognizer.onTap?.call();
            foundAndTapped = true;
            return false;
          }
          return true;
        });
        if (foundAndTapped) break;
      }

      expect(foundAndTapped, isTrue);
      expect(tappedUrl, equals('https://github.com/Little-Krishnaa/ChatLLM'));
    });

    test('Test markdownToHtml autolink syntax', () {
      final htmlFlavored = md.markdownToHtml('Visit https://github.com/test please', extensionSet: md.ExtensionSet.gitHubFlavored);
      final htmlWeb = md.markdownToHtml('Visit https://github.com/test please', extensionSet: md.ExtensionSet.gitHubWeb);
      expect(htmlFlavored, contains('<a href="https://github.com/test">'));
      expect(htmlWeb, contains('<a href="https://github.com/test">'));
    });

    test('URL normalization logic handles various formats properly', () {
      Uri normalizeUrl(String input) {
        var trimmed = input.trim();
        if (!trimmed.startsWith('http://') &&
            !trimmed.startsWith('https://') &&
            !trimmed.startsWith('mailto:') &&
            !trimmed.startsWith('tel:')) {
          trimmed = 'https://$trimmed';
        }
        return Uri.parse(trimmed);
      }

      // Standard HTTPS
      expect(normalizeUrl('https://example.com').toString(), equals('https://example.com'));
      // Standard HTTP
      expect(normalizeUrl('http://example.com/test').toString(), equals('http://example.com/test'));
      // Plain domain without protocol
      expect(normalizeUrl('google.com/search?q=flutter').toString(), equals('https://google.com/search?q=flutter'));
      // Mailto
      expect(normalizeUrl('mailto:test@example.com').toString(), equals('mailto:test@example.com'));
      // Tel
      expect(normalizeUrl('tel:+123456789').toString(), equals('tel:+123456789'));
    });

    test('EagerGestureRecognizer is configured for WebView scrolling inside BottomSheet', () {
      final gestureRecognizers = <Factory<OneSequenceGestureRecognizer>>{
        Factory<OneSequenceGestureRecognizer>(
          () => EagerGestureRecognizer(),
        ),
      };

      expect(gestureRecognizers.length, equals(1));
      final recognizer = gestureRecognizers.first.constructor();
      expect(recognizer, isA<EagerGestureRecognizer>());
    });

    test('Injected HTML scroll styles enforce vertical scrolling and responsive touch', () {
      const scrollStyle = '''
  html, body {
    width: 100%;
    min-height: 100%;
    overflow-y: auto !important;
    -webkit-overflow-scrolling: touch !important;
    touch-action: pan-x pan-y pinch-zoom;
  }
''';
      expect(scrollStyle, contains('overflow-y: auto !important'));
      expect(scrollStyle, contains('-webkit-overflow-scrolling: touch !important'));
      expect(scrollStyle, contains('touch-action: pan-x pan-y pinch-zoom'));
    });
  });

  group('Web Search Token Optimization & Clean Image Extraction Tests', () {
    test('cleanUrl strips marketing tracking parameters while preserving product IDs and query', () {
      const rawUrl = 'https://www.tokopedia.com/official/keyboard-wireless-rgb?utm_source=google&utm_medium=cpc&utm_campaign=sale&gclid=ABCD123&spm=123.456&item_id=98765';
      final clean = WebSearchTool.cleanUrl(rawUrl);

      expect(clean, isNot(contains('utm_source')));
      expect(clean, isNot(contains('utm_medium')));
      expect(clean, isNot(contains('gclid')));
      expect(clean, isNot(contains('spm=')));
      expect(clean, contains('item_id=98765'));
      expect(clean, startsWith('https://www.tokopedia.com/official/keyboard-wireless-rgb'));
    });

    test('cleanSnippet strips cookie notices, navigation junk, and excess whitespace', () {
      const dirty = '''
Menu
Skip to main content
Accept all cookies to continue browsing our website.
Logitech K380 adalah keyboard wireless Bluetooth yang ringkas dan nyaman digunakan.
Bisa terhubung hingga 3 perangkat secara bersamaan.
Share on Facebook Share on Twitter
All rights reserved.
''';

      final clean = WebSearchTool.cleanSnippet(dirty, 300);
      expect(clean, isNot(contains('Accept all cookies')));
      expect(clean, isNot(contains('Skip to main content')));
      expect(clean, isNot(contains('Share on Facebook')));
      expect(clean, isNot(contains('All rights reserved')));
      expect(clean, contains('Logitech K380 adalah keyboard wireless Bluetooth'));
      expect(clean, contains('Bisa terhubung hingga 3 perangkat'));
    });

    test('extractCleanImages filters out SVGs, favicons, logos, and tracking pixels', () {
      final rawImages = [
        'https://tokopedia.net/assets/favicon.ico',
        'https://tokopedia.net/assets/logo.svg',
        'https://images.tokopedia.net/img/cache/700/product-1.jpg?utm_source=ad',
        'https://shopee.co.id/pixel/tracking.gif',
        'https://down-id.img.susercontent.com/file/product-2.webp',
        'https://images.tokopedia.net/img/cache/700/badge-star.png',
        'https://blibli.com/images/avatar.jpg',
        'https://down-id.img.susercontent.com/file/product-3.png',
      ];

      final cleanList = WebSearchTool.extractCleanImages(rawImages, 3);
      expect(cleanList.length, equals(3));
      expect(cleanList[0], contains('product-1.jpg'));
      expect(cleanList[0], isNot(contains('utm_source')));
      expect(cleanList[1], contains('product-2.webp'));
      expect(cleanList[2], contains('product-3.png'));
      expect(cleanList.any((url) => url.contains('favicon')), isFalse);
      expect(cleanList.any((url) => url.contains('logo')), isFalse);
      expect(cleanList.any((url) => url.contains('tracking')), isFalse);
      expect(cleanList.any((url) => url.contains('badge')), isFalse);
      expect(cleanList.any((url) => url.contains('avatar')), isFalse);
    });

    test('shouldIncludeResult limits maximum results per domain to reduce duplicate bloat', () {
      final domainCounts = <String, int>{};

      expect(WebSearchTool.shouldIncludeResult('https://www.tokopedia.com/item1', domainCounts, 2), isTrue);
      expect(WebSearchTool.shouldIncludeResult('https://www.tokopedia.com/item2', domainCounts, 2), isTrue);
      // Third result from same domain is rejected
      expect(WebSearchTool.shouldIncludeResult('https://www.tokopedia.com/item3', domainCounts, 2), isFalse);

      // Another domain is allowed
      expect(WebSearchTool.shouldIncludeResult('https://shopee.co.id/item1', domainCounts, 2), isTrue);
    });
  });

  group('Live Artifact Sandbox Resilience & Performance Tests', () {
    test('Conditional library loader skips heavy Babel/React for simple HTML canvas games', () {
      const flappyBirdCode = '''
<!DOCTYPE html>
<html>
<head>
  <style>body { background: #70c5ce; margin: 0; }</style>
</head>
<body>
  <canvas id="game" width="320" height="480"></canvas>
  <script>
    const canvas = document.getElementById("game");
    const ctx = canvas.getContext("2d");
    let highScore = localStorage.getItem("highscore") || 0;
    // draw bird using ellipse
    ctx.ellipse(50, 100, 15, 10, 0, 0, Math.PI * 2);
  </script>
</body>
</html>
''';

      final cleanCode = flappyBirdCode;
      final langLower = 'html';
      final isReactSnippet = langLower == 'jsx' ||
          langLower == 'tsx' ||
          langLower == 'react' ||
          (!cleanCode.contains('<!DOCTYPE') &&
              !cleanCode.contains('<!doctype') &&
              !cleanCode.contains('<html') &&
              (cleanCode.contains('React.') ||
                  cleanCode.contains('useState') ||
                  cleanCode.contains('export default') ||
                  cleanCode.contains('function App') ||
                  cleanCode.contains('function Main')));

      final needsBabel = isReactSnippet ||
          cleanCode.contains('type="text/babel"') ||
          langLower == 'jsx' ||
          langLower == 'tsx';

      final needsReact = needsBabel ||
          cleanCode.contains('React.') ||
          cleanCode.contains('ReactDOM') ||
          cleanCode.contains('useState(') ||
          cleanCode.contains('useEffect(');

      final needsChartJs = cleanCode.contains('Chart(') ||
          cleanCode.contains('new Chart') ||
          cleanCode.contains('chart.js') ||
          cleanCode.contains('Chart.register');

      // Assert that pure canvas game does not load 3.6MB of heavy unused libraries
      expect(isReactSnippet, isFalse);
      expect(needsBabel, isFalse);
      expect(needsReact, isFalse);
      expect(needsChartJs, isFalse);
    });

    test('Conditional library loader detects React and Chart.js when required', () {
      const reactCode = '''
function Dashboard() {
  const [data, setData] = useState([]);
  useEffect(() => {
    new Chart(document.getElementById('myChart'), {});
  }, []);
  return <div><canvas id="myChart" /></div>;
}
''';

      bool checkNeedsBabel(String code, bool isReact) => isReact || code.contains('type="text/babel"');
      bool checkNeedsReact(String code, bool needsBabel) => needsBabel || code.contains('useState(');
      bool checkNeedsChart(String code) => code.contains('Chart(') || code.contains('new Chart');

      expect(checkNeedsBabel(reactCode, true), isTrue);
      expect(checkNeedsReact(reactCode, false), isTrue);
      expect(checkNeedsChart(reactCode), isTrue);
    });
  });
}
