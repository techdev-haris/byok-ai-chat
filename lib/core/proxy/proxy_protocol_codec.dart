import 'dart:convert';

import '../models/models.dart';
import '../network/ai_payload_mapper.dart';
import '../network/sse_transformer.dart';

/// Exception thrown when an incoming proxy request body is malformed.
class ProxyBadRequestException implements Exception {
  const ProxyBadRequestException(this.message);

  final String message;

  @override
  String toString() => 'ProxyBadRequestException($message)';
}

/// Canonical function tool definition shared across OpenAI, Anthropic, and
/// Gemini proxy translations.
class ProxyToolDefinition {
  const ProxyToolDefinition({
    required this.name,
    this.description,
    this.parameters,
    this.strict,
  });

  final String name;
  final String? description;
  final Map<String, dynamic>? parameters;
  final bool? strict;
}

/// Canonical tool invocation emitted by an assistant turn.
class ProxyToolCall {
  const ProxyToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  final String id;
  final String name;
  final String arguments;
}

/// Image input attached to a proxy user message.
class ProxyImagePart {
  const ProxyImagePart({
    this.mimeType,
    this.base64Data,
    this.url,
    this.detail,
  });

  final String? mimeType;
  final String? base64Data;
  final String? url;
  final String? detail;

  bool get hasInlineData =>
      mimeType != null &&
      mimeType!.isNotEmpty &&
      base64Data != null &&
      base64Data!.isNotEmpty;

  String get resolvedUrl =>
      hasInlineData ? 'data:$mimeType;base64,$base64Data' : (url ?? '');
}

/// Canonical conversation message for cross-protocol proxy translation.
class ProxyMessage {
  const ProxyMessage({
    required this.role,
    this.text = '',
    this.images = const <ProxyImagePart>[],
    this.toolCalls = const <ProxyToolCall>[],
    this.toolCallId,
    this.toolName,
  });

  /// One of `'user'`, `'assistant'`, or `'tool'`.
  final String role;
  final String text;
  final List<ProxyImagePart> images;
  final List<ProxyToolCall> toolCalls;
  final String? toolCallId;
  final String? toolName;
}

/// Normalized proxy request capable of translating cleanly across OpenAI Chat
/// Completions, OpenAI Responses, Anthropic Messages, and Google Gemini.
class NormalizedProxyRequest {
  const NormalizedProxyRequest({
    required this.modelId,
    required this.messages,
    required this.stream,
    this.systemPrompt,
    this.tools = const <ProxyToolDefinition>[],
    this.toolChoice,
    this.temperature,
    this.topP,
    this.maxTokens,
    this.stopSequences,
  });

  final String modelId;
  final List<ProxyMessage> messages;
  final bool stream;
  final String? systemPrompt;
  final List<ProxyToolDefinition> tools;
  final Object? toolChoice;
  final double? temperature;
  final double? topP;
  final int? maxTokens;
  final List<String>? stopSequences;
}

/// Normalized streaming event emitted by any upstream protocol executor.
sealed class ProxyStreamEvent {
  const ProxyStreamEvent();
}

final class ProxyTextDeltaEvent extends ProxyStreamEvent {
  const ProxyTextDeltaEvent(this.text);

  final String text;
}

final class ProxyReasoningDeltaEvent extends ProxyStreamEvent {
  const ProxyReasoningDeltaEvent(this.text);

  final String text;
}

final class ProxyToolCallDeltaEvent extends ProxyStreamEvent {
  const ProxyToolCallDeltaEvent({
    required this.index,
    this.id,
    this.name,
    this.argumentsDelta,
  });

  final int index;
  final String? id;
  final String? name;
  final String? argumentsDelta;
}

final class ProxyUsageEvent extends ProxyStreamEvent {
  const ProxyUsageEvent({
    required this.inputTokens,
    required this.outputTokens,
  });

  final int inputTokens;
  final int outputTokens;
}

final class ProxyFinishEvent extends ProxyStreamEvent {
  const ProxyFinishEvent({
    this.finishReason,
    this.isDone = false,
  });

  final String? finishReason;
  final bool isDone;
}

final class ProxyUpstreamErrorEvent extends ProxyStreamEvent {
  const ProxyUpstreamErrorEvent({
    required this.message,
    this.statusCode = 502,
    this.errorType = 'upstream_error',
    this.errorCode,
  });

  final String message;
  final int statusCode;
  final String errorType;
  final String? errorCode;
}

/// Stateful stream parser state for multi-chunk upstream SSE streams (tracks
/// Anthropic tool block indices, Responses function call item indices, and
/// partial token usage).
class UpstreamSseParseState {
  int nextToolIndex = 0;
  final Map<String, int> responseItemIdToToolIndex = <String, int>{};
  final Map<int, int> anthropicBlockToToolIndex = <int, int>{};
  int? inputTokens;
  int? outputTokens;
  bool sawToolCall = false;
}

/// Bidirectional parser and serializer for the local AI proxy.
abstract final class ProxyProtocolCodec {
  static NormalizedProxyRequest parseOpenAiChat(
    Map<String, dynamic> body,
    String modelId,
  ) {
    final Object? rawMessages = body['messages'];
    if (rawMessages is! List<Object?> || rawMessages.isEmpty) {
      throw const ProxyBadRequestException(
        'messages must be a non-empty array.',
      );
    }

    final List<String> systemParts = <String>[];
    final List<ProxyMessage> messages = <ProxyMessage>[];
    final Map<String, String> toolIdToName = <String, String>{};

    for (final Object? item in rawMessages) {
      if (item is! Map<Object?, Object?>) {
        throw const ProxyBadRequestException(
          'Each message must be a JSON object.',
        );
      }
      final Map<String, dynamic> map = _toStringKeyMap(item);
      final String role = _readString(map['role'])?.toLowerCase() ?? 'user';
      final _ExtractedContent extracted = _extractOpenAiContent(map['content']);

      if (role == 'system' || role == 'developer') {
        if (extracted.text.isNotEmpty) {
          systemParts.add(extracted.text);
        }
        continue;
      }

      if (role == 'tool') {
        final String callId = _readString(map['tool_call_id']) ?? 'call_0';
        final String? explicitName = _readString(map['name']);
        messages.add(
          ProxyMessage(
            role: 'tool',
            text: extracted.text,
            toolCallId: callId,
            toolName: explicitName ?? toolIdToName[callId],
          ),
        );
        continue;
      }

      if (role == 'assistant') {
        final List<ProxyToolCall> toolCalls = _extractOpenAiToolCalls(
          map['tool_calls'],
          toolIdToName,
        );
        messages.add(
          ProxyMessage(
            role: 'assistant',
            text: extracted.text,
            toolCalls: toolCalls,
          ),
        );
        continue;
      }

      messages.add(
        ProxyMessage(
          role: 'user',
          text: extracted.text,
          images: extracted.images,
        ),
      );
    }

    if (messages.isEmpty) {
      throw const ProxyBadRequestException(
        'messages must contain at least one conversation message.',
      );
    }

    return NormalizedProxyRequest(
      modelId: modelId,
      messages: messages,
      stream: _readBool(body['stream'], fallback: false),
      systemPrompt: systemParts.isEmpty ? null : systemParts.join('\n\n'),
      tools: _parseOpenAiTools(body['tools']),
      toolChoice: body['tool_choice'],
      temperature: _readDouble(body['temperature']),
      topP: _readDouble(body['top_p']),
      maxTokens: _readInt(body['max_completion_tokens']) ??
          _readInt(body['max_tokens']),
      stopSequences: _readStopSequences(body['stop']),
    );
  }

