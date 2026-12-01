import 'dart:async';

import 'package:flutter/services.dart';

import 'events.dart';
import 'models.dart';

/// Dart facade for the DSH local model runtime.
///
/// The plugin is headless: all UI lives in the host Flutter app. Native code
/// owns catalog parsing, downloads, storage, verification and the inference
/// process; this class only marshals commands and typed events.
class DshModelRuntime {
  DshModelRuntime({MethodChannel? methodChannel, EventChannel? eventChannel})
    : _methodChannel =
          methodChannel ?? const MethodChannel('dsh_model_runtime'),
      _eventChannel =
          eventChannel ?? const EventChannel('dsh_model_runtime/events');

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;

  Stream<ModelRuntimeEvent>? _events;
  final Map<String, StreamController<GenerationEvent>> _generationJobs = {};
  StreamSubscription<ModelRuntimeEvent>? _generationSubscription;

  /// Global native event stream. Subscribe once and fan out in the UI.
  Stream<ModelRuntimeEvent> get events => _events ??= _eventChannel
      .receiveBroadcastStream()
      .map((event) => ModelRuntimeEvent.fromMap(asMap(event)))
      .asBroadcastStream();

  Future<DeviceProfile> probeDevice() async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'probeDevice',
    );
    return DeviceProfile.fromMap(map ?? const {});
  }

  Future<List<ModelDescriptor>> catalog() async {
    final list = await _methodChannel.invokeMethod<List<dynamic>>('catalog');
    return (list ?? const [])
        .map((item) => ModelDescriptor.fromMap(asMap(item)))
        .toList();
  }

  /// Parses GGUF header/metadata from a local file path (read on the native
  /// side; intended for model details / compatibility checks after download).
  Future<Map<String, dynamic>> parseGgufMetadata(String path) async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'parseGgufMetadata',
      {'path': path},
    );
    return Map<String, dynamic>.from(map ?? const {});
  }

  Future<StorageInfo> storageInfo() async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'storageInfo',
    );
    return StorageInfo.fromMap(map ?? const {});
  }

  Future<DownloadSnapshot> downloadState(String modelId) async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'downloadState',
      {'modelId': modelId},
    );
    return DownloadSnapshot.fromMap(map ?? const {});
  }

  Future<void> startDownload(String modelId) {
    return _methodChannel.invokeMethod<void>('startDownload', {
      'modelId': modelId,
    });
  }

  Future<void> pause(String modelId) {
    return _methodChannel.invokeMethod<void>('pause', {'modelId': modelId});
  }

  Future<void> resume(String modelId) {
    return _methodChannel.invokeMethod<void>('resume', {'modelId': modelId});
  }

  Future<void> cancel(String modelId) {
    return _methodChannel.invokeMethod<void>('cancel', {'modelId': modelId});
  }

  Future<void> delete(String modelId) {
    return _methodChannel.invokeMethod<void>('delete', {'modelId': modelId});
  }

  Future<VerifyResult> verify(String modelId) async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'verify',
      {'modelId': modelId},
    );
    return VerifyResult.fromMap(map ?? const {});
  }

  Future<LicenseStatus> licenseStatus(String modelId) async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'licenseStatus',
      {'modelId': modelId},
    );
    return LicenseStatus.fromMap(map ?? const {});
  }

  Future<void> acceptLicense(String modelId, String licenseVersion) {
    return _methodChannel.invokeMethod<void>('acceptLicense', {
      'modelId': modelId,
      'licenseVersion': licenseVersion,
    });
  }

  Future<void> setAllowNonCommercial(bool value) {
    return _methodChannel.invokeMethod<void>('setAllowNonCommercial', {
      'value': value,
    });
  }

  Future<bool> allowNonCommercial() async {
    final value = await _methodChannel.invokeMethod<bool>('allowNonCommercial');
    return value ?? false;
  }

  Future<EngineStatus> engineStatus() async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'engineStatus',
    );
    return EngineStatus.fromMap(map ?? const {});
  }

  Future<LoadResult> loadEngine(
    String modelId, {
    EngineOptions? options,
  }) async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'loadEngine',
      {
        'modelId': modelId,
        'options': (options ?? const EngineOptions()).toMap(),
      },
    );
    return LoadResult.fromMap(map ?? const {});
  }

  Future<void> unloadEngine() {
    return _methodChannel.invokeMethod<void>('unloadEngine');
  }

  /// Starts generation and returns a stream scoped to exactly one job id.
  ///
  /// Events are routed by `jobId`, so a request that finishes (or fails) closes
  /// its own stream instead of waiting forever on the shared native event
  /// channel. The job id is generated locally when [request.jobId] is null.
  Stream<GenerationEvent> generate(GenerationRequest request) {
    final jobId =
        request.jobId ?? 'job-${DateTime.now().microsecondsSinceEpoch}';
    final controller = StreamController<GenerationEvent>.broadcast();
    _generationJobs[jobId] = controller;
    _ensureGenerationFeed();

    final scoped = GenerationRequest(
      jobId: jobId,
      modelId: request.modelId,
      prompt: request.prompt,
      messages: request.messages,
      kind: request.kind,
      maxTokens: request.maxTokens,
      temperature: request.temperature,
      topK: request.topK,
      topP: request.topP,
      systemPrompt: request.systemPrompt,
      imageWidth: request.imageWidth,
      imageHeight: request.imageHeight,
      steps: request.steps,
    );

    unawaited(_startGeneration(jobId, scoped));
    return controller.stream;
  }

  Future<void> _startGeneration(String jobId, GenerationRequest request) async {
    try {
      await _methodChannel.invokeMethod<String>('generate', request.toMap());
    } catch (error, stack) {
      _finishJob(jobId, error: error, stack: stack);
    }
  }

  void _ensureGenerationFeed() {
    _generationSubscription ??= events.listen(
      (event) {
        if (event is GenerationDeltaEvent) {
          _generationJobs[event.jobId]?.add(
            GenerationEvent(
              jobId: event.jobId,
              type: event.type,
              kind: event.kind,
              delta: event.delta,
              progress: event.progress,
            ),
          );
        } else if (event is GenerationDoneEvent) {
          _finishJob(
            event.jobId,
            event: GenerationEvent(
              jobId: event.jobId,
              type: event.type,
              result: event.result,
              errorCode: event.errorCode,
              errorMessage: event.errorMessage,
            ),
          );
        } else if (event is RuntimeErrorEvent && event.jobId != null) {
          // A native error event ends the job; surface it as a terminal event
          // so consumers never wait for a done event that will not arrive.
          _finishJob(
            event.jobId!,
            event: GenerationEvent(
              jobId: event.jobId!,
              type: 'generation.done',
              errorCode: event.code,
              errorMessage: event.message,
            ),
          );
        }
      },
      onError: (Object error, StackTrace stack) {
        for (final controller in _generationJobs.values) {
          controller.addError(error, stack);
          unawaited(controller.close());
        }
        _generationJobs.clear();
      },
      cancelOnError: false,
    );
  }

  void _finishJob(
    String jobId, {
    GenerationEvent? event,
    Object? error,
    StackTrace? stack,
  }) {
    final controller = _generationJobs.remove(jobId);
    if (controller == null) return;
    if (event != null) controller.add(event);
    if (error != null) controller.addError(error, stack);
    unawaited(controller.close());
  }

  Future<void> cancelGeneration(String jobId) {
    return _methodChannel.invokeMethod<void>('cancelGeneration', {
      'jobId': jobId,
    });
  }

  Future<void> openUrl(String url) {
    return _methodChannel.invokeMethod<void>('openUrl', {'url': url});
  }

  Future<void> dispose() async {
    await _generationSubscription?.cancel();
    _generationSubscription = null;
    for (final controller in _generationJobs.values) {
      await controller.close();
    }
    _generationJobs.clear();
  }
}
