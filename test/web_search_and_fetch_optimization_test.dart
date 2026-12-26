import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:chat_llm/features/tools/web_fetch_tool.dart';
import 'package:chat_llm/features/tools/web_search_tool.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

typedef _MockResponder = ResponseBody Function(RequestOptions options);

class _MockHttpClientAdapter implements HttpClientAdapter {
  final _MockResponder responder;
  int requestCount = 0;
  final List<RequestOptions> capturedOptions = [];

  _MockHttpClientAdapter(this.responder);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    capturedOptions.add(options);
    return responder(options);
  }

  @override
  void close({bool force = false}) {}
}

List<int> _buildMultiPagePdfBytes(List<String> pageTexts) {
  final doc = PdfDocument();
  final font = PdfStandardFont(PdfFontFamily.helvetica, 11);
  for (final text in pageTexts) {
    final page = doc.pages.add();
    page.graphics.drawString(
      text,
      font,
      bounds: Rect.fromLTWH(0, 0, page.getClientSize().width, page.getClientSize().height),
    );
  }
  final bytes = doc.saveSync();
  doc.dispose();
  return bytes;
}

void main() {
  setUp(() {
    WebFetchTool.clearCache();
  });

  group('WebSearchTool Context Optimization Tests', () {
    test('cleanSnippet preserves technical prose containing manage/accept while stripping cookie banners', () {
      const text = '''
Menu
Accept all cookies to continue browsing our website.
Privacy Policy
The LM2596 step-down regulator can accept 4.5V to 40V input voltage and manage up to 3A continuous load current.
Terms of Service
All rights reserved.
''';
      final cleaned = WebSearchTool.cleanSnippet(text, 2000);
      expect(cleaned, contains('accept 4.5V to 40V input voltage'));
      expect(cleaned, contains('manage up to 3A continuous load current'));
      expect(cleaned, isNot(contains('Accept all cookies')));
      expect(cleaned, isNot(contains('Privacy Policy')));
      expect(cleaned, isNot(contains('All rights reserved')));
    });

    test('Tavily full/deep sends include_raw_content=true, chunks_per_source=3, and uses raw_content', () async {
      final adapter = _MockHttpClientAdapter((options) {
        final data = options.data as Map<String, dynamic>;
        expect(data['search_depth'], 'advanced');
        expect(data['include_raw_content'], isTrue);
        expect(data['chunks_per_source'], 3);

        final longRaw = 'STM32F405 Datasheet Section 1. ${'Pinout GPIO ADC SPI I2C specs. ' * 200}';
        return ResponseBody.fromString(
          jsonEncode({
            'results': [
              {
                'title': 'STM32F405xx Datasheet',
                'url': 'https://www.st.com/resource/en/datasheet/stm32f405rg.pdf',
                'content': 'Short summary only.',
                'raw_content': longRaw,
              },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final tool = WebSearchTool(
        dio: dio,
        tavilyApiKey: 'tvly-test',
        selectedEngine: 'tavily',
        searchEffort: 'deep',
        contextMode: 'full',
      );

      final result = await tool.execute({'query': 'STM32F405 datasheet', 'max_results': 5});
      expect(result, contains('STM32F405 Datasheet Section 1'));
      expect(result.length, greaterThan(3000));
      expect(result, isNot(contains('Short summary only.')));
    });

    test('Tavily compact/standard disables include_raw_content and omits chunks_per_source', () async {
      final adapter = _MockHttpClientAdapter((options) {
        final data = options.data as Map<String, dynamic>;
        expect(data['search_depth'], 'basic');
        expect(data['include_raw_content'], isFalse);
        expect(data.containsKey('chunks_per_source'), isFalse);
        expect(data['max_results'], 4);

        return ResponseBody.fromString(
          jsonEncode({
            'results': [
              {
                'title': 'Compact Result',
                'url': 'https://example.com/a',
                'content': 'Compact snippet content.',
              },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final tool = WebSearchTool(
        dio: dio,
        tavilyApiKey: 'tvly-test',
        selectedEngine: 'tavily',
        searchEffort: 'standard',
        contextMode: 'compact',
      );

      final result = await tool.execute({'query': 'test', 'max_results': 8});
      expect(result, contains('Compact snippet content.'));
    });

    test('Exa AI scales maxCharacters across compact, balanced, and full modes', () async {
      int? lastRequestedMaxChars;
      final adapter = _MockHttpClientAdapter((options) {
        final data = options.data as Map<String, dynamic>;
        lastRequestedMaxChars = (data['contents'] as Map)['text']['maxCharacters'] as int;
        return ResponseBody.fromString(
          jsonEncode({
            'results': [
              {
                'title': 'ESP32-S3 Tech Ref',
                'url': 'https://docs.espressif.com/esp32s3',
                'text': 'ESP32-S3 Xtensa LX7 dual-core MCU documentation.',
              },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;

      final compactTool = WebSearchTool(
        dio: dio,
        exaApiKey: 'exa-test',
        selectedEngine: 'exa',
        searchEffort: 'standard',
        contextMode: 'compact',
      );
      await compactTool.execute({'query': 'esp32s3'});
      expect(lastRequestedMaxChars, 900);

      final balancedDeepTool = WebSearchTool(
        dio: dio,
        exaApiKey: 'exa-test',
        selectedEngine: 'exa',
        searchEffort: 'deep',
        contextMode: 'balanced',
      );
      await balancedDeepTool.execute({'query': 'esp32s3'});
      expect(lastRequestedMaxChars, 6500);

      final fullDeepTool = WebSearchTool(
        dio: dio,
        exaApiKey: 'exa-test',
        selectedEngine: 'exa',
        searchEffort: 'deep',
        contextMode: 'full',
      );
      await fullDeepTool.execute({'query': 'esp32s3'});
      expect(lastRequestedMaxChars, 12000);
    });
  });

  group('WebFetchTool Datasheet PDF, Pagination & In-Page Search Tests', () {
    test('extractPdfText extracts all pages with page markers and supports cached query + offset pagination', () async {
      final pdfBytes = _buildMultiPagePdfBytes([
        'Page 1 Overview: ESP32-S3 Ultra-Low-Power SoC with 2.4 GHz Wi-Fi and Bluetooth 5 LE. '
            'Features Xtensa dual-core 32-bit LX7 microprocessor up to 240 MHz, 512 KB SRAM, '
            '384 KB ROM, vector instructions for AI acceleration, and ultra-low-power coprocessor.',
        'Page 2 Pin Definitions: GPIO19 = USB_D-, GPIO20 = USB_D+, GPIO43 = U0TXD, GPIO44 = U0RXD. '
            '45 programmable GPIOs, SPI, I2C, I2S, UART, RMT, MCPWM, ADC, touch sensor, SD/MMC host, '
            'and LCD/camera parallel interfaces with flexible GPIO matrix routing.',
        'Page 3 Absolute Maximum Ratings: VDD3P3 max 3.6V, Max IO current 40 mA. '
            'Storage temperature -40 to +150 degC, recommended operating supply 3.0V to 3.6V.',
        'Page 4 Electrical Characteristics: Deep-sleep current 7 uA, Active TX peak 355 mA. '
            'Light-sleep current 240 uA, ADC 12-bit SAR resolution with calibrated reference.',
        'Page 5 Package Information: QFN-56 7x7 mm thermal pad connected to GND. '
            'Moisture sensitivity level MSL 3, reflow peak temperature 260 degC lead-free.',
      ]);

      final adapter = _MockHttpClientAdapter((options) {
        return ResponseBody.fromBytes(
          pdfBytes,
          200,
          headers: {
            Headers.contentTypeHeader: ['application/pdf'],
          },
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final tool = WebFetchTool(dio: dio, contextMode: 'balanced');
      const pdfUrl = 'https://www.espressif.com/sites/default/files/esp32-s3_datasheet_en.pdf';

      // 1. Full initial fetch returns all 5 pages
      final fullResult = await tool.execute({'url': pdfUrl});
      expect(adapter.requestCount, 1);
      expect(fullResult, contains('[PDF Document • 5 pages]'));
      expect(fullResult, contains('--- [Page 1/5] ---'));
      expect(fullResult, contains('--- [Page 3/5] ---'));
      expect(fullResult, contains('VDD3P3 max 3.6V'));
      expect(fullResult, contains('QFN-56 7x7 mm'));

      // 2. Targeted query search hits cache (0 extra HTTP calls!) and returns matching section
      final queryResult = await tool.execute({
        'url': pdfUrl,
        'query': 'Absolute Maximum Ratings',
      });
      expect(adapter.requestCount, 1); // Served from in-memory cache
      expect(queryResult, contains('In-Page Search for "Absolute Maximum Ratings"'));
      expect(queryResult, contains('[Page 3/5]'));
      expect(queryResult, contains('Max IO current 40 mA'));

      // 3. Pagination with max_chars=1000 + offset continuation
      final chunk1 = await tool.execute({
        'url': pdfUrl,
        'offset': 0,
        'max_chars': 1000,
      });
      expect(adapter.requestCount, 1);
      expect(chunk1, contains('[Document Chunk (pdf (cached)): chars 0-'));
      expect(chunk1, contains('More content available'));

      final offsetMatch = RegExp(r'offset:\s*(\d+)').firstMatch(chunk1);
      expect(offsetMatch, isNotNull);
      final nextOffset = int.parse(offsetMatch!.group(1)!);
      expect(nextOffset, greaterThan(0));

      final chunk2 = await tool.execute({
        'url': pdfUrl,
        'offset': nextOffset,
        'max_chars': 2000,
      });
      expect(chunk2, contains('End of document'));
      expect(chunk2, contains('QFN-56 7x7 mm'));
    });

    test('detects application/pdf response even when URL has no .pdf suffix', () async {
      final pdfBytes = _buildMultiPagePdfBytes([
        'LM2596 SIMPLE SWITCHER 3A Step-Down Voltage Regulator.',
        'Absolute Maximum Input Voltage: 45V.',
      ]);

      final adapter = _MockHttpClientAdapter((options) {
        if (options.uri.host == 'r.jina.ai') {
          return ResponseBody.fromString('', 404);
        }
        return ResponseBody.fromBytes(
          pdfBytes,
          200,
          headers: {
            Headers.contentTypeHeader: ['application/pdf'],
          },
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final tool = WebFetchTool(dio: dio);

      final result = await tool.execute({'url': 'https://www.ti.com/lit/ds/symlink/lm2596'});
      expect(result, contains('[PDF Document • 2 pages]'));
      expect(result, contains('Absolute Maximum Input Voltage: 45V'));
    });

    test('extractStructuredHtmlText preserves headings and datasheet specification tables', () {
      const html = '''
<html>
  <head><title>TPS62130 Datasheet Summary</title></head>
  <body>
    <nav>Home | Products | Login</nav>
    <h1>TPS62130 Buck Converter</h1>
    <h2>Pin Configuration</h2>
    <table>
      <tr><th>Pin</th><th>Name</th><th>Description</th></tr>
      <tr><td>1</td><td>SW</td><td>Switch node output</td></tr>
      <tr><td>2</td><td>GND</td><td>Power ground</td></tr>
    </table>
    <p>Operating input voltage range is 3V to 17V.</p>
    <footer>Copyright 2026</footer>
  </body>
</html>
''';
      final extracted = WebFetchTool.extractStructuredHtmlText(html);
      expect(extracted, contains('# TPS62130 Datasheet Summary'));
      expect(extracted, contains('# TPS62130 Buck Converter'));
      expect(extracted, contains('## Pin Configuration'));
      expect(extracted, contains('Pin | Name | Description'));
      expect(extracted, contains('1 | SW | Switch node output'));
      expect(extracted, contains('2 | GND | Power ground'));
      expect(extracted, contains('Operating input voltage range is 3V to 17V.'));
      expect(extracted, isNot(contains('Login')));
      expect(extracted, isNot(contains('Copyright 2026')));
    });
  });
}
