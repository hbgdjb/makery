/// Whether a saved model configuration should declare image input.
///
/// `vision` wins when present. Otherwise the legacy `input` array decides,
/// and a configuration that predates both defaults to enabled: DSH only sends
/// image blocks when an image is actually attached, and a text-only route can
/// opt out explicitly.
bool visionEnabledFromConfig(Map<String, dynamic> config) {
  final value = config['vision'];
  if (value is bool) return value;
  final inputs = config['input'];
  if (inputs is List && inputs.isNotEmpty) {
    return inputs.contains('image');
  }
  return true;
}
