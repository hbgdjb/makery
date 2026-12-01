# DSH Mobile 工作区 A 路线实施方案（多卷应用专属存储）

> 用途：可直接作为实现任务说明发给 AI。
> 范围：只实现 A 路线；不涉及公共目录、`MANAGE_EXTERNAL_STORAGE`、SAF、云盘。
> 说明：以当前源码包为准；行号可能随分支变化，请先读代码再改。

## 0. 给实现 AI 的指令

你是负责实现 DSH Mobile「工作区多卷存储」的工程师。请按本文修改现有 Flutter + Android 项目，不要重写架构，不要改动无关模块。

必须遵守：

1. 先阅读本文第 3 节的现有代码，再开始修改。
2. 保留现有「工作区目录自动分配」交互：用户只输入名称、选择存储位置，目录名仍由 App 自动生成并处理重名。
3. A 路线不新增任何存储权限，不请求 `MANAGE_EXTERNAL_STORAGE`，不使用 SAF / `content://`。
4. 不修改 DSH runtime、网关和已有会话的 `cwd` 语义；只改变新建工作区的根目录来源。
5. 如果真机验证发现 DSH Host 拒绝外部 `cwd`，立即停止并报告 `BLOCKED`，附上 `host.log`，不要绕过或硬改 Host sandbox。
6. 完成后运行 `flutter analyze`、`flutter test`，并给出修改文件、测试结果和真机验证记录。

## 1. 背景与目标

### 1.1 现状

当前工作区是「自动分配」：用户只输入名称，App 在唯一的 `_workspaceRoot` 下创建目录。这个根来自 Native `workspaceInfo.defaultRoot`，实际是：

```text
/storage/emulated/0/Android/data/com.dshmobile.dsh_mobile/files/workspace
```

它是 Android 术语中的「外部存储」，但位于主共享卷、属于应用专属目录，用户通常仍把它理解为「内部存储」。用户希望新建工作区时能选择 SD 卡等可移除存储。

### 1.2 本期目标

让新建工作区可以在以下应用专属目录之间选择：

- 设备存储：主共享卷上的 `.../Android/data/<pkg>/files/workspace`（当前默认）
- SD 卡 / USB：可移除卷上的 `.../Android/data/<pkg>/files/workspace`

同时保持：

- 目录名仍自动分配，重名自动加 `-2`、`-3`。
- 已有工作区和已有会话完全不变。
- 应用重启后能恢复选择和工作区记录。
- 存储卷不可用时给出明确状态，不静默回退。
- 不增加任何存储权限。

### 1.3 非目标（本期不要做）

- 不实现公共目录（`Documents`、`Download`）工作区。
- 不实现 `MANAGE_EXTERNAL_STORAGE` 或「所有文件访问」。
- 不实现 SAF 目录选择、`content://` 工作区、云盘；不要调用 `file_picker.getDirectoryPath()` 作为工作区选择器。
- 不做已有工作区的迁移、复制、自动搬移。
- 不做活跃会话在拔卡后的自动恢复或自动取消；本期只保证状态提示和新建会话前检查。
- 不把应用内部私有目录 `filesDir/workspace` 作为 UI 选项；如产品后续需要，可另开选项，本期不验收。

## 2. 产品行为

### 2.1 新建工作区

弹窗包含两个字段：

1. 工作区名称（沿用现有输入框）。
2. 存储位置（新增）。

存储位置是一个单选列表，每一项显示：

- 卷名称，例如「设备存储」「SD 卡」。
- 可用空间，例如「可用 42.3 GB」；取不到时显示「空间未知」。
- 可移除卷的提示，例如「卸载存储卡后该工作区不可用」。

行为：

- 默认选中当前 `defaultRoot` 所在的卷；如果找不到，选中第一个已挂载卷。
- 未挂载的卷置灰，不可选。本期 Native 通常只返回已挂载卷；如果 UI 收到 `state != mounted` 的项，也必须置灰。
- 没有任何已挂载卷时，创建按钮禁用并提示「没有可用的存储位置」。
- 用户确认后，App 在该卷的 `workspace` 根下自动创建目录，命名和重名逻辑与现在一致。
- 创建成功后，记录中保存绝对 `path` 和 `volumeId`，并设为当前工作区。
- 创建失败时保留弹窗或给出明确 SnackBar，不要把用户目录悄悄建到另一个卷。

