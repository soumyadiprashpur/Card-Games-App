/// One client connection's protocol state machine, independent of the
/// transport. S2's WebSocket handler creates one [ClientSession] per socket,
/// feeds it every text frame ([handleFrame]) and calls [connectionClosed]
/// when the socket goes away. Tests drive it directly with a
/// `RecordingOutbox`.
library;

import 'dart:async';

import '../auth/authenticator.dart';
import '../clock/clock.dart';
import '../config.dart';
import '../net/outbox.dart';
import '../protocol/client_messages.dart';
import '../protocol/codec.dart';
import '../protocol/errors.dart';
import '../protocol/server_messages.dart';
import '../protocol/validation.dart';
import '../room/registry.dart';

/// WebSocket close codes used by the session (server.md §4.1, §8.2).
abstract final class CloseCodes {
  static const helloRequired = 4000;
  static const roomMoved = 4001;
  static const replaced = 4002;
  static const idle = 4003;
  static const policy = 4008;
  static const restart = 1012;
}

class ClientSession {
  ClientSession({
    required this.outbox,
    required this.auth,
    required this.registry,
    required this.config,
    required this.clock,
  });

  final Outbox outbox;
  final Authenticator auth;
  final RoomRegistry registry;
  final ServerConfig config;
  final Clock clock;

  AuthedUser? _user;
  String? _name;
  Hello? _helloMsg;
  Future<void> _tail = Future<void>.value();

  /// The authenticated user, once `hello` succeeded.
  AuthedUser? get user => _user;
  String? get name => _name;

  /// Decodes and handles one inbound text frame (in order).
  Future<void> handleFrame(String text) {
    final ClientMsg msg;
    try {
      msg = decodeClientFrame(text,
          maxBytes: config.maxFrameBytes,
          maxDepth: config.maxJsonDepth,
          maxSeat: maxSeatIndex);
    } on ProtocolException catch (e) {
      outbox.send(errorForBadFrame(e, text));
      if (_user == null) outbox.close(CloseCodes.helloRequired, 'bad hello');
      return Future.value();
    }
    return handle(msg);
  }

  /// Handles a parsed message. Messages of one session are processed one at
  /// a time, in arrival order.
  Future<void> handle(ClientMsg msg) {
    final c = Completer<void>();
    _tail = _tail.then((_) async {
      try {
        await _handle(msg);
      } on ProtocolException catch (e) {
        outbox.send(ErrorMsg.from(e, re: msg.rid));
      } catch (e) {
        outbox.send(ErrorMsg(
            re: msg.rid, code: ErrorCode.internal, message: 'Internal error.'));
      } finally {
        c.complete();
      }
    });
    return c.future;
  }

  /// The transport closed: the seat (if any) becomes disconnected.
  Future<void> connectionClosed() {
    final c = Completer<void>();
    _tail = _tail.then((_) async {
      try {
        final u = _user;
        if (u == null) return;
        final roomId = await registry.roomIdForUid(u.uid);
        if (roomId == null) return;
        final actor = await registry.actorFor(roomId);
        await actor?.detach(u.uid, outbox);
      } finally {
        c.complete();
      }
    });
    return c.future;
  }

  static String fallbackName(String uid) {
    var h = 0x811C9DC5;
    for (final u in uid.codeUnits) {
      h = ((h ^ u) * 0x01000193) & 0xFFFFFFFF;
    }
    return 'Player ${(h % 10000).toString().padLeft(4, '0')}';
  }

  Future<void> _handle(ClientMsg msg) async {
    final user = _user;
    if (user == null) {
      if (msg is! Hello) {
        outbox.send(ErrorMsg(
            re: msg.rid,
            code: ErrorCode.unauthenticated,
            message: 'Send hello first.'));
        outbox.close(CloseCodes.helloRequired, 'hello required');
        return;
      }
      await _hello(msg);
      return;
    }
    switch (msg) {
      case Hello():
        outbox.send(ErrorMsg(
            re: msg.rid,
            code: ErrorCode.badRequest,
            message: 'Already said hello.'));
        outbox.close(CloseCodes.policy, 'second hello');
      case Ping():
        outbox.send(Pong(re: msg.rid, ts: msg.ts, serverNow: clock.nowMs()));
      case CreateRoom():
        await registry.createRoom(user.uid, _name!, msg, outbox);
      case JoinRoom():
        await registry.joinRoom(user.uid, _name!, msg, outbox,
            canPlay: (g) => _helloMsg?.supports(g) ?? g == GameKind.twentyNine);
      default:
        final roomId = await registry.roomIdForUid(user.uid);
        final actor = roomId == null ? null : await registry.actorFor(roomId);
        // Seats above 3 parse (poker rooms have up to 10), but are only
        // valid in a room that has them: elsewhere they stay `bad_request`
        // exactly as in protocol v1.
        final seatMax = switch (msg) {
          Sit(:final seat) => seat,
          Swap(:final a, :final b) => a > b ? a : b,
          _ => null,
        };
        if (seatMax != null &&
            seatMax > defaultMaxSeat &&
            (actor == null || seatMax >= actor.room.seatCount)) {
          throw const ProtocolException(
              ErrorCode.badRequest, 'Field "seat" is out of range.');
        }
        if (actor == null) {
          throw const ProtocolException(
              ErrorCode.notInRoom, 'You are not in a room.');
        }
        await actor.handle(user.uid, msg, outbox);
    }
  }

  Future<void> _hello(Hello msg) async {
    if (msg.protocol != config.protocolVersion ||
        compareAppVersions(msg.appVersion, config.minAppVersion) < 0) {
      outbox.send(ErrorMsg(
        re: msg.rid,
        code: ErrorCode.upgradeRequired,
        message: 'Please update the app.',
        minAppVersion: config.minAppVersion,
      ));
      return;
    }
    final AuthedUser user;
    try {
      user = await auth.verify(msg.token);
    } on AuthException catch (e) {
      outbox.send(ErrorMsg(re: msg.rid, code: e.code, message: e.message));
      return;
    }
    _user = user;
    _helloMsg = msg;
    _name = sanitizeName(msg.name,
            min: config.nameMinLength, max: config.nameMaxLength) ??
        fallbackName(user.uid);
    final current = await registry.roomIdForUid(user.uid);
    final open = current == null ? null : await registry.actorFor(current);
    outbox.send(Welcome(
      re: msg.rid,
      uid: user.uid,
      name: _name!,
      serverNow: clock.nowMs(),
      protocol: config.protocolVersion,
      roomId: open?.roomId,
    ));
    if (msg.roomId != null) {
      if (open == null || open.roomId != msg.roomId) {
        throw const ProtocolException(
            ErrorCode.roomNotFound, 'Room not found.');
      }
      await open.attach(user.uid, outbox);
    }
  }
}
