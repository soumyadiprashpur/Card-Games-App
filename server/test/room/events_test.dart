import 'dart:convert';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

/// Checks the public-event whitelist (server.md §4.6) over many seeded bot
/// matches: correct shapes, and every field derivable from public views.
void main() {
  test('events over 60 seeded matches are correct and leak nothing', () {
    var reveals = 0, forced = 0, tricks = 0, hands = 0, chosen = 0;
    for (var seed = 1; seed <= 60; seed++) {
      var s = Engine.newMatch(matchSeed: seed * 104729, firstDealer: seed % 4);
      final bots = <Bot>[
        const MediumBot(),
        seed.isEven ? const RandomBot() : const MediumBot(),
        const MediumBot(),
        const RandomBot(),
      ];
      while (s.phase != Phase.matchEnd) {
        final action = botAction(s, bots[s.turn!]);
        final next = (Engine.apply(s, action) as Accepted).state;
        final events = publicEvents(s, action, next);
        final sameHand =
            next.handNumber == s.handNumber && next.phase != Phase.matchEnd;
        expect(events, isNotEmpty);
        for (final e in events) {
          expect(e.v, next.stateVersion);
          // Only JSON scalars/maps/lists.
          jsonEncode(e.toJson());
        }
        final kinds = [for (final e in events) e.kind];
        switch (action.move) {
          case ChooseTrumpMove():
            chosen++;
            expect(events.single.kind, EventKind.trumpChosen);
            expect(events.single.fields.keys, ['seat'],
                reason: 'never the choice');
          case BidMove(:final value):
            expect(events.first.fields, {'seat': action.seat, 'value': value});
            // Derivable: every seat's next view shows the bid (unless the
            // auction ended the hand, e.g. it cannot here).
            for (var seat = 0; seat < 4; seat++) {
              expect(Engine.viewFor(next, seat).auction.last.bid, value);
            }
          case PlayCardMove(:final card):
            final fromFaceDown = s.bidder == action.seat && s.faceDown == card;
            expect(events.first.toJson(), {
              'v': next.stateVersion,
              'kind': EventKind.cardPlayed,
              'seat': action.seat,
              'card': card.code,
              'fromFaceDown': fromFaceDown,
            });
            if (fromFaceDown) {
              forced++;
              final r =
                  events.firstWhere((e) => e.kind == EventKind.trumpRevealed);
              expect(r.fields['forced'], isTrue);
              expect(r.fields['card'], card.code);
            } else {
              expect(kinds, isNot(contains(EventKind.trumpRevealed)));
            }
            if (s.currentTrick.length == 3) {
              tricks++;
              final t = events.firstWhere((e) => e.kind == EventKind.trickWon);
              expect(t.fields['trickNumber'], s.trickNumber);
              if (sameHand) {
                final done = next.completedTricks.last;
                expect(t.fields['winner'], done.winner);
                expect(t.fields['points'], done.points);
              }
            } else {
              expect(kinds, isNot(contains(EventKind.trickWon)));
            }
            if (sameHand) {
              // Derivable from every seat's next view.
              for (var seat = 0; seat < 4; seat++) {
                final v = Engine.viewFor(next, seat);
                final public = {
                  for (final t in v.completedTricks)
                    for (final p in t.cards) p.card,
                  for (final p in v.currentTrick) p.card,
                };
                expect(public, contains(card));
              }
            }
          case CallRevealMove():
            reveals++;
            final r = events.single;
            expect(r.kind, EventKind.trumpRevealed);
            expect(r.fields['forced'], isFalse);
            for (var seat = 0; seat < 4; seat++) {
              final v = Engine.viewFor(next, seat);
              expect(r.fields['card'], v.revealedTrumpCard?.code);
              expect(r.fields['choice'], v.trumpChoice?.name);
              expect(r.fields['suit'], v.trumpSuit?.code);
            }
          default:
            expect(events.first.fields, {'seat': action.seat});
        }
        if (!sameHand) {
          hands++;
          final he = events.firstWhere((e) => e.kind == EventKind.handEnded);
          expect(he.fields['handNumber'], s.handNumber);
          expect(he.fields['result'], next.lastHandResult!.toJson());
          // Public: every seat's view carries the same result.
          for (var seat = 0; seat < 4; seat++) {
            expect(Engine.viewFor(next, seat).lastHandResult!.toJson(),
                he.fields['result']);
          }
        } else {
          expect(kinds, isNot(contains(EventKind.handEnded)));
        }
        if (next.phase == Phase.matchEnd) {
          final me = events.last;
          expect(me.kind, EventKind.matchEnded);
          expect(me.fields,
              {'winnerTeam': next.winnerTeam, 'scores': next.scores});
        }
        s = next;
      }
    }
    expect(chosen, greaterThan(50));
    expect(tricks, greaterThan(500));
    expect(hands, greaterThan(60));
    expect(reveals, greaterThan(10));
    expect(forced, greaterThan(0));
  });
}
