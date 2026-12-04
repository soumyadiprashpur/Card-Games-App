import 'dart:async';
import 'dart:math' as math;

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../table/table_model.dart' show SeatLabels;
import 'felt_layout.dart';
import 'playing_card.dart';
import 'suit_text.dart';
import 'table_ctx.dart';
import 'table_text.dart';
import 'theme.dart';

/// Asks before calling for a reveal, then sends [CallRevealMove].
Future<void> confirmReveal(
  BuildContext context,
  WidgetRef ref,
  TableCtx ctx,
) async {
  final v = ctx.view;
  final mine = ctx.iAmBidder ? knownTrumpText(v) : null;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(
        mine == null ? 'Reveal trump?' : 'Reveal your trump ($mine)?',
      ),
      content: const Text(
        'Everyone will see it. If you then hold a trump you must play it.',
        style: TextStyle(color: Royal.textSoft, fontSize: 15),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.visibility),
          onPressed: () => Navigator.pop(c, true),
          label: const Text('Reveal'),
        ),
      ],
    ),
  );
  if (ok == true && context.mounted) {
    await sendMove(context, ref, const CallRevealMove());
  }
}

/// The TRUMP slot's public-state caption (short enough for one line in
/// every layout; see trump_ui_test).
const revealedToAllText = 'Revealed to all';

/// The TRUMP slot's private-state caption for the bidder.
const onlyYouKnowText = 'Only you know';

/// What the viewer knows about trump, as caption lines for the TRUMP slot.
/// [revealed] is the state being shown (it lags the real state during the
/// flip, so the caption turns with the card).
class _TrumpFacts {
  _TrumpFacts(this.ctx, {required this.revealed});
  final TableCtx ctx;
  final bool revealed;

  SeatView get v => ctx.view;
}

/// The labelled TRUMP card on the felt (plan v3 §D1). It shows what the
/// viewer may know about trump, and whether that is private or public.
class TrumpSlot extends ConsumerStatefulWidget {
  const TrumpSlot({
    super.key,
    required this.ctx,
    required this.cardWidth,
    this.horizontal = false,
    this.maxWidth = 150,
  });

  final TableCtx ctx;
  final double cardWidth;

  /// Captions beside the card instead of under it.
  final bool horizontal;

  /// The widest the slot (card plus captions) may be.
  final double maxWidth;

  @override
  ConsumerState<TrumpSlot> createState() => _TrumpSlotState();
}

