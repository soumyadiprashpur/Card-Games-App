import 'dart:math' as math;

import 'package:engine_29/engine_29.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'table_text.dart';
import 'theme.dart';

Color suitColor(Suit s) =>
    (s == Suit.hearts || s == Suit.diamonds) ? Royal.cardRed : Royal.cardBlack;

/// A plain card-suit mark at any size, independent of emoji font fallback.
class SuitMark extends StatelessWidget {
  const SuitMark({super.key, required this.suit, required this.size});

  final Suit suit;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _SuitPainter(suit));
}

class _SuitPainter extends CustomPainter {
  const _SuitPainter(this.suit);

  final Suit suit;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    final shape = Path();
    switch (suit) {
      case Suit.hearts:
        shape
          ..moveTo(50, 89)
          ..cubicTo(41, 80, 6, 55, 6, 32)
          ..cubicTo(6, 9, 35, 3, 50, 22)
          ..cubicTo(65, 3, 94, 9, 94, 32)
          ..cubicTo(94, 55, 59, 80, 50, 89)
          ..close();
      case Suit.diamonds:
        shape
          ..moveTo(50, 4)
          ..lineTo(91, 50)
          ..lineTo(50, 96)
          ..lineTo(9, 50)
          ..close();
      case Suit.spades:
        shape
          ..moveTo(50, 5)
          ..cubicTo(37, 20, 7, 41, 7, 59)
          ..cubicTo(7, 76, 28, 84, 44, 69)
          ..quadraticBezierTo(45, 84, 32, 94)
          ..lineTo(68, 94)
          ..quadraticBezierTo(55, 84, 56, 69)
          ..cubicTo(72, 84, 93, 76, 93, 59)
          ..cubicTo(93, 41, 63, 20, 50, 5)
          ..close();
      case Suit.clubs:
        shape
          ..addOval(const Rect.fromLTWH(29, 6, 42, 43))
          ..addOval(const Rect.fromLTWH(7, 36, 45, 43))
          ..addOval(const Rect.fromLTWH(48, 36, 45, 43))
          ..moveTo(54, 56)
          ..quadraticBezierTo(54, 82, 68, 94)
          ..lineTo(32, 94)
          ..quadraticBezierTo(46, 82, 46, 56)
          ..close();
    }
    canvas.drawPath(shape, Paint()..color = suitColor(suit));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SuitPainter oldDelegate) => suit != oldDelegate.suit;
}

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
    this.leftIndex = false,
    this.onTap,
  });

  final Card card;
  final double width;
  final bool enabled;
  final bool highlighted;
  final bool trump;

  /// Puts the points badge in the left corner under the rank and suit, so
  /// an overlapping fan (which covers the right side) still shows it.
  final bool leftIndex;
  final VoidCallback? onTap;

  Widget _badge(double w) => Container(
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
  );

  @override
  Widget build(BuildContext context) {
    final color = suitColor(card.suit);
    final w = width;
    final marker = math.max(11.0, w * 0.2);
    final face = Container(
      width: w,
      height: w * 1.4,
      decoration: BoxDecoration(
        color: Royal.ivory,
        borderRadius: BorderRadius.circular(w * 0.1),
        border: Border.all(
          color: highlighted ? Royal.gold : Royal.cardBorder,
          width: highlighted ? 3 : 1,
        ),
        boxShadow: [
          if (highlighted)
            const BoxShadow(
              blurRadius: 10,
              spreadRadius: 2,
              color: Royal.goldGlow,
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
                SuitMark(suit: card.suit, size: w * 0.25),
                if (leftIndex && card.points > 0) ...[
                  SizedBox(height: w * 0.04),
                  _badge(w),
                ],
              ],
            ),
          ),
          Align(
            alignment: const Alignment(0.2, 0.75),
            child: SuitMark(suit: card.suit, size: w * 0.49),
          ),
          if (card.points > 0 && !leftIndex)
            Align(alignment: Alignment.topRight, child: _badge(w)),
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
      label:
          '${cardSpoken(card)}${trump ? ', trump' : ''}'
          '${enabled ? '' : ', not playable'}',
      button: onTap != null,
      enabled: enabled,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: enabled
            ? face
            : Stack(
                children: [
                  face,
                  // A grey scrim keeps the rank readable but clearly "off".
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0x80766668),
                        borderRadius: BorderRadius.circular(w * 0.1),
                      ),
                    ),
                  ),
                ],
              ),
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
