import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide Card;

import 'poker_seat_plate.dart';

/// Where one opponent's plate (with its strip) goes on the felt.
@immutable
class PokerSlot {
  const PokerSlot(this.rect, {required this.stripBelow, required this.align});
  final Rect rect;

  /// The strip (bet chip / shown cards) is under the plate: the plate is
  /// above the middle, so its chip sits between it and the board.
  final bool stripBelow;
  final Alignment align;
}

/// Positions of everything on the felt for a table of `seats`, with me at
/// the bottom centre (my bet chip; my plate and cards are drawn under the
/// felt). The seats sit at equal distances along an ellipse that fills the
/// felt (wider in landscape), going clockwise from my left:
/// [slots]`[k - 1]` is the seat `k` places after mine. Two players: the
/// opponent at the top. Six: lower-left, upper-left, top, upper-right,
/// lower-right.
///
/// Where equal spacing would put the board under a plate, the opponents
/// are drawn together towards the top (evenly, and mirrored left/right) so
/// the board keeps a usable size.
@immutable
class PokerFeltLayout {
  const PokerFeltLayout({
    required this.slots,
    required this.board,
    required this.pot,
    required this.myBet,
    required this.cardWidth,
    required this.plateWidth,
    required this.metrics,
    required this.oval,
  });

  final List<PokerSlot> slots;

  /// The 5 board cards.
  final Rect board;

  /// The pot label (just above the board).
  final Rect pot;

  /// My bet chip (bottom centre).
  final Rect myBet;
  final double cardWidth;
  final double plateWidth;
  final PlateMetrics metrics;

  /// The felt oval drawn under everything.
  final Rect oval;

  static const double pad = 4;
  static const double gap = 4;
  static const double potHeight = 18;
  static const double chipHeight = 26;
  static const double cardGap = 4;
  static const double maxCardWidth = 64;

  /// Board cards narrower than this make the layout pull the seats
  /// towards the top (if that helps).
  static const double wantCardWidth = 32;

  static final Map<(int, int, int), PokerFeltLayout> _cache = {};

  /// Lays out a felt of [size] for [seats] (2..10).
  static PokerFeltLayout of(Size size, int seats) {
    final n = seats.clamp(2, 10);
    final key = ((size.width * 4).round(), (size.height * 4).round(), n);
    final hit = _cache[key];
    if (hit != null) return hit;
    if (_cache.length > 64) _cache.clear();
    return _cache[key] = _layout(size, n);
  }

  /// The smallest height of a tall (portrait) felt for [seats]: the
  /// plates stacked down one side (more seats, more of them), the pot and a
  /// board of 30 px cards, and my chip. The table screen keeps the panel
  /// under the felt short enough to leave this much.
  static double minTallHeight(int seats) {
    final n = seats.clamp(2, 10);
    final metrics = n > 6 ? PlateMetrics.compact : PlateMetrics.normal;
    final rows = n <= 3 ? 1 : (n <= 6 ? 2 : 3);
    return rows * metrics.height + chipHeight + potHeight + 30 * 1.4 + 6 * gap;
  }

  static PokerFeltLayout _layout(Size size, int seats) {
    final w = size.width, h = size.height;
    final metrics = seats > 6 ? PlateMetrics.compact : PlateMetrics.normal;
    final ch = metrics.height;
    // Plates never narrower than these (name, stack and a tag must fit).
    final minP = seats > 6 ? 72.0 : 80.0;
    final maxP = math.max(minP, math.min(seats > 6 ? 104.0 : 124.0, w * 0.32));

    // Even spacing first, with the widest plates that clear each other
    // and leave a usable board; then narrower plates; then the seats drawn
    // towards the top.
    _Try? best;
    search:
    for (final squeeze in const [1.0, 0.92, 0.84, 0.76, 0.68]) {
      for (var p = maxP; p >= minP - 0.01; p -= 4) {
        final t = _place(size, seats, metrics, p, squeeze);
        if (t.overlaps) continue;
        _fitBoard(size, t);
        if (best == null || t.better(best)) best = t;
        if (!t.overlaps && t.cardW >= wantCardWidth) {
          best = t;
          break search;
        }
      }
    }
    if (best == null) {
      best = _place(size, seats, metrics, minP, 1);
      _fitBoard(size, best);
    }
    final t = best;
    final cx = w / 2, cy = h / 2;
    final ovalA = math.min(w / 2 - 1, t.a + t.plateW * 0.18);
    final ovalB = math.min(h / 2 - 1, t.b + ch * 0.22);
    return PokerFeltLayout(
      slots: t.slots,
      board: t.board,
      pot: t.pot,
      myBet: t.myBet,
      cardWidth: t.cardW,
      plateWidth: t.plateW,
      metrics: metrics,
      oval: Rect.fromCenter(
        center: Offset(cx, cy),
        width: ovalA * 2,
        height: ovalB * 2,
      ),
    );
  }

