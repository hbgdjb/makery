/// Strongly typed view of `plugins.list` from the local DSH gateway.
///
/// DSH returns loose JSON and omits most optional fields; every parser here
/// falls back instead of throwing so an older/newer Host still renders.
library;

String? _text(Object? value) {
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  if (value is num || value is bool) return value.toString();
  return null;
}

/// Reads a `meta.title` / `meta.description` value, which may be a literal
/// string or a `{ "en": "...", "zh": "..." }` map.
String? pluginLocalizedText(Object? value) {
  final direct = _text(value);
  if (direct != null) return direct;
  if (value is! Map) return null;
  for (final key in const ['zh', 'zh-CN', 'en']) {
    final text = _text(value[key]);
    if (text != null) return text;
  }
  for (final item in value.values) {
    final text = _text(item);
    if (text != null) return text;
  }
  return null;
}

/// Shared protection policy mirror for the mobile plugin center.
///
/// The gateway and DSH runtime enforce the same boundaries; this class only
/// decides how the app renders switches, groups and update actions.
abstract final class PluginProtection {
  static const gatewayPackage = '@local/dsh-mobile-gateway';
  static const pluginManagerPackage = '@deepseek-ai/dsh-plugin-manager';
  static const kernelPrefix = '@deepseek-ai/';

  static bool isGateway(String name) => name == gatewayPackage;

  static bool isKernelModule(String name) => name.startsWith(kernelPrefix);

  static bool isProtectedBundle(PluginBundle bundle) =>
      bundle.readOnlyReason != null ||
      isGateway(bundle.name) ||
      bundle.name == pluginManagerPackage;

  static bool isProtectedEntry(PluginEntry entry) =>
      entry.readOnlyReason != null ||
      isGateway(entry.moduleName) ||
      isKernelModule(entry.moduleName);

  static bool isKernelEntry(PluginEntry entry) =>
      isKernelModule(entry.moduleName) && !isGateway(entry.moduleName);
}

class PluginBundleRow {
  const PluginBundleRow({
    required this.rowId,
    required this.moduleName,
    this.entryId,
    this.title,
  });

  final String rowId;
  final String moduleName;
  final String? entryId;
  final String? title;

  String get label => title ?? entryId ?? rowId;

  factory PluginBundleRow.fromMap(Map<dynamic, dynamic> map) {
    final meta = map['meta'];
    return PluginBundleRow(
      rowId: _text(map['rowId']) ?? _text(map['id']) ?? '',
      moduleName: _text(map['moduleName']) ?? _text(map['name']) ?? '插件',
      entryId: _text(map['entryId']),
      title: pluginLocalizedText(meta is Map ? meta['title'] : null),
    );
  }
}

class PluginBundle {
  const PluginBundle({
    required this.name,
    required this.title,
    required this.availability,
    required this.official,
    required this.enabled,
    required this.installed,
    required this.optional,
    required this.removable,
    required this.updatable,
    required this.listedByDefault,
    this.version,
    this.latestVersion,
    this.description,
    this.icon,
    this.readOnlyReason,
    this.source,
    this.installSpec,
    this.installVersion,
    this.errorCode,
    this.errorDiagnostic,
    this.rows = const [],
  });

  final String name;
  final String title;
  final String? version;
  final String? latestVersion;
  final String? description;
  final String? icon;
  final String availability;
  final bool official;
  final bool enabled;
  final bool installed;
  final bool optional;
  final bool removable;
  final bool updatable;
  final bool listedByDefault;
  final String? readOnlyReason;
  final String? source;
  final String? installSpec;
  final String? installVersion;
  final String? errorCode;
  final String? errorDiagnostic;
  final List<PluginBundleRow> rows;

  bool get isShipped => availability == 'installation';
  bool get isMissing => availability == 'missing';
  bool get isKernel => isShipped;
  bool get isGateway => PluginProtection.isGateway(name);

  /// Protected from removal/disable: DSH management plugin, gateway, or a
  /// Host-provided read-only reason.
  bool get isProtected => PluginProtection.isProtectedBundle(this);

  /// Required shipped bundles have no selection switch; optional shipped
  /// bundles (for example Agent Teams) can still be enabled or disabled.
  bool get isBuiltInRequired => isShipped && !optional;

