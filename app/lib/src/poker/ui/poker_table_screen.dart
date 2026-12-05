import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../../ui/theme.dart';
import '../poker_controller.dart';
import '../poker_routes.dart';
import '../poker_table_source.dart';
import '../poker_text.dart';
import 'poker_actions.dart';
import 'poker_card.dart';
import 'poker_felt.dart';
import 'poker_felt_layout.dart';
import 'poker_panels.dart';
import 'poker_seat_plate.dart';
import 'poker_table_extras.dart';

/// The poker table. Draws only from [pokerTableModelProvider] and acts only
/// through [pokerCommandsProvider], so the same screen serves the offline
/// match and (with both providers overridden) an online room.
class PokerTableScreen extends ConsumerWidget {
  const PokerTableScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(pokerTableModelProvider);
    final commands = ref.watch(pokerCommandsProvider);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, c) {
            if (!model.hasTable) {
              return _NoTable(model: model, commands: commands);
            }
            final landscape = c.maxWidth > c.maxHeight;
            return landscape
                ? _landscape(context, c, model, commands)
                : _portrait(context, c, model, commands);
          },
        ),
      ),
    );
  }

  Widget _portrait(
    BuildContext context,
    BoxConstraints c,
    PokerTableModel model,
    PokerCommands commands,
  ) {
    const headerH = 52.0;
    final seats = model.seats;
    final cardW = (c.maxWidth * (seats > 6 ? 0.14 : 0.16)).clamp(46.0, 72.0);
    final myRowH = cardW * 1.4;
    final feltMin = PokerFeltLayout.minTallHeight(seats);
    final slotMax = math.max(
      56.0,
      c.maxHeight - headerH - myRowH - feltMin - 6 - 8,
    );
    return Column(
      children: [
        SizedBox(
          height: headerH,
          child: _Header(model: model, commands: commands, oneLine: false),
        ),
        ?PokerTableExtras.of(context)?.banner,
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: PokerFelt(model: model),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
          child: SizedBox(
            height: myRowH,
            child: _MyRow(model: model, cardWidth: cardW),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: slotMax),
            child: _Slot(model: model, commands: commands, twoRows: false),
          ),
        ),
      ],
    );
  }

  Widget _landscape(
    BuildContext context,
    BoxConstraints c,
    PokerTableModel model,
    PokerCommands commands,
  ) {
    const headerH = 40.0;
    final panelW = (c.maxWidth * 0.3).clamp(210.0, 280.0);
    final bodyH = c.maxHeight - headerH;
    final cardW = (bodyH * 0.19).clamp(40.0, 60.0);
    return Column(
      children: [
        SizedBox(
          height: headerH,
          child: _Header(model: model, commands: commands, oneLine: true),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(2, 2, 2, 2),
                  child: PokerFelt(model: model),
                ),
              ),
              Container(
                width: panelW,
                padding: const EdgeInsets.fromLTRB(6, 6, 8, 6),
                decoration: const BoxDecoration(
                  border: Border(left: BorderSide(color: Royal.goldLine)),
                ),
                child: Column(
                  children: [
                    // Landscape: an online banner heads the side panel, so
                    // the short felt keeps its height.
                    ?PokerTableExtras.of(context)?.banner,
                    SizedBox(
                      height: cardW * 1.4,
                      child: _MyRow(model: model, cardWidth: cardW),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: _Slot(
                          model: model,
                          commands: commands,
                          twoRows: true,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Back, Home, "Hand 12 · Blinds 25/50 · next level in 3 hands", Rules.
class _Header extends StatelessWidget {
  const _Header({
    required this.model,
    required this.commands,
    required this.oneLine,
  });

  final PokerTableModel model;
  final PokerCommands commands;
  final bool oneLine;

  @override
  Widget build(BuildContext context) {
    final v = model.view!;
    final sub = [
      nextLevelText(v),
      if (model.subtitle.isNotEmpty) model.subtitle,
    ].join(' · ');
    const titleStyle = TextStyle(
      color: Royal.gold,
      fontWeight: FontWeight.w800,
      fontSize: 15,
    );
    const subStyle = TextStyle(color: Royal.textSoft, fontSize: 12.5);
    final Widget text = oneLine
        ? FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: handAndBlinds(v), style: titleStyle),
                  TextSpan(text: ' · $sub', style: subStyle),
                ],
              ),
              key: const ValueKey('poker-header-text'),
              maxLines: 1,
            ),
          )
        : Column(
            key: const ValueKey('poker-header-text'),
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(handAndBlinds(v), maxLines: 1, style: titleStyle),
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(sub, maxLines: 1, style: subStyle),
              ),
            ],
          );
    const compact = VisualDensity(horizontal: -2, vertical: -2);
    return DecoratedBox(
      decoration: royalBar(),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('poker-back'),
            tooltip: 'Back',
            visualDensity: compact,
            color: Royal.gold,
            icon: const Icon(Icons.arrow_back),
            onPressed: () => commands.leave(context),
          ),
          IconButton(
            key: const ValueKey('poker-home'),
            tooltip: 'Home',
            visualDensity: compact,
            color: Royal.gold,
            icon: const Icon(Icons.home),
            onPressed: () => commands.leave(context, home: true),
          ),
          Expanded(child: text),
          IconButton(
            key: const ValueKey('poker-rules-button'),
            tooltip: 'Rules',
            visualDensity: compact,
            color: Royal.gold,
            icon: const Icon(Icons.menu_book),
            onPressed: () => context.push(PokerRoutes.rules),
          ),
        ],
      ),
    );
  }
}

