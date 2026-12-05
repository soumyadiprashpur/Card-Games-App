import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';

import '../../ui/seat_plate.dart' show TurnDeadlineRing;
import '../../ui/theme.dart';
import '../poker_table_model.dart';
import '../poker_text.dart';
import 'poker_card.dart';
import 'poker_table_extras.dart';

/// What one seat plate shows, worked out from the model (during a hand, or
/// for the hand result on screen).
@immutable
class PokerSeatInfo {
  const PokerSeatInfo({
    required this.seat,
    required this.name,
    required this.stack,
    this.bet = 0,
    this.isButton = false,
    this.isSmallBlind = false,
    this.isBigBlind = false,
    this.folded = false,
    this.allIn = false,
    this.onTurn = false,
    this.out = false,
    this.place,
    this.shownCards = const [],
    this.won = 0,
    this.checked = false,
    this.round = '',
  });

  final int seat;
  final String name;
  final int stack;
  final int bet;
  final bool isButton;
  final bool isSmallBlind;
  final bool isBigBlind;
  final bool folded;
  final bool allIn;
  final bool onTurn;
  final bool out;
  final int? place;
  final List<PokerCard> shownCards;
  final int won;
  final bool checked;

  /// The hand and street (or the result) this is for. Part of the keys of
  /// switched strip content, so a value seen again on the next street (at
  /// server speed, within one switch animation) is a new child.
  final String round;

  /// Builds the info for [seat] from [model].
  factory PokerSeatInfo.of(PokerTableModel model, int seat) {
    final v = model.view!;
    final r = model.currentResult;
    if (r != null) {
      final shown = r.shownFor(seat);
      final inHand = r.endedByFold ? r.payouts[seat] > 0 : shown != null;
      return PokerSeatInfo(
        seat: seat,
        name: model.nameOf(seat),
        stack: r.stacksAfter[seat],
        folded: !inHand && r.contributed[seat] > 0,
        out: r.stacksAfter[seat] == 0 && v.busted[seat],
        place: model.placeOf(seat),
        shownCards: shown?.cards ?? const [],
        won: r.payouts[seat],
        round: 'r${r.handNumber}',
      );
    }
    final street = v.phase;
    var checked = false;
    for (final h in v.history.reversed) {
      if (h.street != street) break;
      if (h.seat == seat) {
        checked = h.kind == PokerActionKind.check;
        break;
      }
    }
    final out = v.busted[seat];
    final live = !out && v.phase != PokerPhase.matchEnd;
    return PokerSeatInfo(
      seat: seat,
      name: model.nameOf(seat),
      stack: v.stacks[seat],
      bet: live ? v.committed[seat] : 0,
      isButton: live && v.button == seat,
      isSmallBlind: live && v.smallBlindSeat == seat,
      isBigBlind: live && v.bigBlindSeat == seat,
      folded: live && v.folded[seat],
      allIn: live && v.allIn[seat],
      onTurn: model.turnSeat == seat,
      out: out,
      place: model.placeOf(seat),
      checked: live && checked,
      round: '${v.handNumber}-${v.phase.name}',
    );
  }
}

/// Sizes of a seat plate.
@immutable
class PlateMetrics {
  const PlateMetrics._(this.boxHeight, this.stripHeight, this.font);

  /// Up to 6 seats.
  static const normal = PlateMetrics._(50, 26, 13.5);

  /// 7 to 10 seats.
  static const compact = PlateMetrics._(38, 22, 11.5);

  final double boxHeight;
  final double stripHeight;
  final double font;

  double get height => boxHeight + stripHeight;
}

