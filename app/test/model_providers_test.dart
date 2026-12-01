import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_mobile/core/models/model_providers.dart';

void main() {
  test('catalog contains the documented presets', () {
    expect(modelProviderPresets, hasLength(52));
  });

  test('ids are unique and every legacy id is preserved', () {
    final ids = modelProviderPresets.map((preset) => preset.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
    for (final legacy in [
      'open-design',
      'deepseek',
      'openai',
      'anthropic',
      'gemini',
      'openrouter',
      'siliconflow',
      'moonshot',
      'zhipu',
      'dashscope',
      'volcengine',
      '302ai',
      'aihubmix',
      'ollama',
      'custom',
    ]) {
      expect(ids, contains(legacy), reason: legacy);
    }
  });

  test('protocols and endpoints are valid', () {
    for (final preset in modelProviderPresets) {
      expect(
        preset.api,
        anyOf(openAiCompletionsApi, anthropicMessagesApi),
        reason: preset.id,
      );
      expect(preset.name.trim(), isNotEmpty, reason: preset.id);
      expect(preset.description.trim(), isNotEmpty, reason: preset.id);
      expect(preset.keyHint.trim(), isNotEmpty, reason: preset.id);
      if (preset.id == 'custom') {
        expect(preset.baseUrl, isEmpty);
        continue;
      }
      final uri = Uri.tryParse(preset.baseUrl);
      expect(uri, isNotNull, reason: preset.id);
      expect(uri!.scheme, anyOf('http', 'https'), reason: preset.id);
      expect(uri.host, isNotEmpty, reason: preset.id);
      expect(uri.hasQuery, isFalse, reason: preset.id);
    }
  });

  test('endpoints are unique outside the custom entry', () {
    final urls = modelProviderPresets
        .where((preset) => preset.id != 'custom')
        .map((preset) => preset.baseUrl)
        .toList();
    expect(urls.toSet(), hasLength(urls.length));
  });

  test('every group is populated and the default is open-design', () {
    for (final group in ModelProviderGroup.values) {
      expect(
        modelProviderPresets.where((preset) => preset.group == group),
        isNotEmpty,
        reason: group.name,
      );
    }
    expect(defaultModelProviderPreset.id, 'open-design');
  });

  test('TeleAI preset targets the unified OpenAI-compatible gateway', () {
    final preset = modelProviderPresets.firstWhere(
      (item) => item.id == 'teleai',
    );
    expect(preset.baseUrl, 'https://api-maas.teleai.com.cn/v1');
    expect(preset.api, openAiCompletionsApi);
    expect(preset.group, ModelProviderGroup.domestic);
    expect(preset.vision, isFalse);
    expect(
      preset.models,
      containsAll(['Xing4.1-Preview', 'TeleChat3-438B-A24B']),
    );
  });
}
