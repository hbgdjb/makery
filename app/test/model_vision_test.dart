import 'package:flutter_test/flutter_test.dart';
import 'package:dsh_mobile/features/models/model_vision.dart';

void main() {
  test('vision defaults on for legacy configs', () {
    expect(visionEnabledFromConfig({}), isTrue);
    expect(visionEnabledFromConfig({'model': 'glm-5.3-flash'}), isTrue);
  });

  test('explicit vision wins', () {
    expect(visionEnabledFromConfig({'vision': true}), isTrue);
    expect(visionEnabledFromConfig({'vision': false}), isFalse);
  });

  test('legacy input list is authoritative', () {
    expect(
      visionEnabledFromConfig({
        'input': ['text', 'image'],
      }),
      isTrue,
    );
    expect(visionEnabledFromConfig({'input': ['text']}), isFalse);
  });
}
