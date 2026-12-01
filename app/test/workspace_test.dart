import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_mobile/core/runtime/runtime_controller.dart';
import 'package:dsh_mobile/core/workspaces.dart';
import 'package:dsh_mobile/features/workspace/workspace_create_dialog.dart';
import 'package:dsh_mobile/ui/theme.dart';

void main() {
  group('WorkspaceRecord', () {
    test('parses legacy records without a volumeId', () {
      final record = WorkspaceRecord.fromJson({
        'id': 'ws_legacy',
        'name': '旧工作区',
        'path': '/data/user/0/com.dshmobile.dsh_mobile/files/workspace/旧',
        'createdAtMs': 1700000000000,
      });
      expect(record, isNotNull);
      expect(record!.volumeId, isNull);
      expect(record.name, '旧工作区');
      expect(record.toJson().containsKey('volumeId'), isFalse);
    });

    test('round-trips the volumeId', () {
      const record = WorkspaceRecord(
        id: 'ws_1',
        name: '测试',
        path: '/storage/emulated/0/workspace/测试',
        createdAtMs: 1,
        volumeId: 'primary',
      );
      final restored = WorkspaceRecord.fromJson(record.toJson());
      expect(restored, isNotNull);
      expect(restored!.volumeId, 'primary');
      expect(restored.toJson(), record.toJson());
    });

    test('drops a blank volumeId', () {
      final record = WorkspaceRecord.fromJson({
        'id': 'ws_1',
        'name': '测试',
        'path': '/tmp/测试',
        'createdAtMs': 1,
        'volumeId': '   ',
      });
      expect(record!.volumeId, isNull);
    });

    test('decodeList keeps both legacy and volume-aware records', () {
      const raw =
          '[{"id":"old","name":"旧","path":"/old","createdAtMs":1},'
          '{"id":"new","name":"新","path":"/new","createdAtMs":2,"volumeId":"primary"}]';
      final records = WorkspaceRecord.decodeList(raw);
      expect(records, hasLength(2));
      expect(records[0].volumeId, isNull);
      expect(records[1].volumeId, 'primary');
    });

    test('decodeList tolerates malformed entries', () {
      final records = WorkspaceRecord.decodeList(
        '[{"id":"ok","name":"好","path":"/ok"},{"id":"bad"}]',
      );
      expect(records, hasLength(1));
      expect(records.single.id, 'ok');
    });
  });

  group('workspaceDirectoryName', () {
    test('keeps Chinese names and trims spaces', () {
      expect(workspaceDirectoryName('  旅行 计划  '), '旅行 计划');
    });

    test('replaces illegal characters and trailing dots', () {
      expect(workspaceDirectoryName('a/b:c*?"<>|'), 'a_b_c______');
      expect(workspaceDirectoryName('a.b. '), 'a.b');
    });

    test('falls back for empty or dot names', () {
      expect(workspaceDirectoryName('   '), 'workspace');
      expect(workspaceDirectoryName('..'), 'workspace');
      expect(workspaceDirectoryName('.'), 'workspace');
    });

    test('caps long names at 48 characters', () {
      final name = workspaceDirectoryName('a' * 80);
      expect(name, hasLength(48));
    });
  });

  group('WorkspaceVolume', () {
    test('fromMap tolerates missing fields', () {
      final volume = WorkspaceVolume.fromMap(const {'id': 'primary'});
      expect(volume.id, 'primary');
      expect(volume.label, '存储位置');
      expect(volume.rootPath, '');
      expect(volume.kind, 'other');
      expect(volume.state, 'unknown');
      expect(volume.removable, isFalse);
      expect(volume.freeBytes, 0);
      expect(volume.isMounted, isFalse);
    });

    test('normalizes trailing separators', () {
      final volume = WorkspaceVolume.fromMap(const {
        'id': 'sd',
        'label': 'SD 卡',
        'rootPath': '/storage/1234/Android/data/pkg/files/workspace///',
        'state': 'mounted',
      });
      expect(
        volume.normalizedRootPath,
        '/storage/1234/Android/data/pkg/files/workspace',
      );
      expect(volume.isMounted, isTrue);
    });
  });

  group('workspaceDisplayPath', () {
    const root =
        '/storage/1234-ABCD/Android/data/com.dshmobile.dsh_mobile/files/workspace';
    const volume = WorkspaceVolume(
      id: '1234-ABCD',
      label: 'SD 卡',
      rootPath: root,
      kind: 'removable',
      state: 'mounted',
      removable: true,
      emulated: false,
      freeBytes: 1024,
      totalBytes: 4096,
    );

    test('shows the volume label plus the relative path', () {
      const record = WorkspaceRecord(
        id: 'ws_1',
        name: '旅行',
        path: '$root/旅行',
        createdAtMs: 1,
        volumeId: '1234-ABCD',
      );
      expect(workspaceDisplayPath(record, volume), 'SD 卡/旅行');
    });

    test('shows just the label for a workspace at the volume root', () {
      const record = WorkspaceRecord(
        id: 'ws_default',
        name: '默认工作区',
        path: root,
        createdAtMs: 1,
      );
      expect(workspaceDisplayPath(record, volume), 'SD 卡');
    });

    test('falls back to the absolute path outside the volume', () {
      const record = WorkspaceRecord(
        id: 'ws_old',
        name: '旧',
        path: '/data/user/0/pkg/files/workspace/旧',
        createdAtMs: 1,
      );
      expect(workspaceDisplayPath(record, volume), record.path);
    });

    test('falls back when the volume is unknown', () {
      const record = WorkspaceRecord(
        id: 'ws_1',
        name: 'x',
        path: '$root/x',
        createdAtMs: 1,
      );
      expect(workspaceDisplayPath(record, null), record.path);
    });

    test('matches workspaces to their volume by path', () {
      expect(workspaceBelongsToVolume(root, volume), isTrue);
      expect(workspaceBelongsToVolume('$root/a', volume), isTrue);
      expect(workspaceBelongsToVolume('${root}2/a', volume), isFalse);
      expect(
        workspaceBelongsToVolume('/storage/emulated/0/Android', volume),
        isFalse,
      );
    });
  });

  group('WorkspaceInfo', () {
    test('parses volumes and skips entries without a root', () {
      final info = WorkspaceInfo.fromMap({
        'defaultRoot': '/emulated/workspace',
        'sharedRoot': '/storage/emulated/0',
        'hasAllFilesAccess': false,
        'volumes': [
          {
            'id': 'primary',
            'label': '设备存储',
            'rootPath': '/emulated/workspace',
            'kind': 'primary',
            'state': 'mounted',
            'removable': false,
            'emulated': true,
            'freeBytes': 10,
            'totalBytes': 20,
          },
          {'id': 'empty', 'rootPath': ''},
        ],
      });
      expect(info.defaultRoot, '/emulated/workspace');
      expect(info.volumes, hasLength(1));
      expect(info.volumes.single.id, 'primary');
      expect(info.volumes.single.freeBytes, 10);
    });

    test('deduplicates volumes by root path', () {
      final info = WorkspaceInfo.fromMap({
        'defaultRoot': '/emulated/workspace',
        'volumes': [
          {'id': 'a', 'rootPath': '/emulated/workspace'},
          {'id': 'b', 'rootPath': '/emulated/workspace/'},
        ],
      });
      expect(info.volumes, hasLength(1));
      expect(info.volumes.single.id, 'a');
    });

    test('synthesizes a fallback volume when native omits them', () {
      final info = WorkspaceInfo.fromMap({
        'defaultRoot': '/emulated/workspace',
      });
      expect(info.volumes, hasLength(1));
      expect(info.volumes.single.id, 'default');
      expect(info.volumes.single.rootPath, '/emulated/workspace');
      expect(info.volumes.single.kind, 'primary');
      expect(info.volumes.single.isMounted, isTrue);
    });

    test('keeps the list empty when there is no default root', () {
      final info = WorkspaceInfo.fromMap(const {});
      expect(info.defaultRoot, isEmpty);
      expect(info.volumes, isEmpty);
    });
  });

  testWidgets('create dialog defaults to the requested volume', (tester) async {
    WorkspaceDraft? draft;
    const volumes = [_primary, _sdCard];
    await _openCreateDialog(
      tester,
      volumes,
      defaultVolumeId: 'sd',
      onResult: (value) => draft = value,
    );

    expect(find.text('设备存储'), findsOneWidget);
    expect(find.text('SD 卡'), findsOneWidget);
    expect(find.text('可用 42.0 GB'), findsOneWidget);
    expect(find.text('可用 8.00 GB · 移除存储设备后不可用'), findsOneWidget);
    expect(find.text('移除存储设备后，该工作区将不可用。'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '旅行 计划');
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();

    expect(draft, isNotNull);
    expect(draft!.name, '旅行 计划');
    expect(draft!.volume.id, 'sd');
  });

  testWidgets('create dialog disables an unmounted volume', (tester) async {
    WorkspaceDraft? draft;
    const volumes = [_primary, _unmountedCard];
    await _openCreateDialog(
      tester,
      volumes,
      defaultVolumeId: 'sd',
      onResult: (value) => draft = value,
    );

    expect(find.text('存储未挂载'), findsOneWidget);
    await tester.tap(find.text('SD 卡'));
    await tester.pump();
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();

    expect(draft, isNotNull);
    expect(draft!.volume.id, 'primary');
  });

  testWidgets('create dialog disables creation without mounted volumes', (
    tester,
  ) async {
    const volumes = [_unmountedCard];
    await _openCreateDialog(
      tester,
      volumes,
      defaultVolumeId: 'sd',
      onResult: (_) {},
    );

    expect(find.text('没有可用的存储位置'), findsOneWidget);
    final button = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '创建'),
    );
    expect(button.onPressed, isNull);
  });
}