  bool get canToggle => !isMissing && !isProtected && !isBuiltInRequired;
  bool get canUninstall => removable && !isProtected && installed;
  bool get hasError => errorCode != null;

  /// `updatable` only means the bundle is eligible for a version check.
  /// Protected/read-only/required bundles never offer a native update.
  bool get canUpdate => updatable && !isProtected && !isBuiltInRequired;
  bool get hasUpdate =>
      latestVersion != null && version != null && latestVersion != version;

  factory PluginBundle.fromMap(Map<dynamic, dynamic> map) {
    final name = _text(map['name']) ?? _text(map['packageName']) ?? '未命名插件';
    final meta = map['meta'];
    final installTarget = map['installTarget'];
    final error = map['error'];
    final rows = <PluginBundleRow>[];
    final rawRows = map['rows'];
    if (rawRows is List) {
      for (final row in rawRows) {
        if (row is Map) rows.add(PluginBundleRow.fromMap(row));
      }
    }
    return PluginBundle(
      name: name,
      title:
          pluginLocalizedText(meta is Map ? meta['title'] : null) ??
          _text(map['title']) ??
          name,
      version: _text(map['version']),
      latestVersion: _text(map['latestVersion']),
      description:
          pluginLocalizedText(meta is Map ? meta['description'] : null) ??
          _text(map['description']),
      icon: meta is Map ? _text(meta['icon']) : null,
      availability: _text(map['availability']) ?? 'missing',
      official: map['official'] == true,
      enabled: map['enabled'] == true,
      installed: map['installed'] == true,
      optional: map['optional'] == true,
      removable: map['removable'] == true,
      updatable: map['updatable'] == true,
      listedByDefault: map['listedByDefault'] != false,
      readOnlyReason: _text(map['readOnlyReason']),
      source: _text(map['source']),
      installSpec: installTarget is Map ? _text(installTarget['spec']) : null,
      installVersion: installTarget is Map
          ? _text(installTarget['version'])
          : null,
      errorCode: error is Map ? _text(error['code']) : null,
      errorDiagnostic: error is Map ? _text(error['diagnostic']) : null,
      rows: rows,
    );
  }

  PluginBundle copyWith({
    bool? enabled,
    String? latestVersion,
    bool clearLatestVersion = false,
  }) {
    return PluginBundle(
      name: name,
      title: title,
      version: version,
      latestVersion:
          clearLatestVersion ? null : latestVersion ?? this.latestVersion,
      description: description,
      icon: icon,
      availability: availability,
      official: official,
      enabled: enabled ?? this.enabled,
      installed: installed,
      optional: optional,
      removable: removable,
      updatable: updatable,
      listedByDefault: listedByDefault,
      readOnlyReason: readOnlyReason,
      source: source,
      installSpec: installSpec,
      installVersion: installVersion,
      errorCode: errorCode,
      errorDiagnostic: errorDiagnostic,
      rows: rows,
    );
  }
}

class PluginEntry {
  const PluginEntry({
    required this.entryId,
    required this.moduleName,
    required this.enabled,
    this.phase,
    this.readOnlyReason,
    this.patchId,
  });

  final String entryId;
  final String moduleName;
  final bool enabled;
  final String? phase;
  final String? readOnlyReason;
  final String? patchId;

  bool get isReadOnly =>
      entryId.isEmpty || PluginProtection.isProtectedEntry(this);
  bool get isKernel => PluginProtection.isKernelEntry(this);
  bool get isGateway => PluginProtection.isGateway(moduleName);
  String get label => moduleName.isEmpty ? entryId : moduleName;

  factory PluginEntry.fromMap(Map<dynamic, dynamic> map) {
    return PluginEntry(
      entryId:
          _text(map['entryId']) ??
          _text(map['id']) ??
          _text(map['patchId']) ??
          '',
      moduleName:
          _text(map['moduleName']) ??
          _text(map['name']) ??
          _text(map['label']) ??
          '',
      enabled: map['enabled'] == true,
      phase: _text(map['phase']),
      readOnlyReason: _text(map['readOnlyReason']),
      patchId: _text(map['patchId']),
    );
  }
}

