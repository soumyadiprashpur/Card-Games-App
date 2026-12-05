/// Home (`/`): the game picker. Two big tiles open the game hubs (`/29` and
/// `/poker`). Anything to go back to (an online 29 room still in play, a
/// saved offline 29 match, a saved poker match) sits above the tiles.
library;

import 'package:engine_29/engine_29.dart' show Suit;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../game/game_controller.dart';
import 'friends/friends_providers.dart';
import 'hub/poker_hook.dart';
import 'suit_text.dart';
import 'theme.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(gameProvider);
    final rejoin = ref.watch(rejoinCodeProvider);
    final pokerResume = pokerResumeBanner(context, ref);
    final theme = Theme.of(context);
    final height = MediaQuery.sizeOf(context).height;
    // A short (landscape) screen puts the title and the resume buttons
    // beside the tiles.
    final short = height < 500;
    final compact = !short && height < 700;

    final title = <Widget>[
      Text(
        'Card Games',
        textAlign: TextAlign.center,
        style: Royal.title(short ? 34 : (compact ? 40 : 48)),
      ),
      const SizedBox(height: 2),
      const Divider(
        color: Royal.trim,
        indent: 60,
        endIndent: 60,
        thickness: 1.5,
      ),
      Text(
        'Pick a game',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(color: Royal.textSoft),
      ),
    ];
    final gap = SizedBox(height: short || compact ? 8 : 12);
    // An online room still in play comes first: its turn timers keep
    // running (a bot takes the seat) while the player is away.
    final resume = <Widget>[
      if (rejoin != null) ...[
        FilledButton.icon(
          key: const ValueKey('rejoin-room'),
          icon: const Icon(Icons.replay),
          label: Text('Rejoin room ${formatRoomCode(rejoin)}'),
          onPressed: () =>
              context.go(rejoinLocation(rejoin, ref.read(rejoinGameProvider))),
        ),
        gap,
      ],
      if (session.resumable) ...[
        (rejoin != null ? OutlinedButton.icon : FilledButton.icon)(
          key: const ValueKey('continue-29'),
          icon: const Icon(Icons.play_arrow),
          label: const Text('Continue 29'),
          onPressed: session.busy ? null : () => context.go('/table'),
        ),
        gap,
      ],
      if (pokerResume != null) ...[pokerResume, gap],
    ];
    const tile29 = GameTile(
      key: ValueKey('game-29'),
      title: '29',
      tagline: 'Bid, call trumps and win tricks with your partner.',
      motif: _SuitsMotif(),
      location: '/29',
    );
    const tilePoker = GameTile(
      key: ValueKey('game-poker'),
      title: 'Poker',
      tagline:
          "Texas Hold'em: you and 5 bots, or up to 10 friends. Play chips.",
      motif: _ChipsMotif(),
      location: PokerRoutes.hub,
    );

    if (short) {
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: Center(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ...title,
                              if (resume.isNotEmpty) gap,
                              ...resume,
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 20),
                    const Expanded(
                      flex: 3,
                      child: Row(
                        children: [
                          Expanded(child: Center(child: tile29)),
                          SizedBox(width: 12),
                          Expanded(child: Center(child: tilePoker)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 24,
                vertical: compact ? 12 : 24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...title,
                  SizedBox(height: compact ? 12 : 24),
                  ...resume,
                  const Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Flexible(child: tile29),
                        SizedBox(height: 16),
                        Flexible(child: tilePoker),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A big gold-trimmed tile that opens a game hub at [location]. Its content
/// keeps its natural size and scales down to fit a small space.
class GameTile extends StatelessWidget {
  const GameTile({
    super.key,
    required this.title,
    required this.tagline,
    required this.motif,
    required this.location,
  });

  final String title;
  final String tagline;
  final Widget motif;
  final String location;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '$title. $tagline',
    excludeSemantics: true,
    child: Material(
      color: Royal.velvetDark,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Royal.gold, width: 2),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go(location),
        child: LayoutBuilder(
          builder: (context, c) {
            final width = c.maxWidth.isFinite ? c.maxWidth : 320.0;
            return FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: width,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FittedBox(fit: BoxFit.scaleDown, child: motif),
                      const SizedBox(height: 8),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: Royal.title(44),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tagline,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 15,
                          color: Royal.textSoft,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Play',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Royal.gold,
                            ),
                          ),
                          Icon(Icons.chevron_right, color: Royal.gold),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// The four suits on ivory chips.
class _SuitsMotif extends StatelessWidget {
  const _SuitsMotif();

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final suit in Suit.values)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: SuitChip(suit: suit, size: 26),
        ),
    ],
  );
}

/// A small fan of poker chips.
class _ChipsMotif extends StatelessWidget {
  const _ChipsMotif();

  static const _colors = [Royal.cardRed, Royal.cardBlack, Royal.gold];

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final color in _colors)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: _PokerChip(color: color),
        ),
    ],
  );
}

class _PokerChip extends StatelessWidget {
  const _PokerChip({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 34,
    height: 34,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color,
      border: Border.all(color: Royal.ivory, width: 3),
    ),
    alignment: Alignment.center,
    child: Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: color == Royal.gold ? Royal.velvetDark : Royal.ivory,
          width: 2,
        ),
      ),
    ),
  );
}
