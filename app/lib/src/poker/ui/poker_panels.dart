import 'package:material_ui/material_ui.dart' hide Card;

import '../../ui/theme.dart';
import '../poker_table_model.dart';
import '../poker_text.dart';
import 'poker_table_extras.dart';

/// The boxed look shared by the result, bust, match-end and error panels.
class _PanelBox extends StatelessWidget {
  const _PanelBox({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    decoration: BoxDecoration(
      color: Royal.velvetDark,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Royal.gold, width: 1.5),
    ),
    child: child,
  );
}

/// A title, lines that scroll when they don't fit, and buttons that always
/// stay visible.
class _Panel extends StatelessWidget {
  const _Panel({
    super.key,
    required this.title,
    this.titleKey,
    this.lines = const [],
    this.lineKey,
    required this.buttons,
  });

  final String title;
  final Key? titleKey;
  final List<String> lines;
  final String Function(int i)? lineKey;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => _PanelBox(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          key: titleKey,
          textAlign: TextAlign.center,
          style: Royal.title(18),
        ),
        if (lines.isNotEmpty)
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < lines.length; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1),
                      child: Text(
                        lines[i],
                        key: lineKey == null ? null : ValueKey(lineKey!(i)),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: i == 0 ? Colors.white : Royal.textSoft,
                          fontWeight: i == 0
                              ? FontWeight.w700
                              : FontWeight.w500,
                          fontSize: i == 0 ? 15 : 13.5,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < buttons.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(child: buttons[i]),
            ],
          ],
        ),
      ],
    ),
  );
}

Widget _button(
  String key,
  String label,
  VoidCallback? onPressed, {
  bool primary = false,
}) {
  final child = FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(label, maxLines: 1),
  );
  const pad = EdgeInsets.symmetric(horizontal: 6);
  return primary
      ? FilledButton(
          key: ValueKey(key),
          style: FilledButton.styleFrom(padding: pad),
          onPressed: onPressed,
          child: child,
        )
      : OutlinedButton(
          key: ValueKey(key),
          style: OutlinedButton.styleFrom(padding: pad),
          onPressed: onPressed,
          child: child,
        );
}

/// The result of `model.currentResult`: who won what, with which hand,
/// split and side pots, who went out. Continue moves to the next pending
/// result (or back to play).
class PokerResultPanel extends StatelessWidget {
  const PokerResultPanel({
    super.key,
    required this.model,
    required this.commands,
  });

  final PokerTableModel model;
  final PokerCommands commands;

  @override
  Widget build(BuildContext context) {
    final r = model.currentResult!;
    final count = model.pendingResults.length;
    final note = PokerTableExtras.of(context)?.resultNote;
    final lines = [...handResultLines(r, model.nameOf, model.placeOf), ?note];
    final more = count > 1 ? ' (1 of $count)' : '';
    final finalHand = count == 1 && model.view!.winner != null
        ? ' · final hand'
        : '';
    return _Panel(
      key: const ValueKey('poker-result'),
      title: 'Hand ${r.handNumber}$more$finalHand',
      titleKey: const ValueKey('poker-result-title'),
      lines: lines,
      lineKey: (i) => 'poker-result-line-$i',
      buttons: [
        _button(
          'poker-result-continue',
          model.watching ? 'Next' : 'Continue',
          model.busy ? null : () => commands.continueAfterResult(),
          primary: true,
        ),
      ],
    );
  }
}

/// "You finished 4th": Play again / Watch bots finish / Home.
class PokerBustPanel extends StatelessWidget {
  const PokerBustPanel({
    super.key,
    required this.model,
    required this.commands,
  });

  final PokerTableModel model;
  final PokerCommands commands;

  @override
  Widget build(BuildContext context) {
    final place = model.placeOf(model.mySeat);
    return _Panel(
      key: const ValueKey('poker-bust'),
      title: place == null ? 'You are out' : 'You finished ${ordinal(place)}',
      titleKey: const ValueKey('poker-bust-title'),
      lines: const ['You have no chips left.'],
      buttons: [
        if (model.canPlayAgain)
          _button(
            'poker-play-again',
            'Play again',
            model.busy ? null : () => commands.newMatch(),
            primary: true,
          ),
        _button(
          'poker-watch',
          'Watch bots',
          model.busy ? null : () => commands.watch(),
        ),
        _button('poker-leave-home', 'Home', () {
          commands.leave(context, home: true);
        }),
      ],
    );
  }
}

/// The match is over: "You won the table!" or who won and my place.
class PokerMatchEndPanel extends StatelessWidget {
  const PokerMatchEndPanel({
    super.key,
    required this.model,
    required this.commands,
  });

  final PokerTableModel model;
  final PokerCommands commands;

  @override
  Widget build(BuildContext context) {
    final v = model.view!;
    final won = v.winner == model.mySeat;
    final place = model.placeOf(model.mySeat);
    return _Panel(
      key: ValueKey(won ? 'poker-win' : 'poker-match-end'),
      title: won
          ? 'You won the table!'
          : '${model.nameOf(v.winner ?? 0)} won the table',
      titleKey: const ValueKey('poker-match-end-title'),
      lines: [
        if (won)
          'You hold all ${chips(v.config.totalChips)} chips.'
        else if (place != null)
          'You finished ${ordinal(place)}.',
      ],
      buttons: [
        if (model.canPlayAgain)
          _button(
            'poker-play-again',
            'Play again',
            model.busy ? null : () => commands.newMatch(),
            primary: true,
          ),
        _button('poker-leave-home', 'Home', () {
          commands.leave(context, home: true);
        }),
      ],
    );
  }
}

/// I'm out and watching the bots finish.
class PokerWatchingBar extends StatelessWidget {
  const PokerWatchingBar({
    super.key,
    required this.model,
    required this.commands,
  });

  final PokerTableModel model;
  final PokerCommands commands;

  @override
  Widget build(BuildContext context) {
    final place = model.placeOf(model.mySeat);
    return Row(
      key: const ValueKey('poker-watching'),
      children: [
        Expanded(
          child: Text(
            'Watching${place == null ? '' : ' · you finished ${ordinal(place)}'}',
            maxLines: 2,
            style: const TextStyle(
              color: Royal.textSoft,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
        const SizedBox(width: 8),
        _button('poker-leave-home', 'Home', () {
          commands.leave(context, home: true);
        }),
      ],
    );
  }
}

/// Why play stopped, with Retry.
class PokerErrorPanel extends StatelessWidget {
  const PokerErrorPanel({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('poker-error'),
    padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
    decoration: BoxDecoration(
      color: Royal.cream,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        const Icon(Icons.error_outline, color: Royal.cardRed),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Royal.velvetDark, fontSize: 13.5),
          ),
        ),
        TextButton(
          key: const ValueKey('poker-retry'),
          style: TextButton.styleFrom(foregroundColor: Royal.velvet),
          onPressed: onRetry,
          child: const Text('Retry'),
        ),
      ],
    ),
  );
}
