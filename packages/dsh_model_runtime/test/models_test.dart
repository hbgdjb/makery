import 'package:dsh_model_runtime/dsh_model_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ModelDescriptor', () {
    test('parses catalog fields and derives total size', () {
      final model = ModelDescriptor.fromMap({
        'id': 'demo',
        'name': 'Demo',
        'family': 'llm',
        'engine': 'llama.cpp',
        'format': 'gguf',
        'quantization': 'Q4_0',
        'tier': 'A',
        'description': 'demo',
        'version': '1.0.0',
        'minRamMb': 512,
        'recommendedRamMb': 1024,
        'license': {
          'name': 'Apache-2.0',
          'url': 'https://example.invalid',
          'commercialUse': true,
          'version': '1',
        },
        'files': [
          {
            'name': 'demo.gguf',
            'size': 1024,
            'sha256': 'a' * 64,
            'url': 'https://example.invalid/demo.gguf',
            'mirrors': ['https://mirror.invalid/demo.gguf'],
          },
        ],
        'installState': 'notInstalled',
        'unverified': false,
        'downloadable': true,
      });
      expect(model.family, ModelFamily.llm);
      expect(model.totalBytes, 1024);
      expect(model.license.commercialUse, isTrue);
      expect(model.files.single.sources, hasLength(2));
      expect(model.installState, ModelInstallState.notInstalled);
      expect(model.verified, isFalse);
    });

    test('uses fallbacks for missing fields', () {
      final model = ModelDescriptor.fromMap({'id': 'x'});
      expect(model.name, 'x');
      expect(model.family, ModelFamily.other);
      expect(model.license.commercialUse, isFalse);
      expect(model.totalBytes, 0);
      expect(model.downloadable, isFalse);
      expect(model.disabled, isFalse);
    });

    test('parses disabled entries', () {
      final model = ModelDescriptor.fromMap({
        'id': 'x',
        'disabled': true,
        'disabledReason': 'missing encoder',
        'pendingReason': 'missing encoder',
      });
      expect(model.disabled, isTrue);
      expect(model.disabledReason, 'missing encoder');
    });

    test('parses shared files and byte breakdown', () {
      final model = ModelDescriptor.fromMap({
        'id': 'img',
        'files': [
          {'name': 'body.gguf', 'size': 100},
        ],
        'sharedFiles': [
          {
            'id': 'enc',
            'name': 'Encoder',
            'fileName': 'enc.gguf',
            'size': 50,
            'sha256': 'a' * 64,
          },
        ],
        'ownBytes': 100,
        'sharedBytes': 50,
        'totalBytes': 150,
      });
      expect(model.sharedFiles.single.id, 'enc');
      expect(model.ownBytes, 100);
      expect(model.sharedBytes, 50);
      expect(model.totalBytes, 150);
    });
  });

  group('DeviceProfile', () {
    test('parses probe map', () {
      final device = DeviceProfile.fromMap({
        'abi': 'arm64-v8a',
        'supportedAbis': ['arm64-v8a', 'armeabi-v7a'],
        'totalRamMb': 12288,
        'availRamMb': 5300,
        'freeStorageBytes': 42000000000,
        'totalStorageBytes': 128000000000,
        'cpuCores': 8,
        'vulkan': true,
        'opencl': false,
        'recommendedQuant': 'Q4_K_M',
        'deviceTier': 'D',
        'deviceTierLabel': '旗舰',
        'androidSdk': 36,
        'model': 'Test Phone',
      });
      expect(device.abi, 'arm64-v8a');
      expect(device.vulkan, isTrue);
      expect(device.deviceTier, 'D');
      expect(device.cpuCores, 8);
    });
  });

  test('formats byte and speed values', () {
    expect(formatBytes(0), '0 B');
    expect(formatBytes(1024), '1.00 KB');
    expect(formatBytes(5 * 1024 * 1024), '5.00 MB');
    expect(formatSpeed(0), '-');
    expect(formatSpeed(1024 * 1024), '1.00 MB/s');
    expect(formatEta(90), '1 分 30 秒');
  });
}
