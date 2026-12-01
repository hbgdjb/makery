import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_mobile/features/chat/file_links.dart';

void main() {
  test('resolves dsh-resource session links', () {
    expect(
      linkedFilePath(
        'dsh-resource://file/session/sess_1/storage/emulated/0/Download/a.png',
      ),
      'storage/emulated/0/Download/a.png',
    );
    expect(
      linkedFilePath(
        'dsh-resource://file/session/sess_1//storage/emulated/0/a.png',
      ),
      '/storage/emulated/0/a.png',
    );
    expect(
      linkedFilePath('dsh-resource://file/session/s/a%20b/c.md#L12'),
      'a b/c.md',
    );
  });

  test('resolves sandbox and file links', () {
    expect(linkedFilePath('sandbox:/mnt/data/out.md'), '/mnt/data/out.md');
    expect(linkedFilePath('file:///storage/x.png'), '/storage/x.png');
  });

  test('keeps relative file names and rejects web links', () {
    expect(linkedFilePath('mmexport1795005537940.png'),
        'mmexport1795005537940.png');
    expect(linkedFilePath('hello.txt:12'), 'hello.txt');
    expect(linkedFilePath('https://example.com/a.png'), isNull);
    expect(linkedFilePath('mailto:a@b.c'), isNull);
    expect(linkedFilePath('plainwords'), isNull);
  });

  testWidgets('markdown link taps carry the href', (tester) async {
    String? href;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MarkdownBody(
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
