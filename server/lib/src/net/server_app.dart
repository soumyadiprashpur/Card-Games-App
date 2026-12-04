/// Wires the whole server: store, auth, bots, clock, registry, the
/// WebSocket endpoint and the HTTP routes. `bin/server.dart` and the
/// transport tests both use [buildServer].
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../auth/authenticator.dart';
import '../auth/dev_authenticator.dart';
import '../bots/bot_runner.dart';
import '../clock/clock.dart';
import '../config.dart';
import '../room/codes.dart';
import '../room/registry.dart';
import '../room/room_policy.dart';
import '../store/memory_store.dart';
import '../store/room_store.dart';
import 'http_routes.dart';
import 'rate_limit.dart';
import 'ws_handler.dart';

/// Builds the per-room timer/takeover policy (S3: `TimerPolicy.new`).
typedef RoomPolicyFactory = RoomPolicy Function();

// =========================================================================
// WIRING: the one place that decides which store / policy / auth / bots
// the server runs with. To plug in later steps:
//   S4: buildServer(config, store: SqliteRoomStore(config.sqlitePath))
//       and `await app.registry.loadActiveRooms()` before `start()`.
//   S3: buildServer(config, policyFactory: TimerPolicy.new) and start the
//       sweeper on `app.registry`.
// =========================================================================

/// Builds a ready-to-start [ServerApp]. Every dependency can be injected
/// (tests); the defaults are the production choices for today:
/// [InMemoryRoomStore], the no-op [RoomPolicy], [DevAuthenticator] when
/// `config.authMode == dev`, [InlineBotRunner], [SystemClock], and a
/// `Random.secure()` [IdGenerator].
ServerApp buildServer(
  ServerConfig config, {
  RoomStore? store,
  RoomPolicyFactory? policyFactory,
  Authenticator? auth,
  BotRunner? bots,
  Clock? clock,
  IdGenerator? ids,
  NetLimits limits = const NetLimits(),
  ServerLogger? logger,
  bool trustProxy = false,
  Map<String, String> env = const {},
  SendTap? tap,
}) {
  final log = logger ?? ServerLogger();
  final theStore = store ?? InMemoryRoomStore();
  final theClock = clock ?? const SystemClock();
  final theAuth = auth ??
      switch (config.authMode) {
        AuthMode.dev => DevAuthenticator(env: env),
        AuthMode.firebase => throw UnsupportedError(
            'AUTH_MODE=firebase is not implemented yet; pass an '
            'Authenticator to buildServer.'),
      };
  final theBots = bots ?? InlineBotRunner();
  final registry = RoomRegistry(
    store: theStore,
    bots: theBots,
    clock: theClock,
    config: config,
    ids: ids ?? IdGenerator(Random.secure()),
    policyFactory: policyFactory,
    log: (m) => log.log(
        m.startsWith('internal') ? 'ERROR' : 'INFO', 'room', {'detail': m}),
  );
  final endpoint = WsEndpoint(
    registry: registry,
    auth: theAuth,
    config: config,
    clock: theClock,
    limits: limits,
    logger: log,
    tap: tap,
  );
  final routes = HttpRoutes(
    endpoint: endpoint,
    store: theStore,
    clock: theClock,
    trustProxy: trustProxy,
  );
  return ServerApp._(
    config: config,
    store: theStore,
    bots: theBots,
    clock: theClock,
    registry: registry,
    endpoint: endpoint,
    routes: routes,
    logger: log,
    limits: limits,
  );
}

/// A built server; [start] listens, [shutdown] drains gracefully.
class ServerApp {
  ServerApp._({
    required this.config,
    required this.store,
    required this.bots,
    required this.clock,
    required this.registry,
    required this.endpoint,
    required this.routes,
    required this.logger,
    required this.limits,
  });

  final ServerConfig config;
  final RoomStore store;
  final BotRunner bots;
  final Clock clock;
  final RoomRegistry registry;
  final WsEndpoint endpoint;
  final HttpRoutes routes;
  final ServerLogger logger;
  final NetLimits limits;

  HttpServer? _http;
  Timer? _metrics;
  Future<void>? _shutdown;

  /// The bound port (after [start]).
  int get port => _http!.port;

  /// Listens on [address]:[port] (defaults: all interfaces, `config.port`;
  /// pass port 0 in tests).
  Future<void> start({Object? address, int? port}) async {
    final http = await HttpServer.bind(
        address ?? InternetAddress.anyIPv4, port ?? config.port);
    http.idleTimeout = const Duration(seconds: 30);
    http.autoCompress = false;
    _http = http;
    http.listen(routes.handle, onError: (Object e) {
      logger.warn('http_listen_error', {'error': '$e'});
    });
    if (limits.metricsInterval > Duration.zero) {
      _metrics = Timer.periodic(limits.metricsInterval, (_) {
        logger.info('metrics', {
          'sockets_open': endpoint.openCount,
          'rooms_open': registry.openRoomCount,
        });
      });
    }
    logger.info('listening', {
      'port': http.port,
      'store': store.runtimeType.toString(),
      'auth': config.authMode.name,
    });
  }

  /// Graceful shutdown (server.md §10.3): stop accepting sockets and
  /// frames, let each room finish its current command (bounded), send
  /// `serverRestarting{retryAfterMs}` and close every socket with 1012,
  /// then close the bot runner and (if [closeStore]) the store.
  Future<void> shutdown({int retryAfterMs = 1000, bool closeStore = true}) =>
      _shutdown ??= _doShutdown(retryAfterMs, closeStore);

  Future<void> _doShutdown(int retryAfterMs, bool closeStore) async {
    logger.info('shutdown_start', {
      'sockets_open': endpoint.openCount,
      'rooms_open': registry.openRoomCount,
    });
    _metrics?.cancel();
    endpoint.markDraining();
    final http = _http;
    if (http != null) {
      try {
        await http.close().timeout(const Duration(seconds: 1));
      } on TimeoutException {
        await http.close(force: true);
      }
    }
    await Future.wait([
      for (final a in registry.actors.toList())
        a.whenIdle().timeout(limits.shutdownActorBudget, onTimeout: () {}),
    ]);
    await endpoint.drain(retryAfterMs: retryAfterMs);
    // Let the rooms process the disconnects (bots pause, timers stop).
    await Future.wait([
      for (final a in registry.actors.toList())
        a.whenIdle().timeout(limits.shutdownActorBudget, onTimeout: () {}),
    ]);
    await bots.close();
    if (closeStore) await store.close();
    logger.info('shutdown_done');
  }
}
