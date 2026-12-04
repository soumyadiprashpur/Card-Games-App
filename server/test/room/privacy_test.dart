import 'dart:convert';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

/// PRIVACY SCAN (server.md §8.1, §9.2): every message to every human in many
/// simulated matches goes through the [PrivacyAuditor]. It fails if a seat
/// receives another seat's hand cards, the deck, the hidden trump
/// choice/suit before the reveal (non-bidders), or the hidden 7th card.
void main() {
  test(
      'no leaks across 24 simulated matches (1–4 humans, rematches, '
      'duplicate sends, leaves, reconnects)', () async {
    var states = 0, messages = 0, seventh = 0, hiddenTrump = 0;
    for (var seed = 1; seed <= 24; seed++) {
      final humans = 1 + seed % 4;
      final h = Harness(seed: seed);
      final cs = <SimClient>[
        for (var i = 0; i < humans; i++)
          await h.client('uid$seed-$i', name: 'Player$i', resend: 0.1)
      ];
      final code = await createRoom(cs[0],
          d: seed.isEven ? BotDifficulty.hard : BotDifficulty.easy);
      for (final c in cs.skip(1)) {
        await c.send(JoinRoom(code: code));
        await c.send(const Ready(ready: true));
      }
      await cs[0].send(const Start());
      final actor = h.registry.actors.single;
      MatchState st() => actor.room.match!.state;

      // Mid-match: someone reconnects on a fresh connection (resync).
      await h.run(() => st().stateVersion >= 30);
      final again = SimClient(
          uid: cs.last.uid,
          name: 'Again',
          registry: h.registry,
          clock: h.clock,
          rng: Random(seed));
      h.attachAuditor(again.outbox, again.uid);
      await again.hello(roomId: actor.roomId);
      final players = [...cs.take(cs.length - 1), again];

      // Some matches: a human leaves mid-match (seat goes to the bot).
      var active = players;
      if (humans >= 2 && seed % 3 == 0) {
        await h.run(() => st().stateVersion >= 60, only: players);
        await players[1].send(const Leave());
        active = [
          for (final p in players)
            if (p != players[1]) p
        ];
      }
      await h.run(() => st().phase == Phase.matchEnd, only: active);

      // Rematch on even seeds (post-match lobby → second match).
      if (seed.isEven) {
        for (final c in active.skip(1)) {
          if (actor.room.seatOf(c.uid) != null) {
            await c.send(const Ready(ready: true));
          }
        }
        final host = active.firstWhere((c) => c.uid == actor.room.hostUid);
        await host.send(const Start());
        expect(actor.room.matchNo, 2);
        await h.run(() => st().phase == Phase.matchEnd, only: active);
      }

      expect(h.auditor.violations, isEmpty, reason: 'seed $seed');
      states += h.auditor.statesChecked;
      messages += h.auditor.messagesChecked;
      seventh += h.auditor.hiddenSeventhChecks;
      hiddenTrump += h.auditor.hiddenTrumpChecks;
    }
    // ignore: avoid_print
    print('privacy scan: $messages messages, $states states, '
        '$hiddenTrump hidden-trump, $seventh hidden-7th checks');
    // The scan really covered the sensitive situations.
    expect(states, greaterThan(5000));
    expect(messages, greaterThan(states));
    expect(hiddenTrump, greaterThan(500));
    expect(seventh, greaterThan(20));
  });

  group('the auditor catches leaks (negative controls)', () {
    // A state in play with a hidden 7th card for bidder != 0.
    MatchState seventhCardState() {
      for (var seed = 1;; seed++) {
        var s = Engine.newMatch(matchSeed: seed, firstDealer: 0);
        while (s.phase != Phase.matchEnd && s.handNumber == 1) {
          final legal = Engine.legalActions(s, s.turn!);
          final Move m;
          if (s.phase == Phase.auction) {
            m = s.highBid == null ? const BidMove(16) : const PassMove();
          } else if (s.phase == Phase.trumpSelect) {
            m = const ChooseTrumpMove(TrumpChoice.seventhCard);
          } else {
            m = legal.firstWhere(
                (x) => x is NoDoubleMove || x is NoRedoubleMove,
                orElse: () => legal.first);
          }
          s = (Engine.apply(
                  s,
                  GameAction(
                      seat: s.turn!,
                      move: m,
                      actionId: 'x-${s.stateVersion}',
                      expectedVersion: s.stateVersion)) as Accepted)
              .state;
          if (s.phase == Phase.play && s.faceDown != null && s.bidder != 0) {
            return s;
          }
        }
      }
    }

    late Harness h;
    late RoomActor actor;
    late MatchState s;
    setUp(() async {
      h = Harness();
      s = seventhCardState();
      // A room whose match is at a hidden-7th position; alice sits at 0.
      actor = RoomActor(
        room: Room(
          roomId: 'r_aaaaaaaaaaaaaaaaaaaa',
          code: '123456',
          status: RoomStatus.playing,
          hostUid: 'alice',
          seats: const [
            Seat(
                kind: SeatKind.human,
                uid: 'alice',
                name: 'Alice',
                playerId: 'p1'),
            Seat(
                kind: SeatKind.bot,
                name: 'Bot',
                playerId: 'p2',
                control: SeatControl.bot),
            Seat(kind: SeatKind.human, uid: 'bob', name: 'Bob', playerId: 'p3'),
            Seat(
                kind: SeatKind.bot,
                name: 'Bot',
                playerId: 'p4',
                control: SeatControl.bot),
          ],
          botDifficulty: BotDifficulty.easy,
          match:
              ActiveMatch(state: s, matchNo: 1, startedAtMs: 0, firstDealer: 0),
          matchNo: 1,
          createdAtMs: 0,
          updatedAtMs: 0,
        ),
        revision: 1,
        store: h.store,
        bots: h.bots,
        clock: h.clock,
        config: h.config,
        ids: IdGenerator(Random(1)),
      );
    });

    StateMsg stateMsg(SeatView view, {List<PublicEvent> events = const []}) =>
        StateMsg(
            roomId: actor.roomId,
            stateVersion: s.stateVersion,
            view: view,
            legal: const [],
            serverNow: 0,
            canSkip: false,
            seats: const [],
            events: events);

    void audit(ServerMsg m) {
      final wire =
          (jsonDecode(jsonEncode(m.toJson())) as Map).cast<String, Object?>();
      h.auditor.check(actor, 'alice', m, wire);
    }

    test('baseline: the real view passes', () {
      audit(stateMsg(Engine.viewFor(s, 0)));
      expect(h.auditor.violations, isEmpty);
      expect(h.auditor.hiddenSeventhChecks, 1);
      expect(h.auditor.hiddenTrumpChecks, 1);
    });

    test('another seat\'s view is caught', () {
      audit(stateMsg(Engine.viewFor(s, s.bidder!)));
      expect(h.auditor.violations, isNotEmpty);
    });

    test('a hidden card smuggled into an event is caught', () {
      audit(stateMsg(Engine.viewFor(s, 0), events: [
        PublicEvent(s.stateVersion, EventKind.cardPlayed,
            {'seat': s.bidder, 'card': s.faceDown!.code, 'fromFaceDown': false})
      ]));
      expect(h.auditor.violations.join(), contains('7th'));
    });

    test('a trump choice in an event is caught', () {
      audit(stateMsg(Engine.viewFor(s, 0), events: [
        PublicEvent(s.stateVersion, EventKind.trumpChosen,
            {'seat': s.bidder, 'choice': s.trumpChoice!.name})
      ]));
      expect(h.auditor.violations, isNotEmpty);
    });

    test('another hand\'s card in a non-state message is caught', () {
      final other = s.hands[1].first.code;
      audit(ErrorMsg(code: ErrorCode.internal, message: other));
      expect(h.auditor.violations, isNotEmpty);
    });

    test('forbidden keys and foreign uids are caught', () {
      h.auditor.checkDetached(
          'alice', ErrorMsg(code: ErrorCode.internal, message: 'x'), {
        't': 'error',
        'hands': [],
      });
      h.auditor.check(actor, 'someone-else',
          const Welcome(uid: 'alice', name: 'A', serverNow: 0), {
        't': 'welcome',
        'uid': 'alice',
      });
      expect(h.auditor.violations.length, 2);
    });
  });
}
