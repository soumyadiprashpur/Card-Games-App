import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'saved_match.dart';

/// Reads an int written by any earlier version; anything else counts as 0.
int _int(Object? v) => v is int ? v : 0;

/// Local stats (offline results only; offline play never earns coins).
class LocalStats {
  const LocalStats({
    this.matchesPlayed = 0,
    this.matchesWon = 0,
    this.currentStreak = 0,
    this.bestStreak = 0,
    this.contractsBid = 0,
    this.contractsMade = 0,
    this.lastRecordedKey,
  });

  final int matchesPlayed;
  final int matchesWon;
  final int currentStreak;
  final int bestStreak;
  final int contractsBid;
  final int contractsMade;

  /// Key of the last match event added to these stats (see
  /// `SavedMatch.statsKey`). Recording the same key twice is a no-op, so an
  /// event interrupted by an app kill can be safely finished on next launch.
  final String? lastRecordedKey;

  int get matchesLost => matchesPlayed - matchesWon;

  LocalStats _copy({
    int? matchesPlayed,
    int? matchesWon,
    int? currentStreak,
    int? bestStreak,
    int? contractsBid,
    int? contractsMade,
    String? lastRecordedKey,
  }) => LocalStats(
    matchesPlayed: matchesPlayed ?? this.matchesPlayed,
    matchesWon: matchesWon ?? this.matchesWon,
    currentStreak: currentStreak ?? this.currentStreak,
    bestStreak: bestStreak ?? this.bestStreak,
    contractsBid: contractsBid ?? this.contractsBid,
    contractsMade: contractsMade ?? this.contractsMade,
    lastRecordedKey: lastRecordedKey ?? this.lastRecordedKey,
  );

  LocalStats recordMatch({required bool won}) {
    final streak = won ? currentStreak + 1 : 0;
    return _copy(
      matchesPlayed: matchesPlayed + 1,
      matchesWon: matchesWon + (won ? 1 : 0),
      currentStreak: streak,
      bestStreak: streak > bestStreak ? streak : bestStreak,
    );
  }

  LocalStats recordContract({required bool made}) => _copy(
    contractsBid: contractsBid + 1,
    contractsMade: contractsMade + (made ? 1 : 0),
  );

  /// The same stats, marked as including the event [key].
  LocalStats withKey(String key) => _copy(lastRecordedKey: key);

  Map<String, Object?> toJson() => {
    'matchesPlayed': matchesPlayed,
    'matchesWon': matchesWon,
    'currentStreak': currentStreak,
    'bestStreak': bestStreak,
    'contractsBid': contractsBid,
    'contractsMade': contractsMade,
    if (lastRecordedKey != null) 'lastRecordedKey': lastRecordedKey,
  };

  /// Never throws: unknown or mistyped values fall back to defaults.
  factory LocalStats.fromJson(Map<String, Object?> j) => LocalStats(
    matchesPlayed: _int(j['matchesPlayed']),
    matchesWon: _int(j['matchesWon']),
    currentStreak: _int(j['currentStreak']),
    bestStreak: _int(j['bestStreak']),
    contractsBid: _int(j['contractsBid']),
    contractsMade: _int(j['contractsMade']),
    lastRecordedKey: j['lastRecordedKey'] is String
        ? j['lastRecordedKey'] as String
        : null,
  );
}

enum BotSpeed { slow, normal, fast }

extension BotSpeedDelay on BotSpeed {
  /// Pause before each bot move.
  Duration get delay => switch (this) {
    BotSpeed.slow => const Duration(milliseconds: 1400),
    BotSpeed.normal => const Duration(milliseconds: 800),
    BotSpeed.fast => const Duration(milliseconds: 350),
  };

  /// Extra pause after a trump reveal so its banner can be read.
  Duration get revealPause => switch (this) {
    BotSpeed.slow => const Duration(milliseconds: 1600),
    BotSpeed.normal => const Duration(milliseconds: 1200),
    BotSpeed.fast => const Duration(milliseconds: 800),
  };

  String get label => switch (this) {
    BotSpeed.slow => 'Slow',
    BotSpeed.normal => 'Normal',
    BotSpeed.fast => 'Fast',
  };
}

class AppSettings {
  const AppSettings({this.botSpeed = BotSpeed.normal});
  final BotSpeed botSpeed;

  Map<String, Object?> toJson() => {'botSpeed': botSpeed.name};

  /// Never throws: an unknown speed falls back to normal.
  factory AppSettings.fromJson(Map<String, Object?> j) => AppSettings(
    botSpeed: BotSpeed.values.asNameMap()[j['botSpeed']] ?? BotSpeed.normal,
  );
}

/// Storage for the current match, stats and settings.
///
/// Loads never throw for bad data: an unreadable record loads as "none" (or
/// the defaults). Saves may throw (for example when the disk is full).
abstract class LocalStore {
  Future<SavedMatch?> loadMatch();
  Future<void> saveMatch(SavedMatch match);
  Future<void> clearMatch();
  Future<LocalStats> loadStats();
  Future<void> saveStats(LocalStats stats);
  Future<AppSettings> loadSettings();
  Future<void> saveSettings(AppSettings settings);
}

/// Stores each record as a JSON file. Every write goes to its own temporary
/// file that is flushed to disk and then renamed over the old file, so a
/// crash leaves either the complete old version or the complete new one.
///
/// Operations on the same record run one at a time, in call order, so the
/// last save always wins and two saves never share a temporary file.
///
/// Accepted trade-offs (audit F17/F18): the whole match log is rewritten on
/// every move (a typical match contains a few hundred small moves), and the
/// directory is not fsynced after the rename (Dart has no API for it; the
/// worst case after a power cut is the previous complete version).
class FileLocalStore implements LocalStore {
  FileLocalStore(this.directory);

