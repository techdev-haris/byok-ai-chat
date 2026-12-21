import 'dart:convert';
import 'dart:typed_data';

import 'package:byok_ai_chat/core/models/models.dart';
import 'package:byok_ai_chat/core/network/network.dart';
import 'package:byok_ai_chat/core/storage/secure_key_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSecureKeyRepository implements SecureKeyRepository {
  FakeSecureKeyRepository([Map<String, String>? initialKeys])
      : _keys = Map<String, String>.from(
          initialKeys ?? const <String, String>{},
        );

  final Map<String, String> _keys;

  @override
  String buildKeyRef(String providerId) => 'fake_key_ref_$providerId';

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

class _CapturedRequest {
  const _CapturedRequest({
    required this.uri,
    required this.method,
    required this.headers,
    required this.body,
  });

  final Uri uri;
  final String method;
  final Map<String, String> headers;
  final Map<String, dynamic>? body;

  String? header(String name) {
    final String lowerName = name.toLowerCase();
    for (final MapEntry<String, String> entry in headers.entries) {
      if (entry.key.toLowerCase() == lowerName) {
        return entry.value;
      }
    }
    return null;
  }
}

typedef _FakeHttpHandler = Future<ResponseBody> Function(
  _CapturedRequest request,
);

class _FakeHttpClientAdapter implements HttpClientAdapter {
  _FakeHttpClientAdapter(this._handler);

  final _FakeHttpHandler _handler;
  final List<_CapturedRequest> requests = <_CapturedRequest>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final Map<String, String> normalizedHeaders = <String, String>{};
    for (final MapEntry<String, dynamic> entry in options.headers.entries) {
      final Object? value = entry.value;
      if (value != null) {
        normalizedHeaders[entry.key] = value.toString();
      }
    }

    Map<String, dynamic>? decodedBody;
    if (requestStream != null) {
      final List<int> bytes = <int>[];
      await for (final Uint8List chunk in requestStream) {
        bytes.addAll(chunk);
      }
      if (bytes.isNotEmpty) {
        final Object? decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map<String, dynamic>) {
          decodedBody = decoded;
        }
      }
    } else {
      final Object? rawData = options.data;
      if (rawData is Map<String, dynamic>) {
        decodedBody = rawData;
      }
    }

    final _CapturedRequest captured = _CapturedRequest(
      uri: options.uri,
      method: options.method,
      headers: normalizedHeaders,
      body: decodedBody,
    );
    requests.add(captured);
    return _handler(captured);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _sseResponse(List<String> chunks) {
  final Stream<Uint8List> byteStream = Stream<Uint8List>.fromIterable(
    chunks.map(
      (String chunk) => Uint8List.fromList(utf8.encode(chunk)),
    ),
  );
  return ResponseBody(
    byteStream,
    200,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['text/event-stream; charset=utf-8'],
    },
  );
}

ResponseBody _jsonResponse(
  Map<String, dynamic> payload, {
  required int statusCode,
}) {
  return ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );
}

AiProvider _buildProvider({
  required String id,
  required String name,
  required String baseUrl,
  required ApiFormat apiFormat,
  required String apiKeyRef,
}) {
  final DateTime timestamp = DateTime.utc(2026, 1, 1);
  return AiProvider(
    id: id,
    name: name,
    baseUrl: baseUrl,
    apiFormat: apiFormat,
    apiKeyRef: apiKeyRef,
    createdAt: timestamp,
    updatedAt: timestamp,
  );
}