### 2.2 工作区列表

- 每个工作区显示：名称、卷标签 + 相对路径。
- 卷不存在或未挂载时，显示「存储未挂载」状态。
- 点击不可用的工作区时，不切换选择，提示「该工作区所在存储未挂载，请插入存储卡后重试」。
- 如果当前选中的工作区变成不可用，保留选中状态并显示状态；新建会话时阻止并提示，不自动切换到其他工作区。

### 2.3 已有工作区

- 旧记录没有 `volumeId` 时，按 `path` 前缀匹配卷；匹配不到就显示完整路径。
- 不自动迁移、不自动复制、不自动重建。
- 旧记录路径如果已经不可访问，按不可用处理。

### 2.4 明确的产品限制（需要写进 UI 提示）

A 路线的目录仍位于 `Android/data/<pkg>/files/workspace`：

- Android 11+ 的文件管理器和 MTP 基本看不到该目录。
- 卸载 App 会删除这些应用专属目录中的数据。
- 外置卷的 FUSE/FAT 语义与内部 ext4 不同，`git`、`pnpm`、`npm`、Python venv 等可能降级或失败。

如果用户需要「文件管理器可见、卸载保留」，那不是 A 路线，应走 B 路线或导出功能。

## 3. 现有代码事实（必须先读）

### 3.1 Native 侧

- `app/android/app/src/main/kotlin/com/dshmobile/dsh_mobile/runtime/RuntimeChannel.kt:372-387`
  - `workspaceInfo` 当前返回 `defaultRoot`、`sharedRoot`、`hasAllFilesAccess`。
  - `defaultRoot` 为 `getExternalFilesDir(null)/workspace`，为空时回退 `filesDir`。
- `RuntimeChannel.kt:388-410`
  - 已有 `requestAllFilesAccess`，但 A 路线不使用、不修改。
- `app/android/app/src/main/AndroidManifest.xml:9-14`
  - 已声明 `MANAGE_EXTERNAL_STORAGE` 和旧版读写权限；A 路线不新增、不请求、不删除。

### 3.2 Flutter 侧

- `app/lib/core/runtime/runtime_controller.dart:72-89`
  - `WorkspaceInfo` 目前有 `defaultRoot`、`sharedRoot`、`hasAllFilesAccess`。
- `app/lib/core/runtime/runtime_controller.dart:222-229`
  - `workspaceInfo()` 和 `requestAllFilesAccess()`。
- `app/lib/core/workspaces.dart:9-71`
  - `WorkspaceRecord` 字段：`id`、`name`、`path`、`createdAtMs`。
  - `workspaceDirectoryName` 负责名称清洗。
  - `joinWorkspacePath` 负责拼接根和目录名。
- `app/lib/app_controller.dart:185-288`
  - `_loadWorkspaces` 只把 `workspaceInfo.defaultRoot` 存到 `_workspaceRoot`。
  - `createWorkspace` 只在 `_workspaceRoot` 下创建目录。
  - `selectWorkspace` 只切换 id。
- `app/lib/app_controller.dart:421-441`
  - `createSession` 把工作区 `path` 作为 `cwd` 传给网关。
- `app/lib/features/workspace/workspace_page.dart:27-70`
  - 新建工作区弹窗目前只有名称输入。
- `app/lib/features/workspace/workspace_page.dart:244-253`
  - `_displayPath` 硬编码 `/files/workspace`，A 路线必须去掉。
- `app/lib/features/workspace/workspace_picker.dart:37-56`
  - 新会话选择器也重复了一份名称输入逻辑。
- `app/lib/features/workspace/workspace_picker.dart:317-322`
  - `_pathTail` 只显示路径尾部，A 路线应带卷标签。

### 3.3 会话与 Host

- 网关文件桥接按会话 `cwd` 解析 scope：`plugin/src/dsh-services.ts:31-50`。
- `session.create` 目前把参数透传给 Host：`plugin/src/session-bridge.ts:373-376`。
- 已有一次模拟器验收记录把 `Download/dsh-test` 作为 cwd 并通过文件页验证：`docs/ACCEPTANCE.md:194`。
- 但 DSH Host 的 `sandboxPolicy` 在未包含的运行时里，**必须真机验证 Agent 内置文件工具也接受外部 cwd**。

## 4. 技术设计

### 4.1 Native：枚举应用专属卷

新增文件建议：

