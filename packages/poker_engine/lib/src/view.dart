import 'card.dart';
import 'config.dart';
import 'engine.dart';
import 'state.dart';

/// Everything one seat is allowed to know. Bots receive only this, and in
/// online play this is all a client ever receives.
///
/// Hidden: other seats' hole cards (they appear only in
/// [lastHandResult]`.shown`, after a showdown), the deck and the match seed.
/// Public: stacks, bets, pots, the board, the blinds and this hand's
/// action history.
class PokerSeatView {
  PokerSeatView({
    required this.seat,
    required this.stateVersion,
    required this.config,
    required this.handNumber,
    required this.phase,
    required this.button,
    required this.smallBlindSeat,
    required this.bigBlindSeat,
    required this.smallBlind,
    required this.bigBlind,
    required List<int> stacks,
    required List<bool> busted,
    required List<int> bustOrder,
    required List<int> committed,
    required List<int> totalCommitted,
    required List<bool> folded,
    required List<bool> allIn,
    required List<PokerCard> board,
    required List<PokerCard> myHoleCards,
    required this.turn,
    required this.currentBet,
    required this.minRaiseTo,
    required this.lastAggressor,
    required List<PokerPot> pots,
    required List<PokerActionRecord> history,
    required this.legal,
    required this.lastHandResult,
    List<PokerHandResult> recentHandResults = const [],
    required this.winner,
  })  : recentHandResults = List.unmodifiable(recentHandResults),
        stacks = List.unmodifiable(stacks),
        busted = List.unmodifiable(busted),
        bustOrder = List.unmodifiable(bustOrder),
        committed = List.unmodifiable(committed),
        totalCommitted = List.unmodifiable(totalCommitted),
        folded = List.unmodifiable(folded),
        allIn = List.unmodifiable(allIn),
        board = List.unmodifiable(board),
        myHoleCards = List.unmodifiable(myHoleCards),
        pots = List.unmodifiable(pots),
        history = List.unmodifiable(history);

  factory PokerSeatView.of(PokerState s, int seat) => PokerSeatView(
        seat: seat,
        stateVersion: s.stateVersion,
        config: s.config,
        handNumber: s.handNumber,
        phase: s.phase,
        button: s.button,
        smallBlindSeat: s.smallBlindSeat,
        bigBlindSeat: s.bigBlindSeat,
        smallBlind: s.smallBlind,
        bigBlind: s.bigBlind,
        stacks: s.stacks,
        busted: s.busted,
        bustOrder: s.bustOrder,
        committed: s.committed,
        totalCommitted: s.totalCommitted,
        folded: s.folded,
        allIn: s.allIn,
        board: s.board,
        myHoleCards:
            seat >= 0 && seat < s.config.seats ? s.holeCards[seat] : const [],
        turn: s.turn,
        currentBet: s.currentBet,
        minRaiseTo: s.minRaiseTo,
        lastAggressor: s.lastAggressor,
        pots: s.pots,
        history: s.history,
        legal: PokerEngine.legalActions(s, seat),
        lastHandResult: s.lastHandResult,
        recentHandResults: s.recentHandResults,
        winner: s.winner,
      );

  /// The viewing seat. A spectator view can use -1 (no hole cards).
  final int seat;
  final int stateVersion;
  final PokerConfig config;
  final int handNumber;
  final PokerPhase phase;
  final int button;
  final int smallBlindSeat;
  final int bigBlindSeat;
  final int smallBlind;
  final int bigBlind;
  final List<int> stacks;
  final List<bool> busted;
  final List<int> bustOrder;
  final List<int> committed;
  final List<int> totalCommitted;

  /// Folded this hand (busted seats count as folded).
  final List<bool> folded;
  final List<bool> allIn;
  final List<PokerCard> board;

  /// This seat's two hole cards (empty if busted or a spectator).
  final List<PokerCard> myHoleCards;
  final int? turn;
  final int currentBet;
  final int minRaiseTo;
  final int? lastAggressor;

  /// Main and side pots collected on earlier streets.
  final List<PokerPot> pots;

  /// This hand's actions so far.
  final List<PokerActionRecord> history;

  /// What this seat may do now (empty when it is not its turn).
  final PokerLegalActions legal;
  final PokerHandResult? lastHandResult;

  /// Hands finished by the action that produced this view, oldest first
  /// (see `PokerState.recentHandResults`).
  final List<PokerHandResult> recentHandResults;
  final int? winner;

