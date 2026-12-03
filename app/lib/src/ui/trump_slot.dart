import 'dart:math' as math;

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'playing_card.dart';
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

/// The labelled TRUMP card on the felt (plan v3 §D1). It shows what the
/// viewer may know about trump, and whether that is private or public.
class TrumpSlot extends ConsumerStatefulWidget {
  const TrumpSlot({
    super.key,
    required this.ctx,
    required this.cardWidth,
    this.horizontal = false,
  });

  final TableCtx ctx;
  final double cardWidth;

  /// Captions beside the card instead of under it (landscape).
  final bool horizontal;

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

  Widget _tile({
    required Color bg,
    required Widget child,
    Color border = const Color(0xFFCDBF9F),
  }) {
    final w = widget.cardWidth;
    return Container(
      width: w,
      height: w * 1.4,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(w * 0.1),
        border: Border.all(color: border, width: 1.5),
      ),
      padding: EdgeInsets.all(w * 0.06),
      child: FittedBox(fit: BoxFit.scaleDown, child: child),
    );
  }

  /// The face of the bidder's choice as the viewer knows it.
  Widget _choiceFace({required bool revealed}) {
    final v = widget.ctx.view;
    final w = widget.cardWidth;
    final choice = v.trumpChoice!;
    if (choice == TrumpChoice.joker) {
      return _tile(
        bg: Royal.plum,
        border: Royal.trim,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              revealed ? 'NO\nTRUMP' : 'JOKER',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: Royal.titleFamily,
                color: Royal.gold,
                fontWeight: FontWeight.w900,
                fontSize: 18,
                height: 1.05,
              ),
            ),
            if (!revealed)
              const Text(
                'no trump',
                style: TextStyle(color: Royal.textMuted, fontSize: 12),
              ),
          ],
        ),
      );
    }
    final card = revealed ? v.revealedTrumpCard : v.myFaceDownCard;
    if (choice == TrumpChoice.seventhCard && card != null) {
      return PlayingCard(card: card, width: w, trump: true);
    }
    final suit = v.trumpSuit;
    if (suit == null) {
      // 7th card chosen; the card arrives with the second deal.
      return _tile(
        bg: Royal.brown,
        border: Royal.trim,
        child: const Text(
          '7th\nCARD',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: Royal.titleFamily,
            color: Royal.gold,
            fontWeight: FontWeight.w900,
            fontSize: 18,
            height: 1.05,
          ),
        ),
      );
    }
    return _tile(
      bg: Royal.ivory,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            suitSym(suit),
            style: TextStyle(color: suitColor(suit), fontSize: 40, height: 1.0),
          ),
          Text(
            suitName(suit),
            style: TextStyle(
              color: suitColor(suit),
              fontWeight: FontWeight.w800,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }

  Widget _locked(Widget face) => Stack(
    clipBehavior: Clip.none,
    children: [
      Opacity(opacity: 0.6, child: face),
      Positioned(
        right: -6,
        top: -6,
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

  Widget _glow(Widget face) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(widget.cardWidth * 0.1),
      boxShadow: const [
        BoxShadow(color: Color(0x99E9C46A), blurRadius: 12, spreadRadius: 2),
      ],
    ),
    child: face,
  );

  Widget _back() =>
      CardBack(width: widget.cardWidth, label: 'Trump card, face down');

  /// What the slot showed before the reveal (the flip starts from it).
  Widget _beforeFace() {
    final v = widget.ctx.view;
    return widget.ctx.iAmBidder && v.trumpChoice != null
        ? _locked(_choiceFace(revealed: false))
        : _back();
  }

  Widget _currentFace() {
    final v = widget.ctx.view;
    if (v.trumpChoice == null) return _back();
    if (v.trumpRevealed) return _glow(_choiceFace(revealed: true));
    return _locked(_choiceFace(revealed: false));
  }

  // -------------------------------------------------------------- captions

  List<Widget> _captions() {
    final ctx = widget.ctx;
    final v = ctx.view;
    final bidder = ctx.name(v.bidder!);
    const strong = TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.w800,
      fontSize: 13,
    );
    const soft = TextStyle(color: Royal.textSoft, fontSize: 12);
    Widget iconLine(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: Royal.gold),
        const SizedBox(width: 3),
        Flexible(child: Text(text, style: strong)),
      ],
    );

    final lines = <Widget>[];
    if (v.trumpChoice == null) {
      lines.add(
        Text(
          v.phase == Phase.trumpSelect
              ? (ctx.iAmBidder ? 'Choose above' : '$bidder choosing…')
              : '$bidder chose',
          style: soft,
          textAlign: TextAlign.center,
        ),
      );
    } else if (!v.trumpRevealed) {
      lines.add(iconLine(Icons.lock, 'Only you know'));
    } else if (v.trumpChoice == TrumpChoice.joker) {
      lines.add(iconLine(Icons.visibility, 'Revealed · Joker'));
      lines.add(Text(revealedByText(v, ctx.human), style: soft));
    } else {
      lines.add(iconLine(Icons.visibility, 'Revealed to everyone'));
      lines.add(
        Text(
          revealedByText(v, ctx.human),
          style: soft,
          textAlign: TextAlign.center,
        ),
      );
    }
    final forced = ctx.forcedSeventh;
    if (!ctx.busy && forced != null) {
      lines.add(
        Text(
          'Tap: play your 7th card (${cardText(forced.card)})',
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Royal.gold,
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      );
    } else if (!ctx.busy && ctx.canCallReveal) {
      lines.add(
        const Text(
          'Tap to reveal',
          style: TextStyle(
            color: Royal.gold,
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      );
    }
    return lines;
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.ctx.view;
    final w = widget.cardWidth;
    final hiddenToMe = v.trumpChoice == null;
    final label = Text(
      hiddenToMe && v.phase != Phase.trumpSelect ? 'TRUMP · hidden' : 'TRUMP',
      style: const TextStyle(
        color: Royal.gold,
        fontWeight: FontWeight.w900,
        fontSize: 13,
        letterSpacing: 1,
      ),
    );

    final card = AnimatedBuilder(
      animation: Listenable.merge([_flip, _pulse]),
      builder: (context, _) {
        Widget face;
        final t = _flip.value;
        if (t >= 1 || !v.trumpRevealed) {
          face = _currentFace();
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
            child: firstHalf ? _beforeFace() : _currentFace(),
          );
        }
        final p = _pulse.value;
        if (p == 0) return face;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(w * 0.1),
            boxShadow: [
              BoxShadow(
                color: Royal.gold.withValues(alpha: 0.5 + 0.4 * p),
                blurRadius: 6 + 12 * p,
                spreadRadius: 1 + 3 * p,
              ),
            ],
          ),
          child: face,
        );
      },
    );

    final captions = _captions();
    final Widget body;
    if (widget.horizontal) {
      body = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          card,
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 112),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, ...captions],
            ),
          ),
        ],
      );
    } else {
      body = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: math.max(w + 40, 124)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            label,
            const SizedBox(height: 3),
            card,
            const SizedBox(height: 3),
            ...captions,
          ],
        ),
      );
    }
    return Semantics(
      container: true,
      button: _actionable,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _actionable ? _onTap : null,
        child: body,
      ),
    );
  }
}