  static NormalizedProxyRequest parseOpenAiResponses(
    Map<String, dynamic> body,
    String modelId,
  ) {
    final List<String> systemParts = <String>[];
    final String? instructions = _readString(body['instructions']);
    if (instructions != null && instructions.isNotEmpty) {
      systemParts.add(instructions);
    }

    final List<ProxyMessage> messages = <ProxyMessage>[];
    final Map<String, String> toolIdToName = <String, String>{};
    final Object? rawInput = body['input'];

    if (rawInput is String) {
      messages.add(ProxyMessage(role: 'user', text: rawInput));
    } else if (rawInput is List<Object?>) {
      for (final Object? item in rawInput) {
        if (item is String) {
          messages.add(ProxyMessage(role: 'user', text: item));
          continue;
        }
        if (item is! Map<Object?, Object?>) {
          continue;
        }
        final Map<String, dynamic> map = _toStringKeyMap(item);
        final String? itemType = _readString(map['type'])?.toLowerCase();

        if (itemType == 'reasoning') {
          continue;
        }

        if (itemType == 'function_call') {
          final String callId = _readString(map['call_id']) ??
              _readString(map['id']) ??
              'call_${messages.length}';
          final String name = _readString(map['name']) ?? 'tool';
          final Object? rawArgs = map['arguments'];
          final String arguments = rawArgs is String
              ? rawArgs
              : (rawArgs != null ? jsonEncode(rawArgs) : '{}');
          toolIdToName[callId] = name;
          messages.add(
            ProxyMessage(
              role: 'assistant',
              toolCalls: <ProxyToolCall>[
                ProxyToolCall(id: callId, name: name, arguments: arguments),
              ],
            ),
          );
          continue;
        }

        if (itemType == 'function_call_output') {
          final String callId = _readString(map['call_id']) ?? 'call_0';
          final Object? rawOut = map['output'];
          final String outputText = rawOut is String
              ? rawOut
              : (rawOut != null ? jsonEncode(rawOut) : '');
          messages.add(
            ProxyMessage(
              role: 'tool',
              text: outputText,
              toolCallId: callId,
              toolName: toolIdToName[callId],
            ),
          );
          continue;
        }

        final String role = _readString(map['role'])?.toLowerCase() ?? 'user';
        final _ExtractedContent extracted =
            _extractOpenAiContent(map['content'] ?? map['text']);

        if (role == 'system' || role == 'developer') {
          if (extracted.text.isNotEmpty) {
            systemParts.add(extracted.text);
          }
          continue;
        }

        if (role == 'assistant') {
          messages.add(
            ProxyMessage(role: 'assistant', text: extracted.text),
          );
          continue;
        }

        messages.add(
          ProxyMessage(
            role: 'user',
            text: extracted.text,
            images: extracted.images,
          ),
        );
      }
    } else if (rawInput != null) {
      throw const ProxyBadRequestException(
        'input must be a string or an array.',
      );
    }

    if (messages.isEmpty) {
      throw const ProxyBadRequestException(
        'input must contain at least one message.',
      );
    }

    return NormalizedProxyRequest(
      modelId: modelId,
      messages: messages,
      stream: _readBool(body['stream'], fallback: false),
      systemPrompt: systemParts.isEmpty ? null : systemParts.join('\n\n'),
      tools: _parseOpenAiTools(body['tools']),
      toolChoice: body['tool_choice'],
      temperature: _readDouble(body['temperature']),
      topP: _readDouble(body['top_p']),
      maxTokens:
          _readInt(body['max_output_tokens']) ?? _readInt(body['max_tokens']),
    );
  }

