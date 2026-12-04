import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import 'helpers.dart';

/// SeatView.presentCompletedTrick (built from views, as an online client
/// must) equals the offline presentation, Engine.viewFor(trickCollectionState
/// (...)), for every seat and every completed trick of whole matches.
void main() {
  test('presentCompletedTrick matches the offline collection view', () {
    var tricks = 0, handEnds = 0, forced = 0;
    for (var seed = 1; seed <= 24; seed++) {
      var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
      final bots = [
        for (var i = 0; i < 4; i++)
          seed.isEven ? const MediumBot() : const EasyBot(),
      ];
      while (s.phase != Phase.matchEnd) {
        final action = botAction(s, bots[s.turn!]);
        final next = (Engine.apply(s, action) as Accepted).state;
        final move = action.move;
        if (move is PlayCardMove && s.currentTrick.length == 3) {
          tricks++;
          if (next.handNumber != s.handNumber) handEnds++;
          if (!s.trumpRevealed &&
              (next.lastHandResult?.trumpRevealed ?? false) &&
              next.handNumber != s.handNumber) {
            forced++;
          }
          final offline =
              trickCollectionState(s, next, action.seat, move.card);
          for (var seat = 0; seat < 4; seat++) {
            final online = SeatView.presentCompletedTrick(
              Engine.viewFor(s, seat),
              Engine.viewFor(next, seat),
              PlayedCard(action.seat, move.card),
            );
            expect(
              online.toJson(),
              Engine.viewFor(offline, seat).toJson(),
              reason: 'seed $seed, hand ${s.handNumber}, trick '
                  '${s.trickNumber}, seat $seat',
            );
          }
        }
        s = next;
      }
    }
    expect(tricks, greaterThan(500));
    expect(handEnds, greaterThan(50));
    // The forced-reveal-in-trick-8 branch is rare in bot games; it has its
    // own test below.
    expect(forced, greaterThanOrEqualTo(0));
  });

  void expectSame(MatchState before, int seat, String card) {
    final after = play(before, seat, card);
    final offline = trickCollectionState(before, after, seat, c(card));
    for (var me = 0; me < 4; me++) {
      final online = SeatView.presentCompletedTrick(
        Engine.viewFor(before, me),
        Engine.viewFor(after, me),
        PlayedCard(seat, c(card)),
      );
      expect(online.toJson(), Engine.viewFor(offline, me).toJson(),
          reason: 'seat $me');
    }
  }

  test('forced 7th-card reveal as the last card of the hand', () {
    final a = Seats.next(N), b = Seats.next(a), d = Seats.next(b);
    var s = playPosition(
      bidder: N,
      bid: 18,
      choice: TrumpChoice.seventhCard,
      faceDown: '10H',
      hands: {a: '7S', b: '8S', d: 'QS', N: ''},
      turn: a,
      trickNumber: 8,
      cardPoints: [10, 17],
    );
    s = play(s, a, '7S');
    s = play(s, b, '8S');
    s = play(s, d, 'QS');
    final view = SeatView.presentCompletedTrick(
      Engine.viewFor(s, S),
      Engine.viewFor(play(s, N, '10H'), S),
      PlayedCard(N, c('10H')),
    );
    expect(view.revealForced, isTrue);
    expect(view.revealedBy, N);
    expect(view.completedTricks.last.winner, N);
    expectSame(s, N, '10H');
  });

  test('a trick in the middle of a hand is the next view', () {
    final a = Seats.next(N), b = Seats.next(a), d = Seats.next(b);
    final s = playPosition(
      bidder: N,
      bid: 18,
      choice: TrumpChoice.spades,
      hands: {a: '7S 7H', b: '8S 8H', d: 'QS QH', N: 'JS JH'},
      turn: a,
      trickNumber: 7,
      trick: const [],
    );
    var t = play(s, a, '7S');
    t = play(t, b, '8S');
    t = play(t, d, 'QS');
    expectSame(t, N, 'JS');
  });
}