```text
app/android/app/src/main/kotlin/com/dshmobile/dsh_mobile/runtime/StorageVolumes.kt
```

职责：枚举 `getExternalFilesDirs(null)` 返回的每个应用专属外部目录，生成卷信息，并附加到现有 `workspaceInfo` 返回。

每个卷返回字段：

```text
id          稳定标识：主卷用 "primary"；可移除卷优先用 StorageVolume.uuid；兜底用路径
label        UI 显示名：主卷「设备存储」；可移除卷用 StorageVolume.getDescription()，为空用「SD 卡」
rootPath     应用专属工作区根：<appExternalFilesDir>/workspace
kind         "primary" | "removable" | "other"
state        "mounted" | "unmounted" | "unknown"
removable    Boolean
emulated     Boolean
freeBytes    Long，StatFs 可用字节，失败为 0
totalBytes   Long，StatFs 总字节，失败为 0
```

实现要点：

1. 使用 `context.getExternalFilesDirs(null)`，过滤 `null` 项；整个枚举过程用 `try/catch` 包住，失败时返回至少一个 `defaultRoot` 兜底项。
2. 每个 `appDir` 的卷根：
   - API 30+ 优先用 `StorageVolume.getDirectory()` 匹配；
   - 低版本用路径标记推导：`appDir.absolutePath.substringBefore("/Android/")`；
   - 推导失败时跳过该卷，不要崩溃。
3. 用 `StorageManager.getStorageVolumes()`（API 24+）匹配 `StorageVolume`，获取 `uuid`、`description`、`isRemovable`、`isEmulated`、`state`。
4. `rootPath = File(appDir, "workspace").absolutePath`。列表阶段不要创建目录；创建时再 `mkdirs()`。
5. 可用空间用 `StatFs(volumeRoot).availableBytes/totalBytes`，捕获异常返回 0。
6. 按 `rootPath` 去重；多个项指向同一卷时只保留一个。
7. 保证 `defaultRoot` 一定在列表中：如果枚举结果没有它，补一个 `kind="primary"` 的兜底项。
8. 排序：主卷在前，其次可移除卷，最后其他；UI 仍按 `defaultRoot` 选默认，不依赖顺序。
9. API guard：`getExternalFilesDirs` API 19+，`StorageVolume` API 24+，`getDirectory` API 30+；低版本不要调用高版本 API。
10. 不请求任何权限；不要调用 `requestAllFilesAccess`。
11. 本期优先只返回已挂载卷。如果从 `StorageManager` 能拿到未挂载卷，可以附带 `state="unmounted"` 供 UI 置灰，但不要尝试创建目录或写文件。

`workspaceInfo` 返回扩展示例：

```kotlin
mapOf(
    "defaultRoot" to defaultDir.absolutePath,
    "sharedRoot" to sharedRoot,
    "hasAllFilesAccess" to hasAllFiles,
    "volumes" to StorageVolumes.enumerate(activity, defaultDir.absolutePath),
)
```

### 4.2 Flutter 数据模型

在 `app/lib/core/workspaces.dart` 中新增 `WorkspaceVolume`，并扩展 `WorkspaceRecord`。

```dart
class WorkspaceVolume {
  const WorkspaceVolume({
    required this.id,
    required this.label,
    required this.rootPath,
    required this.kind,
    required this.state,
    required this.removable,
    required this.emulated,
    required this.freeBytes,
    required this.totalBytes,
  });

  final String id;
  final String label;
  final String rootPath;
  final String kind; // primary | removable | other
  final String state; // mounted | unmounted | unknown
  final bool removable;
  final bool emulated;
  final int freeBytes;
  final int totalBytes;

  bool get isMounted => state == 'mounted';

  factory WorkspaceVolume.fromMap(Map<dynamic, dynamic> map) => WorkspaceVolume(
        id: (map['id'] as String?) ?? '',
        label: (map['label'] as String?) ?? '存储位置',
        rootPath: (map['rootPath'] as String?) ?? '',
        kind: (map['kind'] as String?) ?? 'other',
        state: (map['state'] as String?) ?? 'unknown',
        removable: map['removable'] == true,
        emulated: map['emulated'] == true,
        freeBytes: (map['freeBytes'] as num?)?.toInt() ?? 0,
        totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 0,
      );
}
```

`WorkspaceRecord` 增加可选 `volumeId`：