const _workspaceRoot = '/storage/emulated/0/Android/data/pkg/files/workspace';
const _sdRoot = '/storage/1234-ABCD/Android/data/pkg/files/workspace';

const _primary = WorkspaceVolume(
  id: 'primary',
  label: '设备存储',
  rootPath: _workspaceRoot,
  kind: 'primary',
  state: 'mounted',
  removable: false,
  emulated: true,
  freeBytes: 42 * 1024 * 1024 * 1024,
  totalBytes: 128 * 1024 * 1024 * 1024,
);

const _sdCard = WorkspaceVolume(
  id: 'sd',
  label: 'SD 卡',
  rootPath: _sdRoot,
  kind: 'removable',
  state: 'mounted',
  removable: true,
  emulated: false,
  freeBytes: 8 * 1024 * 1024 * 1024,
  totalBytes: 32 * 1024 * 1024 * 1024,
);

const _unmountedCard = WorkspaceVolume(
  id: 'sd',
  label: 'SD 卡',
  rootPath: _sdRoot,
  kind: 'removable',
  state: 'unmounted',
  removable: true,
  emulated: false,
  freeBytes: 0,
  totalBytes: 0,
);

Future<void> _openCreateDialog(
  WidgetTester tester,
  List<WorkspaceVolume> volumes, {
  required String? defaultVolumeId,
  required ValueChanged<WorkspaceDraft?> onResult,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                onResult(
                  await showWorkspaceCreateDialog(
                    context,
                    volumes: volumes,
                    defaultVolumeId: defaultVolumeId,
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
}
