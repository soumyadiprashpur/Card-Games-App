import 'dart:convert';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

ClientMsg parse(Map<String, Object?> j) => decodeClientFrame(jsonEncode(j));

void expectBad(Object? Function() f) => expect(
    f,
    throwsA(isA<ProtocolException>()
        .having((e) => e.code, 'code', ErrorCode.badRequest)));

void main() {
  group('client messages parse and round-trip', () {
    final samples = <ClientMsg>[
      const Hello(
          rid: '1',
          protocol: 1,
          token: 'dev:abc',
          appVersion: '1.4.0+12',
          name: 'Rahul',
          roomId: 'r_abcdefghijklmnopqrst',
          lastVersion: 4),
      const CreateRoom(botDifficulty: BotDifficulty.hard, seat: 2),
      const JoinRoom(code: '004213'),
      const Sit(seat: 3),
      const Swap(a: 0, b: 1),
      const Kick(playerId: 'p3'),
      const SetBots(botDifficulty: BotDifficulty.easy),
      const Ready(ready: true),
      const Start(),
      const Start(botForAbsent: true),
      ActionMsg(
          actionId: '5f0c1a2b-aaaa',
          expectedVersion: 41,
          move: PlayCardMove(Card.parse('JH'))),
      const ActionMsg(
          actionId: '12345678',
          expectedVersion: 0,
          move: ChooseTrumpMove(TrumpChoice.seventhCard)),
      const HandAck(handNumber: 3),
      const ReclaimSeat(),
      const SkipVote(accept: true),
      const Leave(rid: 'x'),
      const Ping(ts: 99),
    ];
    for (final m in samples) {
      test(m.t, () {
        final back = parse(m.toJson());
        expect(back.runtimeType, m.runtimeType);
        expect(back.toJson(), m.toJson());
      });
    }
  });

  group('strict validation → bad_request', () {
    test('not an object / no type / unknown type', () {
      expectBad(() => decodeClientFrame('[1,2]'));
      expectBad(() => decodeClientFrame('{"x":1}'));
      expectBad(() => parse({'t': 'teleport'}));
      expectBad(() => decodeClientFrame('{not json'));
    });
    test('frame size and depth limits', () {
      final big = jsonEncode({'t': 'ping', 'ts': 1, 'pad': 'x' * 9000});
      expectBad(() => decodeClientFrame(big));
      Object deep = 1;
      for (var i = 0; i < 9; i++) {
        deep = [deep];
      }
      expectBad(() =>
          decodeClientFrame(jsonEncode({'t': 'ping', 'ts': 1, 'd': deep})));
    });
    test('rid length', () {
      expectBad(() => parse({'t': 'ping', 'ts': 1, 'rid': 'x' * 37}));
      expectBad(() => parse({'t': 'ping', 'ts': 1, 'rid': 5}));
    });
    test('seats must be 0..3 integers', () {
      expectBad(() => parse({'t': 'sit', 'seat': 4}));
      expectBad(() => parse({'t': 'sit', 'seat': -1}));
      expectBad(() => parse({'t': 'sit', 'seat': 1.0}));
      expectBad(() => parse({'t': 'sit', 'seat': '1'}));
      expectBad(() => parse({'t': 'swap', 'a': 0}));
      expectBad(
          () => parse({'t': 'createRoom', 'botDifficulty': 'easy', 'seat': 9}));
    });
    test('room code is exactly 6 digits', () {
      for (final c in ['12345', '1234567', '12a456', ' 123456', 123456]) {
        expectBad(() => parse({'t': 'joinRoom', 'code': c}));
      }
    });
    test('difficulty, ready, playerId, handNumber, roomId', () {
      expectBad(() => parse({'t': 'createRoom', 'botDifficulty': 'medium'}));
      expectBad(() => parse({'t': 'ready', 'ready': 'yes'}));
      expectBad(() => parse({'t': 'kick', 'playerId': 'uid-123'}));
      expectBad(() => parse({'t': 'handAck', 'handNumber': 0}));
      expectBad(() => parse({
            't': 'hello',
            'protocol': 1,
            'token': 't',
            'appVersion': '1',
            'name': 'x',
            'roomId': 'r_SHORT'
          }));
    });
    test('action: actionId, version range, move', () {
      Map<String, Object?> a(Object? id, Object? v, Object? move) =>
          {'t': 'action', 'actionId': id, 'expectedVersion': v, 'move': move};
      const ok = {'type': 'pass'};
      expect(parse(a('abcdefgh', 0, ok)), isA<ActionMsg>());
      expectBad(() => parse(a('short', 0, ok)));
      expectBad(() => parse(a('has space 1', 0, ok)));
      expectBad(() => parse(a('x' * 65, 0, ok)));
      expectBad(() => parse(a('abcdefgh', -1, ok)));
      expectBad(() => parse(a('abcdefgh', 1000001, ok)));
      expectBad(() => parse(a('abcdefgh', '3', ok)));
      expectBad(() => parse(a('abcdefgh', 0, 'pass')));
      expectBad(() => parse(a('abcdefgh', 0, {'type': 'cheat'})));
      expectBad(() => parse(a('abcdefgh', 0, {'type': 'bid', 'value': '20'})));
      expectBad(() => parse(a('abcdefgh', 0, {'type': 'bid'})));
      expectBad(
          () => parse(a('abcdefgh', 0, {'type': 'playCard', 'card': 'ZZ'})));
      expectBad(() => parse(a('abcdefgh', 0, {'type': 'playCard', 'card': 7})));
      expectBad(() =>
          parse(a('abcdefgh', 0, {'type': 'chooseTrump', 'choice': 'all'})));
    });
    test('an action carries no seat: an extra "seat" field is ignored', () {
      final m = parse({
        't': 'action',
        'actionId': 'abcdefgh',
        'expectedVersion': 0,
        'move': {'type': 'pass'},
        'seat': 3,
      }) as ActionMsg;
      expect(m.toJson().containsKey('seat'), isFalse);
    });
    test('rid of a broken frame is still echoed', () {
      expect(ridOf('{"t":"sit","seat":9,"rid":"77"}'), '77');
      expect(ridOf('garbage'), isNull);
    });
  });

  group('names and versions', () {
    test('sanitizeName', () {
      expect(sanitizeName('  Rahul  '), 'Rahul');
      expect(
          sanitizeName(
              'A${String.fromCharCode(0x202E)}b${String.fromCharCode(0)}c'),
          'Abc');
      expect(sanitizeName('রাহুল'), 'রাহুল');
      expect(sanitizeName('a     b'), 'a b');
      expect(sanitizeName('x'), isNull);
      expect(sanitizeName('x' * 17), isNull);
      expect(sanitizeName('<script>'), 'script');
    });
    test('fallback name is stable', () {
      expect(
          ClientSession.fallbackName('abc'), ClientSession.fallbackName('abc'));
      expect(ClientSession.fallbackName('abc'),
          matches(RegExp(r'^Player \d{4}$')));
    });
    test('compareAppVersions', () {
      expect(compareAppVersions('1.4.0+12', '1.4.0'), 0);
      expect(compareAppVersions('1.10.0', '1.9.9'), greaterThan(0));
      expect(compareAppVersions('0.9', '1.0.0'), lessThan(0));
    });
  });

  test('server messages round-trip through JSON', () {
    final s = Engine.newMatch(matchSeed: 5, firstDealer: 1);
    final msgs = <ServerMsg>[
      const Welcome(
          re: 'h', uid: 'me', name: 'Me', serverNow: 5, roomId: 'r_x'),
      const RoomMsg(
          info: RoomInfo(
              roomId: 'r_x',
              code: '123456',
              status: 'lobby',
              hostPlayerId: 'p1',
              botDifficulty: 'hard',
              youPlayerId: 'p1',
              youSeat: 0,
              seats: [
                SeatInfoView(
                    seat: 0,
                    kind: 'human',
                    playerId: 'p1',
                    name: 'A',
                    ready: true,
                    connected: true,
                    control: 'human',
                    away: false,
                    leftMatch: false)
              ],
              teamWins: [1, 0],
              matchNo: 1)),
      StateMsg(
        roomId: 'r_x',
        stateVersion: 0,
        view: Engine.viewFor(s, 2),
        legal: Engine.legalActions(s, s.turn!),
        turnSeat: s.turn,
        serverNow: 9,
        canSkip: false,
        seats: const [
          SeatStatus(seat: 0, control: 'human', connected: true, away: false)
        ],
        events: const [
          PublicEvent(
              1, 'cardPlayed', {'seat': 0, 'card': 'JH', 'fromFaceDown': false})
        ],
      ),
      const ActionResult(
          re: '7',
          actionId: 'abcdefgh',
          accepted: false,
          code: ErrorCode.staleVersion,
          stateVersion: 3),
      ErrorMsg(code: ErrorCode.alreadyInRoom, message: 'm', roomId: 'r_y'),
      const Pong(ts: 1, serverNow: 2),
      RoomMsg(
          info: RoomInfo(
              roomId: 'r_x',
              code: '123456',
              status: 'lobby',
              hostPlayerId: 'p2',
              botDifficulty: 'easy',
              youPlayerId: null,
              youSeat: null,
              seats: const [],
              teamWins: const [0, 1],
              matchNo: 1,
              expiresAt: 43200000,
              idleClosesAt: 900000)),
      StateMsg(
        roomId: 'r_x',
        stateVersion: 7,
        view: Engine.viewFor(s, 1),
        legal: const [],
        turnSeat: 1,
        turnDeadline: 30009,
        pauseUntil: 8009,
        serverNow: 9,
        canSkip: true,
        skip: const {
          'votes': [1],
          'needed': [1, 3]
        },
        turnLimitMs: 30000,
        handAck: const HandAckStatus(hand: 2, acked: [1], needed: [1, 3]),
        seats: const [],
        events: const [],
      ),
      const HostChanged(
          playerId: 'p2',
          name: 'Priya',
          previousPlayerId: 'p1',
          previousName: 'Rahul',
          reason: 'left'),
      const Kicked(),
      const Left(),
      const RoomClosed(reason: 'idle'),
      const ServerRestarting(retryAfterMs: 1000),
    ];
    for (final m in msgs) {
      final wire =
          (jsonDecode(encodeServerMsg(m)) as Map).cast<String, Object?>();
      final back = ServerMsg.fromJson(wire)!;
      expect(back.toJson(), jsonDecode(encodeServerMsg(m)), reason: m.t);
    }
    expect(ServerMsg.fromJson({'t': 'futureThing'}), isNull);
    expect(ErrorCode.storageUnavailable.retryable, isTrue);
    expect(ErrorCode.values.map((e) => e.wire).toSet().length,
        ErrorCode.values.length);
  });
}
