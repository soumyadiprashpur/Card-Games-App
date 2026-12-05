// Round-trips the poker additions of protocol v1 (game type, seat count,
// setSeats, pokerAction, pokerState, hello.games) between the app's client
// models and the server package's own codecs, so drift fails here.
import 'dart:convert';

import 'package:cardgame_server/cardgame_server.dart' as srv;
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_engine/poker_engine.dart';
import 'package:twentynine/src/online/protocol.dart';

Object? wire(Map<String, Object?> j) => jsonDecode(jsonEncode(j));

/// Real poker states: start, mid-hand (board out), right after a hand
/// (results), and the match end.
List<PokerState> samplePokerStates() {
  var s = PokerEngine.newMatch(
    matchSeed: 99,
    config: const PokerConfig(seats: 4),
  );
  final out = <PokerState>[s];
  var sawBoard = false, sawResult = false;
  const bots = [EasyPokerBot(), EasyPokerBot(), EasyPokerBot(), EasyPokerBot()];
  for (var i = 0; i < 20000 && s.phase != PokerPhase.matchEnd; i++) {
    final a = pokerBotAction(s, bots[s.turn!]);
    s = (PokerEngine.apply(s, a) as PokerAccepted).state;
    if (!sawBoard && s.board.length >= 3) {
      sawBoard = true;
      out.add(s);
    }
    if (!sawResult &&
        s.recentHandResults.isNotEmpty &&
        s.recentHandResults.last.shown.isNotEmpty) {
      sawResult = true;
      out.add(s);
    }
  }
  out.add(s);
  return out;
}

