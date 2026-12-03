import 'dart:async';
import 'dart:isolate';

import 'package:engine_29/engine_29.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../persistence/local_store.dart';
import '../persistence/saved_match.dart';

/// Overridden in `main()` (and in tests).
final localStoreProvider = Provider<LocalStore>(
  (ref) => throw UnimplementedError('localStoreProvider must be overridden'),
);

/// The match found on disk at start-up, if any.
final initialMatchProvider = Provider<SavedMatch?>((ref) => null);
final initialStatsProvider = Provider<LocalStats>((ref) => const LocalStats());
final initialSettingsProvider = Provider<AppSettings>(
  (ref) => const AppSettings(),
);

/// Seed for new matches when none is passed to `newMatch` (tests override
/// it to make whole-match runs reproducible). `null` means time-based.
final matchSeedProvider = Provider<int?>((_) => null);

/// Runs writes one at a time, in call order, and never throws: a failed
/// write is logged and the in-memory value stays (it is retried by the next
/// write of the same record).
class _WriteQueue {
  Future<void> _last = Future<void>.value();

  Future<void> add(String what, Future<void> Function() write) {
    return _last = _last.then((_) async {
      try {
        await write();
      } catch (e, st) {
        debugPrint('Could not save $what: $e\n$st');
      }
    });
  }
}

class SettingsController extends Notifier<AppSettings> {
  final _writes = _WriteQueue();

  @override
  AppSettings build() => ref.read(initialSettingsProvider);

  /// Applies [speed] at once and saves it in the background. The returned
  /// future completes once saved (or the failure logged); it never throws.
  Future<void> setBotSpeed(BotSpeed speed) {
    final next = AppSettings(botSpeed: speed);
    state = next;
    final store = ref.read(localStoreProvider);
    return _writes.add('settings', () => store.saveSettings(next));
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);

class StatsController extends Notifier<LocalStats> {
  final _writes = _WriteQueue();
  String? _savedKey;

  @override
  LocalStats build() {
    final stats = ref.read(initialStatsProvider);
    _savedKey = stats.lastRecordedKey;
    return stats;
  }

  /// Applies [stats] at once and saves it. The returned future completes once
  /// saved (or the failure logged); it never throws.
  Future<void> replace(LocalStats stats) {
    state = stats;
    final store = ref.read(localStoreProvider);
    return _writes.add('stats', () async {
      await store.saveStats(stats);
      _savedKey = stats.lastRecordedKey;
    });
  }

  /// Returns true once [key] has been saved. Retrying an in-memory event
  /// writes the same totals again, without adding the result twice.
  Future<bool> recordOnce(
    String key,
    LocalStats Function(LocalStats) record,
  ) async {
    if (_savedKey == key) return true;
    final stats = state;
    await replace(
      stats.lastRecordedKey == key ? stats : record(stats).withKey(key),
    );
    return _savedKey == key;
  }

  Future<void> reset() =>
      replace(LocalStats(lastRecordedKey: state.lastRecordedKey));
}

final statsProvider = NotifierProvider<StatsController, LocalStats>(
  StatsController.new,
);

const _trickHoldMs = 450;
const _trickSlideMs = 400;

/// How long a completed trick stays in the middle before sliding away.
const trickHoldDuration = Duration(milliseconds: _trickHoldMs);

/// How long the completed trick takes to slide to its winner.
const trickSlideDuration = Duration(milliseconds: _trickSlideMs);

/// The single source of truth for how long a trick collection lasts: the
/// hold and the slide, with room to start the first frame. The controller
/// keeps the table locked (and the next turn or hand result hidden) for this
/// long after the 4th card. Tests that use the real collection timing should
/// pass this to `trickPause` rather than a literal.
const trickCollectionDuration = Duration(
  milliseconds: _trickHoldMs + _trickSlideMs + 100,
);

/// The trick collection pause used by the controller (tests override it,
/// usually with zero).
final trickPauseProvider = Provider<Duration>((ref) => trickCollectionDuration);

/// Pause before each bot move (overridden with zero in tests).
final botDelayProvider = Provider<Duration>(
  (ref) => ref.watch(settingsProvider).botSpeed.delay,
);

/// Extra pause after any trump reveal so the reveal banner can be read before
/// the next card is played. Scales with the bot speed setting (overridden
/// with zero in tests).
final revealPauseProvider = Provider<Duration>(
  (ref) => ref.watch(settingsProvider).botSpeed.revealPause,
);

/// Computes a bot's action for the seat on turn.
typedef BotThinker = Future<GameAction> Function(MatchState state, Bot bot);

/// Runs [compute] on another isolate (replaceable in tests).
typedef IsolateRunner = Future<GameAction> Function(
  GameAction Function() compute,
);

Future<GameAction> _runOnIsolate(GameAction Function() compute) =>
    Isolate.run(compute);

/// A closure that captures only what it needs, so it can be sent to an
/// isolate.
GameAction Function() _job(MatchState state, Bot bot) =>
    () => botAction(state, bot);

/// Thinks on the calling isolate (used by tests and for the cheap bots).
Future<GameAction> thinkInline(MatchState state, Bot bot) async =>
    botAction(state, bot);

/// Runs the expensive [HardBot] off the UI thread so animations stay smooth.
/// `botAction` is deterministic, so the result is the same either way.
///
/// If the isolate fails (it can't start, or the bot throws), the move is
/// chosen inline by a [MediumBot] instead so the match can continue.
Future<GameAction> thinkInBackground(
  MatchState state,
  Bot bot, {
  @visibleForTesting IsolateRunner run = _runOnIsolate,
}) async {
  if (bot is! HardBot) return thinkInline(state, bot);
  try {
    return await run(_job(state, bot));
  } catch (e, st) {
    debugPrint('HardBot failed, using MediumBot for this move: $e\n$st');
    return botAction(state, const MediumBot());
  }
}

/// How bot moves are computed. Tests override this to run synchronously.
final botThinkerProvider = Provider<BotThinker>((ref) => thinkInBackground);
