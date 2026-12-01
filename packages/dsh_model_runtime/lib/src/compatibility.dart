import 'models.dart';

/// How well a catalog model matches the current device.
enum CompatibilityLevel {
  blocked,
  tight,
  runnable,
  recommended;

  String get label => switch (this) {
    CompatibilityLevel.blocked => '不适用',
    CompatibilityLevel.tight => '内存偏紧',
    CompatibilityLevel.runnable => '可运行',
    CompatibilityLevel.recommended => '本机推荐',
  };

  bool get isBlocked => this == CompatibilityLevel.blocked;
}

class ModelCompatibility {
  const ModelCompatibility({
    required this.level,
    this.reasons = const [],
    this.gpuFallback = false,
  });

  final CompatibilityLevel level;
  final List<String> reasons;
  final bool gpuFallback;

  bool get isRecommended => level == CompatibilityLevel.recommended;
  bool get isBlocked => level == CompatibilityLevel.blocked;
  bool get isTight => level == CompatibilityLevel.tight;

  String get summary => reasons.isEmpty ? level.label : reasons.join('；');
}

int tierRank(String tier) {
  final text = tier.trim().toUpperCase();
  if (text.isEmpty) return 0;
  return switch (text[0]) {
    'A' => 1,
    'B' => 2,
    'C' => 3,
    'D' => 4,
    _ => 0,
  };
}

/// Pure recommendation rule shared by the local-model page and tests.
///
/// Hard blocks use total RAM (stable capability), not available RAM (which
/// fluctuates with background apps). `recommendedRamMb` only downgrades a model
/// to "tight"; it does not block it.
ModelCompatibility evaluateModelCompatibility({
  required ModelDescriptor model,
  required DeviceProfile device,
  required int freeStorageBytes,
}) {
  if (model.installed) {
    return const ModelCompatibility(level: CompatibilityLevel.recommended);
  }
  if (model.disabled) {
    return ModelCompatibility(
      level: CompatibilityLevel.blocked,
      reasons: [model.disabledReason ?? '目录标记为不可用'],
    );
  }

  final reasons = <String>[];
  final ramBlocked = model.minRamMb > 0 && device.totalRamMb > 0 &&
      device.totalRamMb < model.minRamMb;
  if (ramBlocked) {
    reasons.add('内存不足：最低 ${model.minRamMb} MB，本机 ${device.totalRamMb} MB');
  }

  final requiredStorage = model.downloadBytes + 1024 * 1024 * 1024;
  final storageBlocked = freeStorageBytes > 0 &&
      freeStorageBytes < requiredStorage;
  if (storageBlocked) {
    reasons.add(
      '存储不足：需要 ${formatBytes(requiredStorage)}，'
      '可用 ${formatBytes(freeStorageBytes)}',
    );
  }
  if (ramBlocked || storageBlocked) {
    return ModelCompatibility(
      level: CompatibilityLevel.blocked,
      reasons: reasons,
    );
  }

  final deviceRank = tierRank(device.deviceTier);
  final modelRank = tierRank(model.tier);
  final tierOk = modelRank == 0 || deviceRank == 0 || modelRank <= deviceRank;
  if (!tierOk) {
    reasons.add('模型档位 ${model.tier} 高于本机 ${device.deviceTier}');
  }

  final tight = model.recommendedRamMb > 0 && device.totalRamMb > 0 &&
      device.totalRamMb < model.recommendedRamMb;
  if (tight) {
    reasons.add('低于推荐内存 ${model.recommendedRamMb} MB，可能卡顿');
  }

  final gpuFallback = model.family == ModelFamily.image && !device.vulkan;
  if (gpuFallback) {
    reasons.add('未检测到 Vulkan，生图将回退 CPU');
  }

  final level = tierOk && !tight
      ? CompatibilityLevel.recommended
      : tight
      ? CompatibilityLevel.tight
      : CompatibilityLevel.runnable;
  return ModelCompatibility(
    level: level,
    reasons: reasons,
    gpuFallback: gpuFallback,
  );
}

/// Picks one best non-installed model per family for the "本机推荐" card.
List<ModelDescriptor> recommendedModelsForDevice({
  required List<ModelDescriptor> models,
  required DeviceProfile device,
  required int freeStorageBytes,
}) {
  final bestByFamily = <ModelFamily, ModelDescriptor>{};
  for (final model in models) {
    if (model.installed) continue;
    final compatibility = evaluateModelCompatibility(
      model: model,
      device: device,
      freeStorageBytes: freeStorageBytes,
    );
    if (!compatibility.isRecommended) continue;
    final current = bestByFamily[model.family];
    if (current == null) {
      bestByFamily[model.family] = model;
      continue;
    }
    final candidateRank = tierRank(model.tier);
    final currentRank = tierRank(current.tier);
    if (candidateRank > currentRank ||
        (candidateRank == currentRank &&
            model.recommendedRamMb > current.recommendedRamMb)) {
      bestByFamily[model.family] = model;
    }
  }
  return ModelFamily.values
      .where(bestByFamily.containsKey)
      .map((family) => bestByFamily[family]!)
      .toList();
}