class PluginInventory {
  const PluginInventory({this.bundles = const [], this.entries = const []});

  final List<PluginBundle> bundles;
  final List<PluginEntry> entries;

  factory PluginInventory.fromMap(Map<dynamic, dynamic> map) {
    final bundles = <PluginBundle>[];
    final rawBundles = map['bundles'];
    if (rawBundles is List) {
      for (final item in rawBundles) {
        if (item is Map) bundles.add(PluginBundle.fromMap(item));
      }
    }
    final entries = <PluginEntry>[];
    final rawEntries = map['plugins'] ?? map['entries'];
    if (rawEntries is List) {
      for (final item in rawEntries) {
        if (item is Map) entries.add(PluginEntry.fromMap(item));
      }
    }
    bundles.sort((left, right) {
      if (left.enabled != right.enabled) return left.enabled ? -1 : 1;
      return left.title.toLowerCase().compareTo(right.title.toLowerCase());
    });
    entries.sort((left, right) {
      if (left.enabled != right.enabled) return left.enabled ? -1 : 1;
      return left.label.toLowerCase().compareTo(right.label.toLowerCase());
    });
    return PluginInventory(bundles: bundles, entries: entries);
  }

  bool get isEmpty => bundles.isEmpty && entries.isEmpty;

  /// Bundles shipped with the runtime (base/web-app and official optional).
  List<PluginBundle> get kernelBundles =>
      bundles.where((bundle) => bundle.isShipped).toList();

  /// Non-kernel bundles protected by the Host (the mobile gateway).
  List<PluginBundle> get protectedBundles => bundles
      .where((bundle) => !bundle.isShipped && bundle.isProtected)
      .toList();

  /// Third-party bundles installed in the profile.
  List<PluginBundle> get installedBundles => bundles
      .where(
        (bundle) =>
            !bundle.isShipped &&
            !bundle.isProtected &&
            (bundle.installed || bundle.enabled),
      )
      .toList();

  /// Official on-demand bundles that are not installed yet.
  List<PluginBundle> get optionalBundles => bundles
      .where(
        (bundle) =>
            !bundle.isShipped &&
            !bundle.isProtected &&
            !bundle.installed &&
            !bundle.enabled &&
            (bundle.optional || bundle.listedByDefault) &&
            !(bundle.isMissing && !bundle.listedByDefault),
      )
      .toList();

  /// Anything the three main groups did not classify; keeps rows visible.
  List<PluginBundle> get unmanagedBundles => bundles
      .where(
        (bundle) =>
            !kernelBundles.contains(bundle) &&
            !protectedBundles.contains(bundle) &&
            !installedBundles.contains(bundle) &&
            !optionalBundles.contains(bundle),
      )
      .toList();

  /// Backward-compatible combined view: kernel + protected infrastructure.
  List<PluginBundle> get systemBundles => [
    ...kernelBundles,
    ...protectedBundles,
  ];

  /// Entries the user may toggle (third-party bundles).
  List<PluginEntry> get manageableEntries =>
      entries.where((entry) => !entry.isReadOnly).toList();

  /// Kernel/gateway entries shown collapsed and read-only.
  List<PluginEntry> get readOnlyEntries =>
      entries.where((entry) => entry.isReadOnly).toList();

  List<PluginBundle> get visibleBundles => [
    ...kernelBundles,
    ...protectedBundles,
    ...installedBundles,
    ...optionalBundles,
    ...unmanagedBundles,
  ];

  PluginInventory filtered(String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return this;
    bool matchesBundle(PluginBundle bundle) =>
        bundle.name.toLowerCase().contains(needle) ||
        bundle.title.toLowerCase().contains(needle) ||
        (bundle.description?.toLowerCase().contains(needle) ?? false);
    bool matchesEntry(PluginEntry entry) =>
        entry.entryId.toLowerCase().contains(needle) ||
        entry.moduleName.toLowerCase().contains(needle) ||
        (entry.phase?.toLowerCase().contains(needle) ?? false);
    return PluginInventory(
      bundles: bundles.where(matchesBundle).toList(),
      entries: entries.where(matchesEntry).toList(),
    );
  }
}