```dart
final String? volumeId;
// toJson: if (volumeId != null) 'volumeId': volumeId
// fromJson: volumeId: record['volumeId']?.toString()
```

要求：

- 旧 JSON 没有 `volumeId` 时必须正常解析，不能丢记录。
- 不升级 prefs key，继续使用 `local_workspaces_v2`，避免迁移复杂度。
- 新记录写入 `volumeId`；旧记录在读取后按路径前缀推断显示卷，但不必强制回写。

新增纯函数：

```dart
String workspaceDisplayPath(WorkspaceRecord workspace, WorkspaceVolume? volume) {
  if (volume == null) return workspace.path;
  final root = volume.rootPath.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
  final path = workspace.path.replaceAll('\\', '/');
  if (path == root) return volume.label;
  if (path.startsWith('$root/')) {
    return '${volume.label}/${path.substring(root.length + 1)}';
  }
  return workspace.path;
}
```

### 4.3 RuntimeController

在 `app/lib/core/runtime/runtime_controller.dart`：

- 需要新增 `import '../workspaces.dart';`，因为 `WorkspaceVolume` 定义在 `core/workspaces.dart`。
- `WorkspaceInfo` 增加 `final List<WorkspaceVolume> volumes;`。
- `fromMap` 解析 `volumes`，过滤 `rootPath` 为空的项；如果 Native 没返回，且 `defaultRoot` 非空，合成一个兜底卷：

```dart
volumes: parsedVolumes.isEmpty && defaultRoot.isNotEmpty
    ? [
        WorkspaceVolume(
          id: 'default',
          label: '设备存储',
          rootPath: defaultRoot,
          kind: 'primary',
          state: 'mounted',
          removable: false,
          emulated: true,
          freeBytes: 0,
          totalBytes: 0,
        ),
      ]
    : parsedVolumes
```

### 4.4 AppController

在 `app/lib/app_controller.dart`：

1. 新增字段：

```dart
List<WorkspaceVolume> workspaceVolumes = const [];
```

2. `_loadWorkspaces` 中，拿到 `WorkspaceInfo` 后：

```dart
_workspaceRoot = info?.defaultRoot;
workspaceVolumes = info?.volumes ?? const [];
```

如果 `workspaceVolumes` 为空但 `_workspaceRoot` 非空，合成一个兜底卷，避免 UI 无位置可选。`refreshWorkspaceVolumes` 也要做同样的兜底。

创建默认工作区记录（`ws_default`）时，如果能在卷列表里匹配到路径，顺手写入 `volumeId`；匹配不到则留空，由显示层按路径推断。

3. 新增 refresh：

```dart
Future<void> refreshWorkspaceVolumes() async {
  try {
    final info = await runtime.workspaceInfo();
    if (info == null) return;
    if (info.defaultRoot.isNotEmpty) _workspaceRoot = info.defaultRoot;
    workspaceVolumes = info.volumes;
    _notify();
  } catch (_) {
    // 保留旧列表，页面显示上次状态。
  }
}
```

4. 新增解析方法：

```dart
WorkspaceVolume? volumeForWorkspace(WorkspaceRecord workspace) {
  for (final volume in workspaceVolumes) {
    if (workspace.volumeId != null && volume.id == workspace.volumeId) return volume;
  }
  for (final volume in workspaceVolumes) {
    final root = volume.rootPath.replaceAll(RegExp(r'/+$'), '');
    if (workspace.path == root || workspace.path.startsWith('$root/')) return volume;
  }
  return null;
}

WorkspaceVolume? get defaultWorkspaceVolume {
  for (final volume in workspaceVolumes) {
    if (volume.rootPath == _workspaceRoot) return volume;
  }
  for (final volume in workspaceVolumes) {
    if (volume.isMounted) return volume;
  }
  return workspaceVolumes.isEmpty ? null : workspaceVolumes.first;
}
```

5. 修改 `createWorkspace` 签名，保持旧调用兼容：

```dart
WorkspaceVolume? volumeById(String id) {
  for (final volume in workspaceVolumes) {
    if (volume.id == id) return volume;
  }
  return null;
}

Future<WorkspaceRecord> createWorkspace([String? name, String? volumeId]) async {
  final volume = volumeId == null
      ? defaultWorkspaceVolume
      : volumeById(volumeId);
  if (volume == null) throw StateError('没有可用的存储位置');
  if (!volume.isMounted) throw StateError('所选存储位置未挂载，请重新选择');

  final root = volume.rootPath;
  if (root.isEmpty) throw StateError('存储位置不可用');

  // 其余逻辑沿用现有实现：
  // display / workspaceDirectoryName / 重名循环 / Directory.create
  // 记录里增加 volumeId: volume.id
}
```

