import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/models.dart';
import '../network/ai_client_service.dart';
import '../network/ai_stream_event.dart';
import '../storage/secure_key_repository.dart';
import '../../features/providers/data/provider_repository.dart';

/// A loopback-only OpenAI-compatible proxy backed by the app's configured
/// providers and their cached model catalogs.
///
/// [proxyKeyRef] must point to the local proxy key stored in
/// [secureKeyRepository]. Provider credentials are resolved by [aiClient].
class LocalAiProxyServer {
  LocalAiProxyServer({
    required AiClientService aiClient,
    required ProviderRepository providerRepository,
    required SecureKeyRepository secureKeyRepository,
    required String proxyKeyRef,
    this.port = 0,
  })  : _aiClient = aiClient,
        _providerRepository = providerRepository,
        _secureKeyRepository = secureKeyRepository,
        _proxyKeyRef = proxyKeyRef;

  final AiClientService _aiClient;
  final ProviderRepository _providerRepository;
  final SecureKeyRepository _secureKeyRepository;
  final String _proxyKeyRef;
  final int port;

  HttpServer? _server;

  /// The bound port, including the ephemeral port chosen when [port] is zero.
  int? get boundPort => _server?.port;

  /// Starts the server on IPv4 loopback only.
  Future<void> start() async {
    if (_server != null) return;
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
      shared: false,
    );
    _server = server;
    server.listen((HttpRequest request) {
      unawaited(_handle(request));
    });
  }

  /// Stops accepting requests and closes active connections.
  Future<void> close() async {
    final HttpServer? server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final String path = request.uri.path;
      if (path == '/health' && request.method == 'GET') {
        _json(request.response, HttpStatus.ok, <String, Object?>{'status': 'ok'});
        return;
      }
      if (!path.startsWith('/v1/')) {
        _error(request.response, HttpStatus.notFound, 'not_found', 'Route not found.');
        return;
      }
      if (!await _isAuthorized(request)) {
        _error(request.response, HttpStatus.unauthorized, 'authentication_error',
            'A valid bearer token is required.');
        return;
      }

      if (path == '/v1/models' && request.method == 'GET') {
        await _models(request.response);
      } else if (path == '/v1/chat/completions' && request.method == 'POST') {
        await _chatCompletions(request);
      } else if (path == '/v1/responses' && request.method == 'POST') {
        await _responses(request);
      } else {
        _error(request.response, HttpStatus.notFound, 'not_found', 'Route not found.');
      }
    } on _ProxyRequestException catch (error) {
      _error(request.response, error.status, error.code, error.message);
    } catch (_) {
      // Deliberately omit exception details: provider/network errors may carry
      // sensitive request or credential data.
      try {
        _error(request.response, HttpStatus.internalServerError, 'server_error',
            'The proxy could not process the request.');
      } catch (_) {
        // The response may already be streaming; no second error body is sent.
      }
    } finally {
      await request.response.close();
    }
  }

  Future<bool> _isAuthorized(HttpRequest request) async {
    final String? configuredKey =
        await _secureKeyRepository.readApiKey(_proxyKeyRef);
    final String authorization = request.headers.value(HttpHeaders.authorizationHeader) ?? '';
    const String prefix = 'Bearer ';
    if (configuredKey == null ||
        authorization.length < prefix.length ||
        authorization.substring(0, prefix.length).toLowerCase() != 'bearer ') {
      return false;
    }
    return _constantTimeEquals(authorization.substring(prefix.length), configuredKey);
  }

  bool _constantTimeEquals(String left, String right) {
    final List<int> a = utf8.encode(left);
    final List<int> b = utf8.encode(right);
    int difference = a.length ^ b.length;
    final int length = max(a.length, b.length);
    for (int i = 0; i < length; i++) {
      difference |= (i < a.length ? a[i] : 0) ^ (i < b.length ? b[i] : 0);
    }
    return difference == 0;
  }

  Future<void> _models(HttpResponse response) async {
    final List<AiProvider> providers = await _providerRepository.getAllProviders();
    final Map<String, List<AiModel>> catalogs = <String, List<AiModel>>{};
    for (final AiProvider provider in providers) {
      catalogs[provider.id] = await _providerRepository.getModelsForProvider(provider.id);
    }
    final Map<String, int> rawCounts = <String, int>{};
    for (final List<AiModel> models in catalogs.values) {
      for (final AiModel model in models) {
        rawCounts.update(model.modelId, (int count) => count + 1, ifAbsent: () => 1);
      }
    }
    final List<Map<String, Object?>> data = <Map<String, Object?>>[];
    for (final AiProvider provider in providers) {
      final String alias = _alias(provider.name);
      for (final AiModel model in catalogs[provider.id]!) {
        data.add(<String, Object?>{
          'id': '$alias/${model.modelId}',
          'object': 'model',
          'owned_by': alias,
        });
        if (rawCounts[model.modelId] == 1) {
          data.add(<String, Object?>{
            'id': model.modelId,
            'object': 'model',
            'owned_by': alias,
          });
        }
      }
    }
    _json(response, HttpStatus.ok, <String, Object?>{'object': 'list', 'data': data});
  }

  Future<void> _chatCompletions(HttpRequest request) async {
    final Map<String, Object?> body = await _readJsonBody(request);
    final String requestedModel = _requiredString(body['model'], 'model');
    final _ResolvedModel resolved = await _resolveModel(requestedModel);
    final AiChatRequest chat = _parseChatRequest(body, resolved.modelId);
    if (body['stream'] == false) {
      // The proxy core is stream-oriented; still return a valid completion
      // object when callers explicitly disable streaming.
      final String text = await _collectText(resolved.provider, chat);
      _json(request.response, HttpStatus.ok, _chatResponse(resolved.modelId, text));
      return;
    }
    request.response.statusCode = HttpStatus.ok;
    request.response.headers
      ..contentType = ContentType('text', 'event-stream', charset: 'utf-8')
      ..set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..set(HttpHeaders.connectionHeader, 'keep-alive');
    final String id = _responseId();
    _writeSse(request.response, <String, Object?>{
      'id': id,
      'object': 'chat.completion.chunk',
      'created': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'model': resolved.modelId,
      'choices': <Object?>[
        <String, Object?>{'index': 0, 'delta': <String, Object?>{'role': 'assistant'}, 'finish_reason': null},
      ],
    });
    String? failure;
    await for (final AiStreamEvent event in _aiClient.streamChat(
      provider: resolved.provider,
      request: chat,
    )) {
      if (event is AiStreamTokenEvent) {
        _writeSse(request.response, <String, Object?>{
          'id': id,
          'object': 'chat.completion.chunk',
          'created': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'model': resolved.modelId,
          'choices': <Object?>[
            <String, Object?>{'index': 0, 'delta': <String, Object?>{'content': event.text}, 'finish_reason': null},
          ],
        });
      } else if (event is AiStreamErrorEvent) {
        failure = event.error.message;
        break;
      }
    }
    if (failure != null) {
      _writeSse(request.response, <String, Object?>{
        'error': <String, Object?>{'message': 'The provider request failed.', 'type': 'server_error'},
      });
    } else {
      _writeSse(request.response, <String, Object?>{
        'id': id,
        'object': 'chat.completion.chunk',
        'created': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'model': resolved.modelId,
        'choices': <Object?>[
          <String, Object?>{'index': 0, 'delta': <String, Object?>{}, 'finish_reason': 'stop'},
        ],
      });
    }
    request.response.write('data: [DONE]\n\n');
  }

  Future<void> _responses(HttpRequest request) async {
    final Map<String, Object?> body = await _readJsonBody(request);
    final String requestedModel = _requiredString(body['model'], 'model');
    final _ResolvedModel resolved = await _resolveModel(requestedModel);
    final AiChatRequest chat = _parseResponsesRequest(body, resolved.modelId);
    request.response.statusCode = HttpStatus.ok;
    request.response.headers
      ..contentType = ContentType('text', 'event-stream', charset: 'utf-8')
      ..set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..set(HttpHeaders.connectionHeader, 'keep-alive');
    final String id = _responseId();
    final StringBuffer fullText = StringBuffer();
    await for (final AiStreamEvent event in _aiClient.streamChat(
      provider: resolved.provider,
      request: chat,
    )) {
      if (event is AiStreamTokenEvent) {
        fullText.write(event.text);
        _writeSse(request.response, <String, Object?>{
          'type': 'response.output_text.delta',
          'sequence_number': fullText.length,
          'item_id': '${id}_message',
          'output_index': 0,
          'content_index': 0,
          'delta': event.text,
        });
      } else if (event is AiStreamErrorEvent) {
        _writeSse(request.response, <String, Object?>{
          'type': 'error',
          'error': <String, Object?>{'message': 'The provider request failed.', 'type': 'server_error'},
        });
        request.response.write('data: [DONE]\n\n');
        return;
      }
    }
    final Map<String, Object?> responseObject = _responsesObject(
      id: id,
      model: resolved.modelId,
      text: fullText.toString(),
    );
    _writeSse(request.response, <String, Object?>{
      'type': 'response.completed',
      'response': responseObject,
    });
    request.response.write('data: [DONE]\n\n');
  }

  Future<String> _collectText(AiProvider provider, AiChatRequest request) async {
    final StringBuffer result = StringBuffer();
    await for (final AiStreamEvent event in _aiClient.streamChat(
      provider: provider,
      request: request,
    )) {
      if (event is AiStreamTokenEvent) result.write(event.text);
      if (event is AiStreamErrorEvent) {
        throw const _ProxyRequestException(
          HttpStatus.badGateway,
          'server_error',
          'The provider request failed.',
        );
      }
    }
    return result.toString();
  }

  Map<String, Object?> _chatResponse(String model, String text) => <String, Object?>{
        'id': _responseId(),
        'object': 'chat.completion',
        'created': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'model': model,
        'choices': <Object?>[
          <String, Object?>{
            'index': 0,
            'message': <String, Object?>{'role': 'assistant', 'content': text},
            'finish_reason': 'stop',
          },
        ],
      };

  Map<String, Object?> _responsesObject({
    required String id,
    required String model,
    required String text,
  }) => <String, Object?>{
        'id': id,
        'object': 'response',
        'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'status': 'completed',
        'error': null,
        'incomplete_details': null,
        'model': model,
        'output': <Object?>[
          <String, Object?>{
            'id': '${id}_message',
            'type': 'message',
            'status': 'completed',
            'role': 'assistant',
            'content': <Object?>[
              <String, Object?>{'type': 'output_text', 'text': text, 'annotations': <Object?>[]},
            ],
          },
        ],
        'output_text': text,
      };

  AiChatRequest _parseChatRequest(Map<String, Object?> body, String modelId) {
    final Object? rawMessages = body['messages'];
    if (rawMessages is! List) _invalid('messages must be an array.');
    String? systemPrompt;
    final List<AiChatMessageInput> messages = <AiChatMessageInput>[];
    for (final Object? raw in rawMessages) {
      if (raw is! Map) _invalid('Each message must be an object.');
      final Map<String, Object?> message = Map<String, Object?>.from(raw);
      final String roleText = _requiredString(message['role'], 'messages.role').toLowerCase();
      final MessageRole role;
      if (roleText == 'system' || roleText == 'developer') {
        role = MessageRole.system;
      } else if (roleText == 'user' || roleText == 'assistant') {
        role = MessageRole.tryParse(roleText)!;
      } else {
        _invalid('Unsupported message role.');
      }
      final _ParsedContent content = _parseContent(message['content']);
      if (role == MessageRole.system) {
        systemPrompt = <String>[if (systemPrompt?.isNotEmpty ?? false) systemPrompt!, content.text]
            .where((String value) => value.isNotEmpty)
            .join('\n');
      } else {
        messages.add(AiChatMessageInput(role: role, text: content.text, images: content.images));
      }
    }
    return _buildRequest(body, modelId, messages, systemPrompt);
  }

  AiChatRequest _parseResponsesRequest(Map<String, Object?> body, String modelId) {
    final List<AiChatMessageInput> messages = <AiChatMessageInput>[];
    String? systemPrompt;
    final Object? instructions = body['instructions'];
    if (instructions != null && instructions is! String) _invalid('instructions must be a string.');
    if (instructions is String && instructions.isNotEmpty) systemPrompt = instructions;
    final Object? input = body['input'];
    if (input is String) {
      messages.add(AiChatMessageInput(role: MessageRole.user, text: input));
    } else if (input is List) {
      for (final Object? item in input) {
        if (item is! Map) _invalid('Each input item must be an object.');
        final Map<String, Object?> map = Map<String, Object?>.from(item);
        if (map['type'] == 'message' || map.containsKey('role')) {
          final String roleText = _requiredString(map['role'] ?? 'user', 'input.role').toLowerCase();
          final _ParsedContent content = _parseContent(map['content']);
          if (roleText == 'system' || roleText == 'developer') {
            systemPrompt = <String>[if (systemPrompt?.isNotEmpty ?? false) systemPrompt!, content.text]
                .where((String value) => value.isNotEmpty)
                .join('\n');
          } else if (roleText == 'user' || roleText == 'assistant') {
            messages.add(AiChatMessageInput(
              role: MessageRole.tryParse(roleText)!,
              text: content.text,
              images: content.images,
            ));
          } else {
            _invalid('Unsupported input role.');
          }
        } else if (map['type'] == 'input_text' ||
            map['type'] == 'input_image' ||
            map['type'] == 'text' ||
            map['type'] == 'image_url') {
          // Responses also permits content items directly in the input list.
          final _ParsedContent content = _parseContent(<Object?>[map]);
          messages.add(AiChatMessageInput(
            role: MessageRole.user,
            text: content.text,
            images: content.images,
          ));
        } else {
          _invalid('Unsupported Responses input item.');
        }
      }
    } else {
      _invalid('input must be a string or array.');
    }
    return _buildRequest(body, modelId, messages, systemPrompt);
  }

  AiChatRequest _buildRequest(
    Map<String, Object?> body,
    String modelId,
    List<AiChatMessageInput> messages,
    String? systemPrompt,
  ) {
    final Object? temperature = body['temperature'];
    final Object? topP = body['top_p'];
    final Object? maxTokens = body['max_tokens'] ?? body['max_completion_tokens'] ?? body['max_output_tokens'];
    if (temperature != null && temperature is! num) _invalid('temperature must be numeric.');
    if (topP != null && topP is! num) _invalid('top_p must be numeric.');
    if (maxTokens != null && maxTokens is! int) _invalid('max token count must be an integer.');
    final Object? stop = body['stop'];
    if (stop != null && stop is! String && stop is! List) _invalid('stop must be a string or array.');
    return AiChatRequest(
      modelId: modelId,
      messages: messages,
      systemPrompt: systemPrompt,
      temperature: (temperature as num?)?.toDouble() ?? 0.7,
      maxTokens: maxTokens as int?,
      topP: (topP as num?)?.toDouble(),
      stopSequences: stop == null
          ? null
          : stop is String
              ? <String>[stop]
              : (stop as List).map((Object? item) {
                  if (item is! String) _invalid('stop values must be strings.');
                  return item;
                }).toList(growable: false),
    );
  }

  _ParsedContent _parseContent(Object? value) {
    if (value is String) return _ParsedContent(value, const <AiImageAttachment>[]);
    if (value is! List) _invalid('Message content must be a string or array.');
    final StringBuffer text = StringBuffer();
    final List<AiImageAttachment> images = <AiImageAttachment>[];
    for (final Object? part in value) {
      if (part is! Map) _invalid('Content parts must be objects.');
      final Map<String, Object?> map = Map<String, Object?>.from(part);
      final String type = (map['type'] as String?) ?? '';
      if (type == 'text' || type == 'input_text' || type == 'output_text') {
        final Object? partText = map['text'];
        if (partText is String) text.write(partText);
      } else if (type == 'image_url' || type == 'input_image') {
        final Object? rawImage = map['image_url'] ?? map['url'];
        final String url = rawImage is String
            ? rawImage
            : rawImage is Map
                ? (rawImage['url'] as String? ?? '')
                : '';
        final RegExpMatch? match = RegExp(r'^data:([^;,]+);base64,(.*)$', dotAll: true).firstMatch(url);
        if (match == null) _invalid('Only base64 data URI images are supported by this proxy.');
        try {
          base64.decode(match.group(2)!);
        } on FormatException {
          _invalid('Image data is not valid base64.');
        }
        images.add(AiImageAttachment(
          mimeType: match.group(1)!,
          base64Data: match.group(2)!,
          detail: rawImage is Map ? rawImage['detail'] as String? : map['detail'] as String?,
        ));
      } else {
        _invalid('Unsupported content part type.');
      }
    }
    return _ParsedContent(text.toString(), images);
  }

  Future<_ResolvedModel> _resolveModel(String requested) async {
    final List<AiProvider> providers = await _providerRepository.getAllProviders();
    final String? alias;
    final String modelId;
    final int slash = requested.indexOf('/');
    final int colon = requested.indexOf(':');
    final int separator = slash < 0 ? colon : colon < 0 ? slash : min(slash, colon);
    if (separator >= 0) {
      alias = _alias(requested.substring(0, separator));
      modelId = requested.substring(separator + 1).trim();
      final List<AiProvider> matches = providers.where((AiProvider provider) => _alias(provider.name) == alias).toList();
      if (matches.length != 1 || modelId.isEmpty) _invalid('The namespaced model is not configured.');
      return _ResolvedModel(matches.single, modelId);
    }
    modelId = requested.trim();
    final List<AiProvider> catalogMatches = <AiProvider>[];
    for (final AiProvider provider in providers) {
      final List<AiModel> models = await _providerRepository.getModelsForProvider(provider.id);
      if (models.any((AiModel model) => model.modelId == modelId)) catalogMatches.add(provider);
    }
    if (catalogMatches.length == 1) return _ResolvedModel(catalogMatches.single, modelId);
    if (catalogMatches.length > 1) _invalid('The model ID is ambiguous; use a provider alias.');
    final AiProvider? fallback = await _providerRepository.getDefaultProvider();
    if (fallback == null || modelId.isEmpty) _invalid('No default provider is configured for this model.');
    return _ResolvedModel(fallback, modelId);
  }

  Future<Map<String, Object?>> _readJsonBody(HttpRequest request) async {
    try {
      final String body = await utf8.decoder.bind(request).join();
      final Object? decoded = jsonDecode(body);
      if (decoded is! Map) _invalid('Request body must be a JSON object.');
      return Map<String, Object?>.from(decoded);
    } on FormatException {
      _invalid('Request body must contain valid JSON.');
    }
  }

  String _requiredString(Object? value, String field) {
    if (value is! String || value.trim().isEmpty) _invalid('$field must be a non-empty string.');
    return value.trim();
  }

  String _alias(String providerName) => providerName
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  String _responseId() => 'chatcmpl-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  void _writeSse(HttpResponse response, Map<String, Object?> data) {
    response.write('data: ${jsonEncode(data)}\n\n');
  }

  void _json(HttpResponse response, int status, Object body) {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
  }

  void _error(HttpResponse response, int status, String type, String message) {
    _json(response, status, <String, Object?>{
      'error': <String, Object?>{'message': message, 'type': type},
    });
  }

  Never _invalid(String message) => throw _ProxyRequestException(
        HttpStatus.badRequest,
        'invalid_request_error',
        message,
      );
}

final class _ProxyRequestException implements Exception {
  const _ProxyRequestException(this.status, this.code, this.message);

  final int status;
  final String code;
  final String message;
}

final class _ResolvedModel {
  const _ResolvedModel(this.provider, this.modelId);

  final AiProvider provider;
  final String modelId;
}

final class _ParsedContent {
  const _ParsedContent(this.text, this.images);

  final String text;
  final List<AiImageAttachment> images;
}
