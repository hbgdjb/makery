/// Data objects shared by the Dart UI and the native model runtime.
///
/// Every class parses the map shape produced by
/// `com.dshmobile.modelruntime`; keep the two sides in sync.
library;

enum ModelFamily {
  llm,
  image,
  tts,
  ocr,
  other;

  static ModelFamily fromString(String? value) {
    return switch (value) {
      'llm' => ModelFamily.llm,
      'image' => ModelFamily.image,
      'tts' => ModelFamily.tts,
      'ocr' => ModelFamily.ocr,
      _ => ModelFamily.other,
    };
  }

  String get label => switch (this) {
    ModelFamily.llm => '语言模型',
    ModelFamily.image => '生图模型',
    ModelFamily.tts => '语音模型',
    ModelFamily.ocr => 'OCR 模型',
    ModelFamily.other => '其他模型',
  };
}

/// Coarse lifecycle of one model download.
enum DownloadStage {
  idle,
  queued,
  downloading,
  paused,
  verifying,
  ready,
  failed;

  static DownloadStage fromString(String? value) {
    return DownloadStage.values.firstWhere(
      (stage) => stage.name == value,
      orElse: () => DownloadStage.idle,
    );
  }

  bool get isActive =>
      this == DownloadStage.queued ||
      this == DownloadStage.downloading ||
      this == DownloadStage.verifying;
}

/// Installed + download state shown in the catalog.
enum ModelInstallState {
  pending,
  notInstalled,
  downloading,
  paused,
  verifying,
  ready,
  updateAvailable,
  failed;

  static ModelInstallState fromString(String? value) {
    return ModelInstallState.values.firstWhere(
      (state) => state.name == value,
      orElse: () => ModelInstallState.notInstalled,
    );
  }
}

Map<String, dynamic> asMap(Object? value) {
  if (value is Map) return value.cast<String, dynamic>();
  return const <String, dynamic>{};
}

List<dynamic> asList(Object? value) => value is List ? value : const [];

String? asString(Object? value) {
  if (value is String && value.isNotEmpty) return value;
  return null;
}

int asInt(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}

bool asBool(Object? value) => value == true;

class ModelLicense {
  const ModelLicense({
    required this.name,
    required this.url,
    required this.commercialUse,
    required this.version,
    this.notice,
  });

  final String name;
  final String? url;
  final bool commercialUse;
  final String version;
  final String? notice;

  factory ModelLicense.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return ModelLicense(
      name: asString(source['name']) ?? 'Unknown',
      url: asString(source['url']),
      commercialUse: asBool(source['commercialUse']),
      version: asString(source['version']) ?? '1',
      notice: asString(source['notice']),
    );
  }

  Map<String, dynamic> toMap() => {
    'name': name,
    'url': url,
    'commercialUse': commercialUse,
    'version': version,
    'notice': notice,
  };
}

class ModelFile {
  const ModelFile({
    required this.name,
    required this.size,
    required this.sha256,
    required this.url,
    required this.mirrors,
  });

  final String name;
  final int size;
  final String? sha256;
  final String? url;
  final List<String> mirrors;

  bool get hasSource => url != null || mirrors.isNotEmpty;

  List<String> get sources => [
    ?url,
    ...mirrors.where((mirror) => mirror != url),
  ];

  factory ModelFile.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return ModelFile(
      name: asString(source['name']) ?? '',
      size: asInt(source['size']),
      sha256: asString(source['sha256']),
      url: asString(source['url']),
      mirrors: asList(
        source['mirrors'],
      ).map((item) => item.toString()).where((item) => item.isNotEmpty).toList(),
    );
  }

  Map<String, dynamic> toMap() => {
    'name': name,
    'size': size,
    'sha256': sha256,
    'url': url,
    'mirrors': mirrors,
  };
}

class SharedModelFile {
  const SharedModelFile({
    required this.id,
    required this.name,
    required this.fileName,
    required this.size,
    required this.sha256,
    required this.note,
  });