/// A small round badge: D (dealer button), SB, BB.
class PokerMarker extends StatelessWidget {
  const PokerMarker(this.label, {super.key, this.size = 18});
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final dealer = label == 'D';
    return Container(
      key: ValueKey('marker-$label'),
      height: size,
      constraints: BoxConstraints(minWidth: size),
      padding: EdgeInsets.symmetric(horizontal: size * 0.15),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: dealer ? Royal.ivory : Royal.velvetDark,
        borderRadius: BorderRadius.circular(size / 2),
        border: Border.all(color: dealer ? Royal.trim : Royal.gold),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: dealer ? Royal.velvetDark : Royal.gold,
          fontSize: size * 0.56,
          fontWeight: FontWeight.w900,
          height: 1.0,
        ),
      ),
    );
  }
}

/// A bet in front of a seat: a gold chip with the amount.
class PokerBetChip extends StatelessWidget {
  const PokerBetChip({super.key, required this.amount, this.height = 22});
  final int amount;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    padding: EdgeInsets.only(left: 2, right: height * 0.35),
    decoration: BoxDecoration(
      color: const Color(0xCC1E050A),
      borderRadius: BorderRadius.circular(height / 2),
      border: Border.all(color: Royal.goldLineStrong),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: height - 6,
          height: height - 6,
          decoration: BoxDecoration(
            color: Royal.gold,
            shape: BoxShape.circle,
            border: Border.all(color: Royal.ivory, width: 2),
          ),
        ),
        SizedBox(width: height * 0.2),
        Text(
          chips(amount),
          style: TextStyle(
            color: Royal.ivory,
            fontWeight: FontWeight.w800,
            fontSize: height * 0.58,
            height: 1.0,
          ),
        ),
      ],
    ),
  );
}

/// A tag such as ALL-IN or FOLDED.
class _Tag extends StatelessWidget {
  const _Tag(this.text, {required this.font, this.gold = false});
  final String text;
  final double font;
  final bool gold;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
    decoration: BoxDecoration(
      color: gold ? Royal.gold : Royal.cardRed,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      maxLines: 1,
      style: TextStyle(
        color: gold ? Royal.velvetDark : Colors.white,
        fontSize: font * 0.78,
        fontWeight: FontWeight.w900,
        height: 1.1,
      ),
    ),
  );
}

/// The plate itself: name with D/SB/BB markers, then the stack (or Out /
/// Folded) with ALL-IN or a win tag. Dimmed when folded or out; gold ring
/// when on turn.
class PokerPlateBox extends StatelessWidget {
  const PokerPlateBox({
    super.key,
    required this.info,
    required this.width,
    this.metrics = PlateMetrics.normal,
  });

