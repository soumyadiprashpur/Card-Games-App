// Measures HardPokerBot against baselines, with decision timing.
//
// Usage:
//   dart run tool/hard_eval.dart hu  <fromSeed> <toSeed> [opp] [param=value ...]
//   dart run tool/hard_eval.dart six <fromSeed> <toSeed> [opp] [param=value ...]
//   dart run tool/hard_eval.dart ten <fromSeed> <toSeed> [opp] [param=value ...]  (like six, 10 seats; fair share 10%)
//   dart run tool/hard_eval.dart deep <fromSeed> <toSeed> [opp] [param=value ...]
//
// opp: easy (default) | station | tag | random | hard (a default HardPokerBot;
// give its parameters with a "b." prefix).
// HardPokerBot parameters: it= open= bluff= call= value= raise= loose=
//
// "hu": each seed is played twice, Hard in seat 0 then in seat 1; reports
// Hard's match win rate. "six": one Hard bot against five opponents at a
// 6-seat table, Hard's seat rotating with the seed; reports how often Hard
// wins the match (a fair share is 16.7%) and its average finishing place.
// "deep": like "hu" but 100 big blinds deep with blinds that never rise,
// so skill matters more than blind pressure (less luck per match).
import 'package:poker_engine/poker_engine.dart';

class TimedBot extends PokerBot {
  TimedBot(this.inner);
  final PokerBot inner;
  final pre = <int>[], post = <int>[];

  @override
  PokerMove choose(PokerSeatView view, PokerLegalActions legal, PokerRng rng) {
    final sw = Stopwatch()..start();
    final m = inner.choose(view, legal, rng);
    if (legal.moves.length > 1) {
      (view.phase == PokerPhase.preflop ? pre : post)
          .add(sw.elapsedMicroseconds);
    }
    return m;
  }

  void report() {
    String fmt(List<int> l) {
      if (l.isEmpty) return 'n=0';
      final s = List.of(l)..sort();
      final avg = l.reduce((a, b) => a + b) / l.length / 1000;
      return 'n=${l.length} avg=${avg.toStringAsFixed(2)}ms '
          'p99=${(s[(s.length * 0.99).floor().clamp(0, s.length - 1)] / 1000).toStringAsFixed(1)}ms '
          'max=${(s.last / 1000).toStringAsFixed(1)}ms';
    }

    print('timing preflop:  ${fmt(pre)}');
    print('timing postflop: ${fmt(post)}');
  }
}

HardPokerBot hardFrom(Map<String, double> p, [String prefix = '']) {
  double g(String k, double d) => p['$prefix$k'] ?? d;
  return HardPokerBot(
    iterations: g('it', 500).round(),
    openScale: g('open', 1.0),
    bluffScale: g('bluff', 0.6),
    callMargin: g('call', 0.04),
    valueScale: g('value', 1.2),
    raiseScale: g('raise', 1.5),
    looseFactor: g('loose', 1.3),
  );
}

void main(List<String> args) {
  final mode = args[0];
  final from = int.parse(args[1]), to = int.parse(args[2]);
  var oppName = 'easy';
  final params = <String, double>{};
  for (final a in args.skip(3)) {
    if (a.contains('=')) {
      final kv = a.split('=');
      params[kv[0]] = double.parse(kv[1]);
    } else {
      oppName = a;
    }
  }
  final hard = TimedBot(hardFrom(params));
  final PokerBot opp = switch (oppName) {
    'easy' => const EasyPokerBot(),
    'station' => const CallingStationPokerBot(),
    'tag' => const TagPokerBot(),
    'random' => const RandomPokerBot(),
    'hard' => hardFrom(params, 'b.'),
    _ => throw ArgumentError('unknown opponent $oppName'),
  };
  final sw = Stopwatch()..start();
  var matches = 0, wins = 0, hands = 0;
  var placeSum = 0;
  for (var seed = from; seed <= to; seed++) {
    if (mode == 'hu' || mode == 'deep') {
      final config = mode == 'hu'
          ? const PokerConfig(seats: 2)
          : const PokerConfig(
              seats: 2,
              startingStack: 2000,
              levels: [BlindLevel(10, 20)],
              handsPerLevel: 1 << 30);
      for (final hardSeat in [0, 1]) {
        final bots = List<PokerBot>.filled(2, opp);
        bots[hardSeat] = hard;
        final s = playOutPoker(
            PokerEngine.newMatch(matchSeed: seed, config: config), bots);
        matches++;
        hands += s.handNumber;
        if (s.winner == hardSeat) wins++;
      }
    } else {
      final n = mode == 'ten' ? 10 : 6;
      final hardSeat = seed % n;
      final bots = List<PokerBot>.filled(n, opp);
      bots[hardSeat] = hard;
      final s = playOutPoker(
          PokerEngine.newMatch(matchSeed: seed, config: PokerConfig(seats: n)),
          bots);
      matches++;
      hands += s.handNumber;
      if (s.winner == hardSeat) wins++;
      final out = s.bustOrder.indexOf(hardSeat);
      placeSum += out < 0 ? 1 : n - out;
    }
  }
  final rate = 100 * wins / matches;
  print('$mode vs $oppName seeds $from..$to params $params');
  print('RESULT matches=$matches hardWins=$wins (${rate.toStringAsFixed(1)}%) '
      'avgHands=${(hands / matches).toStringAsFixed(1)}'
      '${mode == 'six' || mode == 'ten' ? ' avgPlace=${(placeSum / matches).toStringAsFixed(2)}' : ''} '
      'time=${sw.elapsedMilliseconds}ms');
  hard.report();
}