/// One configured plugin-market source.
class PluginIndex {
  const PluginIndex({
    required this.url,
    required this.title,
    this.description,
    this.error,
  });

  final String url;
  final String title;
  final String? description;
  final String? error;

  factory PluginIndex.fromMap(Map<dynamic, dynamic> map) {
    final url = _text(map['url']) ?? '';
    return PluginIndex(
      url: url,
      title:
          pluginLocalizedText(map['title']) ??
          (url.isEmpty ? '插件索引' : Uri.tryParse(url)?.host ?? url),
      description: pluginLocalizedText(map['description']),
      error: _text(map['error']),
    );
  }
}

/// One published version of a catalog entry.
class PluginCatalogVersion {
  const PluginCatalogVersion({
    required this.version,
    required this.compatible,
    this.publishTimestamp,
    this.spec,
    this.registry,
    this.runtimeVersion,
    this.requirements = const {},
    this.exempted = false,
    this.deprecated,
    this.prerelease = false,
  });

  final String version;
  final int? publishTimestamp;
  final String? spec;
  final String? registry;
  final bool compatible;
  final String? runtimeVersion;
  final Map<String, String> requirements;
  final bool exempted;
  final String? deprecated;
  final bool prerelease;

  factory PluginCatalogVersion.fromMap(Map<dynamic, dynamic> map) {
    final install = map['install'];
    final compatibility = map['compatibility'];
    final requirements = <String, String>{};
    if (compatibility is Map) {
      final raw = compatibility['requirements'];
      if (raw is Map) {
        for (final entry in raw.entries) {
          final value = _text(entry.value);
          if (value != null) requirements['${entry.key}'] = value;
        }
      }
    }
    return PluginCatalogVersion(
      version: _text(map['version']) ?? '',
      publishTimestamp: (map['publishTimestamp'] as num?)?.toInt(),
      spec: install is Map ? _text(install['spec']) : null,
      registry: install is Map ? _text(install['registry']) : null,
      compatible: compatibility is Map
          ? compatibility['compatible'] == true
          : true,
      runtimeVersion: compatibility is Map
          ? _text(compatibility['runtimeVersion'])
          : null,
      requirements: requirements,
      exempted: compatibility is Map && compatibility['exempted'] == true,
      deprecated: _text(map['deprecated']),
      prerelease: map['prerelease'] == true,
    );
  }
}

/// One plugin listed by a plugin-market index.
class PluginCatalogEntry {
  const PluginCatalogEntry({
    required this.name,
    required this.title,
    required this.versions,
    required this.installationStatus,
    this.description,
    this.author,
    this.homepage,
    this.repositoryUrl,
    this.icon,
    this.category,
    this.keywords = const [],
    this.defaultVersion,
    this.installedVersion,
  });

  final String name;
  final String title;
  final String? description;
  final String? author;
  final String? homepage;
  final String? repositoryUrl;
  final String? icon;
  final String? category;
  final List<String> keywords;
  final List<PluginCatalogVersion> versions;
  final String? defaultVersion;
  final String installationStatus;
  final String? installedVersion;

  bool get isInstalled =>
      installationStatus == 'installed' ||
      installationStatus == 'provided' ||
      installationStatus == 'different-version' ||
      installationStatus == 'update-available';
  bool get isProvided => installationStatus == 'provided';
  bool get isOtherVersion => installationStatus == 'different-version';
  bool get hasUpdate => installationStatus == 'update-available';
  bool get isCompatible => versions.any((version) => version.compatible);

  PluginCatalogVersion? get defaultVersionInfo {
    final wanted = defaultVersion;
    if (wanted != null) {
      for (final version in versions) {
        if (version.version == wanted && version.compatible) return version;
      }
    }
    for (final version in versions) {
      if (version.compatible) return version;
    }
    if (wanted != null) {
      for (final version in versions) {
        if (version.version == wanted) return version;
      }
    }
    return versions.isEmpty ? null : versions.first;
  }

  String? get installSpec => defaultVersionInfo?.spec;
  String? get installRegistry => defaultVersionInfo?.registry;

