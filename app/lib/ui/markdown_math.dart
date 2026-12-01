import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:smart_latex/smart_latex.dart';

/// KaTeX-style math support for the app's Markdown surfaces.
///
/// The DSH web UI renders `$...$` / `$$...$$` through remark-math + KaTeX;
/// the Flutter chat used to show the raw TeX source. This file adds the same
/// delimiters to `flutter_markdown` and renders each formula with the bundled
/// KaTeX engine from `smart_latex` (KaTeX fonts and metrics included).
///
/// Supported delimiters:
///   $...$      inline
///   \(...\)    inline
///   $$...$$    display (also inline when it appears inside a paragraph)
///   \[...\]    display
const String kMathInlineTag = 'dsh-math-inline';
const String kMathBlockTag = 'dsh-math-block';

/// A drop-in `MarkdownBody` that understands LaTeX math.
class DshMarkdownBody extends StatelessWidget {
  const DshMarkdownBody({
    super.key,
    required this.data,
    this.selectable = false,
    this.styleSheet,
    this.onTapLink,
    this.softLineBreak = false,
    this.shrinkWrap = true,
  });

  final String data;
  final bool selectable;
  final MarkdownStyleSheet? styleSheet;
  final MarkdownTapLinkCallback? onTapLink;
  final bool softLineBreak;
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    return MarkdownBody(
      data: data,
      selectable: selectable,
      styleSheet: styleSheet,
      onTapLink: onTapLink,
      softLineBreak: softLineBreak,
      shrinkWrap: shrinkWrap,
      inlineSyntaxes: _kMathInlineSyntaxes,
      blockSyntaxes: _kMathBlockSyntaxes,
      builders: _kMathBuilders,
    );
  }
}

// ---------------------------------------------------------------------------
// Parsing
// ---------------------------------------------------------------------------

final List<md.InlineSyntax> _kMathInlineSyntaxes = <md.InlineSyntax>[
  _DollarDisplayInlineSyntax(),
  _BracketDisplayInlineSyntax(),
  _ParenInlineSyntax(),
  _DollarInlineSyntax(),
];

final List<md.BlockSyntax> _kMathBlockSyntaxes = <md.BlockSyntax>[
  _MathBlockSyntax.dollar(),
  _MathBlockSyntax.bracket(),
];

final Map<String, MarkdownElementBuilder> _kMathBuilders =
    <String, MarkdownElementBuilder>{
  kMathInlineTag: _MathInlineBuilder(),
  kMathBlockTag: _MathBlockBuilder(),
};

bool _isEscaped(String source, int index) {
  var slashes = 0;
  for (var i = index - 1; i >= 0 && source.codeUnitAt(i) == 0x5c; i--) {
    slashes++;
  }
  return slashes.isOdd;
}

/// Shared inline-syntax plumbing.
///
/// `InlineSyntax.tryMatch` always consumes the match when `onMatch` returns
/// true, so validity must be encoded in the regular expression; otherwise a
/// rejected candidate would stall the parser at the same offset.
abstract class _MathInlineSyntaxBase extends md.InlineSyntax {
  _MathInlineSyntaxBase(super.pattern, {required this.display});

  final bool display;

  /// The opening delimiter, used for escape and `$$` boundary checks.
  String get opening;

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final pos = startMatchPos ?? parser.pos;
    if (_isEscaped(parser.source, pos)) return false;
    if (opening.length == 1 &&
        opening == r'$' &&
        pos > 0 &&
        parser.source.codeUnitAt(pos - 1) == 0x24) {
      // Do not start a single-$ span on the second dollar of `$$`.
      return false;
    }
    return super.tryMatch(parser, startMatchPos);
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final raw = match[0] ?? '';
    var tex = match.group(1)?.trim() ?? '';
    if (tex.isEmpty) {
      // `$$$$`, `\(\)`: keep the raw source instead of rendering nothing.
      parser.addNode(md.Text(raw));
      return true;
    }

    // Sanitize the same way SmartLatexText/SmartMath do so a formula that is
    // unsupported by the KaTeX engine falls back to readable text, not a
    // broken box.
    tex = sanitizeLatex(tex);
    final element = md.Element.withTag(kMathInlineTag)
      ..attributes['display'] = display ? 'true' : 'false'
      ..attributes['tex'] = tex;
    parser.addNode(element);
    return true;
  }
}

/// `$...$` — inline dollar math.
///
/// The pattern encodes the remark-math/pandoc currency rules: the opening `$`
/// is followed by a non-space, the closing `$` is preceded by a non-space and
/// is not followed by a digit. That keeps `$5 and $10` literal and still lets
/// a real formula later on the line be found.
class _DollarInlineSyntax extends _MathInlineSyntaxBase {
  _DollarInlineSyntax()
      : super(r'\$(?![\s$])([^\n$]*?[^\s$])\$(?!\d)', display: false);

  @override
  String get opening => r'$';
}

/// `$$...$$` — display math inside a paragraph (line-leading blocks are
/// handled by `_MathBlockSyntax`).
class _DollarDisplayInlineSyntax extends _MathInlineSyntaxBase {
  _DollarDisplayInlineSyntax()
      : super(r'\$\$([\s\S]*?)\$\$', display: true);

  @override
  String get opening => r'$$';
}