  int get seats => config.seats;
  bool get isMyTurn => turn == seat;

  /// All chips in the middle, current-street bets included.
  int get potTotal => totalCommitted.fold(0, (a, b) => a + b);

  /// Chips this seat needs to call.
  int get toCall => seat < 0 ? 0 : currentBet - committed[seat];

  /// 0-based blind level of this hand.
  int get levelIndex => config.levelIndexForHand(handNumber);

  /// Hands left at the current level, this one included.
  int get handsLeftAtLevel =>
      config.handsPerLevel - (handNumber - 1) % config.handsPerLevel;

  BlindLevel get nextLevel => config.level(levelIndex + 1);

  /// Seats still holding cards in this hand.
  List<int> get inHand => [
        for (var s = 0; s < seats; s++)
          if (!folded[s]) s,
      ];

  /// Seats still in the match.
  List<int> get liveSeats => [
        for (var s = 0; s < seats; s++)
          if (!busted[s]) s,
      ];

  Map<String, Object?> toJson() => {
        'seat': seat,
        'stateVersion': stateVersion,
        'config': config.toJson(),
        'handNumber': handNumber,
        'phase': phase.name,
        'button': button,
        'smallBlindSeat': smallBlindSeat,
        'bigBlindSeat': bigBlindSeat,
        'smallBlind': smallBlind,
        'bigBlind': bigBlind,
        'stacks': stacks,
        'busted': busted,
        'bustOrder': bustOrder,
        'committed': committed,
        'totalCommitted': totalCommitted,
        'folded': folded,
        'allIn': allIn,
        'board': [for (final c in board) c.code],
        'myHoleCards': [for (final c in myHoleCards) c.code],
        'turn': turn,
        'currentBet': currentBet,
        'minRaiseTo': minRaiseTo,
        'lastAggressor': lastAggressor,
        'pots': [for (final p in pots) p.toJson()],
        'history': [for (final h in history) h.toJson()],
        'legal': legal.toJson(),
        'lastHandResult': lastHandResult?.toJson(),
        'recentHandResults': [for (final r in recentHandResults) r.toJson()],
        'winner': winner,
      };

  factory PokerSeatView.fromJson(Map<String, Object?> j) {
    Map<String, Object?> obj(Object? o) => (o as Map).cast<String, Object?>();
    List<PokerCard> cardList(Object? o) =>
        [for (final c in o as List) PokerCard.parse(c as String)];
    return PokerSeatView(
      seat: j['seat'] as int,
      stateVersion: j['stateVersion'] as int,
      config: PokerConfig.fromJson(obj(j['config'])),
      handNumber: j['handNumber'] as int,
      phase: PokerPhase.values.byName(j['phase'] as String),
      button: j['button'] as int,
      smallBlindSeat: j['smallBlindSeat'] as int,
      bigBlindSeat: j['bigBlindSeat'] as int,
      smallBlind: j['smallBlind'] as int,
      bigBlind: j['bigBlind'] as int,
      stacks: (j['stacks'] as List).cast<int>(),
      busted: (j['busted'] as List).cast<bool>(),
      bustOrder: (j['bustOrder'] as List).cast<int>(),
      committed: (j['committed'] as List).cast<int>(),
      totalCommitted: (j['totalCommitted'] as List).cast<int>(),
      folded: (j['folded'] as List).cast<bool>(),
      allIn: (j['allIn'] as List).cast<bool>(),
      board: cardList(j['board']),
      myHoleCards: cardList(j['myHoleCards']),
      turn: j['turn'] as int?,
      currentBet: j['currentBet'] as int,
      minRaiseTo: j['minRaiseTo'] as int,
      lastAggressor: j['lastAggressor'] as int?,
      pots: [for (final p in j['pots'] as List) PokerPot.fromJson(obj(p))],
      history: [
        for (final h in j['history'] as List)
          PokerActionRecord.fromJson(obj(h)),
      ],
      legal: PokerLegalActions.fromJson(obj(j['legal'])),
      lastHandResult: j['lastHandResult'] == null
          ? null
          : PokerHandResult.fromJson(obj(j['lastHandResult'])),
      recentHandResults: [
        for (final r in (j['recentHandResults'] as List?) ?? const [])
          PokerHandResult.fromJson(obj(r)),
      ],
      winner: j['winner'] as int?,
    );
  }
}