  final String id;
  final String name;
  final String fileName;
  final int size;
  final String? sha256;
  final String? note;

  factory SharedModelFile.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return SharedModelFile(
      id: asString(source['id']) ?? '',
      name: asString(source['name']) ?? asString(source['id']) ?? '',
      fileName: asString(source['fileName']) ?? '',
      size: asInt(source['size']),
      sha256: asString(source['sha256']),
      note: asString(source['note']),
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'name': name,
    'fileName': fileName,
    'size': size,
    'sha256': sha256,
    'note': note,
  };
}

class ModelDescriptor {
  const ModelDescriptor({
    required this.id,
    required this.name,
    required this.family,
    required this.engine,
    required this.format,
    required this.quantization,
    required this.tier,
    required this.description,
    required this.version,
    required this.minRamMb,
    required this.recommendedRamMb,
    required this.license,
    required this.files,
    required this.sharedFiles,
    required this.ownBytes,
    required this.sharedBytes,
    required this.totalBytes,
    required this.downloadBytes,
    required this.installState,
    required this.receivedBytes,
    required this.verified,
    required this.licenseAccepted,
    required this.unverified,
    required this.downloadable,
    required this.debugOnly,
    required this.pendingReason,
    required this.disabled,
    required this.disabledReason,
  });

  final String id;
  final String name;
  final ModelFamily family;
  final String engine;
  final String format;
  final String quantization;
  final String tier;
  final String description;
  final String version;
  final int minRamMb;
  final int recommendedRamMb;
  final ModelLicense license;
  final List<ModelFile> files;
  final List<SharedModelFile> sharedFiles;
  final int ownBytes;
  final int sharedBytes;
  final int totalBytes;
  final int downloadBytes;
  final ModelInstallState installState;
  final int receivedBytes;
  final bool verified;
  final bool licenseAccepted;
  final bool unverified;
  final bool downloadable;
  final bool debugOnly;
  final String? pendingReason;
  final bool disabled;
  final String? disabledReason;

  bool get installed =>
      installState == ModelInstallState.ready ||
      installState == ModelInstallState.updateAvailable;

  bool get commercialUse => license.commercialUse;

  factory ModelDescriptor.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    final files = asList(
      source['files'],
    ).map((item) => ModelFile.fromMap(asMap(item))).toList();
    final sharedFiles = asList(
      source['sharedFiles'],
    ).map((item) => SharedModelFile.fromMap(asMap(item))).toList();
    final ownBytes = asInt(source['ownBytes']) > 0
        ? asInt(source['ownBytes'])
        : files.fold(0, (sum, file) => sum + file.size);
    final sharedBytes = asInt(source['sharedBytes']) > 0
        ? asInt(source['sharedBytes'])
        : sharedFiles.fold(0, (sum, file) => sum + file.size);
    final totalBytes = asInt(source['totalBytes']) > 0
        ? asInt(source['totalBytes'])
        : ownBytes + sharedBytes;
    final downloadBytes = asInt(source['downloadBytes']) > 0
        ? asInt(source['downloadBytes'])
        : totalBytes;
    return ModelDescriptor(
      id: asString(source['id']) ?? '',
      name: asString(source['name']) ?? asString(source['id']) ?? '',
      family: ModelFamily.fromString(asString(source['family'])),
      engine: asString(source['engine']) ?? '-',
      format: asString(source['format']) ?? '-',
      quantization: asString(source['quantization']) ?? '-',
      tier: asString(source['tier']) ?? '-',
      description: asString(source['description']) ?? '',
      version: asString(source['version']) ?? '1.0.0',
      minRamMb: asInt(source['minRamMb']),
      recommendedRamMb: asInt(source['recommendedRamMb']),
      license: ModelLicense.fromMap(asMap(source['license'])),
      files: files,
      sharedFiles: sharedFiles,
      ownBytes: ownBytes,
      sharedBytes: sharedBytes,
      totalBytes: totalBytes,
      downloadBytes: downloadBytes,
      installState: ModelInstallState.fromString(
        asString(source['installState']),
      ),
      receivedBytes: asInt(source['receivedBytes']),
      verified: asBool(source['verified']),
      licenseAccepted: asBool(source['licenseAccepted']),
      unverified: asBool(source['unverified']),
      downloadable: asBool(source['downloadable']),
      debugOnly: asBool(source['debugOnly']),
      pendingReason: asString(source['pendingReason']),
      disabled: asBool(source['disabled']),
      disabledReason: asString(source['disabledReason']),
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'name': name,
    'family': family.name,
    'engine': engine,
    'format': format,
    'quantization': quantization,
    'tier': tier,
    'description': description,
    'version': version,
    'minRamMb': minRamMb,
    'recommendedRamMb': recommendedRamMb,
    'license': license.toMap(),
    'files': files.map((file) => file.toMap()).toList(),
    'sharedFiles': sharedFiles.map((file) => file.toMap()).toList(),
    'ownBytes': ownBytes,
    'sharedBytes': sharedBytes,
    'totalBytes': totalBytes,
    'downloadBytes': downloadBytes,
    'installState': installState.name,
    'receivedBytes': receivedBytes,
    'verified': verified,
    'licenseAccepted': licenseAccepted,
    'unverified': unverified,
    'downloadable': downloadable,
    'debugOnly': debugOnly,
    'pendingReason': pendingReason,
    'disabled': disabled,
    'disabledReason': disabledReason,
  };
}

