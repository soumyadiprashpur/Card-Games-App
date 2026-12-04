import 'dart:convert';

import '../net/outbox.dart';
import '../protocol/server_messages.dart';

/// An [Outbox] that records every message, both typed and as the exact JSON
/// a socket would carry (encoded and decoded again, so a message that does
/// not serialize fails here).
class RecordingOutbox implements Outbox {
  RecordingOutbox({String? id}) : id = id ?? 'conn-${_next++}';

  static int _next = 1;

  @override
  final String id;

  final List<ServerMsg> messages = [];
  final List<Map<String, Object?>> wire = [];

  /// Called for every message as it is sent (before it is recorded).
  void Function(ServerMsg msg, Map<String, Object?> wire)? onSend;

  int? closeCode;
  String? closeReason;

  @override
  bool get isClosed => closeCode != null;

  @override
  void send(ServerMsg msg) {
    if (isClosed) return;
    final w =
        (jsonDecode(jsonEncode(msg.toJson())) as Map).cast<String, Object?>();
    onSend?.call(msg, w);
    messages.add(msg);
    wire.add(w);
  }

  @override
  void close(int code, String reason) {
    closeCode ??= code;
    closeReason ??= reason;
  }

  Iterable<T> all<T extends ServerMsg>() => messages.whereType<T>();
  T? last<T extends ServerMsg>() {
    final l = all<T>();
    return l.isEmpty ? null : l.last;
  }

  void clear() {
    messages.clear();
    wire.clear();
  }
}