void main() {
  group('DioAiClientService', () {
    test(
      'streams OpenAI Chat Completions with Bearer header and max_tokens',
      () async {
        const String keyRef = 'fake_key_ref_openrouter';
        const String testToken = 'fake-test-token-123';
        final FakeSecureKeyRepository keyRepo = FakeSecureKeyRepository(
          const <String, String>{keyRef: testToken},
        );
        final _FakeHttpClientAdapter adapter = _FakeHttpClientAdapter(
          (_CapturedRequest request) async {
            return _sseResponse(
              const <String>[
                'data: {"choices":[{"delta":{"content":"Hello"}}]}\n\n',
                'data: {"choices":[{"delta":{"content":", world!"}}]}\n\n',
                'data: {"choices":[{"delta":{},"finish_reason":"stop"}],'
                    '"usage":{"prompt_tokens":12,"completion_tokens":4,'
                    '"total_tokens":16}}\n\n',
                'data: [DONE]\n\n',
              ],
            );
          },
        );
        final Dio dio = Dio()..httpClientAdapter = adapter;
        addTearDown(dio.close);

        final DioAiClientService client = DioAiClientService(
          dio: dio,
          secureKeyRepository: keyRepo,
        );
        final AiProvider provider = _buildProvider(
          id: 'openrouter',
          name: 'OpenRouter',
          baseUrl: 'https://openrouter.ai/api/v1/',
          apiFormat: ApiFormat.openaiCompatible,
          apiKeyRef: keyRef,
        );
        const AiChatRequest request = AiChatRequest(
          modelId: 'openai/gpt-4o-mini',
          systemPrompt: 'Be concise.',
          maxTokens: 256,
          temperature: 0.5,
          messages: <AiChatMessageInput>[
            AiChatMessageInput(
              role: MessageRole.user,
              text: 'Say hello',
            ),
          ],
        );

        final List<AiStreamEvent> events = await client
            .streamChat(
              provider: provider,
              request: request,
            )
            .toList();

        expect(adapter.requests, hasLength(1));
        final _CapturedRequest captured = adapter.requests.single;
        expect(captured.method, 'POST');
        expect(
          captured.uri.toString(),
          'https://openrouter.ai/api/v1/chat/completions',
        );
        expect(captured.header('Authorization'), 'Bearer $testToken');
        expect(captured.header('Accept'), 'text/event-stream');

        final Map<String, dynamic> body = captured.body!;
        expect(body['model'], 'openai/gpt-4o-mini');
        expect(body['stream'], isTrue);
        expect(body['max_tokens'], 256);
        expect(body.containsKey('max_output_tokens'), isFalse);

        final List<dynamic> messages = body['messages'] as List<dynamic>;
        expect(messages, hasLength(2));
        expect(
          messages[0],
          const <String, dynamic>{'role': 'system', 'content': 'Be concise.'},
        );
        expect(
          messages[1],
          const <String, dynamic>{'role': 'user', 'content': 'Say hello'},
        );

        expect(
          events,
          const <AiStreamEvent>[
            AiStreamTokenEvent(text: 'Hello'),
            AiStreamTokenEvent(text: ', world!'),
            AiStreamDoneEvent(
              fullText: 'Hello, world!',
              finishReason: 'stop',
              usage: AiTokenUsage(
                promptTokens: 12,
                completionTokens: 4,
                totalTokens: 16,
              ),
            ),
          ],
        );
      },
    );

    test(
      'streams OpenAI Responses with instructions, input_image data URI, '
      'max_output_tokens, and usage',
      () async {
        const String keyRef = 'fake_key_ref_openai';
        const String testToken = 'fake-test-token-456';
        final FakeSecureKeyRepository keyRepo = FakeSecureKeyRepository(
          const <String, String>{keyRef: testToken},
        );
        final _FakeHttpClientAdapter adapter = _FakeHttpClientAdapter(
          (_CapturedRequest request) async {
            return _sseResponse(
              const <String>[
                'event: response.output_text.delta\n'
                    'data: {"type":"response.output_text.delta",'
                    '"delta":"A blue "}\n\n',
                'event: response.output_text.delta\n'
                    'data: {"type":"response.output_text.delta",'
                    '"delta":"square."}\n\n',
                'event: response.completed\n'
                    'data: {"type":"response.completed","response":{'
                    '"status":"completed","usage":{"input_tokens":120,'
                    '"output_tokens":18,"total_tokens":138}}}\n\n',
              ],
            );
          },
        );
        final Dio dio = Dio()..httpClientAdapter = adapter;
        addTearDown(dio.close);

        final DioAiClientService client = DioAiClientService(
          dio: dio,
          secureKeyRepository: keyRepo,
        );
        final AiProvider provider = _buildProvider(
          id: 'openai',
          name: 'OpenAI',
          baseUrl: 'https://api.openai.com/v1',
          apiFormat: ApiFormat.openaiResponses,
          apiKeyRef: keyRef,
        );
        const AiChatRequest request = AiChatRequest(
          modelId: 'gpt-4.1',
          systemPrompt: 'Describe images accurately.',
          maxTokens: 1024,
          temperature: 0.3,
          messages: <AiChatMessageInput>[
            AiChatMessageInput(
              role: MessageRole.user,
              text: 'What is in this image?',
              images: <AiImageAttachment>[
                AiImageAttachment(
                  mimeType: 'image/png',
                  base64Data: 'iVBORw0KGgo=',
                  detail: 'high',
                ),
              ],
            ),
          ],
        );

        final List<AiStreamEvent> events = await client
            .streamChat(
              provider: provider,
              request: request,
            )
            .toList();

        expect(adapter.requests, hasLength(1));
        final _CapturedRequest captured = adapter.requests.single;
        expect(captured.method, 'POST');
        expect(captured.uri.toString(), 'https://api.openai.com/v1/responses');
        expect(captured.header('Authorization'), 'Bearer $testToken');

        final Map<String, dynamic> body = captured.body!;
        expect(body['model'], 'gpt-4.1');
        expect(body['instructions'], 'Describe images accurately.');
        expect(body['max_output_tokens'], 1024);
        expect(body.containsKey('max_tokens'), isFalse);
        expect(body['stream'], isTrue);

        final List<dynamic> input = body['input'] as List<dynamic>;
        expect(input, hasLength(1));
        final Map<String, dynamic> userItem =
            input.single as Map<String, dynamic>;
        expect(userItem['role'], 'user');

        final List<dynamic> contentParts = userItem['content'] as List<dynamic>;
        expect(contentParts, hasLength(2));
        expect(
          contentParts[0],
          const <String, dynamic>{
            'type': 'input_text',
            'text': 'What is in this image?',
          },
        );
        final Map<String, dynamic> imagePart =
            contentParts[1] as Map<String, dynamic>;
        expect(imagePart['type'], 'input_image');
        expect(imagePart['image_url'], isA<String>());
        expect(imagePart['image_url'], 'data:image/png;base64,iVBORw0KGgo=');
        expect(imagePart['detail'], 'high');

        expect(
          events,
          const <AiStreamEvent>[
            AiStreamTokenEvent(text: 'A blue '),
            AiStreamTokenEvent(text: 'square.'),
            AiStreamDoneEvent(
              fullText: 'A blue square.',
              finishReason: 'completed',
              usage: AiTokenUsage(
                promptTokens: 120,
                completionTokens: 18,
                totalTokens: 138,
              ),
            ),
          ],
        );
      },
    );

    test(
      'emits user-friendly AiStreamErrorEvent when reasoning model ends '
      'incomplete with max_output_tokens and no text',
      () async {
        const String keyRef = 'fake_key_ref_reasoning';
        final FakeSecureKeyRepository keyRepo = FakeSecureKeyRepository(
          const <String, String>{keyRef: 'fake-test-token-789'},
        );
        final _FakeHttpClientAdapter adapter = _FakeHttpClientAdapter(
          (_CapturedRequest request) async {
            return _sseResponse(
              const <String>[
                'event: response.output_item.added\n'
                    'data: {"type":"response.output_item.added",'
                    '"item":{"type":"reasoning"}}\n\n',
                'event: response.incomplete\n'
                    'data: {"type":"response.incomplete","response":{'
                    '"status":"incomplete",'
                    '"incomplete_details":{"reason":"max_output_tokens"},'
                    '"output":[{"type":"reasoning"}],'
                    '"usage":{"input_tokens":30,"output_tokens":128,'
                    '"total_tokens":158,'
                    '"output_tokens_details":{"reasoning_tokens":128}}}}\n\n',
              ],
            );
          },
        );
        final Dio dio = Dio()..httpClientAdapter = adapter;
        addTearDown(dio.close);

        final DioAiClientService client = DioAiClientService(
          dio: dio,
          secureKeyRepository: keyRepo,
        );
        final AiProvider provider = _buildProvider(
          id: 'openai',
          name: 'OpenAI',
          baseUrl: 'https://api.openai.com/v1',
          apiFormat: ApiFormat.openaiResponses,
          apiKeyRef: keyRef,
        );
        const AiChatRequest request = AiChatRequest(
          modelId: 'o4-mini',
          maxTokens: 128,
          messages: <AiChatMessageInput>[
            AiChatMessageInput(
              role: MessageRole.user,
              text: 'Solve this puzzle.',
            ),
          ],
        );

        final List<AiStreamEvent> events = await client
            .streamChat(
              provider: provider,
              request: request,
            )
            .toList();

        expect(events, hasLength(1));
        expect(events.single, isA<AiStreamErrorEvent>());

        final AiStreamErrorEvent errorEvent =
            events.single as AiStreamErrorEvent;
        expect(errorEvent.error.type, AiErrorType.invalidResponse);
        expect(errorEvent.error.providerErrorCode, 'max_output_tokens');
        expect(errorEvent.error.message.toLowerCase(), contains('incomplete'));
        expect(errorEvent.error.message, contains('max_output_tokens'));
      },
    );

    test(
      'streams Anthropic Messages with x-api-key and anthropic-version',
      () async {
        const String keyRef = 'fake_key_ref_anthropic';
        const String testToken = 'fake-anthropic-token';
        final FakeSecureKeyRepository keyRepo = FakeSecureKeyRepository(
          const <String, String>{keyRef: testToken},
        );
        final _FakeHttpClientAdapter adapter = _FakeHttpClientAdapter(
          (_CapturedRequest request) async {
            return _sseResponse(
              const <String>[
                'event: message_start\n'
                    'data: {"type":"message_start","message":{'
                    '"usage":{"input_tokens":25}}}\n\n',
                'event: content_block_delta\n'
                    'data: {"type":"content_block_delta","delta":{'
                    '"type":"text_delta","text":"Hi "}}\n\n',
                'event: content_block_delta\n'
                    'data: {"type":"content_block_delta","delta":{'
                    '"type":"text_delta","text":"from Claude"}}\n\n',
                'event: message_delta\n'
                    'data: {"type":"message_delta","delta":{'
                    '"stop_reason":"end_turn"},'
                    '"usage":{"output_tokens":9}}\n\n',
                'event: message_stop\n'
                    'data: {"type":"message_stop"}\n\n',
              ],
            );
          },
        );
        final Dio dio = Dio()..httpClientAdapter = adapter;
        addTearDown(dio.close);

        final DioAiClientService client = DioAiClientService(
          dio: dio,
          secureKeyRepository: keyRepo,
        );
        final AiProvider provider = _buildProvider(
          id: 'anthropic',
          name: 'Anthropic',
          baseUrl: 'https://api.anthropic.com/v1',
          apiFormat: ApiFormat.anthropic,
          apiKeyRef: keyRef,
        );
        const AiChatRequest request = AiChatRequest(
          modelId: 'claude-sonnet-4-20250514',
          systemPrompt: 'Answer tersely.',
          maxTokens: 512,
          messages: <AiChatMessageInput>[
            AiChatMessageInput(
              role: MessageRole.user,
              text: 'Inspect this image',
              images: <AiImageAttachment>[
                AiImageAttachment(
                  mimeType: 'image/jpeg',
                  base64Data: 'AQID',
                ),
              ],
            ),
          ],
        );

        final List<AiStreamEvent> events = await client
            .streamChat(
              provider: provider,
              request: request,
            )
            .toList();

        expect(adapter.requests, hasLength(1));
        final _CapturedRequest captured = adapter.requests.single;
        expect(captured.method, 'POST');
        expect(
          captured.uri.toString(),
          'https://api.anthropic.com/v1/messages',
        );
        expect(captured.header('x-api-key'), testToken);
        expect(
          captured.header('anthropic-version'),
          AiPayloadMapper.anthropicVersion,
        );
        expect(captured.header('Authorization'), isNull);

        final Map<String, dynamic> body = captured.body!;
        expect(body['model'], 'claude-sonnet-4-20250514');
        expect(body['max_tokens'], 512);
        expect(body['system'], 'Answer tersely.');
        expect(body['stream'], isTrue);

        final List<dynamic> messages = body['messages'] as List<dynamic>;
        expect(messages, hasLength(1));
        final Map<String, dynamic> firstMessage =
            messages.single as Map<String, dynamic>;
        expect(firstMessage['role'], 'user');
        final List<dynamic> blocks = firstMessage['content'] as List<dynamic>;
        expect(
          blocks[0],
          const <String, dynamic>{
            'type': 'image',
            'source': <String, dynamic>{
              'type': 'base64',
              'media_type': 'image/jpeg',
              'data': 'AQID',
            },
          },
        );
        expect(
          blocks[1],
          const <String, dynamic>{
            'type': 'text',
            'text': 'Inspect this image',
          },
        );

        expect(
          events,
          const <AiStreamEvent>[
            AiStreamTokenEvent(text: 'Hi '),
            AiStreamTokenEvent(text: 'from Claude'),
            AiStreamDoneEvent(
              fullText: 'Hi from Claude',
              finishReason: 'end_turn',
              usage: AiTokenUsage(
                promptTokens: 25,
                completionTokens: 9,
                totalTokens: 34,
              ),
            ),
          ],
        );
      },
    );

    test(
      'streams Google Gemini with x-goog-api-key header, no key in URL, '
      'and inlineData image part',
      () async {
        const String keyRef = 'fake_key_ref_gemini';
        const String testToken = 'fake-gemini-token';
        final FakeSecureKeyRepository keyRepo = FakeSecureKeyRepository(
          const <String, String>{keyRef: testToken},
        );
        final _FakeHttpClientAdapter adapter = _FakeHttpClientAdapter(
          (_CapturedRequest request) async {
            return _sseResponse(
              const <String>[
                'data: {"candidates":[{"content":{"role":"model",'
                    '"parts":[{"text":"Clear "}]}}]}\n\n',
                'data: {"candidates":[{"content":{"role":"model",'
                    '"parts":[{"text":"sky."}]},"finishReason":"STOP"}],'
                    '"usageMetadata":{"promptTokenCount":40,'
                    '"candidatesTokenCount":6,"totalTokenCount":46}}\n\n',
              ],
            );
          },
        );
        final Dio dio = Dio()..httpClientAdapter = adapter;
        addTearDown(dio.close);

        final DioAiClientService client = DioAiClientService(
          dio: dio,
          secureKeyRepository: keyRepo,
        );
        final AiProvider provider = _buildProvider(
          id: 'gemini',
          name: 'Google Gemini',
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          apiFormat: ApiFormat.gemini,
          apiKeyRef: keyRef,
        );
        const AiChatRequest request = AiChatRequest(
          modelId: 'gemini-2.5-flash',
          systemPrompt: 'Explain simply.',
          maxTokens: 300,
          messages: <AiChatMessageInput>[
            AiChatMessageInput(
              role: MessageRole.user,
              text: 'Describe',
              images: <AiImageAttachment>[
                AiImageAttachment(
                  mimeType: 'image/png',
                  base64Data: 'iVBORw0KGgo=',
                ),
              ],
            ),
          ],
        );

        final List<AiStreamEvent> events = await client
            .streamChat(
              provider: provider,
              request: request,
            )
            .toList();

        expect(adapter.requests, hasLength(1));
        final _CapturedRequest captured = adapter.requests.single;
        expect(captured.method, 'POST');
        expect(
          captured.uri.toString(),
          'https://generativelanguage.googleapis.com/v1beta/models/'
          'gemini-2.5-flash:streamGenerateContent?alt=sse',
        );
        expect(captured.header('x-goog-api-key'), testToken);
        expect(captured.uri.toString(), isNot(contains(testToken)));
        expect(captured.uri.queryParameters.containsKey('key'), isFalse);

        final Map<String, dynamic> body = captured.body!;
        final List<dynamic> contents = body['contents'] as List<dynamic>;
        expect(contents, hasLength(1));
        final Map<String, dynamic> userTurn =
            contents.single as Map<String, dynamic>;
        expect(userTurn['role'], 'user');
        final List<dynamic> parts = userTurn['parts'] as List<dynamic>;
        expect(parts[0], const <String, dynamic>{'text': 'Describe'});
        expect(
          parts[1],
          const <String, dynamic>{
            'inlineData': <String, dynamic>{
              'mimeType': 'image/png',
              'data': 'iVBORw0KGgo=',
            },
          },
        );
        final Map<String, dynamic> generationConfig =
            body['generationConfig'] as Map<String, dynamic>;
        expect(generationConfig['maxOutputTokens'], 300);
        expect(
          body['systemInstruction'],
          const <String, dynamic>{
            'parts': <dynamic>[
              <String, dynamic>{'text': 'Explain simply.'},
            ],
          },
        );

        expect(
          events,
          const <AiStreamEvent>[
            AiStreamTokenEvent(text: 'Clear '),
            AiStreamTokenEvent(text: 'sky.'),
            AiStreamDoneEvent(
              fullText: 'Clear sky.',
              finishReason: 'STOP',
              usage: AiTokenUsage(
                promptTokens: 40,
                completionTokens: 6,
                totalTokens: 46,
              ),
            ),
          ],
        );
      },
    );

    test(
      'returns sanitized unauthorized failure on HTTP 401 in streamChat '
      'and testConnection without leaking raw API key',
      () async {
        const String keyRef = 'fake_key_ref_invalid';
        const String wrongKey = 'invalid-test-key';
        final FakeSecureKeyRepository keyRepo = FakeSecureKeyRepository(
          const <String, String>{keyRef: wrongKey},
        );
        final _FakeHttpClientAdapter adapter = _FakeHttpClientAdapter(
          (_CapturedRequest request) async {
            if (request.method == 'POST') {
              return _jsonResponse(
                const <String, dynamic>{
                  'error': <String, dynamic>{
                    'message': 'Incorrect key: Bearer $wrongKey',
                    'code': 'invalid_api_key',
                  },
                },
                statusCode: 401,
              );
            }
            return _jsonResponse(
              const <String, dynamic>{
                'error': <String, dynamic>{
                  'message': 'Unauthorized for api_key=$wrongKey',
                  'code': 'invalid_api_key',
                },
              },
              statusCode: 401,
            );
          },
        );
        final Dio dio = Dio()..httpClientAdapter = adapter;
        addTearDown(dio.close);

        final DioAiClientService client = DioAiClientService(
          dio: dio,
          secureKeyRepository: keyRepo,
        );
        final AiProvider provider = _buildProvider(
          id: 'openai',
          name: 'OpenAI',
          baseUrl: 'https://api.openai.com/v1',
          apiFormat: ApiFormat.openaiResponses,
          apiKeyRef: keyRef,
        );
        const AiChatRequest request = AiChatRequest(
          modelId: 'gpt-4.1',
          messages: <AiChatMessageInput>[
            AiChatMessageInput(
              role: MessageRole.user,
              text: 'Hello',
            ),
          ],
        );

        final List<AiStreamEvent> streamEvents = await client
            .streamChat(
              provider: provider,
              request: request,
            )
            .toList();

        expect(streamEvents, hasLength(1));
        expect(streamEvents.single, isA<AiStreamErrorEvent>());
        final AiStreamErrorEvent streamError =
            streamEvents.single as AiStreamErrorEvent;
        expect(streamError.error.type, AiErrorType.unauthorized);
        expect(streamError.error.statusCode, 401);
        expect(streamError.error.message, contains('Authentication failed'));
        expect(streamError.error.message, isNot(contains(wrongKey)));
        expect(streamError.error.toString(), isNot(contains(wrongKey)));

        final ConnectionTestResult connectionResult =
            await client.testConnection(provider: provider);
        expect(connectionResult.isSuccess, isFalse);
        expect(connectionResult.statusCode, 401);
        expect(connectionResult.message, contains('Authentication failed'));
        expect(connectionResult.message, isNot(contains(wrongKey)));
      },
    );

    test(
      'surfaces sanitized provider error detail on HTTP 503 without leaking '
      'secrets and sets store=false / omits temperature for reasoning models '
      'on OpenAI Responses',
      () async {
        const String keyRef = 'fake_key_ref_openminds';
        const String testToken = 'sk-proj-secret-token-9999999999';
        final FakeSecureKeyRepository keyRepo = FakeSecureKeyRepository(
          const <String, String>{keyRef: testToken},
        );
        final _FakeHttpClientAdapter adapter = _FakeHttpClientAdapter(
          (_CapturedRequest request) async {
            return _jsonResponse(
              const <String, dynamic>{
                'error': <String, dynamic>{
                  'message':
                      'No healthy upstream channel for gpt-6.1-sol '
                          '(Bearer $testToken)',
                  'code': 'no_available_channel',
                },
              },
              statusCode: 503,
            );
          },
        );
        final Dio dio = Dio()..httpClientAdapter = adapter;
        addTearDown(dio.close);

        final DioAiClientService client = DioAiClientService(
          dio: dio,
          secureKeyRepository: keyRepo,
        );
        final AiProvider provider = _buildProvider(
          id: 'openminds',
          name: 'OpenMinds',
          baseUrl: 'https://openminds.one/v1',
          apiFormat: ApiFormat.openaiResponses,
          apiKeyRef: keyRef,
        );
        const AiChatRequest request = AiChatRequest(
          modelId: 'gpt-6.1-sol',
          temperature: 0.7,
          messages: <AiChatMessageInput>[
            AiChatMessageInput(
              role: MessageRole.user,
              text: 'hi;',
            ),
          ],
        );

        final List<AiStreamEvent> events = await client
            .streamChat(
              provider: provider,
              request: request,
            )
            .toList();

        expect(adapter.requests, hasLength(1));
        final Map<String, dynamic> body = adapter.requests.single.body!;
        expect(body['store'], isFalse);
        expect(body.containsKey('temperature'), isFalse);

        expect(events, hasLength(1));
        final AiStreamErrorEvent errorEvent =
            events.single as AiStreamErrorEvent;
        expect(errorEvent.error.type, AiErrorType.serverError);
        expect(errorEvent.error.statusCode, 503);
        expect(
          errorEvent.error.message,
          contains('No healthy upstream channel for gpt-6.1-sol'),
        );
        expect(errorEvent.error.message, isNot(contains(testToken)));
      },
    );
  });
}