  final PokerSeatInfo info;
  final double width;
  final PlateMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final f = metrics.font;
    final i = info;
    final markers = [
      if (i.isButton) 'D',
      if (i.isSmallBlind) 'SB',
      if (i.isBigBlind) 'BB',
    ];
    final dim = i.folded || i.out;
    final second = i.out
        ? 'Out${i.place == null ? '' : ' · ${ordinal(i.place!)}'}'
        : chips(i.stack);
    final tag = i.won > 0
        ? _Tag('+${chips(i.won)}', font: f, gold: true)
        : i.allIn
        ? _Tag('ALL-IN', font: f)
        : i.folded
        ? _Tag('FOLD', font: f)
        : null;
    // Online extras (none offline): a connection dot before the name and
    // the turn countdown ring on the acting plate.
    final extras = PokerTableExtras.of(context);
    final link = extras?.linkOf(i.seat);
    final deadline = i.onTurn ? extras?.turnDeadline : null;
    final ringSize = (f * 1.3).roundToDouble();
    final box = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: width,
      height: metrics.boxHeight,
      padding: EdgeInsets.symmetric(
        horizontal: metrics == PlateMetrics.compact ? 4 : 6,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: i.onTurn ? Royal.velvetMid : Royal.velvetDark,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: i.onTurn || i.won > 0 ? Royal.gold : Royal.trim,
          width: i.onTurn ? 2.5 : 1.5,
        ),
        boxShadow: [
          if (i.onTurn)
            const BoxShadow(
              color: Royal.goldGlowStrong,
              blurRadius: 10,
              spreadRadius: 1,
            ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (link != null) ...[
                PokerLinkDot(
                  key: ValueKey('poker-link-${i.seat}-${link.name}'),
                  link: link,
                  size: metrics == PlateMetrics.compact ? 7 : 8,
                ),
                const SizedBox(width: 3),
              ],
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    i.name,
                    key: ValueKey('plate-name-${i.seat}'),
                    maxLines: 1,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: f,
                      height: 1.15,
                    ),
                  ),
                ),
              ),
              for (final m in markers) ...[
                const SizedBox(width: 2),
                PokerMarker(m, size: f + 3),
              ],
            ],
          ),
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    second,
                    key: ValueKey('plate-stack-${i.seat}'),
                    maxLines: 1,
                    style: TextStyle(
                      color: Royal.gold,
                      fontWeight: FontWeight.w800,
                      fontSize: f,
                      height: 1.15,
                    ),
                  ),
                ),
              ),
              if (tag != null) ...[const SizedBox(width: 2), tag],
              if (deadline != null) ...[
                const SizedBox(width: 2),
                SizedBox.square(
                  key: const ValueKey('poker-turn-ring'),
                  dimension: ringSize,
                  child: TurnDeadlineRing(
                    deadline: deadline,
                    limit: extras?.turnLimit,
                    showSeconds: true,
                    strokeWidth: 2,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
    return Semantics(
      label:
          '${i.name}, ${i.out ? 'out' : '${i.stack} chips'}'
          '${i.onTurn ? ', to act' : ''}${i.folded ? ', folded' : ''}'
          '${i.allIn ? ', all in' : ''}'
          '${link == PokerSeatLink.off ? ', not connected' : ''}',
      container: true,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: dim ? 0.5 : 1,
        child: box,
      ),
    );
  }
}

/// A seat on the felt: the plate plus a strip on the side facing the board
/// for its bet chip ("Check" when it checked) or, at showdown, its cards.
class PokerSeatPlate extends StatelessWidget {
  const PokerSeatPlate({
    super.key,
    required this.info,
    required this.width,
    required this.metrics,
    required this.stripBelow,
    this.stripAlignment = Alignment.center,
  });

  final PokerSeatInfo info;
  final double width;
  final PlateMetrics metrics;
  final bool stripBelow;
  final Alignment stripAlignment;

  @override
  Widget build(BuildContext context) {
    final i = info;
    final h = metrics.stripHeight;
    Widget? content;
    if (i.shownCards.isNotEmpty) {
      content = Row(
        key: ValueKey('poker-shown-${i.seat}'),
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final c in i.shownCards) ...[
            PokerCardPill(card: c, height: h - 3),
            const SizedBox(width: 2),
          ],
        ],
      );
    } else if (i.bet > 0) {
      content = PokerBetChip(
        key: ValueKey('poker-bet-${i.seat}'),
        amount: i.bet,
        height: h - 4,
      );
    } else if (i.checked) {
      content = Text(
        'Check',
        style: TextStyle(
          color: Royal.textSoft,
          fontStyle: FontStyle.italic,
          fontSize: metrics.font,
        ),
      );
    }
    final strip = SizedBox(
      width: width,
      height: h,
      child: Align(
        alignment: stripAlignment,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: a, child: child),
          ),
          child: content == null
              ? SizedBox.shrink(key: ValueKey('strip-${i.round}-none'))
              : FittedBox(
                  key: ValueKey(
                    'strip-${i.round}-${i.shownCards.isNotEmpty}-${i.bet}',
                  ),
                  fit: BoxFit.scaleDown,
                  child: content,
                ),
        ),
      ),
    );
    final plate = PokerPlateBox(
      key: ValueKey('poker-plate-${i.seat}'),
      info: i,
      width: width,
      metrics: metrics,
    );
    return SizedBox(
      width: width,
      height: metrics.height,
      child: Column(children: stripBelow ? [plate, strip] : [strip, plate]),
    );
  }
}
