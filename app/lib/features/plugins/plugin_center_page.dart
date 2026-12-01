import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app_controller.dart';
import '../../core/plugins/plugin_models.dart';
import '../../core/plugins/plugin_repository.dart';
import '../../ui/settings_widgets.dart';
import '../../ui/theme.dart';
import '../../ui/widgets.dart';
import 'dsh_web.dart';
import 'plugin_catalog_detail_page.dart';
import 'plugin_detail_page.dart';
import 'plugin_install_flow_page.dart';

/// Native plugin center.
///
/// P1 exposes installed/system bundles, their details and enable switches.
/// Discover/index browsing and package installation arrive in the next phase;
/// the 内核 Web UI remains the fallback for those operations.
class PluginCenterPage extends StatefulWidget {
  const PluginCenterPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<PluginCenterPage> createState() => _PluginCenterPageState();
}

class _PluginCenterPageState extends State<PluginCenterPage> {
  late final PluginRepository _repository;
  final TextEditingController _search = TextEditingController();
  final TextEditingController _catalogSearch = TextEditingController();
  PluginInventory _inventory = const PluginInventory();
  bool _loading = true;
  String? _error;
  String? _busyKey;
  String _query = '';
  int _tab = 0;
  List<PluginIndex> _indexes = const [];
  bool _indexesLoading = false;
  String? _indexesError;
  String? _selectedIndexUrl;
  PluginCatalogPage? _catalogPage;
  bool _catalogLoading = false;
  String? _catalogError;
  String _catalogQuery = '';
  Timer? _searchDebounce;
  bool _checkingUpdates = false;
  PluginSettings _settings = const PluginSettings();
  bool _settingsLoading = false;
  PluginOperation? _lastOperation;
  StreamSubscription<Map<String, dynamic>>? _eventSubscription;
  int _catalogGeneration = 0;
  int _indexGeneration = 0;

  @override
  void initState() {
    super.initState();
    _repository = PluginRepository(MobilePluginApi(widget.controller.client));
    _load();
    _loadSettings();
    _loadLastOperation();
    _eventSubscription = widget.controller.client.events.listen(_onClientEvent);
  }

  @override
  void dispose() {
    _search.dispose();
    _catalogSearch.dispose();
    _searchDebounce?.cancel();
    _eventSubscription?.cancel();
    super.dispose();
  }

  String _message(Object error) => PluginFailure.from(error).friendlyMessage;

  void _onClientEvent(Map<String, dynamic> event) {
    if (event['event'] != 'plugin.operation') return;
    final data = event['data'];
    if (data is! Map) return;
    final operation = PluginOperation.fromMap(data);
    if (operation.operationId.isEmpty) return;
    if (!mounted) return;
    setState(() => _lastOperation = operation);
    if (operation.isDone) {
      unawaited(_load(quiet: true));
    }
  }

  Future<void> _loadSettings() async {
    if (_settingsLoading) return;
    _settingsLoading = true;
    try {
      final settings = await _repository.settings();
      if (!mounted) return;
      setState(() => _settings = settings);
    } catch (_) {
      // Older gateways do not implement plugin settings; keep the default.
    } finally {
      _settingsLoading = false;
    }
  }

  Future<void> _loadLastOperation() async {
    try {
      final operation = await _repository.lastOperation();
      if (!mounted || operation == null) return;
      setState(() => _lastOperation = operation);
    } catch (_) {
      // Older gateways may not expose it.
    }
  }

