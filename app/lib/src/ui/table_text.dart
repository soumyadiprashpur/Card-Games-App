import 'package:engine_29/engine_29.dart';

import '../table/table_model.dart' show SeatLabels;

/// Names from the human's point of view (the human always sits South).
String seatName(int seat, int humanSeat) {
  if (seat == humanSeat) return 'You';
  if (seat == Seats.partner(humanSeat)) return 'Partner';
  return switch (seat) {
    Seats.east => 'East',
    Seats.west => 'West',
    Seats.north => 'North',
    _ => 'South',
  };
}

/// [seat]'s name in text: from [labels] when given (online: real names),
/// else the offline name ([seatName]). Offline both give the same text.
String _who(int seat, int humanSeat, SeatLabels? labels) =>
    labels?.name(seat) ?? seatName(seat, humanSeat);

/// A seat named mid-sentence: "you" for the human ("Won by you").
String seatRef(int seat, int humanSeat, {SeatLabels? labels}) =>
    seat == humanSeat ? 'you' : _who(seat, humanSeat, labels);

String teamName(int team, int humanSeat) =>
    team == Seats.team(humanSeat) ? 'Your team' : 'Opponents';

String suitName(Suit s) => switch (s) {
  Suit.spades => 'Spades',
  Suit.hearts => 'Hearts',
  Suit.diamonds => 'Diamonds',
  Suit.clubs => 'Clubs',
};

/// The suit symbol as plain text (U+FE0E stops Android drawing an emoji).
String suitSym(Suit s) => '${s.symbol}︎';

/// "♥ Hearts".
String suitLabel(Suit s) => '${suitSym(s)} ${suitName(s)}';

/// "J♥".
String cardText(Card c) => '${c.rank.code}${suitSym(c.suit)}';

String rankName(Rank r) => switch (r) {
  Rank.jack => 'Jack',
  Rank.queen => 'Queen',
  Rank.king => 'King',
  Rank.ace => 'Ace',
  _ => r.code,
};

/// "Jack of Hearts" (for screen readers).
String cardSpoken(Card c) => '${rankName(c.rank)} of ${suitName(c.suit)}';

/// "East won · 3 pts" / "You won · 1 pt": one wording for a won trick, on
/// the felt and in the Last trick dialog.
String trickWonText(int winner, int points, int human, {SeatLabels? labels}) =>
    '${_who(winner, human, labels)} won · $points ${points == 1 ? 'pt' : 'pts'}';

/// "1 card" / "3 cards".
String cardsText(int n) => n == 1 ? '1 card' : '$n cards';

String trumpLabel(TrumpChoice c) => switch (c) {
  TrumpChoice.spades => 'Spades',
  TrumpChoice.hearts => 'Hearts',
  TrumpChoice.diamonds => 'Diamonds',
  TrumpChoice.clubs => 'Clubs',
  TrumpChoice.joker => 'Joker',
  TrumpChoice.seventhCard => '7th card',
};

/// The trump as this seat knows it ("♥ Hearts", "No trump", "7th card"),
/// or null if this seat does not know it.
String? knownTrumpText(SeatView v) {
  final c = v.trumpChoice;
  if (c == null) return null;
  if (c == TrumpChoice.joker) return v.trumpRevealed ? 'No trump' : 'Joker';
  final s = v.trumpSuit;
  return s == null ? '7th card' : suitLabel(s);
}

String contractText(SeatView v, int human, {SeatLabels? labels}) {
  if (v.bidder == null) {
    return v.highBid == null
        ? 'Bidding'
        : 'High bid ${v.highBid} · ${_who(v.highBidder!, human, labels)}';
  }
  final target = targetFor(
    bid: v.bid!,
    bidder: v.bidder!,
    pairClaimedBy: v.pairClaimedBy,
  );
  final who = v.bidder == human
      ? 'You bid'
      : '${_who(v.bidder!, human, labels)} bid';
  return '$who ${v.bid}'
      '${v.multiplier > 1 ? ' ×${v.multiplier}' : ''}'
      '${target != v.bid ? ' → $target' : ''}';
}