class _TrumpSlotState extends ConsumerState<TrumpSlot>
    with TickerProviderStateMixin {
  late final AnimationController _flip = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
    value: 1,
  );
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  bool get _actionable =>
      !widget.ctx.busy &&
      (widget.ctx.canCallReveal || widget.ctx.forcedSeventh != null);

  @override
  void initState() {
    super.initState();
    _syncPulse();
  }

  @override
  void didUpdateWidget(TrumpSlot old) {
    super.didUpdateWidget(old);
    final o = old.ctx.view, n = widget.ctx.view;
    if (!o.trumpRevealed && n.trumpRevealed && o.handNumber == n.handNumber) {
      _flip.forward(from: 0);
    }
    _syncPulse();
  }

  void _syncPulse() {
    if (_actionable) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else if (_pulse.isAnimating || _pulse.value != 0) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _flip.dispose();
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _onTap() async {
    final ctx = widget.ctx;
    if (ctx.busy) return;
    final forced = ctx.forcedSeventh;
    if (forced != null) {
      await sendMove(context, ref, forced);
    } else if (ctx.canCallReveal) {
      await confirmReveal(context, ref, ctx);
    }
  }

  // ------------------------------------------------------------ card faces

  double get _w => widget.cardWidth;

  Widget _tile({required Color bg, required Widget child, Color? border}) =>
      Container(
        width: _w,
        height: _w * 1.4,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(_w * 0.1),
          border: Border.all(color: border ?? Royal.cardBorder, width: 1.5),
        ),
        alignment: Alignment.center,
        padding: EdgeInsets.all(_w * 0.06),
        child: child,
      );

  Widget _word(String text) => FittedBox(
    // Never shrinks at the sizes used (≥ 44 wide); the caption names it too.
    fit: BoxFit.scaleDown,
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontFamily: Royal.titleFamily,
        color: Royal.gold,
        fontWeight: FontWeight.w900,
        fontSize: math.max(11, _w * 0.25),
        height: 1.05,
      ),
    ),
  );

  /// The face of the bidder's choice as the viewer knows it.
  Widget _choiceFace({required bool revealed}) {
    final v = widget.ctx.view;
    final choice = v.trumpChoice!;
    if (choice == TrumpChoice.joker) {
      return _tile(
        bg: Royal.plum,
        border: Royal.trim,
        child: _word(revealed ? 'NO\nTRUMP' : 'JOKER'),
      );
    }
    final suit = v.trumpSuit;
    // The face-down 7th card itself, unless it is the last card and so is
    // shown (and played) in the hand row: then the slot shows its suit, so
    // the card isn't on screen twice.
    final inHandRow = widget.ctx.forcedSeventh != null && v.myHand.isEmpty;
    if (!revealed && choice == TrumpChoice.seventhCard && !inHandRow) {
      final card = v.myFaceDownCard;
      if (card != null) return PlayingCard(card: card, width: _w, trump: true);
    }
    if (suit == null) {
      // 7th card chosen; the card arrives with the second deal.
      return _tile(
        bg: Royal.brown,
        border: Royal.trim,
        child: _word('7th\nCARD'),
      );
    }
    return _tile(
      bg: Royal.ivory,
      child: SuitMark(suit: suit, size: _w * 0.62),
    );
  }

  /// Private to the bidder: a dashed gold border and a lock (full colour,
  /// so the choice stays easy to read).
  Widget _locked(Widget face) => Stack(
    clipBehavior: Clip.none,
    children: [
      CustomPaint(
        foregroundPainter: _DashedBorder(radius: _w * 0.1),
        child: face,
      ),
      Positioned(
        right: -7,
        top: -7,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: Royal.velvetDark,
            shape: BoxShape.circle,
            border: Border.all(color: Royal.gold, width: 1.5),
          ),
          child: const Icon(Icons.lock, size: 14, color: Royal.gold),
        ),
      ),
    ],
  );

  Widget _glow(Widget face) => Stack(
    clipBehavior: Clip.none,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_w * 0.1),
          boxShadow: const [
            BoxShadow(color: Royal.goldGlow, blurRadius: 12, spreadRadius: 2),
          ],
        ),
        child: face,
      ),
      Positioned(
        right: -7,
        top: -7,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: Royal.gold,
            shape: BoxShape.circle,
            border: Border.all(color: Royal.velvetDark, width: 1.5),
          ),
          child: const Icon(
            Icons.visibility,
            size: 14,
            color: Royal.velvetDark,
          ),
        ),
      ),
    ],
  );

  Widget _back() => CardBack(width: _w, label: 'Trump card, face down');

  /// What the slot showed before the reveal (the flip starts from it).
  Widget _beforeFace() {
    final v = widget.ctx.view;
    return widget.ctx.iAmBidder && v.trumpChoice != null
        ? _locked(_choiceFace(revealed: false))
        : _back();
  }

  Widget _face(bool revealed) {
    final v = widget.ctx.view;
    if (v.trumpChoice == null) return _back();
    if (revealed) return _glow(_choiceFace(revealed: true));
    return _locked(_choiceFace(revealed: false));
  }

  // -------------------------------------------------------------- captions

  List<Widget> _captions(_TrumpFacts f) {
    final ctx = f.ctx;
    final v = f.v;
    final forced = ctx.forcedSeventh;
    final bidder = ctx.name(v.bidder!);
    final textAlign = widget.horizontal ? TextAlign.start : TextAlign.end;
    const strong = TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.w800,
      fontSize: 14,
      height: 1.2,
    );
    const soft = TextStyle(color: Royal.textSoft, fontSize: 12, height: 1.2);
    Widget line(Widget lead, String text, TextStyle style) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        lead,
        const SizedBox(width: 4),
        Flexible(
          child: Text(text, style: style, textAlign: textAlign),
        ),
      ],
    );
    // A narrow slot (short portrait felt) has about 94 px beside the card.
    // There the private/public line drops its leading icon, which the
    // card's own lock / eye badge already shows, so it stays on one line.
    final narrow = widget.horizontal && widget.maxWidth <= 160;
    Widget iconLine(
      IconData icon,
      String text, {
      Key? key,
      bool badgeOnCard = false,
    }) => Row(
      key: key,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!(narrow && badgeOnCard)) ...[
          Icon(icon, size: 15, color: Royal.gold),
          const SizedBox(width: 3),
        ],
        Flexible(
          child: Text(
            text,
            textAlign: textAlign,
            style: const TextStyle(
              color: Royal.gold,
              fontWeight: FontWeight.w800,
              fontSize: 13,
              height: 1.2,
            ),
          ),
        ),
      ],
    );

    /// "♥ Hearts", "No trump (Joker)", "7th card" — what trump is.
    Widget? what() {
      final c = v.trumpChoice;
      if (c == null) return null;
      if (c == TrumpChoice.joker) {
        return Text(
          f.revealed ? 'No trump (Joker)' : 'Joker · no trump',
          style: strong,
          textAlign: textAlign,
          key: const ValueKey('trump-what'),
        );
      }
      final s = v.trumpSuit;
      if (s == null) {
        return Text(
          '7th card',
          style: strong,
          textAlign: textAlign,
          key: const ValueKey('trump-what'),
        );
      }
      return KeyedSubtree(
        key: const ValueKey('trump-what'),
        child: line(SuitChip(suit: s, size: 14), suitName(s), strong),
      );
    }

    final lines = <Widget>[];
    void add(Widget? w) {
      if (w != null) lines.add(w);
    }

    if (v.trumpChoice == null || (!ctx.iAmBidder && !f.revealed)) {
      add(
        v.phase == Phase.trumpSelect
            ? Text('$bidder is choosing…', style: soft, textAlign: textAlign)
            : iconLine(Icons.lock, 'Only $bidder knows'),
      );
    } else if (!f.revealed) {
      add(what());
      final fd = v.myFaceDownCard;
      if (v.trumpChoice == TrumpChoice.seventhCard &&
          fd != null &&
          forced == null) {
        add(
          SuitText(
            '7th card ${cardText(fd)}',
            style: soft,
            textAlign: textAlign,
          ),
        );
      }
      add(
        iconLine(
          Icons.lock,
          onlyYouKnowText,
          key: const ValueKey('private'),
          badgeOnCard: true,
        ),
      );
    } else {
      add(what());
      add(
        iconLine(
          Icons.visibility,
          revealedToAllText,
          key: const ValueKey('public'),
          badgeOnCard: true,
        ),
      );
      final card = v.revealedTrumpCard;
      final seventh = v.trumpChoice == TrumpChoice.seventhCard && card != null
          ? (v.myHand.contains(card)
                ? '7th card ${cardText(card)}, in your hand'
                : '7th card ${cardText(card)}')
          : null;
      if (seventh != null) {
        add(SuitText(seventh, style: soft, textAlign: textAlign));
      }
      final by = revealedByText(v, ctx.human, labels: ctx.labels);
      if (by.isNotEmpty) add(Text(by, style: soft, textAlign: textAlign));
    }
    const action = TextStyle(
      color: Royal.gold,
      fontWeight: FontWeight.w900,
      fontSize: 13,
      decoration: TextDecoration.underline,
      decorationColor: Royal.gold,
    );
    if (!ctx.busy && forced != null) {
      add(Text('Play 7th card', textAlign: textAlign, style: action));
    } else if (!ctx.busy && ctx.canCallReveal) {
      add(Text('Tap to reveal', textAlign: textAlign, style: action));
    }
    return lines;
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.ctx.view;
    const label = Text(
      'TRUMP',
      style: TextStyle(
        color: Royal.gold,
        fontWeight: FontWeight.w900,
        fontSize: 13,
        letterSpacing: 1.5,
        height: 1.2,
      ),
    );

    return AnimatedBuilder(
      animation: Listenable.merge([_flip, _pulse]),
      builder: (context, _) {
        final t = _flip.value;
        // The card and its caption turn together at the half-way point.
        final shownRevealed = v.trumpRevealed && t >= 0.5;
        Widget face;
        if (t >= 1 || !v.trumpRevealed) {
          face = _face(v.trumpRevealed);
        } else {
          final angle = t * math.pi;
          final firstHalf = angle < math.pi / 2;
          face = Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0015)
              ..multiply(
                Matrix4.rotationY(firstHalf ? angle : angle - math.pi),
              ),
            child: firstHalf ? _beforeFace() : _face(true),
          );
        }
        final p = _pulse.value;
        final card = KeyedSubtree(
          key: const ValueKey('trump-card'),
          child: p == 0
              ? face
              : DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(_w * 0.1),
                    boxShadow: [
                      BoxShadow(
                        color: Royal.gold.withValues(alpha: 0.5 + 0.4 * p),
                        blurRadius: 6 + 12 * p,
                        spreadRadius: 1 + 3 * p,
                      ),
                    ],
                  ),
                  child: face,
                ),
        );
        final captions = _captions(
          _TrumpFacts(widget.ctx, revealed: shownRevealed),
        );
        final Widget body;
        if (widget.horizontal) {
          body = ConstrainedBox(
            constraints: BoxConstraints(maxWidth: widget.maxWidth),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 6),
                  child: card,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [label, ...captions],
                  ),
                ),
              ],
            ),
          );
        } else {
          // Label and card right-aligned above right-aligned captions; the
          // felt layout relies on slotHeadHeight/slotHeadWidth.
          body = ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.max(widget.maxWidth, slotHeadWidth(_w)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                SizedBox(
                  width: slotHeadWidth(_w),
                  height: slotHeadHeight(_w),
                  child: Column(
                    children: [
                      const SizedBox(height: 16, child: label),
                      const SizedBox(height: 4),
                      card,
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                ...captions,
              ],
            ),
          );
        }
        return Semantics(
          container: true,
          button: _actionable,
          label: _semantics(shownRevealed),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _actionable ? _onTap : null,
            // Scales only if a screen is too short to fit it at all.
            child: FittedBox(fit: BoxFit.scaleDown, child: body),
          ),
        );
      },
    );
  }

  String _semantics(bool revealed) {
    if (!revealed && !widget.ctx.iAmBidder) return 'Trump, hidden';
    final v = widget.ctx.view;
    final known = knownTrumpText(v);
    if (known == null) return 'Trump, hidden';
    return 'Trump $known, ${revealed ? 'revealed to everyone' : 'only you know'}';
  }
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder({required this.radius});
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Royal.gold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          Radius.circular(radius),
        ).deflate(1.25),
      );
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 6), paint);
        d += 10;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) => old.radius != radius;
}

