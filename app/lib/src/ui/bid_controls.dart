import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'table_ctx.dart';
import 'theme.dart';

/// Auction controls: a stepper [−] [17] [+], then **Bid 17** or **Hold 17**,
/// and **Pass**. Give it a key per state version so the value resets.
class BidControls extends ConsumerStatefulWidget {
  const BidControls({super.key, required this.ctx, this.compact = false});
  final TableCtx ctx;
  final bool compact;

  @override
  ConsumerState<BidControls> createState() => _BidControlsState();
}

class _BidControlsState extends ConsumerState<BidControls> {
  int? _value;

  @override
  Widget build(BuildContext context) {
    final ctx = widget.ctx;
    final busy = ctx.busy;
    final bids = [
      for (final mv in ctx.legal)
        if (mv is BidMove) mv.value,
    ]..sort();
    final h = widget.compact ? 44.0 : 52.0;
    final padding = EdgeInsets.symmetric(horizontal: widget.compact ? 6 : 16);
    // The compact (landscape rail) controls are 44 tall and so is their
    // tap area, so all of them fit a short rail without scrolling.
    final tap = widget.compact ? MaterialTapTargetSize.shrinkWrap : null;
    final pass = OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: Size(widget.compact ? 48 : 64, h),
        padding: padding,
        tapTargetSize: tap,
      ),
      onPressed: busy ? null : () => sendMove(context, ref, const PassMove()),
      child: const Text(
        'Pass',
        maxLines: 1,
        softWrap: false,
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    );
    if (bids.isEmpty) return SizedBox(width: double.infinity, child: pass);

    final lo = bids.first, hi = bids.last;
    final value = (_value ?? lo).clamp(lo, hi);
    final hold = value == ctx.view.highBid;

    Widget step(IconData icon, String tip, int? to) => IconButton.filled(
      tooltip: tip,
      style: IconButton.styleFrom(
        backgroundColor: Royal.cream,
        foregroundColor: Royal.velvetDark,
        disabledBackgroundColor: Royal.creamFaint,
        minimumSize: Size(widget.compact ? 44 : 48, widget.compact ? 44 : 48),
        tapTargetSize: tap,
      ),
      icon: Icon(icon),
      onPressed: to == null ? null : () => setState(() => _value = to),
    );

    final stepper = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        step(Icons.remove, 'Lower', value > lo ? value - 1 : null),
        Container(
          width: widget.compact ? 46 : 60,
          alignment: Alignment.center,
          child: Text(
            '$value',
            semanticsLabel: 'Bid value $value',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: widget.compact ? 22 : 24,
            ),
          ),
        ),
        step(Icons.add, 'Higher', value < hi ? value + 1 : null),
      ],
    );
    final bid = FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: Size(widget.compact ? 48 : 64, h),
        padding: padding,
        tapTargetSize: tap,
      ),
      onPressed: busy ? null : () => sendMove(context, ref, BidMove(value)),
      child: Text(
        hold ? 'Hold $value' : 'Bid $value',
        maxLines: 1,
        softWrap: false,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
      ),
    );
    if (widget.compact) {
      // Bid and Pass side by side, so both fit the short landscape panel
      // without scrolling.
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: stepper),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(flex: 3, child: bid),
              const SizedBox(width: 6),
              Expanded(flex: 2, child: pass),
            ],
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        stepper,
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(flex: 3, child: bid),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: pass),
          ],
        ),
      ],
    );
  }
}

/// The double / redouble decision, shown as a card in the middle of the
/// felt so the hand below doesn't move. "No double" is the default.
class DoublePrompt extends ConsumerWidget {
  const DoublePrompt({
    super.key,
    required this.ctx,
    this.compact = false,
    this.inRow = false,
  });
  final TableCtx ctx;

  /// Just the two buttons, stacked, for the landscape side rail (the status
  /// line above them asks the question).
  final bool compact;

  /// With [compact]: the buttons side by side (the portrait bottom panel).
  final bool inRow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ctx.view;
    final redouble = v.phase == Phase.doubleBidTeam;
    final title = redouble
        ? 'You were doubled. Redouble?'
        : 'Double the contract?';
    final info = redouble
        ? '${ctx.name(v.doubledBy!)} doubled: the hand counts ×2.\n'
              'Redouble: the hand counts ×4.'
        : '${ctx.name(v.bidder!)} bid ${v.bid}.\n'
              'Double: the hand counts ×2.';
    final yes = redouble ? const RedoubleMove() : const DoubleMove();
    final no = redouble ? const NoRedoubleMove() : const NoDoubleMove();
    // Labels keep their full size (they wrap rather than shrink).
    const buttonPadding = EdgeInsets.symmetric(horizontal: 10, vertical: 8);
    if (compact) {
      final noButton = FilledButton(
        style: FilledButton.styleFrom(padding: buttonPadding),
        onPressed: ctx.busy ? null : () => sendMove(context, ref, no),
        child: Text(
          redouble ? 'No redouble' : 'No double',
          textAlign: TextAlign.center,
        ),
      );
      final yesButton = OutlinedButton(
        style: OutlinedButton.styleFrom(padding: buttonPadding),
        onPressed: ctx.busy ? null : () => sendMove(context, ref, yes),
        child: Text(
          redouble ? 'Redouble (×4)' : 'Double (×2)',
          textAlign: TextAlign.center,
        ),
      );
      if (inRow) {
        return Row(
          children: [
            Expanded(child: noButton),
            const SizedBox(width: 10),
            Expanded(child: yesButton),
          ],
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [noButton, const SizedBox(height: 6), yesButton],
      );
    }
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: Royal.velvetDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Royal.gold, width: 2),
        boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 12)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, textAlign: TextAlign.center, style: Royal.title(18)),
          const SizedBox(height: 4),
          Text(
            info,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Royal.textSoft, fontSize: 14),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(padding: buttonPadding),
                  onPressed: ctx.busy ? null : () => sendMove(context, ref, no),
                  child: Text(
                    redouble ? 'No redouble' : 'No double',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(padding: buttonPadding),
                  onPressed: ctx.busy
                      ? null
                      : () => sendMove(context, ref, yes),
                  child: Text(
                    redouble ? 'Redouble' : 'Double',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