/// The centred banner shown when trump is revealed.
/// [short]: a one-line version for short screens.
String revealBannerText(
  SeatView v,
  int human, {
  bool short = false,
  SeatLabels? labels,
}) {
  final who = _who(v.revealedBy ?? v.bidder!, human, labels);
  if (v.trumpChoice == TrumpChoice.joker) {
    return short
        ? '$who revealed: no trump'
        : '$who revealed: JOKER · no trump';
  }
  final s = v.trumpSuit;
  if (s == null) return '$who revealed trump';
  final card = v.revealedTrumpCard;
  if (v.revealForced && card != null) {
    return short
        ? '7th card ${cardText(card)}: ${suitName(s)} is trump'
        : '$who played the 7th card: ${cardText(card)} · '
              '${suitName(s)} is trump';
  }
  return '$who revealed trump: ${suitLabel(s)}';
}

/// "by West · trick 3" (or the forced 7th-card variant).
String revealedByText(SeatView v, int human, {SeatLabels? labels}) {
  if (v.revealedBy == null) return '';
  final who = seatRef(v.revealedBy!, human, labels: labels);
  // No-break spaces keep "trick 3" together if the caption wraps.
  final trick = v.revealTrick == null
      ? ''
      : ' ·\u00A0trick\u00A0${v.revealTrick}';
  if (v.revealForced) return 'played by $who$trick';
  return 'by $who$trick';
}

/// Whether trump came from the bidder's forced 7th-card play in the hand
/// of [r]. For old saves without this flag, infer it from the match [log]:
/// trump was revealed but nobody called for it after the last trump choice.
bool resultRevealForced(HandResult r, [List<GameAction> log = const []]) {
  if (!r.trumpRevealed || r.trumpChoice != TrumpChoice.seventhCard) {
    return false;
  }
  if (r.revealForced) return true;
  for (final a in log.reversed) {
    if (a.move is CallRevealMove) return false;
    if (a.move is ChooseTrumpMove) return true;
  }
  return false;
}

/// The trump line of the hand result panel. [revealForced]: whether trump
/// came from the bidder's forced 7th-card play (defaults to
/// [resultRevealForced] without a move log).
String trumpResultText(
  HandResult r,
  int human, {
  bool? revealForced,
  SeatLabels? labels,
}) {
  final choice = r.trumpChoice;
  final String what;
  if (choice == TrumpChoice.joker) {
    what = 'Joker · no trump';
  } else if (r.trumpSuit != null) {
    what =
        'Trump ${suitLabel(r.trumpSuit!)}'
        '${choice == TrumpChoice.seventhCard ? ' (7th card)' : ''}';
  } else {
    what = choice == null ? 'Trump' : 'Trump: ${trumpLabel(choice)}';
  }
  if (!r.trumpRevealed) return '$what · never revealed';
  final by = r.revealedBy;
  final who = by == null ? '' : ' by ${seatRef(by, human, labels: labels)}';
  final when = r.revealTrick == null ? '' : ' in trick ${r.revealTrick}';
  if (revealForced ?? resultRevealForced(r)) {
    return '$what · 7th card played$who$when';
  }
  return '$what · revealed$who$when';
}

/// "Match point · your team" when this hand can end the match for a team:
/// the bidding team scores ±multiplier, so a team at [score] is on match
/// point when score + m ≥ 6 or score − m ≤ −6 (m is the current stake; in
/// the auction it is 1, and only a team that could still bid counts).
String? matchPointText(SeatView v, int human) {
  final m = v.multiplier;
  bool hot(int team) {
    if (v.bidder != null && Seats.team(v.bidder!) != team) return false;
    final s = v.scores[team];
    return s + m >= 6 || s - m <= -6;
  }

  final my = Seats.team(human);
  final mine = hot(my), theirs = hot(1 - my);
  if (mine && theirs) return 'Match point · both teams';
  if (mine) return 'Match point · your team';
  if (theirs) return 'Match point · opponents';
  return null;
}
