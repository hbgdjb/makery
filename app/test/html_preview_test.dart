import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_mobile/features/files/html_preview.dart';

void main() {
  group('isHtmlPreviewPath', () {
    test('recognizes html, htm and xhtml ignoring query/hash', () {
      expect(isHtmlPreviewPath('index.html'), isTrue);
      expect(isHtmlPreviewPath('sub/PAGE.HTM'), isTrue);
      expect(isHtmlPreviewPath('report.xhtml?x=1#top'), isTrue);
    });

    test('does not treat code, markdown or images as html previews', () {
      expect(isHtmlPreviewPath('notes.md'), isFalse);
      expect(isHtmlPreviewPath('main.css'), isFalse);
      expect(isHtmlPreviewPath('app.js'), isFalse);
      expect(isHtmlPreviewPath('shot.png'), isFalse);
    });
  });

  group('workspaceRelativePath', () {
    const root = '/storage/emulated/0/Download/dsh-test';

    test('keeps a relative link and strips a leading ./', () {
      expect(
        workspaceRelativePath(root: root, requestedPath: 'sub/page.html'),
        'sub/page.html',
      );
      expect(
        workspaceRelativePath(root: root, requestedPath: './page.html'),
        'page.html',
      );
    });

    test('derives the relative path from an absolute file below the root', () {
      expect(
        workspaceRelativePath(
          root: root,
          absolutePath: '$root/sub/page.html',
          requestedPath: '/storage/emulated/0/Download/dsh-test/sub/page.html',
        ),
        'sub/page.html',
      );
    });

    test('rejects absolute paths outside the root', () {
      expect(
        workspaceRelativePath(
          root: root,
          absolutePath: '/data/data/com.dshmobile.dsh_mobile/files/dsh/host.log',
          requestedPath: '/data/data/com.dshmobile.dsh_mobile/files/dsh/host.log',
        ),
        isNull,
      );
    });

    test('rejects parent traversal in relative links', () {
      expect(
        workspaceRelativePath(root: root, requestedPath: '../outside.html'),
        isNull,
      );
      expect(
        workspaceRelativePath(root: root, requestedPath: 'a/../../outside.html'),
        isNull,
      );
    });

    test('normalizes backslashes and trailing slashes', () {
      expect(
        workspaceRelativePath(
          root: '$root/',
          absolutePath: '$root\\sub\\page.html',
          requestedPath: 'sub\\page.html',
        ),
        'sub/page.html',
      );
    });
  });
}