  factory PluginCatalogEntry.fromMap(Map<dynamic, dynamic> map) {
    final versions = <PluginCatalogVersion>[];
    final rawVersions = map['versions'];
    if (rawVersions is List) {
      for (final item in rawVersions) {
        if (item is Map) {
          versions.add(PluginCatalogVersion.fromMap(item));
        }
      }
    }
    final metadata = map['metadata'];
    final keywords = <String>[];
    if (metadata is Map) {
      final rawKeywords = metadata['keywords'];
      if (rawKeywords is List) {
        for (final keyword in rawKeywords) {
          final text = _text(keyword);
          if (text != null) keywords.add(text);
        }
      }
    }
    final repository = map['repository'];
    final installation = map['installation'];
    return PluginCatalogEntry(
      name: _text(map['name']) ?? '未知插件',
      title: pluginLocalizedText(map['title']) ?? _text(map['name']) ?? '未知插件',
      description: pluginLocalizedText(map['description']),
      author: _text(map['author']),
      homepage: _text(map['homepage']),
      repositoryUrl: repository is Map ? _text(repository['url']) : null,
      icon: _text(map['icon']),
      category: metadata is Map ? _text(metadata['category']) : null,
      keywords: keywords,
      versions: versions,
      defaultVersion: _text(map['defaultVersion']),
      installationStatus: installation is Map
          ? _text(installation['status']) ?? 'not-installed'
          : 'not-installed',
      installedVersion: installation is Map
          ? _text(installation['installedVersion'])
          : null,
    );
  }
}

/// One page of a plugin-market index.
class PluginCatalogPage {
  const PluginCatalogPage({
    required this.url,
    required this.entries,
    required this.total,
    this.title = '',
    this.description,
    this.fetchedAt,
    this.nextOffset,
  });

  final String url;
  final String title;
  final String? description;
  final int? fetchedAt;
  final List<PluginCatalogEntry> entries;
  final int total;
  final int? nextOffset;

  bool get hasMore => nextOffset != null;

  factory PluginCatalogPage.fromMap(Map<dynamic, dynamic> map) {
    final entries = <PluginCatalogEntry>[];
    final rawEntries = map['entries'] ?? map['plugins'];
    if (rawEntries is List) {
      for (final item in rawEntries) {
        if (item is Map) entries.add(PluginCatalogEntry.fromMap(item));
      }
    }
    return PluginCatalogPage(
      url: _text(map['url']) ?? '',
      title: pluginLocalizedText(map['title']) ?? '',
      description: pluginLocalizedText(map['description']),
      fetchedAt: (map['fetchedAt'] as num?)?.toInt(),
      entries: entries,
      total: (map['total'] as num?)?.toInt() ?? entries.length,
      nextOffset: (map['nextOffset'] as num?)?.toInt(),
    );
  }
}

/// Long description returned by `plugins.detail` / `plugins.entryDetail`.
class PluginDetailDocument {
  const PluginDetailDocument({
    required this.status,
    this.origin,
    this.path,
    this.markdown,
  });

  final String status;
  final String? origin;
  final String? path;
  final String? markdown;

  bool get hasContent =>
      status == 'found' && markdown != null && markdown!.trim().isNotEmpty;

  factory PluginDetailDocument.fromMap(Map<dynamic, dynamic> map) {
    return PluginDetailDocument(
      status: _text(map['status']) ?? 'none',
      origin: _text(map['origin']),
      path: _text(map['path']),
      markdown: _text(map['markdown']),
    );
  }
}

/// One version newer than an installed bundle.
class PluginUpdateInfo {
  const PluginUpdateInfo({
    required this.name,
    this.installed,
    this.versions = const [],
    this.error,
  });

  final String name;
  final String? installed;
  final List<String> versions;
  final String? error;

  bool get hasUpdate => versions.isNotEmpty;
  String? get latest => versions.isEmpty ? null : versions.first;

  factory PluginUpdateInfo.fromMap(Map<dynamic, dynamic> map) {
    final name = _text(map['name']) ?? '';
    var error = _text(map['error']);
    final result = map['result'];
    final versions = <String>[];
    String? installed;
    if (result is Map) {
      installed = _text(result['installed']);
      final status = _text(result['status']);
      if (error == null && status != null && status != 'listed') {
        error = _text(result['reason']) ?? _text(result['problem']);
      }
      final raw = result['versions'];
      if (raw is List) {
        for (final item in raw) {
          final version = item is Map ? _text(item['version']) : _text(item);
          if (version != null) versions.add(version);
        }
      }
    }
    return PluginUpdateInfo(
      name: name,
      installed: installed,
      versions: versions,
      error: error,
    );
  }
}

