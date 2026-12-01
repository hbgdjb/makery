/// Read-only description of a special-edition build's fixed model setup.
///
/// The API keys are injected into the APK asset and never returned to Dart;
/// this model only carries providers, endpoints and the allowed model subset.
class SpecialEditionModel {
  const SpecialEditionModel({
    required this.id,
    required this.label,
    this.providerId = '',
    this.providerName = '',
    this.baseURL = '',
    this.api = '',
  });

  final String id;
  final String label;
  final String providerId;
  final String providerName;
  final String baseURL;
  final String api;

  factory SpecialEditionModel.fromMap(Map<dynamic, dynamic> map) {
    final id = (map['id'] as String?)?.trim() ?? '';
    final label = (map['label'] as String?)?.trim() ?? '';
    return SpecialEditionModel(
      id: id,
      label: label.isEmpty ? id : label,
      providerId: (map['providerId'] as String?)?.trim() ?? '',
      providerName: (map['providerName'] as String?)?.trim() ?? '',
      baseURL: (map['baseURL'] as String?)?.trim() ?? '',
      api: (map['api'] as String?)?.trim() ?? '',
    );
  }
}

class SpecialEditionProvider {
  const SpecialEditionProvider({
    required this.id,
    required this.name,
    required this.baseURL,
    required this.api,
    required this.models,
    required this.keyConfigured,
  });

  final String id;
  final String name;
  final String baseURL;
  final String api;
  final List<SpecialEditionModel> models;
  final bool keyConfigured;

  factory SpecialEditionProvider.fromMap(Map<dynamic, dynamic> map) {
    final id = (map['id'] as String?)?.trim() ?? '';
    final name = (map['name'] as String?)?.trim() ?? id;
    final baseURL = (map['baseURL'] as String?)?.trim() ?? '';
    final api = (map['api'] as String?)?.trim() ?? '';
    final models = <SpecialEditionModel>[];
    final raw = map['models'];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final model = SpecialEditionModel.fromMap(item);
        if (model.id.isEmpty) continue;
        models.add(
          SpecialEditionModel(
            id: model.id,
            label: model.label,
            providerId: id,
            providerName: name,
            baseURL: baseURL,
            api: api,
          ),
        );
      }
    }
    return SpecialEditionProvider(
      id: id,
      name: name.isEmpty ? id : name,
      baseURL: baseURL,
      api: api,
      models: models,
      keyConfigured: map['keyConfigured'] == true,
    );
  }
}

class SpecialEditionInfo {
  const SpecialEditionInfo({
    required this.enabled,
    required this.appLabel,
    required this.providers,
    required this.models,
    required this.defaultModel,
  });

  final bool enabled;
  final String appLabel;
  final List<SpecialEditionProvider> providers;
  final List<SpecialEditionModel> models;
  final String defaultModel;

  static const disabled = SpecialEditionInfo(
    enabled: false,
    appLabel: '',
    providers: [],
    models: [],
    defaultModel: '',
  );

  List<String> get modelIds => models.map((model) => model.id).toList();
  bool get keyConfigured =>
      providers.isNotEmpty &&
      providers.every((provider) => provider.keyConfigured);

  /// Backward-compatible convenience values for the single-provider page.
  String get provider => providers.isEmpty ? '' : providers.first.id;
  String get name => providers.isEmpty ? '' : providers.first.name;
  String get baseURL => providers.isEmpty ? '' : providers.first.baseURL;
  String get api => providers.isEmpty ? '' : providers.first.api;

  SpecialEditionModel? modelById(String id) {
    for (final model in models) {
      if (model.id == id) return model;
    }
    return null;
  }

  SpecialEditionProvider? providerForModel(String id) {
    final model = modelById(id);
    if (model == null) return null;
    for (final provider in providers) {
      if (provider.id == model.providerId) return provider;
    }
    return null;
  }

  factory SpecialEditionInfo.fromMap(Map<dynamic, dynamic> map) {
    if (map['enabled'] != true) return disabled;
    final providers = <SpecialEditionProvider>[];
    final rawProviders = map['providers'];
    if (rawProviders is List) {
      for (final item in rawProviders) {
        if (item is! Map) continue;
        final provider = SpecialEditionProvider.fromMap(item);
        if (provider.id.isNotEmpty) providers.add(provider);
      }
    }
    final models = <SpecialEditionModel>[];
    for (final provider in providers) {
      models.addAll(provider.models);
    }
    if (models.isEmpty) {
      // Legacy single-provider asset: synthesize a provider so the page still
      // has endpoint and key information.
      final rawModels = map['models'];
      final legacyModels = <SpecialEditionModel>[];
      if (rawModels is List) {
        for (final item in rawModels) {
          if (item is! Map) continue;
          final model = SpecialEditionModel.fromMap(item);
          if (model.id.isNotEmpty) legacyModels.add(model);
        }
      }
      final id = (map['provider'] as String?)?.trim() ?? 'open-design';
      final name = (map['name'] as String?)?.trim() ?? 'Open Design';
      final baseURL = (map['baseURL'] as String?)?.trim() ?? '';
      final api = (map['api'] as String?)?.trim() ?? 'openai-completions';
      final keyConfigured = map['keyConfigured'] == true;
      providers.add(
        SpecialEditionProvider(
          id: id,
          name: name,
          baseURL: baseURL,
          api: api,
          models: legacyModels,
          keyConfigured: keyConfigured,
        ),
      );
      for (final model in legacyModels) {
        models.add(
          SpecialEditionModel(
            id: model.id,
            label: model.label,
            providerId: id,
            providerName: name,
            baseURL: baseURL,
            api: api,
          ),
        );
      }
    }
    return SpecialEditionInfo(
      enabled: true,
      appLabel: (map['appLabel'] as String?) ?? 'MAKERY 特别版',
      providers: providers,
      models: models,
      defaultModel:
          (map['defaultModel'] as String?) ??
          (models.isEmpty ? '' : models.first.id),
    );
  }
}
