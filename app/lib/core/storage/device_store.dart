import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models.dart';

class DeviceStore {
  DeviceStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'dsh_mobile_device_v1';
  static const _localKey = 'dsh_mobile_local_device_v1';
  final FlutterSecureStorage _storage;

  Future<SavedDevice?> load({bool local = false}) async {
    final raw = await _storage.read(key: local ? _localKey : _key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return SavedDevice.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(SavedDevice device, {bool local = false}) async {
    await _storage.write(
      key: local ? _localKey : _key,
      value: jsonEncode(device.toJson()),
    );
  }

  Future<void> clear({bool local = false}) async {
    await _storage.delete(key: local ? _localKey : _key);
  }
}
