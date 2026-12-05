import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../table/table_source.dart';
import 'six_score.dart';
import 'suit_text.dart';
import 'table_ctx.dart';
import 'table_text.dart';
import 'theme.dart';

/// A result card on the velvet: [body] scrolls if it is too tall, while
/// [actions] (Continue, Play again, Home) stay pinned at the bottom, always
/// fully visible. On a short screen several actions sit side by side.
class ResultOverlay extends StatefulWidget {
  const ResultOverlay({super.key, required this.body, required this.actions});
  final Widget body;
  final List<Widget> actions;

  @override
  State<ResultOverlay> createState() => _ResultOverlayState();
}

class _ResultOverlayState extends State<ResultOverlay> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final short = MediaQuery.sizeOf(context).height < 420;
    final actions = widget.actions;
    return Container(
      color: Royal.velvet,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: ConstrainedBox(
        // Wider on a short (landscape) screen, so the text wraps less.
        constraints: BoxConstraints(maxWidth: short ? 520 : 400),
        child: Material(
          color: Royal.velvetDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Royal.trim, width: 2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: EdgeInsets.fromLTRB(16, short ? 12 : 16, 16, 8),
                    child: DefaultTextStyle(
                      style: const TextStyle(
                        color: Royal.textSoft,
                        fontSize: 15,
                      ),
                      child: widget.body,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, short ? 10 : 16),
                child: short && actions.length > 1
                    ? Row(
                        children: [
                          for (final (i, a) in actions.indexed) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Expanded(child: a),
                          ],
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: actions,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The result of the hand that just ended (from [TableModel.view]'s
/// `lastHandResult`), with Continue.
class HandResultPanel extends ConsumerWidget {
  const HandResultPanel({super.key, required this.model});
  final TableModel model;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = model.busy;
    final view = model.view!;
    final r = view.lastHandResult!;
    final h = view.seat;
    final labels = model.labels;
    final my = Seats.team(h);
    final lines = <String>[];
    String title;
    if (r.thrownIn) {
      title = 'Everyone passed';
      lines.add('The cards will be dealt again by the next dealer.');
    } else {
      final bidTeam = Seats.team(r.bidder!);
      final made = r.scoreChange! > 0;
      title = made == (bidTeam == my)
          ? 'Your team wins the hand'
          : 'Opponents win the hand';
      lines.add(
        '${labels.name(r.bidder!)} bid ${r.bid}'
        '${r.multiplier! > 1 ? ' ×${r.multiplier}' : ''}',
      );
      lines.add(
        'Points: your team ${r.cardPoints![my]} · '
        'opponents ${r.cardPoints![1 - my]}',
      );
      if (r.pairClaimedBy != null) {
        lines.add(
          'Pair shown by ${seatRef(r.pairClaimedBy!, h, labels: labels)} '
          '→ target ${r.target}',
        );
      }
      lines.add(
        '${teamName(bidTeam, h)} ${made ? 'made' : 'missed'} ${r.target}: '
        '${r.scoreChange! > 0 ? '+${r.scoreChange}' : '−${-r.scoreChange!}'}',
      );
    }
    // Online, a bot may be playing my seat: Continue only acknowledges the
    // result, so it stays available (and says why the table is busy).
    final botForMe = model.online?.seat(h).botControlled ?? false;
    // The final hand: Continue only moves on to the match result (online it
    // is not sent anywhere), so it works even while reconnecting.
    final last = view.phase == Phase.matchEnd;
    final canContinue = !busy || botForMe || (last && model.online != null);
    final link = model.online?.connection;
    final linkDown =
        link == ConnectionStatus.reconnecting ||
        link == ConnectionStatus.offline;
    // Online: "Ready 2/4" (who pressed Continue); once I did, the panel
    // stays until the others are ready or the pause ends.
    final ready = model.online?.handReady;
    final waiting = ready?.mine ?? false;
    final continueLabel = waiting
        ? 'Waiting for others (${ready!.fraction})…'
        : ready != null && ready.total > 1
        ? 'Continue · Ready ${ready.fraction}'
        : 'Continue';
    return ResultOverlay(
      actions: [
        FilledButton(
          key: const ValueKey('hand-continue'),
          onPressed: canContinue && !waiting
              ? () => ref.read(matchCommandsProvider).acknowledgeHand()
              : null,
          // Online counts make the label longer: scale it down on a narrow
          // screen rather than cut it.
          child: ready == null
              ? const Text('Continue')
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(continueLabel, maxLines: 1),
                ),
        ),
      ],
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            last ? 'Hand ${r.handNumber} · final hand' : 'Hand ${r.handNumber}',
            key: const ValueKey('hand-result-number'),
            style: const TextStyle(color: Royal.textMuted, fontSize: 12),
          ),
          Text(title, style: Royal.title(22)),
          const SizedBox(height: 10),
          if (!r.thrownIn)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SuitText(
                trumpResultText(
                  r,
                  h,
                  revealForced: model.handResultRevealForced,
                  labels: labels,
                ),
                style: const TextStyle(
                  color: Royal.gold,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          for (final l in lines)
            Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(l)),
          if (botForMe && !last)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                "A bot is playing for you. Continue to watch, or tap I'm back "
                'above to take over.',
                key: ValueKey('hand-result-bot-note'),
                style: TextStyle(color: Royal.textMuted, fontSize: 13),
              ),
            )
          else if (busy && linkDown && !last)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                "Continue comes back once you're reconnected.",
                key: ValueKey('hand-result-busy-note'),
                style: TextStyle(color: Royal.textMuted, fontSize: 13),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: SixScore(
                  score: r.scores[my],
                  label: 'Your team',
                  width: 24,
                ),
              ),
              Flexible(
                child: SixScore(
                  score: r.scores[1 - my],
                  label: 'Opponents',
                  alignEnd: true,
                  width: 24,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The final result of the match, with Play again and Home (online, with
/// real names: who won, then Rematch and Leave).
class MatchResultPanel extends ConsumerWidget {
  const MatchResultPanel({super.key, required this.model});
  final TableModel model;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final busy = model.busy;
    final view = model.view!;
    final my = Seats.team(view.seat);
    final won = view.winnerTeam == my;
    final labels = model.labels;
    final online = labels.hasNames;
    final winners = view.winnerTeam == null
        ? null
        : [
            for (var seat = 0; seat < 4; seat++)
              if (Seats.team(seat) == view.winnerTeam) labels.name(seat),
          ];
    final commands = ref.watch(matchCommandsProvider);
    final lobby = switch (commands) {
      final MatchResultExits c when c.canReturnToLobby => c,
      _ => null,
    };
    // Online: "Rematch 2/3" once someone voted; disabled after my vote.
    final votes = model.online?.rematch;
    final voted = votes?.mine ?? false;
    final playLabel = !online
        ? 'Play again'
        : votes != null && votes.done > 0 && votes.total > 1
        ? 'Rematch ${votes.fraction}'
        : 'Rematch';
    return ResultOverlay(
      actions: [
        FilledButton(
          key: const ValueKey('play-again'),
          onPressed: busy || voted
              ? null
              : () => ref.read(matchCommandsProvider).playAgain(),
          child: votes == null
              ? Text(playLabel)
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(playLabel, maxLines: 1),
                ),
        ),
        if (lobby != null)
          OutlinedButton(
            key: const ValueKey('back-to-lobby'),
            onPressed: () => lobby.backToLobby(context),
            child: const Text(
              'Back to lobby',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        TextButton(
          onPressed: () => ref.read(matchCommandsProvider).leave(context),
          child: Text(online ? 'Leave' : 'Home'),
        ),
      ],
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            won ? Icons.emoji_events : Icons.sentiment_dissatisfied,
            size: MediaQuery.sizeOf(context).height < 420 ? 40 : 56,
            color: won ? Royal.gold : Royal.textMuted,
          ),
          Text(
            won ? 'You won the match!' : 'You lost the match',
            textAlign: TextAlign.center,
            style: Royal.title(24),
          ),
          if (online && winners != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${winners.join(' & ')} win the match',
                key: const ValueKey('match-winners'),
                textAlign: TextAlign.center,
              ),
            ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: SixScore(score: view.scores[my], label: 'Your team'),
              ),
              Flexible(
                child: SixScore(
                  score: view.scores[1 - my],
                  label: 'Opponents',
                  alignEnd: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
