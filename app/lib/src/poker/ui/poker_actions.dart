import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';

import '../../ui/theme.dart';
import '../poker_table_model.dart';
import '../poker_text.dart';
import 'poker_table_extras.dart';

/// Plays [move] and shows the reason in a SnackBar if it was refused.
Future<void> pokerAct(
  BuildContext context,
  PokerCommands commands,
  PokerMove move,
) async {
  final why = await commands.act(move);
  if (why != null && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(why)));
  }
}

/// Fold / Check or Call N / Bet or Raise (which opens [PokerRaisePanel]).
/// Only the moves in `model.legal` get a button. When it isn't my turn it
/// says whom we are waiting for. On my turn without buttons it says "Your
/// turn", or why I can't act ([PokerTableExtras.myTurnNote], online: a bot
/// is playing for me, reconnecting, my move is on its way).
class PokerActionBar extends StatefulWidget {
  const PokerActionBar({
    super.key,
    required this.model,
    required this.commands,
    this.twoRows = false,
  });

  final PokerTableModel model;
  final PokerCommands commands;

  /// Fold and Check/Call on one row, Raise under them (narrow side panel).
  final bool twoRows;

  @override
  State<PokerActionBar> createState() => _PokerActionBarState();
}

class _PokerActionBarState extends State<PokerActionBar> {
  bool _raising = false;
  int? _forVersion;

  @override
  Widget build(BuildContext context) {
    final m = widget.model;
    final l = m.legal;
    final version = m.view?.stateVersion;
    if (_forVersion != version) {
      _forVersion = version;
      _raising = false;
    }
    if (l.isEmpty) {
      final turn = m.turnSeat;
      final text = turn == null
          ? ''
          : turn == m.mySeat
          ? PokerTableExtras.of(context)?.myTurnNote ?? 'Your turn'
          : 'Waiting for ${m.nameOf(turn)}…';
      return SizedBox(
        key: const ValueKey('poker-waiting'),
        height: 48,
        child: Center(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Royal.textSoft,
              fontStyle: FontStyle.italic,
              fontSize: 15,
            ),
          ),
        ),
      );
    }
    final r = l.raise;
    if (_raising && r != null) {
      return PokerRaisePanel(
        key: ValueKey('raise-$version'),
        legal: l,
        potTotal: m.view!.potTotal,
        step: m.view!.bigBlind,
        enabled: !m.busy,
        onCancel: () => setState(() => _raising = false),
        onConfirm: (move) => pokerAct(context, widget.commands, move),
      );
    }
    final enabled = !m.busy;
    void act(PokerMove move) => pokerAct(context, widget.commands, move);
    final fold = l.canFold
        ? _ActionButton(
            key: const ValueKey('poker-action-fold'),
            label: 'Fold',
            kind: _Kind.secondary,
            onPressed: enabled ? () => act(const FoldMove()) : null,
          )
        : null;
    final passive = l.canCheck
        ? _ActionButton(
            key: const ValueKey('poker-action-check'),
            label: 'Check',
            kind: _Kind.secondary,
            onPressed: enabled ? () => act(const CheckMove()) : null,
          )
        : l.canCall
        ? _ActionButton(
            key: const ValueKey('poker-action-call'),
            label: 'Call ${chips(l.callAmount)}',
            kind: _Kind.secondary,
            onPressed: enabled ? () => act(const CallMove()) : null,
          )
        : null;
    final aggressive = r != null
        ? _ActionButton(
            key: const ValueKey('poker-action-raise'),
            label: r.kind == RaiseKind.bet ? 'Bet' : 'Raise',
            kind: _Kind.primary,
            onPressed: enabled ? () => setState(() => _raising = true) : null,
          )
        : l.canAllIn
        ? _ActionButton(
            key: const ValueKey('poker-action-allin'),
            label: 'All-in ${chips(l.allInTo)}',
            kind: _Kind.primary,
            onPressed: enabled ? () => act(const AllInMove()) : null,
          )
        : null;
    final first = [?fold, ?passive];
    if (widget.twoRows && aggressive != null && first.isNotEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _row(first),
          const SizedBox(height: 6),
          _row([aggressive]),
        ],
      );
    }
    return _row([...first, ?aggressive]);
  }

  Widget _row(List<Widget> buttons) => Row(
    children: [
      for (var i = 0; i < buttons.length; i++) ...[
        if (i > 0) const SizedBox(width: 8),
        Expanded(child: buttons[i]),
      ],
    ],
  );
}

