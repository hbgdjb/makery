import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_mobile/core/special_edition.dart';

void main() {
  test('disabled special edition parses to the disabled singleton', () {
    final info = SpecialEditionInfo.fromMap(const {'enabled': false});
    expect(info.enabled, isFalse);
    expect(info.models, isEmpty);
  });

  test('parses the fixed provider, labels and key state', () {
    final info = SpecialEditionInfo.fromMap(const {
      'enabled': true,
      'provider': 'open-design',
      'name': 'Open Design',
      'baseURL': 'https://amr-link.open-design.ai/v1',
      'api': 'openai-completions',
      'appLabel': 'DSH Mobile 特别版',
      'defaultModel': 'deepseek-v4.1-flash',
      'keyConfigured': true,
      'models': [
        {'id': 'deepseek-v4.1-flash', 'label': 'DeepSeek V4.1 Flash'},
        {'id': 'glm-5.3-flash', 'label': 'GLM 5.3 Flash'},
      ],
    });
    expect(info.enabled, isTrue);
    expect(info.provider, 'open-design');
    expect(info.name, 'Open Design');
    expect(info.baseURL, 'https://amr-link.open-design.ai/v1');
    expect(info.api, 'openai-completions');
    expect(info.appLabel, 'DSH Mobile 特别版');
    expect(info.defaultModel, 'deepseek-v4.1-flash');
    expect(info.keyConfigured, isTrue);
    expect(info.modelIds, ['deepseek-v4.1-flash', 'glm-5.3-flash']);
    expect(info.models.first.label, 'DeepSeek V4.1 Flash');
  });

  test('falls back to the first model and labels missing labels with ids', () {
    final info = SpecialEditionInfo.fromMap(const {
      'enabled': true,
      'models': [
        {'id': 'glm-5.3-flash'},
        {'id': 'nimo-v2.6-flash', 'label': ''},
      ],
    });
    expect(info.defaultModel, 'glm-5.3-flash');
    expect(info.models[0].label, 'glm-5.3-flash');
    expect(info.models[1].label, 'nimo-v2.6-flash');
    expect(info.keyConfigured, isFalse);
  });

  test('parses multiple providers and attaches provider metadata', () {
    final info = SpecialEditionInfo.fromMap(const {
      'enabled': true,
      'appLabel': 'DSH Mobile 特别版',
      'defaultModel': 'deepseek-v4.1-flash',
      'providers': [
        {
          'id': 'open-design',
          'name': 'Open Design',
          'baseURL': 'https://amr-link.open-design.ai/v1',
          'api': 'openai-completions',
          'keyConfigured': true,
          'models': [
            {'id': 'deepseek-v4.1-flash', 'label': 'DeepSeek V4.1 Flash'},
          ],
        },
        {
          'id': 'agnes',
          'name': 'Agnes',
          'baseURL': 'https://agnes.example.com/v1',
          'api': 'openai-completions',
          'keyConfigured': false,
          'models': [
            {'id': 'agnes-3.0-flash', 'label': 'Agnes 3.0 Flash'},
          ],
        },
      ],
    });
    expect(info.enabled, isTrue);
    expect(info.providers, hasLength(2));
    expect(info.models, hasLength(2));
    expect(info.modelIds, ['deepseek-v4.1-flash', 'agnes-3.0-flash']);
    final agnes = info.modelById('agnes-3.0-flash');
    expect(agnes, isNotNull);
    expect(agnes!.providerId, 'agnes');
    expect(agnes.providerName, 'Agnes');
    expect(agnes.baseURL, 'https://agnes.example.com/v1');
    expect(info.providerForModel('agnes-3.0-flash')?.name, 'Agnes');
    expect(info.providerForModel('agnes-3.0-flash')?.keyConfigured, isFalse);
    expect(info.keyConfigured, isFalse);
  });
}