/// The always-visible trump chip in the top bar. It never shrinks its text;
/// give it a full-width row.
class TrumpChip extends StatefulWidget {
  const TrumpChip({super.key, required this.view});
  final SeatView view;

  @override
  State<TrumpChip> createState() => _TrumpChipState();
}

/// When trump is revealed the chip turns public together with the TRUMP
/// card's flip (half way through it), not a moment before.
const _chipTurnDelay = Duration(milliseconds: 225);

class _TrumpChipState extends State<TrumpChip> {
  Timer? _turn;

  /// The viewer's knowledge just before the reveal, shown until the flip's
  /// midpoint. A non-bidder therefore keeps "Trump: hidden" (never the
  /// bidder's private "only you" chip) and then sees the public chip.
  SeatView? _before;

  @override
  void didUpdateWidget(TrumpChip old) {
    super.didUpdateWidget(old);
    final o = old.view, n = widget.view;
    if (!o.trumpRevealed && n.trumpRevealed && o.handNumber == n.handNumber) {
      _turn?.cancel();
      _before = o;
      _turn = Timer(_chipTurnDelay, () {
        if (mounted) {
          setState(() {
            _turn = null;
            _before = null;
          });
        }
      });
    } else if (n.handNumber != o.handNumber || !n.trumpRevealed) {
      _turn?.cancel();
      _turn = null;
      _before = null;
    }
  }

