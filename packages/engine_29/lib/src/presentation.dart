import 'card.dart';
import 'engine.dart';
import 'state.dart';

/// The state to show while the trick completed by [seat] playing [card]
/// (the 4th card) is collected: [before] is the state before that card,
/// [after] the state after it.
///
/// After the last trick of a hand the engine has already scored it and
/// dealt the next hand, so the finished public trick is recreated from
/// [before] and `after.lastHandResult` (winner, points and a forced 7th-card
/// reveal). Otherwise this is [after] (shown in the play phase).
///
/// Online clients build the same presentation from views with
/// `SeatView.presentCompletedTrick`.
MatchState trickCollectionState(
  MatchState before,
  MatchState after,
  int seat,
  Card card,
) {
  if (before.handNumber == after.handNumber) {
    return after.phase == Phase.play
        ? after
        : (after.toDraft()..phase = Phase.play).build();
  }
  final result = after.lastHandResult!;
  final cards = [...before.currentTrick, PlayedCard(seat, card)];
  final winner = cards[trickWinnerIndex([
    for (final play in cards) play.card,
  ], activeTrump: result.trumpRevealed ? result.trumpSuit : null)]
      .seat;
  final forcedReveal = !before.trumpRevealed && result.trumpRevealed;
  final presentation = before.toDraft()
    ..stateVersion = after.stateVersion
    ..turn = null
    ..hands = [[], [], [], []]
    ..currentTrick = []
    ..completedTricks.add(
      CompletedTrick(
        cards: cards,
        winner: winner,
        points: cards.fold(0, (sum, play) => sum + play.card.points),
      ),
    )
    ..trumpRevealed = result.trumpRevealed
    ..cardPoints = result.cardPoints!;
  if (forcedReveal) {
    presentation
      ..faceDown = null
      ..revealedTrumpCard = card
      ..revealedBy = seat
      ..revealTrick = before.trickNumber
      ..revealForced = true;
  }
  return presentation.build();
}
