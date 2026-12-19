import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

/// A single Server-Sent Event parsed from an HTTP byte stream.
@immutable
class SseEvent {
  const SseEvent({
    this.event,
    required this.data,
  });

  final String? event;
  final String data;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is SseEvent && other.event == event && other.data == data;
  }

  @override
  int get hashCode => Object.hash(event, data);

  @override
  String toString() {
    return 'SseEvent(event: $event, dataLength: ${data.length})';
  }
}

/// Decodes a raw byte stream into spec-compliant [SseEvent] items.
///
/// Uses streaming [Utf8Decoder] + [LineSplitter] so multi-byte UTF-8
/// characters split across arbitrary TCP chunks are never corrupted.
Stream<SseEvent> parseSseByteStream(Stream<List<int>> byteStream) async* {
  final Stream<String> lines = const Utf8Decoder(allowMalformed: true)
      .bind(byteStream)
      .transform(const LineSplitter());

  String? currentEvent;
  final List<String> dataLines = <String>[];

  await for (final String line in lines) {
    if (line.isEmpty) {
      if (dataLines.isNotEmpty) {
        yield SseEvent(
          event: currentEvent,
          data: dataLines.join('\n'),
        );
        dataLines.clear();
      }
      currentEvent = null;
      continue;
    }

    // Per SSE spec, lines starting with ':' are comments/keep-alives.
    if (line.startsWith(':')) {
      continue;
    }

    final int colonIndex = line.indexOf(':');
    final String field = colonIndex == -1 ? line : line.substring(0, colonIndex);
    String value = colonIndex == -1 ? '' : line.substring(colonIndex + 1);
    if (value.startsWith(' ')) {
      value = value.substring(1);
    }

    if (field == 'event') {
      currentEvent = value.isEmpty ? null : value;
    } else if (field == 'data') {
      dataLines.add(value);
    }
  }

  // Flush any trailing event that was not followed by a final blank line.
  if (dataLines.isNotEmpty) {
    yield SseEvent(
      event: currentEvent,
      data: dataLines.join('\n'),
    );
  }
}

/// Drains a Dio [ResponseBody] byte stream into a single UTF-8 string.
///
/// Primarily used to extract provider error JSON when a `ResponseType.stream`
/// request returns a non-2xx HTTP status code.
Future<String> readResponseBodyAsString(ResponseBody body) async {
  final StringBuffer buffer = StringBuffer();
  final Stream<String> decoded =
      const Utf8Decoder(allowMalformed: true).bind(body.stream);

  await for (final String chunk in decoded) {
    buffer.write(chunk);
  }
  return buffer.toString();
}