  static NormalizedProxyRequest parseAnthropicMessages(
    Map<String, dynamic> body,
    String modelId,
  ) {
    final List<String> systemParts = <String>[];
    final Object? rawSystem = body['system'];
    if (rawSystem is String && rawSystem.trim().isNotEmpty) {
      systemParts.add(rawSystem.trim());
    } else if (rawSystem is List<Object?>) {
      for (final Object? block in rawSystem) {
        if (block is Map<Object?, Object?>) {
          final String? text = _readString(block['text']);
          if (text != null && text.isNotEmpty) {
            systemParts.add(text);
          }
        }
      }
    }

    final Object? rawMessages = body['messages'];
    if (rawMessages is! List<Object?> || rawMessages.isEmpty) {
      throw const ProxyBadRequestException(
        'messages must be a non-empty array.',
      );
    }

    final List<ProxyMessage> messages = <ProxyMessage>[];
    final Map<String, String> toolIdToName = <String, String>{};

    for (final Object? item in rawMessages) {
      if (item is! Map<Object?, Object?>) {
        continue;
      }
      final Map<String, dynamic> map = _toStringKeyMap(item);
      final String role = _readString(map['role'])?.toLowerCase() ?? 'user';
      final Object? content = map['content'];

      if (content is String) {
        messages.add(
          ProxyMessage(
            role: role == 'assistant' ? 'assistant' : 'user',
            text: content,
          ),
        );
        continue;
      }

      if (content is! List<Object?>) {
        continue;
      }

      final StringBuffer textBuf = StringBuffer();
      final List<ProxyImagePart> images = <ProxyImagePart>[];
      final List<ProxyToolCall> toolCalls = <ProxyToolCall>[];
      final List<ProxyMessage> toolResults = <ProxyMessage>[];

      for (final Object? block in content) {
        if (block is! Map<Object?, Object?>) {
          continue;
        }
        final Map<String, dynamic> blockMap = _toStringKeyMap(block);
        final String? type = _readString(blockMap['type'])?.toLowerCase();

        if (type == 'text') {
          final String? text = _readString(blockMap['text']);
          if (text != null) {
            textBuf.write(text);
          }
        } else if (type == 'image') {
          final Object? source = blockMap['source'];
          if (source is Map<Object?, Object?>) {
            final Map<String, dynamic> srcMap = _toStringKeyMap(source);
            final String? srcType = _readString(srcMap['type']);
            if (srcType == 'base64') {
              images.add(
                ProxyImagePart(
                  mimeType: _readString(srcMap['media_type']) ?? 'image/png',
                  base64Data: _readString(srcMap['data']),
                ),
              );
            } else if (srcType == 'url') {
              images.add(ProxyImagePart(url: _readString(srcMap['url'])));
            }
          }
        } else if (type == 'tool_use') {
          final String id =
              _readString(blockMap['id']) ?? 'call_${toolCalls.length}';
          final String name = _readString(blockMap['name']) ?? 'tool';
          final Object? input = blockMap['input'];
          toolIdToName[id] = name;
          toolCalls.add(
            ProxyToolCall(
              id: id,
              name: name,
              arguments: input != null ? jsonEncode(input) : '{}',
            ),
          );
        } else if (type == 'tool_result') {
          final String id = _readString(blockMap['tool_use_id']) ?? 'call_0';
          final _ExtractedContent resultContent =
              _extractOpenAiContent(blockMap['content']);
          toolResults.add(
            ProxyMessage(
              role: 'tool',
              text: resultContent.text,
              toolCallId: id,
              toolName: toolIdToName[id],
            ),
          );
        }
      }

      if (role == 'assistant') {
        if (textBuf.isNotEmpty || toolCalls.isNotEmpty) {
          messages.add(
            ProxyMessage(
              role: 'assistant',
              text: textBuf.toString(),
              toolCalls: toolCalls,
            ),
          );
        }
      } else {
        messages.addAll(toolResults);
        if (textBuf.isNotEmpty || images.isNotEmpty) {
          messages.add(
            ProxyMessage(
              role: 'user',
              text: textBuf.toString(),
              images: images,
            ),
          );
        }
      }
    }

    if (messages.isEmpty) {
      throw const ProxyBadRequestException(
        'messages must contain at least one conversation message.',
      );
    }

    final List<ProxyToolDefinition> tools = <ProxyToolDefinition>[];
    final Object? rawTools = body['tools'];
    if (rawTools is List<Object?>) {
      for (final Object? item in rawTools) {
        if (item is! Map<Object?, Object?>) {
          continue;
        }
        final Map<String, dynamic> map = _toStringKeyMap(item);
        final String? name = _readString(map['name']);
        if (name == null || name.isEmpty) {
          continue;
        }
        final Object? schema = map['input_schema'];
        tools.add(
          ProxyToolDefinition(
            name: name,
            description: _readString(map['description']),
            parameters:
                schema is Map<Object?, Object?> ? _toStringKeyMap(schema) : null,
          ),
        );
      }
    }

    return NormalizedProxyRequest(
      modelId: modelId,
      messages: messages,
      stream: _readBool(body['stream'], fallback: false),
      systemPrompt: systemParts.isEmpty ? null : systemParts.join('\n\n'),
      tools: tools,
      toolChoice: body['tool_choice'],
      temperature: _readDouble(body['temperature']),
      topP: _readDouble(body['top_p']),
      maxTokens: _readInt(body['max_tokens']),
      stopSequences: _readStopSequences(body['stop_sequences']),
    );
  }

  /// Builds an OpenAI Chat Completions streaming request body from [req].
  static Map<String, dynamic> buildOpenAiChatUpstreamBody(
    NormalizedProxyRequest req,
  ) {
    final List<Map<String, dynamic>> messages = <Map<String, dynamic>>[];
    if (req.systemPrompt != null && req.systemPrompt!.trim().isNotEmpty) {
      messages.add(<String, dynamic>{
        'role': 'system',
        'content': req.systemPrompt!.trim(),
      });
    }

    for (final ProxyMessage msg in req.messages) {
      if (msg.role == 'tool') {
        messages.add(<String, dynamic>{
          'role': 'tool',
          'tool_call_id': msg.toolCallId ?? 'call_0',
          'content': msg.text,
        });
        continue;
      }

      if (msg.role == 'assistant') {
        final Map<String, dynamic> assistantMsg = <String, dynamic>{
          'role': 'assistant',
          'content': msg.text.isEmpty && msg.toolCalls.isNotEmpty
              ? null
              : msg.text,
        };
        if (msg.toolCalls.isNotEmpty) {
          assistantMsg['tool_calls'] = msg.toolCalls
              .map(
                (ProxyToolCall call) => <String, dynamic>{
                  'id': call.id,
                  'type': 'function',
                  'function': <String, dynamic>{
                    'name': call.name,
                    'arguments': call.arguments,
                  },
                },
              )
              .toList(growable: false);
        }
        messages.add(assistantMsg);
        continue;
      }

      if (msg.images.isEmpty) {
        messages.add(<String, dynamic>{'role': 'user', 'content': msg.text});
      } else {
        final List<Map<String, dynamic>> parts = <Map<String, dynamic>>[];
        if (msg.text.isNotEmpty) {
          parts.add(<String, dynamic>{'type': 'text', 'text': msg.text});
        }
        for (final ProxyImagePart image in msg.images) {
          final String url = image.resolvedUrl;
          if (url.isEmpty) continue;
          parts.add(<String, dynamic>{
            'type': 'image_url',
            'image_url': <String, dynamic>{
              'url': url,
              if (image.detail != null) 'detail': image.detail,
            },
          });
        }
        messages.add(<String, dynamic>{'role': 'user', 'content': parts});
      }
    }

    final Map<String, dynamic> body = <String, dynamic>{
      'model': req.modelId,
      'messages': messages,
      'stream': true,
      'stream_options': const <String, dynamic>{'include_usage': true},
    };

    if (req.tools.isNotEmpty) {
      body['tools'] = req.tools
          .map(
            (ProxyToolDefinition tool) => <String, dynamic>{
              'type': 'function',
              'function': <String, dynamic>{
                'name': tool.name,
                if (tool.description != null) 'description': tool.description,
                if (tool.parameters != null) 'parameters': tool.parameters,
                if (tool.strict != null) 'strict': tool.strict,
              },
            },
          )
          .toList(growable: false);
    }
    if (req.toolChoice != null) {
      body['tool_choice'] = _toOpenAiChatToolChoice(req.toolChoice);
    }
    if (req.temperature != null) {
      body['temperature'] = req.temperature;
    }
    if (req.topP != null) {
      body['top_p'] = req.topP;
    }
    if (req.maxTokens != null) {
      body['max_tokens'] = req.maxTokens;
    }
    if (req.stopSequences != null && req.stopSequences!.isNotEmpty) {
      body['stop'] = req.stopSequences;
    }
    return body;
  }

