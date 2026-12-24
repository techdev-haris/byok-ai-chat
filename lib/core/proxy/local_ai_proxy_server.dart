import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../features/providers/data/provider_repository.dart';
import '../models/models.dart';
import '../network/ai_client_exception.dart';
import '../network/ai_client_service.dart';
import '../network/ai_payload_mapper.dart';
import '../network/sse_transformer.dart';
import '../storage/secure_key_repository.dart';
import 'proxy_protocol_codec.dart';

/// Loopback-only (`127.0.0.1`) multi-protocol AI proxy server exposing all
/// configured providers to desktop tools such as VS Code, Codex, OpenCode,
/// and other OpenAI-compatible clients.
///
/// Same-protocol routes (`chat -> openaiCompatible`, `responses ->
/// openaiResponses`, `messages -> anthropic`) use lossless pass-through so
/// tool calls, reasoning streams, and usage metadata are preserved verbatim.
/// Cross-protocol routes translate messages, vision attachments, tools, and
/// streaming/non-streaming responses across all 4 supported API formats.
class LocalAiProxyServer {
  LocalAiProxyServer({
    required ProviderRepository providerRepository,
    required SecureKeyRepository secureKeyRepository,
    required String proxyKeyRef,
    AiClientService? aiClient,
    Dio? dio,
    this.port = 0,
    this.requireAuth = true,
  })  : _providerRepository = providerRepository,
        _secureKeyRepository = secureKeyRepository,
        _proxyKeyRef = proxyKeyRef,
        _ownsDio = dio == null,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 30),
                sendTimeout: const Duration(seconds: 120),
                receiveTimeout: const Duration(seconds: 300),
              ),
            ),
        // Retained for backward constructor compatibility with callers.
        _aiClient = aiClient;

  final ProviderRepository _providerRepository;
  final SecureKeyRepository _secureKeyRepository;
  final String _proxyKeyRef;
  final bool _ownsDio;
  final Dio _dio;
  // ignore: unused_field
  final AiClientService? _aiClient;

  final int port;
  final bool requireAuth;

  HttpServer? _server;
  int _idCounter = 0;

  bool get isRunning => _server != null;
  int? get boundPort => _server?.port;
  String? get baseUrl =>
      _server == null ? null : 'http://127.0.0.1:${_server!.port}/v1';

  /// Normalizes a provider display name into a clean lowercase routing alias.
  static String normalizeAlias(String raw, {String fallbackId = 'provider'}) {
    final String normalized = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (normalized.isNotEmpty) {
      return normalized;
    }
    final String fallback = fallbackId
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return fallback.isNotEmpty ? fallback : 'provider';
  }

  /// Returns the routing alias for [provider].
  static String aliasForProvider(AiProvider provider) =>
      normalizeAlias(provider.name, fallbackId: provider.id);

  /// Returns the canonical `<provider-alias>/<model-id>` identifier.
  static String namespacedModelId(AiProvider provider, String modelId) =>
      '${aliasForProvider(provider)}/${modelId.trim()}';

  Future<void> start() async {
    if (_server != null) return;
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
    );
    _server = server;
    unawaited(_serve(server));
  }

  Future<void> close({bool force = false}) async {
    final HttpServer? server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: force);
    }
    if (_ownsDio) {
      _dio.close(force: force);
    }
  }

  Future<void> _serve(HttpServer server) async {
    await for (final HttpRequest request in server) {
      unawaited(_handleRequest(request));
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    _applyCorsHeaders(request.response);

    try {
      if (request.method == 'OPTIONS') {
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
        return;
      }

      final String path = _normalizePath(request.uri.path);

      if (request.method == 'GET' && path == '/health') {
        final List<AiProvider> providers =
            await _providerRepository.getAllProviders();
        int modelCount = 0;
        for (final AiProvider provider in providers) {
          final List<AiModel> models =
              await _providerRepository.getModelsForProvider(provider.id);
          modelCount += models.length;
        }
        await _sendJson(request.response, HttpStatus.ok, <String, Object?>{
          'status': 'ok',
          'port': boundPort,
          'providers': providers.length,
          'models': modelCount,
        });
        return;
      }

      if (requireAuth && !await _isAuthorized(request)) {
        await _sendError(
          request.response,
          HttpStatus.unauthorized,
          'authentication_error',
          'Missing or invalid proxy API key.',
        );
        return;
      }

      if (request.method == 'GET' &&
          (path == '/v1/models' || path == '/models')) {
        await _handleModels(request);
      } else if (request.method == 'POST' &&
          (path == '/v1/chat/completions' || path == '/chat/completions')) {
        await _handleChatCompletions(request);
      } else if (request.method == 'POST' &&
          (path == '/v1/responses' || path == '/responses')) {
        await _handleResponses(request);
      } else if (request.method == 'POST' &&
          (path == '/v1/messages' || path == '/messages')) {
        await _handleAnthropicMessages(request);
      } else {
        await _sendError(
          request.response,
          HttpStatus.notFound,
          'not_found_error',
          'Route not found: ${request.method} $path',
        );
      }
    } on ProxyBadRequestException catch (error) {
      await _safeSendError(
        request.response,
        HttpStatus.badRequest,
        'invalid_request_error',
        error.message,
      );
    } on AiClientException catch (error) {
      await _safeSendError(
        request.response,
        error.statusCode ?? HttpStatus.badGateway,
        'provider_error',
        error.message,
        code: error.providerErrorCode,
      );
    } catch (_) {
      await _safeSendError(
        request.response,
        HttpStatus.internalServerError,
        'server_error',
        'The local proxy could not process the request.',
      );
    }
  }

  void _applyCorsHeaders(HttpResponse response) {
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set(
      'Access-Control-Allow-Headers',
      'Authorization, Content-Type, X-API-Key, API-Key, X-Goog-API-Key, '
          'Anthropic-Version, Anthropic-Beta',
    );
    response.headers.set(
      'Access-Control-Allow-Methods',
      'GET, POST, OPTIONS',
    );
  }

  Future<bool> _isAuthorized(HttpRequest request) async {
    final String? expected =
        (await _secureKeyRepository.readApiKey(_proxyKeyRef))?.trim();
    if (expected == null || expected.isEmpty) {
      return false;
    }

    final String? incoming = _extractIncomingKey(request.headers);
    if (incoming == null || incoming.isEmpty) {
      return false;
    }
    return _constantTimeEquals(incoming, expected);
  }

  String? _extractIncomingKey(HttpHeaders headers) {
    final String? auth = headers.value(HttpHeaders.authorizationHeader)?.trim();
    if (auth != null && auth.isNotEmpty) {
      if (auth.toLowerCase().startsWith('bearer ')) {
        return auth.substring(7).trim();
      }
      return auth;
    }
    for (final String headerName in const <String>[
      'x-api-key',
      'api-key',
      'x-goog-api-key',
    ]) {
      final String? value = headers.value(headerName)?.trim();
      if (value != null && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  Future<void> _handleModels(HttpRequest request) async {
    final List<AiProvider> providers =
        await _providerRepository.getAllProviders();
    final Map<String, List<AiModel>> modelsByProvider =
        <String, List<AiModel>>{};
    final Map<String, int> rawModelCounts = <String, int>{};

    for (final AiProvider provider in providers) {
      final List<AiModel> models =
          await _providerRepository.getModelsForProvider(provider.id);
      modelsByProvider[provider.id] = models;
      for (final AiModel model in models) {
        final String id = model.modelId.trim();
        if (id.isNotEmpty) {
          rawModelCounts[id] = (rawModelCounts[id] ?? 0) + 1;
        }
      }
    }

    final List<Map<String, Object?>> entries = <Map<String, Object?>>[];
    final Set<String> seenIds = <String>{};

    for (final AiProvider provider in providers) {
      final String alias = aliasForProvider(provider);
      final int created = provider.createdAt.millisecondsSinceEpoch ~/ 1000;
      final List<AiModel> models =
          modelsByProvider[provider.id] ?? const <AiModel>[];

      for (final AiModel model in models) {
        final String rawId = model.modelId.trim();
        if (rawId.isEmpty) continue;

        final String namespaced = '$alias/$rawId';
        if (seenIds.add(namespaced)) {
          entries.add(<String, Object?>{
            'id': namespaced,
            'object': 'model',
            'created': created,
            'owned_by': alias,
          });
        }
        if (rawModelCounts[rawId] == 1 && seenIds.add(rawId)) {
          entries.add(<String, Object?>{
            'id': rawId,
            'object': 'model',
            'created': created,
            'owned_by': alias,
          });
        }
      }
    }

    await _sendJson(request.response, HttpStatus.ok, <String, Object?>{
      'object': 'list',
      'data': entries,
    });
  }

  Future<void> _handleChatCompletions(HttpRequest request) async {
    final Map<String, dynamic> body = await _readJsonObject(request);
    final String requestedModel = _requireModel(body);
    final _ResolvedModel resolved = await _resolveModel(requestedModel);

    // Same-protocol lossless pass-through for OpenAI-compatible upstreams.
    if (resolved.provider.apiFormat == ApiFormat.openaiCompatible) {
      final Map<String, dynamic> forwardBody = Map<String, dynamic>.from(body)
        ..['model'] = resolved.modelId;
      await _forwardPassThrough(
        response: request.response,
        provider: resolved.provider,
        modelId: resolved.modelId,
        body: forwardBody,
        acceptEventStream: forwardBody['stream'] == true,
      );
      return;
    }

    final NormalizedProxyRequest normalized =
        ProxyProtocolCodec.parseOpenAiChat(body, resolved.modelId);
    final Stream<ProxyStreamEvent> events = _executeUpstreamNormalized(
      provider: resolved.provider,
      request: normalized,
    );
    await _emitOpenAiChat(
      response: request.response,
      modelLabel: requestedModel,
      stream: normalized.stream,
      events: events,
    );
  }

  Future<void> _handleResponses(HttpRequest request) async {
    final Map<String, dynamic> body = await _readJsonObject(request);
    final String requestedModel = _requireModel(body);
    final _ResolvedModel resolved = await _resolveModel(requestedModel);

    // Same-protocol lossless pass-through for OpenAI Responses upstreams.
    if (resolved.provider.apiFormat == ApiFormat.openaiResponses) {
      final Map<String, dynamic> forwardBody = Map<String, dynamic>.from(body)
        ..['model'] = resolved.modelId
        ..putIfAbsent('store', () => false);
      if (AiPayloadMapper.isReasoningModelId(resolved.modelId)) {
        forwardBody.remove('temperature');
        forwardBody.remove('top_p');
      }
      await _forwardPassThrough(
        response: request.response,
        provider: resolved.provider,
        modelId: resolved.modelId,
        body: forwardBody,
        acceptEventStream: forwardBody['stream'] == true,
      );
      return;
    }

    final NormalizedProxyRequest normalized =
        ProxyProtocolCodec.parseOpenAiResponses(body, resolved.modelId);
    final Stream<ProxyStreamEvent> events = _executeUpstreamNormalized(
      provider: resolved.provider,
      request: normalized,
    );
    await _emitOpenAiResponses(
      response: request.response,
      modelLabel: requestedModel,
      stream: normalized.stream,
      events: events,
    );
  }

  Future<void> _handleAnthropicMessages(HttpRequest request) async {
    final Map<String, dynamic> body = await _readJsonObject(request);
    final String requestedModel = _requireModel(body);
    final _ResolvedModel resolved = await _resolveModel(requestedModel);

    // Same-protocol lossless pass-through for Anthropic upstreams.
    if (resolved.provider.apiFormat == ApiFormat.anthropic) {
      final Map<String, dynamic> forwardBody = Map<String, dynamic>.from(body)
        ..['model'] = resolved.modelId;
      final String? betaHeader = request.headers.value('anthropic-beta');
      await _forwardPassThrough(
        response: request.response,
        provider: resolved.provider,
        modelId: resolved.modelId,
        body: forwardBody,
        acceptEventStream: forwardBody['stream'] == true,
        extraHeaders: betaHeader != null && betaHeader.trim().isNotEmpty
            ? <String, String>{'anthropic-beta': betaHeader.trim()}
            : null,
        anthropicErrorEnvelope: true,
      );
      return;
    }

    final NormalizedProxyRequest normalized =
        ProxyProtocolCodec.parseAnthropicMessages(body, resolved.modelId);
    final Stream<ProxyStreamEvent> events = _executeUpstreamNormalized(
      provider: resolved.provider,
      request: normalized,
    );
    await _emitAnthropicMessages(
      response: request.response,
      modelLabel: requestedModel,
      stream: normalized.stream,
      events: events,
    );
  }

  Future<void> _forwardPassThrough({
    required HttpResponse response,
    required AiProvider provider,
    required String modelId,
    required Map<String, dynamic> body,
    required bool acceptEventStream,
    Map<String, String>? extraHeaders,
    bool anthropicErrorEnvelope = false,
  }) async {
    final String? apiKey = await _resolveProviderApiKey(provider);
    final String endpoint = AiPayloadMapper.buildChatEndpoint(
      provider: provider,
      modelId: modelId,
    );
    final Map<String, String> headers = <String, String>{
      ...AiPayloadMapper.buildHeaders(
        format: provider.apiFormat,
        apiKey: apiKey,
        acceptEventStream: acceptEventStream,
      ),
      if (extraHeaders != null) ...extraHeaders,
    };

    final Response<ResponseBody> upstream;
    try {
      upstream = await _dio.post<ResponseBody>(
        endpoint,
        data: body,
        options: Options(
          headers: headers,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (error) {
      final AiClientException mapped = AiClientException.fromDioException(error);
      await _sendError(
        response,
        mapped.statusCode ?? HttpStatus.badGateway,
        'upstream_connection_error',
        mapped.message,
        anthropicEnvelope: anthropicErrorEnvelope,
      );
      return;
    }

    final int statusCode = upstream.statusCode ?? HttpStatus.badGateway;
    final ResponseBody? upstreamBody = upstream.data;
    if (upstreamBody == null) {
      await _sendError(
        response,
        HttpStatus.badGateway,
        'upstream_error',
        'Upstream provider returned an empty response.',
        anthropicEnvelope: anthropicErrorEnvelope,
      );
      return;
    }

    if (statusCode >= 400) {
      final String rawError = await readResponseBodyAsString(upstreamBody);
      final ExtractedProviderError extracted =
          AiPayloadMapper.extractErrorFromBody(rawError);
      final String message = AiClientException.sanitizeMessage(
        extracted.message ?? 'Upstream provider returned HTTP $statusCode.',
      );
      await _sendError(
        response,
        statusCode,
        'upstream_error',
        message,
        code: extracted.code,
        anthropicEnvelope: anthropicErrorEnvelope,
      );
      return;
    }

    final String contentType =
        upstream.headers.value(Headers.contentTypeHeader) ??
            (acceptEventStream
                ? 'text/event-stream; charset=utf-8'
                : 'application/json; charset=utf-8');
    final bool isSse = contentType.toLowerCase().contains('text/event-stream');

    response.statusCode = statusCode;
    response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    if (isSse) {
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      response.headers.set('X-Accel-Buffering', 'no');
      response.bufferOutput = false;
    }

    await for (final Uint8List chunk in upstreamBody.stream) {
      response.add(chunk);
      if (isSse) {
        await response.flush();
      }
    }
    await response.close();
  }

  Stream<ProxyStreamEvent> _executeUpstreamNormalized({
    required AiProvider provider,
    required NormalizedProxyRequest request,
  }) async* {
    final String? apiKey;
    try {
      apiKey = await _resolveProviderApiKey(provider);
    } on AiClientException catch (error) {
      yield ProxyUpstreamErrorEvent(
        message: error.message,
        statusCode: error.statusCode ?? HttpStatus.badRequest,
        errorType: 'configuration_error',
      );
      return;
    }

    final String endpoint = AiPayloadMapper.buildChatEndpoint(
      provider: provider,
      modelId: request.modelId,
    );
    final Map<String, String> headers = AiPayloadMapper.buildHeaders(
      format: provider.apiFormat,
      apiKey: apiKey,
      acceptEventStream: true,
    );
    final Map<String, dynamic> body = switch (provider.apiFormat) {
      ApiFormat.openaiCompatible =>
        ProxyProtocolCodec.buildOpenAiChatUpstreamBody(request),
      ApiFormat.openaiResponses =>
        ProxyProtocolCodec.buildOpenAiResponsesUpstreamBody(request),
      ApiFormat.anthropic =>
        ProxyProtocolCodec.buildAnthropicUpstreamBody(request),
      ApiFormat.gemini => ProxyProtocolCodec.buildGeminiUpstreamBody(request),
    };

    final Response<ResponseBody> upstream;
    try {
      upstream = await _dio.post<ResponseBody>(
        endpoint,
        data: body,
        options: Options(
          headers: headers,
          responseType: ResponseType.stream,
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (error) {
      final AiClientException mapped = AiClientException.fromDioException(error);
      yield ProxyUpstreamErrorEvent(
        message: mapped.message,
        statusCode: mapped.statusCode ?? HttpStatus.badGateway,
        errorType: 'upstream_connection_error',
      );
      return;
    }

    final int statusCode = upstream.statusCode ?? HttpStatus.badGateway;
    final ResponseBody? upstreamBody = upstream.data;
    if (upstreamBody == null) {
      yield const ProxyUpstreamErrorEvent(
        message: 'Upstream provider returned an empty response.',
      );
      return;
    }

    if (statusCode >= 400) {
      final String rawError = await readResponseBodyAsString(upstreamBody);
      final ExtractedProviderError extracted =
          AiPayloadMapper.extractErrorFromBody(rawError);
      yield ProxyUpstreamErrorEvent(
        message: AiClientException.sanitizeMessage(
          extracted.message ?? 'Upstream provider returned HTTP $statusCode.',
        ),
        statusCode: statusCode,
        errorCode: extracted.code,
      );
      return;
    }

    final String contentType =
        (upstream.headers.value(Headers.contentTypeHeader) ?? '').toLowerCase();
    final UpstreamSseParseState parseState = UpstreamSseParseState();

    // Some gateways ignore `stream: true` and reply with a single JSON object.
    if (contentType.contains('application/json') &&
        !contentType.contains('event-stream')) {
      final String rawJson = await readResponseBodyAsString(upstreamBody);
      final List<ProxyStreamEvent> events = _parseNonStreamingJsonFallback(
        format: provider.apiFormat,
        rawJson: rawJson,
        state: parseState,
      );
      for (final ProxyStreamEvent event in events) {
        yield event;
      }
      return;
    }

    await for (final SseEvent sse in parseSseByteStream(upstreamBody.stream)) {
      final List<ProxyStreamEvent> events =
          ProxyProtocolCodec.parseUpstreamSseEvent(
        format: provider.apiFormat,
        event: sse,
        state: parseState,
      );
      bool stop = false;
      for (final ProxyStreamEvent event in events) {
        yield event;
        if (event is ProxyUpstreamErrorEvent ||
            (event is ProxyFinishEvent && event.isDone)) {
          stop = true;
        }
      }
      if (stop) break;
    }
  }

  List<ProxyStreamEvent> _parseNonStreamingJsonFallback({
    required ApiFormat format,
    required String rawJson,
    required UpstreamSseParseState state,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return const <ProxyStreamEvent>[
        ProxyUpstreamErrorEvent(
          message: 'Upstream provider returned unreadable JSON.',
        ),
      ];
    }
    if (decoded is! Map<Object?, Object?>) {
      return const <ProxyStreamEvent>[];
    }
    final Map<String, dynamic> map = _toStringKeyMap(decoded);

    if (format == ApiFormat.openaiResponses) {
      final List<ProxyStreamEvent> out = <ProxyStreamEvent>[];
      final Object? outputText = map['output_text'];
      if (outputText is String && outputText.isNotEmpty) {
        out.add(ProxyTextDeltaEvent(outputText));
      } else if (map['output'] is List<Object?>) {
        for (final Object? item in map['output'] as List<Object?>) {
          if (item is! Map<Object?, Object?>) continue;
          final Map<String, dynamic> itemMap = _toStringKeyMap(item);
          if (itemMap['type'] == 'function_call') {
            final int idx = state.nextToolIndex++;
            state.sawToolCall = true;
            out.add(
              ProxyToolCallDeltaEvent(
                index: idx,
                id: itemMap['call_id']?.toString() ?? itemMap['id']?.toString(),
                name: itemMap['name']?.toString(),
                argumentsDelta: itemMap['arguments']?.toString() ?? '{}',
              ),
            );
          } else if (itemMap['content'] is List<Object?>) {
            for (final Object? part in itemMap['content'] as List<Object?>) {
              if (part is Map<Object?, Object?> && part['text'] is String) {
                out.add(ProxyTextDeltaEvent(part['text'] as String));
              }
            }
          }
        }
      }
      out.add(
        ProxyFinishEvent(
          finishReason: state.sawToolCall ? 'tool_calls' : 'stop',
          isDone: true,
        ),
      );
      return out;
    }

    if (format == ApiFormat.anthropic && map['content'] is List<Object?>) {
      final List<ProxyStreamEvent> out = <ProxyStreamEvent>[];
      for (final Object? block in map['content'] as List<Object?>) {
        if (block is! Map<Object?, Object?>) continue;
        final Map<String, dynamic> b = _toStringKeyMap(block);
        if (b['type'] == 'text' && b['text'] is String) {
          out.add(ProxyTextDeltaEvent(b['text'] as String));
        } else if (b['type'] == 'tool_use') {
          final int idx = state.nextToolIndex++;
          state.sawToolCall = true;
          out.add(
            ProxyToolCallDeltaEvent(
              index: idx,
              id: b['id']?.toString() ?? 'call_$idx',
              name: b['name']?.toString() ?? 'tool',
              argumentsDelta: jsonEncode(b['input'] ?? const <String, dynamic>{}),
            ),
          );
        }
      }
      out.add(
        ProxyFinishEvent(
          finishReason: state.sawToolCall ? 'tool_calls' : 'stop',
          isDone: true,
        ),
      );
      return out;
    }

    return ProxyProtocolCodec.parseUpstreamSseEvent(
      format: format,
      event: SseEvent(data: rawJson),
      state: state,
    );
  }

  Future<void> _emitOpenAiChat({
    required HttpResponse response,
    required String modelLabel,
    required bool stream,
    required Stream<ProxyStreamEvent> events,
  }) async {
    final String id = _nextId('chatcmpl');
    final int created = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    if (!stream) {
      final _CollectedCompletion collected = await _collectCompletion(events);
      if (collected.error != null) {
        await _sendError(
          response,
          collected.error!.statusCode,
          collected.error!.errorType,
          collected.error!.message,
          code: collected.error!.errorCode,
        );
        return;
      }

      final Map<String, Object?> message = <String, Object?>{
        'role': 'assistant',
        'content': collected.text.isEmpty && collected.toolCalls.isNotEmpty
            ? null
            : collected.text,
        if (collected.reasoning.isNotEmpty)
          'reasoning_content': collected.reasoning,
        if (collected.toolCalls.isNotEmpty)
          'tool_calls': collected.toolCalls
              .map(
                (ProxyToolCall call) => <String, Object?>{
                  'id': call.id,
                  'type': 'function',
                  'function': <String, Object?>{
                    'name': call.name,
                    'arguments': call.arguments,
                  },
                },
              )
              .toList(growable: false),
      };

      await _sendJson(response, HttpStatus.ok, <String, Object?>{
        'id': id,
        'object': 'chat.completion',
        'created': created,
        'model': modelLabel,
        'choices': <Map<String, Object?>>[
          <String, Object?>{
            'index': 0,
            'message': message,
            'finish_reason': collected.resolvedFinishReason,
          },
        ],
        if (collected.hasUsage)
          'usage': <String, Object?>{
            'prompt_tokens': collected.inputTokens,
            'completion_tokens': collected.outputTokens,
            'total_tokens': collected.inputTokens + collected.outputTokens,
          },
      });
      return;
    }

    bool sseStarted = false;
    bool sentRole = false;
    String finishReason = 'stop';
    int? inputTokens;
    int? outputTokens;

    Future<void> ensureSseStarted() async {
      if (sseStarted) return;
      sseStarted = true;
      _startSse(response);
      if (!sentRole) {
        sentRole = true;
        await _writeSseData(response, <String, Object?>{
          'id': id,
          'object': 'chat.completion.chunk',
          'created': created,
          'model': modelLabel,
          'choices': <Map<String, Object?>>[
            <String, Object?>{
              'index': 0,
              'delta': const <String, Object?>{'role': 'assistant'},
              'finish_reason': null,
            },
          ],
        });
      }
    }

    await for (final ProxyStreamEvent event in events) {
      if (event is ProxyUpstreamErrorEvent) {
        if (!sseStarted) {
          await _sendError(
            response,
            event.statusCode,
            event.errorType,
            event.message,
            code: event.errorCode,
          );
          return;
        }
        await _writeSseData(response, <String, Object?>{
          'error': <String, Object?>{
            'message': event.message,
            'type': event.errorType,
            if (event.errorCode != null) 'code': event.errorCode,
          },
        });
        await _writeSseDone(response);
        await response.close();
        return;
      }

      if (event is ProxyTextDeltaEvent) {
        await ensureSseStarted();
        await _writeSseData(response, <String, Object?>{
          'id': id,
          'object': 'chat.completion.chunk',
          'created': created,
          'model': modelLabel,
          'choices': <Map<String, Object?>>[
            <String, Object?>{
              'index': 0,
              'delta': <String, Object?>{'content': event.text},
              'finish_reason': null,
            },
          ],
        });
      } else if (event is ProxyReasoningDeltaEvent) {
        await ensureSseStarted();
        await _writeSseData(response, <String, Object?>{
          'id': id,
          'object': 'chat.completion.chunk',
          'created': created,
          'model': modelLabel,
          'choices': <Map<String, Object?>>[
            <String, Object?>{
              'index': 0,
              'delta': <String, Object?>{'reasoning_content': event.text},
              'finish_reason': null,
            },
          ],
        });
      } else if (event is ProxyToolCallDeltaEvent) {
        await ensureSseStarted();
        finishReason = 'tool_calls';
        final Map<String, Object?> fnDelta = <String, Object?>{
          if (event.name != null) 'name': event.name,
          if (event.argumentsDelta != null) 'arguments': event.argumentsDelta,
        };
        await _writeSseData(response, <String, Object?>{
          'id': id,
          'object': 'chat.completion.chunk',
          'created': created,
          'model': modelLabel,
          'choices': <Map<String, Object?>>[
            <String, Object?>{
              'index': 0,
              'delta': <String, Object?>{
                'tool_calls': <Map<String, Object?>>[
                  <String, Object?>{
                    'index': event.index,
                    if (event.id != null) 'id': event.id,
                    if (event.id != null || event.name != null)
                      'type': 'function',
                    if (fnDelta.isNotEmpty) 'function': fnDelta,
                  },
                ],
              },
              'finish_reason': null,
            },
          ],
        });
      } else if (event is ProxyUsageEvent) {
        inputTokens = event.inputTokens;
        outputTokens = event.outputTokens;
      } else if (event is ProxyFinishEvent) {
        if (event.finishReason != null && event.finishReason!.isNotEmpty) {
          finishReason = event.finishReason!;
        }
      }
    }

    await ensureSseStarted();
    await _writeSseData(response, <String, Object?>{
      'id': id,
      'object': 'chat.completion.chunk',
      'created': created,
      'model': modelLabel,
      'choices': <Map<String, Object?>>[
        <String, Object?>{
          'index': 0,
          'delta': const <String, Object?>{},
          'finish_reason': finishReason,
        },
      ],
      if (inputTokens != null || outputTokens != null)
        'usage': <String, Object?>{
          'prompt_tokens': inputTokens ?? 0,
          'completion_tokens': outputTokens ?? 0,
          'total_tokens': (inputTokens ?? 0) + (outputTokens ?? 0),
        },
    });
    await _writeSseDone(response);
    await response.close();
  }

  Future<void> _emitOpenAiResponses({
    required HttpResponse response,
    required String modelLabel,
    required bool stream,
    required Stream<ProxyStreamEvent> events,
  }) async {
    final String responseId = _nextId('resp');
    final int createdAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    if (!stream) {
      final _CollectedCompletion collected = await _collectCompletion(events);
      if (collected.error != null) {
        await _sendError(
          response,
          collected.error!.statusCode,
          collected.error!.errorType,
          collected.error!.message,
          code: collected.error!.errorCode,
        );
        return;
      }

      await _sendJson(
        response,
        HttpStatus.ok,
        _buildResponsesObject(
          responseId: responseId,
          createdAt: createdAt,
          modelLabel: modelLabel,
          text: collected.text,
          toolCalls: collected.toolCalls,
          inputTokens: collected.inputTokens,
          outputTokens: collected.outputTokens,
          hasUsage: collected.hasUsage,
        ),
      );
      return;
    }

    bool sseStarted = false;
    final StringBuffer fullText = StringBuffer();
    final Map<int, _ToolCallAccumulator> toolAccumulators =
        <int, _ToolCallAccumulator>{};
    int inputTokens = 0;
    int outputTokens = 0;
    bool hasUsage = false;

    Future<void> ensureStarted() async {
      if (sseStarted) return;
      sseStarted = true;
      _startSse(response);
      await _writeSseEvent(response, 'response.created', <String, Object?>{
        'type': 'response.created',
        'response': <String, Object?>{
          'id': responseId,
          'object': 'response',
          'created_at': createdAt,
          'status': 'in_progress',
          'model': modelLabel,
          'output': const <Object?>[],
        },
      });
    }

    await for (final ProxyStreamEvent event in events) {
      if (event is ProxyUpstreamErrorEvent) {
        if (!sseStarted) {
          await _sendError(
            response,
            event.statusCode,
            event.errorType,
            event.message,
            code: event.errorCode,
          );
          return;
        }
        await _writeSseEvent(response, 'response.failed', <String, Object?>{
          'type': 'response.failed',
          'response': <String, Object?>{
            'id': responseId,
            'status': 'failed',
            'error': <String, Object?>{
              'message': event.message,
              'type': event.errorType,
            },
          },
        });
        await response.close();
        return;
      }

      if (event is ProxyTextDeltaEvent) {
        await ensureStarted();
        fullText.write(event.text);
        await _writeSseEvent(
          response,
          'response.output_text.delta',
          <String, Object?>{
            'type': 'response.output_text.delta',
            'response_id': responseId,
            'output_index': 0,
            'content_index': 0,
            'delta': event.text,
          },
        );
      } else if (event is ProxyToolCallDeltaEvent) {
        await ensureStarted();
        final bool isNew = !toolAccumulators.containsKey(event.index);
        final _ToolCallAccumulator acc = toolAccumulators.putIfAbsent(
          event.index,
          () => _ToolCallAccumulator(
            itemId: _nextId('fc'),
            callId: event.id ?? 'call_${event.index}',
            name: event.name ?? 'tool',
          ),
        );
        if (event.id != null && event.id!.isNotEmpty) {
          acc.callId = event.id!;
        }
        if (event.name != null && event.name!.isNotEmpty) {
          acc.name = event.name!;
        }
        if (isNew) {
          await _writeSseEvent(
            response,
            'response.output_item.added',
            <String, Object?>{
              'type': 'response.output_item.added',
              'output_index': event.index,
              'item': <String, Object?>{
                'id': acc.itemId,
                'type': 'function_call',
                'status': 'in_progress',
                'call_id': acc.callId,
                'name': acc.name,
                'arguments': '',
              },
            },
          );
        }
        if (event.argumentsDelta != null && event.argumentsDelta!.isNotEmpty) {
          acc.arguments.write(event.argumentsDelta!);
          await _writeSseEvent(
            response,
            'response.function_call_arguments.delta',
            <String, Object?>{
              'type': 'response.function_call_arguments.delta',
              'item_id': acc.itemId,
              'output_index': event.index,
              'delta': event.argumentsDelta!,
            },
          );
        }
      } else if (event is ProxyUsageEvent) {
        inputTokens = event.inputTokens;
        outputTokens = event.outputTokens;
        hasUsage = true;
      }
    }

    await ensureStarted();
    final List<int> sortedToolIndices = toolAccumulators.keys.toList()..sort();
    final List<ProxyToolCall> completedCalls = <ProxyToolCall>[];
    for (final int idx in sortedToolIndices) {
      final _ToolCallAccumulator acc = toolAccumulators[idx]!;
      final String args = acc.arguments.toString();
      completedCalls.add(
        ProxyToolCall(id: acc.callId, name: acc.name, arguments: args),
      );
      await _writeSseEvent(
        response,
        'response.output_item.done',
        <String, Object?>{
          'type': 'response.output_item.done',
          'output_index': idx,
          'item': <String, Object?>{
            'id': acc.itemId,
            'type': 'function_call',
            'status': 'completed',
            'call_id': acc.callId,
            'name': acc.name,
            'arguments': args,
          },
        },
      );
    }

    await _writeSseEvent(response, 'response.completed', <String, Object?>{
      'type': 'response.completed',
      'response': _buildResponsesObject(
        responseId: responseId,
        createdAt: createdAt,
        modelLabel: modelLabel,
        text: fullText.toString(),
        toolCalls: completedCalls,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        hasUsage: hasUsage,
      ),
    });
    await response.close();
  }

  Map<String, Object?> _buildResponsesObject({
    required String responseId,
    required int createdAt,
    required String modelLabel,
    required String text,
    required List<ProxyToolCall> toolCalls,
    required int inputTokens,
    required int outputTokens,
    required bool hasUsage,
  }) {
    final List<Map<String, Object?>> output = <Map<String, Object?>>[];
    if (text.isNotEmpty || toolCalls.isEmpty) {
      output.add(<String, Object?>{
        'id': _nextId('msg'),
        'type': 'message',
        'status': 'completed',
        'role': 'assistant',
        'content': <Map<String, Object?>>[
          <String, Object?>{
            'type': 'output_text',
            'text': text,
            'annotations': const <Object?>[],
          },
        ],
      });
    }
    for (final ProxyToolCall call in toolCalls) {
      output.add(<String, Object?>{
        'id': _nextId('fc'),
        'type': 'function_call',
        'status': 'completed',
        'call_id': call.id,
        'name': call.name,
        'arguments': call.arguments,
      });
    }

    return <String, Object?>{
      'id': responseId,
      'object': 'response',
      'created_at': createdAt,
      'status': 'completed',
      'model': modelLabel,
      'output': output,
      'output_text': text,
      if (hasUsage)
        'usage': <String, Object?>{
          'input_tokens': inputTokens,
          'output_tokens': outputTokens,
          'total_tokens': inputTokens + outputTokens,
        },
    };
  }

  Future<void> _emitAnthropicMessages({
    required HttpResponse response,
    required String modelLabel,
    required bool stream,
    required Stream<ProxyStreamEvent> events,
  }) async {
    final String msgId = _nextId('msg');
    final _CollectedCompletion collected = await _collectCompletion(events);
    if (collected.error != null) {
      await _sendError(
        response,
        collected.error!.statusCode,
        collected.error!.errorType,
        collected.error!.message,
        code: collected.error!.errorCode,
        anthropicEnvelope: true,
      );
      return;
    }

    final List<Map<String, Object?>> contentBlocks = <Map<String, Object?>>[];
    if (collected.text.isNotEmpty || collected.toolCalls.isEmpty) {
      contentBlocks.add(<String, Object?>{
        'type': 'text',
        'text': collected.text,
      });
    }
    for (final ProxyToolCall call in collected.toolCalls) {
      Object decodedInput = const <String, Object?>{};
      try {
        final Object? parsed = jsonDecode(call.arguments);
        if (parsed is Map<Object?, Object?>) {
          decodedInput = _toStringKeyMap(parsed);
        }
      } catch (_) {
        decodedInput = const <String, Object?>{};
      }
      contentBlocks.add(<String, Object?>{
        'type': 'tool_use',
        'id': call.id,
        'name': call.name,
        'input': decodedInput,
      });
    }

    final String stopReason = collected.toolCalls.isNotEmpty
        ? 'tool_use'
        : (collected.resolvedFinishReason == 'length'
            ? 'max_tokens'
            : 'end_turn');

    if (!stream) {
      await _sendJson(response, HttpStatus.ok, <String, Object?>{
        'id': msgId,
        'type': 'message',
        'role': 'assistant',
        'model': modelLabel,
        'content': contentBlocks,
        'stop_reason': stopReason,
        'usage': <String, Object?>{
          'input_tokens': collected.inputTokens,
          'output_tokens': collected.outputTokens,
        },
      });
      return;
    }

    _startSse(response);
    await _writeSseEvent(response, 'message_start', <String, Object?>{
      'type': 'message_start',
      'message': <String, Object?>{
        'id': msgId,
        'type': 'message',
        'role': 'assistant',
        'model': modelLabel,
        'content': const <Object?>[],
        'usage': <String, Object?>{
          'input_tokens': collected.inputTokens,
          'output_tokens': 0,
        },
      },
    });

    for (int i = 0; i < contentBlocks.length; i++) {
      final Map<String, Object?> block = contentBlocks[i];
      if (block['type'] == 'text') {
        await _writeSseEvent(
          response,
          'content_block_start',
          <String, Object?>{
            'type': 'content_block_start',
            'index': i,
            'content_block': const <String, Object?>{
              'type': 'text',
              'text': '',
            },
          },
        );
        final String text = block['text'] as String? ?? '';
        if (text.isNotEmpty) {
          await _writeSseEvent(
            response,
            'content_block_delta',
            <String, Object?>{
              'type': 'content_block_delta',
              'index': i,
              'delta': <String, Object?>{'type': 'text_delta', 'text': text},
            },
          );
        }
      } else {
        await _writeSseEvent(
          response,
          'content_block_start',
          <String, Object?>{
            'type': 'content_block_start',
            'index': i,
            'content_block': <String, Object?>{
              'type': 'tool_use',
              'id': block['id'],
              'name': block['name'],
              'input': const <String, Object?>{},
            },
          },
        );
        await _writeSseEvent(
          response,
          'content_block_delta',
          <String, Object?>{
            'type': 'content_block_delta',
            'index': i,
            'delta': <String, Object?>{
              'type': 'input_json_delta',
              'partial_json': jsonEncode(block['input']),
            },
          },
        );
      }
      await _writeSseEvent(response, 'content_block_stop', <String, Object?>{
        'type': 'content_block_stop',
        'index': i,
      });
    }

    await _writeSseEvent(response, 'message_delta', <String, Object?>{
      'type': 'message_delta',
      'delta': <String, Object?>{'stop_reason': stopReason},
      'usage': <String, Object?>{'output_tokens': collected.outputTokens},
    });
    await _writeSseEvent(
      response,
      'message_stop',
      const <String, Object?>{'type': 'message_stop'},
    );
    await response.close();
  }

  Future<_CollectedCompletion> _collectCompletion(
    Stream<ProxyStreamEvent> events,
  ) async {
    final StringBuffer text = StringBuffer();
    final StringBuffer reasoning = StringBuffer();
    final Map<int, _ToolCallAccumulator> tools = <int, _ToolCallAccumulator>{};
    String? finishReason;
    int inputTokens = 0;
    int outputTokens = 0;
    bool hasUsage = false;

    await for (final ProxyStreamEvent event in events) {
      if (event is ProxyUpstreamErrorEvent) {
        return _CollectedCompletion(error: event);
      }
      if (event is ProxyTextDeltaEvent) {
        text.write(event.text);
      } else if (event is ProxyReasoningDeltaEvent) {
        reasoning.write(event.text);
      } else if (event is ProxyToolCallDeltaEvent) {
        final _ToolCallAccumulator acc = tools.putIfAbsent(
          event.index,
          () => _ToolCallAccumulator(
            itemId: _nextId('fc'),
            callId: event.id ?? 'call_${event.index}',
            name: event.name ?? 'tool',
          ),
        );
        if (event.id != null && event.id!.isNotEmpty) {
          acc.callId = event.id!;
        }
        if (event.name != null && event.name!.isNotEmpty) {
          acc.name = event.name!;
        }
        if (event.argumentsDelta != null) {
          acc.arguments.write(event.argumentsDelta!);
        }
      } else if (event is ProxyUsageEvent) {
        inputTokens = event.inputTokens;
        outputTokens = event.outputTokens;
        hasUsage = true;
      } else if (event is ProxyFinishEvent && event.finishReason != null) {
        finishReason = event.finishReason;
      }
    }

    final List<int> indices = tools.keys.toList()..sort();
    final List<ProxyToolCall> calls = indices
        .map(
          (int idx) => ProxyToolCall(
            id: tools[idx]!.callId,
            name: tools[idx]!.name,
            arguments: tools[idx]!.arguments.toString(),
          ),
        )
        .toList(growable: false);

    return _CollectedCompletion(
      text: text.toString(),
      reasoning: reasoning.toString(),
      toolCalls: calls,
      finishReason: finishReason,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      hasUsage: hasUsage,
    );
  }

  Future<String?> _resolveProviderApiKey(AiProvider provider) async {
    final Uri? uri = Uri.tryParse(
      AiPayloadMapper.normalizeBaseUrl(provider.baseUrl),
    );
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw AiClientException(
        type: AiErrorType.badRequest,
        statusCode: HttpStatus.badRequest,
        message: 'Invalid Base URL configured for ${provider.name}.',
      );
    }

    String? resolved;
    final String keyRef = provider.apiKeyRef.trim();
    if (keyRef.isNotEmpty) {
      resolved = (await _secureKeyRepository.readApiKey(keyRef))?.trim();
    }

    final bool hasKey = resolved != null && resolved.isNotEmpty;
    final bool requiresKey = switch (provider.apiFormat) {
      ApiFormat.openaiCompatible || ApiFormat.openaiResponses => false,
      ApiFormat.gemini || ApiFormat.anthropic => true,
    };

    if (requiresKey && !hasKey) {
      throw AiClientException(
        type: AiErrorType.missingApiKey,
        statusCode: HttpStatus.badRequest,
        message: 'API key is missing for ${provider.name}.',
      );
    }
    return hasKey ? resolved : null;
  }

  Future<_ResolvedModel> _resolveModel(String requestedRaw) async {
    final String requested = requestedRaw.trim();
    if (requested.isEmpty) {
      throw const ProxyBadRequestException(
        'model must be a non-empty string.',
      );
    }

    final List<AiProvider> providers =
        await _providerRepository.getAllProviders();
    if (providers.isEmpty) {
      throw const ProxyBadRequestException(
        'No AI providers are configured yet. Add a provider first.',
      );
    }

    // 1. Match `<provider-alias>/<model-id>` or `<provider-alias>:<model-id>`
    //    only when the prefix actually matches a configured provider alias.
    //    This avoids breaking raw model IDs that contain `/` or `:`.
    final List<_AliasedProvider> aliased = providers
        .map((AiProvider p) => _AliasedProvider(p, aliasForProvider(p)))
        .toList()
      ..sort(
        (_AliasedProvider a, _AliasedProvider b) =>
            b.alias.length.compareTo(a.alias.length),
      );

    final String lowerRequested = requested.toLowerCase();
    for (final _AliasedProvider entry in aliased) {
      final String slashPrefix = '${entry.alias}/';
      final String colonPrefix = '${entry.alias}:';
      if (lowerRequested.startsWith(slashPrefix)) {
        final String stripped = requested.substring(slashPrefix.length).trim();
        if (stripped.isNotEmpty) {
          return _ResolvedModel(entry.provider, stripped);
        }
      } else if (lowerRequested.startsWith(colonPrefix)) {
        final String stripped = requested.substring(colonPrefix.length).trim();
        if (stripped.isNotEmpty) {
          return _ResolvedModel(entry.provider, stripped);
        }
      }
    }

    // 2. Match raw model ID against cached provider catalogs.
    final List<AiProvider> catalogMatches = <AiProvider>[];
    for (final AiProvider provider in providers) {
      final List<AiModel> models =
          await _providerRepository.getModelsForProvider(provider.id);
      if (models.any((AiModel m) => m.modelId == requested)) {
        catalogMatches.add(provider);
      }
    }
    if (catalogMatches.length == 1) {
      return _ResolvedModel(catalogMatches.single, requested);
    }
    if (catalogMatches.length > 1) {
      for (final AiProvider match in catalogMatches) {
        if (match.isDefault) {
          return _ResolvedModel(match, requested);
        }
      }
      throw ProxyBadRequestException(
        'Model "$requested" matches multiple providers; prefix it with '
        '<provider-alias>/$requested.',
      );
    }

    // 3. Fallback to default provider (or the only configured provider).
    final AiProvider? fallback =
        await _providerRepository.getDefaultProvider() ??
            (providers.length == 1 ? providers.first : null);
    if (fallback == null) {
      throw ProxyBadRequestException(
        'No default provider is configured for "$requested". Prefix the model '
        'with <provider-alias>/ or mark a default provider.',
      );
    }
    return _ResolvedModel(fallback, requested);
  }

  Future<Map<String, dynamic>> _readJsonObject(HttpRequest request) async {
    final String raw = await utf8.decoder.bind(request).join();
    if (raw.trim().isEmpty) {
      throw const ProxyBadRequestException('Request body must be valid JSON.');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const ProxyBadRequestException('Request body must be valid JSON.');
    }
    if (decoded is! Map<Object?, Object?>) {
      throw const ProxyBadRequestException(
        'Request body must be a JSON object.',
      );
    }
    return _toStringKeyMap(decoded);
  }

  String _requireModel(Map<String, dynamic> body) {
    final Object? model = body['model'];
    if (model is! String || model.trim().isEmpty) {
      throw const ProxyBadRequestException(
        'model must be a non-empty string.',
      );
    }
    return model.trim();
  }

  void _startSse(HttpResponse response) {
    response.statusCode = HttpStatus.ok;
    response.headers.set(
      HttpHeaders.contentTypeHeader,
      'text/event-stream; charset=utf-8',
    );
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    response.headers.set('X-Accel-Buffering', 'no');
    response.bufferOutput = false;
  }

  Future<void> _writeSseData(
    HttpResponse response,
    Map<String, Object?> payload,
  ) async {
    response.write('data: ${jsonEncode(payload)}\n\n');
    await response.flush();
  }

  Future<void> _writeSseEvent(
    HttpResponse response,
    String eventName,
    Map<String, Object?> payload,
  ) async {
    response.write('event: $eventName\ndata: ${jsonEncode(payload)}\n\n');
    await response.flush();
  }

  Future<void> _writeSseDone(HttpResponse response) async {
    response.write('data: [DONE]\n\n');
    await response.flush();
  }

  Future<void> _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, Object?> payload,
  ) async {
    response.statusCode = statusCode;
    response.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/json; charset=utf-8',
    );
    response.write(jsonEncode(payload));
    await response.close();
  }

  Future<void> _sendError(
    HttpResponse response,
    int statusCode,
    String type,
    String message, {
    String? code,
    bool anthropicEnvelope = false,
  }) async {
    final String safeMessage = AiClientException.sanitizeMessage(message);
    if (anthropicEnvelope) {
      await _sendJson(response, statusCode, <String, Object?>{
        'type': 'error',
        'error': <String, Object?>{
          'type': type,
          'message': safeMessage,
        },
      });
      return;
    }
    await _sendJson(response, statusCode, <String, Object?>{
      'error': <String, Object?>{
        'message': safeMessage,
        'type': type,
        if (code != null) 'code': code,
      },
    });
  }

  Future<void> _safeSendError(
    HttpResponse response,
    int statusCode,
    String type,
    String message, {
    String? code,
  }) async {
    try {
      await _sendError(response, statusCode, type, message, code: code);
    } catch (_) {
      // Response headers may already be committed while streaming.
    }
  }

  String _nextId(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${++_idCounter}';

  String _normalizePath(String path) =>
      path.length > 1 && path.endsWith('/')
          ? path.substring(0, path.length - 1)
          : path;

  bool _constantTimeEquals(String a, String b) {
    final List<int> left = utf8.encode(a);
    final List<int> right = utf8.encode(b);
    if (left.length != right.length) return false;
    int diff = 0;
    for (int i = 0; i < left.length; i++) {
      diff |= left[i] ^ right[i];
    }
    return diff == 0;
  }

  Map<String, dynamic> _toStringKeyMap(Map<Object?, Object?> source) {
    final Map<String, dynamic> out = <String, dynamic>{};
    for (final MapEntry<Object?, Object?> entry in source.entries) {
      if (entry.key != null) {
        out[entry.key.toString()] = entry.value;
      }
    }
    return out;
  }
}

class _AliasedProvider {
  const _AliasedProvider(this.provider, this.alias);

  final AiProvider provider;
  final String alias;
}

class _ResolvedModel {
  const _ResolvedModel(this.provider, this.modelId);

  final AiProvider provider;
  final String modelId;
}

class _ToolCallAccumulator {
  _ToolCallAccumulator({
    required this.itemId,
    required this.callId,
    required this.name,
  });

  final String itemId;
  String callId;
  String name;
  final StringBuffer arguments = StringBuffer();
}

class _CollectedCompletion {
  const _CollectedCompletion({
    this.text = '',
    this.reasoning = '',
    this.toolCalls = const <ProxyToolCall>[],
    this.finishReason,
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.hasUsage = false,
    this.error,
  });

  final String text;
  final String reasoning;
  final List<ProxyToolCall> toolCalls;
  final String? finishReason;
  final int inputTokens;
  final int outputTokens;
  final bool hasUsage;
  final ProxyUpstreamErrorEvent? error;

  String get resolvedFinishReason {
    if (toolCalls.isNotEmpty) return 'tool_calls';
    return finishReason ?? 'stop';
  }
}
