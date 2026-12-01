import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_model_runtime/src/local_server.dart';
import 'package:dsh_model_runtime/src/models.dart';
import 'package:dsh_model_runtime/src/runtime.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRuntime extends DshModelRuntime {
  final List<GenerationRequest> requests = [];
  Duration delay = Duration.zero;
  bool hang = false;

  @override
  Future<LoadResult> loadEngine(
    String modelId, {
    EngineOptions? options,
  }) async {
    return LoadResult(
      ok: true,
      modelId: modelId,
      errorCode: null,
      message: null,
    );
  }

  @override
  Future<List<ModelDescriptor>> catalog() async => const [];

  @override
  Future<void> cancelGeneration(String jobId) async {}

  @override
  Stream<GenerationEvent> generate(GenerationRequest request) {
    requests.add(request);
    final controller = StreamController<GenerationEvent>.broadcast();
    if (!hang) {
      Timer(delay, () {
        controller.add(
          GenerationEvent(
            jobId: request.jobId!,
            type: 'generation.delta',
            delta: 'hello',
          ),
        );
        controller.add(
          GenerationEvent(
            jobId: request.jobId!,
            type: 'generation.done',
            result: const {'tokens': 1},
          ),
        );
        controller.close();
      });
    }
    return controller.stream;
  }
}

Future<(HttpClientResponse, String)> _post(
  int port,
  Map<String, Object?> body,
) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(
      Uri.parse('http://127.0.0.1:$port/v1/chat/completions'),
    );
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(body));
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    return (response, text);
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('non-stream chat completes and returns usage', () async {
    final fake = _FakeRuntime();
    final server = LocalModelServer(fake, port: 18411);
    await server.start();
    try {
      final (response, body) = await _post(18411, {
        'model': 'lfm25-1.2b-instruct',
        'stream': false,
        'messages': [
          {'role': 'system', 'content': 'Be brief.'},
          {'role': 'user', 'content': 'Hi'},
        ],
      });
      expect(response.statusCode, HttpStatus.ok);
      final json = jsonDecode(body) as Map<String, dynamic>;
      expect(json['choices'][0]['message']['content'], 'hello');
      expect(json['usage']['completion_tokens'], 1);
      expect(json['usage']['prompt_tokens'], greaterThan(0));
      expect(fake.requests, hasLength(1));
      expect(fake.requests.single.messages, isNotNull);
      expect(fake.requests.single.messages!.first['role'], 'system');
      expect(fake.requests.single.prompt, 'Hi');
    } finally {
      await server.stop();
    }
  });

  test('streaming chat sends finish chunk and DONE', () async {
    final fake = _FakeRuntime();
    final server = LocalModelServer(fake, port: 18412);
    await server.start();
    try {
      final (response, body) = await _post(18412, {
        'model': 'lfm25-1.2b-instruct',
        'stream': true,
        'messages': [
          {'role': 'user', 'content': 'Hi'},
        ],
      });
      expect(response.statusCode, HttpStatus.ok);
      expect(body, contains('hello'));
      expect(body, contains('finish_reason'));
      expect(body, contains('usage'));
      expect(body, contains('[DONE]'));
    } finally {
      await server.stop();
    }
  });

  test('idle generation is cancelled and reported', () async {
    final fake = _FakeRuntime()..hang = true;
    final server = LocalModelServer(
      fake,
      port: 18413,
      idleTimeout: const Duration(milliseconds: 80),
    );
    await server.start();
    try {
      final (response, _) = await _post(18413, {
        'model': 'lfm25-1.2b-instruct',
        'stream': false,
        'messages': [
          {'role': 'user', 'content': 'Hi'},
        ],
      });
      expect(response.statusCode, HttpStatus.internalServerError);
    } finally {
      await server.stop();
    }
  });
}
