import 'dart:convert';
import 'dart:io';

import 'saved_match.dart';

/// Local stats (offline results only; offline play never earns coins).
class LocalStats {
  const LocalStats({
    this.matchesPlayed = 0,
    this.matchesWon = 0,
    this.currentStreak = 0,
    this.bestStreak = 0,
    this.contractsBid = 0,
    this.contractsMade = 0,
  });

  final int matchesPlayed;
  final int matchesWon;
  final int currentStreak;
  final int bestStreak;
  final int contractsBid;
  final int contractsMade;

  int get matchesLost => matchesPlayed - matchesWon;

  LocalStats recordMatch({required bool won}) {
    final streak = won ? currentStreak + 1 : 0;
    return LocalStats(
      matchesPlayed: matchesPlayed + 1,
      matchesWon: matchesWon + (won ? 1 : 0),
      currentStreak: streak,
      bestStreak: streak > bestStreak ? streak : bestStreak,
      contractsBid: contractsBid,
      contractsMade: contractsMade,
    );
  }

  LocalStats recordContract({required bool made}) => LocalStats(
    matchesPlayed: matchesPlayed,
    matchesWon: matchesWon,
    currentStreak: currentStreak,
    bestStreak: bestStreak,
    contractsBid: contractsBid + 1,
    contractsMade: contractsMade + (made ? 1 : 0),
  );

  Map<String, Object?> toJson() => {
    'matchesPlayed': matchesPlayed,
    'matchesWon': matchesWon,
    'currentStreak': currentStreak,
    'bestStreak': bestStreak,
    'contractsBid': contractsBid,
    'contractsMade': contractsMade,
  };

  factory LocalStats.fromJson(Map<String, Object?> j) => LocalStats(
    matchesPlayed: j['matchesPlayed'] as int? ?? 0,
    matchesWon: j['matchesWon'] as int? ?? 0,
    currentStreak: j['currentStreak'] as int? ?? 0,
    bestStreak: j['bestStreak'] as int? ?? 0,
    contractsBid: j['contractsBid'] as int? ?? 0,
    contractsMade: j['contractsMade'] as int? ?? 0,
  );
}

enum BotSpeed { slow, normal, fast }

extension BotSpeedDelay on BotSpeed {
  Duration get delay => switch (this) {
    BotSpeed.slow => const Duration(milliseconds: 1400),
    BotSpeed.normal => const Duration(milliseconds: 800),
    BotSpeed.fast => const Duration(milliseconds: 350),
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
  factory AppSettings.fromJson(Map<String, Object?> j) => AppSettings(
    botSpeed: BotSpeed.values.asNameMap()[j['botSpeed']] ?? BotSpeed.normal,
  );
}

/// Storage for the current match, stats and settings.
abstract class LocalStore {
  Future<SavedMatch?> loadMatch();
  Future<void> saveMatch(SavedMatch match);
  Future<void> clearMatch();
  Future<LocalStats> loadStats();
  Future<void> saveStats(LocalStats stats);
  Future<AppSettings> loadSettings();
  Future<void> saveSettings(AppSettings settings);
}

/// Stores each record as a JSON file. Every write goes to a temporary file
/// that is flushed to disk and then renamed over the old file, so a crash
/// leaves either the complete old version or the complete new one.
class FileLocalStore implements LocalStore {
  FileLocalStore(this.directory);

  final Directory directory;

  File _file(String name) =>
      File('${directory.path}${Platform.pathSeparator}$name');

  Future<void> _writeAtomic(String name, Object? json) async {
    await directory.create(recursive: true);
    final tmp = _file('$name.tmp');
    await tmp.writeAsString(jsonEncode(json), flush: true);
    await tmp.rename(_file(name).path);
  }

  Future<Map<String, Object?>?> _read(String name) async {
    final f = _file(name);
    if (!await f.exists()) return null;
    try {
      return (jsonDecode(await f.readAsString()) as Map)
          .cast<String, Object?>();
    } on FormatException {
      // Keep the unreadable file for diagnosis and start fresh.
      await f.rename(_file('$name.bad').path);
      return null;
    }
  }

  @override
  Future<SavedMatch?> loadMatch() async {
    final j = await _read('match.json');
    if (j == null) return null;
    try {
      return SavedMatch.fromJson(j);
    } on Object {
      await _file('match.json').rename(_file('match.json.bad').path);
      return null;
    }
  }

  @override
  Future<void> saveMatch(SavedMatch match) =>
      _writeAtomic('match.json', match.toJson());

  @override
  Future<void> clearMatch() async {
    final f = _file('match.json');
    if (await f.exists()) await f.delete();
  }

  @override
  Future<LocalStats> loadStats() async {
    final j = await _read('stats.json');
    return j == null ? const LocalStats() : LocalStats.fromJson(j);
  }

  @override
  Future<void> saveStats(LocalStats stats) =>
      _writeAtomic('stats.json', stats.toJson());

  @override
  Future<AppSettings> loadSettings() async {
    final j = await _read('settings.json');
    return j == null ? const AppSettings() : AppSettings.fromJson(j);
  }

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
  Future<void> saveStats(LocalStats s) async => stats = s;

  @override
  Future<AppSettings> loadSettings() async => settings;

  @override
  Future<void> saveSettings(AppSettings s) async => settings = s;
}
