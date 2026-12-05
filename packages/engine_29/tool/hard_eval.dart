// Measures HardBot against MediumBot (or against itself), with timing and
// bidding / doubling / reveal statistics.
//
// Usage:
//   dart run tool/hard_eval.dart matches <fromSeed> <toSeed> [easy]
//   dart run tool/hard_eval.dart self <fromSeed> <toSeed>
//   dart run tool/hard_eval.dart vs <fromSeed> <toSeed> [b.param=..]
//   dart run tool/hard_eval.dart hands <fromSeed> <toSeed>
//   dart run tool/hard_eval.dart hvs <fromSeed> <toSeed> [b.param=..]  (hands against a baseline HardBot)
// Optional HardBot parameters:
//   pw= ex= rex= bw= tw= dw= bt= opm= dt= rt= sf= sm= rm= rmd=
//
// "matches": every seed is played twice with the teams swapped (Hard on NS,
// then Hard on EW). With "easy", the Hard team is a HardBot plus a MediumBot
// (standing in for the human) against two MediumBots.
// "vs": like "matches", but against a baseline HardBot whose parameters
// are given with a "b." prefix (b.rm=0 ...); defaults otherwise.
// "self": one all-Hard match per seed (four identical HardBots). Use it to
// tune doubling and reveal calls against strong opponents.
// "hands": duplicate single hands (hand 1 of each seed, both seatings);
// reports the Hard team's net score per hand (own change minus the
// opponents' change).
//
// Long runs can be split over parallel processes, e.g. in bash:
//   for i in 0 1 2 3; do dart run tool/hard_eval.dart self $((i*10)) \
//     $((i*10+9)) > out_$i.txt & done; wait
// then add up the counters printed on the STATS lines.
import 'package:engine_29/engine_29.dart';
import 'package:engine_29/src/hard_bot.dart' show debugBidderChance;
import 'package:engine_29/src/hard_bot.dart' as hb;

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

/// Counters collected while watching matches. Only decisions by seats for
/// which [watch] returns true are counted (all seats in "self" mode).
class Stats {
  int hands = 0, thrown = 0;
  int bids = 0, made = 0, bigMargin = 0;
  int doubles = 0, doublesSet = 0, redoubles = 0, redoublesMade = 0;

  /// Score gained by the doubling team because of doubling and redoubling
  /// (the difference to the undoubled result).
  int doubleNet = 0;

  /// Sum of the Hard team's score changes (own minus the opponents').
  int teamNet = 0;
  int calls = 0, callThenNonTrump = 0, callPartnerWinning = 0;
  int callLedTrump = 0, callZeroNoTrump = 0;

  /// Times a seat could call, held trump, an opponent was winning the trick
  /// and it held 2+ points, but the seat played a card instead (a missed
  /// ruff, in hindsight), out of [callChances] times a call was legal.
  int missedRuff = 0, callChances = 0;

  String percent(int a, int b) =>
      b == 0 ? '-' : '${(100 * a / b).toStringAsFixed(0)}%';

  void print_(String label) {
    print('STATS $label: hands=$hands thrown=$thrown bids=$bids made=$made '
        'bigMargin=$bigMargin doubles=$doubles doublesSet=$doublesSet '
        'redoubles=$redoubles redoublesMade=$redoublesMade '
        'doubleNet=$doubleNet calls=$calls callThenNonTrump=$callThenNonTrump '
        'callPartnerWinning=$callPartnerWinning callLedTrump=$callLedTrump '
        'callZeroNoTrump=$callZeroNoTrump teamNet=$teamNet');
    print('  made ${percent(made, bids)} of $bids contracts; '
        'doubled-set ${percent(doublesSet, doubles)} of $doubles doubles '
        '(net $doubleNet for the doublers); redoubles made '
        '$redoublesMade / $redoubles');
    print('  reveal calls $calls: then played a non-trump '
        '${percent(callThenNonTrump, calls)}, partner already winning '
        '$callPartnerWinning, led suit was trump $callLedTrump, '
        '0-point trick holding no trump $callZeroNoTrump; '
        'could call $callChances times, missed ruffs $missedRuff');
  }
}