enum _Kind { primary, secondary }

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    super.key,
    required this.label,
    required this.kind,
    required this.onPressed,
  });

  final String label;
  final _Kind kind;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final text = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(label, maxLines: 1),
    );
    const pad = EdgeInsets.symmetric(horizontal: 8);
    return kind == _Kind.primary
        ? FilledButton(
            style: FilledButton.styleFrom(padding: pad),
            onPressed: onPressed,
            child: text,
          )
        : FilledButton(
            style: FilledButton.styleFrom(
              padding: pad,
              backgroundColor: Royal.cream,
              foregroundColor: Royal.velvetDark,
            ),
            onPressed: onPressed,
            child: text,
          );
  }
}

/// Bet/raise sizing: presets (½ pot, ¾ pot, pot, all-in), a slider over the
/// legal range and a confirm button ("Raise to 120", "Bet 60").
class PokerRaisePanel extends StatefulWidget {
  const PokerRaisePanel({
    super.key,
    required this.legal,
    required this.potTotal,
    required this.onConfirm,
    this.step = 1,
    required this.onCancel,
    this.enabled = true,
  });

  final PokerLegalActions legal;
  final int potTotal;

  /// Slider steps (the big blind).
  final int step;
  final ValueChanged<PokerMove> onConfirm;
  final VoidCallback onCancel;
  final bool enabled;

  @override
  State<PokerRaisePanel> createState() => _PokerRaisePanelState();
}

class _PokerRaisePanelState extends State<PokerRaisePanel> {
  late int _amount = widget.legal.raise!.min;

  RaiseRange get _range => widget.legal.raise!;

  void _set(int a) => setState(() => _amount = a.clamp(_range.min, _range.max));

  /// Slider positions snap to whole big-blind steps (the ends are exact).
  int _snap(double v) {
    final r = _range;
    if (v >= r.max) return r.max;
    if (v <= r.min) return r.min;
    final step = widget.step < 1 ? 1 : widget.step;
    final snapped = (v / step).round() * step;
    return snapped.clamp(r.min, r.max);
  }

  PokerMove get _move {
    final l = widget.legal;
    if (l.canAllIn && _amount >= l.allInTo) return const AllInMove();
    return _range.moveTo(_amount);
  }

  String get _label {
    final l = widget.legal;
    if (l.canAllIn && _amount >= l.allInTo) return 'All-in ${chips(_amount)}';
    return _range.kind == RaiseKind.bet
        ? 'Bet ${chips(_amount)}'
        : 'Raise to ${chips(_amount)}';
  }

  @override
  Widget build(BuildContext context) {
    final r = _range;
    final presets = widget.legal.presets;
    final fixed = r.min >= r.max;
    return Column(
      key: const ValueKey('poker-raise-panel'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (presets.isNotEmpty)
          SizedBox(
            height: 32,
            child: Row(
              children: [
                for (var i = 0; i < presets.length; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(
                    child: OutlinedButton(
                      key: ValueKey('poker-preset-${presets[i].kind.name}'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        side: BorderSide(
                          color: presets[i].amountTo == _amount
                              ? Royal.gold
                              : Royal.trim,
                          width: presets[i].amountTo == _amount ? 2 : 1,
                        ),
                        foregroundColor: Royal.cream,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => _set(presets[i].amountTo),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          presets[i].label,
                          maxLines: 1,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        SizedBox(
          height: 36,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Royal.gold,
              inactiveTrackColor: Royal.goldLine,
              thumbColor: Royal.gold,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
            ),
            child: Slider(
              key: const ValueKey('poker-raise-slider'),
              min: r.min.toDouble(),
              max: fixed ? r.min + 1.0 : r.max.toDouble(),
              value: fixed
                  ? r.min.toDouble()
                  : _amount.toDouble().clamp(
                      r.min.toDouble(),
                      r.max.toDouble(),
                    ),
              onChanged: fixed ? null : (v) => _set(_snap(v)),
            ),
          ),
        ),
        Row(
          children: [
            OutlinedButton(
              key: const ValueKey('poker-raise-cancel'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: widget.onCancel,
              child: const Text('Back'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                key: const ValueKey('poker-raise-confirm'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 44),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: widget.enabled
                    ? () => widget.onConfirm(_move)
                    : null,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_label, maxLines: 1),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