class DeviceProfile {
  const DeviceProfile({
    required this.abi,
    required this.supportedAbis,
    required this.totalRamMb,
    required this.availRamMb,
    required this.freeStorageBytes,
    required this.totalStorageBytes,
    required this.cpuCores,
    required this.vulkan,
    required this.opencl,
    required this.recommendedQuant,
    required this.deviceTier,
    required this.deviceTierLabel,
    required this.androidSdk,
    required this.model,
  });

  final String abi;
  final List<String> supportedAbis;
  final int totalRamMb;
  final int availRamMb;
  final int freeStorageBytes;
  final int totalStorageBytes;
  final int cpuCores;
  final bool vulkan;
  final bool opencl;
  final String recommendedQuant;
  final String deviceTier;
  final String deviceTierLabel;
  final int androidSdk;
  final String model;

  factory DeviceProfile.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return DeviceProfile(
      abi: asString(source['abi']) ?? '-',
      supportedAbis: asList(
        source['supportedAbis'],
      ).map((item) => item.toString()).toList(),
      totalRamMb: asInt(source['totalRamMb']),
      availRamMb: asInt(source['availRamMb']),
      freeStorageBytes: asInt(source['freeStorageBytes']),
      totalStorageBytes: asInt(source['totalStorageBytes']),
      cpuCores: asInt(source['cpuCores']),
      vulkan: asBool(source['vulkan']),
      opencl: asBool(source['opencl']),
      recommendedQuant: asString(source['recommendedQuant']) ?? '-',
      deviceTier: asString(source['deviceTier']) ?? '-',
      deviceTierLabel: asString(source['deviceTierLabel']) ?? '-',
      androidSdk: asInt(source['androidSdk']),
      model: asString(source['model']) ?? '-',
    );
  }
}

class StorageInfo {
  const StorageInfo({
    required this.root,
    required this.freeBytes,
    required this.totalBytes,
    required this.modelsBytes,
  });

  final String root;
  final int freeBytes;
  final int totalBytes;
  final int modelsBytes;

  factory StorageInfo.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return StorageInfo(
      root: asString(source['root']) ?? '-',
      freeBytes: asInt(source['freeBytes']),
      totalBytes: asInt(source['totalBytes']),
      modelsBytes: asInt(source['modelsBytes']),
    );
  }
}

class DownloadSnapshot {
  const DownloadSnapshot({
    required this.modelId,
    required this.stage,
    required this.receivedBytes,
    required this.totalBytes,
    required this.speedBps,
    required this.etaSeconds,
    required this.currentFile,
    required this.fileCount,
    required this.source,
    required this.errorCode,
    required this.errorMessage,
  });