/// In-memory snapshot of a gateway plugin operation.
class PluginOperation {
  const PluginOperation({
    required this.operationId,
    required this.kind,
    required this.target,
    required this.state,
    required this.restartRequired,
    this.step,
    this.message,
    this.application,
    this.bundle,
    this.version,
    this.errorCode,
    this.errorMessage,
    this.output,
    this.startedAt = 0,
    this.finishedAt,
  });

  final String operationId;
  final String kind;
  final String target;
  final String state;
  final String? step;
  final String? message;
  final String? application;
  final bool restartRequired;
  final String? bundle;
  final String? version;
  final String? errorCode;
  final String? errorMessage;
  final String? output;
  final int startedAt;
  final int? finishedAt;

  bool get isRunning => state == 'running';
  bool get isDone => !isRunning;
  bool get isUnknown => state == 'unknown';
  bool get succeeded => state == 'success';
  bool get failed => state == 'failed';
  bool get cancelled => state == 'cancelled';
  bool get interrupted =>
      errorCode == 'OPERATION_INTERRUPTED' || errorCode == 'PLUGIN_OPERATION_TIMEOUT';

  factory PluginOperation.fromMap(Map<dynamic, dynamic> map) {
    return PluginOperation(
      operationId: _text(map['operationId']) ?? '',
      kind: _text(map['kind']) ?? 'install',
      target: _text(map['target']) ?? '',
      state: _text(map['state']) ?? 'unknown',
      step: _text(map['step']),
      message: _text(map['message']),
      application: _text(map['application']),
      restartRequired: map['restartRequired'] == true,
      bundle: _text(map['bundle']),
      version: _text(map['version']),
      errorCode: _text(map['errorCode']),
      errorMessage: _text(map['errorMessage']),
      output: _text(map['output']),
      startedAt: (map['startedAt'] as num?)?.toInt() ?? 0,
      finishedAt: (map['finishedAt'] as num?)?.toInt(),
    );
  }
}

/// Where a plugin surface opens in the native shell.
///
/// These are the three DSH Creation placements, not literal slot names:
/// `main` is `sidebar.panellist` + `main`; `sessionView` is
/// `conversation.view`; `rightTab` is a `sidebarRight` tab kind.
enum PluginPlacement {
  main,
  sessionView,
  rightTab;

  static PluginPlacement? parse(Object? value) {
    switch (value) {
      case 'main':
        return PluginPlacement.main;
      case 'sessionView':
        return PluginPlacement.sessionView;
      case 'rightTab':
        return PluginPlacement.rightTab;
    }
    return null;
  }

  String get wireName {
    switch (this) {
      case PluginPlacement.main:
        return 'main';
      case PluginPlacement.sessionView:
        return 'sessionView';
      case PluginPlacement.rightTab:
        return 'rightTab';
    }
  }

  /// Fragment `kind` understood by the gateway bridge.
  String get surfaceKind {
    switch (this) {
      case PluginPlacement.main:
        return 'main';
      case PluginPlacement.sessionView:
        return 'view';
      case PluginPlacement.rightTab:
        return 'right';
    }
  }

  bool get sessionBound => this != PluginPlacement.main;
}

/// One mobile-surface entry declared by a plugin (or discovered from the web client).
class PluginContribution {
  const PluginContribution({
    required this.plugin,
    required this.version,
    required this.entryId,
    required this.title,
    required this.icon,
    required this.placement,
    required this.target,
    required this.order,
    this.mode,
    this.minWidth,
    required this.sessionBound,
    required this.enabled,
    required this.bridgeUnavailable,
    required this.source,
  });

  final String plugin;
  final String version;
  final String entryId;
  final String title;
  final String icon;
  final PluginPlacement placement;
  final String target;
  final int order;
  final String? mode;
  final int? minWidth;
  final bool sessionBound;
  final bool enabled;
  final bool bridgeUnavailable;
  final String source; // manifest | discovered