注意：

- 不要再用 `_workspaceRoot` 作为唯一创建根；`_workspaceRoot` 只保留作默认卷匹配和兼容。
- 命名、重名、`Directory(path).exists()` 逻辑不变。
- 创建失败时抛出带卷名的明确错误，例如 `无法在「SD 卡」创建工作区：...`。
- 如果 `volume.rootPath` 不存在，先 `Directory(root).create(recursive: true)`；失败则抛出。

6. `createSession` 增加前置检查：

```dart
if (workspace != null && isLocalMode) {
  final exists = await Directory(workspace.path).exists();
  if (!exists) {
    throw StateError('工作区「${workspace.name}」所在存储未挂载或目录不存在');
  }
}
```

不要静默回退到其他工作区。调用方已经有 `try/catch` 并显示 SnackBar（`sessions_page.dart:61-75`、`89-104`）。

### 4.5 UI：新建工作区弹窗

新增可复用文件：

```text
app/lib/features/workspace/workspace_create_dialog.dart
```

定义：

```dart
class WorkspaceDraft {
  const WorkspaceDraft({required this.name, required this.volume});
  final String name;
  final WorkspaceVolume volume;
}

Future<WorkspaceDraft?> showWorkspaceCreateDialog(
  BuildContext context, {
  required List<WorkspaceVolume> volumes,
  required String? defaultVolumeId,
}) { ... }
```

弹窗要求：

- 名称输入沿用现有 `TextField`（`maxLength: 40`，hint「例如：旅行计划」）。
- 增加「存储位置」单选列表；每项显示 `label`、`可用空间`、可移除提示。
- 可用空间的格式化可以复用 `formatBytes`（项目已依赖 `dsh_model_runtime`），也可以写一个私有 helper；不要为此引入新依赖。
- 未挂载项 `enabled: false`；默认选中 `defaultVolumeId` 对应项，找不到则第一个已挂载项。
- 没有任何可用卷时，创建按钮禁用并显示错误提示。
- 确认后返回 `WorkspaceDraft`，不在这里直接创建目录；创建由调用方执行，便于统一错误处理。
- 弹窗内提示：
  - 「目录仍由 DSH Mobile 自动分配，无需选择文件夹。」
  - 「卸载 App 会删除应用专属目录中的数据。」
  - 对可移除卷：「卸载存储卡后，该工作区将不可用。」

`WorkspacePage._create` 和 `WorkspacePicker._create` 都改用这个弹窗，避免两份重复逻辑。调用方式：

```dart
final draft = await showWorkspaceCreateDialog(
  context,
  volumes: _controller.workspaceVolumes,
  defaultVolumeId: _controller.defaultWorkspaceVolume?.id,
);
if (draft == null) return;
await _controller.createWorkspace(draft.name, draft.volume.id);
```

### 4.6 UI：工作区页

`app/lib/features/workspace/workspace_page.dart`：

- 头部文案改为类似：
  「每个工作区是一个独立目录；可选择设备存储或 SD 卡，目录仍自动分配。」
- AppBar 增加刷新按钮，调用 `controller.refreshWorkspaceVolumes()`，用于拔插卡后手动刷新。
- `WorkspacePage` 实现 `WidgetsBindingObserver`，`resumed` 时刷新卷列表。
- 列表项：
  - 使用 `workspaceDisplayPath(workspace, controller.volumeForWorkspace(workspace))`。
  - 卷为 `null` 或 `!volume.isMounted` 时显示「存储未挂载」标签。
  - 不可用工作区点击时不切换，显示 SnackBar；如果它是当前选中项，保留选中但显示状态。
- 删除 `_displayPath` 中硬编码 `/files/workspace` 的逻辑。
- 新建按钮仍保持在顶部和底部；创建时使用 `_busy` 防重复。

### 4.7 UI：新会话选择器

`app/lib/features/workspace/workspace_picker.dart`：

- `_create` 改为调用共享弹窗。
- 工作区列表副标题使用 `workspaceDisplayPath`，不要只显示最后两段。
- 不可用工作区置灰或点击提示，不返回给新会话。
- 其他选择、确认逻辑不变。

