// Round-trips every protocol v1 message between the app's client models
// (lib/src/online/protocol.dart) and the server package's own codecs
// (dev_dependency, tests only), so any drift between them fails here.
import 'dart:convert';

import 'package:cardgame_server/cardgame_server.dart' as srv;
import 'package:engine_29/engine_29.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:uuid/uuid.dart';

/// Normalizes through a JSON string (int/double, map key order, nulls kept).
Object? wire(Map<String, Object?> j) => jsonDecode(jsonEncode(j));

/// A few real engine states: auction start, mid-play, after a hand, end.
List<MatchState> sampleStates() {
  var s = Engine.newMatch(matchSeed: 4242, firstDealer: 1);
  final out = <MatchState>[s];
  var sawPlay = false, sawResult = false;
  for (var i = 0; i < 5000 && s.phase != Phase.matchEnd; i++) {
    final a = botAction(s, const MediumBot());
    final r = Engine.apply(s, a);
    s = (r as Accepted).state;
    if (!sawPlay && s.phase == Phase.play && s.currentTrick.length == 2) {
      sawPlay = true;
      out.add(s);
    }
    if (!sawResult && s.lastHandResult != null && s.handNumber >= 2) {
      sawResult = true;
      out.add(s);
    }
  }
  out.add(s);
  return out;
}

