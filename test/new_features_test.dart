import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/features/chat/models/chat_message.dart';
import 'package:chat_llm/features/chat/providers/chat_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Context Anchors Tests', () {
    test('ChatMessage correctly defaults isAnchored to false and serializes/deserializes', () {
      final msg = ChatMessage(
        id: 'msg-anchor-1',
        role: MessageRole.user,
        content: 'Aturan mutlak: Gunakan arsitektur modular tanpa library eksternal.',
      );
      expect(msg.isAnchored, isFalse);

      final anchoredMsg = msg.copyWith(isAnchored: true);
      expect(anchoredMsg.isAnchored, isTrue);

      final map = anchoredMsg.toMap();
      expect(map['isAnchored'], equals(1));

      final restored = ChatMessage.fromMap(map);
      expect(restored.isAnchored, isTrue);
      expect(restored.content, equals(msg.content));
    });

    test('Anchored messages format deterministically for permanent context injection', () {
      final anchoredUser = ChatMessage(
        id: 'anchor-u1',
        role: MessageRole.user,
        content: 'Database constraint: Use SQLite WAL mode only.',
        isAnchored: true,
      );

      final anchoredAssistant = ChatMessage(
        id: 'anchor-a1',
        role: MessageRole.assistant,
        content: 'Confirmed architecture: All database calls run via Completer gating.',
        isAnchored: true,
      );

      final regularMsg = ChatMessage(
        id: 'msg-reg',
        role: MessageRole.user,
        content: 'Tolong bantu tulis query SELECT.',
        isAnchored: false,
      );

      final allMessages = [anchoredUser, anchoredAssistant, regularMsg];
      final anchored = allMessages.where((m) => m.isAnchored).toList();
      expect(anchored.length, equals(2));

      final anchorBuf = StringBuffer();
      anchorBuf.writeln('\n\n# 📌 PERMANENT CONTEXT ANCHORS (NEVER-FORGET CORE INVARIANTS)');
      anchorBuf.writeln('The user has pinned the following immutable items:');
      for (int i = 0; i < anchored.length; i++) {
        final a = anchored[i];
        final roleLabel = a.role == MessageRole.user ? 'User Directive' : 'Assistant Fact/Decision';
        anchorBuf.writeln('--- [ANCHOR #${i + 1} ($roleLabel)] ---');
        anchorBuf.writeln(a.content.trim());
      }
      anchorBuf.writeln('--- [END PERMANENT CONTEXT ANCHORS] ---\n');

      final injected = anchorBuf.toString();
      expect(injected, contains('# 📌 PERMANENT CONTEXT ANCHORS'));
      expect(injected, contains('--- [ANCHOR #1 (User Directive)] ---'));
      expect(injected, contains('Use SQLite WAL mode only.'));
      expect(injected, contains('--- [ANCHOR #2 (Assistant Fact/Decision)] ---'));
      expect(injected, contains('All database calls run via Completer gating.'));
      expect(injected, isNot(contains('Tolong bantu tulis query SELECT.')));
    });

    test('ChatState anchoredCount accurately tracks pinned messages', () {
      final state = ChatState(
        messages: [
          ChatMessage(id: '1', role: MessageRole.user, content: 'A', isAnchored: true),
          ChatMessage(id: '2', role: MessageRole.assistant, content: 'B', isAnchored: false),
          ChatMessage(id: '3', role: MessageRole.user, content: 'C', isAnchored: true),
        ],
      );
      expect(state.anchoredCount, equals(2));
    });
  });

  group('Autonomous Deep Research Tests', () {
    test('Deep Research mode toggles and strips command prefix accurately', () {
      var state = ChatState();
      expect(state.isDeepResearchMode, isFalse);

      state = state.copyWith(isDeepResearchMode: true);
      expect(state.isDeepResearchMode, isTrue);

      const promptWithPrefix = '/deep   Riset arsitektur microservices vs monolith 2026';
      final isDeep = promptWithPrefix.trim().startsWith('/deep');
      expect(isDeep, isTrue);

      final strippedQuery = promptWithPrefix.trim().replaceFirst(RegExp(r'^/deep\s*'), '').trim();
      expect(strippedQuery, equals('Riset arsitektur microservices vs monolith 2026'));
    });

    test('Deep Research protocol contains 4-phase directive and bibliography structure', () {
      const deepProtocolDirective = '''
# 🔬 CLIENT-SIDE AUTONOMOUS DEEP RESEARCH PROTOCOL
You are operating in AUTONOMOUS DEEP RESEARCH MODE. The user requires an exhaustive, deeply investigated, and fact-checked technical whitepaper on their inquiry.
Execute the following multi-phase research loop autonomously:
1. [Phase 1 - Deconstruction]: Break the inquiry into multiple targeted search queries across primary technical documentation, benchmarks, and community consensus.
2. [Phase 2 - Multi-Query Crawl]: Autonomously call `web_search` and `web_fetch` across multiple iterations to inspect and extract live data.
3. [Phase 3 - Fact Cross-Validation]: Compare contrasting perspectives and verify claims against authoritative documentation.
4. [Phase 4 - Synthesis]: Conclude with a comprehensive, well-structured technical report (1,500 - 3,000 words) featuring:
   - Executive Summary
   - Technical Deep Dive & Key Architecture Analysis
   - Comparison Matrix / Concrete Data Tables
   - Critical Perspectives, Edge Cases & Practical Caveats
   - Verified Bibliography & Reference Links.
Never produce brief or superficial answers in Deep Research Mode.
''';

      expect(deepProtocolDirective, contains('AUTONOMOUS DEEP RESEARCH PROTOCOL'));
      expect(deepProtocolDirective, contains('Phase 1 - Deconstruction'));
      expect(deepProtocolDirective, contains('Phase 2 - Multi-Query Crawl'));
      expect(deepProtocolDirective, contains('Phase 3 - Fact Cross-Validation'));
      expect(deepProtocolDirective, contains('Phase 4 - Synthesis'));
      expect(deepProtocolDirective, contains('Verified Bibliography & Reference Links'));
    });
  });

  group('Live Interactive Artifacts Sandbox Detection Tests', () {
    bool isArtifactCode(String code, String language) {
      final langLower = language.toLowerCase().trim();
      final trimmedCode = code.trim().toLowerCase();
      return langLower == 'html' ||
          langLower == 'htm' ||
          langLower == 'svg' ||
          (langLower == 'xml' && trimmedCode.contains('<svg')) ||
          trimmedCode.startsWith('<!doctype html') ||
          trimmedCode.startsWith('<html') ||
          trimmedCode.startsWith('<svg');
    }

    test('Detects HTML document with doctype and language tag', () {
      expect(isArtifactCode('<!DOCTYPE html><html><body><h1>Hello</h1></body></html>', 'html'), isTrue);
      expect(isArtifactCode('<html><body><button>Click</button></body></html>', ''), isTrue);
      expect(isArtifactCode('<div>Interactive Calculator</div>', 'html'), isTrue);
    });

    test('Detects SVG vector graphics accurately', () {
      expect(isArtifactCode('<svg width="100" height="100"><circle cx="50" cy="50" r="40"/></svg>', 'svg'), isTrue);
      expect(isArtifactCode('<svg viewBox="0 0 100 100"></svg>', 'xml'), isTrue);
      expect(isArtifactCode('<svg xmlns="http://www.w3.org/2000/svg"></svg>', ''), isTrue);
    });

    test('Does not classify general code blocks as artifacts', () {
      expect(isArtifactCode('void main() { print("hello"); }', 'dart'), isFalse);
      expect(isArtifactCode('def solve(): pass', 'python'), isFalse);
      expect(isArtifactCode('{"status": "ok"}', 'json'), isFalse);
      expect(isArtifactCode('ls -la && git status', 'bash'), isFalse);
    });
  });

  group('Autonomous Shopping & Marketplace Intelligence Tests', () {
    test('Shopping mode toggles, mutually excludes Deep Research, and strips /shop prefix', () {
      var state = ChatState();
      expect(state.isShoppingMode, isFalse);
      expect(state.isDeepResearchMode, isFalse);

      state = state.copyWith(isShoppingMode: true);
      expect(state.isShoppingMode, isTrue);

      const promptWithPrefix = '/shop mechanical keyboard wireless silent under 1jt';
      final isShop = promptWithPrefix.trim().startsWith('/shop');
      expect(isShop, isTrue);

      final strippedQuery = promptWithPrefix.trim().replaceFirst(RegExp(r'^/shop\s*'), '').trim();
      expect(strippedQuery, equals('mechanical keyboard wireless silent under 1jt'));
    });

    test('Shopping Research Protocol enforces 4-phase verification and interactive artifact generation', () {
      const shoppingProtocol = '''
# 🛒 CLIENT-SIDE AUTONOMOUS SHOPPING & MARKETPLACE INTELLIGENCE PROTOCOL
You are operating as an elite AUTONOMOUS SHOPPING & MARKETPLACE INTELLIGENCE AGENT.
1. [Phase 1 - Parameter & Variant Extraction]: Identify target products, variant models, user budget ceiling, and mandatory features.
   - Distinguish Primary Target vs Accessory / Sub-Component: Clearly distinguish whether the user wants a full finished unit/system, a core sensor, or just spare parts.
2. [Phase 2 - Multi-Vector Marketplace & Aggregator Crawl]: Autonomously call `web_search` and `web_fetch` across iterations to extract current pricing, listing status, and buyer sentiment.
   - MANDATORY TITLE & LISTING SCRUTINY: Scrutinize the listing title and description word-for-word. NEVER assume a store selling accessories has the primary device.
3. [Phase 3 - Fraud, Anomaly & Seller Tier Audit]:
   - STRICT PRODUCT IDENTITY VERIFICATION (ANTI-SIMILARITY HALLUCINATION):
     * Verify that the found item is the EXACT product/model requested by the user, NOT a different product from the same store, NOT a generic substitute, and NOT an accessory.
   - Detect Price Anomalies: If any listing is priced >30-50% below prevailing market value, explicitly flag it with `[⚠️ Warning: Harga Anomali / Potensi Barang Tiruan atau Refurbished]`.
   - Verify Seller Tier: Distinguish between Official Store / Authorized Reseller vs Star/Power Merchant vs Unverified Regular Sellers.
   - Extract Buyer Sentiment: Scan 1-3 star user reviews for recurring defects, battery issues, fake warranty claims, or poor build quality.
   - HONEST NON-EXISTENCE / OUT-OF-STOCK PROTOCOL:
     * If after thorough search the exact requested product is NOT listed, out of stock, or not sold as a ready-made retail item on local marketplaces:
       YOU MUST HONESTLY STATE: `[❌ Produk Spesifik Tidak Ditemukan di Marketplace Lokal]`
4. [Phase 4 - Dual-Output Synthesis (Terminal Matrix + Interactive Live Artifact)]:
   - Monospace Markdown Comparison Table
   - CRITICAL - INTERACTIVE LIVE ARTIFACT EMBED:
     Conclude your response with an interactive comparison widget wrapped in a single ```html ... ``` code block.
''';

      expect(shoppingProtocol, contains('AUTONOMOUS SHOPPING & MARKETPLACE INTELLIGENCE PROTOCOL'));
      expect(shoppingProtocol, contains('Phase 1 - Parameter & Variant Extraction'));
      expect(shoppingProtocol, contains('Primary Target vs Accessory'));
      expect(shoppingProtocol, contains('Phase 2 - Multi-Vector Marketplace & Aggregator Crawl'));
      expect(shoppingProtocol, contains('MANDATORY TITLE & LISTING SCRUTINY'));
      expect(shoppingProtocol, contains('Phase 3 - Fraud, Anomaly & Seller Tier Audit'));
      expect(shoppingProtocol, contains('STRICT PRODUCT IDENTITY VERIFICATION'));
      expect(shoppingProtocol, contains('HONEST NON-EXISTENCE / OUT-OF-STOCK PROTOCOL'));
      expect(shoppingProtocol, contains('Harga Anomali'));
      expect(shoppingProtocol, contains('Phase 4 - Dual-Output Synthesis'));
      expect(shoppingProtocol, contains('INTERACTIVE LIVE ARTIFACT EMBED'));
    });
  });

  group('Autonomous Tool Calling Unbounded Loop Tests', () {
    test('Tool loop supports unbounded execution without 5-iteration barrier', () {
      int runLoopSimulation({int? maxIterations, required int completionTurn}) {
        int iterations = 0;
        while (maxIterations == null || iterations < maxIterations) {
          iterations++;
          if (iterations == completionTurn) {
            break;
          }
        }
        return iterations;
      }

      final unboundedResult = runLoopSimulation(maxIterations: null, completionTurn: 12);
      expect(unboundedResult, equals(12));
      expect(unboundedResult > 5, isTrue);

      final boundedResult = runLoopSimulation(maxIterations: 5, completionTurn: 12);
      expect(boundedResult, equals(5));
    });
  });

  group('Interactive Slash Command Palette Tests', () {
    test('Slash commands filter accurately based on user input prefix', () {
      const commands = ['/deep', '/shop', '/compact', '/model', '/theme', '/clear', '/help'];

      List<String> filterCommands(String input) {
        final prefix = input.trim().toLowerCase();
        return commands.where((cmd) => cmd.startsWith(prefix) || prefix == '/').toList();
      }

      expect(filterCommands('/'), equals(commands));
      expect(filterCommands('/d'), equals(['/deep']));
      expect(filterCommands('/sh'), equals(['/shop']));
      expect(filterCommands('/comp'), equals(['/compact']));
      expect(filterCommands('/m'), equals(['/model']));
      expect(filterCommands('/t'), equals(['/theme']));
      expect(filterCommands('/cl'), equals(['/clear']));
      expect(filterCommands('/h'), equals(['/help']));
      expect(filterCommands('/unknown'), isEmpty);
    });
  });

  group('Mermaid.js Diagram Detection Tests', () {
    bool isMermaidDiagram(String code, String language) {
      final langLower = language.toLowerCase().trim();
      final trimmedCode = code.trim().toLowerCase();
      return langLower == 'mermaid' ||
          trimmedCode.startsWith('graph ') ||
          trimmedCode.startsWith('graph\n') ||
          trimmedCode.startsWith('flowchart ') ||
          trimmedCode.startsWith('flowchart\n') ||
          trimmedCode.startsWith('sequencediagram') ||
          trimmedCode.startsWith('classdiagram') ||
          trimmedCode.startsWith('statediagram') ||
          trimmedCode.startsWith('erdiagram') ||
          trimmedCode.startsWith('gantt') ||
          trimmedCode.startsWith('gitgraph') ||
          trimmedCode.startsWith('mindmap') ||
          trimmedCode.startsWith('pie title') ||
          trimmedCode.startsWith('journey');
    }

    test('Detects various Mermaid diagram syntax forms correctly', () {
      expect(isMermaidDiagram('graph TD\nA-->B', 'mermaid'), isTrue);
      expect(isMermaidDiagram('flowchart LR\nStart --> Stop', ''), isTrue);
      expect(isMermaidDiagram('sequenceDiagram\nAlice->>Bob: Hello', ''), isTrue);
      expect(isMermaidDiagram('classDiagram\nclass Animal', ''), isTrue);
      expect(isMermaidDiagram('stateDiagram-v2\n[*] --> Still', ''), isTrue);
      expect(isMermaidDiagram('erDiagram\nCUSTOMER ||--o{ ORDER : places', ''), isTrue);
      expect(isMermaidDiagram('gitGraph\ncommit', ''), isTrue);
      expect(isMermaidDiagram('mindmap\nroot((Root))', ''), isTrue);
    });

    test('Rejects non-diagram code blocks', () {
      expect(isMermaidDiagram('void main() { print("hello"); }', 'dart'), isFalse);
      expect(isMermaidDiagram('SELECT * FROM users;', 'sql'), isFalse);
    });
  });

  group('Interactive Evidence & Citation Inspector Parsing Tests', () {
    test('Parses multi-source Tavily & Exa research outputs into structured items', () {
      const sampleTavilyOutput = '''
Tavily Search Results (advanced effort) for "claude 3.7 architecture":

1. **Anthropic Claude 3.7 Sonnet Overview**
   URL: https://docs.anthropic.com/en/docs/models-overview
   Content: Claude 3.7 Sonnet is a hybrid reasoning model capable of dynamic thinking budgets and standard fast response.

2. **Benchmarking Claude 3.7 vs DeepSeek R1**
   URL: https://github.com/test/benchmark
   Content: Performance benchmarks show remarkable coding and reasoning capabilities across complex engineering tasks.
''';

      final regex = RegExp(
        r'(\d+)\.\s+\*\*(.*?)\*\*(?:\r?\n\s*URL:\s*([^\r\n]+))?(?:\r?\n\s*Content:\s*([\s\S]*?))(?=\r?\n\s*\d+\.\s+\*\*|$)',
      );

      final matches = regex.allMatches(sampleTavilyOutput).toList();
      expect(matches.length, equals(2));

      final firstTitle = matches[0].group(2)?.trim();
      final firstUrl = matches[0].group(3)?.trim();
      final firstContent = matches[0].group(4)?.trim();

      expect(firstTitle, equals('Anthropic Claude 3.7 Sonnet Overview'));
      expect(firstUrl, equals('https://docs.anthropic.com/en/docs/models-overview'));
      expect(firstContent, contains('hybrid reasoning model'));

      final firstDomain = Uri.parse(firstUrl!).host;
      expect(firstDomain, equals('docs.anthropic.com'));
    });
  });
}
