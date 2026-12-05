import 'package:engine_29/engine_29.dart' show Suit;
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';

import '../../ui/playing_card.dart' show CardBack, SuitMark;
import '../../ui/theme.dart';

export '../../ui/playing_card.dart' show CardBack;

/// engine_29's suit with the same index (both enums list S, H, D, C), so
/// the 29 suit painter can draw poker cards.
Suit suitOf(PokerSuit s) => Suit.values[s.index];

Color pokerSuitColor(PokerSuit s) => s.isRed ? Royal.cardRed : Royal.cardBlack;

String pokerCardSpoken(PokerCard c) {
  const ranks = {14: 'Ace', 13: 'King', 12: 'Queen', 11: 'Jack'};
  final suit = switch (c.suit) {
    PokerSuit.spades => 'spades',
    PokerSuit.hearts => 'hearts',
    PokerSuit.diamonds => 'diamonds',
    PokerSuit.clubs => 'clubs',
  };
  return '${ranks[c.rank] ?? '${c.rank}'} of $suit';
}

/// A poker card in the style of the 29 `PlayingCard` (ivory face, rank and
/// suit in the corner, a big suit in the middle). Narrow cards (under 40
/// px) switch to a big centred rank over the suit so they stay readable.
class PokerCardFace extends StatelessWidget {
  const PokerCardFace({
    super.key,
    required this.card,
    this.width = 56,
    this.highlighted = false,
  });

  final PokerCard card;
  final double width;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final w = width;
    final color = pokerSuitColor(card.suit);
    final compact = w < 40;
    final Widget content = compact
        ? Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                card.rankLabel,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w900,
                  fontSize: w * (card.rank == 10 ? 0.40 : 0.48),
                  height: 1.0,
                  letterSpacing: -0.5,
                ),
              ),
              SizedBox(height: w * 0.06),
              SuitMark(suit: suitOf(card.suit), size: w * 0.42),
            ],
          )
        : Stack(
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      card.rankLabel,
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w900,
                        fontSize: w * 0.30,
                        height: 1.0,
                        letterSpacing: -0.5,
                      ),
                    ),
                    SuitMark(suit: suitOf(card.suit), size: w * 0.25),
                  ],
                ),
              ),
              Align(
                alignment: const Alignment(0.2, 0.75),
                child: SuitMark(suit: suitOf(card.suit), size: w * 0.49),
              ),
            ],
          );
    return Semantics(
      label: pokerCardSpoken(card),
      excludeSemantics: true,
      child: Container(
        width: w,
        height: w * 1.4,
        padding: EdgeInsets.all(w * 0.06),
        decoration: BoxDecoration(
          color: Royal.ivory,
          borderRadius: BorderRadius.circular(w * 0.1),
          border: Border.all(
            color: highlighted ? Royal.gold : Royal.cardBorder,
            width: highlighted ? 2.5 : 1,
          ),
          boxShadow: [
            if (highlighted)
              const BoxShadow(
                blurRadius: 8,
                spreadRadius: 1,
                color: Royal.goldGlow,
              ),
            const BoxShadow(
              blurRadius: 3,
              color: Color(0x33000000),
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: content,
      ),
    );
  }
}

/// A card as a small one-line tag ("A♠"), for showdown cards on a seat
/// plate where a full card would not fit.
class PokerCardPill extends StatelessWidget {
  const PokerCardPill({super.key, required this.card, this.height = 22});

  final PokerCard card;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    label: pokerCardSpoken(card),
    excludeSemantics: true,
    child: Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: height * 0.18),
      decoration: BoxDecoration(
        color: Royal.ivory,
        borderRadius: BorderRadius.circular(height * 0.22),
        border: Border.all(color: Royal.cardBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            card.rankLabel,
            style: TextStyle(
              color: pokerSuitColor(card.suit),
              fontWeight: FontWeight.w900,
              fontSize: height * 0.66,
              height: 1.0,
            ),
          ),
          SizedBox(width: height * 0.06),
          SuitMark(suit: suitOf(card.suit), size: height * 0.55),
        ],
      ),
    ),
  );
}

/// An empty board position.
class PokerCardSlot extends StatelessWidget {
  const PokerCardSlot({super.key, this.width = 56});

  final double width;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: width * 1.4,
    decoration: BoxDecoration(
      color: Royal.feltShade,
      borderRadius: BorderRadius.circular(width * 0.1),
      border: Border.all(color: Royal.goldLine),
    ),
  );
}

/// Two face-down cards (an opponent's hand, or mine before it is known).
class PokerHiddenCards extends StatelessWidget {
  const PokerHiddenCards({super.key, required this.width});
  final double width;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CardBack(width: width),
      SizedBox(width: width * 0.1),
      CardBack(width: width),
    ],
  );
}
