import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'runtime.dart';

/// Default port for the on-device OpenAI-compatible endpoint.
const int kLocalModelServerPort = 18321;

/// OpenAI-compatible HTTP endpoint backed by the on-device llama.cpp runtime.
///
/// The bundled DSH Host (Node) — or any local client — can point a model
/// provider at `http://127.0.0.1:<port>/v1`. Requests are serialized: the
/// native engine holds one model and one generation at a time.
///
/// This endpoint intentionally implements the narrow, text-only chat surface
/// used by the "本地纯聊天" agent preset. Tool calling is a separate phase;
/// requests carrying a non-empty `tools` array are answered as plain chat
/// until the local tool adapter lands.
class LocalModelServer {
  LocalModelServer(
    this.runtime, {
    this.port = kLocalModelServerPort,
    this.contextSize = 4096,
    this.maxOutputTokens = 1024,
    this.idleTimeout = const Duration(seconds: 180),
    this.maxBodyBytes = 4 * 1024 * 1024,
  });

  final DshModelRuntime runtime;
  final int port;

  /// Context capacity used when loading the model. The local chat preset stays
  /// deliberately small; the native engine also performs context shifting.
  final int contextSize;

  /// Hard ceiling for one reply. DSH may advertise a much larger model
  /// `maxTokens`; the phone should not run a 128k-token generation.
  final int maxOutputTokens;

  /// A generation that emits no event for this long is cancelled. Prompt
  /// processing on a phone can be slow, so this is an idle timeout rather than
  /// a total request deadline.
  final Duration idleTimeout;

  final int maxBodyBytes;

  HttpServer? _server;
  Future<void>? _binding;
  String? _loadedModelId;
  String? _runningJobId;
  Future<void> _tail = Future<void>.value();

  bool get isRunning => _server != null;
  Uri get baseUri => Uri.parse('http://127.0.0.1:$port/v1');

  Future<void> start() {
    final existing = _server;
    if (existing != null) return Future<void>.value();
    return _binding ??= HttpServer.bind(InternetAddress.loopbackIPv4, port)
        .then((server) {
          _server = server;
          server.listen(
            (request) {
              if (request.method == 'GET' &&
                  _isModelListPath(request.uri.path)) {
                // Catalog queries must stay responsive while a generation runs.
                unawaited(_handle(request));
                return;
              }
              // Serialize generation-bearing requests: one native engine.
              _tail = _tail.then((_) => _handle(request)).catchError((
                Object error,
                StackTrace stack,
              ) {
                stderr.writeln('local model server error: $error\n$stack');
              });
            },
            onError: (Object error) {
              stderr.writeln('local model server listen error: $error');
            },
          );
        });
  }