### 4.8 卷生命周期

本期最低要求：

- 工作区页打开、App 从后台恢复、手动点刷新时，重新调用 `workspaceInfo()`。
- `createSession` 前检查工作区目录是否存在。
- 卷列表里未挂载的卷禁用。

可选增强（不影响本期验收）：

- Native 增加 `EventChannel('dsh_mobile/storage_events')`，在 `StorageVolumeCallback`（API 30+）或媒体广播（低版本）中推送 `volumesChanged`；Flutter 收到后刷新。若时间不够，不要为了事件机制引入复杂依赖。

注意：活跃会话在拔卡后可能收到 Host 的 IO 错误；本期不自动取消、不自动迁移，只在 UI 和新建会话处阻止进一步操作。

### 4.9 Runtime / 网关

- 不需要修改 `DshRuntime.kt` 的进程 cwd；会话 `cwd` 仍由 `session.create` 传入。
- 不需要修改 `plugin/` 的 cwd 解析逻辑。
- 必须真机确认 Host 接受外置工作区 cwd；如果拒绝，按第 0 节报告 BLOCKED。
- 不要为了让外部路径可用而放宽 Host sandbox 或添加 `MANAGE_EXTERNAL_STORAGE` 请求。

## 5. 文件级改动清单

| 文件 | 改动 | 必做 |
|---|---|---|
| `app/android/app/src/main/kotlin/com/dshmobile/dsh_mobile/runtime/StorageVolumes.kt` | 新增卷枚举工具 | 是 |
| `app/android/.../runtime/RuntimeChannel.kt` | `workspaceInfo` 增加 `volumes` 字段 | 是 |
| `app/lib/core/workspaces.dart` | `WorkspaceVolume`、`WorkspaceRecord.volumeId`、路径显示 helper | 是 |
| `app/lib/core/runtime/runtime_controller.dart` | `WorkspaceInfo.volumes` 解析与兜底 | 是 |
| `app/lib/app_controller.dart` | 卷列表、`createWorkspace` 选择卷、`createSession` 前置检查、刷新 | 是 |
| `app/lib/features/workspace/workspace_create_dialog.dart` | 新增名称 + 存储位置弹窗 | 是 |
| `app/lib/features/workspace/workspace_page.dart` | 使用共享弹窗、卷状态、刷新、路径显示 | 是 |
| `app/lib/features/workspace/workspace_picker.dart` | 使用共享弹窗、路径/状态显示 | 是 |
| `app/test/...` | 新增纯函数与 JSON 兼容测试 | 是 |
| `docs/ACCEPTANCE.md` | 增加 A 路线验收项 | 建议 |
| `app/android/app/src/main/AndroidManifest.xml` | 不新增权限、不请求 All files | 禁止改权限 |
| `plugin/`、`app/android/.../runtime/DshRuntime.kt` | 不改 cwd/runtime 逻辑 | 禁止无关改动 |

## 6. 关键边界与错误处理

1. `getExternalFilesDirs(null)` 可能返回 `null` 项、重复项或没有 SD 卡；必须全部容错。
2. `getExternalFilesDir(null)` 当前在不可用时回退 `filesDir`；A 路线选择外置卷时**不允许**这种静默回退。
3. SD 卡未挂载时，`Directory.exists()` 可能返回 false 或抛 `FileSystemException`；统一按不可用处理。
4. 卷 UUID 在重新格式化后会变化；旧工作区显示不可用，不自动重建。
5. 同一名称在不同卷上允许共存；列表用卷标签区分。同一卷内重名仍加 `-2`、`-3`。
6. 旧记录没有 `volumeId` 时按路径前缀推断；推断失败显示完整绝对路径，不阻塞读取。
7. 中文、空格、长路径要测试；`workspaceDirectoryName` 已有清洗逻辑，不要重复实现。
8. 外置卷的 FUSE/FAT 语义限制要在 UI 或文档中说明，不要承诺 `git`/`pnpm` 全兼容。
9. 不要在 UI 线程做同步 `Directory.exists()` 扫描大量目录；只在创建/新建会话时做单次异步检查。
10. 不要改动 `MANAGE_EXTERNAL_STORAGE` 的声明、请求或 `hasAllFilesAccess` 逻辑。

## 7. 测试计划与验收

### 7.1 自动化