  final String modelId;
  final DownloadStage stage;
  final int receivedBytes;
  final int totalBytes;
  final int speedBps;
  final int etaSeconds;
  final String? currentFile;
  final int fileCount;
  final String? source;
  final String? errorCode;
  final String? errorMessage;

  bool get isActive => stage.isActive;

  double get fraction {
    if (totalBytes <= 0) return 0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  factory DownloadSnapshot.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return DownloadSnapshot(
      modelId: asString(source['modelId']) ?? '',
      stage: DownloadStage.fromString(asString(source['stage'])),
      receivedBytes: asInt(source['receivedBytes']),
      totalBytes: asInt(source['totalBytes']),
      speedBps: asInt(source['speedBps']),
      etaSeconds: asInt(source['etaSeconds']),
      currentFile: asString(source['currentFile']),
      fileCount: asInt(source['fileCount']),
      source: asString(source['source']),
      errorCode: asString(source['errorCode']),
      errorMessage: asString(source['errorMessage']),
    );
  }

  static DownloadSnapshot idle(String modelId) => DownloadSnapshot(
    modelId: modelId,
    stage: DownloadStage.idle,
    receivedBytes: 0,
    totalBytes: 0,
    speedBps: 0,
    etaSeconds: 0,
    currentFile: null,
    fileCount: 0,
    source: null,
    errorCode: null,
    errorMessage: null,
  );
}

class FileVerifyResult {
  const FileVerifyResult({
    required this.name,
    required this.expectedSha256,
    required this.actualSha256,
    required this.ok,
  });

  final String name;
  final String? expectedSha256;
  final String? actualSha256;
  final bool ok;

  factory FileVerifyResult.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return FileVerifyResult(
      name: asString(source['name']) ?? '',
      expectedSha256: asString(source['expectedSha256']),
      actualSha256: asString(source['actualSha256']),
      ok: asBool(source['ok']),
    );
  }
}

class VerifyResult {
  const VerifyResult({
    required this.ok,
    required this.files,
    required this.message,
  });

  final bool ok;
  final List<FileVerifyResult> files;
  final String? message;

  factory VerifyResult.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return VerifyResult(
      ok: asBool(source['ok']),
      files: asList(
        source['files'],
      ).map((item) => FileVerifyResult.fromMap(asMap(item))).toList(),
      message: asString(source['message']),
    );
  }
}

class LicenseStatus {
  const LicenseStatus({
    required this.modelId,
    required this.accepted,
    required this.commercialUse,
    required this.allowNonCommercial,
    required this.license,
  });

  final String modelId;
  final bool accepted;
  final bool commercialUse;
  final bool allowNonCommercial;
  final ModelLicense license;

  bool get blockedByCommercial => !commercialUse && !allowNonCommercial;

  factory LicenseStatus.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return LicenseStatus(
      modelId: asString(source['modelId']) ?? '',
      accepted: asBool(source['accepted']),
      commercialUse: asBool(source['commercialUse']),
      allowNonCommercial: asBool(source['allowNonCommercial']),
      license: ModelLicense.fromMap(asMap(source['license'])),
    );
  }
}

class EngineStatus {
  const EngineStatus({
    required this.available,
    required this.state,
    required this.engine,
    required this.reason,
    required this.pid,
    required this.processName,
    required this.mainProcessPid,
  });

  final bool available;
  final String state;
  final String engine;
  final String? reason;
  final int pid;
  final String processName;
  final int mainProcessPid;

  bool get isStub => reason == 'engine_not_installed';

  factory EngineStatus.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return EngineStatus(
      available: asBool(source['available']),
      state: asString(source['state']) ?? 'unavailable',
      engine: asString(source['engine']) ?? 'none',
      reason: asString(source['reason']),
      pid: asInt(source['pid']),
      processName: asString(source['processName']) ?? '-',
      mainProcessPid: asInt(source['mainProcessPid']),
    );
  }
}

