import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide Card;

import 'poker_seat_plate.dart';

/// Where one opponent's plate (with its strip) goes on the felt.
@immutable
class PokerSlot {
  const PokerSlot(this.rect, {required this.stripBelow, required this.align});
  final Rect rect;
  final bool stripBelow;
  final Alignment align;
}

/// Positions of everything on the felt for a table of `seats`, with me at
/// the bottom. Opponents go clockwise from my left: [slots]`[k - 1]` is the
/// seat `k` places after mine.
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

  /// Lays out a felt of [size] for [seats] (2..10). A wide felt (landscape)
  /// keeps the opponents in side columns and a top row; a tall one stacks
  /// rows above and below a full-width board.
  static PokerFeltLayout of(Size size, int seats) {
    final n = seats.clamp(2, 10);
    return size.width > size.height * 1.25 ? _columns(size, n) : _rows(size, n);
  }

  /// The smallest height of a tall (portrait) felt for [seats] that keeps
  /// board cards at least 30 px wide.
  static double minTallHeight(int seats) {
    final n = seats.clamp(2, 10);
    final metrics = n > 6 ? PlateMetrics.compact : PlateMetrics.normal;
    final spec = _rowSpecs[n - 1]!;
    var fixed = 0.0;
    for (final row in spec) {
      if (row.contains('B')) continue;
      fixed += row.length == 1 && row.first == 'me'
          ? chipHeight + 2
          : metrics.height;
    }
    return fixed + (spec.length + 1) * gap + potHeight + gap + 30 * 1.4;
  }

  // Portrait rows, top to bottom. 'B' is the board row; 'me' my bet chip.
  static const _rowSpecs = <int, List<List<String>>>{
    1: [
      ['C'],
      ['B'],
      ['me'],
    ],
    2: [
      ['L', 'R'],
      ['B'],
      ['me'],
    ],
    3: [
      ['L', 'C', 'R'],
      ['B'],
      ['me'],
    ],
    4: [
      ['L', 'R'],
      ['B'],
      ['L', 'me', 'R'],
    ],
    5: [
      ['L', 'C', 'R'],
      ['B'],
      ['L', 'me', 'R'],
    ],
    6: [
      ['L', 'CL', 'CR', 'R'],
      ['B'],
      ['L', 'me', 'R'],
    ],
    7: [
      ['L', 'C', 'R'],
      ['L', 'R'],
      ['B'],
      ['L', 'me', 'R'],
    ],
    8: [
      ['L', 'CL', 'CR', 'R'],
      ['L', 'R'],
      ['B'],
      ['L', 'me', 'R'],
    ],
    9: [
      ['L', 'C', 'R'],
      ['L', 'R'],
      ['L', 'R'],
      ['B'],
      ['L', 'me', 'R'],
    ],
  };

  static PokerFeltLayout _rows(Size size, int seats) {
    final w = size.width, h = size.height;
    final metrics = seats > 6 ? PlateMetrics.compact : PlateMetrics.normal;
    final plateW = seats > 6
        ? ((w - 26) / 4).clamp(64.0, 104.0)
        : ((w - 24) / 3).clamp(80.0, 124.0);
    final spec = _rowSpecs[seats - 1]!;
    final ch = metrics.height;
    double rowHeight(List<String> row) => row.contains('B')
        ? 0
        : row.length == 1 && row.first == 'me'
        ? chipHeight + 2
        : ch;
    final fixed = spec.fold<double>(0, (a, r) => a + rowHeight(r));
    final gaps = (spec.length + 1) * gap;
    final cardByHeight = (h - fixed - gaps - potHeight - gap) / 1.4;
    final cardByWidth = (w - 2 * 8 - 4 * cardGap) / 5;
    final cardW = math.max(
      18.0,
      math.min(maxCardWidth, math.min(cardByHeight, cardByWidth)),
    );
    final boardRowH = potHeight + gap + cardW * 1.4;
    final used = fixed + boardRowH + gaps;
    final extraGap = math.max(0.0, h - used) / (spec.length + 1);

    // Left/right/centre x positions in a row.
    final left = pad, right = w - pad - plateW;
    double xOf(List<String> row, String t) {
      if (row.contains('CL')) {
        final i = row.indexOf(t);
        return pad + i * (w - 2 * pad - plateW) / 3;
      }
      return switch (t) {
        'L' => left,
        'R' => right,
        _ => (w - plateW) / 2,
      };
    }

    final placed = <String, PokerSlot>{}; // "row:token"
    var y = gap + extraGap;
    var boardIndex = spec.indexWhere((r) => r.contains('B'));
    late Rect board, pot, myBet;
    final cardRowW = 5 * cardW + 4 * cardGap;
    for (var ri = 0; ri < spec.length; ri++) {
      final row = spec[ri];
      if (row.contains('B')) {
        pot = Rect.fromLTWH((w - cardRowW) / 2, y, cardRowW, potHeight);
        board = Rect.fromLTWH(
          (w - cardRowW) / 2,
          y + potHeight + gap,
          cardRowW,
          cardW * 1.4,
        );
        y += boardRowH + gap + extraGap;
        continue;
      }
      final above = ri < boardIndex;
      for (final t in row) {
        if (t == 'me') {
          final cw = math.min(
            140.0,
            row.length > 1 ? right - left - plateW - 8 : w - 16,
          );
          myBet = Rect.fromLTWH((w - cw) / 2, y, cw, chipHeight);
          continue;
        }
        final align = switch (t) {
          'L' => Alignment.centerRight,
          'R' => Alignment.centerLeft,
          _ => Alignment.center,
        };
        placed['$ri:$t'] = PokerSlot(
          Rect.fromLTWH(xOf(row, t), y, plateW, ch),
          stripBelow: above,
          align: align,
        );
      }
      y += rowHeight(row) + gap + extraGap;
    }
    // Clockwise from my left: left side bottom-up, top row's centre seats
    // left to right, right side top-down.
    final order = <PokerSlot>[];
    for (var ri = spec.length - 1; ri >= 0; ri--) {
      if (placed['$ri:L'] case final s?) order.add(s);
    }
    for (final t in ['CL', 'C', 'CR']) {
      if (placed['0:$t'] case final s?) order.add(s);
    }
    for (var ri = 0; ri < spec.length; ri++) {
      if (placed['$ri:R'] case final s?) order.add(s);
    }
    return PokerFeltLayout(
      slots: order,
      board: board,
      pot: pot,
      myBet: myBet,
      cardWidth: cardW,
      plateWidth: plateW,
      metrics: metrics,
      oval: Rect.fromLTRB(
        plateW * 0.3,
        ch * 0.35,
        w - plateW * 0.3,
        h - ch * 0.2,
      ),
    );
  }

  // Landscape: (left column, top row, right column) counts per opponents.
  static const _columnSpecs = <int, (int, int, int)>{
    1: (0, 1, 0),
    2: (0, 2, 0),
    3: (1, 1, 1),
    4: (1, 2, 1),
    5: (1, 3, 1),
    6: (2, 2, 2),
    7: (2, 3, 2),
    8: (3, 2, 3),
    9: (3, 3, 3),
  };

  static PokerFeltLayout _columns(Size size, int seats) {
    final w = size.width, h = size.height;
    final metrics = seats > 6 ? PlateMetrics.compact : PlateMetrics.normal;
    final plateW = seats > 6
        ? (w * 0.18).clamp(64.0, 104.0)
        : (w * 0.2).clamp(80.0, 124.0);
    final ch = metrics.height;
    final (nl, nt, nr) = _columnSpecs[seats - 1]!;

    List<double> spread(int count, double a, double b, double item) {
      if (count == 0) return const [];
      final s = math.max(0.0, (b - a - count * item) / (count + 1));
      return [for (var k = 0; k < count; k++) a + s + k * (item + s)];
    }

    final cx0 = nl > 0 ? pad + plateW + 8 : 8.0;
    final cx1 = nr > 0 ? w - pad - plateW - 8 : w - 8;
    final topFitsCentre = nt * plateW + (nt - 1) * 8 <= cx1 - cx0;
    final topXs = topFitsCentre
        ? spread(nt, cx0, cx1, plateW)
        : spread(nt, pad, w - pad, plateW);
    final topBottom = nt > 0 ? pad + ch : 0.0;
    final sidesTop = topFitsCentre ? pad : topBottom + gap;
    final leftYs = spread(nl, sidesTop, h - pad, ch);
    final rightYs = spread(nr, sidesTop, h - pad, ch);

    // Board between the side columns, under the top row, above my chip.
    final by0 = nt > 0 ? topBottom + gap : pad;
    final by1 = h - pad - chipHeight - gap;
    final cardW = math.max(
      18.0,
      math.min(
        maxCardWidth - 8,
        math.min(
          (cx1 - cx0 - 4 * cardGap) / 5,
          (by1 - by0 - potHeight - gap) / 1.4,
        ),
      ),
    );
    final cardRowW = 5 * cardW + 4 * cardGap;
    final groupH = potHeight + gap + cardW * 1.4;
    final gy = by0 + math.max(0.0, (by1 - by0 - groupH) / 2);
    final midX = (cx0 + cx1) / 2;
    final pot = Rect.fromLTWH(midX - cardRowW / 2, gy, cardRowW, potHeight);
    final board = Rect.fromLTWH(
      midX - cardRowW / 2,
      gy + potHeight + gap,
      cardRowW,
      cardW * 1.4,
    );
    final chipW = math.min(140.0, cx1 - cx0);
    final myBet = Rect.fromLTWH(
      midX - chipW / 2,
      h - pad - chipHeight,
      chipW,
      chipHeight,
    );

    final order = <PokerSlot>[
      for (final y in leftYs.reversed)
        PokerSlot(
          Rect.fromLTWH(pad, y, plateW, ch),
          stripBelow: true,
          align: Alignment.centerRight,
        ),
      for (final x in topXs)
        PokerSlot(
          Rect.fromLTWH(x, pad, plateW, ch),
          stripBelow: true,
          align: Alignment.center,
        ),
      for (final y in rightYs)
        PokerSlot(
          Rect.fromLTWH(w - pad - plateW, y, plateW, ch),
          stripBelow: true,
          align: Alignment.centerLeft,
        ),
    ];
    return PokerFeltLayout(
      slots: order,
      board: board,
      pot: pot,
      myBet: myBet,
      cardWidth: cardW,
      plateWidth: plateW,
      metrics: metrics,
      oval: Rect.fromLTRB(plateW * 0.45, ch * 0.3, w - plateW * 0.45, h - 2),
    );
  }
}
