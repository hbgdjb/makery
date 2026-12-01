import 'package:dsh_model_runtime/dsh_model_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const gb = 1024 * 1024 * 1024;

  DeviceProfile device({
    required int totalRamMb,
    required String tier,
    bool vulkan = true,
  }) => DeviceProfile.fromMap({
    'abi': 'arm64-v8a',
    'supportedAbis': ['arm64-v8a'],
    'totalRamMb': totalRamMb,
    'availRamMb': totalRamMb ~/ 2,
    'freeStorageBytes': 32 * gb,
    'totalStorageBytes': 128 * gb,
    'cpuCores': 8,
    'vulkan': vulkan,
    'opencl': false,
    'recommendedQuant': 'Q4_K_M',
    'deviceTier': tier,
    'deviceTierLabel': tier,
    'androidSdk': 36,
    'model': 'Test',
  });

  ModelDescriptor model({
    required String id,
    required ModelFamily family,
    required String tier,
    required int minRamMb,
    required int recommendedRamMb,
    int downloadBytes = gb,
    bool installed = false,
    bool disabled = false,
  }) => ModelDescriptor.fromMap({
    'id': id,
    'name': id,
    'family': family.name,
    'engine': 'llama.cpp',
    'tier': tier,
    'minRamMb': minRamMb,
    'recommendedRamMb': recommendedRamMb,
    'ownBytes': downloadBytes,
    'totalBytes': downloadBytes,
    'downloadBytes': downloadBytes,
    'installState': installed ? 'ready' : 'notInstalled',
    'disabled': disabled,
    'files': [
      {'name': '$id.gguf', 'size': downloadBytes},
    ],
  });

  test('tier ranks', () {
    expect(tierRank('A'), 1);
    expect(tierRank('B'), 2);
    expect(tierRank('C'), 3);
    expect(tierRank('D'), 4);
    expect(tierRank('C/D'), 3);
    expect(tierRank('-'), 0);
  });

  test('A device recommends 0.8B but marks 2B as tight', () {
    final a = device(totalRamMb: 4096, tier: 'A');
    final small = model(
      id: 'qwen0.8',
      family: ModelFamily.llm,
      tier: 'A',
      minRamMb: 2048,
      recommendedRamMb: 4096,
    );
    final twoB = model(
      id: 'qwen2',
      family: ModelFamily.llm,
      tier: 'B',
      minRamMb: 4096,
      recommendedRamMb: 6144,
    );
    expect(
      evaluateModelCompatibility(
        model: small,
        device: a,
        freeStorageBytes: 32 * gb,
      ).level,
      CompatibilityLevel.recommended,
    );
    final tight = evaluateModelCompatibility(
      model: twoB,
      device: a,
      freeStorageBytes: 32 * gb,
    );
    expect(tight.level, CompatibilityLevel.tight);
    expect(tight.summary, contains('推荐内存'));
  });

  test('image model is blocked below min RAM', () {
    final a = device(totalRamMb: 4096, tier: 'A');
    final flux = model(
      id: 'flux',
      family: ModelFamily.image,
      tier: 'C',
      minRamMb: 8192,
      recommendedRamMb: 12288,
      downloadBytes: 5 * gb,
    );
    final result = evaluateModelCompatibility(
      model: flux,
      device: a,
      freeStorageBytes: 32 * gb,
    );
    expect(result.level, CompatibilityLevel.blocked);
    expect(result.summary, contains('内存不足'));
  });

  test('C device recommends 4B; 9B is tight on 12 GB', () {
    final c = device(totalRamMb: 8192, tier: 'C');
    final fourB = model(
      id: 'qwen4',
      family: ModelFamily.llm,
      tier: 'C',
      minRamMb: 6144,
      recommendedRamMb: 8192,
    );
    expect(
      evaluateModelCompatibility(
        model: fourB,
        device: c,
        freeStorageBytes: 32 * gb,
      ).level,
      CompatibilityLevel.recommended,
    );

    final d = device(totalRamMb: 12288, tier: 'D');
    final nineB = model(
      id: 'flux9',
      family: ModelFamily.image,
      tier: 'D',
      minRamMb: 12288,
      recommendedRamMb: 16384,
      downloadBytes: 8 * gb,
    );
    final result = evaluateModelCompatibility(
      model: nineB,
      device: d,
      freeStorageBytes: 64 * gb,
    );
    expect(result.level, CompatibilityLevel.tight);
  });

  test('storage shortfall blocks download', () {
    final d = device(totalRamMb: 16384, tier: 'D');
    final result = evaluateModelCompatibility(
      model: model(
        id: 'qwen4',
        family: ModelFamily.llm,
        tier: 'C',
        minRamMb: 6144,
        recommendedRamMb: 8192,
        downloadBytes: 3 * gb,
      ),
      device: d,
      freeStorageBytes: 1 * gb,
    );
    expect(result.level, CompatibilityLevel.blocked);
    expect(result.summary, contains('存储不足'));
  });

  test('vulkan fallback is a warning, not a block', () {
    final c = device(totalRamMb: 8192, tier: 'C', vulkan: false);
    final result = evaluateModelCompatibility(
      model: model(
        id: 'flux4',
        family: ModelFamily.image,
        tier: 'C',
        minRamMb: 8192,
        recommendedRamMb: 8192,
        downloadBytes: 4 * gb,
      ),
      device: c,
      freeStorageBytes: 32 * gb,
    );
    expect(result.level, CompatibilityLevel.recommended);
    expect(result.gpuFallback, isTrue);
    expect(result.summary, contains('Vulkan'));
  });

  test('installed model is never blocked by current storage', () {
    final a = device(totalRamMb: 4096, tier: 'A');
    final result = evaluateModelCompatibility(
      model: model(
        id: 'installed',
        family: ModelFamily.llm,
        tier: 'C',
        minRamMb: 6144,
        recommendedRamMb: 8192,
        installed: true,
      ),
      device: a,
      freeStorageBytes: 1,
    );
    expect(result.level, CompatibilityLevel.recommended);
  });

  test('recommended list picks one best model per family', () {
    final d = device(totalRamMb: 16384, tier: 'D');
    final models = [
      model(
        id: 'qwen4',
        family: ModelFamily.llm,
        tier: 'C',
        minRamMb: 6144,
        recommendedRamMb: 8192,
      ),
      model(
        id: 'phi',
        family: ModelFamily.llm,
        tier: 'C',
        minRamMb: 6144,
        recommendedRamMb: 8192,
      ),
      model(
        id: 'flux4',
        family: ModelFamily.image,
        tier: 'C',
        minRamMb: 8192,
        recommendedRamMb: 12288,
        downloadBytes: 5 * gb,
      ),
      model(
        id: 'flux9',
        family: ModelFamily.image,
        tier: 'D',
        minRamMb: 12288,
        recommendedRamMb: 16384,
        downloadBytes: 8 * gb,
      ),
      model(
        id: 'kokoro',
        family: ModelFamily.tts,
        tier: 'A',
        minRamMb: 2048,
        recommendedRamMb: 4096,
      ),
      model(
        id: 'ocr',
        family: ModelFamily.ocr,
        tier: 'A',
        minRamMb: 1024,
        recommendedRamMb: 2048,
      ),
    ];
    final recommended = recommendedModelsForDevice(
      models: models,
      device: d,
      freeStorageBytes: 64 * gb,
    );
    expect(recommended.map((item) => item.id), containsAll([
      'qwen4',
      'flux9',
      'kokoro',
      'ocr',
    ]));
    expect(recommended.map((item) => item.id), isNot(contains('phi')));
    expect(recommended.map((item) => item.id), isNot(contains('flux4')));
  });
}
