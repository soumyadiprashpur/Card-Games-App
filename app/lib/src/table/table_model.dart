import 'package:engine_29/engine_29.dart';
import 'package:material_ui/material_ui.dart' show BuildContext;

import '../ui/table_text.dart';

/// The table's "match source" contract (docs/friends/app.md §4.1). See
/// `README.md` in this folder for how a new source (online) plugs in.
///
/// The table widgets render only from a [TableModel] and act only through
/// [MatchCommands]. They never see a `SavedMatch` or `MatchState`, and never
/// compute legal moves: an online client has nothing but a `SeatView` and
/// the server's legal list.

/// How seats are named, from my seat's point of view.
///
/// Offline: "You", "Partner", "East", "West" (from [seatName]). Online: "You"
/// for my seat and the players' real names for the others, with a small
/// role tag ("Partner" / "Opp.") on the seat plates.
class SeatLabels {
  const SeatLabels(this.mySeat, {this.names});

  /// The seat this table is drawn for (always at the bottom).
  final int mySeat;

  /// Real names by seat (index 0-3), or `null` offline. A `null` or empty
  /// entry falls back to the offline name.
  final List<String?>? names;

  /// Whether real names are shown (online).
  bool get hasNames => names != null;

  /// The seat's name: "You" for [mySeat], else the real name if known,
  /// else "Partner" / "East" / ...
  String name(int seat) {
    if (seat == mySeat) return 'You';
    final real = names == null || seat >= names!.length ? null : names![seat];
    if (real != null && real.isNotEmpty) return real;
    return seatName(seat, mySeat);
  }

  /// The small role tag under a real name ("Partner" / "Opp."), or `null`
  /// when no real names are shown or for [mySeat].
  String? role(int seat) {
    if (!hasNames || seat == mySeat) return null;
    return seat == Seats.partner(mySeat) ? 'Partner' : 'Opp.';
  }
}

/// The connection indicator in the header (app.md §3.1).
enum ConnectionStatus {
  online('Online'),
  slow('Slow connection'),
  reconnecting('Reconnecting…'),
  offline('No internet');

  const ConnectionStatus(this.label);

  /// The label shown next to the dot (and read by screen readers).
  final String label;
}

/// One seat's online status.
class OnlineSeat {
  const OnlineSeat({this.connected = true, this.botControlled = false});

  /// Whether the player's app is connected (bots: always true).
  final bool connected;

  /// The server's bot is playing for this (human) seat: the plate then
  /// shows "Bot · for Rahul" (app.md §3.4).
  final bool botControlled;
}

/// A vote or acknowledgement count: "Ready 2/4", "Skip 1/2", "Rematch 2/3".
class VoteCount {
  const VoteCount({required this.done, required this.total, this.mine = false});

  /// How many have voted / acknowledged.
  final int done;

  /// How many are needed (connected humans).
  final int total;

  /// I have voted / acknowledged.
  final bool mine;

  /// Everyone needed has voted.
  bool get complete => total > 0 && done >= total;

  /// "2/4".
  String get fraction => '$done/$total';

  @override
  bool operator ==(Object other) =>
      other is VoteCount &&
      other.done == done &&
      other.total == total &&
      other.mine == mine;

  @override
  int get hashCode => Object.hash(done, total, mine);
}

/// Online-only extras. `null` offline, and every widget that draws them
/// draws nothing then, so offline play looks exactly as before.
class OnlineExtras {
  const OnlineExtras({
    this.connection = ConnectionStatus.online,
    this.seats = const [],
    this.turnDeadline,
    this.turnLimit,
    this.handReady,
    this.skip,
    this.rematch,
    this.reconnectAttempt = 0,
    this.nextRetryAt,
    this.serverUnreachable = false,
  });

  /// My own connection, shown by the header dot.
  final ConnectionStatus connection;

  /// By seat (0-3). A missing entry means a connected seat, not bot-run.
  final List<OnlineSeat> seats;

  /// When the on-turn human's time runs out, on the *local* clock (the
  /// source has already applied the server clock offset). `null`: no ring.
  final DateTime? turnDeadline;

  /// The full turn time, so the ring can show the fraction left.
  final Duration? turnLimit;

  /// During the hand-end pause: who pressed Continue ("Ready 2/4"); [mine]
  /// once I did (the panel then reads "Waiting for others (2/4)…"). `null`
  /// otherwise or from an older server.
  final VoteCount? handReady;

