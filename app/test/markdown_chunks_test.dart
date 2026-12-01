import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_mobile/features/chat/markdown_chunks.dart';

void main() {
  test('short text stays one chunk', () {
    expect(splitMarkdownChunks('hello\n\nworld', target: 100), <String>[
      'hello\n\nworld',
    ]);
  });

  test('splits at blank lines between headings after the target', () {
    final text = [
      '# One',
      'a' * 80,
      '',
      '## Two',
      'b' * 80,
      '',
      '## Three',
      'c' * 80,
    ].join('\n');
    final chunks = splitMarkdownChunks(text, target: 100);
    expect(chunks.length, greaterThan(1));
    expect(chunks.every((chunk) => chunk.trim().isNotEmpty), isTrue);
    expect(chunks.join('\n').replaceAll(RegExp(r'\s+'), ''), text.replaceAll(RegExp(r'\s+'), ''));
  });

  test('never splits inside a fenced code block', () {
    final fence = '```dart\n${'x = 1;\n' * 40}\n```';
    final text = '# Head\n\n$fence\n\n## Tail\n${'y' * 80}';
    final chunks = splitMarkdownChunks(text, target: 60);
    expect(chunks.length, greaterThan(1));
    for (final chunk in chunks) {
      final markers = RegExp(r'^```', multiLine: true).allMatches(chunk).length;
      // A split inside the fence would leave one chunk with an odd marker count.
      expect(markers.isEven, isTrue, reason: 'unbalanced fence in chunk');
    }
  });

  test('does not split before a list item (loose list stays together)', () {
    final text = '- item one\n\n- item two\n\n- item three\n\n${'z' * 200}';
    final chunks = splitMarkdownChunks(text, target: 20);
    final first = chunks.first;
    expect(first.contains('- item three'), isTrue);
  });
}