void main() {
  group('client → server (poker)', () {
    final samples = <ClientMessage>[
      const HelloMsg(
        token: 'dev:abc',
        appVersion: '1.0.0+1',
        name: 'Rahul',
        games: supportedGames,
      ),
      const CreateRoomMsg(
        rid: 'c1',
        botDifficulty: BotDifficulty.hard,
        game: OnlineGame.poker,
      ),
      const CreateRoomMsg(
        botDifficulty: BotDifficulty.easy,
        game: OnlineGame.poker,
        seats: maxPokerSeats,
        seat: 9,
      ),
      const CreateRoomMsg(
        botDifficulty: BotDifficulty.easy,
        game: OnlineGame.poker,
        seats: minPokerSeats,
      ),
      const SetSeatsMsg(rid: 's', seats: 7),
      const SitMsg(seat: 9),
      const SwapMsg(a: 4, b: 8),
      const JoinRoomMsg(code: '482913', seat: 6),
      for (final m in const <PokerMove>[
        FoldMove(),
        CheckMove(),
        CallMove(),
        BetMove(40),
        RaiseMove(120),
        AllInMove(),
      ])
        PokerActionMsg(
          actionId: 'poker-move-0001',
          expectedVersion: 12,
          move: m,
        ),
    ];

    for (final m in samples) {
      test('${m.t} ${m.toJson().keys.join(',')} parses on the server', () {
        final j = wire(m.toJson()) as Map<String, Object?>;
        final parsed = srv.ClientMsg.fromJson(j, maxSeat: srv.maxSeatIndex);
        expect(parsed.t, m.t);
        expect(wire(parsed.toJson()), j);
        final back = ClientMessage.fromJson(
          wire(parsed.toJson()) as Map<String, Object?>,
        );
        expect(wire(back.toJson()), j);
        final r = m.withRid('x9');
        expect(
          (wire(r.toJson()) as Map)..remove('rid'),
          (Map.of(j))..remove('rid'),
        );
      });
    }

    test('a 29 createRoom has no game field (old servers accept it)', () {
      expect(const CreateRoomMsg(botDifficulty: BotDifficulty.easy).toJson(), {
        't': 'createRoom',
        'botDifficulty': 'easy',
      });
      final parsed = srv.ClientMsg.fromJson(
        const CreateRoomMsg(botDifficulty: BotDifficulty.easy).toJson(),
      );
      expect((parsed as srv.CreateRoom).game, srv.GameKind.twentyNine);
    });

    test('seat count limits match the server', () {
      expect(minPokerSeats, PokerConfig.minSeats);
      expect(maxPokerSeats, PokerConfig.maxSeats);
      expect(defaultPokerSeats, srv.defaultPokerSeats);
      expect(
        OnlineGame.values.map((g) => g.wire),
        srv.GameKind.values.map((g) => g.wire),
      );
    });
  });

  group('server → client (poker)', () {
    final states = samplePokerStates();
    final samples = <srv.ServerMsg>[
      srv.RoomMsg(
        re: 'c1',
        info: srv.RoomInfo(
          roomId: 'r_abcdefghijklmnopqrst',
          code: '482913',
          status: 'lobby',
          hostPlayerId: 'p1',
          botDifficulty: 'hard',
          youPlayerId: 'p1',
          youSeat: 9,
          game: 'poker',
          seatCount: 10,
          seats: [
            for (var i = 0; i < 10; i++)
              srv.SeatInfoView(
                seat: i,
                kind: i == 9 ? 'human' : (i < 3 ? 'bot' : 'empty'),
                playerId: i == 9 ? 'p1' : (i < 3 ? 'p${i + 2}' : null),
                name: i == 9 ? 'Rahul' : (i < 3 ? 'Bot' : null),
                ready: i < 3 || i == 9,
                connected: i < 3 || i == 9,
                control: i < 3 ? 'bot' : 'human',
                away: false,
                leftMatch: false,
                wins: i == 9 ? 2 : (i < 3 ? 1 : null),
              ),
          ],
          teamWins: const [0, 0],
          matchNo: 3,
          expiresAt: 1733343200123,
          idleClosesAt: 1733300900123,
        ),
      ),
      for (final (i, s) in states.indexed)
        for (final seat in [0, 2])
          srv.PokerStateMsg(
            re: i == 0 && seat == 0 ? 'go' : null,
            roomId: 'r_abcdefghijklmnopqrst',
            stateVersion: s.stateVersion,
            view: PokerEngine.viewFor(s, seat),
            legal: s.turn == seat
                ? PokerEngine.legalActions(s, seat)
                : PokerLegalActions.none,
            turnSeat: s.turn,
            turnDeadline: i.isEven ? 1733300030000 : null,
            turnLimitMs: i.isEven ? 30000 : null,
            pauseUntil: i == 2 ? 1733300006000 : null,
            handAck: i == 2
                ? const srv.HandAckStatus(hand: 3, acked: [0], needed: [0, 2])
                : null,
            serverNow: 1733300000123,
            seats: [
              for (var k = 0; k < 4; k++)
                srv.SeatStatus(
                  seat: k,
                  control: k == 1 ? 'bot' : 'human',
                  connected: k != 3,
                  away: false,
                ),
            ],
          ),
    ];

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

    test('client models expose the poker fields', () {
      T parse<T extends ServerMessage>(srv.ServerMsg m) =>
          ServerMessage.fromJson(wire(m.toJson()) as Map<String, Object?>) as T;
      final room = parse<RoomMsg>(samples.first).room;
      expect(room.game, OnlineGame.poker);
      expect(room.isPoker, isTrue);
      expect(room.seatCount, 10);
      expect(room.seats, hasLength(10));
      expect(room.youSeat, 9);
      expect(room.seats[9].wins, 2);
      expect(room.seats[5].wins, isNull);
      final withResult = parse<PokerStateMsg>(samples[5]);
      expect(withResult.view.seat, 0);
      expect(withResult.view.recentHandResults, isNotEmpty);
      expect(withResult.pauseUntil, 1733300006000);
      expect(withResult.handAck!.needed, [0, 2]);
      final start = parse<PokerStateMsg>(samples[1]);
      expect(start.view.myHoleCards, hasLength(2));
      expect(start.seats[1].botControlled, isTrue);
      expect(start.legal.isEmpty, start.turnSeat != 0);
    });

    test('a 29 room message from an older server reads as 29 / 4 seats', () {
      final room = RoomSnapshot.fromJson({
        'roomId': 'r_x',
        'code': '000001',
        'status': 'lobby',
        'hostPlayerId': null,
        'botDifficulty': 'easy',
        'you': {'playerId': null, 'seat': null},
        'seats': const [],
        'teamWins': const [0, 0],
        'matchNo': 0,
      });
      expect(room.game, OnlineGame.twentyNine);
      expect(room.seatCount, 4);
    });
  });
}
