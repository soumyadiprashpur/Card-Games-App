/// The WebSocket transport of one client: a small RFC 6455 server-side
/// codec ([WsSocket]) over a raw TCP [Socket], and [SocketConnection], the
/// [Outbox] the room code sends through.
///
/// Why not `dart:io`'s `WebSocket`: it refuses to send close code 1012
/// (`CloseCodes.restart`, server.md §10.3), and it buffers a whole message
/// before we could check its size. This codec reads the frame header first,
/// so an inbound message over `maxFrameBytes` is refused (1009) without
/// being buffered. No extensions (no permessage-deflate) are negotiated.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../net/outbox.dart';
import '../protocol/codec.dart';
import '../protocol/server_messages.dart';

/// WebSocket close codes used by the transport itself (RFC 6455 §7.4.1).
abstract final class WsClose {
  static const normal = 1000;
  static const goingAway = 1001;
  static const protocolError = 1002;
  static const unsupportedData = 1003; // binary frame
  static const invalidPayload = 1007; // bad UTF-8
  static const tooBig = 1009;
  static const internalError = 1011;
  static const tryAgainLater = 1013;
}

const _wsGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

/// Checks a WebSocket upgrade request; returns null if it is fine, else a
/// short reason (the caller answers 400 / 426).
String? checkUpgradeRequest(HttpRequest req) {
  if (req.method != 'GET') return 'method';
  final upgrade = req.headers.value(HttpHeaders.upgradeHeader) ?? '';
  if (upgrade.toLowerCase() != 'websocket') return 'upgrade';
  final conn = req.headers[HttpHeaders.connectionHeader] ?? const [];
  final hasUpgrade = conn
      .expand((v) => v.split(','))
      .any((t) => t.trim().toLowerCase() == 'upgrade');
  if (!hasUpgrade) return 'connection';
  if (req.headers.value('sec-websocket-version') != '13') return 'version';
  final key = req.headers.value('sec-websocket-key');
  if (key == null) return 'key';
  try {
    if (base64.decode(key.trim()).length != 16) return 'key';
  } on FormatException {
    return 'key';
  }
  return null;
}

/// Completes the handshake of a request that passed [checkUpgradeRequest]
/// and returns the raw socket.
Future<Socket> acceptUpgrade(HttpRequest req) {
  final key = req.headers.value('sec-websocket-key')!.trim();
  final accept = base64.encode(sha1.convert(utf8.encode(key + _wsGuid)).bytes);
  final res = req.response
    ..statusCode = HttpStatus.switchingProtocols
    ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
    ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
    ..headers.set('Sec-WebSocket-Accept', accept)
    ..contentLength = 0;
  return res.detachSocket();
}

/// Server side of one WebSocket over [socket]. Inbound text messages go to
/// [onText], binary ones to [onBinary]; [done] completes once the TCP
/// connection is gone (whichever side closed it). Pings are answered
/// automatically. Protocol errors close the socket with the RFC code.
class WsSocket {
  WsSocket(
    this._socket, {
    required this.maxMessageBytes,
    required this.onText,
    this.onBinary,
    this.closeTimeout = const Duration(seconds: 3),
  }) {
    _sub = _socket.listen(_onData,
        onError: (Object _) => _destroy(), onDone: _destroy);
    _socket.done.then((_) => _destroy(), onError: (Object _) => _destroy());
  }

  final Socket _socket;
  final int maxMessageBytes;
  final void Function(String text) onText;

  /// Called for a binary message; the socket is closed with 1003 right
  /// after (no binary frames in protocol v1).
  final void Function()? onBinary;
  final Duration closeTimeout;

  late final StreamSubscription<Uint8List> _sub;
  final Completer<void> _done = Completer<void>();
  final BytesBuilder _in = BytesBuilder(copy: false);
  Uint8List _buf = Uint8List(0);
  int _pos = 0;

  // Fragmented message in progress.
  BytesBuilder? _frag;

  bool _closeSent = false;
  bool _destroyed = false;
  bool _finishing = false;
  Timer? _closeTimer;

  /// Close code/reason received from the peer (if any) and sent by us.
  int? peerCloseCode;
  int? sentCloseCode;
  String? sentCloseReason;

  /// Completes when the TCP connection is gone.
  Future<void> get done => _done.future;
  bool get isClosing => _closeSent || _destroyed;