/// `\(...\)` — inline TeX-style math.
class _ParenInlineSyntax extends _MathInlineSyntaxBase {
  _ParenInlineSyntax() : super(r'\\\(([\s\S]+?)\\\)', display: false);

  @override
  String get opening => r'\(';
}

/// `\[...\]` — display TeX-style math inside a paragraph.
class _BracketDisplayInlineSyntax extends _MathInlineSyntaxBase {
  _BracketDisplayInlineSyntax()
      : super(r'\\\[([\s\S]+?)\\\]', display: true);

  @override
  String get opening => r'\[';
}

/// Block `$$` / `\[` math at the start of a line.
///
/// The closing delimiter is located before any line is consumed, so an
/// unterminated formula returns `null` and leaves the surrounding prose
/// intact.
class _MathBlockSyntax extends md.BlockSyntax {
  _MathBlockSyntax({
    required this.open,
    required this.close,
    required this.display,
  }) : pattern = RegExp('^ {0,3}${RegExp.escape(open)}');

  factory _MathBlockSyntax.dollar() =>
      _MathBlockSyntax(open: r'$$', close: r'$$', display: true);

  factory _MathBlockSyntax.bracket() =>
      _MathBlockSyntax(open: r'\[', close: r'\]', display: true);

  final String open;
  final String close;
  final bool display;

  @override
  final RegExp pattern;

  @override
  md.Node? parse(md.BlockParser parser) {
    final raw = parser.current.content;
    final body = raw.trimLeft();
    if (raw.length - body.length > 3 || !body.startsWith(open)) return null;

    final trimmedEnd = body.trimRight();

    // Single-line form: $$x^2$$ / \[x^2\].
    if (trimmedEnd.length > open.length + close.length &&
        trimmedEnd.endsWith(close)) {
      final inner = trimmedEnd.substring(
        open.length,
        trimmedEnd.length - close.length,
      );
      if (inner.trim().isNotEmpty) {
        parser.advance();
        return _mathBlockNode(inner);
      }
    }

    // Multi-line form. Collect lines without advancing until the closing
    // delimiter is confirmed.
    final buffer = <String>[];
    final afterOpen = body.substring(open.length);
    if (afterOpen.trim().isNotEmpty) {
      buffer.add(afterOpen.trimRight());
    }

    var closeAhead = -1;
    for (var ahead = 1;; ahead++) {
      final line = parser.peek(ahead);
      if (line == null) break;
      final text = line.content.trimRight();
      if (text == close) {
        closeAhead = ahead;
        break;
      }
      if (text.endsWith(close)) {
        final beforeClose = text.substring(0, text.length - close.length);
        if (beforeClose.trim().isNotEmpty) buffer.add(beforeClose);
        closeAhead = ahead;
        break;
      }
      buffer.add(line.content);
    }

    if (closeAhead == -1) return null;
    for (var i = 0; i <= closeAhead; i++) {
      parser.advance();
    }
    final tex = buffer.join('\n').trim();
    if (tex.isEmpty) return null;
    return _mathBlockNode(tex);
  }

  md.Node _mathBlockNode(String tex) {
    final clean = sanitizeLatex(tex);
    // No children: a text child would make flutter_markdown open an inline
    // element for the block tag (which leaves `_inlines` unbalanced).
    return md.Element.withTag(kMathBlockTag)
      ..attributes['display'] = display ? 'true' : 'false'
      ..attributes['tex'] = clean;
  }
}

// ---------------------------------------------------------------------------
// Rendering
// ---------------------------------------------------------------------------

TextStyle _baseMathStyle(
  BuildContext context,
  TextStyle? preferredStyle,
  TextStyle? parentStyle,
) {
  return parentStyle ??
      preferredStyle ??
      DefaultTextStyle.of(context).style;
}

TextStyle _mathTextStyle(TextStyle base) => TextStyle(
      fontSize: base.fontSize,
      color: base.color,
    );

Widget _mathError(
  BuildContext context,
  String expression,
  bool display,
  TextStyle style,
) {
  final raw = display ? '\$\$$expression\$\$' : '\$$expression\$';
  return Text(raw, style: style);
}

class _MathInlineBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final tex = element.attributes['tex'] ?? element.textContent;
    if (tex.trim().isEmpty) return null;
    final display = element.attributes['display'] == 'true';
    final base = _baseMathStyle(context, preferredStyle, parentStyle);
    final math = SmartMath(
      tex,
      display: display,
      style: _mathTextStyle(base),
      textScaler: MediaQuery.textScalerOf(context),
      scrollable: false,
      errorBuilder: (context, expression) =>
          _mathError(context, expression, display, base),
    );
    return Text.rich(
      TextSpan(
        children: <InlineSpan>[
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: math,
          ),
        ],
      ),
    );
  }
}

class _MathBlockBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final tex = element.attributes['tex'] ?? element.textContent;
    if (tex.trim().isEmpty) return null;
    final base = _baseMathStyle(context, preferredStyle, parentStyle);
    final math = SmartMath(
      tex,
      display: true,
      style: _mathTextStyle(base),
      textScaler: MediaQuery.textScalerOf(context),
      scrollable: false,
      errorBuilder: (context, expression) =>
          _mathError(context, expression, true, base),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          if (!width.isFinite) return Center(child: math);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: width),
              child: Center(child: math),
            ),
          );
        },
      ),
    );
  }
}
