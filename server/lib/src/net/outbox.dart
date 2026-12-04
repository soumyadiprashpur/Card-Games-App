import '../protocol/server_messages.dart';

/// Where the server sends messages for one client connection. This is the
/// only way room code talks to a client, so a room can be driven without
/// sockets (tests use `RecordingOutbox`). S2 implements it on a WebSocket
/// (`net/socket_connection.dart`): one ordered send queue per socket,
/// `encodeServerMsg` per message.
///
/// Rules for implementations:
/// - [send] never throws and keeps message order;
/// - after [close], further sends are dropped;
/// - [id] is unique per connection (used to tell an old socket of the same
///   uid from the newest one).
abstract interface class Outbox {
  String get id;
  void send(ServerMsg msg);

  /// Closes the connection with a WebSocket close [code] (e.g. 4001
  /// room_moved, 4002 replaced by a newer connection, 1012 restart).
  void close(int code, String reason);
  bool get isClosed;
}
