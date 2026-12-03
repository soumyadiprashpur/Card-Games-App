// Prints a readable transcript of one hand played by Hard bots.
// Usage: dart run tool/transcript.dart [seed] [firstDealer 0-3]
import 'package:engine_29/engine_29.dart';

String seat(int s) => Seats.names[s];
String cs(List<Card> list) => list.map((c) => c.display).join(' ');

void main(List<String> args) {
  final seed = args.isNotEmpty ? int.parse(args[0]) : 1;
  final dealer = args.length > 1 ? int.parse(args[1]) : Seats.south;
  const bots = [HardBot(), HardBot(), HardBot(), HardBot()];
  var s = Engine.newMatch(matchSeed: seed, firstDealer: dealer);

  print('Seed $seed, hand ${s.handNumber}, dealer ${seat(s.dealer)}');
  print('Deck: ${cs(s.deck)}');
  for (var i = 0; i < 4; i++) {
    print('First deal ${seat(i)}: ${cs(s.hands[i])}');
  }
  var printedSecondDeal = false;
  final startHand = s.handNumber;
  while (s.phase != Phase.matchEnd && s.handNumber == startHand) {
    final a = botAction(s, bots[s.turn!]);
    final prev = s;
    s = (Engine.apply(s, a) as Accepted).state;
    final m = a.move;
    final who = seat(a.seat);
    switch (m) {
      case BidMove(:final value):
        print('$who ${value == prev.highBid ? 'holds' : 'bids'} $value');
      case PassMove():
        print('$who passes');
      case ChooseTrumpMove(:final choice):
        print('$who secretly chooses ${choice.name}');
      case CallRevealMove():
        print('$who calls for trump: ${s.trumpChoice!.name}'
            '${s.trumpSuit == null ? ' (no trump)' : ' ${s.trumpSuit!.symbol}'}');
      case PlayCardMove(:final card):
        final forced = prev.faceDown == card && a.seat == prev.bidder;
        print('$who plays ${card.display}${forced ? ' (forced reveal)' : ''}');
      default:
        print('$who: ${m.type}');
    }
    if (!printedSecondDeal && s.phase == Phase.play) {
      printedSecondDeal = true;
      for (var i = 0; i < 4; i++) {
        print('After second deal ${seat(i)}: ${cs(s.hands[i])}'
            '${s.faceDown != null && i == s.bidder ? ' + face-down ${s.faceDown!.display}' : ''}');
      }
    }
    if (m is PlayCardMove && prev.currentTrick.length == 3) {
      // The trick just completed (for trick 8 the state has already moved on).
      final trick = [...prev.currentTrick, PlayedCard(a.seat, m.card)];
      final cardsPlayed = [for (final p in trick) p.card];
      final trumpActive = prev.trumpRevealed || prev.faceDown == m.card;
      final w = trick[trickWinnerIndex(cardsPlayed,
              activeTrump: trumpActive ? prev.trumpSuit : null)]
          .seat;
      final pts = cardsPlayed.fold<int>(0, (t, c) => t + c.points);
      print('  -> trick won by ${seat(w)} ($pts pts)');
    }
  }
  final r = s.lastHandResult!;
  print('Result: ${r.thrownIn ? 'thrown in' : 'bidder ${seat(r.bidder!)} bid ${r.bid} x${r.multiplier}, '
      'target ${r.target}, card points NS ${r.cardPoints![0]} / EW ${r.cardPoints![1]}, '
      'change ${r.scoreChange}'}; scores NS ${r.scores[0]} / EW ${r.scores[1]}');
}