  bool get isMain => placement == PluginPlacement.main;
  bool get isSessionBound => placement != PluginPlacement.main;

  factory PluginContribution.fromMap(Map<dynamic, dynamic> map) {
    final placement = PluginPlacement.parse(map['placement']);
    if (placement == null) {
      throw const FormatException('invalid plugin placement');
    }
    final entryId =
        _text(map['entryId']) ?? _text(map['id']) ?? _text(map['target']) ?? '';
    final target = _text(map['target']) ?? '';
    if (entryId.isEmpty || target.isEmpty) {
      throw const FormatException('plugin contribution missing id/target');
    }
    final title = _text(map['title']) ?? entryId;
    return PluginContribution(
      plugin: _text(map['plugin']) ?? '',
      version: _text(map['version']) ?? '',
      entryId: entryId,
      title: title,
      icon: _text(map['icon']) ?? 'extension',
      placement: placement,
      target: target,
      order: (map['order'] as num?)?.toInt() ?? 0,
      mode: _text(map['mode']),
      minWidth: (map['minWidth'] as num?)?.toInt(),
      sessionBound: map['sessionBound'] == true || placement.sessionBound,
      enabled: map['enabled'] != false,
      bridgeUnavailable: map['bridgeUnavailable'] == true,
      source: _text(map['source']) ?? 'manifest',
    );
  }
}

class PluginContributionInvalid {
  const PluginContributionInvalid({
    required this.plugin,
    this.entryId,
    required this.reason,
  });

  final String plugin;
  final String? entryId;
  final String reason;

  factory PluginContributionInvalid.fromMap(Map<dynamic, dynamic> map) {
    return PluginContributionInvalid(
      plugin: _text(map['plugin']) ?? '',
      entryId: _text(map['entryId']),
      reason: _text(map['reason']) ?? 'invalid',
    );
  }
}

/// Parsed `plugins.mobileContributions` payload.
class PluginContributionSet {
  const PluginContributionSet({
    this.entries = const [],
    this.invalid = const [],
    this.discoveryAvailable = false,
    this.discoveryGeneratedAt,
    this.discoveryStale = false,
    this.generatedAt = 0,
  });

  final List<PluginContribution> entries;
  final List<PluginContributionInvalid> invalid;
  final bool discoveryAvailable;
  final int? discoveryGeneratedAt;
  final bool discoveryStale;
  final int generatedAt;

  bool get isEmpty => entries.isEmpty;

  List<PluginContribution> byPlacement(PluginPlacement placement) =>
      entries.where((entry) => entry.placement == placement).toList();

  List<PluginContribution> forPlugin(String plugin) =>
      entries.where((entry) => entry.plugin == plugin).toList();

  factory PluginContributionSet.fromMap(Map<dynamic, dynamic> map) {
    final entries = <PluginContribution>[];
    final rawEntries = map['entries'];
    if (rawEntries is List) {
      for (final item in rawEntries) {
        if (item is! Map) continue;
        try {
          final parsed = PluginContribution.fromMap(item);
          if (parsed.enabled && !parsed.bridgeUnavailable) entries.add(parsed);
        } on FormatException {
          // The gateway already validates; a malformed row is ignored here.
        }
      }
    }
    entries.sort((left, right) {
      final order = left.order.compareTo(right.order);
      if (order != 0) return order;
      return left.title.toLowerCase().compareTo(right.title.toLowerCase());
    });
    final invalid = <PluginContributionInvalid>[];
    final rawInvalid = map['invalid'];
    if (rawInvalid is List) {
      for (final item in rawInvalid) {
        if (item is Map) invalid.add(PluginContributionInvalid.fromMap(item));
      }
    }
    final discovery = map['discovery'];
    final discoveryMap = discovery is Map ? discovery : const {};
    return PluginContributionSet(
      entries: entries,
      invalid: invalid,
      discoveryAvailable: discoveryMap['available'] == true,
      discoveryGeneratedAt: (discoveryMap['generatedAt'] as num?)?.toInt(),
      discoveryStale: discoveryMap['stale'] == true,
      generatedAt: (map['generatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}