class EngineOptions {
  const EngineOptions({
    this.contextSize = 4096,
    this.threads = 4,
    this.gpuLayers = 0,
    this.useVulkan = false,
    this.systemPrompt,
  });

  final int contextSize;
  final int threads;
  final int gpuLayers;
  final bool useVulkan;

  /// Optional system message applied right after the model loads. The
  /// official llama.cpp core renders it through the model's chat template.
  final String? systemPrompt;

  Map<String, dynamic> toMap() => {
    'contextSize': contextSize,
    'threads': threads,
    'gpuLayers': gpuLayers,
    'useVulkan': useVulkan,
    if (systemPrompt != null) 'systemPrompt': systemPrompt,
  };
}

class GenerationRequest {
  const GenerationRequest({
    this.jobId,
    required this.modelId,
    required this.prompt,
    this.messages,
    this.kind = 'text',
    this.maxTokens = 512,
    this.temperature = 0.7,
    this.topK = 40,
    this.topP = 0.95,
    this.systemPrompt,
    this.imageWidth = 512,
    this.imageHeight = 512,
    this.steps = 8,
  });

  final String? jobId;
  final String modelId;
  final String prompt;

  /// OpenAI-style conversation ([{role, content}]), sent when the caller wants
  /// history-aware generation (the native engine replays mismatching prefixes).
  final List<Map<String, String>>? messages;
  final String kind;
  final int maxTokens;
  final double temperature;
  final int topK;
  final double topP;
  final String? systemPrompt;
  final int imageWidth;
  final int imageHeight;
  final int steps;

  Map<String, dynamic> toMap() => {
    'jobId': jobId,
    'modelId': modelId,
    'prompt': prompt,
    if (messages != null) 'messages': messages,
    'kind': kind,
    'maxTokens': maxTokens,
    'temperature': temperature,
    'topK': topK,
    'topP': topP,
    if (systemPrompt != null) 'systemPrompt': systemPrompt,
    'imageWidth': imageWidth,
    'imageHeight': imageHeight,
    'steps': steps,
  };
}

class GenerationEvent {
  const GenerationEvent({
    required this.jobId,
    required this.type,
    this.kind,
    this.delta,
    this.progress,
    this.result,
    this.errorCode,
    this.errorMessage,
  });

  final String jobId;
  final String type;
  final String? kind;
  final String? delta;
  final double? progress;
  final Map<String, dynamic>? result;
  final String? errorCode;
  final String? errorMessage;

  factory GenerationEvent.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    final rawProgress = source['progress'];
    return GenerationEvent(
      jobId: asString(source['jobId']) ?? '',
      type: asString(source['type']) ?? 'generation.delta',
      kind: asString(source['kind']),
      delta: asString(source['delta']),
      progress: rawProgress is num ? rawProgress.toDouble() : null,
      result:
          source['result'] is Map
              ? asMap(source['result'])
              : null,
      errorCode: asString(source['code']),
      errorMessage: asString(source['message']),
    );
  }
}

class LoadResult {
  const LoadResult({
    required this.ok,
    required this.modelId,
    required this.errorCode,
    required this.message,
  });

  final bool ok;
  final String modelId;
  final String? errorCode;
  final String? message;

  factory LoadResult.fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    return LoadResult(
      ok: asBool(source['ok']),
      modelId: asString(source['modelId']) ?? '',
      errorCode: asString(source['code']),
      message: asString(source['message']),
    );
  }
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100 || unit == 0 ? 0 : (value >= 10 ? 1 : 2);
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

String formatSpeed(int bytesPerSecond) {
  if (bytesPerSecond <= 0) return '-';
  return '${formatBytes(bytesPerSecond)}/s';
}

String formatEta(int seconds) {
  if (seconds <= 0) return '-';
  if (seconds < 60) return '$seconds 秒';
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  if (minutes < 60) return '$minutes 分 ${rest.toString().padLeft(2, '0')} 秒';
  final hours = minutes ~/ 60;
  return '$hours 小时 ${(minutes % 60).toString().padLeft(2, '0')} 分';
}
