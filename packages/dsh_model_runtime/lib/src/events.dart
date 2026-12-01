import 'models.dart';

/// Typed wrapper around the global `dsh_model_runtime/events` channel.
///
/// Every event carries either `modelId` or `jobId` so consumers never parse
/// ordering to decide which task an event belongs to.
sealed class ModelRuntimeEvent {
  const ModelRuntimeEvent(this.type);

  final String type;

  static ModelRuntimeEvent fromMap(Map<dynamic, dynamic> map) {
    final source = asMap(map);
    final type = asString(source['type']) ?? 'unknown';
    return switch (type) {
      'download.progress' => DownloadProgressEvent.fromMap(source),
      'download.state' => DownloadStateEvent.fromMap(source),
      'engine.state' => EngineStateEvent.fromMap(source),
      'generation.delta' => GenerationDeltaEvent.fromMap(source),
      'generation.done' => GenerationDoneEvent.fromMap(source),
      'error' => RuntimeErrorEvent.fromMap(source),
      _ => UnknownRuntimeEvent(type, source),
    };
  }
}

class DownloadProgressEvent extends ModelRuntimeEvent {
  const DownloadProgressEvent({
    required this.modelId,
    required this.stage,
    required this.receivedBytes,
    required this.totalBytes,
    required this.speedBps,
    required this.etaSeconds,
    this.currentFile,
    this.source,
  }) : super('download.progress');

  final String modelId;
  final DownloadStage stage;
  final int receivedBytes;
  final int totalBytes;
  final int speedBps;
  final int etaSeconds;
  final String? currentFile;
  final String? source;

  double get fraction {
    if (totalBytes <= 0) return 0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  factory DownloadProgressEvent.fromMap(Map<dynamic, dynamic> map) {
    return DownloadProgressEvent(
      modelId: asString(map['modelId']) ?? '',
      stage: DownloadStage.fromString(asString(map['stage'])),
      receivedBytes: asInt(map['receivedBytes']),
      totalBytes: asInt(map['totalBytes']),
      speedBps: asInt(map['speedBps']),
      etaSeconds: asInt(map['etaSeconds']),
      currentFile: asString(map['currentFile']),
      source: asString(map['source']),
    );
  }
}

class DownloadStateEvent extends ModelRuntimeEvent {
  const DownloadStateEvent({
    required this.modelId,
    required this.stage,
    required this.receivedBytes,
    required this.totalBytes,
    this.errorCode,
    this.errorMessage,
  }) : super('download.state');

  final String modelId;
  final DownloadStage stage;
  final int receivedBytes;
  final int totalBytes;
  final String? errorCode;
  final String? errorMessage;

  factory DownloadStateEvent.fromMap(Map<dynamic, dynamic> map) {
    return DownloadStateEvent(
      modelId: asString(map['modelId']) ?? '',
      stage: DownloadStage.fromString(asString(map['stage'])),
      receivedBytes: asInt(map['receivedBytes']),
      totalBytes: asInt(map['totalBytes']),
      errorCode: asString(map['errorCode']),
      errorMessage: asString(map['errorMessage']),
    );
  }
}

class EngineStateEvent extends ModelRuntimeEvent {
  const EngineStateEvent({
    required this.modelId,
    required this.state,
    required this.engine,
    this.reason,
    this.pid,
  }) : super('engine.state');

  final String? modelId;
  final String state;
  final String engine;
  final String? reason;
  final int? pid;

  factory EngineStateEvent.fromMap(Map<dynamic, dynamic> map) {
    return EngineStateEvent(
      modelId: asString(map['modelId']),
      state: asString(map['state']) ?? 'unavailable',
      engine: asString(map['engine']) ?? 'none',
      reason: asString(map['reason']),
      pid: map['pid'] is num ? (map['pid'] as num).toInt() : null,
    );
  }
}

class GenerationDeltaEvent extends ModelRuntimeEvent {
  const GenerationDeltaEvent({
    required this.jobId,
    required this.kind,
    this.delta,
    this.progress,
  }) : super('generation.delta');

  final String jobId;
  final String kind;
  final String? delta;
  final double? progress;

  factory GenerationDeltaEvent.fromMap(Map<dynamic, dynamic> map) {
    final progress = map['progress'];
    return GenerationDeltaEvent(
      jobId: asString(map['jobId']) ?? '',
      kind: asString(map['kind']) ?? 'text',
      delta: asString(map['delta']),
      progress: progress is num ? progress.toDouble() : null,
    );
  }
}

class GenerationDoneEvent extends ModelRuntimeEvent {
  const GenerationDoneEvent({
    required this.jobId,
    this.result,
    this.errorCode,
    this.errorMessage,
  }) : super('generation.done');

  final String jobId;
  final Map<String, dynamic>? result;
  final String? errorCode;
  final String? errorMessage;

  factory GenerationDoneEvent.fromMap(Map<dynamic, dynamic> map) {
    return GenerationDoneEvent(
      jobId: asString(map['jobId']) ?? '',
      result: map['result'] is Map ? asMap(map['result']) : null,
      errorCode: asString(map['code']),
      errorMessage: asString(map['message']),
    );
  }
}

class RuntimeErrorEvent extends ModelRuntimeEvent {
  const RuntimeErrorEvent({
    required this.scope,
    required this.code,
    required this.message,
    required this.retryable,
    this.modelId,
    this.jobId,
  }) : super('error');

  final String scope;
  final String code;
  final String message;
  final bool retryable;
  final String? modelId;
  final String? jobId;

  factory RuntimeErrorEvent.fromMap(Map<dynamic, dynamic> map) {
    return RuntimeErrorEvent(
      scope: asString(map['scope']) ?? 'unknown',
      code: asString(map['code']) ?? 'INTERNAL',
      message: asString(map['message']) ?? 'unknown error',
      retryable: asBool(map['retryable']),
      modelId: asString(map['modelId']),
      jobId: asString(map['jobId']),
    );
  }
}

class UnknownRuntimeEvent extends ModelRuntimeEvent {
  const UnknownRuntimeEvent(super.type, this.payload);

  final Map<String, dynamic> payload;
}
