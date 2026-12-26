/// Preprocessor that converts comprehensive LaTeX math notation, symbols, and formulas
/// into clean, readable Unicode representations suitable for terminal CLI markdown.
class LatexMarkdownPreprocessor {
  LatexMarkdownPreprocessor._();

  /// Process markdown text to replace raw LaTeX commands and delimiters with clean Unicode symbols.
  /// Content inside code blocks (fenced ``` or inline `) is strictly preserved.
  static String process(String text) {
    if (text.isEmpty) return text;

    // Fast check: if no backslash, dollar sign, or brackets, nothing to process
    if (!text.contains(r'\') && !text.contains(r'$')) {
      return text;
    }

    // Split text into code blocks, artifacts, and normal text blocks to avoid modifying code/artifacts
    final pattern = RegExp(
      r'(<(?:antArtifact|artifact)\b[^>]*>[\s\S]*?<\/(?:antArtifact|artifact)>|`{3,}[\s\S]*?`{3,}|`[^`\n]+`)',
      caseSensitive: false,
    );
    final matches = pattern.allMatches(text);

    if (matches.isEmpty) {
      return _processText(text);
    }

    final buffer = StringBuffer();
    int lastEnd = 0;

    for (final match in matches) {
      if (match.start > lastEnd) {
        buffer.write(_processText(text.substring(lastEnd, match.start)));
      }
      // Preserve code block as-is
      buffer.write(match.group(0));
      lastEnd = match.end;
    }

    if (lastEnd < text.length) {
      buffer.write(_processText(text.substring(lastEnd)));
    }

    return buffer.toString();
  }

  static String _processText(String input) {
    var s = input;

    // 1. Convert display math blocks: \[ ... \] and $$ ... $$
    s = s.replaceAllMapped(RegExp(r'\\\[([\s\S]*?)\\\]'), (m) {
      final inner = m.group(1)?.trim() ?? '';
      return '\n$inner\n';
    });

    s = s.replaceAllMapped(RegExp(r'\$\$([\s\S]*?)\$\$'), (m) {
      final inner = m.group(1)?.trim() ?? '';
      return '\n$inner\n';
    });

    // 2. Convert inline math blocks: \( ... \)
    s = s.replaceAllMapped(RegExp(r'\\\(([\s\S]*?)\\\)'), (m) {
      return m.group(1)?.trim() ?? '';
    });

    // 3. LaTeX Spacing: \quad, \qquad, \enspace, \, \;, \:, \!, ~
    s = s.replaceAll(r'\qquad', '  ');
    s = s.replaceAll(r'\quad', ' ');
    s = s.replaceAll(r'\enspace', ' ');
    s = s.replaceAll(r'\,', ' ');
    s = s.replaceAll(r'\;', ' ');
    s = s.replaceAll(r'\:', ' ');
    s = s.replaceAll(r'\!', '');
    s = s.replaceAll(RegExp(r'\\hspace\{[^}]*\}'), ' ');

    // 4. Sizing & Delimiter wrappers: \left( ... \right), etc.
    s = s.replaceAll(RegExp(r'\\left\(\s*'), '(');
    s = s.replaceAll(RegExp(r'\s*\\right\)'), ')');
    s = s.replaceAll(RegExp(r'\\left\[\s*'), '[');
    s = s.replaceAll(RegExp(r'\s*\\right\]'), ']');
    s = s.replaceAll(RegExp(r'\\left\\\{\s*'), '{');
    s = s.replaceAll(RegExp(r'\s*\\right\\\}'), '}');
    s = s.replaceAll(RegExp(r'\\left\|\s*'), '|');
    s = s.replaceAll(RegExp(r'\s*\\right\|'), '|');
    s = s.replaceAll(r'\left.', '');
    s = s.replaceAll(r'\right.', '');
    s = s.replaceAll(r'\langle', '⟨');
    s = s.replaceAll(r'\rangle', '⟩');
    s = s.replaceAll(r'\lfloor', '⌊');
    s = s.replaceAll(r'\rfloor', '⌋');
    s = s.replaceAll(r'\lceil', '⌈');
    s = s.replaceAll(r'\rceil', '⌉');
    s = s.replaceAll(r'\vert', '|');
    s = s.replaceAll(r'\Vert', '‖');

    // 5. Blackboard bold & Calligraphic: \mathbb{R} -> ℝ, \mathcal{O} -> O
    const blackboard = {
      'R': 'ℝ',
      'C': 'ℂ',
      'N': 'ℕ',
      'Z': 'ℤ',
      'Q': 'ℚ',
      'P': 'ℙ',
      'E': '𝔼',
    };
    s = s.replaceAllMapped(RegExp(r'\\mathbb\{([A-Za-z])\}'), (m) {
      final char = m.group(1) ?? '';
      return blackboard[char] ?? char;
    });
    s = s.replaceAllMapped(RegExp(r'\\(?:mathcal|mathscr)\{([A-Za-z])\}'), (m) => m.group(1) ?? '');

    // 7. Roots: \sqrt[3]{x} -> ∛(x), \sqrt{x} -> √(x)
    s = s.replaceAllMapped(RegExp(r'\\sqrt\[3\]\{([^}]+)\}'), (m) => '∛(${m.group(1)})');
    s = s.replaceAllMapped(RegExp(r'\\sqrt\[4\]\{([^}]+)\}'), (m) => '∜(${m.group(1)})');
    s = s.replaceAllMapped(RegExp(r'\\sqrt\{([^}]+)\}'), (m) => '√(${m.group(1)})');
    s = s.replaceAll(r'\sqrt', '√');

    // 8. Fractions: \frac{a}{b}, \dfrac{a}{b}, \tfrac{a}{b}
    s = s.replaceAllMapped(
      RegExp(r'\\(?:frac|dfrac|tfrac)\{([^{}]+)\}\{([^{}]+)\}'),
      (m) {
        final num = m.group(1)?.trim() ?? '';
        final den = m.group(2)?.trim() ?? '';
        final numStr = (num.contains('+') || num.contains('-')) ? '($num)' : num;
        final denStr = (den.contains('+') || den.contains('-')) ? '($den)' : den;
        return '$numStr/$denStr';
      },
    );

    // 9. Convert LaTeX arrows
    s = s.replaceAll(RegExp(r'\\(?:rightarrow|to|longrightarrow)'), '→');
    s = s.replaceAll(RegExp(r'\\(?:leftarrow|gets|longleftarrow)'), '←');
    s = s.replaceAll(RegExp(r'\\(?:leftrightarrow|longleftrightarrow)'), '↔');
    s = s.replaceAll(RegExp(r'\\(?:Rightarrow|implies|Longrightarrow)'), '⇒');
    s = s.replaceAll(RegExp(r'\\(?:Leftarrow|Longleftarrow)'), '⇐');
    s = s.replaceAll(RegExp(r'\\(?:Leftrightarrow|iff|Longleftrightarrow)'), '⇔');
    s = s.replaceAll(r'\uparrow', '↑');
    s = s.replaceAll(r'\downarrow', '↓');
    s = s.replaceAll(r'\updownarrow', '↕');
    s = s.replaceAll(r'\nearrow', '↗');
    s = s.replaceAll(r'\searrow', '↘');
    s = s.replaceAll(r'\swarrow', '↙');
    s = s.replaceAll(r'\nwarrow', '↖');
    s = s.replaceAll(r'\mapsto', '↦');
    s = s.replaceAll(r'\hookrightarrow', '↪');

    // Dots & primes
    s = s.replaceAll(RegExp(r'\\(?:dots|cdots|ldots)'), '…');
    s = s.replaceAll(r'\vdots', '⋮');
    s = s.replaceAll(r'\ddots', '⋱');
    s = s.replaceAll(r'\prime\prime', '″');
    s = s.replaceAll(r'\prime', '′');

    // Accents: \vec{v} -> v⃗
    s = s.replaceAllMapped(RegExp(r'\\vec\{([A-Za-z0-9])\}'), (m) => '${m.group(1)}⃗');
    s = s.replaceAllMapped(RegExp(r'\\hat\{([A-Za-z0-9])\}'), (m) => '${m.group(1)}̂');
    s = s.replaceAllMapped(RegExp(r'\\bar\{([A-Za-z0-9])\}'), (m) => '${m.group(1)}̄');
    s = s.replaceAllMapped(RegExp(r'\\dot\{([A-Za-z0-9])\}'), (m) => '${m.group(1)}̇');
    s = s.replaceAllMapped(RegExp(r'\\ddot\{([A-Za-z0-9])\}'), (m) => '${m.group(1)}̈');

    // 10. Common mathematical operators and relational symbols
    s = s.replaceAll(r'\times', '×');
    s = s.replaceAll(r'\cdot', '·');
    s = s.replaceAll(r'\div', '÷');
    s = s.replaceAll(r'\pm', '±');
    s = s.replaceAll(r'\mp', '∓');
    s = s.replaceAll(r'\ast', '*');
    s = s.replaceAll(r'\star', '★');
    s = s.replaceAll(r'\bullet', '•');
    s = s.replaceAll(r'\circ', '°');
    s = s.replaceAll(r'^\circ', '°');
    s = s.replaceAll(r'\degree', '°');

    s = s.replaceAll(r'\approx', '≈');
    s = s.replaceAll(r'\equiv', '≡');
    s = s.replaceAll(r'\simeq', '≃');
    s = s.replaceAll(r'\cong', '≅');
    s = s.replaceAll(r'\sim', '∼');
    s = s.replaceAll(r'\propto', '∝');
    s = s.replaceAll(r'\parallel', '∥');
    s = s.replaceAll(r'\perp', '⟂');

    s = s.replaceAll(RegExp(r'\\(?:neq|ne)'), '≠');
    s = s.replaceAll(RegExp(r'\\(?:leq|le)'), '≤');
    s = s.replaceAll(RegExp(r'\\(?:geq|ge)'), '≥');
    s = s.replaceAll(r'\ll', '≪');
    s = s.replaceAll(r'\gg', '≫');

    s = s.replaceAll(r'\infty', '∞');
    s = s.replaceAll(r'\partial', '∂');
    s = s.replaceAll(r'\nabla', '∇');
    s = s.replaceAll(r'\sum', '∑');
    s = s.replaceAll(r'\prod', '∏');
    s = s.replaceAll(r'\iint', '∬');
    s = s.replaceAll(r'\iiint', '∭');
    s = s.replaceAll(r'\oint', '∮');
    s = s.replaceAll(r'\int', '∫');
    s = s.replaceAll(r'\angle', '∠');
    s = s.replaceAll(r'\hbar', 'ħ');

    // Set theory & logic
    s = s.replaceAll(r'\in', '∈');
    s = s.replaceAll(r'\notin', '∉');
    s = s.replaceAll(r'\ni', '∋');
    s = s.replaceAll(r'\subset', '⊂');
    s = s.replaceAll(r'\subseteq', '⊆');
    s = s.replaceAll(r'\supset', '⊃');
    s = s.replaceAll(r'\supseteq', '⊇');
    s = s.replaceAll(r'\cup', '∪');
    s = s.replaceAll(r'\cap', '∩');
    s = s.replaceAll(r'\setminus', r'\');
    s = s.replaceAll(RegExp(r'\\(?:emptyset|varnothing)'), '∅');
    s = s.replaceAll(r'\forall', '∀');
    s = s.replaceAll(r'\exists', '∃');
    s = s.replaceAll(r'\nexists', '∄');
    s = s.replaceAll(RegExp(r'\\(?:land|wedge)'), '∧');
    s = s.replaceAll(RegExp(r'\\(?:lor|vee)'), '∨');
    s = s.replaceAll(RegExp(r'\\(?:neg|lnot)'), '¬');

    // 11. Greek letters (uppercase & lowercase)
    s = s.replaceAll(RegExp(r'\\Gamma(?:\s+(?=[A-Za-z0-9])|\b)'), 'Γ');
    s = s.replaceAll(RegExp(r'\\Delta(?:\s+(?=[A-Za-z0-9])|\b)'), 'Δ');
    s = s.replaceAll(RegExp(r'\\Theta(?:\s+(?=[A-Za-z0-9])|\b)'), 'Θ');
    s = s.replaceAll(RegExp(r'\\Lambda(?:\s+(?=[A-Za-z0-9])|\b)'), 'Λ');
    s = s.replaceAll(RegExp(r'\\Xi(?:\s+(?=[A-Za-z0-9])|\b)'), 'Ξ');
    s = s.replaceAll(RegExp(r'\\Pi(?:\s+(?=[A-Za-z0-9])|\b)'), 'Π');
    s = s.replaceAll(RegExp(r'\\Sigma(?:\s+(?=[A-Za-z0-9])|\b)'), 'Σ');
    s = s.replaceAll(RegExp(r'\\Upsilon(?:\s+(?=[A-Za-z0-9])|\b)'), 'Υ');
    s = s.replaceAll(RegExp(r'\\Phi(?:\s+(?=[A-Za-z0-9])|\b)'), 'Φ');
    s = s.replaceAll(RegExp(r'\\Psi(?:\s+(?=[A-Za-z0-9])|\b)'), 'Ψ');
    s = s.replaceAll(RegExp(r'\\(?:Omega|ohm)(?:\s+(?=[A-Za-z0-9])|\b)'), 'Ω');

    s = s.replaceAll(RegExp(r'\\alpha(?:\s+(?=[A-Za-z0-9])|\b)'), 'α');
    s = s.replaceAll(RegExp(r'\\beta(?:\s+(?=[A-Za-z0-9])|\b)'), 'β');
    s = s.replaceAll(RegExp(r'\\gamma(?:\s+(?=[A-Za-z0-9])|\b)'), 'γ');
    s = s.replaceAll(RegExp(r'\\delta(?:\s+(?=[A-Za-z0-9])|\b)'), 'δ');
    s = s.replaceAll(RegExp(r'\\(?:epsilon|varepsilon)(?:\s+(?=[A-Za-z0-9])|\b)'), 'ε');
    s = s.replaceAll(RegExp(r'\\zeta(?:\s+(?=[A-Za-z0-9])|\b)'), 'ζ');
    s = s.replaceAll(RegExp(r'\\eta(?:\s+(?=[A-Za-z0-9])|\b)'), 'η');
    s = s.replaceAll(RegExp(r'\\(?:theta|vartheta)(?:\s+(?=[A-Za-z0-9])|\b)'), 'θ');
    s = s.replaceAll(RegExp(r'\\iota(?:\s+(?=[A-Za-z0-9])|\b)'), 'ι');
    s = s.replaceAll(RegExp(r'\\kappa(?:\s+(?=[A-Za-z0-9])|\b)'), 'κ');
    s = s.replaceAll(RegExp(r'\\lambda(?:\s+(?=[A-Za-z0-9])|\b)'), 'λ');
    s = s.replaceAll(RegExp(r'\\(?:mu|micro)(?:\s+(?=[A-Za-z0-9])|\b)'), 'µ');
    s = s.replaceAll(RegExp(r'\\nu(?:\s+(?=[A-Za-z0-9])|\b)'), 'ν');
    s = s.replaceAll(RegExp(r'\\xi(?:\s+(?=[A-Za-z0-9])|\b)'), 'ξ');
    s = s.replaceAll(RegExp(r'\\(?:pi|varpi)(?:\s+(?=[A-Za-z0-9])|\b)'), 'π');
    s = s.replaceAll(RegExp(r'\\(?:rho|varrho)(?:\s+(?=[A-Za-z0-9])|\b)'), 'ρ');
    s = s.replaceAll(RegExp(r'\\(?:sigma|varsigma)(?:\s+(?=[A-Za-z0-9])|\b)'), 'σ');
    s = s.replaceAll(RegExp(r'\\tau(?:\s+(?=[A-Za-z0-9])|\b)'), 'τ');
    s = s.replaceAll(RegExp(r'\\upsilon(?:\s+(?=[A-Za-z0-9])|\b)'), 'υ');
    s = s.replaceAll(RegExp(r'\\(?:phi|varphi)(?:\s+(?=[A-Za-z0-9])|\b)'), 'φ');
    s = s.replaceAll(RegExp(r'\\chi(?:\s+(?=[A-Za-z0-9])|\b)'), 'χ');
    s = s.replaceAll(RegExp(r'\\psi(?:\s+(?=[A-Za-z0-9])|\b)'), 'ψ');
    s = s.replaceAll(RegExp(r'\\omega(?:\s+(?=[A-Za-z0-9])|\b)'), 'ω');

    // Math standard functions (strip leading backslash): \sin, \cos, \ln, \log, \exp, etc.
    s = s.replaceAllMapped(
      RegExp(r'\\(sin|cos|tan|sec|csc|cot|arcsin|arccos|arctan|sinh|cosh|tanh|ln|log|exp|det|dim|ker|deg|gcd|min|max|sup|inf|lim)\b'),
      (m) => m.group(1)!,
    );

    // 12. Convert text wrappers like \text{...}, \mathrm{...}, \mathbf{...}, \mathit{...}, etc.
    s = s.replaceAllMapped(
      RegExp(
          r'\\(?:text|mathrm|mathbf|mathit|mathnormal|textbf|textit|textnormal|texttt|operatorname|boldsymbol|bm)\{([^}]+)\}'),
      (m) => m.group(1) ?? '',
    );

    // 12. Common superscripts
    const superscripts = {
      '0': '⁰',
      '1': '¹',
      '2': '²',
      '3': '³',
      '4': '⁴',
      '5': '⁵',
      '6': '⁶',
      '7': '⁷',
      '8': '⁸',
      '9': '⁹',
      '+': '⁺',
      '-': '⁻',
      '=': '⁼',
      '(': '⁽',
      ')': '⁾',
      'n': 'ⁿ',
      'i': 'ⁱ',
      'x': 'ˣ',
      'y': 'ʸ',
      'k': 'ᵏ',
      't': 'ᵗ',
      'm': 'ᵐ',
      'a': 'ᵃ',
      'b': 'ᵇ',
      'c': 'ᶜ',
    };

    s = s.replaceAllMapped(RegExp(r'\^\{([^}]+)\}'), (m) {
      final inner = m.group(1)?.trim() ?? '';
      final canConvertAll = inner.split('').every((c) => superscripts.containsKey(c));
      if (canConvertAll && inner.isNotEmpty) {
        return inner.split('').map((c) => superscripts[c]!).join('');
      }
      return '^$inner';
    });

    s = s.replaceAllMapped(RegExp(r'\^([0-9nix+\-])'), (m) {
      final char = m.group(1) ?? '';
      return superscripts[char] ?? '^$char';
    });

    // 14. Subscripts cleanup: V_{CC} -> V_CC, R_{pullup} -> R_pullup, C_{1} -> C_1
    s = s.replaceAllMapped(RegExp(r'_\{([^}]+)\}'), (m) {
      return '_${m.group(1)?.trim()}';
    });

    // 14. Clean up inline LaTeX math delimiter: $...$
    s = s.replaceAllMapped(RegExp(r'(?<!\$)\$(?!\$)(.*?)(?<!\$)\$(?!\$)'), (m) {
      final content = m.group(1)?.trim() ?? '';
      if (content.isEmpty || content.contains('\n')) {
        return m.group(0)!;
      }
      return content;
    });

    return s;
  }
}
