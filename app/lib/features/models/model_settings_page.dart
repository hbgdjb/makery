import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_controller.dart';
import '../../core/models/model_providers.dart';
import '../../core/models/model_url.dart';
import '../../ui/theme.dart';
import 'model_vision.dart';

/// Native model-provider configuration for the bundled DSH Host.
///
/// The page edits one active provider: endpoint, wire protocol, API key and
/// model. Saving writes a DSH `--patch` overlay and restarts the local Host.
class ModelSettingsPage extends StatefulWidget {
  const ModelSettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<ModelSettingsPage> createState() => _ModelSettingsPageState();
}

class _ModelSettingsPageState extends State<ModelSettingsPage> {
  final _baseUrl = TextEditingController();
  final _apiKey = TextEditingController();
  final _searchKey = TextEditingController();
  final _model = TextEditingController();
  final _customName = TextEditingController();
  final _presetSearch = TextEditingController();

  String _presetId = 'open-design';
  ModelProviderGroup? _presetGroup;
  String _api = openAiCompletionsApi;
  List<String> _models = const [];

  /// Chat-only catalog; safe to persist even when "show all" is enabled.
  List<String> _chatModels = const [];
  bool _modelsFromProvider = false;
  bool _hasSavedKey = false;
  bool _hasSearchKey = false;
  bool _savedKeyActive = false;
  bool _savedSearchActive = false;
  String _keyStateToken = '';
  bool _clearModelKey = false;
  bool _clearSearchKey = false;
  bool _loading = true;
  bool _discovering = false;
  bool _saving = false;
  bool _manualMode = false;
  bool _showAll = false;
  bool _vision = false;
  int _keyStateSeq = 0;
  int _probeSeq = 0;
  int? _discoveredAt;
  String _modelsSource = '';
  String _lastNormalizedBase = '';
  String _lastHost = '';
  String _lastProbedKey = '';
  String _keyTail = '';
  int _keyUpdatedAt = 0;
  String? _discoveryInfo;
  Timer? _keyStateTimer;
  Timer? _probeTimer;
  String? _discoveryError;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _apiKey.addListener(_onApiKeyChanged);
    _searchKey.addListener(_onSearchKeyChanged);
    _load();
  }

  void _onApiKeyChanged() {
    if (!mounted) return;
    setState(() {
      if (_apiKey.text.trim().isNotEmpty) _clearModelKey = false;
    });
    final key = _apiKey.text.trim();
    if (key.isEmpty) {
      if (_hasSavedKey) _scheduleProbe();
      return;
    }
    // Do not send every half-typed key to the provider: probe once per paused
    // value after the debounce, and never twice for the same key.
    if (key.length < 8 || key == _lastProbedKey) return;
    _scheduleProbe();
  }

  void _onSearchKeyChanged() {
    if (!mounted) return;
    setState(() {
      if (_searchKey.text.trim().isNotEmpty) _clearSearchKey = false;
    });
  }

  @override
  void dispose() {
    _keyStateTimer?.cancel();
    _probeTimer?.cancel();
    _probeSeq++;
    _baseUrl.dispose();
    _apiKey.dispose();
    _searchKey.dispose();
    _model.dispose();
    _customName.dispose();
    _presetSearch.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final config = await _controller.runtime.modelConfig();
      final presetId = config['preset']?.toString();
      final rawBase = config['baseURL']?.toString() ?? '';
      final base = rawBase.isEmpty ? '' : normalizeModelBaseUrl(rawBase);
      final api = config['api']?.toString();
      final model = config['model']?.toString() ?? '';
      final models =
          (config['models'] as List?)
              ?.whereType<Object>()
              .map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .toSet()
              .toList() ??
          const <String>[];
      final preset =
          _presetFor(presetId, base) ??
          (base.isEmpty ? defaultModelProviderPreset : null);
      if (!mounted) return;
      setState(() {
        _presetId = preset?.id ?? 'custom';
        _api = api == anthropicMessagesApi
            ? anthropicMessagesApi
            : preset?.api ?? openAiCompletionsApi;
        _baseUrl.text = base.isNotEmpty ? base : preset?.baseUrl ?? '';
        _lastNormalizedBase = base;
        _lastHost = base.isEmpty ? '' : modelBaseHost(base);
        _model.text = model;
        _models = models;
        _chatModels = models;
        _modelsSource =
            config['modelsSource']?.toString() ??
            (models.isNotEmpty ? 'legacy' : '');
        _modelsFromProvider = _modelsSource == 'provider';
        _discoveredAt = (config['discoveredAt'] as num?)?.toInt();
        _vision = visionEnabledFromConfig(config);
        _manualMode = model.isNotEmpty && !models.contains(model);
        _keyTail = config['keyTail']?.toString() ?? '';
        _keyUpdatedAt = (config['keyUpdatedAt'] as num?)?.toInt() ?? 0;
        _customName.text = config['name']?.toString() ?? '';
        _hasSavedKey = config['hasKey'] == true;
        _hasSearchKey = config['hasSearchKey'] == true;
        _savedKeyActive = false;
        _savedSearchActive = false;
        _keyStateToken = '';
        _lastProbedKey = '';
        _clearModelKey = false;
        _clearSearchKey = false;
        _discoveryInfo = _modelsSource == 'legacy' && models.isNotEmpty
            ? '当前模型列表来自旧配置，建议重新获取'
            : null;
        _loading = false;
      });
      unawaited(_refreshKeyState());
      if (_hasSavedKey || !_needsKey) _scheduleProbe();
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _discoveryError = '读取当前模型配置失败：$exception';
      });
    }
  }

  /// Key flags belong to the exact preset/protocol/endpoint that produced
  /// them: the same Base URL under another preset or protocol is a different
  /// credential slot, so a Base URL alone must not validate cached flags.
  String _keyStateKey(String base) => '$_presetId|$_api|$base';

  Future<bool> _refreshKeyState({
    String? baseOverride,
    bool allowProbe = true,
  }) async {
    _keyStateTimer?.cancel();
    final seq = ++_keyStateSeq;
    final String base;
    try {
      base = normalizeModelBaseUrl(baseOverride ?? _baseUrl.text);
    } catch (_) {
      return false;
    }
    if (base.isEmpty) return false;
    final reuse = isDeepSeekBaseUrl(base) && _searchKey.text.trim().isEmpty;
    try {
      final state = await _controller.runtime.modelKeyState(
        preset: _presetId,
        baseURL: base,
        api: _api,
        reuseModelKeyForSearch: reuse,
      );
      if (!mounted || seq != _keyStateSeq) return false;
      setState(() {
        _hasSavedKey = state['hasKey'] == true;
        _hasSearchKey = state['hasSearchKey'] == true;
        _savedKeyActive = state['active'] == true;
        _savedSearchActive = state['activeSearch'] == true;
        _keyTail = state['keyTail']?.toString() ?? '';
        _keyUpdatedAt = (state['keyUpdatedAt'] as num?)?.toInt() ?? 0;
        _keyStateToken = _keyStateKey(base);
      });
      if (allowProbe && _models.isEmpty) _autoProbeIfPossible();
      return true;
    } catch (_) {
      // Key state is advisory; make sure the save path re-queries instead of
      // trusting an answer computed for a different Base URL.
      if (mounted && seq == _keyStateSeq) {
        setState(() => _keyStateToken = '');
      }
      return false;
    }
  }

  bool get _needsKey {
    final host = modelBaseHost(_baseUrl.text);
    return _presetId != 'ollama' && !isLocalModelHost(host);
  }

  void _autoProbeIfPossible() {
    if (!mounted || _discovering || _saving || _manualMode) return;
    if (_models.isNotEmpty || _baseUrl.text.trim().isEmpty) return;
    final input = _apiKey.text.trim();
    if (input.isEmpty && !_hasSavedKey && _needsKey) return;
    _scheduleProbe();
  }

  void _scheduleProbe() {
    _probeTimer?.cancel();
    _probeTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) unawaited(_discover());
    });
  }

  /// Invalidate an in-flight probe without leaving the page stuck on
  ///「正在探测」. The caller owns the state updates where possible.
  void _cancelProbe() {
    _probeTimer?.cancel();
    _probeSeq++;
    if (_discovering) {
      setState(() => _discovering = false);
    }
  }

  void _scheduleKeyStateRefresh() {
    _keyStateTimer?.cancel();
    _keyStateTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted) unawaited(_refreshKeyState());
    });
  }

  bool _shouldReuseSearchKey(String base, String apiKeyInput) {
    return isDeepSeekBaseUrl(base) &&
        (apiKeyInput.isNotEmpty || _hasSavedKey) &&
        _searchKey.text.trim().isEmpty;
  }

  String _discoveryErrorMessage(PlatformException error) {
    return switch (error.code) {
      'AUTH_REQUIRED' => '请先填写 API Key',
      'AUTH_INVALID' => 'Key 无效或没有该端点的权限',
      'ENDPOINT_NOT_FOUND' => '端点不存在，请检查 Base URL',
      'BAD_REQUEST' => '请求参数或协议不匹配，请检查 Base URL 和协议',
      'RATE_LIMITED' => '请求过于频繁，请稍后重试',
      'PROVIDER_ERROR' => '供应商暂时不可用，请稍后重试',
      'NETWORK_TIMEOUT' => '请求超时，请检查网络后重试',
      'NETWORK_ERROR' => '无法连接端点，请检查网络或 Base URL',
      'TLS_ERROR' => 'TLS 握手失败，请检查证书或代理',
      'INVALID_RESPONSE' => '返回内容不是模型列表，Base URL 可能不是 API 端点',
      'EMPTY_MODEL_LIST' => '供应商没有返回可用模型，请检查账号权限或改用手动模式',
      _ => error.message ?? '获取模型列表失败',
    };
  }

  String _ageLabel(int timestampMs) {
    if (timestampMs <= 0) return '';
    final age = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(timestampMs),
    );
    if (age.inMinutes < 2) return '刚刚';
    if (age.inHours < 1) return '${age.inMinutes} 分钟前';
    if (age.inDays < 1) return '${age.inHours} 小时前';
    return '${age.inDays} 天前';
  }

  String get _keyHint {
    if (_clearModelKey && _hasSavedKey) return '保存时将清除该端点 Key';
    if (!_hasSavedKey) return _preset.keyHint;
    final tail = _keyTail.isEmpty ? '****' : _keyTail;
    final age = _ageLabel(_keyUpdatedAt);
    // A saved slot is not necessarily the key the running Host holds: switching
    // to another provider's saved key needs a restart before it takes effect.
    final state = _savedKeyActive ? '' : ' · 保存后重启生效';
    return '已保存（尾号 $tail）${age.isEmpty ? '' : ' · $age'}$state；留空沿用';
  }

  bool get _canSave {
    if (_saving || _discovering) return false;
    final model = _model.text.trim();
    return model.isNotEmpty && (_manualMode || _models.contains(model));
  }

  void _toggleManualMode(bool value) {
    setState(() {
      _manualMode = value;
      if (!value &&
          _models.isNotEmpty &&
          !_models.contains(_model.text.trim())) {
        _model.clear();
      }
    });
  }

  ModelProviderPreset? _presetFor(String? id, String baseUrl) {
    for (final preset in modelProviderPresets) {
      if (id != null && preset.id == id) return preset;
    }
    final clean = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (clean.isEmpty) return null;
    for (final preset in modelProviderPresets) {
      if (preset.baseUrl.replaceAll(RegExp(r'/+$'), '') == clean) return preset;
    }
    return null;
  }

  bool _presetMatches(ModelProviderPreset preset, String query) {
    if (query.isEmpty) return true;
    return preset.name.toLowerCase().contains(query) ||
        preset.description.toLowerCase().contains(query) ||
        preset.group.label.toLowerCase().contains(query) ||
        preset.id.toLowerCase().contains(query) ||
        preset.models.any((model) => model.toLowerCase().contains(query));
  }

  List<ModelProviderPreset> _visiblePresets() {
    final query = _presetSearch.text.trim().toLowerCase();
    final group = _presetGroup;
    final result = <ModelProviderPreset>[];
    for (final preset in modelProviderPresets) {
      if (group != null && preset.group != group) continue;
      if (!_presetMatches(preset, query)) continue;
      result.add(preset);
    }
    if (query.isNotEmpty) {
      final selected = _preset;
      if ((group == null || selected.group == group) &&
          !result.contains(selected)) {
        result.add(selected);
      }
    }
    return result;
  }

  Map<ModelProviderGroup, List<ModelProviderPreset>> _presetSections() {
    final sections = <ModelProviderGroup, List<ModelProviderPreset>>{};
    for (final preset in _visiblePresets()) {
      sections.putIfAbsent(preset.group, () => []).add(preset);
    }
    return sections;
  }

  ModelProviderPreset get _preset => modelProviderPresets.firstWhere(
    (preset) => preset.id == _presetId,
    orElse: () =>
        modelProviderPresets.firstWhere((preset) => preset.id == 'custom'),
  );

  void _choosePreset(ModelProviderPreset preset) {
    // Close the IME before clearing the search text; otherwise the composing
    // region can restore the old query after the controller is cleared.
    FocusManager.instance.primaryFocus?.unfocus();
    _cancelProbe();
    String normalizedBase = preset.baseUrl;
    try {
      normalizedBase = normalizeModelBaseUrl(preset.baseUrl);
    } catch (_) {
      // A custom preset has no Base URL until the user types one.
    }
    setState(() {
      _presetId = preset.id;
      _api = preset.api;
      _baseUrl.text = preset.baseUrl;
      _presetSearch.clear();
      _presetGroup = null;
      _vision = preset.vision;
      _lastNormalizedBase = normalizedBase;
      _lastHost = modelBaseHost(normalizedBase);
      _models = const [];
      _chatModels = const [];
      _modelsSource = '';
      _modelsFromProvider = false;
      _discoveredAt = null;
      _manualMode = false;
      _model.clear();
      _apiKey.clear();
      _searchKey.clear();
      _hasSavedKey = false;
      _hasSearchKey = false;
      _savedKeyActive = false;
      _savedSearchActive = false;
      _keyStateToken = '';
      _lastProbedKey = '';
      _clearModelKey = false;
      _clearSearchKey = false;
      _discoveryError = null;
      _discoveryInfo = null;
      _customName.text = preset.id == 'custom' ? '' : preset.name;
    });
    unawaited(_refreshKeyState());
  }

  void _onBaseUrlChanged(String value) {
    if (value.trim().isEmpty) {
      _cancelProbe();
      return;
    }
    final String normalized;
    try {
      normalized = normalizeModelBaseUrl(value);
    } catch (_) {
      // Intermediate edits are often invalid; leave the form intact.
      _cancelProbe();
      return;
    }
    if (normalized.isEmpty) {
      _cancelProbe();
      return;
    }
    if (normalized == _lastNormalizedBase) {
      _scheduleKeyStateRefresh();
      return;
    }
    ModelProviderPreset? match;
    try {
      match = _presetFor(null, normalized);
    } catch (_) {
      match = null;
    }
    final oldHost = _lastHost;
    final newHost = modelBaseHost(normalized);
    final wasCustom = _presetId == 'custom';
    _cancelProbe();
    setState(() {
      if (match != null) {
        _presetId = match.id;
        _api = match.api;
        _customName.text = match.name;
      } else if (!wasCustom) {
        _presetId = 'custom';
        _customName.clear();
      }
      _presetSearch.clear();
      _presetGroup = null;
      _lastNormalizedBase = normalized;
      _lastHost = newHost;
      _models = const [];
      _chatModels = const [];
      _modelsSource = '';
      _modelsFromProvider = false;
      _discoveredAt = null;
      _manualMode = false;
      _model.clear();
      _discoveryError = null;
      _discoveryInfo = null;
      _keyStateToken = '';
      _savedKeyActive = false;
      _savedSearchActive = false;
      _lastProbedKey = '';
      if (oldHost.isNotEmpty &&
          oldHost != newHost &&
          _apiKey.text.trim().isNotEmpty) {
        _apiKey.clear();
        _discoveryInfo = '端点已更改，请重新填写 API Key';
      }
    });
    _scheduleKeyStateRefresh();
  }

  void _onApiChanged(String value) {
    _cancelProbe();
    setState(() {
      _api = value;
      _models = const [];
      _chatModels = const [];
      _modelsSource = '';
      _modelsFromProvider = false;
      _discoveredAt = null;
      _manualMode = false;
      _model.clear();
      _discoveryError = null;
      _discoveryInfo = null;
      if (value != _preset.api) _presetId = 'custom';
      _apiKey.clear();
      _hasSavedKey = false;
      _hasSearchKey = false;
      _savedKeyActive = false;
      _savedSearchActive = false;
      _keyStateToken = '';
      _lastProbedKey = '';
      _clearModelKey = false;
      _clearSearchKey = false;
    });
    _scheduleKeyStateRefresh();
  }

  Future<void> _discover() async {
    if (_saving) return;
    _probeTimer?.cancel();
    final baseInput = _baseUrl.text.trim();
    if (baseInput.isEmpty) {
      setState(() => _discoveryError = '请先填写 Base URL');
      return;
    }
    final String base;
    try {
      base = normalizeModelBaseUrl(baseInput);
    } catch (exception) {
      setState(() => _discoveryError = exception.toString());
      return;
    }
    final seq = ++_probeSeq;
    final key = _apiKey.text.trim();
    _lastProbedKey = key;
    setState(() {
      _discovering = true;
      _discoveryError = null;
      _discoveryInfo = null;
    });
    try {
      final result = await _controller.runtime.discoverModels(
        preset: _presetId,
        baseURL: base,
        api: _api,
        apiKey: key,
        useSavedKey: key.isEmpty,
        showAll: _showAll,
      );
      if (!mounted || seq != _probeSeq) return;
      List<String> readIds(String field) {
        return ((result[field] as List?) ?? const [])
            .whereType<Map>()
            .map((item) => item['id']?.toString().trim() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
      }

      final models = readIds('models');
      final chatModels = readIds('chatModels');
      if (models.isEmpty) {
        throw const FormatException('供应商没有返回可用模型');
      }
      setState(() {
        _models = models;
        _chatModels = chatModels;
        _modelsSource = 'provider';
        _modelsFromProvider = true;
        _discoveredAt =
            (result['fetchedAt'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch;
        _keyTail = result['keyTail']?.toString() ?? _keyTail;
        final filtered = (result['filtered'] as num?)?.toInt() ?? 0;
        _discoveryInfo =
            '供应商返回 ${models.length} 个可用模型'
            '${filtered > 0 ? '，已过滤 $filtered 个非对话模型' : ''}';
        if (_model.text.trim().isEmpty) {
          String? preferred;
          for (final id in _preset.models) {
            if (models.contains(id)) {
              preferred = id;
              break;
            }
          }
          _model.text = preferred ?? models.first;
          _manualMode = false;
        } else if (!models.contains(_model.text.trim()) && !_manualMode) {
          _model.clear();
          _discoveryInfo = '原模型不在供应商列表中，请重新选择';
        }
        _lastNormalizedBase = base;
        _lastHost = modelBaseHost(base);
        String currentBase = '';
        try {
          currentBase = normalizeModelBaseUrl(_baseUrl.text);
        } catch (_) {
          // Keep what the user is typing; the save path validates it again.
        }
        if (currentBase == base) _baseUrl.text = base;
      });
    } on PlatformException catch (exception) {
      if (!mounted || seq != _probeSeq) return;
      setState(() {
        _discoveryError = _discoveryErrorMessage(exception);
        _modelsFromProvider = false;
        // Keep the last good list; only fall back to manual input when there is
        // nothing usable left to select.
        if (_models.isEmpty ||
            (_model.text.trim().isNotEmpty &&
                !_models.contains(_model.text.trim()))) {
          _manualMode = true;
        }
      });
    } catch (exception) {
      if (!mounted || seq != _probeSeq) return;
      setState(() {
        _discoveryError = exception.toString();
        _modelsFromProvider = false;
        if (_models.isEmpty ||
            (_model.text.trim().isNotEmpty &&
                !_models.contains(_model.text.trim()))) {
          _manualMode = true;
        }
      });
    } finally {
      if (mounted && seq == _probeSeq) {
        setState(() => _discovering = false);
      }
    }
  }

  Future<void> _save() async {
    if (_saving || _discovering) return;
    final String base;
    try {
      base = normalizeModelBaseUrl(_baseUrl.text);
    } catch (exception) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Base URL 无效：$exception')));
      return;
    }
    final model = _model.text.trim();
    if (base.isEmpty || model.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Base URL 和默认模型不能为空')));
      return;
    }
    if (!_manualMode && !_models.contains(model)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先获取并选择供应商返回的模型，或启用手动输入')));
      return;
    }
    // Key flags belong to the preset/protocol/Base URL that produced them.
    // If the user edited the URL (or another preset shares the same URL)
    // while the 350ms refresh was pending, re-query before deciding whether a
    // saved key exists for this slot.
    final keyStateKey = _keyStateKey(base);
    if (_keyStateToken != keyStateKey) {
      final ok = await _refreshKeyState(baseOverride: base, allowProbe: false);
      if (!ok || _keyStateToken != keyStateKey) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法确认该端点已保存的 Key 状态，请稍后重试')),
        );
        return;
      }
    }
    final preset = _preset;
    final displayName = _presetId == 'custom'
        ? (_customName.text.trim().isNotEmpty
              ? _customName.text.trim()
              : preset.name)
        : preset.name;
    final catalog = _manualMode
        ? <String>[model]
        : (_chatModels.isNotEmpty ? _chatModels : _models);
    final allModels = (<String>{...catalog, model}).take(500).toList();
    final modelsSource = _manualMode
        ? 'manual'
        : (_modelsFromProvider
              ? 'provider'
              : (_modelsSource == 'legacy' ? 'legacy' : 'cached'));
    final apiKey = _apiKey.text.trim();
    final searchKey = _searchKey.text.trim();
    final clearModelKey = _clearModelKey && _hasSavedKey;
    final clearSearchKey = _clearSearchKey && _hasSearchKey;
    final useSavedKey = apiKey.isEmpty && _hasSavedKey && !clearModelKey;
    final reuseSearch = _shouldReuseSearchKey(base, apiKey);
    final useSavedSearchKey =
        searchKey.isEmpty && _hasSearchKey && !clearSearchKey;
    final revokeModelKey = apiKey.isEmpty && !_hasSavedKey && !clearModelKey;
    final revokeSearchKey =
        searchKey.isEmpty && !_hasSearchKey && !clearSearchKey && !reuseSearch;
    setState(() => _saving = true);
    var appliedAtRuntime = false;
    var restarted = false;
    Object? dynamicError;
    try {
      // Persist first. Native promotes the effective key and writes the patch;
      // the next Host start rewrites the patch from prefs, so a partial write
      // cannot silently revert the user's choice.
      await _controller.runtime.setModelConfig(
        preset: preset.id,
        name: displayName,
        baseURL: base,
        api: _api,
        model: model,
        models: allModels,
        apiKey: apiKey,
        searchApiKey: searchKey,
        useSavedKey: useSavedKey,
        useSavedSearchKey: useSavedSearchKey,
        clearModelKey: clearModelKey,
        clearSearchKey: clearSearchKey,
        reuseModelKeyForSearch: reuseSearch,
        vision: _vision,
        modelsSource: modelsSource,
        discoveredAt: _discoveredAt,
      );
      await _controller.clearPendingModelReset();
      if (_controller.client.isConnected) {
        try {
          final result = await _controller.client.configureModel(
            preset: preset.id,
            name: displayName,
            baseURL: base,
            api: _api,
            model: model,
            models: allModels,
            apiKey: apiKey,
            searchApiKey: searchKey,
            useSavedKey: useSavedKey,
            useSavedSearchKey: useSavedSearchKey,
            savedKeyActive: _savedKeyActive,
            savedSearchKeyActive: _savedSearchActive,
            clearModelKey: clearModelKey,
            clearSearchKey: clearSearchKey,
            revokeModelKey: revokeModelKey,
            revokeSearchKey: revokeSearchKey,
            reuseModelKeyForSearch: reuseSearch,
            vision: _vision,
            modelsSource: modelsSource,
            discoveredAt: _discoveredAt,
          );
          appliedAtRuntime = result['requiresRestart'] != true;
          if (appliedAtRuntime) {
            try {
              await _controller.runtime.markModelKeyActive(
                preset: preset.id,
                baseURL: base,
                api: _api,
                reuseModelKeyForSearch: reuseSearch,
              );
            } catch (_) {
              // The next save falls back to a restart if this record fails.
            }
          }
        } catch (exception) {
          dynamicError = exception;
          // Fall back to the persisted patch + restart path below.
        }
      }
      // Clearing a stored credential must restart: the Host process may still
      // hold the old key in its launch environment even after credentials.unset.
      // A key revocation has the same problem: the launch env is an immutable
      // snapshot, so only a restart drops the previous provider's key.
      final revokeNeedsRestart = _needsKey && revokeModelKey;
      if (!appliedAtRuntime ||
          clearModelKey ||
          clearSearchKey ||
          revokeNeedsRestart) {
        restarted = true;
        final status = await _controller.runtime.restart();
        if (!mounted) return;
        if (!status.isRunning) {
          setState(() => _saving = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('模型配置已保存，但本机 Agent 重启失败：${status.message ?? ''}'),
            ),
          );
          return;
        }
        // The restart killed every live agent and the old socket. Reconnect
        // now so returning to an open session does not land on a dead client.
        await _controller.startLocalMode();
      }
      if (!mounted) return;
      Navigator.of(context).pop(
        restarted || !appliedAtRuntime
            ? 'restarted${dynamicError == null ? '' : ':$dynamicError'}'
            : 'applied',
      );
    } catch (exception) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存模型配置失败：$exception')));
    }
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('恢复默认模型配置'),
        content: const Text(
          '会删除本机的端点、模型配置和全部已保存的 API Key，并清理 内核侧的 '
          'llm-pi-ai 与默认模型设置。此操作不可撤销。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('恢复默认（清除全部）'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _saving = true);
    final connected = _controller.client.isConnected;
    Object? resetError;
    var warnings = const <String>[];
    try {
      if (connected) {
        try {
          final result = await _controller.client.resetModel(clearKeys: true);
          final rawWarnings = result['warnings'];
          if (rawWarnings is List) {
            warnings = rawWarnings.whereType<String>().toList();
          }
        } catch (exception) {
          resetError = exception;
        }
      }
      final pendingReset =
          !connected || resetError != null || warnings.isNotEmpty;
      if (pendingReset) {
        // The local Host may be unreachable, or DSH rejected the reset. Retry
        // the DSH-side cleanup the next time the client connects instead of
        // pretending it succeeded.
        await _controller.markPendingModelReset(clearKeys: true);
      }
      await _controller.runtime.clearModelConfig(clearKeys: true);
      final status = await _controller.runtime.restart();
      if (!mounted) return;
      if (!status.isRunning) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('模型配置已清除，但本机 Agent 重启失败：${status.message ?? ''}'),
          ),
        );
        Navigator.of(context).pop('clearedRestartFailed');
        return;
      }
      await _controller.startLocalMode();
      if (!mounted) return;
      if (pendingReset) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              resetError != null
                  ? '本机配置已清除并重启，但 内核侧清理失败，已安排下次连接时重试：$resetError'
                  : '本机配置已清除并重启；内核侧将在下次连接 Host 时清理',
            ),
          ),
        );
        Navigator.of(context).pop('pendingReset');
        return;
      }
      Navigator.of(context).pop('restarted');
    } catch (exception) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('恢复默认配置失败：$exception')));
    }
  }

  Future<void> _clearUnusedKeys() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清理其他端点的 Key'),
        content: const Text(
          '会删除当前端点之外所有已保存的模型 Key 和搜索 Key。'
          '切换协议或预设时留下的旧 Key 也会被清除，且无法恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final result = await _controller.runtime.clearUnusedModelKeys();
      final removed = (result['removed'] as num?)?.toInt() ?? 0;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已清理 $removed 个旧 Key')));
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('清理旧 Key 失败：$exception')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final preset = _preset;
    final sections = _presetSections();
    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.bg,
        foregroundColor: palette.text,
        elevation: 0,
        title: const Text('模型服务'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _clear,
            child: Text(
              '恢复默认',
              style: TextStyle(color: palette.muted, fontSize: 12),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? Center(child: CircularProgressIndicator(color: palette.accent))
            : ListView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
                children: [
                  Text(
                    '自由接入模型端点',
                    style: TextStyle(
                      color: palette.text,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '选择预设后可以修改 Base URL、协议和模型；保存会热应用到本机运行时，只有换端点、换 Key 或旧版网关时才重启。聊天页标题下方的模型名可直接快速切换当前会话模型。',
                    style: TextStyle(
                      color: palette.muted,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  _label(palette, '供应商 / 中转站'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _presetSearch,
                    onChanged: (_) => setState(() {}),
                    decoration: _fieldDecoration(
                      palette,
                      '搜索供应商',
                      hint: '名称、说明、分组或模型名',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('全部'),
                        selected: _presetGroup == null,
                        onSelected: (_) => setState(() => _presetGroup = null),
                        labelStyle: TextStyle(
                          color: _presetGroup == null
                              ? palette.onInverse
                              : palette.text,
                          fontSize: 12,
                        ),
                        selectedColor: palette.inverse,
                        backgroundColor: palette.surface,
                        side: BorderSide(
                          color: _presetGroup == null
                              ? palette.inverse
                              : palette.hairline,
                        ),
                        showCheckmark: false,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      for (final group in ModelProviderGroup.values)
                        ChoiceChip(
                          label: Text(group.label),
                          selected: _presetGroup == group,
                          onSelected: (_) => setState(
                            () => _presetGroup = _presetGroup == group
                                ? null
                                : group,
                          ),
                          labelStyle: TextStyle(
                            color: _presetGroup == group
                                ? palette.onInverse
                                : palette.text,
                            fontSize: 12,
                          ),
                          selectedColor: palette.inverse,
                          backgroundColor: palette.surface,
                          side: BorderSide(
                            color: _presetGroup == group
                                ? palette.inverse
                                : palette.hairline,
                          ),
                          showCheckmark: false,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (sections.isEmpty)
                    Text(
                      '没有匹配的供应商，可改选「自定义 / 中转站」。',
                      style: TextStyle(color: palette.muted, fontSize: 11),
                    )
                  else
                    for (final entry in sections.entries) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 2, bottom: 6),
                        child: _label(
                          palette,
                          '${entry.key.label}（${entry.value.length}）',
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final item in entry.value)
                            _presetChip(palette, item),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                  const SizedBox(height: 2),
                  Text(
                    '${preset.name} · ${preset.description}',
                    style: TextStyle(color: palette.faint, fontSize: 11),
                  ),
                  if (preset.id == 'custom') ...[
                    const SizedBox(height: 14),
                    TextField(
                      controller: _customName,
                      decoration: _fieldDecoration(
                        palette,
                        '显示名称',
                        hint: '例如：我的中转站',
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextField(
                    controller: _baseUrl,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    onChanged: _onBaseUrlChanged,
                    decoration: _fieldDecoration(
                      palette,
                      'Base URL',
                      hint: 'https://api.example.com/v1',
                    ),
                  ),
                  if (_baseUrl.text.trim().startsWith('http://') &&
                      !_baseUrl.text.contains('127.0.0.1') &&
                      !_baseUrl.text.contains('localhost')) ...[
                    const SizedBox(height: 6),
                    Text(
                      'HTTP 端点的 API Key 会以明文传输，建议改用 HTTPS。',
                      style: TextStyle(color: palette.danger, fontSize: 11),
                    ),
                  ],
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    key: ValueKey(_api),
                    initialValue: _api,
                    decoration: _fieldDecoration(palette, '接口协议'),
                    dropdownColor: palette.surface,
                    style: TextStyle(color: palette.text, fontSize: 14),
                    items: const [
                      DropdownMenuItem(
                        value: openAiCompletionsApi,
                        child: Text('OpenAI Chat Completions'),
                      ),
                      DropdownMenuItem(
                        value: anthropicMessagesApi,
                        child: Text('Anthropic Messages'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) _onApiChanged(value);
                    },
                  ),
                  const SizedBox(height: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _apiKey,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: _fieldDecoration(
                          palette,
                          'API Key',
                          hint: _keyHint,
                        ),
                      ),
                      if (_hasSavedKey || _clearModelKey)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _saving
                                ? null
                                : () {
                                    setState(() {
                                      _clearModelKey = !_clearModelKey;
                                      _apiKey.clear();
                                    });
                                  },
                            child: Text(
                              _clearModelKey ? '取消清除' : '清除已保存 Key',
                              style: TextStyle(
                                color: palette.muted,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _saving ? null : _clearUnusedKeys,
                          child: Text(
                            '清理其他端点的 Key',
                            style: TextStyle(
                              color: palette.faint,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _searchKey,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: _fieldDecoration(
                          palette,
                          '网页搜索 Key（DeepSeek，可选）',
                          hint: _clearSearchKey
                              ? '保存时将清除搜索 Key'
                              : _hasSearchKey
                              ? '已保存搜索 Key；留空沿用，或点下方清除'
                              : isDeepSeekBaseUrl(_baseUrl.text)
                              ? '留空则复用模型 Key'
                              : 'web_search 需要 DeepSeek API Key',
                        ),
                      ),
                      if (_hasSearchKey || _clearSearchKey)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _saving
                                ? null
                                : () {
                                    setState(() {
                                      _clearSearchKey = !_clearSearchKey;
                                      _searchKey.clear();
                                    });
                                  },
                            child: Text(
                              _clearSearchKey ? '取消清除' : '清除搜索 Key',
                              style: TextStyle(
                                color: palette.muted,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '图片输入（Vision）',
                          style: TextStyle(color: palette.text, fontSize: 13),
                        ),
                      ),
                      Switch(
                        value: _vision,
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _vision = value),
                      ),
                    ],
                  ),
                  if (_vision)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        '开启后仅为当前默认模型声明图片输入。'
                        '切换模型后如需图片，请把该模型设为默认并保存；纯文本模型建议关闭。',
                        style: TextStyle(color: palette.muted, fontSize: 11),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _discovering || _saving ? null : _discover,
                          icon: _discovering
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: palette.text,
                                  ),
                                )
                              : Icon(
                                  Icons.refresh_rounded,
                                  size: 18,
                                  color: palette.text,
                                ),
                          label: Text(
                            _discovering ? '正在探测…' : '自动探测模型',
                            style: TextStyle(color: palette.text),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: palette.hairline),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '显示非对话模型（embedding / TTS / 生图等）',
                          style: TextStyle(color: palette.muted, fontSize: 11),
                        ),
                      ),
                      Switch(
                        value: _showAll,
                        onChanged: _saving || _discovering
                            ? null
                            : (value) {
                                setState(() => _showAll = value);
                                unawaited(_discover());
                              },
                      ),
                    ],
                  ),
                  if (_discoveryError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _discoveryError!,
                      style: TextStyle(color: palette.danger, fontSize: 11),
                    ),
                  ],
                  if (_discoveryInfo != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _discoveryInfo!,
                      style: TextStyle(color: palette.muted, fontSize: 11),
                    ),
                  ],
                  if (_models.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _label(palette, '可用模型（来自供应商，${_models.length}）'),
                    const SizedBox(height: 8),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 230),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: palette.surfaceMuted,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: SingleChildScrollView(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final id in _models)
                              ChoiceChip(
                                label: Text(id),
                                selected: id == _model.text.trim(),
                                onSelected: (_) => setState(() {
                                  _model.text = id;
                                  _manualMode = false;
                                }),
                                labelStyle: TextStyle(
                                  color: id == _model.text.trim()
                                      ? palette.onInverse
                                      : palette.text,
                                  fontSize: 11,
                                ),
                                selectedColor: palette.inverse,
                                backgroundColor: palette.surface,
                                side: BorderSide(
                                  color: id == _model.text.trim()
                                      ? palette.inverse
                                      : palette.hairline,
                                ),
                                showCheckmark: false,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ] else if (_preset.models.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _label(palette, '常见模型（未验证，点击进入手动模式）'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final id in _preset.models)
                          ActionChip(
                            label: Text(id),
                            onPressed: _saving
                                ? null
                                : () => setState(() {
                                    _manualMode = true;
                                    _model.text = id;
                                  }),
                            labelStyle: TextStyle(
                              color: palette.text,
                              fontSize: 11,
                            ),
                            backgroundColor: palette.surfaceMuted,
                            side: BorderSide(color: palette.hairline),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '手动输入模型 ID（未验证）',
                          style: TextStyle(color: palette.muted, fontSize: 12),
                        ),
                      ),
                      Switch(
                        value: _manualMode,
                        onChanged: _saving ? null : _toggleManualMode,
                      ),
                    ],
                  ),
                  if (_manualMode)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '手动模型 ID 未经验证，保存后可能无法使用。',
                        style: TextStyle(color: palette.danger, fontSize: 11),
                      ),
                    ),
                  TextField(
                    controller: _model,
                    autocorrect: false,
                    readOnly: !_manualMode,
                    onChanged: (_) => setState(() {}),
                    decoration: _fieldDecoration(
                      palette,
                      '默认模型 ID',
                      hint: _manualMode
                          ? '例如 deepseek-chat'
                          : '请先获取并选择供应商模型，或开启手动输入',
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: _canSave ? _save : null,
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: _saving
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.onInverse,
                              ),
                            )
                          : const Text('保存模型配置'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '模型列表来自当前供应商接口（OpenAI /models、Anthropic /v1/models、'
                    'Gemini /v1beta/models、Ollama /api/tags）。探测使用当前输入或该端点已保存的 Key，'
                    'Key 只发送给当前供应商。',
                    style: TextStyle(
                      color: palette.faint,
                      fontSize: 11,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _presetChip(AppPalette palette, ModelProviderPreset item) {
    final selected = item.id == _presetId;
    return ChoiceChip(
      label: Text(item.name),
      selected: selected,
      onSelected: (_) => _choosePreset(item),
      labelStyle: TextStyle(
        color: selected ? palette.onInverse : palette.text,
        fontSize: 12,
      ),
      selectedColor: palette.inverse,
      backgroundColor: palette.surface,
      side: BorderSide(color: selected ? palette.inverse : palette.hairline),
      showCheckmark: false,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    );
  }

  Widget _label(AppPalette palette, String text) => Text(
    text,
    style: TextStyle(
      color: palette.muted,
      fontSize: 12,
      fontWeight: FontWeight.w500,
    ),
  );

  InputDecoration _fieldDecoration(
    AppPalette palette,
    String label, {
    String? hint,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: TextStyle(color: palette.muted, fontSize: 12),
      hintStyle: TextStyle(color: palette.faint, fontSize: 13),
      filled: true,
      fillColor: palette.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: palette.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: palette.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: palette.text),
      ),
    );
  }
}
