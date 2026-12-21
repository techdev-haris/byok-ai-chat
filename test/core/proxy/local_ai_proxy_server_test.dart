import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:byok_ai_chat/core/database/app_database.dart';
import 'package:byok_ai_chat/core/models/models.dart';
import 'package:byok_ai_chat/core/proxy/proxy.dart';
import 'package:byok_ai_chat/core/storage/secure_key_repository.dart';
import 'package:byok_ai_chat/features/providers/data/provider_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

class _InMemorySecureKeyRepository implements SecureKeyRepository {
  final Map<String, String> _keys = <String, String>{};

  @override
  String buildKeyRef(String providerId) => 'key_ref_$providerId';

  @override
  Future<void> saveApiKey({
    required String keyRef,
    required String apiKey,
  }) async {
    _keys[keyRef] = apiKey;
  }

  @override
  Future<String?> readApiKey(String keyRef) async => _keys[keyRef];

  @override
  Future<bool> hasApiKey(String keyRef) async => _keys.containsKey(keyRef);

  @override
  Future<void> deleteApiKey(String keyRef) async {
    _keys.remove(keyRef);
  }

  @override
  Future<void> deleteAllApiKeys() async {
    _keys.clear();
  }
}

class _RecordedUpstreamRequest {
  const _RecordedUpstreamRequest({
    required this.method,
    required this.path,
    required this.headers,
    required this.body,
  });

  final String method;
  final String path;
  final Map<String, String> headers;
  final Map<String, dynamic> body;
}

