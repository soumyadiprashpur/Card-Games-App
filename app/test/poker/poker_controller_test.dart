// PokerController: whole matches, autosave and resume, pausing, errors and
// Retry, and the offline table model built from it.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_engine/poker_engine.dart';
import 'package:twentynine/src/poker/poker_controller.dart';
import 'package:twentynine/src/poker/poker_routes.dart';
import 'package:twentynine/src/poker/poker_saved_match.dart';
import 'package:twentynine/src/poker/poker_store.dart';
import 'package:twentynine/src/poker/poker_table_source.dart';

import 'poker_support.dart';

ProviderContainer containerFor(
  PokerStore store, {
  PokerBotThinker thinker = fastPokerThinker,
}) {
  final c = ProviderContainer(
    overrides: pokerOverrides(store, thinker: thinker),
  );
  addTearDown(c.dispose);
  return c;
}

Future<void> settlePoker(ProviderContainer c) async {
  final ctrl = c.read(pokerProvider.notifier);
  for (var i = 0; i < 10000; i++) {
    await ctrl.idle;
    await Future<void>.delayed(Duration.zero);
    if (ctrl.isIdle) return;
  }
  fail('the poker controller never became idle');
}

/// Starts a match with the bots running.
Future<PokerController> started(
  ProviderContainer c, {
  PokerDifficulty difficulty = PokerDifficulty.easy,
  int seats = 6,
  int seed = 5,
}) async {
  final ctrl = c.read(pokerProvider.notifier);
  await ctrl.ready;
  ctrl.setPaused(false);
  await ctrl.newMatch(difficulty, seats: seats, seed: seed);
  await settlePoker(c);
  return ctrl;
}

/// The human plays like the Easy bot; results are dismissed; after going
/// out the human watches. Returns once the match is over.
Future<int> playToEnd(ProviderContainer c, {int maxSteps = 20000}) async {
  final ctrl = c.read(pokerProvider.notifier);
  var humanMoves = 0;
  for (var i = 0; i < maxSteps; i++) {
    await settlePoker(c);
    final session = c.read(pokerProvider);
    expect(session.error, isNull);
    final m = session.match!;
    if (m.awaitingResult) {
      await ctrl.continueAfterResult();
      continue;
    }
    if (m.matchOver) return humanMoves;
    if (m.humanBusted) {
      expect(m.watching, isFalse, reason: 'watching plays on by itself');
      await ctrl.watchBots();
      continue;
    }
    expect(m.state.turn, m.humanSeat, reason: 'bots stop on the human turn');
    final move = pokerBotAction(m.state, const EasyPokerBot()).move;
    expect(await ctrl.act(move), isNull);
    humanMoves++;
  }
  fail('the match did not finish');
}

