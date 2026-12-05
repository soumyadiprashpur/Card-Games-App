/// Field validation helpers shared by the message codecs (server.md §8.3).
library;

import 'package:poker_engine/poker_engine.dart' show PokerConfig;

import 'errors.dart';

final RegExp roomCodePattern = RegExp(r'^[0-9]{6}$');
final RegExp actionIdPattern = RegExp(r'^[A-Za-z0-9-]{8,64}$');
final RegExp roomIdPattern = RegExp(r'^r_[a-z2-7]{20}$');
final RegExp playerIdPattern = RegExp(r'^p[0-9]{1,4}$');
const int maxExpectedVersion = 1000000;
const int maxRidLength = 36;

/// Highest seat index any room can have (a 10-seat poker room). 29 rooms
/// have seats 0..3; the room actor rejects a seat its room does not have.
const int maxSeatIndex = PokerConfig.maxSeats - 1;

/// The seat index range [ClientMsg.fromJson] accepts by default (protocol
/// v1 as first published: 29's four seats). The server's own session
/// parses with [maxSeatIndex].
const int defaultMaxSeat = 3;

Never bad(String message) =>
    throw ProtocolException(ErrorCode.badRequest, message);

/// Typed field access on a decoded JSON object, throwing `bad_request`.
class Fields {
  Fields(this.j);
  final Map<String, Object?> j;

  T _req<T>(String k) {
    final v = j[k];
    if (v is! T) bad('Field "$k" must be a ${_typeName<T>()}.');
    return v;
  }

  String _typeName<T>() => switch (T) {
        const (int) => 'integer',
        const (String) => 'string',
        const (bool) => 'boolean',
        _ => 'object',
      };

  String str(String k, {int min = 0, int max = 1 << 20, RegExp? pattern}) {
    final v = _req<String>(k);
    if (v.length < min || v.length > max) bad('Field "$k" has a bad length.');
    if (pattern != null && !pattern.hasMatch(v)) bad('Field "$k" is invalid.');
    return v;
  }

  String? optStr(String k, {int min = 0, int max = 1 << 20, RegExp? pattern}) =>
      j[k] == null ? null : str(k, min: min, max: max, pattern: pattern);

  int integer(String k, {int min = -(1 << 53), int max = 1 << 53}) {
    final v = _req<int>(k);
    if (v < min || v > max) bad('Field "$k" is out of range.');
    return v;
  }

  int? optInt(String k, {int min = -(1 << 53), int max = 1 << 53}) =>
      j[k] == null ? null : integer(k, min: min, max: max);

  bool boolean(String k) => _req<bool>(k);

  bool? optBool(String k) => j[k] == null ? null : boolean(k);

  Map<String, Object?> object(String k) {
    final v = j[k];
    if (v is! Map) bad('Field "$k" must be an object.');
    return v.cast<String, Object?>();
  }

  int seat(String k, {int max = 3}) => integer(k, min: 0, max: max);
  int? optSeat(String k, {int max = 3}) => optInt(k, min: 0, max: max);
}

/// JSON nesting depth (a scalar is 0, `{}` is 1).
int jsonDepth(Object? v) {
  if (v is Map) {
    var d = 0;
    for (final e in v.values) {
      final x = jsonDepth(e);
      if (x > d) d = x;
    }
    return d + 1;
  }
  if (v is List) {
    var d = 0;
    for (final e in v) {
      final x = jsonDepth(e);
      if (x > d) d = x;
    }
    return d + 1;
  }
  return 0;
}

/// Cleans a display name: trims, drops control / bidi-override / format
/// characters, collapses spaces, and keeps letters, digits, spaces and
/// Bengali script. Returns null if the result is not [min]..[max] chars,
/// so the caller can fall back to "Player NNNN".
///
/// Dart has no built-in NFC normalisation; the allow-list below (Latin
/// letters, digits, Bengali block, space, `.`, `_`, `-`, `'`) makes
/// visually confusable compositions harmless enough for display names.
String? sanitizeName(String raw, {int min = 2, int max = 16}) {
  final out = StringBuffer();
  var lastSpace = true;
  for (final r in raw.trim().runes) {
    final ok = (r >= 0x30 && r <= 0x39) || // 0-9
        (r >= 0x41 && r <= 0x5A) || // A-Z
        (r >= 0x61 && r <= 0x7A) || // a-z
        (r >= 0xC0 && r <= 0x24F && r != 0xD7 && r != 0xF7) || // Latin ext.
        (r >= 0x0980 && r <= 0x09FF) || // Bengali
        r == 0x2E ||
        r == 0x5F ||
        r == 0x2D ||
        r == 0x27;
    if (r == 0x20) {
      if (!lastSpace) out.write(' ');
      lastSpace = true;
    } else if (ok) {
      out.writeCharCode(r);
      lastSpace = false;
    }
  }
  final s = out.toString().trim();
  final len = s.runes.length;
  if (len < min || len > max) return null;
  return s;
}

/// Compares versions like `1.4.0+12` by their `major.minor.patch` part.
/// Returns <0, 0 or >0. Unparseable parts count as 0.
int compareAppVersions(String a, String b) {
  List<int> parts(String v) {
    final core = v.split('+').first.split('-').first;
    final p = core.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    while (p.length < 3) {
      p.add(0);
    }
    return p;
  }

  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
  }
  return 0;
}