  /// Sends one text message (dropped once closing). Never throws.
  void sendText(String text) {
    if (isClosing) return;
    _write(1, utf8.encode(text));
  }

  /// Starts the closing handshake with [code] (sent once).
  void close(int code, [String reason = '']) {
    if (isClosing) return;
    _closeSent = true;
    sentCloseCode = code;
    sentCloseReason = reason;
    var r = utf8.encode(reason);
    if (r.length > 123) r = r.sublist(0, 123);
    final payload = Uint8List(2 + r.length)
      ..[0] = code >> 8
      ..[1] = code & 0xFF
      ..setRange(2, 2 + r.length, r);
    _write(8, payload);
    // Half-close our side once the close frame is flushed; drop TCP if the
    // peer does not answer in time.
    _closeTimer = Timer(closeTimeout, _destroy);
    if (peerCloseCode != null) _finish();
  }

  /// Drops the TCP connection immediately.
  void destroy() => _destroy();

  void _finish() {
    // Both close frames exchanged: flush (close() flushes our side) and
    // drop TCP.
    if (_destroyed || _finishing) return;
    _finishing = true;
    try {
      _socket
          .close()
          .then((_) => _destroy(), onError: (Object _) => _destroy());
    } catch (_) {
      _destroy();
    }
  }

  void _write(int opcode, List<int> payload) {
    if (_destroyed) return;
    final n = payload.length;
    final header = BytesBuilder(copy: false)..addByte(0x80 | opcode);
    if (n < 126) {
      header.addByte(n);
    } else if (n < 65536) {
      header
        ..addByte(126)
        ..addByte(n >> 8)
        ..addByte(n & 0xFF);
    } else {
      header.addByte(127);
      final b = ByteData(8)..setUint64(0, n);
      header.add(b.buffer.asUint8List());
    }
    header.add(payload);
    try {
      _socket.add(header.takeBytes());
    } catch (_) {
      _destroy();
    }
  }

  void _destroy() {
    if (_destroyed) return;
    _destroyed = true;
    _closeTimer?.cancel();
    _sub.cancel();
    try {
      _socket.destroy();
    } catch (_) {}
    if (!_done.isCompleted) _done.complete();
  }

  void _fail(int code, String reason) {
    _frag = null;
    _in.clear();
    _buf = Uint8List(0);
    _pos = 0;
    close(code, reason);
  }

  void _onData(Uint8List chunk) {
    if (_destroyed) return;
    if (_pos < _buf.length) _in.add(Uint8List.sublistView(_buf, _pos));
    _in.add(chunk);
    _buf = _in.takeBytes();
    _pos = 0;
    while (!_destroyed && _parseOne()) {}
    if (_pos >= _buf.length) {
      _buf = Uint8List(0);
      _pos = 0;
    }
  }