  /// Skip votes while Skip is offered ("Skip 1/2"); [VoteCount.mine] once I
  /// accepted, [VoteCount.complete] while the server plays the hand out.
  final VoteCount? skip;

  /// Rematch votes on the match result ("Rematch 2/3"), or `null`.
  final VoteCount? rematch;

  /// While reconnecting: the attempt number (0 = unknown) and when the next
  /// try starts (local clock), for "Reconnecting… attempt 3 · retrying in
  /// 4 s".
  final int reconnectAttempt;
  final DateTime? nextRetryAt;

  /// The last attempt could not reach the server at all: "Can't reach the
  /// server" (with Retry) instead of "Reconnecting…".
  final bool serverUnreachable;

  OnlineSeat seat(int seat) =>
      seat < seats.length ? seats[seat] : const OnlineSeat();
}

/// Everything the table draws, as one immutable snapshot. A source builds a
/// new one whenever anything changes.
class TableModel {
  TableModel({
    required SeatView this.view,
    this.legal = const [],
    this.collecting = false,
    this.awaitingHandAck = false,
    this.busy = false,
    this.canSkip = false,
    this.error,
    this.subtitle = '',
    this.handResultRevealForced = false,
    SeatLabels? labels,
    this.online,
  }) : labels = labels ?? SeatLabels(view.seat);

  /// Nothing to draw (offline: no match; online: not joined yet). The table
  /// shows only [error] (if any) and a Home button.
  const TableModel.none({this.error})
    : view = null,
      legal = const [],
      collecting = false,
      awaitingHandAck = false,
      busy = false,
      canSkip = false,
      subtitle = '',
      handResultRevealForced = false,
      labels = const SeatLabels(Seats.south),
      online = null;

  /// What to draw now, for my seat. During a trick collection this is the
  /// presentation view that still shows the finished trick
  /// (`SeatView.presentCompletedTrick`). `null` only for [TableModel.none].
  final SeatView? view;

  /// My legal moves. Empty unless it is my turn and input is allowed now
  /// (not while collecting, not while a hand result waits). Offline this is
  /// `Engine.legalActions`; online it is the server's list, as received.
  final List<Move> legal;

  /// A completed trick is being collected: [view] shows it (its last
  /// completed trick slides to the winner) and nobody is on turn.
  final bool collecting;

  /// The hand result is waiting for me (the Hand Result panel is shown).
  final bool awaitingHandAck;

  /// Input is locked: a move is being saved (offline) or is pending, the
  /// socket is reconnecting, or a bot is playing for me (online).
  final bool busy;

  /// Whether Skip may be used now (RULES.md §10). Online: decided by the
  /// server (or `false` until it supports it).
  final bool canSkip;

  /// Why play stopped, as a friendly sentence, or `null`. Shown in a cream
  /// banner with Retry ([MatchCommands.retry]).
  final String? error;

  /// The header's "Hand n · subtitle": "Easy bots" offline, "Room 482913"
  /// online.
  final String subtitle;

  /// Whether the waiting hand result's trump came from the bidder's forced
  /// 7th-card play. Offline it is inferred for old saves from the move log;
  /// online it is `view.lastHandResult.revealForced`.
  final bool handResultRevealForced;

  /// Seat names. Defaults to the offline names for [view]'s seat.
  final SeatLabels labels;

  /// Online extras, or `null` offline.
  final OnlineExtras? online;

  /// The match is over and its final result is shown.
  bool get matchOver => !collecting && view?.phase == Phase.matchEnd;
}

/// What the table can ask its source to do. Offline these forward to the
/// `GameController`; online they send messages to the server.
abstract interface class MatchCommands {
  /// Plays my [move]. Completes with `null` once accepted, otherwise with
  /// the reason to show (in a SnackBar).
  Future<String?> play(Move move);

  /// Closes the Hand Result panel (offline: saves the acknowledgement;
  /// online: sends "ready").
  Future<void> acknowledgeHand();

  /// Fast-forwards the hand (the Skip button, when [TableModel.canSkip]).
  Future<void> skip();

  /// Clears [TableModel.error] and resumes (the banner's Retry button).
  Future<void> retry();

  /// Dismisses [TableModel.error] without resuming.
  void clearError();

  /// The match result's "Play again" (offline: a new match at the same
  /// difficulty; online: a rematch vote).
  Future<void> playAgain();

  /// Leaves the table (the Home buttons). Offline this just goes Home; online
  /// it may confirm, send "leave" and go to the friends hub.
  void leave(BuildContext context);
}