void main() {
  test('bots play a full 6-seat match to the end; chips are kept', () async {
    final store = MemoryPokerStore();
    final c = containerFor(store);
    await started(c, seed: 21);
    final moves = await playToEnd(c);
    final m = c.read(pokerProvider).match!;
    expect(m.matchOver, isTrue);
    expect(m.state.winner, isNotNull);
    expect(m.state.stacks.reduce((a, b) => a + b), 6000);
    expect(moves, greaterThan(0));
    expect(c.read(pokerProvider).resumable, isFalse);
    // Saved after every action: the store holds the final state.
    final saved = await store.load();
    expect(saved!.state.toJson(), m.state.toJson());
  });

  test('2- and 3-seat matches also finish', () async {
    for (final seats in [2, 3]) {
      final c = containerFor(MemoryPokerStore());
      await started(c, seats: seats, seed: 40 + seats);
      await playToEnd(c);
      final m = c.read(pokerProvider).match!;
      expect(m.state.config.seats, seats);
      expect(m.matchOver, isTrue);
    }
  });

  test('names: You at seat 0 plus distinct bot names', () async {
    final c = containerFor(MemoryPokerStore());
    await started(c);
    final names = c.read(pokerProvider).match!.names;
    expect(names, hasLength(6));
    expect(names.first, pokerYou);
    expect(names.skip(1).toSet(), hasLength(5));
    expect(names.skip(1).every(pokerBotNames.contains), isTrue);
  });

  test('Easy uses EasyPokerBot, Hard uses HardPokerBot', () async {
    for (final d in PokerDifficulty.values) {
      final used = <Type>{};
      final c = containerFor(
        MemoryPokerStore(),
        thinker: (s, bot) async {
          used.add(bot.runtimeType);
          return fastPokerThinker(s, bot);
        },
      );
      await started(c, difficulty: d, seed: 9);
      // Make sure at least one bot acted.
      final ctrl = c.read(pokerProvider.notifier);
      for (var i = 0; i < 20 && used.isEmpty; i++) {
        final m = c.read(pokerProvider).match!;
        if (m.awaitingResult) {
          await ctrl.continueAfterResult();
        } else {
          await ctrl.act(pokerBotAction(m.state, const EasyPokerBot()).move);
        }
        await settlePoker(c);
      }
      expect(used, {d == PokerDifficulty.easy ? EasyPokerBot : HardPokerBot});
    }
  });

  test('saving and resuming mid-hand gives the same state', () async {
    final store = MemoryPokerStore();
    final c = containerFor(store);
    final ctrl = await started(c, seed: 33);
    // Play until the human acts on the flop or later.
    for (var i = 0; i < 500; i++) {
      final m = c.read(pokerProvider).match!;
      if (!m.awaitingResult &&
          m.state.turn == 0 &&
          m.state.phase != PokerPhase.preflop) {
        break;
      }
      if (m.awaitingResult) {
        await ctrl.continueAfterResult();
      } else {
        await ctrl.act(pokerBotAction(m.state, const EasyPokerBot()).move);
      }
      await settlePoker(c);
    }
    final before = c.read(pokerProvider).match!;
    expect(before.state.board, isNotEmpty);
    expect(before.state.turn, 0);

    // A fresh app start on the same store.
    final c2 = containerFor(store);
    final ctrl2 = c2.read(pokerProvider.notifier);
    await ctrl2.ready;
    final after = c2.read(pokerProvider).match!;
    expect(jsonEncode(after.toJson()), jsonEncode(before.toJson()));
    expect(c2.read(pokerProvider).resumable, isTrue);

    // Both continue identically (bots are deterministic).
    ctrl2.setPaused(false);
    final move = pokerBotAction(before.state, const EasyPokerBot()).move;
    expect(await ctrl.act(move), isNull);
    expect(await ctrl2.act(move), isNull);
    await settlePoker(c);
    await settlePoker(c2);
    expect(
      c2.read(pokerProvider).match!.state.toJson(),
      c.read(pokerProvider).match!.state.toJson(),
    );
  });

  test('a waiting hand result survives a restart', () async {
    final s = stateWithFreshResult(6);
    final store = MemoryPokerStore(savedPoker(s));
    final c = containerFor(store);
    final ctrl = c.read(pokerProvider.notifier);
    await ctrl.ready;
    ctrl.setPaused(false);
    await settlePoker(c);
    final m = c.read(pokerProvider).match!;
    expect(m.awaitingResult, isTrue);
    expect(m.state.toJson(), s.toJson(), reason: 'bots wait for Continue');
    final model = c.read(pokerTableModelProvider);
    expect(
      model.currentResult!.handNumber,
      s.recentHandResults.first.handNumber,
    );
    expect(model.legal.isEmpty, isTrue);
    await ctrl.continueAfterResult();
    await settlePoker(c);
    expect(
      c.read(pokerProvider).match!.acknowledgedHand,
      s.recentHandResults.first.handNumber,
    );
  });

  test('bots wait while paused', () async {
    final c = containerFor(MemoryPokerStore());
    final ctrl = c.read(pokerProvider.notifier);
    await ctrl.ready;
    expect(ctrl.paused, isTrue);
    // Seed with a bot to act first.
    await ctrl.newMatch(PokerDifficulty.easy, seed: 5);
    await settlePoker(c);
    var m = c.read(pokerProvider).match!;
    final s0 = m.state;
    if (s0.turn == 0) {
      await ctrl.act(pokerBotAction(s0, const EasyPokerBot()).move);
      await settlePoker(c);
    }
    m = c.read(pokerProvider).match!;
    final version = m.state.stateVersion;
    expect(m.state.turn, isNot(0));
    await settlePoker(c);
    expect(c.read(pokerProvider).match!.state.stateVersion, version);
    ctrl.setPaused(false);
    await settlePoker(c);
    expect(
      c.read(pokerProvider).match!.state.stateVersion,
      greaterThan(version),
    );
  });

  test(
    'a failed save shows an error; the move is kept back; Retry works',
    () async {
      final store = MemoryPokerStore();
      final c = containerFor(store);
      final ctrl = await started(c, seed: 12);
      var m = c.read(pokerProvider).match!;
      while (m.awaitingResult || m.state.turn != 0) {
        await ctrl.continueAfterResult();
        await settlePoker(c);
        m = c.read(pokerProvider).match!;
      }
      store.failWrites = true;
      final move = pokerBotAction(m.state, const EasyPokerBot()).move;
      final why = await ctrl.act(move);
      expect(why, contains('Could not save your move'));
      expect(why, contains('free storage'));
      final session = c.read(pokerProvider);
      expect(session.error, why);
      expect(session.match!.state.stateVersion, m.state.stateVersion);
      expect(
        c.read(pokerTableModelProvider).legal.isEmpty,
        isTrue,
        reason: 'no buttons under an error',
      );

      store.failWrites = false;
      await ctrl.retry();
      await settlePoker(c);
      expect(c.read(pokerProvider).error, isNull);
      expect(await ctrl.act(move), isNull);
      await settlePoker(c);
      expect(
        c.read(pokerProvider).match!.state.stateVersion,
        greaterThan(m.state.stateVersion),
      );
    },
  );

  test('a failing bot stops play with an error; Retry resumes', () async {
    var failures = 1;
    final c = containerFor(
      MemoryPokerStore(),
      thinker: (s, bot) async {
        if (failures > 0) {
          failures--;
          throw StateError('bot crashed');
        }
        return fastPokerThinker(s, bot);
      },
    );
    final ctrl = c.read(pokerProvider.notifier);
    await ctrl.ready;
    ctrl.setPaused(false);
    // Find a seed where a bot acts first.
    await ctrl.newMatch(PokerDifficulty.easy, seed: 5);
    await settlePoker(c);
    var m = c.read(pokerProvider).match!;
    if (c.read(pokerProvider).error == null) {
      // The human acted first; act so a bot must move.
      await ctrl.act(pokerBotAction(m.state, const EasyPokerBot()).move);
      await settlePoker(c);
    }
    final session = c.read(pokerProvider);
    expect(session.error, contains('A bot could not choose a move'));
    m = session.match!;
    await ctrl.retry();
    await settlePoker(c);
    expect(c.read(pokerProvider).error, isNull);
    expect(
      c.read(pokerProvider).match!.state.stateVersion,
      greaterThan(m.state.stateVersion),
    );
  });

  test('illegal moves are refused with the reason', () async {
    final c = containerFor(MemoryPokerStore());
    final ctrl = await started(c, seed: 12);
    var m = c.read(pokerProvider).match!;
    while (m.awaitingResult || m.state.turn != 0) {
      await ctrl.continueAfterResult();
      await settlePoker(c);
      m = c.read(pokerProvider).match!;
    }
    expect(await ctrl.act(const RaiseMove(1)), isNotNull);
    expect(c.read(pokerProvider).error, isNull);
  });

  test('an unreadable save loads as no match', () async {
    final bad = _BrokenStore();
    final c = containerFor(bad);
    await c.read(pokerProvider.notifier).ready;
    expect(c.read(pokerProvider).loaded, isTrue);
    expect(c.read(pokerProvider).match, isNull);
    expect(c.read(pokerTableModelProvider).hasTable, isFalse);
  });

  test('PokerSavedMatch JSON round trip keeps everything', () {
    final s = stateWithFreshResult(6);
    final m = savedPoker(
      s,
      difficulty: PokerDifficulty.hard,
    ).copyWith(watching: true, lastHoleCards: s.holeCards[0], lastHoleHand: 3);
    final back = PokerSavedMatch.fromJson(
      (jsonDecode(jsonEncode(m.toJson())) as Map).cast<String, Object?>(),
    );
    expect(jsonEncode(back.toJson()), jsonEncode(m.toJson()));
    expect(back.difficulty, PokerDifficulty.hard);
    expect(
      () => PokerSavedMatch.fromJson({...m.toJson(), 'format': 99}),
      throwsFormatException,
    );
  });

  test('the model offers no actions while a result is pending', () {
    final s = stateWithFreshResult(6);
    final model = offlinePokerTableModel(
      PokerSession(match: savedPoker(s), loaded: true),
    );
    expect(model.pendingResults, s.recentHandResults);
    expect(model.legal.isEmpty, isTrue);
    expect(model.turnSeat, isNull);
    expect(model.subtitle, 'Easy bots');
  });
}

class _BrokenStore implements PokerStore {
  @override
  Future<PokerSavedMatch?> load() async => throw const FormatException('bad');
  @override
  Future<void> save(PokerSavedMatch match) async {}
  @override
  Future<void> clear() async {}
}