  @override
  void dispose() {
    _turn?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // While the slot's card turns, show what the viewer knew before.
    final v = (_turn == null ? null : _before) ?? widget.view;
    final revealed = v.trumpRevealed;
    if (v.bidder == null || v.phase == Phase.auction) {
      return const SizedBox.shrink();
    }
    const dark = TextStyle(
      color: Royal.cardBlack,
      fontWeight: FontWeight.w800,
      fontSize: 13,
    );
    const quiet = TextStyle(
      color: Royal.velvetMid,
      fontWeight: FontWeight.w800,
      fontSize: 13,
    );
    final parts = <Widget>[];
    Widget item(Widget icon, String label, TextStyle style) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 4),
        Flexible(child: Text(label, style: style)),
      ],
    );

    final choice = v.trumpChoice;
    if (choice == null) {
      parts.add(
        item(
          const Icon(Icons.style, size: 15, color: Royal.velvetMid),
          v.phase == Phase.trumpSelect ? 'Trump: choosing' : 'Trump: hidden',
          dark,
        ),
      );
    } else {
      final suit = v.trumpSuit;
      if (choice == TrumpChoice.joker) {
        parts.add(Text(revealed ? 'No trump' : 'Joker', style: dark));
      } else if (suit == null) {
        parts.add(const Text('7th card', style: dark));
      } else {
        parts.add(item(SuitMark(suit: suit, size: 15), suitName(suit), dark));
      }
      if (revealed) {
        parts.add(
          item(
            const Icon(Icons.visibility, size: 15, color: Royal.velvetMid),
            'everyone',
            quiet,
          ),
        );
      } else {
        parts.add(
          item(
            const Icon(Icons.lock, size: 14, color: Royal.velvetMid),
            'only you',
            quiet,
          ),
        );
      }
    }
    return Container(
      key: const ValueKey('trump-chip'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: Royal.ivory,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Royal.trim, width: 1.5),
      ),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.center,
        children: parts,
      ),
    );
  }
}

