/// Entry point: `dart run bin/server.dart` (or the AOT binary in Docker).
///
/// Env: PORT (8080), STORE (memory|sqlite), AUTH_MODE (dev|firebase),
/// SQLITE_PATH, MIN_APP_VERSION, timer overrides (see ServerConfig.fromEnv),
/// TRUST_PROXY=1 (take the client IP from X-Forwarded-For; set it when the
/// server runs behind Caddy in Docker, where the proxy is not loopback),
/// LOG_DEBUG=1.
library;

import 'dart:async';
import 'dart:io';

import 'package:cardgame_server/src/config.dart';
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
  if (config.store == StoreKind.sqlite) {
    // S4 wires SqliteRoomStore here (see buildServer's WIRING note).
    logger.error('bad_config', {'error': 'STORE=sqlite is not wired yet'});
    exitCode = 2;
    return;
  }

  final app = buildServer(
    config,
    logger: logger,
    env: env,
    trustProxy: env['TRUST_PROXY'] == '1',
  );
  await app.start();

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