/// The always-visible trump chip in the top bar.
class TrumpChip extends StatelessWidget {
  const TrumpChip({super.key, required this.view});
  final SeatView view;

  @override
  Widget build(BuildContext context) {
    final v = view;
    if (v.bidder == null || v.phase == Phase.auction) {
      return const SizedBox.shrink();
    }
    const dark = TextStyle(
      color: Royal.cardBlack,
      fontWeight: FontWeight.w800,
      fontSize: 13,
    );
    final parts = <Widget>[];
    void add(Widget w) {
      if (parts.isNotEmpty) parts.add(const SizedBox(width: 4));
      parts.add(w);
    }

    final choice = v.trumpChoice;
    if (choice == null) {
      add(const Icon(Icons.style, size: 15, color: Royal.velvetMid));
      add(
        Text(
          v.phase == Phase.trumpSelect ? 'Trump: choosing' : 'Trump: hidden',
          style: dark,
        ),
      );
    } else {
      final suit = v.trumpSuit;
      if (choice == TrumpChoice.joker) {
        add(Text(v.trumpRevealed ? 'No trump' : 'Joker', style: dark));
      } else if (suit == null) {
        add(const Text('7th card', style: dark));
      } else {
        add(
          Text(
            suitSym(suit),
            style: dark.copyWith(color: suitColor(suit), fontSize: 16),
          ),
        );
        add(Text(suitName(suit), style: dark));
      }
      if (v.trumpRevealed) {
        add(const Icon(Icons.visibility, size: 15, color: Royal.velvetMid));
        if (choice != TrumpChoice.joker) {
          add(const Text('everyone', style: dark));
        }
      } else {
        add(const Icon(Icons.lock, size: 14, color: Royal.velvetMid));
        add(const Text('only you', style: dark));
      }
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Royal.ivory,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Royal.trim, width: 1.5),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(mainAxisSize: MainAxisSize.min, children: parts),
      ),
    );
  }
}

/// A centred gold banner for about 2.5 s after trump is revealed, naming
/// who revealed it and what it is.
class RevealBanner extends StatefulWidget {
  const RevealBanner({super.key, required this.view, required this.human});
  final SeatView view;
  final int human;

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
      _text = revealBannerText(n, widget.human);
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
        alignment: const Alignment(0, -0.15),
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
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            constraints: const BoxConstraints(maxWidth: 380),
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
                  child: Text(
                    text,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Royal.velvetDark,
                      fontWeight: FontWeight.w900,
                      fontSize: 17,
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