/// My plate and my two hole cards (large).
class _MyRow extends StatelessWidget {
  const _MyRow({required this.model, required this.cardWidth});

  final PokerTableModel model;
  final double cardWidth;

  @override
  Widget build(BuildContext context) {
    final me = model.mySeat;
    final result = model.currentResult;
    final cards = result != null
        ? model.resultHoleCards
        : model.view!.myHoleCards;
    final info = me >= 0 ? PokerSeatInfo.of(model, me) : null;
    return Row(
      children: [
        Expanded(
          child: info == null
              ? const SizedBox.shrink()
              : LayoutBuilder(
                  builder: (context, c) => Align(
                    alignment: Alignment.centerLeft,
                    child: PokerPlateBox(
                      key: ValueKey('poker-plate-$me'),
                      info: info,
                      width: math.min(c.maxWidth, 180),
                    ),
                  ),
                ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          key: const ValueKey('poker-hole-cards'),
          width: cardWidth * 2 + 6,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: PokerCardFace(
                    key: ValueKey('hole-${cards[i].code}'),
                    card: cards[i],
                    width: cardWidth,
                    highlighted: info?.onTurn ?? false,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// What goes under my cards: the error, the hand result, the match end,
/// the bust panel, the watching bar, or the action bar.
class _Slot extends StatelessWidget {
  const _Slot({
    required this.model,
    required this.commands,
    required this.twoRows,
  });

  final PokerTableModel model;
  final PokerCommands commands;
  final bool twoRows;

  @override
  Widget build(BuildContext context) {
    final m = model;
    final Widget child;
    if (m.error != null) {
      child = PokerErrorPanel(message: m.error!, onRetry: commands.retry);
    } else if (m.currentResult != null) {
      child = PokerResultPanel(model: m, commands: commands);
    } else if (m.matchOver) {
      child = PokerMatchEndPanel(model: m, commands: commands);
    } else if (m.showBust) {
      child = PokerBustPanel(model: m, commands: commands);
    } else if (m.watching && m.iAmOut) {
      child = PokerWatchingBar(model: m, commands: commands);
    } else {
      child = PokerActionBar(model: m, commands: commands, twoRows: twoRows);
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 150),
      alignment: Alignment.bottomCenter,
      child: child,
    );
  }
}

/// No match to draw: a spinner while loading, otherwise the error (if any)
/// and a way back.
class _NoTable extends StatelessWidget {
  const _NoTable({required this.model, required this.commands});

  final PokerTableModel model;
  final PokerCommands commands;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (model.loading)
            const CircularProgressIndicator(color: Royal.gold)
          else ...[
            Text(
              model.error ?? 'No poker match in progress.',
              key: const ValueKey('poker-no-table'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Royal.cream, fontSize: 16),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('poker-leave-home'),
              onPressed: () => commands.leave(context),
              child: const Text('Back to poker'),
            ),
          ],
        ],
      ),
    ),
  );
}

/// Runs the offline bots only while `/poker/table` is the current location
/// and the app is in the foreground (wrap the offline table route in it).
class PokerBotsGate extends ConsumerStatefulWidget {
  const PokerBotsGate({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<PokerBotsGate> createState() => _PokerBotsGateState();
}

class _PokerBotsGateState extends ConsumerState<PokerBotsGate> {
  late final PokerController _ctrl = ref.read(pokerProvider.notifier);
  late final AppLifecycleListener _lifecycle;
  GoRouter? _router;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (s) {
        _foreground =
            s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
        _sync();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    if (!identical(router, _router)) {
      _router?.routerDelegate.removeListener(_sync);
      _router = router;
      _router?.routerDelegate.addListener(_sync);
    }
    // Also runs when the route above changes (ModalRoute.of depends on it).
    ModalRoute.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  void _sync() {
    if (!mounted) return;
    final path = _router?.routerDelegate.currentConfiguration.uri.path;
    // A route pushed over the table (e.g. Rules) also stops the bots.
    final current = ModalRoute.of(context)?.isCurrent ?? true;
    _ctrl.setPaused(!(_foreground && current && path == PokerRoutes.table));
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_sync);
    _lifecycle.dispose();
    _ctrl.setPaused(true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// `/poker/table/<difficulty>/<seats>`: asks before replacing a saved match,
/// starts the new one, then replaces itself with `/poker/table`.
class PokerNewTableScreen extends ConsumerStatefulWidget {
  const PokerNewTableScreen({super.key, required this.args});
  final PokerTableArgs args;

  @override
  ConsumerState<PokerNewTableScreen> createState() =>
      _PokerNewTableScreenState();
}

class _PokerNewTableScreenState extends ConsumerState<PokerNewTableScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    final ctrl = ref.read(pokerProvider.notifier);
    await ctrl.ready;
    if (!mounted) return;
    if (ref.read(pokerProvider).resumable) {
      final choice = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          key: const ValueKey('poker-new-match-dialog'),
          title: const Text('Start a new match?'),
          content: const Text('Your poker match in progress will be lost.'),
          actions: [
            TextButton(
              key: const ValueKey('poker-keep-match'),
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Keep playing'),
            ),
            FilledButton(
              key: const ValueKey('poker-confirm-new-match'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('New match'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice != true) {
        context.go(PokerRoutes.table);
        return;
      }
    }
    await ctrl.newMatch(widget.args.difficulty, seats: widget.args.seats);
    if (mounted) context.go(PokerRoutes.table);
  }

  @override
  // Static (no spinner): the confirmation dialog may sit on top of it.
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: Text(
        'Dealing…',
        style: TextStyle(color: Royal.textSoft, fontSize: 16),
      ),
    ),
  );
}

/// "Continue poker" for a saved match, or null. Shown on the game picker
/// and at the top of the poker hub.
Widget? pokerContinueButton(BuildContext context, WidgetRef ref) {
  final session = ref.watch(pokerProvider);
  if (!session.resumable) return null;
  return FilledButton.icon(
    key: const ValueKey('continue-poker'),
    icon: const Icon(Icons.play_arrow),
    label: const Text('Continue poker'),
    onPressed: session.busy ? null : () => context.go(PokerRoutes.table),
  );
}
