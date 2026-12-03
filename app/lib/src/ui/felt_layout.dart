import 'dart:math' as math;

import 'package:engine_29/engine_29.dart';
import 'package:material_ui/material_ui.dart' hide Card;

/// The trick box is [trickSpan] card widths wide and tall: the four cards
/// sit top, left, right and bottom inside it.
const double trickSpan = 2.9;

/// Where [seat]'s card sits in the trick (the human is at the bottom).
Alignment seatSlot(int seat, int human) {
  if (seat == Seats.partner(human)) return Alignment.topCenter;
  if (seat == (human + 3) % 4) return Alignment.centerLeft;
  if (seat == Seats.next(human)) return Alignment.centerRight;
  return Alignment.bottomCenter;
}

/// Where a trick won by [seat] flies to (towards that seat).
Alignment seatExit(int seat, int human) {
  if (seat == Seats.partner(human)) return const Alignment(0, -2.6);
  if (seat == (human + 3) % 4) return const Alignment(-3.2, 0);
  if (seat == Seats.next(human)) return const Alignment(3.2, 0);
  return const Alignment(0, 2.6);
}

/// Height of the TRUMP label plus the card in a vertical TRUMP slot, and
/// the width of that part (it sits right-aligned above the captions).
double slotHeadHeight(double cardWidth) => 16 + 4 + cardWidth * 1.4;
double slotHeadWidth(double cardWidth) => math.max(cardWidth + 16, 64);

enum _Id { partner, left, right, piles, you, slot, center }

/// Places the felt's parts from their measured sizes:
/// - the partner's plate top centre;
/// - the side plates at the left and right edges, level with the trick;
/// - the won piles (or the human's bid bubble) bottom-left;
/// - the TRUMP slot bottom-right;
/// - during play, the biggest square trick that fits between the side
///   plates without touching the slot, the piles or the partner;
/// - otherwise the [center] box in the space left over.
class FeltLayout extends StatelessWidget {
  const FeltLayout({
    super.key,
    required this.play,
    required this.slotCardWidth,
    required this.slotHorizontal,
    required this.partner,
    required this.left,
    required this.right,
    required this.center,
    this.piles,
    this.you,
    this.slot,
  });

  final bool play;
  final double slotCardWidth;
  final bool slotHorizontal;
  final Widget partner, left, right, center;
  final Widget? piles, you, slot;

  @override
  Widget build(BuildContext context) => CustomMultiChildLayout(
    delegate: _FeltDelegate(
      play: play,
      slotCardWidth: slotCardWidth,
      slotHorizontal: slotHorizontal,
    ),
    children: [
      LayoutId(id: _Id.partner, child: partner),
      LayoutId(id: _Id.left, child: left),
      LayoutId(id: _Id.right, child: right),
      if (piles != null) LayoutId(id: _Id.piles, child: piles!),
      if (you != null) LayoutId(id: _Id.you, child: you!),
      if (slot != null) LayoutId(id: _Id.slot, child: slot!),
      // Last, so a decision box (double prompt) is painted on top.
      LayoutId(id: _Id.center, child: center),
    ],
  );
}

class _FeltDelegate extends MultiChildLayoutDelegate {
  _FeltDelegate({
    required this.play,
    required this.slotCardWidth,
    required this.slotHorizontal,
  });

  final bool play;
  final double slotCardWidth;
  final bool slotHorizontal;

  static const gap = 6.0;
  static const minCard = 34.0;
  static const maxCard = 90.0;

