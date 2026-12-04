/// Entry point: `dart run bin/server.dart`, or `bin/server` of the `dart build cli` bundle.
///
/// Env: PORT (8080), STORE (memory|sqlite), AUTH_MODE (dev|firebase),
/// SQLITE_PATH (with STORE=sqlite; open rooms are reloaded at boot),
/// MIN_APP_VERSION, timer overrides (see ServerConfig.fromEnv),
/// BIND_ADDRESS (default 0.0.0.0; 127.0.0.1 behind Caddy on the same VM),
/// TRUST_PROXY=1 (take the client IP from X-Forwarded-For; set it when the
/// server runs behind Caddy in Docker, where the proxy is not loopback),
/// LIMIT_LOOPBACK=1 (apply the per-IP limits to 127.0.0.1 even with
/// AUTH_MODE=dev; by default local dev clients, e.g. an emulator via
/// 10.0.2.2, are exempt), LOG_DEBUG=1.
library;

import 'dart:async';
import 'dart:io';

import 'package:cardgame_server/src/config.dart';
import 'package:cardgame_server/src/store/room_store.dart';
import 'package:cardgame_server/src/net/rate_limit.dart';
import 'package:cardgame_server/src/net/server_app.dart';
import 'package:cardgame_server/src/net/ws_handler.dart';

Future<void> main() async {
  final env = Platform.environment;
  final logger = ServerLogger(debug: env['LOG_DEBUG'] == '1');
  final ServerConfig config;
  try {
    config = ServerConfig.fromEnv(env);
  } on FormatException catch (e) {
    logger.error('bad_config', {'error': e.message});
    exitCode = 2;
    return;
  }
  final RoomStore store;
  try {
    store = await openStoreFor(config);
  } catch (e) {
    // Bad path, permissions, a newer schema than this build knows, ...
    logger.error('store_open_failed',
        {'store': config.store.name, 'error': '$e'});
    exitCode = 1;
    return;
  }

  final app = await bootServer(
    config,
    store: store,
    logger: logger,
    env: env,
    trustProxy: env['TRUST_PROXY'] == '1',
    limits: NetLimits(limitLoopbackInDev: env['LIMIT_LOOPBACK'] == '1'),
    address: env['BIND_ADDRESS'] ?? InternetAddress.anyIPv4,
  );

  var stopping = false;
  Future<void> stop(ProcessSignal s) async {
    if (stopping) return;
    stopping = true;
    logger.info('signal', {'signal': s.toString()});
    // 10 s budget (server.md §10.3).
    await app.shutdown().timeout(const Duration(seconds: 9), onTimeout: () {
      logger.warn('shutdown_timeout');
    });
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(stop);
  if (!Platform.isWindows) ProcessSignal.sigterm.watch().listen(stop);
}