  Future<bool> _load({bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final inventory = await _repository.load(includeRows: false);
      if (!mounted) return false;
      setState(() {
        _inventory = inventory;
        _loading = false;
        _error = null;
      });
      return true;
    } catch (exception) {
      if (!mounted) return false;
      if (quiet && !_inventory.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('刷新失败：${_message(exception)}')));
        return false;
      }
      setState(() {
        _loading = false;
        _error = _message(exception);
      });
      return false;
    }
  }

  Future<bool> _confirmDisable(String title, String message) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('停用'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _toggleBundle(PluginBundle bundle, bool enabled) async {
    if (_busyKey != null) return;
    if (!enabled) {
      final confirmed = await _confirmDisable(
        '停用 ${bundle.title}',
        '停用后该 Bundle 的插件会停止运行，相关功能可能立即不可用。'
            '如果 Host 要求重启，重启后才会完全生效。',
      );
      if (!confirmed || !mounted) return;
    }
    setState(() => _busyKey = 'bundle:${bundle.name}');
    try {
      final result = await _repository.setBundleEnabled(bundle.name, enabled);
      final reloaded = await _load(quiet: true);
      if (!mounted) return;
      if (!reloaded) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('切换已提交，但刷新插件列表失败，请手动刷新。')));
        return;
      }
      final restart = _needsRestart(result);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            restart
                ? '已保存 ${bundle.name}；重启本机 Agent 后生效'
                : '${enabled ? '已启用' : '已停用'} ${bundle.name}',
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('切换失败：${_message(exception)}')));
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _toggleEntry(PluginEntry entry, bool enabled) async {
    if (_busyKey != null || entry.entryId.isEmpty) return;
    if (!enabled) {
      final confirmed = await _confirmDisable(
        '停用插件条目',
        '停用 ${entry.label} 后，依赖它的功能可能立即不可用。',
      );
      if (!confirmed || !mounted) return;
    }
    setState(() => _busyKey = 'entry:${entry.entryId}');
    try {
      final result = await _repository.setPluginEnabled(entry.entryId, enabled);
      final reloaded = await _load(quiet: true);
      if (!mounted) return;
      if (!reloaded) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('切换已提交，但刷新插件列表失败，请手动刷新。')));
        return;
      }
      final restart = _needsRestart(result);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            restart
                ? '已保存 ${entry.label}；重启本机 Agent 后生效'
                : '${enabled ? '已启用' : '已停用'} ${entry.label}',
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('切换失败：${_message(exception)}')));
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  bool _needsRestart(Map<String, dynamic> result) =>
      result['application'] == 'restart-required' ||
      result['restartRequired'] == true;

  static const String _defaultIndexSeededKey = 'plugin_default_index_seeded_v1';

  /// Add the community index once on a fresh profile. The flag is written only
  /// after the Host accepts it, so a failed attempt retries on the next open.
  Future<List<PluginIndex>> _withDefaultIndex(List<PluginIndex> indexes) async {
    if (indexes.isNotEmpty) return indexes;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_defaultIndexSeededKey) == true) return indexes;
    try {
      await _repository.setIndexes(const [kDefaultPluginIndexUrl]);
      await prefs.setBool(_defaultIndexSeededKey, true);
      final reloaded = await _repository.loadIndexes();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已添加社区插件索引')));
      }
      return reloaded;
    } catch (_) {
      return indexes;
    }
  }

  Future<bool> _loadIndexes({bool loadCatalog = true}) async {
    if (_indexesLoading) return false;
    final generation = ++_indexGeneration;
    setState(() {
      _indexesLoading = true;
      _indexesError = null;
    });
    try {
      final indexes = await _withDefaultIndex(await _repository.loadIndexes());
      if (!mounted || generation != _indexGeneration) return false;
      final current = _selectedIndexUrl;
      setState(() {
        _indexes = indexes;
        _indexesLoading = false;
        if (current == null || !indexes.any((index) => index.url == current)) {
          _selectedIndexUrl = indexes.isEmpty ? null : indexes.first.url;
        }
      });
      if (loadCatalog && _selectedIndexUrl != null) {
        await _loadCatalog(reset: true);
      }
      return true;
    } catch (exception) {
      if (!mounted || generation != _indexGeneration) return false;
      setState(() {
        _indexesLoading = false;
        _indexesError = _message(exception);
      });
      return false;
    }
  }

  Future<void> _loadCatalog({bool reset = false, bool refresh = false}) async {
    final url = _selectedIndexUrl;
    if (url == null) return;
    final generation = ++_catalogGeneration;
    final previous = _catalogPage;
    final query = _catalogQuery;
    setState(() {
      _catalogLoading = true;
      _catalogError = null;
      if (reset) _catalogPage = null;
    });
    try {
      final page = await _repository.catalog(
        url: url,
        query: query,
        offset: reset ? 0 : (previous?.nextOffset ?? 0),
        limit: 30,
        refresh: refresh,
      );
      if (!mounted || generation != _catalogGeneration) return;
      setState(() {
        _catalogLoading = false;
        if (reset || previous == null || previous.url != page.url) {
          _catalogPage = page;
        } else {
          _catalogPage = PluginCatalogPage(
            url: page.url,
            title: page.title,
            description: page.description,
            fetchedAt: page.fetchedAt,
            entries: [...previous.entries, ...page.entries],
            total: page.total,
            nextOffset: page.nextOffset,
          );
        }
      });
    } catch (exception) {
      if (!mounted || generation != _catalogGeneration) return;
      setState(() {
        _catalogLoading = false;
        _catalogError = _message(exception);
      });
    }
  }

  void _onCatalogQueryChanged(String value) {
    _catalogQuery = value;
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _loadCatalog(reset: true);
    });
  }

  Future<void> _selectIndex(PluginIndex index) async {
    if (_selectedIndexUrl == index.url) return;
    setState(() {
      _selectedIndexUrl = index.url;
      _catalogPage = null;
      _catalogError = null;
    });
    await _loadCatalog(reset: true);
  }

  Future<void> _addIndex() async {
    final field = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('添加插件索引'),
        content: TextField(
          controller: field,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'https://example.com/dsh-plugins.json',
            helperText: '必须使用 HTTPS；索引由本机 Agent 拉取。',
          ),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(field.text.trim()),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    field.dispose();
    if (url == null || url.isEmpty || !mounted) return;
    final parsed = Uri.tryParse(url);
    final loopback = parsed?.host == '127.0.0.1' || parsed?.host == '10.0.2.2';
    if (parsed == null ||
        (parsed.scheme != 'https' && !(parsed.scheme == 'http' && loopback)) ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty ||
        parsed.fragment.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('索引 URL 必须是无凭据、无 fragment 的 HTTPS 地址（回环地址可用 HTTP）'),
        ),
      );
      return;
    }
    if (_indexes.length >= 10) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('最多只能配置 10 个索引')));
      return;
    }
    if (_indexes.any((index) => index.url == url)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('该索引已存在')));
      return;
    }
    try {
      await _repository.setIndexes([
        ..._indexes.map((index) => index.url),
        url,
      ]);
      if (!mounted) return;
      setState(() => _selectedIndexUrl = url);
      await _loadIndexes();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('添加索引失败：${_message(exception)}')));
    }
  }

  Future<void> _removeIndex(PluginIndex index) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除索引'),
        content: Text('删除索引不会卸载已经安装的插件。确定删除 ${index.title}？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _repository.setIndexes(
        _indexes
            .where((item) => item.url != index.url)
            .map((item) => item.url)
            .toList(),
      );
      if (!mounted) return;
      if (_selectedIndexUrl == index.url) {
        _selectedIndexUrl = null;
        _catalogPage = null;
      }
      await _loadIndexes();
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('删除索引失败：${_message(exception)}')));
    }
  }

  Future<void> _refreshIndex(PluginIndex index) async {
    try {
      await _repository.catalog(url: index.url, limit: 1, refresh: true);
      if (!mounted) return;
      final reloaded = await _loadIndexes(
        loadCatalog: _selectedIndexUrl == index.url,
      );
      if (!mounted) return;
      if (!reloaded) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已刷新 ${index.title}')));
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('刷新失败：${_message(exception)}')));
      await _loadIndexes(loadCatalog: false);
    }
  }

  Future<void> _openCatalogDetail(PluginCatalogEntry entry) async {
    final url = _selectedIndexUrl;
    if (url == null) return;
    final title = _catalogPage?.title ?? '';
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PluginCatalogDetailPage(
          controller: widget.controller,
          repository: _repository,
          indexUrl: url,
          indexTitle: title.isEmpty ? url : title,
          entry: entry,
        ),
      ),
    );
    if (!mounted) return;
    if (changed == true) {
      await _load();
      await _loadIndexes();
    }
  }

  Future<void> _installCatalogEntry(PluginCatalogEntry entry) async {
    final version = entry.defaultVersionInfo;
    if (version == null || !version.compatible) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('该插件没有与当前运行时兼容的版本')));
      return;
    }
    if (entry.isInstalled && !entry.hasUpdate) return;
    final update = entry.hasUpdate;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(update ? '更新插件' : '安装插件'),
        content: Text(
          update
              ? '将把 ${entry.name} 更新到 ${version.version}。'
                    '更新由本机 Agent 执行，完成后插件重新加载，连接可能短暂中断。'
              : '将安装 ${entry.name}@${version.version}。'
                    '插件以本机权限运行，只安装你信任的来源。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(update ? '更新' : '安装'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final spec = version.spec ?? '${entry.name}@${version.version}';
    final registry = version.registry;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PluginInstallFlowPage(
          controller: widget.controller,
          repository: _repository,
          kind: update ? 'update' : 'install',
          title: update ? '更新插件' : '安装插件',
          target: '${entry.name}@${version.version}',
          start: () => update
              ? _repository.update(name: entry.name, version: version.version)
              : _repository.install(
                  spec: spec,
                  registry: registry,
                  expectedName: entry.name,
                  expectedVersion: version.version,
                ),
        ),
      ),
    );
    if (!mounted) return;
    if (changed == true) {
      await _load();
      await _loadIndexes();
    }
  }

  Future<void> _checkUpdates() async {
    if (_checkingUpdates) return;
    final names = _inventory.bundles
        .where((bundle) => bundle.installed && bundle.canUpdate)
        .map((bundle) => bundle.name)
        .toList();
    if (names.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有可检查更新的插件')));
      return;
    }
    setState(() => _checkingUpdates = true);
    try {
      final updates = await _repository.checkUpdates(names);
      if (!mounted) return;
      final map = {for (final update in updates) update.name: update};
      final bundles = _inventory.bundles.map((bundle) {
        final update = map[bundle.name];
        if (update != null && update.hasUpdate) {
          return bundle.copyWith(latestVersion: update.latest);
        }
        return bundle.copyWith(clearLatestVersion: true);
      }).toList();
      setState(() {
        _inventory = PluginInventory(
          bundles: bundles,
          entries: _inventory.entries,
        );
        _checkingUpdates = false;
      });
      final count = updates.where((update) => update.hasUpdate).length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(count == 0 ? '已是最新版本' : '发现 $count 个可更新插件')),
      );
    } catch (exception) {
      if (!mounted) return;
      setState(() => _checkingUpdates = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('检查更新失败：${_message(exception)}')));
    }
  }

  Future<void> _openDetail(PluginBundle bundle) async {
    var target = bundle;
    try {
      final full = await _repository.load(
        includeEntries: false,
        includeRows: true,
      );
      for (final item in full.bundles) {
        if (item.name == bundle.name) {
          target = item;
          break;
        }
      }
    } catch (_) {
      // Keep the list snapshot if the detail refresh fails.
    }
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PluginDetailPage(
          controller: widget.controller,
          repository: _repository,
          bundle: target,
        ),
      ),
    );
    if (mounted) await _load(quiet: true);
  }

  Future<void> _openWeb() => openDshWeb(context, widget.controller);

  Future<void> _refreshCurrent() async {
    final future = switch (_tab) {
      1 => _loadIndexes(),
      2 => _loadIndexes(loadCatalog: false),
      _ => _load(),
    };
    await future;
  }

  Future<void> _toggleAdvancedSettings() async {
    if (_settingsLoading) return;
    final enabling = !_settings.allowAdvancedSources;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(enabling ? '开启高级安装来源' : '关闭高级安装来源'),
        content: Text(
          enabling
              ? '开启后允许输入本地路径、file:/git/tarball 和自定义 registry。'
                    '这些来源会在 Host 进程内执行代码，风险明显高于索引安装。'
                    '只在你完全信任来源时使用。'
              : '关闭后只能从已配置的索引安装 registry 包。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(enabling ? '开启' : '关闭'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _settingsLoading = true);
    try {
      final settings = await _repository.setSettings(
        allowAdvancedSources: enabling,
      );
      if (!mounted) return;
      setState(() => _settings = settings);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(enabling ? '高级安装来源已开启' : '高级安装来源已关闭')),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('设置失败：${_message(exception)}')));
    } finally {
      if (mounted) setState(() => _settingsLoading = false);
    }
  }

  Future<void> _openAdvancedInstall() async {
    if (!_settings.allowAdvancedSources) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先开启高级安装来源')));
      return;
    }
    final specField = TextEditingController();
    final registryField = TextEditingController();
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('高级安装'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '支持本地路径、file:/link:、git/tarball 和自定义 registry。'
                '包会在 Host 进程内运行，只继续你信任的来源。',
                style: TextStyle(fontSize: 12, height: 1.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: specField,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '安装 spec',
                  hintText: '例如 /path/to/plugin 或 git+https://...',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: registryField,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'registry（可选）',
                  hintText: 'https://registry.example.com/',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              final spec = specField.text.trim();
              if (spec.isEmpty) return;
              Navigator.of(dialogContext)
                  .pop({'spec': spec, 'registry': registryField.text.trim()});
            },
            child: const Text('继续'),
          ),
        ],
      ),
    );
    specField.dispose();
    registryField.dispose();
    if (values == null || !mounted) return;
    final spec = values['spec'] ?? '';
    final registry = values['registry'] ?? '';
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PluginInstallFlowPage(
          controller: widget.controller,
          repository: _repository,
          kind: 'install',
          title: '高级安装',
          target: spec,
          start: () => _repository.install(
            spec: spec,
            registry: registry.isEmpty ? null : registry,
            advanced: true,
          ),
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _openLastOperation() async {
    final operation = _lastOperation;
    if (operation == null) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PluginInstallFlowPage(
          controller: widget.controller,
          repository: _repository,
          kind: operation.kind,
          title: '插件操作',
          target: operation.target,
          start: () async => operation,
        ),
      ),
    );
    if (mounted) await _load(quiet: true);
  }

  bool _showOperation(PluginOperation operation) {
    if (operation.isRunning ||
        operation.failed ||
        operation.interrupted ||
        operation.isUnknown) {
      return true;
    }
    final timestamp = operation.finishedAt ?? operation.startedAt;
    if (timestamp <= 0) return false;
    final age = DateTime.now().millisecondsSinceEpoch - timestamp;
    return age < const Duration(hours: 24).inMilliseconds;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.bg,
        foregroundColor: palette.text,
        elevation: 0,
        title: const Text('插件中心'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _refreshCurrent,
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            onSelected: (value) {
              if (value == 'web') _openWeb();
              if (value == 'refresh') _refreshCurrent();
              if (value == 'updates') _checkUpdates();
              if (value == 'advanced') _toggleAdvancedSettings();
              if (value == 'advanced_install') _openAdvancedInstall();
              if (value == 'operation') _openLastOperation();
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'updates', child: Text('检查插件更新')),
              const PopupMenuItem(value: 'refresh', child: Text('刷新当前页')),
              if (_lastOperation != null)
                const PopupMenuItem(
                  value: 'operation',
                  child: Text('查看上次插件操作'),
                ),
              PopupMenuItem(
                value: 'advanced',
                child: Text(
                  _settings.allowAdvancedSources ? '关闭高级安装来源' : '开启高级安装来源',
                ),
              ),
              if (_settings.allowAdvancedSources)
                const PopupMenuItem(
                  value: 'advanced_install',
                  child: Text('高级安装…'),
                ),
              const PopupMenuItem(value: 'web', child: Text('在内核 Web 中打开')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '插件以本机权限运行，可能读取工作区、网络和本机配置。只安装你信任的来源。',
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _PluginTabs(
                    selected: _tab,
                    onChanged: (index) {
                      setState(() => _tab = index);
                      if (index >= 1 && _indexes.isEmpty && !_indexesLoading) {
                        _loadIndexes(loadCatalog: index == 1);
                      } else if (index == 1 &&
                          _catalogPage == null &&
                          !_catalogLoading &&
                          _selectedIndexUrl != null) {
                        _loadCatalog(reset: true);
                      }
                    },
                  ),
                ],
              ),
            ),
            if (_lastOperation != null && _showOperation(_lastOperation!))
              _OperationBanner(
                operation: _lastOperation!,
                onTap: _openLastOperation,
              ),
            if (_tab == 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: TextField(
                  controller: _search,
                  onChanged: (value) => setState(() => _query = value),
                  style: TextStyle(color: palette.text, fontSize: 14),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '搜索插件、bundle...',
                    hintStyle: TextStyle(color: palette.faint, fontSize: 13),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 19,
                      color: palette.faint,
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除',
                            icon: Icon(
                              Icons.close_rounded,
                              size: 17,
                              color: palette.faint,
                            ),
                            onPressed: () {
                              _search.clear();
                              setState(() => _query = '');
                            },
                          ),
                    filled: true,
                    fillColor: palette.surfaceMuted,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
            Expanded(child: _body(palette)),
          ],
        ),
      ),
    );
  }

  Widget _body(AppPalette palette) {
    switch (_tab) {
      case 1:
        return _discoverTab(palette);
      case 2:
        return _indexesTab(palette);
      default:
        return _installedTab(palette);
    }
  }

  Widget _discoverTab(AppPalette palette) {
    if (_indexesLoading && _indexes.isEmpty) return const SettingsLoading();
    if (_indexesError != null && _indexes.isEmpty) {
      return SettingsError(
        message: _indexesError!,
        onRetry: () => _loadIndexes(),
      );
    }
    if (_indexes.isEmpty) {
      return SettingsEmpty(
        icon: Icons.explore_outlined,
        title: '还没有插件索引',
        subtitle: '添加一个 HTTPS 索引，或从已安装的索引浏览插件。索引由本机 Agent 拉取。',
        action: FilledButton.icon(
          onPressed: _addIndex,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('添加索引'),
        ),
      );
    }
    final page = _catalogPage;
    return Column(
      children: [
        if (_indexes.length > 1)
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              itemCount: _indexes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final item = _indexes[index];
                return _IndexPill(
                  label: item.title,
                  selected: item.url == _selectedIndexUrl,
                  onTap: () => _selectIndex(item),
                );
              },
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _indexes.first.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.muted, fontSize: 12),
                  ),
                ),
                InkWell(
                  onTap: () => _refreshIndex(_indexes.first),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.refresh_rounded,
                      size: 17,
                      color: palette.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
          child: TextField(
            controller: _catalogSearch,
            onChanged: _onCatalogQueryChanged,
            style: TextStyle(color: palette.text, fontSize: 14),
            decoration: InputDecoration(
              isDense: true,
              hintText: '搜索索引中的插件...',
              hintStyle: TextStyle(color: palette.faint, fontSize: 13),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 19,
                color: palette.faint,
              ),
              suffixIcon: _catalogQuery.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除',
                      icon: Icon(
                        Icons.close_rounded,
                        size: 17,
                        color: palette.faint,
                      ),
                      onPressed: () {
                        _catalogSearch.clear();
                        _onCatalogQueryChanged('');
                      },
                    ),
              filled: true,
              fillColor: palette.surfaceMuted,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
        Expanded(
          child: _catalogLoading && page == null
              ? const SettingsLoading()
              : _catalogError != null && page == null
              ? SettingsError(
                  message: _catalogError!,
                  onRetry: () => _loadCatalog(reset: true),
                )
              : page == null
              ? const SettingsEmpty(
                  icon: Icons.explore_outlined,
                  title: '选择索引',
                  subtitle: '选择一个索引开始浏览。',
                )
              : page.entries.isEmpty
              ? SettingsEmpty(
                  icon: Icons.search_off_rounded,
                  title: _catalogQuery.isEmpty ? '索引里还没有插件' : '没有匹配的插件',
                  subtitle: _catalogQuery.isEmpty ? null : '换个关键词试试。',
                )
              : Column(
                  children: [
                    if (_catalogError != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        child: Text(
                          _catalogError!,
                          style: TextStyle(
                            color: palette.danger,
                            fontSize: 11.5,
                            height: 1.4,
                          ),
                        ),
                      ),
                    Expanded(child: _catalogList(palette, page)),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _catalogList(AppPalette palette, PluginCatalogPage page) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${page.total} 个插件',
                  style: TextStyle(color: palette.faint, fontSize: 11.5),
                ),
              ),
              if (page.fetchedAt != null)
                Text(
                  '缓存于 ${_timeLabel(page.fetchedAt!)}',
                  style: TextStyle(color: palette.faint, fontSize: 10.5),
                ),
            ],
          ),
        ),
        for (final entry in page.entries) ...[
          _CatalogEntryCard(
            entry: entry,
            onTap: () => _openCatalogDetail(entry),
            onInstall: () => _installCatalogEntry(entry),
          ),
          const SizedBox(height: 8),
        ],
        if (_catalogLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: SettingsLoading(),
          )
        else if (page.hasMore)
          OutlinedButton(
            onPressed: () => _loadCatalog(),
            child: const Text('加载更多'),
          ),
      ],
    );
  }

  Widget _indexesTab(AppPalette palette) {
    if (_indexesLoading && _indexes.isEmpty) return const SettingsLoading();
    if (_indexesError != null && _indexes.isEmpty) {
      return SettingsError(
        message: _indexesError!,
        onRetry: () => _loadIndexes(loadCatalog: false),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
          child: Text(
            '索引由本机 Agent 拉取，删除索引不会卸载已安装的插件。',
            style: TextStyle(color: palette.muted, fontSize: 12, height: 1.5),
          ),
        ),
        if (_indexesError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              _indexesError!,
              style: TextStyle(
                color: palette.danger,
                fontSize: 11.5,
                height: 1.4,
              ),
            ),
          ),
        if (_indexes.isEmpty)
          SettingsEmpty(
            icon: Icons.travel_explore_rounded,
            title: '还没有插件索引',
            subtitle: '添加一个 HTTPS 索引后，可在「发现」里浏览和安装插件。',
            action: FilledButton.icon(
              onPressed: _addIndex,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('添加索引'),
            ),
          )
        else ...[
          SettingsGroup(
            children: [
              for (final index in _indexes)
                _IndexTile(
                  index: index,
                  onRefresh: () => _refreshIndex(index),
                  onDelete: () => _removeIndex(index),
                ),
            ],
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _addIndex,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('添加索引'),
          ),
        ],
      ],
    );
  }

  String _timeLabel(int timestamp) {
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
    final now = DateTime.now();
    final time =
        '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')}';
    if (date.year == now.year &&
        date.month == now.month &&
        date.day == now.day) {
      return time;
    }
    return '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')} $time';
  }

  Widget _installedTab(AppPalette palette) {
    if (_loading) return const SettingsLoading();
    if (_error != null) {
      return SettingsError(message: _error!, onRetry: () => _load());
    }
    if (_inventory.isEmpty) {
      return SettingsEmpty(
        icon: Icons.extension_outlined,
        title: '还没有插件',
        subtitle: '本机 Agent 尚未返回插件列表。请确认运行时已启动，然后重试。',
        action: TextButton(onPressed: () => _load(), child: const Text('重试')),
      );
    }
    final inventory = _inventory.filtered(_query);
    final kernel = inventory.kernelBundles;
    final protected = inventory.protectedBundles;
    final installed = inventory.installedBundles;
    final optional = inventory.optionalBundles;
    final unmanaged = inventory.unmanagedBundles;
    final manageableEntries = inventory.manageableEntries;
    final readOnlyEntries = inventory.readOnlyEntries;
    if (kernel.isEmpty &&
        protected.isEmpty &&
        installed.isEmpty &&
        optional.isEmpty &&
        unmanaged.isEmpty &&
        manageableEntries.isEmpty &&
        readOnlyEntries.isEmpty) {
      return SettingsEmpty(
        icon: Icons.search_off_rounded,
        title: '没有匹配的插件',
        subtitle: '换个关键词试试。',
        action: TextButton(
          onPressed: () {
            _search.clear();
            setState(() => _query = '');
          },
          child: const Text('清除搜索'),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${inventory.bundles.length} 个 bundle · '
                  '${inventory.entries.length} 个插件条目',
                  style: TextStyle(color: palette.faint, fontSize: 11.5),
                ),
              ),
              TextButton(
                onPressed: _checkingUpdates ? null : _checkUpdates,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  _checkingUpdates ? '检查中…' : '检查更新',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ],
          ),
        ),
        if (kernel.isNotEmpty) ...[
          SectionHeader(
            '内核组件 · ${kernel.length}',
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          ),
          SettingsGroup(
            children: [
              for (final bundle in kernel)
                _BundleTile(
                  bundle: bundle,
                  busy: _busyKey == 'bundle:${bundle.name}',
                  onTap: () => _openDetail(bundle),
                  onToggle: bundle.canToggle
                      ? (value) => _toggleBundle(bundle, value)
                      : null,
                ),
            ],
          ),
        ],
        if (protected.isNotEmpty) ...[
          SectionHeader(
            '手机连接组件 · ${protected.length}',
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          ),
          SettingsGroup(
            children: [
              for (final bundle in protected)
                _BundleTile(
                  bundle: bundle,
                  busy: _busyKey == 'bundle:${bundle.name}',
                  onTap: () => _openDetail(bundle),
                  onToggle: null,
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(
              '受 Host 保护：停用或卸载会直接断开手机与本机 Agent 的连接，因此不提供开关。',
              style: TextStyle(color: palette.faint, fontSize: 11, height: 1.5),
            ),
          ),
        ],
        if (installed.isNotEmpty) ...[
          SectionHeader(
            '已安装插件 · ${installed.length}',
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          ),
          SettingsGroup(
            children: [
              for (final bundle in installed)
                _BundleTile(
                  bundle: bundle,
                  busy: _busyKey == 'bundle:${bundle.name}',
                  onTap: () => _openDetail(bundle),
                  onToggle: bundle.canToggle
                      ? (value) => _toggleBundle(bundle, value)
                      : null,
                ),
            ],
          ),
        ],
        if (optional.isNotEmpty) ...[
          SectionHeader(
            '官方可选组件 · ${optional.length}',
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          ),
          SettingsGroup(
            children: [
              for (final bundle in optional)
                _BundleTile(
                  bundle: bundle,
                  busy: _busyKey == 'bundle:${bundle.name}',
                  onTap: () => _openDetail(bundle),
                  onToggle: bundle.canToggle
                      ? (value) => _toggleBundle(bundle, value)
                      : null,
                ),
            ],
          ),
        ],
        if (unmanaged.isNotEmpty) ...[
          SectionHeader(
            '其他组件 · ${unmanaged.length}',
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          ),
          SettingsGroup(
            children: [
              for (final bundle in unmanaged)
                _BundleTile(
                  bundle: bundle,
                  busy: _busyKey == 'bundle:${bundle.name}',
                  onTap: () => _openDetail(bundle),
                  onToggle: bundle.canToggle
                      ? (value) => _toggleBundle(bundle, value)
                      : null,
                ),
            ],
          ),
        ],
        if (manageableEntries.isNotEmpty) ...[
          SectionHeader(
            '可管理的插件条目 · ${manageableEntries.length}',
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          ),
          SettingsGroup(
            children: [
              for (final entry in manageableEntries)
                _EntryTile(
                  entry: entry,
                  busy: _busyKey == 'entry:${entry.entryId}',
                  onToggle: entry.isReadOnly
                      ? null
                      : (value) => _toggleEntry(entry, value),
                ),
            ],
          ),
        ],
        if (readOnlyEntries.isNotEmpty) ...[
          const SectionHeader(
            '内核与受保护条目',
            padding: EdgeInsets.fromLTRB(4, 18, 4, 8),
          ),
          SettingsGroup(
            children: [
              SettingsTile(
                title: '只读插件条目',
                subtitle: '${readOnlyEntries.length} 个 · 内核/手机连接组件，不提供开关',
                icon: Icons.lock_outline_rounded,
                trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: () => _showReadOnlyEntries(readOnlyEntries),
              ),
            ],
          ),
        ],
        const SizedBox(height: 22),
        Text(
          '安装、更新和卸载由本机 Agent 的 pluginManager 执行；失败时 Host 会恢复 profile。'
          '「发现」里的插件来自第三方索引，不是官方指令。',
          style: TextStyle(color: palette.faint, fontSize: 11.5, height: 1.6),
        ),
      ],
    );
  }

  void _showReadOnlyEntries(List<PluginEntry> entries) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.palette.surface,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Center(child: SheetHandle()),
              const SizedBox(height: 12),
              Text(
                '内核与受保护条目',
                style: TextStyle(
                  color: context.palette.text,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '这些条目由 内核或手机连接组件提供，只读；请通过 Bundle 开关管理可选功能。',
                style: TextStyle(
                  color: context.palette.muted,
                  fontSize: 12,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: entries.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: context.palette.hairline),
                  itemBuilder: (_, index) => _EntryTile(
                    entry: entries[index],
                    busy: false,
                    onToggle: null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OperationBanner extends StatelessWidget {
  const _OperationBanner({required this.operation, required this.onTap});

  final PluginOperation operation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final running = operation.isRunning;
    final failed =
        operation.failed || operation.interrupted || operation.isUnknown;
    final title = running
        ? '插件操作进行中'
        : failed
        ? '上次插件操作未完成'
        : '上次插件操作完成';
    final detail = running
        ? (operation.message ?? operation.step ?? '处理中…')
        : failed
        ? (operation.errorMessage ?? operation.message ?? '状态未知')
        : (operation.restartRequired ? '已保存，重启 Host 后生效' : '操作已完成');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Material(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  running
                      ? Icons.sync_rounded
                      : failed
                      ? Icons.error_outline_rounded
                      : Icons.check_circle_outline_rounded,
                  size: 18,
                  color: failed ? palette.danger : palette.text,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: palette.text,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.muted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: palette.faint,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PluginTabs extends StatelessWidget {
  const _PluginTabs({required this.selected, required this.onChanged});

  final int selected;
  final ValueChanged<int> onChanged;

  static const _labels = ['已安装', '发现', '索引'];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (var index = 0; index < _labels.length; index++)
            Expanded(
              child: Material(
                color: index == selected ? palette.inverse : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () => onChanged(index),
                  child: Center(
                    child: Text(
                      _labels[index],
                      style: TextStyle(
                        color: index == selected
                            ? palette.onInverse
                            : palette.muted,
                        fontSize: 13,
                        fontWeight: index == selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BundleTile extends StatelessWidget {
  const _BundleTile({
    required this.bundle,
    required this.busy,
    required this.onTap,
    required this.onToggle,
  });

  final PluginBundle bundle;
  final bool busy;
  final VoidCallback onTap;
  final ValueChanged<bool>? onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final subtitle = [
      if (bundle.version != null) 'v${bundle.version}',
      if (bundle.description != null) bundle.description!,
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 11, 10, 11),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                bundle.isShipped
                    ? Icons.inventory_2_outlined
                    : bundle.official
                    ? Icons.verified_outlined
                    : Icons.extension_outlined,
                size: 19,
                color: bundle.enabled ? palette.text : palette.muted,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bundle.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (bundle.title != bundle.name) ...[
                    const SizedBox(height: 2),
                    Text(
                      bundle.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.faint, fontSize: 10.5),
                    ),
                  ],
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 11,
                        height: 1.35,
                      ),
                    ),
                  ],
                  if (bundle.hasError) ...[
                    const SizedBox(height: 3),
                    Text(
                      bundle.errorDiagnostic ?? bundle.errorCode ?? '加载异常',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.danger, fontSize: 10.5),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      if (bundle.isShipped)
                        const SettingsBadge(text: '内置')
                      else if (bundle.isGateway)
                        const SettingsBadge(text: '手机连接')
                      else if (bundle.official)
                        const SettingsBadge(text: '官方')
                      else
                        const SettingsBadge(text: '第三方'),
                      if (bundle.optional) const SettingsBadge(text: '可选'),
                      if (bundle.isProtected) const SettingsBadge(text: '受保护'),
                      if (bundle.hasUpdate)
                        SettingsBadge(
                          text: bundle.latestVersion == null
                              ? '可更新'
                              : '可更新 v${bundle.latestVersion}',
                        ),
                      if (!bundle.enabled && !bundle.installed)
                        const SettingsBadge(text: '未启用'),
                    ],
                  ),
                ],
              ),
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (onToggle != null)
              Switch(value: bundle.enabled, onChanged: onToggle)
            else
              Padding(
                padding: const EdgeInsets.only(top: 10, right: 6),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: palette.faint,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.busy,
    required this.onToggle,
  });

  final PluginEntry entry;
  final bool busy;
  final ValueChanged<bool>? onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final subtitle = [
      if (entry.phase != null) entry.phase!,
      if (entry.isGateway)
        '手机连接组件 · 只读'
      else if (entry.isKernel)
        '内核条目 · 只读'
      else if (entry.readOnlyReason != null)
        '只读：${entry.readOnlyReason}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.text, fontSize: 13),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.muted, fontSize: 10.5),
                  ),
                ],
              ],
            ),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            Switch(value: entry.enabled, onChanged: onToggle),
        ],
      ),
    );
  }
}