  /// Seats of [plateW] at equal arc lengths on the plate-centre ellipse.
  /// [squeeze] < 1 draws the opponents together towards the top.
  static _Try _place(
    Size size,
    int seats,
    PlateMetrics metrics,
    double plateW,
    double squeeze,
  ) {
    final w = size.width, h = size.height;
    final ch = metrics.height;
    final cx = w / 2, cy = h / 2;
    final a = math.max(1.0, w / 2 - pad - plateW / 2);
    final b = math.max(1.0, h / 2 - pad - ch / 2);
    final arc = _Arc(a, b, plateW, ch);
    final slots = <PokerSlot>[];
    for (var k = 1; k < seats; k++) {
      final s = 0.5 + (k / seats - 0.5) * squeeze;
      final t = arc.angleAt(s);
      final c = Offset(cx + a * math.cos(t), cy + b * math.sin(t));
      // Snap mirrored seats exactly (and the top seat to the middle).
      final dx = (c.dx - cx).abs() < 0.5 ? 0.0 : c.dx - cx;
      final rect = Rect.fromCenter(
        center: Offset(cx + dx, c.dy),
        width: plateW,
        height: ch,
      );
      slots.add(
        PokerSlot(
          rect,
          stripBelow: c.dy < cy - 0.5,
          align: dx < -0.5
              ? Alignment.centerRight
              : dx > 0.5
              ? Alignment.centerLeft
              : Alignment.center,
        ),
      );
    }
    // Mirror the right half from the left so both sides match exactly.
    for (var k = 1; k < seats; k++) {
      final m = seats - k;
      if (m <= k) break;
      final l = slots[k - 1].rect;
      final r = Rect.fromLTWH(w - l.right, l.top, l.width, l.height);
      slots[m - 1] = PokerSlot(
        r,
        stripBelow: slots[k - 1].stripBelow,
        align: Alignment.centerLeft,
      );
    }
    var overlaps = false;
    for (var i = 0; i < slots.length && !overlaps; i++) {
      for (var j = i + 1; j < slots.length; j++) {
        if (_hit(slots[i].rect, slots[j].rect, 2)) {
          overlaps = true;
          break;
        }
      }
    }
    // My chip at the bottom centre, as wide as the seats beside it allow.
    var chipW = math.min(140.0, w - 2 * pad);
    Rect chip() =>
        Rect.fromLTWH(cx - chipW / 2, h - pad - chipHeight, chipW, chipHeight);
    while (chipW > 60 && slots.any((s) => _hit(s.rect, chip(), 2))) {
      chipW -= 4;
    }
    if (slots.any((s) => _hit(s.rect, chip(), 0))) overlaps = true;
    return _Try(slots, chip(), plateW, a, b, overlaps: overlaps);
  }

