import 'dart:async';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

import '../net/support.dart';

/// Fast pacing for a real-time poker match over sockets.
const ServerConfig pokerNetConfig = ServerConfig(
  botDelay: Duration(milliseconds: 2),
  botJitter: Duration.zero,
  trickHold: Duration(milliseconds: 1),
  revealPause: Duration(milliseconds: 1),
  handPause: Duration(milliseconds: 50),
  pokerHandPause: Duration(milliseconds: 40),
);

/// A socket poker player: random legal moves on its turn (seeded), acks
/// every hand result, and can reconnect with `hello{roomId}`.
class PokerWsPlayer {
  PokerWsPlayer(this.uid, this.rng, this.uri);
  final String uid;
  final Random rng;
  final Uri uri;
  late WsClient client;
  PokerStateMsg? state;
  RoomMsg? room;
  String? roomId;
  int _lastActed = -1;
  int _n = 0;
  final Set<String> acked = {};
  final Set<String> sent = {};
  int accepted = 0, rejected = 0;

  Future<void> connect() async {
    client = await WsClient.connect(uri);
    client.onMessage = _on;
    client.send(Hello(
        rid: 'h',
        protocol: 1,
        token: 'dev:$uid',
        appVersion: '1.0.0',
        name: 'P-$uid',
        roomId: roomId,
        games: const ['29', 'poker']));
    await client.next<Welcome>();
  }

  void _on(ServerMsg m) {
    switch (m) {
      case RoomMsg():
        room = m;
        roomId = m.info.roomId;
      case ActionResult():
        m.accepted ? accepted++ : rejected++;
      case PokerStateMsg():
        if (state != null && m.stateVersion < state!.stateVersion) {
          _lastActed = -1; // a new match
        }
        state = m;
        final results = m.view.recentHandResults;
        if (m.pauseUntil != null && results.isNotEmpty) {
          final key = '${room?.info.matchNo}:${results.last.handNumber}';
          if (acked.add(key)) {
            client.send(HandAck(handNumber: results.last.handNumber));
          }
        }
        if (!m.legal.isEmpty && m.stateVersion > _lastActed) {
          _lastActed = m.stateVersion;
          final l = m.legal;
          final roll = rng.nextInt(100);
          final r = l.raise;
          final PokerMove move = r != null && roll < 15
              ? r.moveTo(r.min + rng.nextInt(r.max - r.min + 1))
              : l.canAllIn && roll < 20
                  ? const AllInMove()
                  : l.canCheck
                      ? const CheckMove()
                      : l.canCall && roll < 75
                          ? const CallMove()
                          : const FoldMove();
          final id = '$uid-move-${(_n++).toString().padLeft(5, '0')}';
          sent.add(id);
          client.send(PokerActionMsg(
              actionId: id, expectedVersion: m.stateVersion, move: move));
        }
      default:
        break;
    }
  }
}

Future<void> until(bool Function() f,
    {Duration timeout = const Duration(seconds: 90)}) async {
  final end = DateTime.now().add(timeout);
  while (!f()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('until');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  test('4 socket clients play a full poker match (6 seats, 2 bots)',
      () async {
    final ts = await TestServer.start(
      config: pokerNetConfig,
      limits: fastClientLimits,
      bots: InlineBotRunner(botFor: fastTestBot, pokerBotFor: fastTestPokerBot),
      seed: 77,
    );
    addTearDown(ts.stop);
    final rng = Random(5);
    final ps = [
      for (var i = 0; i < 4; i++)
        PokerWsPlayer('pk$i', Random(rng.nextInt(1 << 30)), ts.wsUri)
    ];
    for (final p in ps) {
      await p.connect();
    }
    final host = ps.first;
    host.client.send(const CreateRoom(
        rid: 'c',
        botDifficulty: BotDifficulty.hard,
        game: GameKind.poker,
        seats: 6));
    await until(() => host.room != null);
    expect(host.room!.info.game, 'poker');
    expect(host.room!.info.seatCount, 6);
    final code = host.room!.info.code;
    for (final p in ps.skip(1)) {
      p.client.send(JoinRoom(code: code));
      await until(() => p.room != null);
      p.client.send(const Ready(ready: true));
    }
    await until(() =>
        host.room!.info.seats.where((s) => s.kind == 'human' && s.ready).length ==
        4);
    host.client.send(const Start(rid: 'go'));
    await until(() => host.room!.info.status == 'playing');

    // Mid-match, one player drops and comes back within the grace.
    await until(() => (ps[2].state?.view.handNumber ?? 0) >= 3 ||
        ps[2].room!.info.status == 'lobby');
    final roomId = ps[2].roomId!;
    await ps[2].client.close();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await ps[2].connect();
    await until(() => ps[2].state != null && ps[2].roomId == roomId);

    bool over(PokerWsPlayer p) =>
        p.room?.info.status == 'lobby' &&
        (p.room?.info.matchNo ?? 0) >= 1 &&
        p.state?.view.phase == PokerPhase.matchEnd;
    await until(() => ps.every(over));

    final winner = host.state!.view.winner!;
    expect(host.room!.info.seats[winner].wins, 1);
    for (final p in ps) {
      expect(p.client.badFrames, isEmpty);
      expect(p.state!.view.winner, winner);
    }
    final log = await ts.app.store.loadActions(roomId);
    final ids = [
      for (final a in log)
        if (a.source == 'human') a.actionId
    ];
    expect(ids.toSet().length, ids.length, reason: 'applied twice');
    expect({for (final p in ps) ...p.sent}.containsAll(ids), isTrue);
    expect([for (final a in log) a.stateVersion],
        [for (var v = 1; v <= log.length; v++) v]);
    expect(ts.auditor.violations, isEmpty);
    expect(ts.auditor.pokerStatesChecked, greaterThan(50));
    expect(ts.auditor.hiddenHoleCardChecks, greaterThan(50));
    for (final p in ps) {
      await p.client.close();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