  final Directory directory;

  static final _recordTemporaryName = RegExp(
    r'^(match|stats|settings)\.json(?:\.\d+\.\d+)?\.tmp$',
  );
  static int _tmpCounter = 0;
  final Map<String, Future<void>> _queues = {};
  Future<void>? _ready;

  File _file(String name) =>
      File('${directory.path}${Platform.pathSeparator}$name');

  /// Creates the directory and removes temporary files left by a crash.
  Future<void> _prepare() async {
    try {
      await directory.create(recursive: true);
    } on Object {
      // A temporary directory failure must not poison future operations.
      _ready = null;
      rethrow;
    }
    try {
      await for (final e in directory.list()) {
        if (e is! File) continue;
        final name = e.uri.pathSegments.last;
        if (_recordTemporaryName.hasMatch(name) && !name.contains('.$pid.')) {
          try {
            await e.delete();
          } on FileSystemException {
            // Best effort only.
          }
        }
      }
    } on FileSystemException {
      // Best effort only.
    }
  }

  /// Runs [op] after every earlier operation on [name] has finished.
  Future<T> _serial<T>(String name, Future<T> Function() op) {
    final previous = _queues[name] ?? Future<void>.value();
    final result = previous.then((_) async {
      await (_ready ??= _prepare());
      return op();
    });
    final done = result.then<void>((_) {}, onError: (_) {});
    _queues[name] = done;
    // Forget the queue once it is idle so the map doesn't grow.
    done.then((_) {
      if (identical(_queues[name], done)) _queues.remove(name);
    });
    return result;
  }

  Future<void> _writeAtomic(String name, Object? json) =>
      _serial(name, () async {
        final tmp = _file('$name.$pid.${_tmpCounter++}.tmp');
        try {
          await tmp.writeAsString(jsonEncode(json), flush: true);
          await tmp.rename(_file(name).path);
        } catch (_) {
          try {
            if (await tmp.exists()) await tmp.delete();
          } on FileSystemException {
            // Ignore: the original error matters more.
          }
          rethrow;
        }
      });

  /// Moves an unreadable file aside (for diagnosis) so the app starts fresh.
  Future<void> _setAside(String name) async {
    try {
      final bad = _file('$name.bad');
      if (await bad.exists()) await bad.delete();
      await _file(name).rename(bad.path);
    } on FileSystemException {
      // Leave the source in place if it could not be moved safely.
    }
  }

  /// Reads a JSON object, or `null` if there is none or it is unreadable.
  Future<Map<String, Object?>?> _readUnlocked(String name) async {
    final f = _file(name);
    try {
      if (!await f.exists()) return null;
      final json = jsonDecode(utf8.decode(await f.readAsBytes()));
      if (json is Map) return json.cast<String, Object?>();
    } on FormatException {
      // Bad UTF-8 or JSON: keep a copy for diagnosis.
    }
    await _setAside(name);
    return null;
  }

  /// Reads and parses a record. Malformed records are set aside, while an
  /// I/O failure leaves the original untouched for the next load.
  Future<T?> _load<T>(
    String name,
    T Function(Map<String, Object?>) parse,
  ) async {
    try {
      return await _serial(name, () async {
        final j = await _readUnlocked(name);
        if (j == null) return null;
        try {
          return parse(j);
        } on Object {
          await _setAside(name);
          return null;
        }
      });
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<SavedMatch?> loadMatch() => _load('match.json', SavedMatch.fromJson);

  @override
  Future<void> saveMatch(SavedMatch match) =>
      _writeAtomic('match.json', match.toJson());

  @override
  Future<void> clearMatch() => _serial('match.json', () async {
    final f = _file('match.json');
    if (await f.exists()) await f.delete();
  });

  @override
  Future<LocalStats> loadStats() async =>
      await _load('stats.json', LocalStats.fromJson) ?? const LocalStats();

  @override
  Future<void> saveStats(LocalStats stats) =>
      _writeAtomic('stats.json', stats.toJson());

  @override
  Future<AppSettings> loadSettings() async =>
      await _load('settings.json', AppSettings.fromJson) ?? const AppSettings();

  @override
  Future<void> saveSettings(AppSettings settings) =>
      _writeAtomic('settings.json', settings.toJson());
}

/// In-memory store for tests.
class MemoryLocalStore implements LocalStore {
  String? _match;
  LocalStats stats = const LocalStats();
  AppSettings settings = const AppSettings();
  int matchWrites = 0;
  int statsWrites = 0;
  int settingsWrites = 0;

  @override
  Future<SavedMatch?> loadMatch() async => _match == null
      ? null
      : SavedMatch.fromJson(
          (jsonDecode(_match!) as Map).cast<String, Object?>(),
        );

  @override
  Future<void> saveMatch(SavedMatch match) async {
    matchWrites++;
    _match = jsonEncode(match.toJson());
  }

  @override
  Future<void> clearMatch() async => _match = null;

  @override
  Future<LocalStats> loadStats() async => stats;

  @override
  Future<void> saveStats(LocalStats s) async {
    statsWrites++;
    stats = s;
  }

  @override
  Future<AppSettings> loadSettings() async => settings;

  @override
  Future<void> saveSettings(AppSettings s) async {
    settingsWrites++;
    settings = s;
  }
}
