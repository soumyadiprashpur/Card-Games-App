/// The public-event whitelist (server.md §4.6). Events are built field by
/// field from public facts only — never by dumping the action or state.
///
/// In particular `trumpChosen` carries only the seat (never the choice), and
/// a `trumpRevealed` event is emitted only when trump actually becomes
/// public (a call, or the bidder's forced 7th-card play).
library;

import 'package:engine_29/engine_29.dart';

import '../protocol/events.dart';

List<PublicEvent> publicEvents(
    MatchState prev, GameAction action, MatchState next) {
  final v = next.stateVersion;
  final seat = action.seat;
  final out = <PublicEvent>[];
  switch (action.move) {
    case BidMove(:final value):
      out.add(PublicEvent(v, EventKind.bid, {'seat': seat, 'value': value}));
    case PassMove():
      out.add(PublicEvent(v, EventKind.pass, {'seat': seat}));
    case ChooseTrumpMove():
      out.add(PublicEvent(v, EventKind.trumpChosen, {'seat': seat}));
    case DoubleMove():
      out.add(PublicEvent(v, EventKind.double_, {'seat': seat}));
    case NoDoubleMove():
      out.add(PublicEvent(v, EventKind.noDouble, {'seat': seat}));
    case RedoubleMove():
      out.add(PublicEvent(v, EventKind.redouble, {'seat': seat}));
    case NoRedoubleMove():
      out.add(PublicEvent(v, EventKind.noRedouble, {'seat': seat}));
    case CallRevealMove():
      // A call never ends the hand, so `next` is the same hand, revealed.
      out.add(PublicEvent(v, EventKind.trumpRevealed, {
        'by': seat,
        'forced': false,
        'card': next.revealedTrumpCard?.code,
        'choice': next.trumpChoice?.name,
        'suit': next.trumpSuit?.code,
      }));
    case ClaimPairMove():
      out.add(PublicEvent(v, EventKind.pairClaimed, {'seat': seat}));
    case PlayCardMove(:final card):
      final fromFaceDown = prev.bidder == seat && prev.faceDown == card;
      out.add(PublicEvent(v, EventKind.cardPlayed,
          {'seat': seat, 'card': card.code, 'fromFaceDown': fromFaceDown}));
      if (fromFaceDown) {
        out.add(PublicEvent(v, EventKind.trumpRevealed, {
          'by': seat,
          'forced': true,
          'card': card.code,
          'choice': prev.trumpChoice?.name,
          'suit': prev.trumpSuit?.code,
        }));
      }
      if (prev.currentTrick.length == 3) {
        final trick = [...prev.currentTrick, PlayedCard(seat, card)];
        final revealed = prev.trumpRevealed || fromFaceDown;
        final idx = trickWinnerIndex(
          [for (final p in trick) p.card],
          activeTrump: revealed ? prev.trumpSuit : null,
        );
        out.add(PublicEvent(v, EventKind.trickWon, {
          'winner': trick[idx].seat,
          'points': trick.fold<int>(0, (s, p) => s + p.card.points),
          'trickNumber': prev.trickNumber,
        }));
      }
  }
  final matchJustEnded =
      next.phase == Phase.matchEnd && prev.phase != Phase.matchEnd;
  if (next.handNumber != prev.handNumber || matchJustEnded) {
    // The finished hand's result is public to every seat (SeatView exposes
    // lastHandResult to all).
    out.add(PublicEvent(v, EventKind.handEnded, {
      'handNumber': prev.handNumber,
      'result': next.lastHandResult?.toJson(),
    }));
  }
  if (matchJustEnded) {
    out.add(PublicEvent(v, EventKind.matchEnded,
        {'winnerTeam': next.winnerTeam, 'scores': next.scores}));
  }
  return out;
}