void main() {
  sqfliteFfiInit();

  group('LocalAiProxyServer', () {
    late AppDatabase db;
    late _InMemorySecureKeyRepository keyRepo;
    late SqliteProviderRepository providerRepo;
    late HttpServer upstreamServer;
    late List<_RecordedUpstreamRequest> upstreamRequests;
    late Future<void> Function(
      HttpRequest request,
      Map<String, dynamic> body,
    ) upstreamHandler;
    late LocalAiProxyServer proxy;
    late Dio clientDio;

    const String proxyKey = 'byok_test_local_proxy_key_12345';
    const String proxyKeyRef = 'key_ref_local_proxy';

    setUp(() async {
      db = AppDatabase.forTesting(databaseFactory: databaseFactoryFfi);
      keyRepo = _InMemorySecureKeyRepository();
      await keyRepo.saveApiKey(keyRef: proxyKeyRef, apiKey: proxyKey);
      providerRepo = SqliteProviderRepository(
        appDatabase: db,
        secureKeyRepository: keyRepo,
      );

      upstreamRequests = <_RecordedUpstreamRequest>[];
      upstreamHandler = (HttpRequest req, Map<String, dynamic> body) async {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      };

      upstreamServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      unawaited(
        upstreamServer.forEach((HttpRequest req) async {
          final String raw = await utf8.decoder.bind(req).join();
          final Map<String, dynamic> body = raw.trim().isEmpty
              ? <String, dynamic>{}
              : Map<String, dynamic>.from(
                  jsonDecode(raw) as Map<Object?, Object?>,
                );
          final Map<String, String> headers = <String, String>{};
          req.headers.forEach((String name, List<String> values) {
            headers[name.toLowerCase()] = values.join(', ');
          });
          upstreamRequests.add(
            _RecordedUpstreamRequest(
              method: req.method,
              path: req.uri.path,
              headers: headers,
              body: body,
            ),
          );
          await upstreamHandler(req, body);
        }),
      );

      proxy = LocalAiProxyServer(
        providerRepository: providerRepo,
        secureKeyRepository: keyRepo,
        proxyKeyRef: proxyKeyRef,
        port: 0,
      );
      await proxy.start();

      clientDio = Dio(
        BaseOptions(
          validateStatus: (_) => true,
        ),
      );
    });

    tearDown(() async {
      clientDio.close(force: true);
      await proxy.close(force: true);
      await upstreamServer.close(force: true);
      await db.close();
    });

    test(
      'enforces auth on /v1/models, keeps /health open, and exposes '
      'namespaced plus unique raw model IDs',
      () async {
        final String upstreamBase =
            'http://127.0.0.1:${upstreamServer.port}/v1';
        final AiProvider openRouter = await providerRepo.createProvider(
          name: 'OpenRouter',
          baseUrl: upstreamBase,
          apiFormat: ApiFormat.openaiCompatible,
          apiKey: 'sk-or-v1-test-key-123456',
          isDefault: true,
        );
        await providerRepo.addCustomModel(
          providerId: openRouter.id,
          modelId: 'nvidia/nemotron-3.5:free',
        );

        final AiProvider openMinds = await providerRepo.createProvider(
          name: 'OpenMinds',
          baseUrl: upstreamBase,
          apiFormat: ApiFormat.openaiResponses,
          apiKey: 'sk-proj-openminds-test-123456',
        );
        await providerRepo.addCustomModel(
          providerId: openMinds.id,
          modelId: 'gpt-6.1-sol',
        );

        final Response<Object?> health = await clientDio.get<Object?>(
          'http://127.0.0.1:${proxy.boundPort}/health',
        );
        expect(health.statusCode, HttpStatus.ok);

        final Response<Object?> unauth = await clientDio.get<Object?>(
          '${proxy.baseUrl}/models',
        );
        expect(unauth.statusCode, HttpStatus.unauthorized);

        final Response<Object?> modelsResp = await clientDio.get<Object?>(
          '${proxy.baseUrl}/models',
          options: Options(
            headers: const <String, String>{'x-api-key': proxyKey},
          ),
        );
        expect(modelsResp.statusCode, HttpStatus.ok);
        final Map<String, dynamic> body = Map<String, dynamic>.from(
          modelsResp.data! as Map<Object?, Object?>,
        );
        final List<String> ids = (body['data'] as List<Object?>)
            .map(
              (Object? item) =>
                  (item! as Map<Object?, Object?>)['id'] as String,
            )
            .toList();

        expect(ids, contains('openrouter/nvidia/nemotron-3.5:free'));
        expect(ids, contains('nvidia/nemotron-3.5:free'));
        expect(ids, contains('openminds/gpt-6.1-sol'));
        expect(ids, contains('gpt-6.1-sol'));
      },
    );

    test(
      'routes raw slashed/colon model IDs without failing and preserves tool '
      'calls in lossless OpenAI-compatible pass-through',
      () async {
        final String upstreamBase =
            'http://127.0.0.1:${upstreamServer.port}/v1';
        final AiProvider openRouter = await providerRepo.createProvider(
          name: 'OpenRouter',
          baseUrl: upstreamBase,
          apiFormat: ApiFormat.openaiCompatible,
          apiKey: 'sk-or-v1-test-key-abcdef',
          isDefault: true,
        );
        await providerRepo.addCustomModel(
          providerId: openRouter.id,
          modelId: 'nvidia/nemotron-3.5:free',
        );

        upstreamHandler = (HttpRequest req, Map<String, dynamic> body) async {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/json; charset=utf-8',
          );
          req.response.write(
            jsonEncode(<String, Object?>{
              'id': 'chatcmpl_upstream_1',
              'object': 'chat.completion',
              'model': body['model'],
              'choices': <Map<String, Object?>>[
                <String, Object?>{
                  'index': 0,
                  'message': <String, Object?>{
                    'role': 'assistant',
                    'content': null,
                    'tool_calls': <Map<String, Object?>>[
                      <String, Object?>{
                        'id': 'call_weather_1',
                        'type': 'function',
                        'function': <String, Object?>{
                          'name': 'get_weather',
                          'arguments': '{"city":"Lahore"}',
                        },
                      },
                    ],
                  },
                  'finish_reason': 'tool_calls',
                },
              ],
            }),
          );
          await req.response.close();
        };

        final Response<Object?> resp = await clientDio.post<Object?>(
          '${proxy.baseUrl}/chat/completions',
          options: Options(
            headers: const <String, String>{
              'Authorization': 'Bearer $proxyKey',
            },
          ),
          data: const <String, Object?>{
            'model': 'nvidia/nemotron-3.5:free',
            'stream': false,
            'messages': <Map<String, Object?>>[
              <String, Object?>{'role': 'user', 'content': 'Weather?'},
              <String, Object?>{
                'role': 'assistant',
                'content': null,
                'tool_calls': <Map<String, Object?>>[
                  <String, Object?>{
                    'id': 'call_0',
                    'type': 'function',
                    'function': <String, Object?>{
                      'name': 'get_weather',
                      'arguments': '{"city":"Lahore"}',
                    },
                  },
                ],
              },
              <String, Object?>{
                'role': 'tool',
                'tool_call_id': 'call_0',
                'content': '28C sunny',
              },
            ],
            'tools': <Map<String, Object?>>[
              <String, Object?>{
                'type': 'function',
                'function': <String, Object?>{
                  'name': 'get_weather',
                  'parameters': <String, Object?>{'type': 'object'},
                },
              },
            ],
          },
        );

        expect(resp.statusCode, HttpStatus.ok);
        expect(upstreamRequests, hasLength(1));
        expect(upstreamRequests.single.path, '/v1/chat/completions');
        expect(
          upstreamRequests.single.body['model'],
          'nvidia/nemotron-3.5:free',
        );
        expect(upstreamRequests.single.body['tools'], isNotNull);
        expect(
          upstreamRequests.single.headers['authorization'],
          'Bearer sk-or-v1-test-key-abcdef',
        );

        final Map<String, dynamic> decoded = Map<String, dynamic>.from(
          resp.data! as Map<Object?, Object?>,
        );
        final List<Object?> choices = decoded['choices'] as List<Object?>;
        final Map<Object?, Object?> first =
            choices.single! as Map<Object?, Object?>;
        expect(first['finish_reason'], 'tool_calls');
      },
    );

    test(
      'translates /v1/chat/completions tool calls to OpenAI Responses '
      'upstream with store=false and omits temperature for gpt-6.1-sol',
      () async {
        final String upstreamBase =
            'http://127.0.0.1:${upstreamServer.port}/v1';
        final AiProvider openMinds = await providerRepo.createProvider(
          name: 'OpenMinds',
          baseUrl: upstreamBase,
          apiFormat: ApiFormat.openaiResponses,
          apiKey: 'sk-proj-openminds-secret-999999',
        );
        await providerRepo.addCustomModel(
          providerId: openMinds.id,
          modelId: 'gpt-6.1-sol',
        );

        upstreamHandler = (HttpRequest req, Map<String, dynamic> body) async {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(
            HttpHeaders.contentTypeHeader,
            'text/event-stream; charset=utf-8',
          );
          req.response.write(
            'event: response.output_item.added\n'
            'data: {"type":"response.output_item.added","item":'
            '{"id":"fc_1","type":"function_call","call_id":"call_42",'
            '"name":"read_file","arguments":""}}\n\n'
            'event: response.function_call_arguments.delta\n'
            'data: {"type":"response.function_call_arguments.delta",'
            '"item_id":"fc_1","delta":"{\\"path\\":\\"README.md\\"}"}\n\n'
            'event: response.completed\n'
            'data: {"type":"response.completed","response":'
            '{"status":"completed","usage":'
            '{"input_tokens":20,"output_tokens":10}}}\n\n',
          );
          await req.response.close();
        };

        final Response<String> sseResp = await clientDio.post<String>(
          '${proxy.baseUrl}/chat/completions',
          options: Options(
            headers: const <String, String>{
              'Authorization': 'Bearer $proxyKey',
            },
            responseType: ResponseType.plain,
          ),
          data: const <String, Object?>{
            'model': 'openminds/gpt-6.1-sol',
            'stream': true,
            'temperature': 0.7,
            'messages': <Map<String, Object?>>[
              <String, Object?>{'role': 'system', 'content': 'Be brief.'},
              <String, Object?>{'role': 'user', 'content': 'Read README.md'},
            ],
            'tools': <Map<String, Object?>>[
              <String, Object?>{
                'type': 'function',
                'function': <String, Object?>{
                  'name': 'read_file',
                  'parameters': <String, Object?>{'type': 'object'},
                },
              },
            ],
          },
        );

        expect(sseResp.statusCode, HttpStatus.ok);
        expect(upstreamRequests, hasLength(1));
        expect(upstreamRequests.single.path, '/v1/responses');
        expect(upstreamRequests.single.body['model'], 'gpt-6.1-sol');
        expect(upstreamRequests.single.body['store'], isFalse);
        expect(
          upstreamRequests.single.body.containsKey('temperature'),
          isFalse,
        );
        expect(upstreamRequests.single.body['instructions'], 'Be brief.');
        expect(upstreamRequests.single.body['tools'], isNotNull);

        final String sseText = sseResp.data ?? '';
        expect(sseText, contains('"tool_calls"'));
        expect(sseText, contains('read_file'));
        expect(sseText, contains('call_42'));
        expect(sseText, contains('"finish_reason":"tool_calls"'));
        expect(sseText, contains('data: [DONE]'));
      },
    );

    test(
      'forwards real upstream 503 status and sanitized error message without '
      'leaking upstream API key',
      () async {
        final String upstreamBase =
            'http://127.0.0.1:${upstreamServer.port}/v1';
        const String upstreamSecret = 'sk-proj-leaked-upstream-secret-777777';
        final AiProvider openMinds = await providerRepo.createProvider(
          name: 'OpenMinds',
          baseUrl: upstreamBase,
          apiFormat: ApiFormat.openaiResponses,
          apiKey: upstreamSecret,
        );
        await providerRepo.addCustomModel(
          providerId: openMinds.id,
          modelId: 'gpt-6.1-sol',
        );

        upstreamHandler = (HttpRequest req, Map<String, dynamic> body) async {
          req.response.statusCode = HttpStatus.serviceUnavailable;
          req.response.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/json; charset=utf-8',
          );
          req.response.write(
            jsonEncode(<String, Object?>{
              'error': <String, Object?>{
                'message':
                    'No upstream channel for gpt-6.1-sol '
                        '(Bearer $upstreamSecret)',
                'code': 'no_channel',
              },
            }),
          );
          await req.response.close();
        };

        final Response<Object?> resp = await clientDio.post<Object?>(
          '${proxy.baseUrl}/responses',
          options: Options(
            headers: const <String, String>{
              'Authorization': 'Bearer $proxyKey',
            },
          ),
          data: const <String, Object?>{
            'model': 'openminds/gpt-6.1-sol',
            'input': 'hi',
          },
        );

        expect(resp.statusCode, HttpStatus.serviceUnavailable);
        final Map<String, dynamic> body = Map<String, dynamic>.from(
          resp.data! as Map<Object?, Object?>,
        );
        final Map<Object?, Object?> error =
            body['error']! as Map<Object?, Object?>;
        final String message = error['message'] as String;
        expect(message, contains('No upstream channel for gpt-6.1-sol'));
        expect(message, isNot(contains(upstreamSecret)));
      },
    );
  });
}