  @override
  void performLayout(Size size) {
    final w = size.width, h = size.height;
    final loose = BoxConstraints.loose(size);

    Size lay(_Id id, BoxConstraints c) =>
        hasChild(id) ? layoutChild(id, c) : Size.zero;

    final partner = lay(_Id.partner, loose.copyWith(maxWidth: w * 0.5));
    final left = lay(_Id.left, loose.copyWith(maxWidth: w * 0.3));
    final right = lay(_Id.right, loose.copyWith(maxWidth: w * 0.3));
    final piles = lay(
      _Id.piles,
      loose.copyWith(maxWidth: w * (slotHorizontal ? 0.4 : 0.3)),
    );
    final you = lay(_Id.you, loose.copyWith(maxWidth: w * 0.3));
    final slot = lay(
      _Id.slot,
      loose.copyWith(
        maxWidth: w * 0.48,
        maxHeight: play ? math.max(0, h - right.height - gap) : h,
      ),
    );

    positionChild(_Id.partner, Offset((w - partner.width) / 2, 0));
    final slotTop = h - slot.height;
    if (hasChild(_Id.slot)) {
      positionChild(_Id.slot, Offset(w - slot.width, slotTop));
    }
    final pilesTop = h - piles.height;
    if (hasChild(_Id.piles)) positionChild(_Id.piles, Offset(0, pilesTop));
    if (hasChild(_Id.you)) positionChild(_Id.you, Offset(0, h - you.height));

    // The parts of the slot that must stay clear.
    final slotRects = <Rect>[];
    if (hasChild(_Id.slot)) {
      if (slotHorizontal) {
        slotRects.add(
          Rect.fromLTWH(w - slot.width, slotTop, slot.width, slot.height),
        );
      } else {
        final headH = math.min(slot.height, slotHeadHeight(slotCardWidth));
        final headW = headH == slot.height
            ? slot.width
            : math.min(slot.width, slotHeadWidth(slotCardWidth));
        slotRects
          ..add(Rect.fromLTWH(w - headW, slotTop, headW, headH))
          ..add(Rect.fromLTRB(w - slot.width, slotTop + headH, w, h));
      }
    }
    final blockers = [
      ...slotRects.map((r) => r.inflate(gap / 2)),
      if (hasChild(_Id.piles))
        Rect.fromLTWH(0, pilesTop, piles.width, piles.height).inflate(gap / 2),
    ];

    if (!play) {
      // Side plates beside the partner; the centre box below them.
      positionChild(_Id.left, Offset.zero);
      positionChild(_Id.right, Offset(w - right.width, 0));
      final top =
          math.max(partner.height, math.max(left.height, right.height)) + gap;
      var bottom = hasChild(_Id.slot) ? slotTop - gap : h;
      if (hasChild(_Id.you)) bottom = math.min(bottom, h);
      // A decision box may cover the slot rather than shrink too far.
      if (bottom - top < 150) bottom = h;
      final region = Rect.fromLTRB(0, top, w, math.max(top, bottom));
      final c = layoutChild(_Id.center, BoxConstraints.loose(region.size));
      positionChild(
        _Id.center,
        Offset(
          region.left + (region.width - c.width) / 2,
          region.top + (region.height - c.height) / 2,
        ),
      );
      return;
    }

    // ---- play: find the biggest trick that touches nothing.
    final colW = math.max(left.width, right.width);
    final top0 = partner.height + gap;
    final byWidth = (w - 2 * colW - 2 * gap) / trickSpan;
    final byHeight = (h - top0) / trickSpan;
    var cw = math.min(maxCard, math.min(byWidth, byHeight)).floorToDouble();
    double? trickTop;
    bool clear(double cw, double ty) {
      final span = cw * trickSpan, ch = cw * 1.4;
      final x0 = (w - span) / 2;
      final cards = [
        Rect.fromLTWH(x0 + (span - cw) / 2, ty, cw, ch), // top
        Rect.fromLTWH(x0, ty + (span - ch) / 2, cw, ch), // left
        Rect.fromLTWH(x0 + span - cw, ty + (span - ch) / 2, cw, ch), // right
        Rect.fromLTWH(x0 + (span - cw) / 2, ty + span - ch, cw, ch), // bottom
      ];
      return !cards.any((c) => blockers.any((b) => b.overlaps(c)));
    }

    for (; cw >= minCard; cw -= 1) {
      final span = cw * trickSpan;
      final centred = top0 + (h - top0 - span) / 2;
      if (clear(cw, centred)) {
        trickTop = centred;
        break;
      }
      if (clear(cw, top0)) {
        trickTop = top0;
        break;
      }
    }
    if (trickTop == null) {
      cw = math.max(minCard, math.min(cw, byHeight));
      trickTop = top0;
    }
    final span = cw * trickSpan;
    layoutChild(_Id.center, BoxConstraints.tight(Size.square(span)));
    positionChild(_Id.center, Offset((w - span) / 2, trickTop));

    // Side plates level with the left/right cards, but clear of the piles
    // and the slot below them. Both share one height so the table looks
    // balanced.
    final mid = trickTop + span / 2;
    var plateTop = mid - math.max(left.height, right.height) / 2;
    if (hasChild(_Id.slot)) {
      plateTop = math.min(plateTop, slotTop - gap - right.height);
    }
    if (hasChild(_Id.piles)) {
      plateTop = math.min(plateTop, pilesTop - gap - left.height);
    }
    plateTop = math.max(0, plateTop);
    positionChild(_Id.left, Offset(0, plateTop));
    positionChild(_Id.right, Offset(w - right.width, plateTop));
  }

  @override
  bool shouldRelayout(_FeltDelegate old) =>
      old.play != play ||
      old.slotCardWidth != slotCardWidth ||
      old.slotHorizontal != slotHorizontal;
}
