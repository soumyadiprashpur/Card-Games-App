/// Frame-level encoding/decoding (server.md §4.1, §8.3). Transport code (S2)
/// calls [decodeClientFrame] on every inbound text frame and
/// [encodeServerMsg] on every outbound message.
library;

import 'dart:convert';

import 'client_messages.dart';
import 'errors.dart';
import 'server_messages.dart';
import 'validation.dart';

/// Decodes one inbound text frame. Throws [ProtocolException]
/// (`bad_request`) for oversize frames, bad JSON, too-deep JSON or an
/// invalid message. (S2 additionally closes the socket with 1009 for an
/// oversize frame before calling this.)
ClientMsg decodeClientFrame(String text,
    {int maxBytes = 8 * 1024, int maxDepth = 8, int maxSeat = defaultMaxSeat}) {
  if (text.length > maxBytes || utf8.encode(text).length > maxBytes) {
    bad('Frame too large.');
  }
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    bad('Malformed JSON.');
  }
  if (jsonDepth(json) > maxDepth) bad('JSON nested too deeply.');
  return ClientMsg.fromJson(json, maxSeat: maxSeat);
}

String encodeServerMsg(ServerMsg msg) => jsonEncode(msg.toJson());

/// Best-effort `rid` extraction from a frame that failed to parse, so the
/// error reply can still carry `re`.
String? ridOf(String text) {
  try {
    final j = jsonDecode(text);
    if (j is Map && j['rid'] is String) {
      final rid = j['rid'] as String;
      if (rid.length <= maxRidLength) return rid;
    }
  } on FormatException {
    // ignore
  }
  return null;
}

/// Convenience used by the session for a failed decode.
ErrorMsg errorForBadFrame(ProtocolException e, String text) =>
    ErrorMsg.from(e, re: ridOf(text));