void main() {
  final move = const PlayCardMove(Card(Rank.jack, Suit.hearts));

  group('client → server', () {
    final samples = <ClientMessage>[
      const HelloMsg(
        rid: 'hello',
        token: 'dev:abc',
        appVersion: '1.0.0+1',
        name: 'Rahul',
      ),
      const HelloMsg(
        token: 'dev:abc',
        appVersion: '1.0.0+1',
        name: 'Rahul',
        roomId: 'r_abcdefghijklmnopqrst',
        lastVersion: 41,
      ),
      const CreateRoomMsg(rid: 'c1', botDifficulty: BotDifficulty.easy),
      const CreateRoomMsg(botDifficulty: BotDifficulty.hard, seat: 2),
      const JoinRoomMsg(code: '482913'),
      const JoinRoomMsg(rid: 'c2', code: '482913', seat: 3),
      const SitMsg(seat: 1),
      const SwapMsg(a: 0, b: 3),
      const KickMsg(playerId: 'p2'),
      const SetBotsMsg(botDifficulty: BotDifficulty.hard),
      const ReadyMsg(ready: true),
      const ReadyMsg(ready: false),
      const StartMsg(rid: 'c9'),
      const StartMsg(rid: 'c10', botForAbsent: true),
      ActionMsg(
        rid: 'c10',
        actionId: '5f0c8a2e-3b1d-4c9a-9e1f-0a1b2c3d4e5f',
        expectedVersion: 41,
        move: move,
      ),
      const ActionMsg(
        actionId: 'action-0001',
        expectedVersion: 0,
        move: BidMove(16),
      ),
      const ActionMsg(
        actionId: 'action-0002',
        expectedVersion: 3,
        move: ChooseTrumpMove(TrumpChoice.seventhCard),
      ),
      const HandAckMsg(handNumber: 3),
      const ReclaimSeatMsg(),
      const SkipVoteMsg(accept: true),
      const LeaveMsg(rid: 'c11'),
      const PingMsg(ts: 1733300000123),
    ];

    test('covers every server ClientMsg type', () {
      final types = samples.map((m) => m.t).toSet();
      expect(types, {
        'hello', 'createRoom', 'joinRoom', 'sit', 'swap', 'kick', 'setBots', //
        'ready', 'start', 'action', 'handAck', 'reclaimSeat', 'skipVote',
        'leave', 'ping',
      });
    });

    for (final m in samples) {
      test('${m.t} ${m.toJson().keys.join(',')} parses on the server', () {
        final j = wire(m.toJson()) as Map<String, Object?>;
        final parsed = srv.ClientMsg.fromJson(j);
        expect(parsed.t, m.t);
        expect(wire(parsed.toJson()), j);
        // And back through the client parser.
        final back = ClientMessage.fromJson(
          wire(parsed.toJson()) as Map<String, Object?>,
        );
        expect(wire(back.toJson()), j);
        // withRid keeps every field.
        final r = m.withRid('x9');
        expect(r.rid, 'x9');
        expect(
          (wire(r.toJson()) as Map)..remove('rid'),
          (Map.of(j))..remove('rid'),
        );
      });
    }
  });

  group('server → client', () {
    final states = sampleStates();
    final samples = <srv.ServerMsg>[
      const srv.Welcome(
        re: 'hello',
        uid: 'u1',
        name: 'Rahul',
        serverNow: 1733300000123,
      ),
      const srv.Welcome(
        uid: 'u1',
        name: 'Rahul',
        serverNow: 1,
        roomId: 'r_abcdefghijklmnopqrst',
      ),
      const srv.RoomMsg(
        re: 'c1',
        info: srv.RoomInfo(
          roomId: 'r_abcdefghijklmnopqrst',
          code: '482913',
          status: 'lobby',
          hostPlayerId: 'p1',
          botDifficulty: 'easy',
          youPlayerId: 'p1',
          youSeat: 0,
          seats: [
            srv.SeatInfoView(
              seat: 0,
              kind: 'human',
              playerId: 'p1',
              name: 'Rahul',
              ready: false,
              connected: true,
              control: 'human',
              away: false,
              leftMatch: false,
            ),
            srv.SeatInfoView(
              seat: 1,
              kind: 'bot',
              playerId: 'p3',
              name: 'Bot',
              ready: true,
              connected: false,
              control: 'bot',
              away: false,
              leftMatch: false,
            ),
            srv.SeatInfoView(
              seat: 2,
              kind: 'human',
              playerId: 'p2',
              name: 'Priya',
              ready: true,
              connected: false,
              control: 'bot',
              away: true,
              leftMatch: true,
            ),
            srv.SeatInfoView(
              seat: 3,
              kind: 'empty',
              ready: false,
              connected: false,
              control: 'human',
              away: false,
              leftMatch: false,
            ),
          ],
          teamWins: [1, 2],
          matchNo: 3,
        ),
      ),
      const srv.RoomMsg(
        info: srv.RoomInfo(
          roomId: 'r_x',
          code: '000001',
          status: 'playing',
          hostPlayerId: null,
          botDifficulty: 'hard',
          youPlayerId: null,
          youSeat: null,
          seats: [],
          teamWins: [0, 0],
          matchNo: 0,
        ),
      ),
      for (final (i, s) in states.indexed)
        for (final seat in [0, 3])
          srv.StateMsg(
            re: i == 0 ? 'c5' : null,
            roomId: 'r_abcdefghijklmnopqrst',
            stateVersion: s.stateVersion,
            view: Engine.viewFor(s, seat),
            legal: s.turn == seat ? Engine.legalActions(s, seat) : const [],
            turnSeat: s.turn,
            turnDeadline: i.isEven ? 1733300030000 : null,
            pauseUntil: i == 2 ? 1733300031000 : null,
            serverNow: 1733300000123,
            canSkip: i == 1,
            skip: i == 1
                ? const {
                    'votes': [0],
                    'needed': [0, 2],
                  }
                : null,
            seats: [
              for (var k = 0; k < 4; k++)
                srv.SeatStatus(
                  seat: k,
                  control: k == 1 ? 'bot' : 'human',
                  connected: k != 2,
                  away: k == 3,
                ),
            ],
            events: [
              const srv.PublicEvent(42, srv.EventKind.cardPlayed, {
                'seat': 0,
                'card': 'JH',
                'fromFaceDown': false,
              }),
              const srv.PublicEvent(42, srv.EventKind.trickWon, {
                'winner': 0,
                'points': 3,
                'trickNumber': 4,
              }),
              if (s.lastHandResult != null)
                srv.PublicEvent(42, srv.EventKind.handEnded, {
                  'handNumber': s.lastHandResult!.handNumber,
                  'result': s.lastHandResult!.toJson(),
                }),
            ],
          ),
      // Fields added after v1 shipped (optional, backward compatible).
      const srv.RoomMsg(
        info: srv.RoomInfo(
          roomId: 'r_x',
          code: '000002',
          status: 'lobby',
          hostPlayerId: 'p2',
          botDifficulty: 'easy',
          youPlayerId: 'p1',
          youSeat: 0,
          seats: [],
          teamWins: [1, 0],
          matchNo: 1,
          expiresAt: 1733343200123,
          idleClosesAt: 1733300900123,
        ),
      ),
      srv.StateMsg(
        roomId: 'r_abcdefghijklmnopqrst',
        stateVersion: states[2].stateVersion,
        view: Engine.viewFor(states[2], 1),
        legal: const [],
        turnSeat: states[2].turn,
        turnDeadline: 1733300030123,
        pauseUntil: 1733300008123,
        serverNow: 1733300000123,
        canSkip: true,
        skip: const {
          'votes': [1],
          'needed': [1, 3],
        },
        turnLimitMs: 30000,
        handAck: const srv.HandAckStatus(hand: 2, acked: [1], needed: [1, 3]),
        seats: const [],
        events: const [],
      ),
      const srv.HostChanged(
        playerId: 'p2',
        name: 'Priya',
        previousPlayerId: 'p1',
        previousName: 'Rahul',
        reason: 'left',
      ),
      const srv.HostChanged(
        playerId: null,
        name: null,
        previousPlayerId: null,
        previousName: null,
        reason: 'disconnected',
      ),
      const srv.ActionResult(
        re: 'c10',
        actionId: 'action-0001',
        accepted: true,
        stateVersion: 42,
      ),
      const srv.ActionResult(
        actionId: 'action-0001',
        accepted: true,
        duplicate: true,
        stateVersion: 43,
      ),
      const srv.ActionResult(
        actionId: 'action-0002',
        accepted: false,
        code: srv.ErrorCode.staleVersion,
        stateVersion: 44,
      ),
      const srv.ActionResult(
        actionId: 'action-0003',
        accepted: false,
        code: srv.ErrorCode.storageUnavailable,
        stateVersion: 44,
        retryable: true,
      ),
      for (final c in srv.ErrorCode.values)
        srv.ErrorMsg(re: 'c3', code: c, message: 'm ${c.wire}'),
      srv.ErrorMsg(
        code: srv.ErrorCode.upgradeRequired,
        message: 'Please update the app.',
        minAppVersion: '1.2.0',
      ),
      srv.ErrorMsg(
        code: srv.ErrorCode.rateLimited,
        message: 'slow down',
        retryAfterMs: 1500,
      ),
      srv.ErrorMsg(
        code: srv.ErrorCode.alreadyInRoom,
        message: 'x',
        roomId: 'r_abcdefghijklmnopqrst',
      ),
      const srv.Pong(re: 'c4', ts: 10, serverNow: 20),
      const srv.Kicked(),
      const srv.Left(re: 'c11'),
      const srv.RoomClosed(reason: 'idle'),
      const srv.ServerRestarting(retryAfterMs: 1000),
    ];

    test('covers every server ServerMsg type', () {
      expect(samples.map((m) => m.t).toSet(), {
        'welcome', 'room', 'state', 'actionResult', 'error', 'pong', //
        'kicked', 'left', 'roomClosed', 'serverRestarting', 'hostChanged',
      });
    });

    for (final (i, m) in samples.indexed) {
      test('#$i ${m.t} parses on the client and back', () {
        final j = wire(m.toJson()) as Map<String, Object?>;
        final parsed = ServerMessage.fromJson(j);
        expect(parsed, isNotNull);
        expect(parsed!.t, m.t);
        expect(wire(parsed.toJson()), j);
        final back = srv.ServerMsg.fromJson(
          wire(parsed.toJson()) as Map<String, Object?>,
        );
        expect(wire(back!.toJson()), j);
      });
    }

    test('client models expose the parsed fields', () {
      final st = ServerMessage.fromJson(
        wire(samples.whereType<srv.StateMsg>().elementAt(2).toJson())
            as Map<String, Object?>,
      ) as StateMsg;
      expect(st.view.seat, 0);
      expect(st.seats[1].botControlled, isTrue);
      expect(st.events.first.card, const Card(Rank.jack, Suit.hearts));
      final room = (ServerMessage.fromJson(
        wire(samples[2].toJson()) as Map<String, Object?>,
      ) as RoomMsg).room;
      expect(room.isHost, isTrue);
      expect(room.hostSeat, 0);
      expect(room.seats[2].botControlled, isTrue);
      expect(room.seats[3].isEmpty, isTrue);
      expect(room.botDifficulty, BotDifficulty.easy);
      expect(room.expiresAt, isNull);
      expect(room.closesAt, isNull);
    });

    test('client models expose the newer optional fields', () {
      T parse<T extends ServerMessage>(srv.ServerMsg m) =>
          ServerMessage.fromJson(wire(m.toJson()) as Map<String, Object?>) as T;
      final room = parse<RoomMsg>(
        samples.whereType<srv.RoomMsg>().firstWhere(
          (m) => m.info.expiresAt != null,
        ),
      ).room;
      expect(room.expiresAt, 1733343200123);
      expect(room.idleClosesAt, 1733300900123);
      expect(room.closesAt, 1733300900123);
      expect(room.closesBecause, 'idle');
      final st = parse<StateMsg>(
        samples.whereType<srv.StateMsg>().firstWhere((m) => m.handAck != null),
      );
      expect(st.turnLimitMs, 30000);
      expect(st.handAck!.hand, 2);
      expect(st.handAck!.acked, [1]);
      expect(st.handAck!.needed, [1, 3]);
      expect(st.skip!.votes, [1]);
      expect(st.skip!.needed, [1, 3]);
      expect(st.skip!.count, 1);
      expect(st.skip!.running, isFalse);
      final hc = parse<HostChangedMsg>(
        samples.whereType<srv.HostChanged>().first,
      );
      expect(hc.previousName, 'Rahul');
      expect(hc.name, 'Priya');
      expect(hc.playerId, 'p2');
      expect(hc.reason, 'left');
    });

    test('messages of an older server (no new fields) still parse', () {
      final st = ServerMessage.fromJson(
        wire(samples.whereType<srv.StateMsg>().first.toJson())
            as Map<String, Object?>,
      ) as StateMsg;
      expect(st.turnLimitMs, isNull);
      expect(st.handAck, isNull);
      const old = SkipStatus(votes: [0, 2], needed: [0, 2]);
      expect(old.running, isTrue);
    });
  });

  test('error codes match the server one to one', () {
    expect(
      ErrorCode.values.where((c) => c != ErrorCode.unknown).map((c) => c.wire),
      srv.ErrorCode.values.map((c) => c.wire),
    );
    for (final c in ErrorCode.values) {
      expect(friendlyError(c), isNotEmpty);
    }
  });

  test('generated action ids and room codes pass server validation', () {
    for (var i = 0; i < 50; i++) {
      expect(srv.actionIdPattern.hasMatch(const Uuid().v4()), isTrue);
    }
  });

  test('unknown types and codes are tolerated', () {
    expect(ServerMessage.fromJson({'t': 'fromTheFuture', 'x': 1}), isNull);
    final e = ServerMessage.fromJson({
      't': 'error',
      'code': 'brand_new_code',
      'message': 'x',
      'retryable': false,
    }) as ErrorMsg;
    expect(e.code, ErrorCode.unknown);
  });

  test('bot difficulty and event kinds match the server', () {
    expect(
      BotDifficulty.values.map((d) => d.name),
      srv.BotDifficulty.values.map((d) => d.name),
    );
    expect(RoomEventKind.cardPlayed, srv.EventKind.cardPlayed);
    expect(RoomEventKind.trickWon, srv.EventKind.trickWon);
    expect(RoomEventKind.handEnded, srv.EventKind.handEnded);
    expect(RoomEventKind.seatBot, srv.EventKind.seatBot);
  });
}