  /// Parses one frame from `_buf[_pos..]`; returns false if more bytes are
  /// needed or the connection is failing.
  bool _parseOne() {
    final avail = _buf.length - _pos;
    if (avail < 2) return false;
    final b0 = _buf[_pos], b1 = _buf[_pos + 1];
    final fin = b0 & 0x80 != 0;
    final rsv = b0 & 0x70;
    final opcode = b0 & 0x0F;
    final masked = b1 & 0x80 != 0;
    var len = b1 & 0x7F;
    var hdr = 2;
    if (len == 126) {
      if (avail < 4) return false;
      len = (_buf[_pos + 2] << 8) | _buf[_pos + 3];
      hdr = 4;
    } else if (len == 127) {
      if (avail < 10) return false;
      final bd = ByteData.sublistView(_buf, _pos + 2, _pos + 10);
      final hi = bd.getUint32(0);
      final lo = bd.getUint32(4);
      if (hi != 0) {
        // Way over any limit (and over 2^32 bytes).
        _closeTooBigOrProtocol(opcode);
        return false;
      }
      len = lo;
      hdr = 10;
    }
    if (_closeSent) {
      // After our close frame only a close frame matters; still parse to
      // find it, but never buffer large payloads.
      if (opcode != 8 && len > 125) {
        _destroy();
        return false;
      }
    }
    if (rsv != 0) {
      _fail(WsClose.protocolError, 'rsv');
      return false;
    }
    if (!masked) {
      _fail(WsClose.protocolError, 'unmasked');
      return false;
    }
    final isControl = opcode >= 8;
    if (isControl && (!fin || len > 125)) {
      _fail(WsClose.protocolError, 'control');
      return false;
    }
    if (!isControl) {
      if (opcode != 0 && opcode != 1 && opcode != 2) {
        _fail(WsClose.protocolError, 'opcode');
        return false;
      }
      if (opcode == 2) {
        if (!_closeSent) onBinary?.call();
        _fail(WsClose.unsupportedData, 'binary');
        return false;
      }
      if (opcode == 0 && _frag == null) {
        _fail(WsClose.protocolError, 'continuation');
        return false;
      }
      if (opcode == 1 && _frag != null) {
        _fail(WsClose.protocolError, 'interleaved');
        return false;
      }
      final soFar = _frag?.length ?? 0;
      if (soFar + len > maxMessageBytes) {
        _fail(WsClose.tooBig, 'too big');
        return false;
      }
    } else if (opcode != 8 && opcode != 9 && opcode != 10) {
      _fail(WsClose.protocolError, 'opcode');
      return false;
    }
    if (avail < hdr + 4 + len) return false;
    final mask = Uint8List.sublistView(_buf, _pos + hdr, _pos + hdr + 4);
    final start = _pos + hdr + 4;
    final payload = Uint8List(len);
    for (var i = 0; i < len; i++) {
      payload[i] = _buf[start + i] ^ mask[i & 3];
    }
    _pos = start + len;

    switch (opcode) {
      case 8:
        _onClose(payload);
        return false;
      case 9:
        _write(10, payload);
        return true;
      case 10:
        return true;
    }
    if (_closeSent) return true; // ignore data after our close
    if (opcode == 1 && fin) {
      _deliver(payload);
    } else {
      (_frag ??= BytesBuilder(copy: false)).add(payload);
      if (fin) {
        final all = _frag!.takeBytes();
        _frag = null;
        _deliver(all);
      }
    }
    return !_destroyed;
  }

  void _closeTooBigOrProtocol(int opcode) {
    if (opcode == 2) {
      _fail(WsClose.unsupportedData, 'binary');
    } else if (opcode >= 8) {
      _fail(WsClose.protocolError, 'control');
    } else {
      _fail(WsClose.tooBig, 'too big');
    }
  }

  void _deliver(Uint8List bytes) {
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      _fail(WsClose.invalidPayload, 'utf8');
      return;
    }
    onText(text);
  }

  void _onClose(Uint8List payload) {
    if (payload.length == 1) {
      peerCloseCode = WsClose.protocolError;
      if (!_closeSent) close(WsClose.protocolError, 'close');
      _finish();
      return;
    }
    final code = payload.length >= 2
        ? (payload[0] << 8) | payload[1]
        : 1005; // no status received
    peerCloseCode = code;
    if (!_closeSent) {
      // Echo the peer's code when it is one we may send.
      final echo = (code >= 1000 && code <= 1003) ||
              (code >= 1007 && code <= 1014) ||
              (code >= 3000 && code <= 4999)
          ? code
          : WsClose.normal;
      close(echo);
    }
    _finish();
  }
}

/// The [Outbox] of one WebSocket client (server.md §4.5): one ordered send
/// queue (the socket's write buffer), `encodeServerMsg` per message, [send]
/// never throws and drops everything after [close].
class SocketConnection implements Outbox {
  SocketConnection(this.ws, {this.remoteIp = 'unknown', this.onSend})
      : id =
            'c${++_seq}-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  static int _seq = 0;

  final WsSocket ws;
  final String remoteIp;

  /// Called with each message and its exact frame text just before it is
  /// written (tests: privacy audit of socket traffic; logging).
  void Function(SocketConnection conn, ServerMsg msg, String frame)? onSend;

  @override
  final String id;

  /// The authenticated uid of this connection (set by the handler after
  /// `hello`), for logs and the per-uid socket cap.
  String? uid;

  bool _closed = false;
  int messagesSent = 0;

  @override
  bool get isClosed => _closed || ws.isClosing;

  @override
  void send(ServerMsg msg) {
    if (isClosed) return;
    try {
      final frame = encodeServerMsg(msg);
      onSend?.call(this, msg, frame);
      ws.sendText(frame);
      messagesSent++;
    } catch (_) {
      // Never throw into room code; an unencodable message is a bug that
      // tests catch via RecordingOutbox.
    }
  }

  @override
  void close(int code, String reason) {
    if (_closed) return;
    _closed = true;
    try {
      ws.close(code, reason);
    } catch (_) {
      ws.destroy();
    }
  }
}
