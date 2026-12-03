import 'dart:isolate';

import 'package:engine_29/engine_29.dart';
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

class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.read(initialSettingsProvider);

  Future<void> setBotSpeed(BotSpeed speed) async {
    state = AppSettings(botSpeed: speed);
    await ref.read(localStoreProvider).saveSettings(state);
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);

class StatsController extends Notifier<LocalStats> {
  @override
  LocalStats build() => ref.read(initialStatsProvider);

  Future<void> replace(LocalStats stats) async {
    state = stats;
    await ref.read(localStoreProvider).saveStats(stats);
  }

  Future<void> reset() => replace(const LocalStats());
}

final statsProvider = NotifierProvider<StatsController, LocalStats>(
  StatsController.new,
);

/// Extra pause after a trick so its collection animation can be seen
/// (overridden with zero in tests).
final trickPauseProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 650),
);

/// Pause before each bot move (overridden with zero in tests).
final botDelayProvider = Provider<Duration>(
  (ref) => ref.watch(settingsProvider).botSpeed.delay,
);

/// Pause after any trump reveal so the reveal banner can be read before the
/// next card is played (overridden with zero in tests).
final revealPauseProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 1200),
);

/// Computes a bot's action for the seat on turn.
typedef BotThinker = Future<GameAction> Function(MatchState state, Bot bot);

/// Thinks on the calling isolate (used by tests and for the cheap bots).
Future<GameAction> thinkInline(MatchState state, Bot bot) async =>
    botAction(state, bot);

/// Runs the expensive [HardBot] off the UI thread so animations stay smooth.
/// `botAction` is deterministic, so the result is the same either way.
Future<GameAction> thinkInBackground(MatchState state, Bot bot) {
  if (bot is! HardBot) return thinkInline(state, bot);
  return Isolate.run(() => botAction(state, bot));
}

/// How bot moves are computed. Tests override this to run synchronously.
final botThinkerProvider = Provider<BotThinker>((ref) => thinkInBackground);
