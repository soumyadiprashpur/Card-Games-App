import 'package:flutter/widgets.dart';
import 'package:poker_engine/poker_engine.dart';

/// Everything the poker table draws: one immutable snapshot, rebuilt when
/// anything changes. The table never sees `PokerState` or the controller,
/// so an online source can fill this from a server `PokerSeatView` and drive
/// the same screen. See README.md in this folder.
@immutable
class PokerTableModel {
  const PokerTableModel({
    required PokerSeatView this.view,
    required this.names,
    this.legal = PokerLegalActions.none,
    this.pendingResults = const [],
    this.resultHoleCards = const [],
    this.busy = false,
    this.error,
    this.subtitle = '',
    this.watching = false,
    this.canPlayAgain = true,
  }) : loading = false;

  /// Nothing to draw yet (no match, or still loading/joining). The table
  /// shows a spinner while [loading], else only [error] and a way out.
  const PokerTableModel.none({this.error, this.loading = false})
    : view = null,
      names = const [],
      legal = PokerLegalActions.none,
      pendingResults = const [],
      resultHoleCards = const [],
      busy = false,
      subtitle = '',
      watching = false,
      canPlayAgain = false;

  /// What my seat may know. `view.seat` is my seat (drawn at the bottom).
  final PokerSeatView? view;

  /// Display names by seat. My own seat is usually "You".
  final List<String> names;

  /// What I may do now. **Only this enables the action buttons**, so it
  /// must be [PokerLegalActions.none] while a result is pending, while
  /// [busy], or when it isn't my turn.
  final PokerLegalActions legal;

  /// Finished hands not yet dismissed, oldest first. The first one is shown
  /// (its board, showdown cards and payouts) until
  /// `PokerCommands.continueAfterResult` is called. Several can be pending
  /// after one action (e.g. two all-in hands back to back).
  final List<PokerHandResult> pendingResults;

  /// My hole cards in the hand of `pendingResults.first`, if known (the view
  /// already holds the next hand's cards). Empty: none to show.
  final List<PokerCard> resultHoleCards;

  /// Input is locked (an action is being saved or sent).
  final bool busy;

  /// A sentence for the error banner (its Retry calls `retry`), or null.
  final String? error;

  /// Shown in the header after the blinds, e.g. "Easy bots" or "Room 4821".
  final String subtitle;

  /// I'm out and chose to watch the rest of the match.
  final bool watching;

  /// The bust and match-end panels offer "Play again".
  final bool canPlayAgain;

  /// Still loading (offline save, or joining online).
  final bool loading;

  bool get hasTable => view != null;
  int get mySeat => view!.seat;
  int get seats => view!.seats;

  /// The hand result on screen, if any.
  PokerHandResult? get currentResult =>
      pendingResults.isEmpty ? null : pendingResults.first;

  /// The match is over and its last result has been seen.
  bool get matchOver =>
      view != null &&
      view!.phase == PokerPhase.matchEnd &&
      pendingResults.isEmpty;

  /// I have been knocked out.
  bool get iAmOut => view != null && mySeat >= 0 && view!.busted[mySeat];

  /// Show "You finished 4th": I'm out, the match goes on, I'm not watching
  /// and no result is waiting.
  bool get showBust =>
      iAmOut && !matchOver && !watching && currentResult == null;

  /// The seat to highlight as "on turn", or null (nobody while a result or
  /// the match end is shown).
  int? get turnSeat =>
      view == null || currentResult != null || matchOver ? null : view!.turn;

  /// Finishing place of [seat] (1 = winner), or null while still playing.
  int? placeOf(int seat) {
    final v = view;
    if (v == null) return null;
    if (v.winner == seat) return 1;
    final i = v.bustOrder.indexOf(seat);
    return i < 0 ? null : v.seats - i;
  }

  String nameOf(int seat) =>
      seat >= 0 && seat < names.length ? names[seat] : 'Seat ${seat + 1}';
}

/// How the poker table acts. Offline: `OfflinePokerCommands` (the
/// controller). Online: send actions to the server.
abstract class PokerCommands {
  /// Plays [move] (amounts are street totals: `RaiseMove(120)` = "raise to
  /// 120"). Returns null once accepted (or sent), else why not; the table
  /// shows the reason in a SnackBar.
  Future<String?> act(PokerMove move);

  /// Dismisses `PokerTableModel.pendingResults.first`.
  Future<void> continueAfterResult();

  /// Clears the error banner and resumes (resend, reconnect, restart bots).
  Future<void> retry();

  /// After going out: watch the rest of the match (offline: the bots play
  /// on; online: stay as a spectator).
  Future<void> watch();

  /// "Play again" on the bust and match-end panels.
  Future<void> newMatch();

  /// Leaves the table (Back/Home buttons). Offline the match stays saved.
  void leave(BuildContext context, {bool home = false});
}
