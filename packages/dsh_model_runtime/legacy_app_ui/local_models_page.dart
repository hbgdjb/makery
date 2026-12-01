import 'dart:async';

import 'package:dsh_model_runtime/dsh_model_runtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_controller.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';

class LocalModelsPage extends StatefulWidget {
  const LocalModelsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<LocalModelsPage> createState() => _LocalModelsPageState();
}

class _LocalModelsPageState extends State<LocalModelsPage> {
  DshModelRuntime get runtime => widget.controller.modelRuntime;

  StreamSubscription<ModelRuntimeEvent>? _events;
  DeviceProfile? _device;
  StorageInfo? _storage;
  List<ModelDescriptor> _models = const [];
  final Map<String, DownloadSnapshot> _snapshots = {};
  bool _loading = true;
  bool _allowNonCommercial = false;
  bool _onlyRunnable = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _events = runtime.events.listen(_onEvent);
    _load();
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final device = await runtime.probeDevice();
      final storage = await runtime.storageInfo();
      final catalog = await runtime.catalog();
      final allowNonCommercial = await runtime.allowNonCommercial();
      if (!mounted) return;
      setState(() {
        _device = device;
        _storage = storage;
        _models = catalog;
        _allowNonCommercial = allowNonCommercial;
        _loading = false;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _describe(error);
      });
    }
  }

  Future<void> _refreshCatalog() async {
    try {
      final catalog = await runtime.catalog();
      final storage = await runtime.storageInfo();
      if (!mounted) return;
      setState(() {
        _models = catalog;
        _storage = storage;
      });
    } catch (_) {
      // The page keeps the last good snapshot.
    }
  }

  void _onEvent(ModelRuntimeEvent event) {
    if (event is DownloadProgressEvent) {
      setState(() {
        _snapshots[event.modelId] = DownloadSnapshot(
          modelId: event.modelId,
          stage: event.stage,
          receivedBytes: event.receivedBytes,
          totalBytes: event.totalBytes,
          speedBps: event.speedBps,
          etaSeconds: event.etaSeconds,
          currentFile: event.currentFile,
          fileCount: 0,
          source: event.source,
          errorCode: null,
          errorMessage: null,
        );
      });
      return;
    }
    if (event is DownloadStateEvent) {
      setState(() {
        _snapshots[event.modelId] = DownloadSnapshot(
          modelId: event.modelId,
          stage: event.stage,
          receivedBytes: event.receivedBytes,
          totalBytes: event.totalBytes,
          speedBps: 0,
          etaSeconds: 0,
          currentFile: null,
          fileCount: 0,
          source: null,
          errorCode: event.errorCode,
          errorMessage: event.errorMessage,
        );
      });
      if (event.stage == DownloadStage.ready ||
          event.stage == DownloadStage.failed ||
          event.stage == DownloadStage.idle) {
        unawaited(_refreshCatalog());
      }
      if (event.stage == DownloadStage.ready) {
        _show('模型下载完成');
      }
      return;
    }
    if (event is RuntimeErrorEvent) {
      _show(event.message);
    }
  }

  DownloadSnapshot? _snapshotFor(ModelDescriptor model) {
    final live = _snapshots[model.id];
    if (live != null) return live;
    if (model.installState == ModelInstallState.paused ||
        model.installState == ModelInstallState.failed ||
        model.installState == ModelInstallState.downloading ||
        model.installState == ModelInstallState.verifying) {
      return DownloadSnapshot(
        modelId: model.id,
        stage: switch (model.installState) {
          ModelInstallState.paused => DownloadStage.paused,
          ModelInstallState.failed => DownloadStage.failed,
          ModelInstallState.verifying => DownloadStage.verifying,
          _ => DownloadStage.downloading,
        },
        receivedBytes: model.receivedBytes,
        totalBytes: model.totalBytes,
        speedBps: 0,
        etaSeconds: 0,
        currentFile: null,
        fileCount: model.files.length,
        source: null,
        errorCode: null,
        errorMessage: null,
      );
    }
    return null;
  }

  ModelCompatibility _compatibilityFor(ModelDescriptor model) {
    final device = _device;
    if (device == null) {
      return const ModelCompatibility(level: CompatibilityLevel.runnable);
    }
    return evaluateModelCompatibility(
      model: model,
      device: device,
      freeStorageBytes: _storage?.freeBytes ?? 0,
    );
  }

  List<ModelDescriptor> _recommendedForDevice() {
    final device = _device;
    if (device == null) return const [];
    return recommendedModelsForDevice(
      models: _models,
      device: device,
      freeStorageBytes: _storage?.freeBytes ?? 0,
    );
  }

  Future<void> _download(ModelDescriptor model) async {
    final compatibility = _compatibilityFor(model);
    if (compatibility.isBlocked) {
      _show('本机不适用：${compatibility.summary}');
      return;
    }
    if (compatibility.isTight) {
      final proceed = await _confirm(
        '内存偏紧',
        '${compatibility.summary}。继续下载可能卡顿或加载失败，仍要下载？',
        '仍要下载',
      );
      if (!proceed) return;
    }
    try {
      final license = await runtime.licenseStatus(model.id);
      if (!license.accepted) {
        final accepted = await _showLicenseDialog(model, license);
        if (!accepted) return;
        await runtime.acceptLicense(model.id, model.license.version);
      }
      if (!model.commercialUse && !_allowNonCommercial) {
        _show('该模型标记为不可商用；请先打开“允许非商用模型”');
        return;
      }
      if (model.unverified) {
        final proceed = await _confirm(
          '模型未提供 SHA-256',
          '目录中没有该文件的校验值，下载完成后只能记录实际哈希，无法校验完整性。仍要下载？',
          '仍要下载',
        );
        if (!proceed) return;
      }
      await runtime.startDownload(model.id);
      await _refreshCatalog();
    } on PlatformException catch (error) {
      _show(_describe(error));
    }
  }

  Future<bool> _showLicenseDialog(
    ModelDescriptor model,
    LicenseStatus status,
  ) async {
    var checked = false;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('接受许可证 · ${status.license.name}'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    _badge(
                      status.commercialUse ? '可商用' : '禁商用',
                      danger: !status.commercialUse,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      status.license.name,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
                if (status.license.notice != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    status.license.notice!,
                    style: const TextStyle(fontSize: 12, height: 1.5),
                  ),
                ],
                if (status.license.url != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    status.license.url!,
                    style: const TextStyle(fontSize: 11),
                  ),
                  if (!status.license.url!.contains('example.invalid'))
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => runtime.openUrl(status.license.url!),
                        child: const Text('查看全文'),
                      ),
                    ),
                ],
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: checked,
                  onChanged: (value) =>
                      setDialogState(() => checked = value ?? false),
                  title: const Text('我已阅读并同意该许可证'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: checked
                  ? () => Navigator.of(context).pop(true)
                  : null,
              child: const Text('同意并下载'),
            ),
          ],
        ),
      ),
    );
    return result == true;
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _delete(ModelDescriptor model) async {
    final confirmed = await _confirm(
      '删除模型',
      '将删除 ${model.name} 的本地文件，之后需要重新下载。',
      '删除',
    );
    if (!confirmed) return;
    await _run(() => runtime.delete(model.id));
  }

  Future<void> _verify(ModelDescriptor model) async {
    try {
      final result = await runtime.verify(model.id);
      if (!mounted) return;
      if (result.ok) {
        _show('校验通过：${model.name}');
      } else {
        _show(result.message ?? '校验失败');
      }
      await _refreshCatalog();
    } on PlatformException catch (error) {
      _show(_describe(error));
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      await _refreshCatalog();
    } on PlatformException catch (error) {
      _show(_describe(error));
    }
  }

  Future<void> _showEngineStatus() async {
    try {
      final status = await runtime.engineStatus();
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('推理进程'),
          content: Text(
            status.available
                ? '引擎可用：${status.engine}'
                : '引擎未接入\n'
                      '状态：${status.state}\n'
                      '原因：${status.reason ?? '-'}\n'
                      '推理进程 PID：${status.pid}\n'
                      '进程名：${status.processName}\n'
                      '主进程 PID：${status.mainProcessPid}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    } on PlatformException catch (error) {
      _show(_describe(error));
    }
  }

  String _describe(PlatformException error) {
    return switch (error.code) {
      'LICENSE_NOT_ACCEPTED' => '请先阅读并接受模型许可证',
      'COMMERCIAL_BLOCKED' => '该模型不可商用；请先允许非商用模型',
      'INSUFFICIENT_STORAGE' => '存储空间不足',
      'ALREADY_INSTALLED' => '模型已安装，如需重下请先删除',
      'DOWNLOAD_ACTIVE' => '已有下载任务正在进行',
      'DOWNLOAD_NOT_ACTIVE' => '没有可继续的下载',
      'NOT_INSTALLED' => '模型尚未安装',
      'MODEL_NOT_DOWNLOADABLE' => '模型目录尚未配置完整',
      'DEVICE_INCOMPATIBLE' => '本机内存不足，无法运行该模型',
      'ENGINE_NOT_INSTALLED' => '推理引擎尚未接入（第二阶段）',
      'ENGINE_UNAVAILABLE' => '推理进程不可用',
      _ => error.message ?? error.code,
    };
  }

  void _show(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final recommended = _recommendedForDevice();
    final visibleModels = _onlyRunnable
        ? _models
              .where((model) => !_compatibilityFor(model).isBlocked)
              .toList()
        : _models;
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.bg,
        foregroundColor: palette.text,
        elevation: 0,
        title: const Text('本地模型'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: '刷新',
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? Center(child: CircularProgressIndicator(color: palette.accent))
            : ListView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
                children: [
                  if (_error != null) _errorCard(palette, _error!),
                  if (_device != null) _deviceCard(palette, _device!),
                  if (_storage != null) _storageCard(palette, _storage!),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '允许非商用模型',
                      style: TextStyle(color: palette.text, fontSize: 14),
                    ),
                    subtitle: Text(
                      '关闭时，标记为禁商用的模型无法下载',
                      style: TextStyle(color: palette.faint, fontSize: 11),
                    ),
                    value: _allowNonCommercial,
                    activeThumbColor: palette.inverse,
                    onChanged: (value) async {
                      await runtime.setAllowNonCommercial(value);
                      if (!mounted) return;
                      setState(() => _allowNonCommercial = value);
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '仅显示可运行模型',
                      style: TextStyle(color: palette.text, fontSize: 14),
                    ),
                    subtitle: Text(
                      '隐藏本机内存/存储不满足最低要求的模型',
                      style: TextStyle(color: palette.faint, fontSize: 11),
                    ),
                    value: _onlyRunnable,
                    activeThumbColor: palette.inverse,
                    onChanged: (value) {
                      setState(() => _onlyRunnable = value);
                    },
                  ),
                  if (_device != null && recommended.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    _recommendationCard(palette, recommended),
                  ],
                  if (_models.isEmpty)
                    _emptyCard(palette)
                  else if (visibleModels.isEmpty)
                    _filteredEmptyCard(palette)
                  else
                    for (final family in ModelFamily.values)
                      if (visibleModels.any((model) => model.family == family)) ...[
                        SectionHeader(
                          family.label,
                          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
                        ),
                        for (final model in visibleModels.where(
                          (model) => model.family == family,
                        ))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _modelCard(palette, model),
                          ),
                      ],
                  const SizedBox(height: 14),
                  _engineCard(palette),
                  const SizedBox(height: 8),
                  Text(
                    '本地 GGUF 目前只适合纯文本聊天。聊天页请选择「本地纯聊天」预设：'
                    '它不会加载工具、AGENTS.md、图片或网络；生图/TTS/OCR 引擎尚未接入。',
                    style: TextStyle(
                      color: palette.faint,
                      fontSize: 10,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _errorCard(AppPalette palette, String message) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.danger.withValues(alpha: 0.4)),
      ),
      child: Text(
        message,
        style: TextStyle(color: palette.danger, fontSize: 12, height: 1.5),
      ),
    );
  }

  Widget _deviceCard(AppPalette palette, DeviceProfile device) {
    return _card(
      palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.inverse,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  device.deviceTier,
                  style: TextStyle(
                    color: palette.onInverse,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '设备档位 ${device.deviceTier} · ${device.deviceTierLabel}',
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${device.model} · ${device.abi}',
                      style: TextStyle(color: palette.muted, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _kv(palette, '内存', '${device.totalRamMb} MB（可用 ${device.availRamMb} MB）'),
          _kv(palette, '存储', '可用 ${formatBytes(device.freeStorageBytes)}'),
          _kv(palette, 'CPU', '${device.cpuCores} 核 · 推荐 ${device.recommendedQuant}'),
          _kv(
            palette,
            '加速',
            'Vulkan ${device.vulkan ? "可用" : "不可用"} · '
                'OpenCL ${device.opencl ? "检测到" : "未检测到"}',
          ),
        ],
      ),
    );
  }

  Widget _storageCard(AppPalette palette, StorageInfo storage) {
    final used = storage.modelsBytes;
    final total = storage.totalBytes;
    final fraction = total > 0 ? (used / total).clamp(0.0, 1.0) : 0.0;
    return _card(
      palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '模型存储',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '已用 ${formatBytes(used)} · 可用 ${formatBytes(storage.freeBytes)}',
                style: TextStyle(color: palette.muted, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 5,
              backgroundColor: palette.surfaceMuted,
              color: palette.inverse,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            storage.root,
            style: TextStyle(color: palette.faint, fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget _emptyCard(AppPalette palette) {
    return _card(
      palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '模型目录为空',
            style: TextStyle(
              color: palette.text,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '内置目录没有可显示的模型。请检查 android/src/main/assets/model_catalog.json，'
            '或运行 tools/build_catalog.py 补全。',
            style: TextStyle(color: palette.muted, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _filteredEmptyCard(AppPalette palette) {
    return _card(
      palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '当前筛选下没有可运行模型',
            style: TextStyle(
              color: palette.text,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '关闭“仅显示可运行模型”可以查看全部目录和具体不适用原因。',
            style: TextStyle(color: palette.muted, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _recommendationCard(
    AppPalette palette,
    List<ModelDescriptor> recommended,
  ) {
    final device = _device!;
    return _card(
      palette,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 18, color: palette.text),
              const SizedBox(width: 8),
              Text(
                '本机推荐',
                style: TextStyle(
                  color: palette.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                '${device.deviceTier} 档 · ${device.totalRamMb} MB',
                style: TextStyle(color: palette.faint, fontSize: 10),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '按设备档位、最低/推荐内存、可用存储计算；每个类别只列最高一档。',
            style: TextStyle(color: palette.muted, fontSize: 11, height: 1.5),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final model in recommended)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _showDetail(model, _snapshotFor(model)),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: palette.hairline),
                    ),
                    child: Text(
                      '${model.family.label} · ${model.name}',
                      style: TextStyle(color: palette.text, fontSize: 11),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _engineCard(AppPalette palette) {
    return _card(
      palette,
      child: Row(
        children: [
          Icon(Icons.memory_rounded, size: 18, color: palette.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '推理引擎：llama.cpp（CPU，独立 :inference 进程）',
                  style: TextStyle(color: palette.text, fontSize: 13),
                ),
                Text(
                  '当前只支持文本 GGUF 聊天；工具调用、生图/TTS/OCR 尚未接入',
                  style: TextStyle(color: palette.faint, fontSize: 11),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _showEngineStatus,
            child: const Text('检查进程'),
          ),
        ],
      ),
    );
  }

  Widget _modelCard(AppPalette palette, ModelDescriptor model) {
    final snapshot = _snapshotFor(model);
    final stage = snapshot?.stage ?? DownloadStage.idle;
    final active = snapshot?.isActive == true;
    final installed = model.installed;
    final compatibility = _compatibilityFor(model);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _showDetail(model, snapshot),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: compatibility.isRecommended
                ? palette.inverse.withValues(alpha: 0.35)
                : palette.hairline,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(_familyIcon(model.family), size: 18, color: palette.muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    model.name,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                _statusChip(palette, model, stage),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${model.engine} · ${model.quantization} · ${formatBytes(model.totalBytes)}'
              ' · 最低 ${model.minRamMb} MB',
              style: TextStyle(color: palette.muted, fontSize: 11),
            ),
            if (model.sharedFiles.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                '含共享组件 ${formatBytes(model.sharedBytes)}'
                '（本体 ${formatBytes(model.ownBytes)}）',
                style: TextStyle(color: palette.faint, fontSize: 10),
              ),
            ],
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (model.commercialUse == false) _badge('禁商用', danger: true)
                else _badge('可商用'),
                if (model.unverified) _badge('未校验', danger: true),
                if (model.sharedFiles.isNotEmpty) _badge('含共享组件'),
                _badge(
                  compatibility.level.label,
                  danger: compatibility.isBlocked || compatibility.isTight,
                ),
                if (compatibility.gpuFallback) _badge('CPU 回退'),
                if (model.verified == true && installed) _badge('已校验'),
                if (model.installState == ModelInstallState.updateAvailable)
                  _badge('有更新'),
              ],
            ),
            if (compatibility.isBlocked || compatibility.isTight) ...[
              const SizedBox(height: 4),
              Text(
                compatibility.summary,
                style: TextStyle(
                  color: compatibility.isBlocked
                      ? palette.danger
                      : palette.muted,
                  fontSize: 10,
                  height: 1.4,
                ),
              ),
            ],
            if (snapshot != null &&
                (active || stage == DownloadStage.paused || stage == DownloadStage.failed)) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: snapshot.totalBytes > 0 ? snapshot.fraction : null,
                minHeight: 5,
                backgroundColor: palette.surfaceMuted,
                color: palette.inverse,
              ),
              const SizedBox(height: 4),
              Text(
                _progressText(snapshot),
                style: TextStyle(color: palette.muted, fontSize: 11),
              ),
              if (snapshot.errorMessage != null)
                Text(
                  '${snapshot.errorCode ?? "ERROR"}：${snapshot.errorMessage}',
                  style: TextStyle(color: palette.danger, fontSize: 11),
                ),
            ],
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: _actions(palette, model, snapshot, stage, installed),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions(
    AppPalette palette,
    ModelDescriptor model,
    DownloadSnapshot? snapshot,
    DownloadStage stage,
    bool installed,
  ) {
    final buttons = <Widget>[];
    final compatibility = _compatibilityFor(model);
    void add(
      String label,
      Future<void> Function()? action, {
      bool primary = false,
    }) {
      buttons.add(
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: primary
              ? FilledButton(
                  onPressed: action,
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.inverse,
                    foregroundColor: palette.onInverse,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(label),
                )
              : OutlinedButton(
                  onPressed: action,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.text,
                    side: BorderSide(color: palette.hairline),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(label),
                ),
        ),
      );
    }

    if (installed) {
      if (model.installState == ModelInstallState.updateAvailable) {
        add('更新', () => _download(model), primary: true);
      }
      add('校验', () => _verify(model));
      add('删除', () => _delete(model));
      return buttons;
    }
    if (stage == DownloadStage.downloading ||
        stage == DownloadStage.verifying ||
        stage == DownloadStage.queued) {
      if (stage != DownloadStage.verifying) {
        add('暂停', () => _run(() => runtime.pause(model.id)));
      }
      add('取消', () => _run(() => runtime.cancel(model.id)));
      return buttons;
    }
    if (stage == DownloadStage.paused || stage == DownloadStage.failed) {
      add('继续', () => _run(() => runtime.resume(model.id)), primary: true);
      add('取消', () => _run(() => runtime.cancel(model.id)));
      return buttons;
    }
    final blocked = model.disabled || compatibility.isBlocked;
    add(
      blocked
          ? (model.disabled ? '暂不可用' : '不适用')
          : model.downloadable
          ? '下载'
          : '目录待补全',
      blocked || !model.downloadable ? null : () => _download(model),
      primary: !blocked && model.downloadable,
    );
    return buttons;
  }

  void _showDetail(ModelDescriptor model, DownloadSnapshot? snapshot) {
    final palette = context.palette;
    final compatibility = _compatibilityFor(model);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.bg,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  model.name,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  model.description,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                _kv(palette, '引擎', '${model.engine} · ${model.format}'),
                _kv(palette, '量化', model.quantization),
                _kv(palette, '体积', formatBytes(model.totalBytes)),
                if (model.sharedFiles.isNotEmpty)
                  _kv(
                    palette,
                    '构成',
                    '本体 ${formatBytes(model.ownBytes)} + '
                        '共享 ${formatBytes(model.sharedBytes)}',
                  ),
                _kv(palette, '内存', '最低 ${model.minRamMb} MB · 推荐 ${model.recommendedRamMb} MB'),
                _kv(palette, '档位', model.tier),
                _kv(palette, '许可证', model.license.name),
                _kv(palette, '版本', model.version),
                _kv(palette, '兼容性', compatibility.level.label),
                if (compatibility.reasons.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Text(
                      compatibility.summary,
                      style: TextStyle(
                        color: compatibility.isBlocked
                            ? palette.danger
                            : palette.muted,
                        fontSize: 11,
                        height: 1.5,
                      ),
                    ),
                  ),
                if (model.pendingReason != null)
                  _kv(palette, '目录状态', model.pendingReason!),
                const SizedBox(height: 12),
                Text(
                  '文件',
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                for (final file in model.files)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            file.name,
                            style: TextStyle(
                              color: palette.muted,
                              fontSize: 11,
                            ),
                          ),
                        ),
                        Text(
                          formatBytes(file.size),
                          style: TextStyle(
                            color: palette.faint,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (model.sharedFiles.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '共享组件',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final shared in model.sharedFiles)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${shared.name} · ${shared.fileName}',
                                  style: TextStyle(
                                    color: palette.muted,
                                    fontSize: 11,
                                  ),
                                ),
                                if (shared.note != null)
                                  Text(
                                    shared.note!,
                                    style: TextStyle(
                                      color: palette.faint,
                                      fontSize: 10,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            formatBytes(shared.size),
                            style: TextStyle(
                              color: palette.faint,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (snapshot != null) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: snapshot.totalBytes > 0 ? snapshot.fraction : null,
                    backgroundColor: palette.surfaceMuted,
                    color: palette.inverse,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _progressText(snapshot),
                    style: TextStyle(color: palette.muted, fontSize: 11),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: _actions(
                    palette,
                    model,
                    snapshot,
                    snapshot?.stage ?? DownloadStage.idle,
                    model.installed,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusChip(AppPalette palette, ModelDescriptor model, DownloadStage stage) {
    if (model.disabled) {
      return _badge('暂不可用', danger: true);
    }
    final (label, danger) = switch (model.installState) {
      ModelInstallState.ready => (model.verified ? '已校验' : '已就绪', false),
      ModelInstallState.updateAvailable => ('有更新', false),
      ModelInstallState.downloading => ('下载中', false),
      ModelInstallState.verifying => ('校验中', false),
      ModelInstallState.paused => ('已暂停', false),
      ModelInstallState.failed => ('失败', true),
      ModelInstallState.pending => ('目录待补全', true),
      ModelInstallState.notInstalled => (
        stage == DownloadStage.idle ? '未下载' : '未就绪',
        false,
      ),
    };
    return _badge(label, danger: danger);
  }

  Widget _badge(String text, {bool danger = false}) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: danger
            ? palette.danger.withValues(alpha: 0.08)
            : palette.surfaceMuted,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: danger
              ? palette.danger.withValues(alpha: 0.35)
              : palette.hairline,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: danger ? palette.danger : palette.muted,
          fontSize: 10,
        ),
      ),
    );
  }

  Widget _card(AppPalette palette, {required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.hairline),
      ),
      child: child,
    );
  }

  Widget _kv(AppPalette palette, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 58,
            child: Text(
              label,
              style: TextStyle(color: palette.faint, fontSize: 11),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(color: palette.muted, fontSize: 11, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  String _progressText(DownloadSnapshot snapshot) {
    final parts = <String>[
      '${(snapshot.fraction * 100).toStringAsFixed(1)}%',
      '${formatBytes(snapshot.receivedBytes)} / ${formatBytes(snapshot.totalBytes)}',
    ];
    if (snapshot.speedBps > 0) parts.add(formatSpeed(snapshot.speedBps));
    if (snapshot.etaSeconds > 0) parts.add('剩余 ${formatEta(snapshot.etaSeconds)}');
    if (snapshot.stage == DownloadStage.verifying) parts.add('SHA-256 校验中');
    if (snapshot.currentFile != null) parts.add(snapshot.currentFile!);
    return parts.join(' · ');
  }

  IconData _familyIcon(ModelFamily family) => switch (family) {
    ModelFamily.llm => Icons.chat_bubble_outline_rounded,
    ModelFamily.image => Icons.image_outlined,
    ModelFamily.tts => Icons.record_voice_over_outlined,
    ModelFamily.ocr => Icons.document_scanner_outlined,
    ModelFamily.other => Icons.widgets_outlined,
  };
}
