// Test support: the real game server (server/ package, dev_dependency)
// running in process on a loopback port, behind a TCP proxy so tests can
// sever connections and restart the server at the same address. Plus a
// client factory that builds an isolated ProviderContainer per player.
//
// The shipped app never imports the server package; only tests do.
// ignore_for_file: implementation_imports

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart' as srv;
import 'package:cardgame_server/src/net/rate_limit.dart' as srv;
import 'package:cardgame_server/src/net/server_app.dart' as srv;
import 'package:cardgame_server/src/net/ws_handler.dart' as srv;
import 'package:cardgame_server/testing.dart' as srvt;
import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:twentynine/src/online/online_providers.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart' show supportedGames;
import 'package:twentynine/src/online/room_socket.dart';

/// Fast pacing for real-time socket tests.
const srv.ServerConfig fastConfig = srv.ServerConfig(
  botDelay: Duration(milliseconds: 2),
  botJitter: Duration.zero,
  trickHold: Duration(milliseconds: 1),
  revealPause: Duration(milliseconds: 1),
  handPause: Duration(milliseconds: 60),
  pokerHandPause: Duration(milliseconds: 60),
);

const srv.NetLimits fastLimits = srv.NetLimits(
  metricsInterval: Duration.zero,
  messagesPerSecond: 1000,
  messageBurst: 2000,
  actionsPerSecond: 1000,
  actionBurst: 2000,
  newSocketsPerIpPerMinute: 100000,
  joinsPerIpPerMinute: 100000,
  joinsPerUidPerMinute: 100000,
  failedJoinsBeforeLockout: 100000,
);

/// A frame the server sent, with the recipient uid.
class SentFrame {
  SentFrame(this.uid, this.msg, this.frame);
  final String? uid;
  final srv.ServerMsg msg;
  final String frame;
}

/// Forwards loopback TCP to the current backend port.
class TcpProxy {
  TcpProxy._(this._server, this.targetPort) {
    _server.listen((client) async {
      try {
        final up = await Socket.connect(
          InternetAddress.loopbackIPv4,
          targetPort,
        );
        final pair = [client, up];
        _pairs.add(pair);
        void kill() {
          _pairs.remove(pair);
          client.destroy();
          up.destroy();
        }

        client.listen(
          up.add,
          onDone: kill,
          onError: (Object _) => kill(),
          cancelOnError: true,
        );
        up.listen(
          client.add,
          onDone: kill,
          onError: (Object _) => kill(),
          cancelOnError: true,
        );
      } on Object {
        client.destroy();
      }
    });
  }

  static Future<TcpProxy> start(int targetPort) async => TcpProxy._(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    targetPort,
  );

  final ServerSocket _server;
  int targetPort;
  final List<List<Socket>> _pairs = [];

  int get port => _server.port;

  /// Drops every live connection abruptly (no close frames).
  void severAll() {
    for (final p in _pairs.toList()) {
      for (final s in p) {
        s.destroy();
      }
    }
    _pairs.clear();
  }

  Future<void> close() async {
    severAll();
    await _server.close();
  }
}

/// The real server in process, reached through a [TcpProxy].
class LocalServer {
  LocalServer._(this.store, this.proxy);

  final srv.RoomStore store;
  final TcpProxy proxy;
  late srv.ServerApp app;
  final List<SentFrame> sent = [];
  final srvt.PrivacyAuditor auditor = srvt.PrivacyAuditor();
  int _seed = 1;

  Uri get wsUri => Uri.parse('ws://127.0.0.1:${proxy.port}/ws');
  srv.RoomRegistry get registry => app.registry;

  static Future<LocalServer> start({
    srv.ServerConfig config = fastConfig,
  }) async {
    final store = srv.InMemoryRoomStore();
    final ls = LocalServer._(store, await TcpProxy.start(1));
    await ls._boot(config);
    return ls;
  }

  Future<void> _boot(srv.ServerConfig config) async {
    app = srv.buildServer(
      config,
      store: store,
      bots: srv.InlineBotRunner(
        botFor: srvt.fastTestBot,
        pokerBotFor: srvt.fastTestPokerBot,
      ),
      ids: srv.IdGenerator(Random(_seed++)),
      limits: fastLimits,
      logger: srv.ServerLogger(sink: (_) {}),
      tap: (conn, msg, frame) {
        final uid = conn.uid;
        sent.add(SentFrame(uid, msg, frame));
        if (uid == null) return;
        final wire = (jsonDecode(frame) as Map).cast<String, Object?>();
        srv.RoomActor? actor;
        for (final a in app.registry.actors) {
          if (a.room.seatOf(uid) != null) actor = a;
        }
        if (actor == null) {
          auditor.checkDetached(uid, msg, wire);
        } else {
          auditor.check(actor, uid, msg, wire);
        }
      },
    );
    await app.registry.loadActiveRooms();
    await app.start(address: InternetAddress.loopbackIPv4, port: 0);
    proxy.targetPort = app.port;
  }

  /// Graceful restart (`serverRestarting` + close 1012), then a new server
  /// on the same store, reachable at the same address.
  Future<void> restart({
    int retryAfterMs = 100,
    srv.ServerConfig config = fastConfig,
  }) async {
    await app.shutdown(retryAfterMs: retryAfterMs, closeStore: false);
    await _boot(config);
  }

