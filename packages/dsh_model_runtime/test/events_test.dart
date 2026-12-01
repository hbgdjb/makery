import 'package:dsh_model_runtime/dsh_model_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses download progress', () {
    final event = ModelRuntimeEvent.fromMap({
      'type': 'download.progress',
      'modelId': 'demo',
      'stage': 'downloading',
      'receivedBytes': 50,
      'totalBytes': 100,
      'speedBps': 10,
      'etaSeconds': 5,
      'currentFile': 'demo.gguf',
    });
    expect(event, isA<DownloadProgressEvent>());
    final progress = event as DownloadProgressEvent;
    expect(progress.modelId, 'demo');
    expect(progress.fraction, 0.5);
    expect(progress.stage, DownloadStage.downloading);
  });

  test('parses download state failure', () {
    final event = ModelRuntimeEvent.fromMap({
      'type': 'download.state',
      'modelId': 'demo',
      'stage': 'failed',
      'errorCode': 'SHA_MISMATCH',
      'errorMessage': 'bad hash',
    });
    expect(event, isA<DownloadStateEvent>());
    final state = event as DownloadStateEvent;
    expect(state.stage, DownloadStage.failed);
    expect(state.errorCode, 'SHA_MISMATCH');
  });

  test('parses engine and generation events', () {
    final engine = ModelRuntimeEvent.fromMap({
      'type': 'engine.state',
      'state': 'unavailable',
      'engine': 'none',
      'reason': 'engine_not_installed',
      'pid': 42,
    });
    expect(engine, isA<EngineStateEvent>());
    expect((engine as EngineStateEvent).pid, 42);

    final delta = ModelRuntimeEvent.fromMap({
      'type': 'generation.delta',
      'jobId': 'job-1',
      'kind': 'text',
      'delta': 'hello',
    });
    expect(delta, isA<GenerationDeltaEvent>());
    expect((delta as GenerationDeltaEvent).delta, 'hello');

    final done = ModelRuntimeEvent.fromMap({
      'type': 'generation.done',
      'jobId': 'job-1',
      'result': {'text': 'hello'},
    });
    expect(done, isA<GenerationDoneEvent>());
    expect((done as GenerationDoneEvent).result?['text'], 'hello');
  });

  test('parses error and unknown events', () {
    final error = ModelRuntimeEvent.fromMap({
      'type': 'error',
      'scope': 'download',
      'code': 'NETWORK',
      'message': 'offline',
      'retryable': true,
      'modelId': 'demo',
    });
    expect(error, isA<RuntimeErrorEvent>());
    expect((error as RuntimeErrorEvent).retryable, isTrue);

    final unknown = ModelRuntimeEvent.fromMap({'type': 'future.event'});
    expect(unknown, isA<UnknownRuntimeEvent>());
  });
}
