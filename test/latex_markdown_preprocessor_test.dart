import 'package:flutter_test/flutter_test.dart';
import 'package:chat_llm/core/utils/latex_markdown_preprocessor.dart';

void main() {
  group('LatexMarkdownPreprocessor Tests', () {
    test('converts rightarrow to unicode arrow', () {
      const input = r'solder $\rightarrow$ uji di motor $\rightarrow$ meledak/ ngawur';
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, 'solder → uji di motor → meledak/ ngawur');
    });

    test('converts sequence D1 rightarrow D2', () {
      const input = r'logika D1 $\rightarrow$ D2 $\rightarrow$ D3 $\rightarrow$ D4 ini dari nalar murni';
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, 'logika D1 → D2 → D3 → D4 ini dari nalar murni');
    });

    test('converts text units and subscripts', () {
      const input = r'kaki pin MCU saat itu paling cuma sebesar $V_{OL}$ (sekitar $0.1\text{V} - 0.2\text{V}$ saja)';
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, 'kaki pin MCU saat itu paling cuma sebesar V_OL (sekitar 0.1V - 0.2V saja)');
    });

    test('converts superscripts like I^2C', () {
      const input = r'penemu asli protokol $I^2C$ (diciptakan tahun 1982)';
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, 'penemu asli protokol I²C (diciptakan tahun 1982)');
    });

    test('converts display math brackets and parentheses', () {
      const input = r'Formula: \[ f = \frac{1}{2\pi RC} \] and inline \( V_{CC} = 5\text{V} \)';
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, contains('f = 1/2πRC'));
      expect(output, contains('V_CC = 5V'));
    });

    test('converts double dollar display math', () {
      const input = r'Diberikan rumus: $$ V = I \times R $$ dalam sirkuit';
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, contains('V = I × R'));
      expect(output, isNot(contains(r'$$')));
    });

    test('converts roots and delimiters', () {
      const input = r'Kalkulasi: $\sqrt{x^2 + y^2}$ dan $\sqrt[3]{8}$ serta $\left( a + b \right)$';
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, contains('√(x² + y²)'));
      expect(output, contains('∛(8)'));
      expect(output, contains('(a + b)'));
    });

    test('converts electronics formulas with parallel, omega, and micro', () {
      const input = r'Total: $R_1 \parallel R_2$, nilai $10\text{k}\Omega$, waktu $\tau = 100\mu\text{s}$';
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, contains('R_1 ∥ R_2'));
      expect(output, contains('10kΩ'));
      expect(output, contains('τ = 100µs'));
    });

    test('converts math functions, calculus, and set theory', () {
      const input = r'Definisi: $\forall x \in \mathbb{R}$, $\sin^2(\theta) + \cos^2(\theta) = 1$, dan $\int_{0}^{\infty} e^{-x} dx = 1$';
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, contains('∀ x ∈ ℝ'));
      expect(output, contains('sin²(θ) + cos²(θ) = 1'));
      expect(output, contains('∫_0^∞ e⁻ˣ dx = 1'));
    });

    test('preserves code blocks unchanged', () {
      const input = "Normal: \$\\rightarrow\$\n```dart\nString path = '\\rightarrow';\n```\nAfter: \$\\rightarrow\$";
      final output = LatexMarkdownPreprocessor.process(input);
      expect(output, contains('Normal: →'));
      expect(output, contains(r"String path = '\rightarrow';"));
      expect(output, contains('After: →'));
    });
  });
}