  Future<void> stop() async {
    final jobId = _runningJobId;
    _runningJobId = null;
    if (jobId != null) {
      unawaited(runtime.cancelGeneration(jobId));
    }
    final server = _server;
    _server = null;
    _binding = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      debugPrint('local-model-server: ${request.method} ${request.uri.path}');
      if (request.method == 'GET' && _isModelListPath(request.uri.path)) {
        await _handleModels(request);
        return;
      }
      if (request.method == 'POST' && _isChatPath(request.uri.path)) {
        await _handleChat(request);
        return;
      }
      request.response.statusCode = HttpStatus.notFound;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'error': {
            'message': 'unknown endpoint ${request.uri.path}',
            'type': 'not_found',
          },
        }),
      );
      await request.response.close();
    } on _PayloadTooLarge {
      await _writeError(
        request,
        HttpStatus.requestEntityTooLarge,
        'payload too large',
      );
    } on ArgumentError catch (error) {
      await _writeError(
        request,
        HttpStatus.badRequest,
        error.message?.toString() ?? 'bad request',
      );
    } catch (error) {
      await _writeError(
        request,
        HttpStatus.internalServerError,
        error.toString(),
      );
    }
  }

  Future<void> _writeError(
    HttpRequest request,
    int status,
    String message,
  ) async {
    try {
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'error': {'message': message, 'type': 'invalid_request'},
        }),
      );
      await request.response.close();
    } catch (_) {
      // Client already gone or headers already committed.
      try {
        await request.response.close();
      } catch (_) {
        // Ignore a second close failure.
      }
    }
  }

  bool _isModelListPath(String path) =>
      path == '/v1/models' || path == '/models';

  bool _isChatPath(String path) =>
      path == '/v1/chat/completions' || path == '/chat/completions';

  Future<void> _handleModels(HttpRequest request) async {
    final models = await runtime.catalog();
    final data = <Map<String, Object?>>[
      for (final model in models)
        if (model.engine == 'llama.cpp' && _isReady(model))
          {
            'id': model.id,
            'object': 'model',
            'owned_by': 'dsh-local',
            'created': 0,
          },
    ];
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({'object': 'list', 'data': data}));
    await request.response.close();
  }

  bool _isReady(ModelDescriptor model) =>
      model.installState == ModelInstallState.ready ||
      model.installState == ModelInstallState.updateAvailable;

  Future<void> _handleChat(HttpRequest request) async {
    final bodyBytes = await _readBody(request);
    final payload = jsonDecode(utf8.decode(bodyBytes));
    final map = payload is Map<String, dynamic>
        ? payload
        : Map<String, dynamic>.from(payload as Map);
    final modelId = (map['model'] as String?)?.trim();
    if (modelId == null || modelId.isEmpty) {
      throw ArgumentError('model is required');
    }
    final messages = _toWireMessages(map['messages']);
    if (messages.isEmpty || messages.last['role'] != 'user') {
      throw ArgumentError('messages must end with a user turn');
    }

    final stream = map['stream'] == true;
    final maxTokens = _intOption(
      map['max_tokens'] ?? map['maxTokens'],
      512,
    ).clamp(1, maxOutputTokens);
    final temperature = _doubleOption(
      map['temperature'],
      0.7,
    ).clamp(0.0, 2.0).toDouble();
    final topK = _intOption(map['top_k'] ?? map['topK'], 40).clamp(1, 200);
    final topP = _doubleOption(
      map['top_p'] ?? map['topP'],
      0.95,
    ).clamp(0.0, 1.0).toDouble();

    // The local chat preset mounts no tools. If a client still sends tool
    // schemas, do not pretend to execute them: the model receives plain chat
    // text until the tool-calling adapter is implemented.
    final response = request.response;
    if (stream) {
      response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      response.headers.set('cache-control', 'no-cache');
    } else {
      response.headers.contentType = ContentType.json;
    }

    if (_loadedModelId != modelId) {
      final load = await runtime.loadEngine(
        modelId,
        options: EngineOptions(contextSize: contextSize, threads: 4),
      );
      if (!load.ok) {
        final message = load.message ?? load.errorCode ?? '加载失败';
        throw StateError('loadEngine($modelId): $message');
      }
      _loadedModelId = modelId;
    }

    final fitted = _fitMessages(messages, contextSize - maxTokens - 64);
    final promptTokens = _estimateTokens(fitted);
    final jobId = 'job-${DateTime.now().microsecondsSinceEpoch}';
    final request0 = GenerationRequest(
      jobId: jobId,
      modelId: modelId,
      prompt: fitted.last['content']!,
      messages: fitted,
      maxTokens: maxTokens,
      temperature: temperature,
      topK: topK,
      topP: topP,
    );

    var failure = false;
    var failureMessage = '';
    var completionTokens = 0;
    var completed = false;
    var wroteAny = false;
    final text = StringBuffer();
    _runningJobId = jobId;

    try {
      final events = runtime.generate(request0).timeout(idleTimeout);
      await for (final event in events) {
        if (event.jobId != jobId) continue;
        if (event.type == 'generation.delta') {
          final delta = event.delta ?? '';
          if (delta.isEmpty) continue;
          wroteAny = true;
          if (stream) {
            _writeSse(response, {
              'id': jobId,
              'object': 'chat.completion.chunk',
              'created': _created(),
              'model': modelId,
              'choices': [
                {
                  'index': 0,
                  'delta': {'content': delta},
                  'finish_reason': null,
                },
              ],
            });
            await response.flush();
          } else {
            text.write(delta);
          }
        } else if (event.type == 'generation.done') {
          final result = event.result;
          final rawTokens = result?['tokens'];
          if (rawTokens is num) completionTokens = rawTokens.toInt();
          if (event.errorCode != null) {
            failure = true;
            failureMessage = event.errorMessage ?? event.errorCode!;
          }
          completed = true;
          break;
        }
      }
    } on TimeoutException {
      failure = true;
      failureMessage = '本地生成在 ${idleTimeout.inSeconds}s 内没有输出，已取消';
    } catch (error) {
      failure = true;
      failureMessage = error.toString();
    } finally {
      _runningJobId = null;
      if (!completed) {
        unawaited(runtime.cancelGeneration(jobId));
      }
    }

    if (stream) {
      if (failure && !wroteAny) {
        throw StateError(failureMessage);
      }
      _writeSse(response, {
        'id': jobId,
        'object': 'chat.completion.chunk',
        'created': _created(),
        'model': modelId,
        'choices': [
          {
            'index': 0,
            'delta': <String, String>{},
            'finish_reason': failure ? 'error' : 'stop',
          },
        ],
      });
      _writeSse(response, {
        'id': jobId,
        'object': 'chat.completion.chunk',
        'created': _created(),
        'model': modelId,
        'choices': <Object>[],
        'usage': {
          'prompt_tokens': promptTokens,
          'completion_tokens': completionTokens,
          'total_tokens': promptTokens + completionTokens,
        },
      });
      response.write('data: [DONE]\n\n');
      await response.close();
      return;
    }

    if (failure) {
      throw StateError(failureMessage);
    }
    final usage = {
      'prompt_tokens': promptTokens,
      'completion_tokens': completionTokens,
      'total_tokens': promptTokens + completionTokens,
    };
    response.statusCode = HttpStatus.ok;
    response.write(
      jsonEncode({
        'id': jobId,
        'object': 'chat.completion',
        'created': _created(),
        'model': modelId,
        'choices': [
          {
            'index': 0,
            'message': {'role': 'assistant', 'content': text.toString()},
            'finish_reason': 'stop',
          },
        ],
        'usage': usage,
      }),
    );
    await response.close();
  }

  int _created() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  Future<List<int>> _readBody(HttpRequest request) async {
    final bytes = <int>[];
    await for (final chunk in request) {
      if (bytes.length + chunk.length > maxBodyBytes) {
        throw _PayloadTooLarge();
      }
      bytes.addAll(chunk);
    }
    return bytes;
  }

  /// Keeps the fixed system messages and the newest user/assistant turns that
  /// fit the prompt budget. The latest user turn is always retained; callers
  /// already verified it exists.
  List<Map<String, String>> _fitMessages(
    List<Map<String, String>> messages,
    int budget,
  ) {
    if (budget <= 0) throw ArgumentError('context budget exhausted');
    final system = [
      for (final message in messages)
        if (message['role'] == 'system') message,
    ];
    final conversation = [
      for (final message in messages)
        if (message['role'] != 'system') message,
    ];
    final out = <Map<String, String>>[...system];
    var tokens = _estimateTokens(system);
    if (tokens > budget) {
      throw ArgumentError('system prompt exceeds the local context budget');
    }
    for (var index = conversation.length - 1; index >= 0; index--) {
      final message = conversation[index];
      final cost = _estimateMessageTokens(message);
      if (tokens + cost > budget) {
        if (out.length > system.length) break;
        // The newest turn alone does not fit. Reject instead of letting the
        // native engine silently cut the end of the user's message.
        throw ArgumentError(
          'latest user message exceeds the local context budget',
        );
      }
      out.insert(system.length, message);
      tokens += cost;
    }
    if (out.isEmpty || out.last['role'] != 'user') {
      throw ArgumentError('messages must end with a user turn');
    }
    return out;
  }

  int _estimateTokens(List<Map<String, String>> messages) {
    var total = 0;
    for (final message in messages) {
      total += _estimateMessageTokens(message);
    }
    return total;
  }

  int _estimateMessageTokens(Map<String, String> message) {
    final content = message['content'] ?? '';
    var ascii = 0;
    var nonAscii = 0;
    for (final rune in content.runes) {
      if (rune < 128) {
        ascii++;
      } else {
        nonAscii++;
      }
    }
    // Conservative: 4 ASCII chars ≈ 1 token; CJK ≈ 1 token per character.
    return (ascii / 4).ceil() + nonAscii + 4;
  }

  void _writeSse(HttpResponse response, Map<String, Object?> chunk) {
    response.write('data: ${jsonEncode(chunk)}\n\n');
  }

  List<Map<String, String>> _toWireMessages(Object? raw) {
    if (raw is! List) return const [];
    final out = <Map<String, String>>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final role = '${item['role'] ?? ''}'.trim().toLowerCase();
      if (role.isEmpty) continue;
      final content = item['content'];
      final text = content is String
          ? content
          : content is List
          ? [
              for (final part in content)
                if (part is Map && part['text'] is String)
                  part['text'] as String,
            ].join()
          : '';
      out.add({'role': role, 'content': text});
    }
    return out;
  }

  int _intOption(Object? value, int fallback) => switch (value) {
    num n => n.toInt(),
    String s => int.tryParse(s) ?? fallback,
    _ => fallback,
  };

  double _doubleOption(Object? value, double fallback) => switch (value) {
    num n => n.toDouble(),
    String s => double.tryParse(s) ?? fallback,
    _ => fallback,
  };
}

class _PayloadTooLarge implements Exception {
  const _PayloadTooLarge();
}
