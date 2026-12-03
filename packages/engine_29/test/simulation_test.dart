// Seeded bot-vs-bot simulation with invariant checks (PLAN.md §8).
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

void checkInvariants(MatchState s) {
  final all = <Card>[
    for (final h in s.hands) ...h,
    if (s.faceDown != null) s.faceDown!,
    for (final p in s.currentTrick) p.card,
    for (final t in s.completedTricks)
      for (final p in t.cards) p.card,
  ];
  final unique = all.toSet();
  if (unique.length != all.length) throw StateError('Duplicate card: $all');
  if (s.phase == Phase.matchEnd) return;
  final expected = s.phase == Phase.play
      ? s.deck.toSet()
      : s.deck.sublist(0, 16).toSet();
  if (unique.length != expected.length || !unique.containsAll(expected)) {
    throw StateError('Cards lost or invented (phase ${s.phase})');
  }
  final trickPts = s.completedTricks.fold<int>(0, (a, t) => a + t.points);
  if (s.cardPoints[0] + s.cardPoints[1] != trickPts) {
    throw StateError('cardPoints do not match won tricks');
  }
  if (Engine.legalActions(s, s.turn!).isEmpty) {
    throw StateError('Stuck: seat ${s.turn} has no legal action in ${s.phase}');
  }
}

class SimStats {
  int matches = 0, hands = 0, completedHands = 0, thrownIn = 0, actions = 0;
  int neverRevealed = 0;
  final choices = <TrumpChoice, int>{};
}

void simulate(int seed, List<Bot> bots, SimStats st, {bool everyStep = true}) {
  var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
  var guard = 0;
  while (s.phase != Phase.matchEnd) {
    if (++guard > 20000) throw StateError('Match $seed did not end');
    final prev = s;
    final action = botAction(s, bots[s.turn!]);
    final r = Engine.apply(s, action);
    if (r is Rejected) throw StateError('Seed $seed: bot move rejected: $r');
    s = (r as Accepted).state;
    st.actions++;
    if (everyStep) checkInvariants(s);

    final handEnded = s.lastHandResult != prev.lastHandResult;
    if (!handEnded) continue;
    st.hands++;
    final res = s.lastHandResult!;
    if (res.thrownIn) {
      st.thrownIn++;
      expect(res.scores, prev.scores, reason: 'thrown-in hand changes no score');
      expect(s.dealer, Seats.next(prev.dealer), reason: 'deal moves right');
    } else {
      st.completedHands++;
      expect(res.cardPoints![0] + res.cardPoints![1], 28,
          reason: 'seed $seed hand ${res.handNumber}');
      final move = action.move;
      final revealedNow =
          move is PlayCardMove && prev.faceDown != null && move.card == prev.faceDown;
      if (prev.trumpChoice == TrumpChoice.seventhCard) {
        expect(prev.trumpRevealed || revealedNow, isTrue,
            reason: '7th card: trump revealed by the end of the hand');
      }
      st.choices[prev.trumpChoice!] = (st.choices[prev.trumpChoice!] ?? 0) + 1;
      if (!prev.trumpRevealed && !revealedNow) st.neverRevealed++;
      if (s.phase != Phase.matchEnd) {
        expect(s.dealer, Seats.next(prev.dealer));
      }
    }
  }
  final w = s.winnerTeam!;
  expect(s.scores[w] >= 6 || s.scores[1 - w] <= -6, isTrue);
  st.matches++;
}

void main() {
  test('10,000 seeded random-bot matches: no invalid or stuck states', () {
    final st = SimStats();
    const bots = [RandomBot(), RandomBot(), RandomBot(), RandomBot()];
    for (var seed = 1; seed <= 10000; seed++) {
      simulate(seed, bots, st, everyStep: seed <= 1000);
    }
    print('random: ${st.matches} matches, ${st.hands} hands '
        '(${st.completedHands} played, ${st.thrownIn} thrown in), ${st.actions} actions; '
        'never revealed ${st.neverRevealed}; choices ${st.choices}');
    expect(st.choices.length, 6, reason: 'every trump option exercised');
    expect(st.neverRevealed, greaterThan(0));
    expect(st.matches, 10000);
    // Random bots almost never pass four times, so thrown-in hands are
    // covered by the Easy/Medium simulation below.
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('Easy/Medium bots: 500 matches, every move legal', () {
    final st = SimStats();
    const mixes = [
      [EasyBot(), MediumBot(), EasyBot(), MediumBot()],
      [MediumBot(), MediumBot(), MediumBot(), MediumBot()],
      [EasyBot(), EasyBot(), EasyBot(), EasyBot()],
    ];
    for (var seed = 1; seed <= 500; seed++) {
      simulate(seed, mixes[seed % 3], st);
    }
    print('easy/medium: ${st.matches} matches, ${st.hands} hands '
        '(${st.thrownIn} thrown in), ${st.actions} actions');
    expect(st.matches, 500);
    expect(st.thrownIn, greaterThan(0), reason: 'thrown-in hands are exercised');
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('Medium beats Easy over 400 matches', () {
    var mediumWins = 0;
    for (var seed = 1; seed <= 400; seed++) {
      // Swap sides every other match so seating doesn't bias the result.
      final mediumOnNs = seed.isEven;
      final bots = mediumOnNs
          ? const [MediumBot(), EasyBot(), MediumBot(), EasyBot()]
          : const [EasyBot(), MediumBot(), EasyBot(), MediumBot()];
      final end = playOut(Engine.newMatch(matchSeed: seed, firstDealer: seed % 4), bots);
      final mediumTeam = mediumOnNs ? Teams.ns : Teams.ew;
      if (end.winnerTeam == mediumTeam) mediumWins++;
    }
    print('Medium won $mediumWins / 400 against Easy');
    expect(mediumWins, greaterThan(200));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
