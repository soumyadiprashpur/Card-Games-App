import 'dart:io';

import 'package:engine_29/engine_29.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/persistence/saved_match.dart';

SavedMatch sample({int ack = 0}) => SavedMatch(
  state: Engine.newMatch(matchSeed: 42, firstDealer: Seats.south),
  log: const [],
  acknowledgedHand: ack,
  difficulty: Difficulty.hard,
  humanSeat: Seats.south,
  statsRecorded: false,
);

void main() {
  late Directory dir;
  late FileLocalStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('store_test');
    store = FileLocalStore(dir);
  });
  tearDown(() => dir.delete(recursive: true));

  test('no saved match on first launch', () async {
    expect(await store.loadMatch(), isNull);
  });

  test('match round-trips and overwrites atomically', () async {
    final m = sample();
    await store.saveMatch(m);
    var back = await store.loadMatch();
    expect(back!.state.toJson(), m.state.toJson());
    expect(back.difficulty, Difficulty.hard);

    await store.saveMatch(m.copyWith(acknowledgedHand: 3));
    back = await store.loadMatch();
    expect(back!.acknowledgedHand, 3);
    expect(File('${dir.path}/match.json.tmp').existsSync(), isFalse);
  });

  test('a corrupt save file is set aside, not crashed on', () async {
    await File('${dir.path}/match.json').writeAsString('{not json');
    expect(await store.loadMatch(), isNull);
    expect(File('${dir.path}/match.json.bad').existsSync(), isTrue);
  });

  test('clearMatch removes the match', () async {
    await store.saveMatch(sample());
    await store.clearMatch();
    expect(await store.loadMatch(), isNull);
  });

  test('stats and settings default, then persist', () async {
    expect((await store.loadStats()).matchesPlayed, 0);
    await store.saveStats(const LocalStats().recordMatch(won: true));
    expect((await store.loadStats()).matchesWon, 1);
    expect((await store.loadSettings()).botSpeed, BotSpeed.normal);
    await store.saveSettings(const AppSettings(botSpeed: BotSpeed.fast));
    expect((await store.loadSettings()).botSpeed, BotSpeed.fast);
  });

  test('stats streaks', () {
    var s = const LocalStats();
    s = s.recordMatch(won: true).recordMatch(won: true).recordMatch(won: false);
    expect(s.matchesPlayed, 3);
    expect(s.matchesWon, 2);
    expect(s.currentStreak, 0);
    expect(s.bestStreak, 2);
  });

  test('awaitingHandAck follows lastHandResult vs acknowledgedHand', () {
    var s = Engine.newMatch(matchSeed: 1, firstDealer: Seats.south);
    for (final seat in [Seats.east, Seats.north, Seats.west, Seats.south]) {
      s = (Engine.apply(
        s,
        GameAction(
          seat: seat,
          move: const PassMove(),
          actionId: 'x',
          expectedVersion: s.stateVersion,
        ),
      ) as Accepted).state;
    }
    final m = sample().copyWith(state: s);
    expect(m.awaitingHandAck, isTrue, reason: 'hand 1 thrown in, not yet seen');
    expect(m.copyWith(acknowledgedHand: 1).awaitingHandAck, isFalse);
  });
}