/// Plays [s] to the end with [bots], counting into [st] the decisions and
/// contracts of seats for which [watch] is true.
MatchState watchedPlayOut(
    MatchState s, List<Bot> bots, Stats st, bool Function(int seat) watch,
    [int? hardTeam]) {
  int? pendingCaller;
  while (s.phase != Phase.matchEnd) {
    hb.debugPlayLog = [];
    final a = botAction(s, bots[s.turn!]);
    final seat = a.seat;
    final legalNow = Engine.legalActions(s, seat);
    if (watch(seat) && legalNow.contains(const CallRevealMove())) {
      st.callChances++;
      final t = s.trumpSuit;
      if (a.move is PlayCardMove && t != null && s.currentTrick.isNotEmpty) {
        final hand = [
          ...s.hands[seat],
          if (seat == s.bidder && s.faceDown != null) s.faceDown!,
        ];
        final played = [for (final p in s.currentTrick) p.card];
        final w = s.currentTrick[trickWinnerIndex(played)].seat;
        final pts = played.fold<int>(0, (x, c) => x + c.points);
        if (hand.any((c) => c.suit == t) &&
            Seats.team(w) != Seats.team(seat) &&
            pts >= 2) {
          st.missedRuff++;
          final role = seat == s.bidder
              ? 'bidder'
              : Seats.team(seat) == Seats.team(s.bidder!)
                  ? 'partner'
                  : 'defender';
          print('MISS $role trick ${s.trickNumber} pts $pts trump $t '
              'choice ${s.trumpChoice?.name} hand $hand trick $played '
              'played ${(a.move as PlayCardMove).card} '
              'values ${hb.debugPlayLog}');
        }
      }
    }
    if (a.move is CallRevealMove && watch(seat)) {
      st.calls++;
      final t = s.trumpSuit;
      final hand = [
        ...s.hands[seat],
        if (seat == s.bidder && s.faceDown != null) s.faceDown!,
      ];
      final holds = t != null && hand.any((c) => c.suit == t);
      final played = [for (final p in s.currentTrick) p.card];
      final w = s.currentTrick[trickWinnerIndex(played)].seat;
      if (w == Seats.partner(seat)) st.callPartnerWinning++;
      if (t != null && played.first.suit == t) st.callLedTrump++;
      if (!holds && played.fold<int>(0, (x, c) => x + c.points) == 0) {
        st.callZeroNoTrump++;
      }
      pendingCaller = seat;
    } else if (pendingCaller == seat && a.move is PlayCardMove) {
      if ((a.move as PlayCardMove).card.suit != s.trumpSuit) {
        st.callThenNonTrump++;
      }
      pendingCaller = null;
    }
    final prevHand = s.handNumber;
    final next = (Engine.apply(s, a) as Accepted).state;
    if (next.handNumber != prevHand || next.phase == Phase.matchEnd) {
      final r = next.lastHandResult!;
      st.hands++;
      if (r.thrownIn) {
        st.thrown++;
      } else {
        final ok = r.scoreChange! > 0;
        final bidder = r.bidder!;
        if (hardTeam != null) {
          st.teamNet +=
              Seats.team(bidder) == hardTeam ? r.scoreChange! : -r.scoreChange!;
        }
        if (watch(bidder)) {
          st.bids++;
          if (ok) st.made++;
          final pts = r.cardPoints![Seats.team(bidder)];
          if (pts - r.target! >= 6) st.bigMargin++;
        }
        // Doubling: count it for the team that doubled.
        final doubler = s.doubledBy;
        if (r.multiplier! >= 2 && doubler != null && watch(doubler)) {
          st.doubles++;
          if (!ok) st.doublesSet++;
          // Doublers' gain from doubling versus the ×1 result.
          st.doubleNet -= r.scoreChange! - (ok ? 1 : -1);
        }
        final redoubler = s.redoubledBy;
        if (r.multiplier! == 4 && redoubler != null && watch(redoubler)) {
          st.redoubles++;
          if (ok) st.redoublesMade++;
        }
      }
      pendingCaller = null;
    }
    s = next;
  }
  return s;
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
  const def = HardBot();
  // Parameters for the bot under test (pw=...) or, with a "b." prefix
  // (b.pw=...), for the baseline HardBot in "vs" mode.
  HardBot build(String prefix) {
    int i(String k, int d) => int.parse(kv['$prefix$k'] ?? '$d');
    double f(String k, double d) => double.parse(kv['$prefix$k'] ?? '$d');
    return HardBot(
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
      revealMargin: f('rm', def.revealMargin),
      defenderRevealMargin: f('rmd', def.defenderRevealMargin),
    );
  }

  final hard = TimedBot(build(''));
  const medium = MediumBot();
  final opponent = mode == 'vs' || mode == 'hvs' ? build('b.') : medium;

  if (mode == 'matches' || mode == 'vs') {
    var wins = 0, games = 0;
    final st = Stats();
    for (var seed = from; seed <= to; seed++) {
      for (final hardTeam in [Teams.ns, Teams.ew]) {
        final bots = <Bot>[
          for (var s = 0; s < 4; s++)
            if (Seats.team(s) != hardTeam)
              opponent
            else if (easy && s >= 2)
              medium
            else
              hard,
        ];
        final end = watchedPlayOut(
            Engine.newMatch(matchSeed: seed, firstDealer: seed % 4),
            bots,
            st,
            (seat) => identical(bots[seat], hard),
            hardTeam);
        games++;
        if (end.winnerTeam == hardTeam) wins++;
      }
    }
    print('RESULT $mode ${easy ? 'easy' : 'hard'} seeds $from-$to: '
        'hard team won $wins / $games');
    st.print_('HardBot seats');
  } else if (mode == 'self') {
    final st = Stats();
    final bots = <Bot>[hard, hard, hard, hard];
    for (var seed = from; seed <= to; seed++) {
      watchedPlayOut(Engine.newMatch(matchSeed: seed, firstDealer: seed % 4),
          bots, st, (_) => true);
    }
    print('RESULT self seeds $from-$to');
    st.print_('all-Hard');
  } else if (mode == 'dbl') {
    // All-Hard matches without doubling. At each doubling point, prints the
    // bidding chance estimated from all four seats and the hand's outcome:
    // DBL <p opp1> <p opp2> <p bidder> <p partner> <made 0/1>
    // so double/redouble thresholds can be compared offline.
    final inner = hard.inner as HardBot;
    final bot = HardBot(
      playWorlds: inner.playWorlds,
      exactCards: inner.exactCards,
      rolloutExactCards: inner.rolloutExactCards,
      bidWorlds: inner.bidWorlds,
      trumpWorlds: inner.trumpWorlds,
      doubleWorlds: inner.doubleWorlds,
      bidThreshold: inner.bidThreshold,
      overPartnerMargin: inner.overPartnerMargin,
      doubleThreshold: -1,
      redoubleThreshold: 2,
      sacrificeFloor: inner.sacrificeFloor,
      sacrificeMargin: inner.sacrificeMargin,
      revealMargin: inner.revealMargin,
      defenderRevealMargin: inner.defenderRevealMargin,
    );
    final bots = <Bot>[bot, bot, bot, bot];
    for (var seed = from; seed <= to; seed++) {
      var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
      String? line;
      while (s.phase != Phase.matchEnd) {
        if (s.phase == Phase.doubleOpp && line == null) {
          final b = s.bidder!;
          final seats = [Seats.next(b), (b + 3) % 4, b, Seats.partner(b)];
          line =
              'DBL ${s.scores[Seats.team(b)]} ${s.scores[1 - Seats.team(b)]}';
          for (final x in seats) {
            final p = debugBidderChance(bot, Engine.viewFor(s, x),
                botRng(s.matchSeed, s.stateVersion, x));
            line = '$line ${p.toStringAsFixed(3)}';
          }
        }
        final prevHand = s.handNumber;
        s = (Engine.apply(s, botAction(s, bots[s.turn!])) as Accepted).state;
        if (line != null && s.handNumber != prevHand ||
            s.phase == Phase.matchEnd) {
          if (line != null) {
            print('$line ${s.lastHandResult!.scoreChange! > 0 ? 1 : 0}');
          }
          line = null;
        }
      }
    }
  } else {
    var net = 0, hands = 0, made = 0, bids = 0;
    for (var seed = from; seed <= to; seed++) {
      for (final hardTeam in [Teams.ns, Teams.ew]) {
        final bots = <Bot>[
          for (var s = 0; s < 4; s++)
            Seats.team(s) == hardTeam ? hard : opponent,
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