- `flutter analyze`：0 issue。
- `flutter test`：全部通过。
- 新增 Dart 测试至少覆盖：
  - `WorkspaceRecord` 旧 JSON（无 `volumeId`）解析。
  - `WorkspaceRecord` 新 JSON round-trip。
  - `WorkspaceVolume.fromMap` 缺字段兜底。
  - `workspaceDisplayPath` 主卷/可移除卷/路径不匹配。
  - `workspaceDirectoryName` 对中文、空格、非法字符、重名后缀的处理（如已有测试则复用）。
- Kotlin 侧至少编译通过；如方便，把「从 appDir 路径推导卷根」提取为纯函数并加 JVM 单测。

### 7.2 真机/模拟器手测

| 场景 | 操作 | 预期 |
|---|---|---|
| 无 SD 卡 | 新建工作区 | 只显示设备存储；创建成功；路径在当前默认根下 |
| 有 SD 卡 | 打开新建弹窗 | 显示设备存储和 SD 卡；SD 卡有可用空间和可移除提示 |
| 在 SD 卡创建 | 选 SD 卡 + 名称 → 创建 | 目录在 `/storage/<UUID>/Android/data/<pkg>/files/workspace/<name>`；新会话 cwd 正确 |
| 文件读写 | 新会话中让 Agent 写/读文件，打开工作区文件页 | 写入和读取成功 |
| 重启 App | 杀掉进程重开 | 工作区仍在，卷标签正确，选中状态保留 |
| 同名不同卷 | 设备存储和 SD 卡各建「测试」 | 两个工作区都存在，列表用卷标签区分 |
| 同名同卷 | 同卷再建「测试」 | 自动创建「测试-2」 |
| 拔卡 | 创建 SD 工作区后卸载 SD，刷新/重进页面 | 显示「存储未挂载」；点击提示；新建会话被阻止并提示 |
| 重新插卡 | 重新挂载 SD，刷新 | 工作区恢复可用；原路径和 cwd 可继续使用 |
| 旧数据 | 用旧版本创建的工作区启动新版本 | 正常加载，不丢记录；路径显示正常 |
| 权限 | 全程操作 | 不出现新的存储权限弹窗；不依赖 All files |
| 外置工具 | SD 工作区中执行 `git status`、`pnpm install`（如启用） | 记录实际结果；若失败，作为已知限制记录，不阻塞 A 验收 |

### 7.3 验收标准

满足以下条件才算完成：

1. 新建工作区弹窗可以选择设备存储和已挂载的可移除卷。
2. 目录仍自动分配；同一卷重名自动加后缀。
3. 新建会话的 `cwd` 等于所选工作区的绝对路径。
4. App 重启后工作区记录、卷标识、选中状态正确恢复。
5. 拔卡后工作区显示不可用，新建会话有明确错误，不静默回退。
6. 重新插卡后工作区恢复。
7. 旧记录不加迁移、不丢失。
8. 没有新增/请求存储权限，没有引入 SAF/`content://`。
9. `flutter analyze`、`flutter test` 通过。
10. 真机验证 Host 的内置文件工具和终端能接受外置 cwd；若不能，报告 BLOCKED 并附日志。

## 8. 实施顺序

1. Native `StorageVolumes.kt` + `workspaceInfo.volumes`，用日志确认枚举结果。
2. Dart `WorkspaceVolume` / `WorkspaceInfo` / `WorkspaceRecord.volumeId`。
3. `AppController` 卷列表、`createWorkspace`、`createSession` 前置检查、刷新。
4. 共享新建弹窗，接入工作区页和新会话选择器。
5. 路径显示、不可用状态、刷新按钮、生命周期刷新。
6. 自动化测试与文档更新。
7. 真机验证 SD 创建、拔插卡、重启、旧数据兼容。

## 9. 实现完成后的报告格式

请按以下格式汇报：

```text
完成内容：
- ...

修改文件：
- path: 说明

关键决策：
- ...

验证结果：
- flutter analyze: ...
- flutter test: ...
- 真机/模拟器: 设备、Android 版本、SD 卡、结果
- Host 外部 cwd: 通过/失败/未验证（附日志路径）

已知限制：
- ...

阻塞项：
- ...
```

如果 Host 拒绝外部 cwd，或 SD 卡创建目录失败且无法通过 API 修复，请停止在该点，不要修改 Host sandbox 或引入 All files 权限来绕过。
