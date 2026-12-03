// Measures HardBot against MediumBot, with timing.
//
// Usage:
//   dart run tool/hard_eval.dart matches <fromSeed> <toSeed> [easy]
//   dart run tool/hard_eval.dart hands <fromSeed> <toSeed>
// Optional HardBot parameters: pw= ex= rex= bw= tw= dw= bt= opm= dt= rt= sf= sm=
//
// "matches": every seed is played twice with the teams swapped (Hard on NS,
// then Hard on EW). With "easy", the Hard team is a HardBot plus a MediumBot
// (standing in for the human) against two MediumBots.
// "hands": duplicate single hands (hand 1 of each seed, both seatings);
// reports the Hard team's net score per hand (own change minus the
// opponents' change).
import 'package:engine_29/engine_29.dart';

class TimedBot extends Bot {
  TimedBot(this.inner);
  final Bot inner;
  final micros = <Phase, List<int>>{};

  @override
  Move choose(SeatView view, List<Move> legal, Rng rng) {
    final sw = Stopwatch()..start();
    final m = inner.choose(view, legal, rng);
    if (sw.elapsedMilliseconds > 400) {
      print('SLOW ${sw.elapsedMilliseconds}ms: ${view.phase.name} trick '
          '${view.trickNumber} seat ${view.seat} legal $legal');
    }
    if (legal.length > 1) {
      (micros[view.phase] ??= []).add(sw.elapsedMicroseconds);
    }
    return m;
  }

  void report() {
    final all = [for (final l in micros.values) ...l];
    if (all.isEmpty) return;
    String fmt(List<int> l) {
      final avg = l.reduce((a, b) => a + b) / l.length / 1000;
      final mx = l.reduce((a, b) => a > b ? a : b) / 1000;
      return 'n=${l.length} avg=${avg.toStringAsFixed(1)}ms max=${mx.toStringAsFixed(1)}ms';
    }

    print('timing all (non-forced): ${fmt(all)}');
    for (final e in micros.entries) {
      print('  ${e.key.name}: ${fmt(e.value)}');
    }
  }
}

void main(List<String> args) {
  final mode = args.isNotEmpty ? args[0] : 'hands';
  final from = args.length > 1 ? int.parse(args[1]) : 1;
  final to = args.length > 2 ? int.parse(args[2]) : 20;
  final easy = args.contains('easy');
  final kv = <String, String>{
    for (final a in args)
      if (a.contains('=')) a.split('=')[0]: a.split('=')[1],
  };
  int i(String k, int d) => int.parse(kv[k] ?? '$d');
  double f(String k, double d) => double.parse(kv[k] ?? '$d');
  const def = HardBot();
  final hard = TimedBot(kv.isEmpty
      ? def
      : HardBot(
          playWorlds: i('pw', def.playWorlds),
          exactCards: i('ex', def.exactCards),
          rolloutExactCards: i('rex', def.rolloutExactCards),
          bidWorlds: i('bw', def.bidWorlds),
          trumpWorlds: i('tw', def.trumpWorlds),
          doubleWorlds: i('dw', def.doubleWorlds),
          bidThreshold: f('bt', def.bidThreshold),
          overPartnerMargin: f('opm', def.overPartnerMargin),
          doubleThreshold: f('dt', def.doubleThreshold),
          redoubleThreshold: f('rt', def.redoubleThreshold),
          sacrificeFloor: f('sf', def.sacrificeFloor),
          sacrificeMargin: f('sm', def.sacrificeMargin),
        ));
  const medium = MediumBot();

  if (mode == 'matches') {
    var wins = 0, games = 0;
    for (var seed = from; seed <= to; seed++) {
      for (final hardTeam in [Teams.ns, Teams.ew]) {
        final bots = <Bot>[
          for (var s = 0; s < 4; s++)
            if (Seats.team(s) != hardTeam)
              medium
            else if (easy && s >= 2)
              medium
            else
              hard,
        ];
        final end = playOut(
            Engine.newMatch(matchSeed: seed, firstDealer: seed % 4), bots);
        games++;
        if (end.winnerTeam == hardTeam) wins++;
      }
    }
    print('RESULT matches ${easy ? 'easy' : 'hard'} seeds $from-$to: '
        'hard team won $wins / $games');
  } else {
    var net = 0, hands = 0, made = 0, bids = 0;
    for (var seed = from; seed <= to; seed++) {
      for (final hardTeam in [Teams.ns, Teams.ew]) {
        final bots = <Bot>[
          for (var s = 0; s < 4; s++) Seats.team(s) == hardTeam ? hard : medium,
        ];
        var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
        while (s.handNumber == 1) {
          s = (Engine.apply(s, botAction(s, bots[s.turn!])) as Accepted).state;
        }
        final r = s.lastHandResult!;
        hands++;
        if (r.thrownIn) continue;
        final change = r.scoreChange!;
        final bidTeam = Seats.team(r.bidder!);
        net += bidTeam == hardTeam ? change : -change;
        if (bidTeam == hardTeam) {
          bids++;
          if (change > 0) made++;
        }
      }
    }
    print('RESULT hands seeds $from-$to: $hands hands, hard net $net, '
        'hard bid $bids made $made');
  }
  hard.report();
}