class _IndexPill extends StatelessWidget {
  const _IndexPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: selected ? palette.inverse : palette.surfaceMuted,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? palette.onInverse : palette.muted,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

class _CatalogEntryCard extends StatelessWidget {
  const _CatalogEntryCard({
    required this.entry,
    required this.onTap,
    required this.onInstall,
  });

  final PluginCatalogEntry entry;
  final VoidCallback onTap;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final version = entry.defaultVersionInfo;
    final installed = entry.isInstalled && !entry.hasUpdate;
    final compatible = version?.compatible == true;
    final label = entry.isProvided
        ? '已内置'
        : entry.isOtherVersion
        ? '其他版本'
        : entry.hasUpdate
        ? '更新'
        : entry.isInstalled
        ? '已安装'
        : !compatible
        ? '不兼容'
        : '安装';
    final enabled =
        !installed && compatible && !entry.isProvided && !entry.isOtherVersion;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.faint,
                        fontSize: 10.5,
                        fontFamily: AppFonts.mono,
                        fontFamilyFallback: AppFonts.monoFallback,
                      ),
                    ),
                    if (entry.description != null) ...[
                      const SizedBox(height: 5),
                      Text(
                        entry.description!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.muted,
                          fontSize: 11.5,
                          height: 1.4,
                        ),
                      ),
                    ],
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        if (version != null)
                          SettingsBadge(text: 'v${version.version}'),
                        if (entry.isInstalled) const SettingsBadge(text: '已安装'),
                        if (entry.hasUpdate) const SettingsBadge(text: '可更新'),
                        if (!compatible) const SettingsBadge(text: '不兼容'),
                        if (entry.author != null)
                          SettingsBadge(text: entry.author!),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                children: [
                  const SizedBox(height: 2),
                  SizedBox(
                    height: 32,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        disabledBackgroundColor: palette.surfaceMuted,
                        disabledForegroundColor: palette.faint,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        minimumSize: const Size(62, 32),
                        textStyle: const TextStyle(fontSize: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: enabled ? onInstall : null,
                      child: Text(label),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IndexTile extends StatelessWidget {
  const _IndexTile({
    required this.index,
    required this.onRefresh,
    required this.onDelete,
  });

  final PluginIndex index;
  final VoidCallback onRefresh;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  index.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  index.url,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.faint,
                    fontSize: 10.5,
                    fontFamily: AppFonts.mono,
                    fontFamilyFallback: AppFonts.monoFallback,
                    height: 1.4,
                  ),
                ),
                if (index.description != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    index.description!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 11,
                      height: 1.4,
                    ),
                  ),
                ],
                if (index.error != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    index.error!,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.danger,
                      fontSize: 10.5,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            onPressed: onRefresh,
            tooltip: '刷新索引',
            icon: Icon(Icons.refresh_rounded, size: 19, color: palette.muted),
          ),
          IconButton(
            onPressed: onDelete,
            tooltip: '删除索引',
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 19,
              color: palette.danger,
            ),
          ),
        ],
      ),
    );
  }
}