/// A gold banner near the top of the felt for about 2.5 s after trump is
/// revealed, naming who revealed it and what it is.
class RevealBanner extends StatefulWidget {
  const RevealBanner({
    super.key,
    required this.view,
    required this.human,
    this.alignment = Alignment.topCenter,
    this.compact = false,
    this.labels,
  });

  /// Seat names (online: real names); the offline names when null.
  final SeatLabels? labels;

  /// A short screen: shorter text on one line, so the banner stays over the
  /// score bar instead of covering seats and the side rail.
  final bool compact;
  final SeatView view;
  final int human;
  final Alignment alignment;

  @override
  State<RevealBanner> createState() => _RevealBannerState();
}

class _RevealBannerState extends State<RevealBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 2500),
      )..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) {
          setState(() => _text = null);
        }
      });
  String? _text;

  @override
  void didUpdateWidget(RevealBanner old) {
    super.didUpdateWidget(old);
    final o = old.view, n = widget.view;
    if (!o.trumpRevealed && n.trumpRevealed && o.handNumber == n.handNumber) {
      _text = revealBannerText(
        n,
        widget.human,
        short: widget.compact,
        labels: widget.labels,
      );
      _ctrl.forward(from: 0);
    } else if (n.handNumber != o.handNumber && _text != null) {
      _ctrl.stop();
      _text = null;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    if (text == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: Align(
        alignment: widget.alignment,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, child) {
            final t = _ctrl.value;
            final opacity = t < 0.08
                ? t / 0.08
                : (t > 0.88 ? (1 - t) / 0.12 : 1.0);
            return Opacity(opacity: opacity.clamp(0.0, 1.0), child: child);
          },
          child: Container(
            key: const ValueKey('reveal-banner'),
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            padding: widget.compact
                ? const EdgeInsets.symmetric(horizontal: 14, vertical: 6)
                : const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            constraints: BoxConstraints(maxWidth: widget.compact ? 560 : 380),
            decoration: BoxDecoration(
              color: Royal.gold,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Royal.velvetDark, width: 2),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x99000000),
                  blurRadius: 16,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.visibility, color: Royal.velvetDark),
                const SizedBox(width: 8),
                Flexible(
                  child: SuitText(
                    text,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Royal.velvetDark,
                      fontWeight: FontWeight.w900,
                      fontSize: widget.compact ? 15 : 17,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
