/// Local records for online play: the guest identity + display name
/// (docs/friends/app.md §1) and the active room for resume after an app
/// kill (§3.6). Files live in their own `online/` folder next to the
/// offline saves, and are written atomically like `FileLocalStore`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:uuid/uuid.dart';

import 'protocol.dart' show OnlineGame, maxPokerSeats;

/// The local guest identity. [uid] is a random UUID made on first use; the
/// dev server accepts it as `dev:<uid>`. Firebase (M4) replaces the token,
/// not this record's shape.
class OnlineIdentity {
  const OnlineIdentity({required this.uid, this.displayName});
  final String uid;

  /// Null until the user picks a name (asked on first "Play with friends").
  final String? displayName;

  OnlineIdentity withName(String name) =>
      OnlineIdentity(uid: uid, displayName: name);

  Map<String, Object?> toJson() => {
    'uid': uid,
    if (displayName != null) 'displayName': displayName,
  };

  /// Returns null for a record without a usable uid.
  static OnlineIdentity? fromJson(Map<String, Object?> j) {
    final uid = j['uid'];
    if (uid is! String || !_uidPattern.hasMatch(uid)) return null;
    final name = j['displayName'];
    return OnlineIdentity(
      uid: uid,
      displayName: name is String && validateDisplayName(name) == null
          ? name
          : null,
    );
  }

  static final _uidPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  static OnlineIdentity generate() => OnlineIdentity(uid: const Uuid().v4());
}

/// The room to rejoin at start-up.
class ActiveRoom {
  const ActiveRoom({
    required this.roomId,
    required this.roomCode,
    this.seat,
    required this.serverUrl,
    required this.joinedAt,
    this.game,
  });
  final String roomId;
  final String roomCode;
  final int? seat;
  final String serverUrl;
  final DateTime joinedAt;

  /// The room's game, so "Rejoin room" opens the right lobby at launch.
  /// Null when unknown: saves from before this field (29, or a poker room
  /// the room guard moves to `/proom/...` once its snapshot arrives).
  final OnlineGame? game;

  Map<String, Object?> toJson() => {
    'roomId': roomId,
    'roomCode': roomCode,
    if (seat != null) 'seat': seat,
    if (game != null) 'game': game!.wire,
    'serverUrl': serverUrl,
    'joinedAt': joinedAt.toUtc().toIso8601String(),
  };

  static ActiveRoom? fromJson(Map<String, Object?> j) {
    final id = j['roomId'], code = j['roomCode'], url = j['serverUrl'];
    if (id is! String || code is! String || url is! String) return null;
    final seat = j['seat'];
    final at = j['joinedAt'];
    final game = j['game'];
    return ActiveRoom(
      roomId: id,
      roomCode: code,
      // Up to 10 seats (poker); 29 rooms have 4.
      seat: seat is int && seat >= 0 && seat < maxPokerSeats ? seat : null,
      serverUrl: url,
      joinedAt:
          (at is String ? DateTime.tryParse(at) : null) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      // Absent (older saves) or unrecognised: unknown.
      game: game is String
          ? OnlineGame.values.where((g) => g.wire == game).firstOrNull
          : null,
    );
  }
}

/// Checks a display name (2–16 characters after trimming: letters, digits,
/// spaces and Bengali script). Returns the problem, or null if fine.
String? validateDisplayName(String raw) {
  final name = raw.trim();
  final len = name.runes.length;
  if (len < 2) return 'Use at least 2 characters.';
  if (len > 16) return 'Use at most 16 characters.';
  if (!_namePattern.hasMatch(name)) {
    return 'Use letters, numbers and spaces only.';
  }
  return null;
}

final _namePattern = RegExp(r'^[\p{L}\p{M}\p{Nd}ঀ-৿ ]+$', unicode: true);

/// "Player 1234" from the uid (stable per device).
String suggestedDisplayName(String uid) {
  var h = 0x811C9DC5;
  for (final u in uid.codeUnits) {
    h = ((h ^ u) * 0x01000193) & 0xFFFFFFFF;
  }
  return 'Player ${(h % 10000).toString().padLeft(4, '0')}';
}

abstract class OnlineStore {
  /// Never throws; unreadable → null.
  Future<OnlineIdentity?> loadIdentity();
  Future<void> saveIdentity(OnlineIdentity identity);

  /// Never throws; unreadable → null.
  Future<ActiveRoom?> loadActiveRoom();
  Future<void> saveActiveRoom(ActiveRoom room);
  Future<void> clearActiveRoom();
}

/// JSON files in [directory] (`identity.json`, `active_room.json`). Each write
/// goes to a flushed temporary file renamed over the old one; operations on
/// one file run in call order.
class FileOnlineStore implements OnlineStore {
  FileOnlineStore(this.directory);

  final Directory directory;
  final Map<String, Future<void>> _queues = {};
  static int _tmp = 0;

  File _file(String name) =>
      File('${directory.path}${Platform.pathSeparator}$name');

  Future<T> _serial<T>(String name, Future<T> Function() op) {
    final prev = _queues[name] ?? Future<void>.value();
    final result = prev.then((_) => op());
    final done = result.then<void>((_) {}, onError: (_) {});
    _queues[name] = done;
    done.then((_) {
      if (identical(_queues[name], done)) _queues.remove(name);
    });
    return result;
  }

  Future<void> _write(String name, Object? json) => _serial(name, () async {
    await directory.create(recursive: true);
    final tmp = _file('$name.$pid.${_tmp++}.tmp');
    try {
      await tmp.writeAsString(jsonEncode(json), flush: true);
      await tmp.rename(_file(name).path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } on FileSystemException {
        // The original error matters more.
      }
      rethrow;
    }
  });

  Future<T?> _read<T>(String name, T? Function(Map<String, Object?>) parse) =>
      _serial(name, () async {
        try {
          final f = _file(name);
          if (!await f.exists()) return null;
          final j = jsonDecode(utf8.decode(await f.readAsBytes()));
          if (j is Map) return parse(j.cast<String, Object?>());
        } on FileSystemException {
          return null;
        } on FormatException {
          // Unreadable: treated as absent; the next save replaces it.
        }
        return null;
      });

  Future<void> _delete(String name) => _serial(name, () async {
    final f = _file(name);
    if (await f.exists()) await f.delete();
  });

  @override
  Future<OnlineIdentity?> loadIdentity() =>
      _read('identity.json', OnlineIdentity.fromJson);

  @override
  Future<void> saveIdentity(OnlineIdentity identity) =>
      _write('identity.json', identity.toJson());

  @override
  Future<ActiveRoom?> loadActiveRoom() =>
      _read('active_room.json', ActiveRoom.fromJson);

  @override
  Future<void> saveActiveRoom(ActiveRoom room) =>
      _write('active_room.json', room.toJson());

  @override
  Future<void> clearActiveRoom() => _delete('active_room.json');
}

/// In-memory store for tests.
class MemoryOnlineStore implements OnlineStore {
  MemoryOnlineStore({this.identity, this.activeRoom});
  OnlineIdentity? identity;
  ActiveRoom? activeRoom;
  int activeRoomWrites = 0;

  @override
  Future<OnlineIdentity?> loadIdentity() async => identity;
  @override
  Future<void> saveIdentity(OnlineIdentity i) async => identity = i;
  @override
  Future<ActiveRoom?> loadActiveRoom() async => activeRoom;
  @override
  Future<void> saveActiveRoom(ActiveRoom room) async {
    activeRoomWrites++;
    activeRoom = room;
  }

  @override
  Future<void> clearActiveRoom() async => activeRoom = null;
}
