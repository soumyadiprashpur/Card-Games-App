import 'dart:math' as math;

import 'package:engine_29/engine_29.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'theme.dart';

const _red = Color(0xFFC62828);
const _black = Color(0xFF1B1B1B);

Color suitColor(Suit s) =>
    (s == Suit.hearts || s == Suit.diamonds) ? _red : _black;

/// A playing card drawn with standard widgets.
///
/// [trump] adds a small gold corner marker (only when the viewer knows the
/// trump suit).
class PlayingCard extends StatelessWidget {
  const PlayingCard({
    super.key,
    required this.card,
    this.width = 56,
    this.enabled = true,
    this.highlighted = false,
    this.trump = false,
    this.onTap,
  });

  final Card card;
  final double width;
  final bool enabled;
  final bool highlighted;
  final bool trump;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = suitColor(card.suit);
    final w = width;
    final sym = '${card.suit.symbol}︎';
    final marker = math.max(11.0, w * 0.2);
    final face = Container(
      width: w,
      height: w * 1.4,
      decoration: BoxDecoration(
        color: Royal.ivory,
        borderRadius: BorderRadius.circular(w * 0.1),
        border: Border.all(
          color: highlighted ? Royal.gold : const Color(0xFFCDBF9F),
          width: highlighted ? 3 : 1,
        ),
        boxShadow: [
          if (highlighted)
            const BoxShadow(
              blurRadius: 10,
              spreadRadius: 2,
              color: Color(0x99E9C46A),
            ),
          const BoxShadow(
            blurRadius: 3,
            color: Color(0x33000000),
            offset: Offset(0, 1),
          ),
        ],
      ),
      padding: EdgeInsets.all(w * 0.06),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Align(
            alignment: Alignment.topLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  card.rank.code,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w900,
                    fontSize: w * 0.30,
                    height: 1.0,
                    letterSpacing: -0.5,
                  ),
                ),
                Text(
                  sym,
                  style: TextStyle(color: color, fontSize: w * 0.26, height: 1),
                ),
              ],
            ),
          ),
          Align(
            alignment: const Alignment(0.2, 0.75),
            child: Text(
              sym,
              style: TextStyle(color: color, fontSize: w * 0.52, height: 1),
            ),
          ),
          if (card.points > 0)
            Align(
              alignment: Alignment.topRight,
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: w * 0.05),
                decoration: BoxDecoration(
                  color: Royal.gold,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${card.points}',
                  style: TextStyle(
                    color: Royal.velvetDark,
                    fontSize: math.max(11.0, w * 0.17),
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
              ),
            ),
          if (trump)
            Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                width: marker,
                height: marker,
                decoration: const BoxDecoration(
                  color: Royal.gold,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.star,
                  size: marker * 0.78,
                  color: Royal.velvetDark,
                ),
              ),
            ),
        ],
      ),
    );
    return Semantics(
      label: '${card.rank.code} of ${card.suit.name}${trump ? ', trump' : ''}',
      button: onTap != null,
      enabled: enabled,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Opacity(opacity: enabled ? 1 : 0.45, child: face),
      ),
    );
  }
}

/// The back of a card (e.g. the bidder's face-down trump card).
class CardBack extends StatelessWidget {
  const CardBack({super.key, this.width = 40, this.label});
  final double width;
  final String? label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label ?? 'face-down card',
    child: Container(
      width: width,
      height: width * 1.4,
      decoration: BoxDecoration(
        color: Royal.velvetMid,
        borderRadius: BorderRadius.circular(width * 0.12),
        border: Border.all(color: Royal.trim, width: 2),
      ),
      child: Center(
        child: Icon(Icons.style, color: Royal.gold, size: width * 0.5),
      ),
    ),
  );
}

/// Sorts a hand for display: by suit, then strongest first.
List<Card> sortedHand(List<Card> hand) => List.of(hand)
  ..sort((a, b) {
    final s = a.suit.index.compareTo(b.suit.index);
    return s != 0 ? s : b.rank.strength.compareTo(a.rank.strength);
  });
