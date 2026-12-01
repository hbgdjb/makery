import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_latex/smart_latex.dart';

import 'package:dsh_mobile/ui/markdown_math.dart';

Widget _host(String data, {bool selectable = true, double textScale = 1.0}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: DshMarkdownBody(data: data, selectable: selectable),
      ),
    ),
  );
}

List<SmartMath> _mathWidgets(WidgetTester tester) {
  return tester.widgetList<SmartMath>(find.byType(SmartMath)).toList();
}

bool _richTextContains(WidgetTester tester, String needle) {
  for (final widget in tester.widgetList<SelectableText>(
    find.byType(SelectableText),
  )) {
    if (widget.textSpan?.toPlainText().contains(needle) ?? false) {
      return true;
    }
  }
  for (final widget in tester.widgetList<Text>(find.byType(Text))) {
    final text = widget.data ?? widget.textSpan?.toPlainText() ?? '';
    if (text.contains(needle)) return true;
  }
  for (final widget in tester.widgetList<RichText>(find.byType(RichText))) {
    if (widget.text.toPlainText().contains(needle)) return true;
  }
  return false;
}

void main() {
  testWidgets('renders inline dollar math next to prose', (tester) async {
    await tester.pumpWidget(_host(r'质能关系是 $E=mc^2$，很简单。'));
    final math = _mathWidgets(tester);
    expect(math, hasLength(1));
    expect(math.single.display, isFalse);
    expect(_richTextContains(tester, '质能关系是'), isTrue);
    expect(_richTextContains(tester, '，很简单。'), isTrue);
    // Inline math must merge into the surrounding paragraph, not split it
    // into separate blocks.
    final paragraph = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((widget) => widget.textSpan?.toPlainText() ?? '')
        .where((text) => text.contains('质能关系是'))
        .toList();
    expect(paragraph, hasLength(1));
    expect(paragraph.single.contains('，很简单。'), isTrue);
  });

  testWidgets('renders display math blocks', (tester) async {
    await tester.pumpWidget(
      _host(r'''前文

$$E=mc^2$$

后文'''),
    );
    final math = _mathWidgets(tester);
    expect(math, hasLength(1));
    expect(math.single.display, isTrue);
    expect(_richTextContains(tester, '后文'), isTrue);
  });

  testWidgets('renders tex-style delimiters', (tester) async {
    await tester.pumpWidget(
      _host(r'''行内 \(a+b\) 和块级：
\[
\int_0^1 x^2\,dx
\]'''),
    );
    final math = _mathWidgets(tester);
    expect(math, hasLength(2));
    expect(math.where((item) => item.display), hasLength(1));
  });

  testWidgets('does not treat currency as math', (tester) async {
    await tester.pumpWidget(_host(r'价格是 $20 和 $30，不含税。'));
    expect(_mathWidgets(tester), isEmpty);
    expect(_richTextContains(tester, r'$20 和 $30'), isTrue);
  });

  testWidgets('escaped dollars stay literal', (tester) async {
    await tester.pumpWidget(_host(r'转义 \$99 不是公式。'));
    expect(_mathWidgets(tester), isEmpty);
    expect(_richTextContains(tester, r'$99'), isTrue);
  });

  testWidgets('code fences are not parsed as math', (tester) async {
    await tester.pumpWidget(
      _host(r'''```tex
$$\frac{1}{2}$$
```''' ),
    );
    expect(_mathWidgets(tester), isEmpty);
    expect(_richTextContains(tester, r'\frac{1}{2}'), isTrue);
  });

  testWidgets('malformed tex does not throw', (tester) async {
    await tester.pumpWidget(_host(r'invalid: $\frac{$ here'));
    expect(tester.takeException(), isNull);
    // It either repairs or falls back to the raw source; both are acceptable.
    expect(find.byType(SmartMath), findsAny);
  });

  testWidgets('unclosed display block keeps following prose', (tester) async {
    await tester.pumpWidget(
      _host(r'''$$
x^2
没有闭合

后续正文'''),
    );
    expect(_mathWidgets(tester), isEmpty);
    expect(_richTextContains(tester, '后续正文'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('supports 1.3x text scaling', (tester) async {
    await tester.pumpWidget(
      _host(r'放大后仍是 $x^2$ 公式。', textScale: 1.3),
    );
    expect(_mathWidgets(tester), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('link taps pass through the wrapper', (tester) async {
    String? href;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DshMarkdownBody(
            data: '[mmexport.png](mmexport.png)',
            selectable: true,
            onTapLink: (text, link, title) => href = link,
          ),
        ),
      ),
    );
    await tester.tap(find.text('mmexport.png'));
    expect(href, 'mmexport.png');
  });
}