  /// Builds an OpenAI Responses streaming request body from [req], preserving
  /// function tools, `function_call`, `function_call_output`, vision images,
  /// `store: false`, and reasoning-model sampling compatibility.
  static Map<String, dynamic> buildOpenAiResponsesUpstreamBody(
    NormalizedProxyRequest req,
  ) {
    final List<Map<String, dynamic>> input = <Map<String, dynamic>>[];

    for (final ProxyMessage msg in req.messages) {
      if (msg.role == 'tool') {
        input.add(<String, dynamic>{
          'type': 'function_call_output',
          'call_id': msg.toolCallId ?? 'call_0',
          'output': msg.text,
        });
        continue;
      }

      if (msg.role == 'assistant') {
        if (msg.text.isNotEmpty) {
          input.add(<String, dynamic>{
            'type': 'message',
            'role': 'assistant',
            'content': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'output_text', 'text': msg.text},
            ],
          });
        }
        for (final ProxyToolCall call in msg.toolCalls) {
          input.add(<String, dynamic>{
            'type': 'function_call',
            'call_id': call.id,
            'name': call.name,
            'arguments': call.arguments,
          });
        }
        continue;
      }

      if (msg.images.isEmpty) {
        input.add(<String, dynamic>{
          'type': 'message',
          'role': 'user',
          'content': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'input_text', 'text': msg.text},
          ],
        });
      } else {
        final List<Map<String, dynamic>> parts = <Map<String, dynamic>>[];
        if (msg.text.isNotEmpty) {
          parts.add(<String, dynamic>{'type': 'input_text', 'text': msg.text});
        }
        for (final ProxyImagePart image in msg.images) {
          final String url = image.resolvedUrl;
          if (url.isEmpty) continue;
          parts.add(<String, dynamic>{
            'type': 'input_image',
            'image_url': url,
            'detail': image.detail ?? 'auto',
          });
        }
        input.add(<String, dynamic>{
          'type': 'message',
          'role': 'user',
          'content': parts,
        });
      }
    }

    final bool reasoningModel = AiPayloadMapper.isReasoningModelId(req.modelId);
    final Map<String, dynamic> body = <String, dynamic>{
      'model': req.modelId,
      'input': input,
      'stream': true,
      'store': false,
    };

    if (req.systemPrompt != null && req.systemPrompt!.trim().isNotEmpty) {
      body['instructions'] = req.systemPrompt!.trim();
    }
    if (req.tools.isNotEmpty) {
      body['tools'] = req.tools
          .map(
            (ProxyToolDefinition tool) => <String, dynamic>{
              'type': 'function',
              'name': tool.name,
              if (tool.description != null) 'description': tool.description,
              'parameters': tool.parameters ??
                  const <String, dynamic>{
                    'type': 'object',
                    'properties': <String, dynamic>{},
                  },
              if (tool.strict != null) 'strict': tool.strict,
            },
          )
          .toList(growable: false);
    }
    if (req.toolChoice != null) {
      body['tool_choice'] = _toResponsesToolChoice(req.toolChoice);
    }
    if (!reasoningModel && req.temperature != null) {
      body['temperature'] = req.temperature;
    }
    if (!reasoningModel && req.topP != null) {
      body['top_p'] = req.topP;
    }
    if (req.maxTokens != null) {
      body['max_output_tokens'] = req.maxTokens;
    }

    return body;
  }

  /// Builds an Anthropic Messages streaming request body from [req], including
  /// `tools`, `tool_use`, `tool_result`, and consecutive-role coalescing.
  static Map<String, dynamic> buildAnthropicUpstreamBody(
    NormalizedProxyRequest req,
  ) {
    final List<Map<String, dynamic>> rawTurns = <Map<String, dynamic>>[];

    for (final ProxyMessage msg in req.messages) {
      if (msg.role == 'tool') {
        rawTurns.add(<String, dynamic>{
          'role': 'user',
          'content': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'tool_result',
              'tool_use_id': msg.toolCallId ?? 'call_0',
              'content': msg.text,
            },
          ],
        });
        continue;
      }

      if (msg.role == 'assistant') {
        final List<Map<String, dynamic>> blocks = <Map<String, dynamic>>[];
        if (msg.text.isNotEmpty) {
          blocks.add(<String, dynamic>{'type': 'text', 'text': msg.text});
        }
        for (final ProxyToolCall call in msg.toolCalls) {
          blocks.add(<String, dynamic>{
            'type': 'tool_use',
            'id': call.id,
            'name': call.name,
            'input': _decodeJsonObject(call.arguments),
          });
        }
        if (blocks.isNotEmpty) {
          rawTurns.add(<String, dynamic>{'role': 'assistant', 'content': blocks});
        }
        continue;
      }

      final List<Map<String, dynamic>> blocks = <Map<String, dynamic>>[];
      for (final ProxyImagePart image in msg.images) {
        if (image.hasInlineData) {
          blocks.add(<String, dynamic>{
            'type': 'image',
            'source': <String, dynamic>{
              'type': 'base64',
              'media_type': image.mimeType!,
              'data': image.base64Data!,
            },
          });
        } else if (image.url != null && image.url!.isNotEmpty) {
          blocks.add(<String, dynamic>{
            'type': 'image',
            'source': <String, dynamic>{
              'type': 'url',
              'url': image.url!,
            },
          });
        }
      }
      if (msg.text.isNotEmpty || blocks.isEmpty) {
        blocks.add(<String, dynamic>{'type': 'text', 'text': msg.text});
      }
      rawTurns.add(<String, dynamic>{'role': 'user', 'content': blocks});
    }

    // Anthropic requires strictly alternating user/assistant turns.
    final List<Map<String, dynamic>> coalesced = <Map<String, dynamic>>[];
    for (final Map<String, dynamic> turn in rawTurns) {
      if (coalesced.isNotEmpty && coalesced.last['role'] == turn['role']) {
        final List<Map<String, dynamic>> prevBlocks =
            coalesced.last['content'] as List<Map<String, dynamic>>;
        final List<Map<String, dynamic>> nextBlocks =
            turn['content'] as List<Map<String, dynamic>>;
        prevBlocks.addAll(nextBlocks);
      } else {
        coalesced.add(<String, dynamic>{
          'role': turn['role'],
          'content': List<Map<String, dynamic>>.from(
            turn['content'] as List<Map<String, dynamic>>,
          ),
        });
      }
    }

    final Map<String, dynamic> body = <String, dynamic>{
      'model': req.modelId,
      'max_tokens': req.maxTokens ?? AiPayloadMapper.defaultAnthropicMaxTokens,
      'messages': coalesced,
      'stream': true,
    };

    if (req.systemPrompt != null && req.systemPrompt!.trim().isNotEmpty) {
      body['system'] = req.systemPrompt!.trim();
    }
    if (req.tools.isNotEmpty) {
      body['tools'] = req.tools
          .map(
            (ProxyToolDefinition tool) => <String, dynamic>{
              'name': tool.name,
              if (tool.description != null) 'description': tool.description,
              'input_schema': tool.parameters ??
                  const <String, dynamic>{
                    'type': 'object',
                    'properties': <String, dynamic>{},
                  },
            },
          )
          .toList(growable: false);
    }
    if (req.temperature != null) {
      body['temperature'] = req.temperature;
    }
    if (req.topP != null) {
      body['top_p'] = req.topP;
    }
    if (req.stopSequences != null && req.stopSequences!.isNotEmpty) {
      body['stop_sequences'] = req.stopSequences;
    }

    return body;
  }

  /// Builds a Google Gemini `streamGenerateContent` request body from [req],
  /// including `functionDeclarations`, `functionCall`, and `functionResponse`.
  static Map<String, dynamic> buildGeminiUpstreamBody(
    NormalizedProxyRequest req,
  ) {
    final List<Map<String, dynamic>> contents = <Map<String, dynamic>>[];

    for (final ProxyMessage msg in req.messages) {
      if (msg.role == 'tool') {
        contents.add(<String, dynamic>{
          'role': 'user',
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{
              'functionResponse': <String, dynamic>{
                'name': msg.toolName ?? msg.toolCallId ?? 'tool',
                'response': <String, dynamic>{'result': msg.text},
              },
            },
          ],
        });
        continue;
      }

      if (msg.role == 'assistant') {
        final List<Map<String, dynamic>> parts = <Map<String, dynamic>>[];
        if (msg.text.isNotEmpty) {
          parts.add(<String, dynamic>{'text': msg.text});
        }
        for (final ProxyToolCall call in msg.toolCalls) {
          parts.add(<String, dynamic>{
            'functionCall': <String, dynamic>{
              'name': call.name,
              'args': _decodeJsonObject(call.arguments),
            },
          });
        }
        if (parts.isNotEmpty) {
          contents.add(<String, dynamic>{'role': 'model', 'parts': parts});
        }
        continue;
      }

      final List<Map<String, dynamic>> parts = <Map<String, dynamic>>[];
      if (msg.text.isNotEmpty) {
        parts.add(<String, dynamic>{'text': msg.text});
      }
      for (final ProxyImagePart image in msg.images) {
        if (image.hasInlineData) {
          parts.add(<String, dynamic>{
            'inlineData': <String, dynamic>{
              'mimeType': image.mimeType!,
              'data': image.base64Data!,
            },
          });
        }
      }
      if (parts.isEmpty) {
        parts.add(const <String, dynamic>{'text': ''});
      }
      contents.add(<String, dynamic>{'role': 'user', 'parts': parts});
    }

    final Map<String, dynamic> generationConfig = <String, dynamic>{};
    if (req.temperature != null) {
      generationConfig['temperature'] = req.temperature;
    }
    if (req.maxTokens != null) {
      generationConfig['maxOutputTokens'] = req.maxTokens;
    }
    if (req.topP != null) {
      generationConfig['topP'] = req.topP;
    }
    if (req.stopSequences != null && req.stopSequences!.isNotEmpty) {
      generationConfig['stopSequences'] = req.stopSequences;
    }

    final Map<String, dynamic> body = <String, dynamic>{
      'contents': contents,
      if (generationConfig.isNotEmpty) 'generationConfig': generationConfig,
    };

    if (req.systemPrompt != null && req.systemPrompt!.trim().isNotEmpty) {
      body['systemInstruction'] = <String, dynamic>{
        'parts': <Map<String, dynamic>>[
          <String, dynamic>{'text': req.systemPrompt!.trim()},
        ],
      };
    }

    if (req.tools.isNotEmpty) {
      body['tools'] = <Map<String, dynamic>>[
        <String, dynamic>{
          'functionDeclarations': req.tools
              .map(
                (ProxyToolDefinition tool) => <String, dynamic>{
                  'name': tool.name,
                  if (tool.description != null) 'description': tool.description,
                  if (tool.parameters != null)
                    'parameters': _sanitizeGeminiSchema(tool.parameters!),
                },
              )
              .toList(growable: false),
        },
      ];
    }

    return body;
  }

  /// Parses an upstream SSE event for [format] into canonical proxy events.
  static List<ProxyStreamEvent> parseUpstreamSseEvent({
    required ApiFormat format,
    required SseEvent event,
    required UpstreamSseParseState state,
  }) {
    final String rawData = event.data.trim();
    if (rawData.isEmpty) {
      return const <ProxyStreamEvent>[];
    }
    if (rawData == '[DONE]') {
      return const <ProxyStreamEvent>[ProxyFinishEvent(isDone: true)];
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(rawData);
    } catch (_) {
      return const <ProxyStreamEvent>[];
    }
    if (decoded is! Map<Object?, Object?>) {
      return const <ProxyStreamEvent>[];
    }
    final Map<String, dynamic> map = _toStringKeyMap(decoded);

    return switch (format) {
      ApiFormat.openaiCompatible => _parseOpenAiChatSse(map, state),
      ApiFormat.openaiResponses => _parseOpenAiResponsesSse(
          map,
          event.event,
          state,
        ),
      ApiFormat.anthropic => _parseAnthropicSse(map, event.event, state),
      ApiFormat.gemini => _parseGeminiSse(map, state),
    };
  }

  static List<ProxyStreamEvent> _parseOpenAiChatSse(
    Map<String, dynamic> map,
    UpstreamSseParseState state,
  ) {
    final List<ProxyStreamEvent> out = <ProxyStreamEvent>[];
    if (map['error'] != null) {
      final ExtractedProviderError err =
          AiPayloadMapper.extractErrorFromBody(map);
      out.add(
        ProxyUpstreamErrorEvent(
          message: err.message ?? 'Upstream streaming error.',
          errorCode: err.code,
        ),
      );
      return out;
    }

    final Object? usageRaw = map['usage'];
    if (usageRaw is Map<Object?, Object?>) {
      final Map<String, dynamic> usage = _toStringKeyMap(usageRaw);
      final int? prompt = _readInt(usage['prompt_tokens']);
      final int? completion = _readInt(usage['completion_tokens']);
      if (prompt != null || completion != null) {
        out.add(
          ProxyUsageEvent(
            inputTokens: prompt ?? 0,
            outputTokens: completion ?? 0,
          ),
        );
      }
    }

    final Object? choicesRaw = map['choices'];
    if (choicesRaw is List<Object?> && choicesRaw.isNotEmpty) {
      final Object? first = choicesRaw.first;
      if (first is Map<Object?, Object?>) {
        final Map<String, dynamic> choice = _toStringKeyMap(first);
        final Object? deltaRaw = choice['delta'] ?? choice['message'];
        if (deltaRaw is Map<Object?, Object?>) {
          final Map<String, dynamic> delta = _toStringKeyMap(deltaRaw);
          final String? content = _readString(delta['content']);
          if (content != null && content.isNotEmpty) {
            out.add(ProxyTextDeltaEvent(content));
          }
          final String? reasoning = _readString(delta['reasoning_content']) ??
              _readString(delta['reasoning']);
          if (reasoning != null && reasoning.isNotEmpty) {
            out.add(ProxyReasoningDeltaEvent(reasoning));
          }
          final Object? toolCallsRaw = delta['tool_calls'];
          if (toolCallsRaw is List<Object?>) {
            for (final Object? tc in toolCallsRaw) {
              if (tc is! Map<Object?, Object?>) continue;
              final Map<String, dynamic> tcMap = _toStringKeyMap(tc);
              final int index = _readInt(tcMap['index']) ?? state.nextToolIndex;
              if (index >= state.nextToolIndex) {
                state.nextToolIndex = index + 1;
              }
              state.sawToolCall = true;
              final Object? fnRaw = tcMap['function'];
              final Map<String, dynamic>? fnMap = fnRaw is Map<Object?, Object?>
                  ? _toStringKeyMap(fnRaw)
                  : null;
              out.add(
                ProxyToolCallDeltaEvent(
                  index: index,
                  id: _readString(tcMap['id']),
                  name: fnMap == null ? null : _readString(fnMap['name']),
                  argumentsDelta:
                      fnMap == null ? null : _readString(fnMap['arguments']),
                ),
              );
            }
          }
        }
        final String? finishReason = _readString(choice['finish_reason']);
        if (finishReason != null && finishReason.isNotEmpty) {
          out.add(ProxyFinishEvent(finishReason: finishReason));
        }
      }
    }
    return out;
  }

  static List<ProxyStreamEvent> _parseOpenAiResponsesSse(
    Map<String, dynamic> map,
    String? sseEventName,
    UpstreamSseParseState state,
  ) {
    final List<ProxyStreamEvent> out = <ProxyStreamEvent>[];
    final String? type = _readString(map['type']) ?? sseEventName;

    if (type == 'error' || type == 'response.failed') {
      final Object? resp = map['response'];
      final Object? errObj = map['error'] ??
          (resp is Map<Object?, Object?> ? resp['error'] : null);
      final ExtractedProviderError err =
          AiPayloadMapper.extractErrorFromBody(errObj ?? map);
      out.add(
        ProxyUpstreamErrorEvent(
          message: err.message ?? 'Upstream Responses stream failed.',
          errorCode: err.code,
        ),
      );
      return out;
    }

    if (type == 'response.output_text.delta') {
      final String? delta = _readString(map['delta']);
      if (delta != null && delta.isNotEmpty) {
        out.add(ProxyTextDeltaEvent(delta));
      }
      return out;
    }

    if (type == 'response.reasoning_summary_text.delta' ||
        type == 'response.reasoning_text.delta') {
      final String? delta = _readString(map['delta']);
      if (delta != null && delta.isNotEmpty) {
        out.add(ProxyReasoningDeltaEvent(delta));
      }
      return out;
    }

    if (type == 'response.output_item.added') {
      final Object? itemRaw = map['item'];
      if (itemRaw is Map<Object?, Object?>) {
        final Map<String, dynamic> item = _toStringKeyMap(itemRaw);
        if (_readString(item['type']) == 'function_call') {
          final String itemKey = _readString(item['id']) ??
              _readString(item['call_id']) ??
              'item_${state.nextToolIndex}';
          final int index = state.responseItemIdToToolIndex.putIfAbsent(
            itemKey,
            () => state.nextToolIndex++,
          );
          state.sawToolCall = true;
          out.add(
            ProxyToolCallDeltaEvent(
              index: index,
              id: _readString(item['call_id']) ?? _readString(item['id']),
              name: _readString(item['name']),
              argumentsDelta: _readString(item['arguments']) ?? '',
            ),
          );
        }
      }
      return out;
    }

    if (type == 'response.function_call_arguments.delta') {
      final String itemKey = _readString(map['item_id']) ??
          'item_${state.nextToolIndex > 0 ? state.nextToolIndex - 1 : 0}';
      final int index = state.responseItemIdToToolIndex.putIfAbsent(
        itemKey,
        () => state.nextToolIndex++,
      );
      state.sawToolCall = true;
      final String? delta = _readString(map['delta']);
      if (delta != null && delta.isNotEmpty) {
        out.add(ProxyToolCallDeltaEvent(index: index, argumentsDelta: delta));
      }
      return out;
    }

    if (type == 'response.completed' || type == 'response.incomplete') {
      final Object? responseRaw = map['response'];
      if (responseRaw is Map<Object?, Object?>) {
        final Map<String, dynamic> resp = _toStringKeyMap(responseRaw);
        final Object? usageRaw = resp['usage'];
        if (usageRaw is Map<Object?, Object?>) {
          final Map<String, dynamic> usage = _toStringKeyMap(usageRaw);
          out.add(
            ProxyUsageEvent(
              inputTokens: _readInt(usage['input_tokens']) ?? 0,
              outputTokens: _readInt(usage['output_tokens']) ?? 0,
            ),
          );
        }
      }
      final String reason = state.sawToolCall
          ? 'tool_calls'
          : (type == 'response.incomplete' ? 'length' : 'stop');
      out.add(ProxyFinishEvent(finishReason: reason, isDone: true));
    }

    return out;
  }

  static List<ProxyStreamEvent> _parseAnthropicSse(
    Map<String, dynamic> map,
    String? sseEventName,
    UpstreamSseParseState state,
  ) {
    final List<ProxyStreamEvent> out = <ProxyStreamEvent>[];
    final String? type = _readString(map['type']) ?? sseEventName;

    if (type == 'error') {
      final ExtractedProviderError err =
          AiPayloadMapper.extractErrorFromBody(map);
      out.add(
        ProxyUpstreamErrorEvent(
          message: err.message ?? 'Upstream Anthropic stream failed.',
          errorCode: err.code,
        ),
      );
      return out;
    }

    if (type == 'message_start') {
      final Object? msgRaw = map['message'];
      if (msgRaw is Map<Object?, Object?>) {
        final Object? usageRaw = msgRaw['usage'];
        if (usageRaw is Map<Object?, Object?>) {
          state.inputTokens = _readInt(usageRaw['input_tokens']);
        }
      }
      return out;
    }

    if (type == 'content_block_start') {
      final int blockIndex = _readInt(map['index']) ?? 0;
      final Object? blockRaw = map['content_block'];
      if (blockRaw is Map<Object?, Object?>) {
        final Map<String, dynamic> block = _toStringKeyMap(blockRaw);
        if (_readString(block['type']) == 'tool_use') {
          final int toolIndex = state.anthropicBlockToToolIndex.putIfAbsent(
            blockIndex,
            () => state.nextToolIndex++,
          );
          state.sawToolCall = true;
          out.add(
            ProxyToolCallDeltaEvent(
              index: toolIndex,
              id: _readString(block['id']) ?? 'call_$toolIndex',
              name: _readString(block['name']) ?? 'tool',
              argumentsDelta: '',
            ),
          );
        }
      }
      return out;
    }

    if (type == 'content_block_delta') {
      final int blockIndex = _readInt(map['index']) ?? 0;
      final Object? deltaRaw = map['delta'];
      if (deltaRaw is Map<Object?, Object?>) {
        final Map<String, dynamic> delta = _toStringKeyMap(deltaRaw);
        final String? deltaType = _readString(delta['type']);
        if (deltaType == 'text_delta') {
          final String? text = _readString(delta['text']);
          if (text != null && text.isNotEmpty) {
            out.add(ProxyTextDeltaEvent(text));
          }
        } else if (deltaType == 'thinking_delta') {
          final String? thinking = _readString(delta['thinking']);
          if (thinking != null && thinking.isNotEmpty) {
            out.add(ProxyReasoningDeltaEvent(thinking));
          }
        } else if (deltaType == 'input_json_delta') {
          final int? toolIndex = state.anthropicBlockToToolIndex[blockIndex];
          final String? partialJson = _readString(delta['partial_json']);
          if (toolIndex != null && partialJson != null) {
            out.add(
              ProxyToolCallDeltaEvent(
                index: toolIndex,
                argumentsDelta: partialJson,
              ),
            );
          }
        }
      }
      return out;
    }

    if (type == 'message_delta') {
      final Object? usageRaw = map['usage'];
      if (usageRaw is Map<Object?, Object?>) {
        state.outputTokens = _readInt(usageRaw['output_tokens']);
      }
      if (state.inputTokens != null || state.outputTokens != null) {
        out.add(
          ProxyUsageEvent(
            inputTokens: state.inputTokens ?? 0,
            outputTokens: state.outputTokens ?? 0,
          ),
        );
      }
      final Object? deltaRaw = map['delta'];
      String? stopReason;
      if (deltaRaw is Map<Object?, Object?>) {
        stopReason = _readString(deltaRaw['stop_reason']);
      }
      if (stopReason != null) {
        final String mapped = switch (stopReason) {
          'tool_use' => 'tool_calls',
          'max_tokens' => 'length',
          _ => 'stop',
        };
        out.add(ProxyFinishEvent(finishReason: mapped));
      }
      return out;
    }

    if (type == 'message_stop') {
      out.add(
        ProxyFinishEvent(
          finishReason: state.sawToolCall ? 'tool_calls' : 'stop',
          isDone: true,
        ),
      );
    }

    return out;
  }

  static List<ProxyStreamEvent> _parseGeminiSse(
    Map<String, dynamic> map,
    UpstreamSseParseState state,
  ) {
    final List<ProxyStreamEvent> out = <ProxyStreamEvent>[];
    if (map['error'] != null) {
      final ExtractedProviderError err =
          AiPayloadMapper.extractErrorFromBody(map);
      out.add(
        ProxyUpstreamErrorEvent(
          message: err.message ?? 'Upstream Gemini stream failed.',
          errorCode: err.code,
        ),
      );
      return out;
    }

    final Object? usageRaw = map['usageMetadata'];
    if (usageRaw is Map<Object?, Object?>) {
      final Map<String, dynamic> usage = _toStringKeyMap(usageRaw);
      out.add(
        ProxyUsageEvent(
          inputTokens: _readInt(usage['promptTokenCount']) ?? 0,
          outputTokens: _readInt(usage['candidatesTokenCount']) ?? 0,
        ),
      );
    }

    final Object? candidatesRaw = map['candidates'];
    if (candidatesRaw is List<Object?> && candidatesRaw.isNotEmpty) {
      final Object? first = candidatesRaw.first;
      if (first is Map<Object?, Object?>) {
        final Map<String, dynamic> candidate = _toStringKeyMap(first);
        final Object? contentRaw = candidate['content'];
        if (contentRaw is Map<Object?, Object?>) {
          final Object? partsRaw = contentRaw['parts'];
          if (partsRaw is List<Object?>) {
            for (final Object? part in partsRaw) {
              if (part is! Map<Object?, Object?>) continue;
              final Map<String, dynamic> partMap = _toStringKeyMap(part);
              final String? text = _readString(partMap['text']);
              if (text != null && text.isNotEmpty) {
                out.add(ProxyTextDeltaEvent(text));
              }
              final Object? fnCallRaw = partMap['functionCall'];
              if (fnCallRaw is Map<Object?, Object?>) {
                final Map<String, dynamic> fnCall = _toStringKeyMap(fnCallRaw);
                final int toolIndex = state.nextToolIndex++;
                state.sawToolCall = true;
                out.add(
                  ProxyToolCallDeltaEvent(
                    index: toolIndex,
                    id: 'call_gemini_$toolIndex',
                    name: _readString(fnCall['name']) ?? 'tool',
                    argumentsDelta: jsonEncode(
                      fnCall['args'] ?? const <String, dynamic>{},
                    ),
                  ),
                );
              }
            }
          }
        }
        final String? finishReason = _readString(candidate['finishReason']);
        if (finishReason != null && finishReason.isNotEmpty) {
          final String mapped = state.sawToolCall
              ? 'tool_calls'
              : (finishReason == 'MAX_TOKENS' ? 'length' : 'stop');
          out.add(ProxyFinishEvent(finishReason: mapped));
        }
      }
    }

    return out;
  }

  static List<ProxyToolDefinition> _parseOpenAiTools(Object? rawTools) {
    if (rawTools is! List<Object?>) {
      return const <ProxyToolDefinition>[];
    }
    final List<ProxyToolDefinition> out = <ProxyToolDefinition>[];
    for (final Object? item in rawTools) {
      if (item is! Map<Object?, Object?>) continue;
      final Map<String, dynamic> map = _toStringKeyMap(item);
      final Object? fnObj = map['function'];
      final Map<String, dynamic> fn =
          fnObj is Map<Object?, Object?> ? _toStringKeyMap(fnObj) : map;
      final String? name = _readString(fn['name']);
      if (name == null || name.isEmpty) continue;
      final Object? params = fn['parameters'];
      out.add(
        ProxyToolDefinition(
          name: name,
          description: _readString(fn['description']),
          parameters:
              params is Map<Object?, Object?> ? _toStringKeyMap(params) : null,
          strict: fn['strict'] is bool ? fn['strict'] as bool : null,
        ),
      );
    }
    return out;
  }

  static List<ProxyToolCall> _extractOpenAiToolCalls(
    Object? rawCalls,
    Map<String, String> toolIdToName,
  ) {
    if (rawCalls is! List<Object?>) {
      return const <ProxyToolCall>[];
    }
    final List<ProxyToolCall> calls = <ProxyToolCall>[];
    for (final Object? item in rawCalls) {
      if (item is! Map<Object?, Object?>) continue;
      final Map<String, dynamic> map = _toStringKeyMap(item);
      final String id = _readString(map['id']) ?? 'call_${calls.length}';
      final Object? fnRaw = map['function'];
      final Map<String, dynamic> fn =
          fnRaw is Map<Object?, Object?> ? _toStringKeyMap(fnRaw) : map;
      final String name = _readString(fn['name']) ?? 'tool';
      final Object? rawArgs = fn['arguments'];
      final String arguments = rawArgs is String
          ? rawArgs
          : (rawArgs != null ? jsonEncode(rawArgs) : '{}');
      toolIdToName[id] = name;
      calls.add(ProxyToolCall(id: id, name: name, arguments: arguments));
    }
    return calls;
  }

  static _ExtractedContent _extractOpenAiContent(Object? value) {
    if (value == null) {
      return const _ExtractedContent('', <ProxyImagePart>[]);
    }
    if (value is String) {
      return _ExtractedContent(value, const <ProxyImagePart>[]);
    }
    if (value is! List<Object?>) {
      return _ExtractedContent(value.toString(), const <ProxyImagePart>[]);
    }

    final StringBuffer text = StringBuffer();
    final List<ProxyImagePart> images = <ProxyImagePart>[];
    for (final Object? part in value) {
      if (part is String) {
        text.write(part);
        continue;
      }
      if (part is! Map<Object?, Object?>) continue;
      final Map<String, dynamic> map = _toStringKeyMap(part);
      final String? type = _readString(map['type'])?.toLowerCase();
      if (type == 'text' ||
          type == 'input_text' ||
          type == 'output_text' ||
          type == 'refusal') {
        final String? chunk =
            _readString(map['text']) ?? _readString(map['refusal']);
        if (chunk != null) {
          text.write(chunk);
        }
      } else if (type == 'image_url' || type == 'input_image') {
        final Object? rawImg = map['image_url'];
        String? url;
        String? detail = _readString(map['detail']);
        if (rawImg is String) {
          url = rawImg;
        } else if (rawImg is Map<Object?, Object?>) {
          final Map<String, dynamic> imgMap = _toStringKeyMap(rawImg);
          url = _readString(imgMap['url']);
          detail ??= _readString(imgMap['detail']);
        }
        if (url != null && url.isNotEmpty) {
          images.add(_parseImageUrl(url, detail));
        }
      }
    }
    return _ExtractedContent(text.toString(), images);
  }

  static ProxyImagePart _parseImageUrl(String url, String? detail) {
    final RegExpMatch? match =
        RegExp(r'^data:([^;]+);base64,(.+)$', dotAll: true).firstMatch(url);
    if (match != null) {
      return ProxyImagePart(
        mimeType: match.group(1)!.trim(),
        base64Data: match.group(2)!.replaceAll(RegExp(r'\s+'), ''),
        detail: detail,
      );
    }
    return ProxyImagePart(url: url, detail: detail);
  }

  static Object _toOpenAiChatToolChoice(Object? choice) {
    if (choice is String) return choice;
    if (choice is Map<Object?, Object?>) {
      final Map<String, dynamic> map = _toStringKeyMap(choice);
      if (map['type'] == 'function' && map['function'] is Map<Object?, Object?>) {
        return map;
      }
      final String? name = _readString(map['name']);
      if (name != null && name.isNotEmpty) {
        return <String, dynamic>{
          'type': 'function',
          'function': <String, dynamic>{'name': name},
        };
      }
      final String? type = _readString(map['type']);
      if (type == 'any') return 'required';
      if (type == 'auto' || type == 'none') return type!;
    }
    return 'auto';
  }

  static Object _toResponsesToolChoice(Object? choice) {
    if (choice is String) return choice;
    if (choice is Map<Object?, Object?>) {
      final Map<String, dynamic> map = _toStringKeyMap(choice);
      final Object? fn = map['function'];
      if (fn is Map<Object?, Object?>) {
        final String? name = _readString(fn['name']);
        if (name != null && name.isNotEmpty) {
          return <String, dynamic>{'type': 'function', 'name': name};
        }
      }
      final String? name = _readString(map['name']);
      if (name != null && name.isNotEmpty) {
        return <String, dynamic>{'type': 'function', 'name': name};
      }
    }
    return 'auto';
  }

  static Map<String, dynamic> _decodeJsonObject(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map<Object?, Object?>) {
        return _toStringKeyMap(decoded);
      }
    } catch (_) {
      // Fall back to empty object when arguments are not valid JSON.
    }
    return const <String, dynamic>{};
  }

  static Map<String, dynamic> _sanitizeGeminiSchema(
    Map<String, dynamic> schema,
  ) {
    final Map<String, dynamic> result = <String, dynamic>{};
    for (final MapEntry<String, dynamic> entry in schema.entries) {
      if (entry.key == r'$schema' ||
          entry.key == 'additionalProperties' ||
          entry.key == 'strict' ||
          entry.key == 'default') {
        continue;
      }
      final dynamic value = entry.value;
      if (value is Map<Object?, Object?>) {
        result[entry.key] = _sanitizeGeminiSchema(_toStringKeyMap(value));
      } else if (value is List<Object?>) {
        result[entry.key] = value
            .map(
              (Object? item) => item is Map<Object?, Object?>
                  ? _sanitizeGeminiSchema(_toStringKeyMap(item))
                  : item,
            )
            .toList(growable: false);
      } else {
        result[entry.key] = value;
      }
    }
    return result;
  }

  static Map<String, dynamic> _toStringKeyMap(Map<Object?, Object?> source) {
    final Map<String, dynamic> out = <String, dynamic>{};
    for (final MapEntry<Object?, Object?> entry in source.entries) {
      if (entry.key != null) {
        out[entry.key.toString()] = entry.value;
      }
    }
    return out;
  }

  static String? _readString(Object? value) => value is String ? value : null;

  static bool _readBool(Object? value, {required bool fallback}) =>
      value is bool ? value : fallback;

  static double? _readDouble(Object? value) =>
      value is num ? value.toDouble() : null;

  static int? _readInt(Object? value) => value is num ? value.toInt() : null;

  static List<String>? _readStopSequences(Object? value) {
    if (value == null) return null;
    if (value is String) return <String>[value];
    if (value is List<Object?>) {
      final List<String> list = value.whereType<String>().toList();
      return list.isEmpty ? null : list;
    }
    return null;
  }
}

class _ExtractedContent {
  const _ExtractedContent(this.text, this.images);

  final String text;
  final List<ProxyImagePart> images;
}