  /// The largest board (with the pot above it) that fits in the middle
  /// clear of every plate and my chip, near the centre.
  static void _fitBoard(Size size, _Try t) {
    final w = size.width, h = size.height;
    final cx = w / 2, cy = h / 2;
    final obstacles = [for (final s in t.slots) s.rect, t.myBet];
    final maxByWidth = (w - 2 * 8 - 4 * cardGap) / 5;
    final top = math.min(maxCardWidth, maxByWidth);
    final step = math.max(4.0, h / 40);
    for (var cw = top; cw >= 18; cw -= 1) {
      final rowW = 5 * cw + 4 * cardGap;
      final groupH = potHeight + gap + cw * 1.4;
      for (var i = 0; i < 24; i++) {
        final off = (i.isOdd ? -1 : 1) * ((i + 1) ~/ 2) * step;
        final y0 = cy - groupH / 2 + off;
        final group = Rect.fromLTWH(cx - rowW / 2, y0, rowW, groupH);
        if (group.top < pad || group.bottom > h - pad) continue;
        if (obstacles.any((o) => _hit(o, group, gap))) continue;
        t
          ..cardW = cw
          ..pot = Rect.fromLTWH(group.left, y0, rowW, potHeight)
          ..board = Rect.fromLTWH(
            group.left,
            y0 + potHeight + gap,
            rowW,
            cw * 1.4,
          );
        return;
      }
    }
    // Nothing fits: a small board in the middle.
    const cw = 18.0;
    const rowW = 5 * cw + 4 * cardGap;
    const groupH = potHeight + gap + cw * 1.4;
    final y0 = cy - groupH / 2;
    t
      ..cardW = cw
      ..pot = Rect.fromLTWH(cx - rowW / 2, y0, rowW, potHeight)
      ..board = Rect.fromLTWH(
        cx - rowW / 2,
        y0 + potHeight + gap,
        rowW,
        cw * 1.4,
      )
      ..overlaps = true;
  }

  static bool _hit(Rect a, Rect b, double margin) =>
      a.left < b.right + margin &&
      b.left < a.right + margin &&
      a.top < b.bottom + margin &&
      b.top < a.bottom + margin;
}

/// One candidate layout.
class _Try {
  _Try(
    this.slots,
    this.myBet,
    this.plateW,
    this.a,
    this.b, {
    required this.overlaps,
  });
  final List<PokerSlot> slots;
  final Rect myBet;
  final double plateW;
  final double a;
  final double b;
  bool overlaps;
  double cardW = 0;
  Rect board = Rect.zero;
  Rect pot = Rect.zero;

  bool better(_Try o) {
    if (overlaps != o.overlaps) return !overlaps;
    return cardW > o.cardW + 0.5;
  }
}

/// Distance along the ellipse `(a cos t, b sin t)`, measured from the
/// bottom (t = 90°) towards the left (screen y points down), as a fraction
/// of the whole way round. Each step counts in plate sizes,
/// `max(|dx| / plateW, |dy| / plateH)`, so equal steps give every pair of
/// neighbouring plates the same clearance (equal on screen where the rim
/// runs straight, a little closer on the diagonals).
class _Arc {
  _Arc(double a, double b, double plateW, double plateH) {
    var len = 0.0;
    var prev = _pt(a, b, 0);
    _cum[0] = 0;
    for (var i = 1; i <= _n; i++) {
      final p = _pt(a, b, i * 2 * math.pi / _n);
      final d = p - prev;
      len += math.max(d.dx.abs() / plateW, d.dy.abs() / plateH);
      _cum[i] = len;
      prev = p;
    }
    for (var i = 0; i <= _n; i++) {
      _cum[i] /= len;
    }
  }

  static const _n = 720;
  final List<double> _cum = List.filled(_n + 1, 0);

  static Offset _pt(double a, double b, double u) {
    final t = math.pi / 2 + u;
    return Offset(a * math.cos(t), b * math.sin(t));
  }

  /// The ellipse angle at fraction [s] (0..1) of the way round.
  double angleAt(double s) {
    var lo = 0, hi = _n;
    while (hi - lo > 1) {
      final mid = (lo + hi) ~/ 2;
      if (_cum[mid] < s) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final span = _cum[hi] - _cum[lo];
    final f = span <= 0 ? 0.0 : (s - _cum[lo]) / span;
    final u = (lo + f) * 2 * math.pi / _n;
    return math.pi / 2 + u;
  }
}
