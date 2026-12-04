/// HTTP routes (server.md §10.2): `/ws` (WebSocket upgrade), `/healthz`
/// (liveness), `/readyz` (the store answers), everything else 404. The
/// server speaks plain http/ws; TLS (wss) is terminated by Caddy in front.
library;

import 'dart:async';
import 'dart:io';

import '../clock/clock.dart';
import '../store/room_store.dart';
import 'ws_handler.dart';

/// The client IP: the first `X-Forwarded-For` entry when the direct peer is
/// a trusted proxy ([trustProxy], or a loopback peer such as Caddy on the
/// same host), else the TCP peer address.
String clientIp(HttpRequest req, {bool trustProxy = false}) {
  final peer = req.connectionInfo?.remoteAddress;
  final peerIp = peer?.address ?? 'unknown';
  if (trustProxy || (peer?.isLoopback ?? false)) {
    final xff = req.headers.value('x-forwarded-for');
    if (xff != null && xff.trim().isNotEmpty) {
      final first = xff.split(',').first.trim();
      if (first.isNotEmpty && first.length <= 64) return first;
    }
  }
  return peerIp;
}

class HttpRoutes {
  HttpRoutes({
    required this.endpoint,
    required this.store,
    required this.clock,
    this.trustProxy = false,
    this.readyProbeTimeout = const Duration(seconds: 2),
    this.readyCacheFor = const Duration(seconds: 30),
  });

  final WsEndpoint endpoint;
  final RoomStore store;
  final Clock clock;
  final bool trustProxy;
  final Duration readyProbeTimeout;

  /// A successful store probe is trusted for this long (server.md §10.2).
  final Duration readyCacheFor;
  int _lastOkMs = -1 << 62;

  Future<void> handle(HttpRequest req) async {
    try {
      switch (req.uri.path) {
        case '/ws':
          await endpoint.handleUpgrade(
              req, clientIp(req, trustProxy: trustProxy));
          return;
        case '/healthz' when req.method == 'GET' || req.method == 'HEAD':
          await _text(req, HttpStatus.ok, 'ok');
          return;
        case '/readyz' when req.method == 'GET' || req.method == 'HEAD':
          final ok = !endpoint.draining && await _storeReady();
          await _text(req, ok ? HttpStatus.ok : HttpStatus.serviceUnavailable,
              ok ? 'ready' : 'not ready');
          return;
        default:
          await _text(req, HttpStatus.notFound, 'not found');
      }
    } catch (e) {
      endpoint.logger.warn('http_error', {'path': req.uri.path, 'error': '$e'});
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<bool> _storeReady() async {
    final now = clock.nowMs();
    if (now - _lastOkMs < readyCacheFor.inMilliseconds) return true;
    try {
      await store.findOpenRoomByCode('000000').timeout(readyProbeTimeout);
      _lastOkMs = clock.nowMs();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _text(HttpRequest req, int status, String body) async {
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.text
      ..headers.set('Cache-Control', 'no-store');
    if (req.method != 'HEAD') req.response.write(body);
    await req.response.close();
  }
}