  /// Frames sent to [uid].
  Iterable<SentFrame> framesTo(String uid) => sent.where((f) => f.uid == uid);

  Future<void> stop() async {
    await app.shutdown(retryAfterMs: 10);
    await proxy.close();
  }
}

/// One player: its own ProviderContainer (store, identity, socket).
class TestClient {
  TestClient._(this.container, this.store, this.uid, this.frames);

  final ProviderContainer container;
  final MemoryOnlineStore store;
  final String uid;

  /// Every raw inbound frame this client received (all sockets).
  final List<String> frames;
  final List<OnlineRoomState> history = [];

  static TestClient create(
    LocalServer server, {
    required String uid,
    String name = 'Player',
    String appVersion = '1.0.0+1',
    MemoryOnlineStore? store,
    OnlineTimings timings = const OnlineTimings(
      resendAfter: Duration(milliseconds: 400),
      requestTimeout: Duration(seconds: 5),
      connectTimeout: Duration(seconds: 5),
    ),
  }) {
    final st =
        store ??
        MemoryOnlineStore(
          identity: OnlineIdentity(uid: uid, displayName: name),
        );
    final frames = <String>[];
    final container = ProviderContainer(
      overrides: [
        onlineStoreProvider.overrideWithValue(st),
        onlineServerUrlProvider.overrideWithValue(server.wsUri),
        onlineAppVersionProvider.overrideWithValue(appVersion),
        onlineTimingsProvider.overrideWithValue(timings),
        roomSocketFactoryProvider.overrideWith(
          (ref) => (resume) {
            final s = RoomSocket(
              url: server.wsUri,
              tokens: ref.read(tokenSourceProvider),
              appVersion: appVersion,
              displayName: () => name,
              resume: resume,
              backoff: const BackoffPolicy(
                initial: Duration(milliseconds: 40),
                max: Duration(milliseconds: 300),
              ),
              pingInterval: const Duration(seconds: 2),
              games: supportedGames,
            );
            s.debugOnFrame = frames.add;
            return s;
          },
        ),
      ],
    );
    final c = TestClient._(container, st, uid, frames);
    container.listen<OnlineRoomState>(
      onlineRoomProvider,
      (_, next) => c.history.add(next),
      fireImmediately: true,
    );
    return c;
  }

  OnlineRoomController get ctrl => container.read(onlineRoomProvider.notifier);
  OnlineRoomState get state => container.read(onlineRoomProvider);
  RoomSocket get socket => ctrl.socket;

  /// Waits until [test] holds for the state (checked on every change).
  Future<OnlineRoomState> until(
    bool Function(OnlineRoomState s) test, {
    Duration timeout = const Duration(seconds: 20),
    String? what,
  }) async {
    if (test(state)) return state;
    final done = Completer<OnlineRoomState>();
    final sub = container.listen<OnlineRoomState>(onlineRoomProvider, (
      _,
      next,
    ) {
      if (!done.isCompleted && test(next)) done.complete(next);
    });
    try {
      return await done.future.timeout(
        timeout,
        onTimeout: () => throw TimeoutException(
          'Timed out waiting for ${what ?? 'a state'}; last: '
          'conn=${state.connection} room=${state.room?.status} '
          'v=${state.match?.stateVersion} phase=${state.match?.view.phase} '
          'pending=${state.pending != null} error=${state.error}',
        ),
      );
    } finally {
      sub.close();
    }
  }

  /// Plays for this seat until [stop] holds: the first legal move (or a
  /// MediumBot choice), acking hand results. Returns moves sent.
  Future<int> autoplay({
    required bool Function(OnlineRoomState s) stop,
    Duration timeout = const Duration(seconds: 60),
    bool smart = true,
  }) async {
    var sent = 0;
    final rng = Rng(uid.hashCode);
    final end = DateTime.now().add(timeout);
    while (!stop(state)) {
      if (DateTime.now().isAfter(end)) {
        throw TimeoutException(
          'autoplay timed out; v=${state.match?.stateVersion}',
        );
      }
      final s = state;
      if (s.handToAck != null) ctrl.ackHand();
      final legal = s.legal;
      if (legal.isNotEmpty) {
        final move = smart
            ? const MediumBot().choose(s.match!.view, legal, rng)
            : legal.first;
        sent++;
        await ctrl.play(move);
        continue;
      }
      await until(
        (n) =>
            stop(n) ||
            n.legal.isNotEmpty ||
            n.handToAck != null ||
            n.match?.stateVersion != s.match?.stateVersion,
        timeout: end.difference(DateTime.now()) + const Duration(seconds: 1),
        what: 'my turn',
      );
    }
    return sent;
  }

  Future<void> dispose() async {
    container.dispose();
    // Let the socket close.
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Keys that must never appear in any frame a client receives.
const forbiddenWireKeys = {'hands', 'deck', 'matchSeed', 'faceDown', 'token'};

bool hasForbiddenKey(Object? v) {
  if (v is Map) {
    for (final e in v.entries) {
      if (forbiddenWireKeys.contains(e.key)) return true;
      if (hasForbiddenKey(e.value)) return true;
    }
  } else if (v is List) {
    return v.any(hasForbiddenKey);
  }
  return false;
}

bool isMatchOver(OnlineRoomState s) => s.match?.matchOver ?? false;
