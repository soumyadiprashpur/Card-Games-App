import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart' show PokerBot;
import 'package:test/test.dart';

/// Everything a room test needs, wired with fake time, a seeded RNG, the
/// in-memory store, fast bots, and the privacy auditor on every outbox.
class Harness {
  Harness({
    this.seed = 1,
    this.config = ServerConfig.test,
    InMemoryRoomStore? store,
    Bot Function(BotDifficulty)? botFor,
    PokerBot Function(BotDifficulty)? pokerBotFor,
    this.audit = true,
    FakeClock? clock,
    RoomPolicy Function()? policyFactory,
  })  : clock = clock ?? FakeClock(),
        store = store ?? InMemoryRoomStore(),
        rng = Random(seed) {
    bots = InlineBotRunner(
        botFor: botFor ?? fastTestBot,
        pokerBotFor: pokerBotFor ?? fastTestPokerBot);
    registry = RoomRegistry(
      store: this.store,
      bots: bots,
      clock: this.clock,
      config: config,
      ids: IdGenerator(Random(seed * 7919 + 1)),
      policyFactory: policyFactory,
    );
  }

  final int seed;
  final ServerConfig config;
  final FakeClock clock;
  final InMemoryRoomStore store;
  final Random rng;
  final bool audit;
  late final InlineBotRunner bots;
  late final RoomRegistry registry;
  final PrivacyAuditor auditor = PrivacyAuditor();
  final List<SimClient> clients = [];

  /// A connected (hello'd) simulated player.
  Future<SimClient> client(String uid,
      {String? name, double resend = 0, bool playMoves = true}) async {
    final c = SimClient(
      uid: uid,
      name: name ?? 'Name $uid',
      registry: registry,
      clock: clock,
      rng: Random(rng.nextInt(1 << 30)),
      resendProbability: resend,
      playMoves: playMoves,
    );
    if (audit) attachAuditor(c.outbox, uid);
    clients.add(c);
    await c.hello();
    return c;
  }

  void attachAuditor(RecordingOutbox out, String uid) {
    out.onSend = (msg, wire) {
      RoomActor? actor;
      for (final a in registry.actors) {
        if (a.room.seatOf(uid) != null) actor = a;
      }
      if (actor == null) {
        auditor.checkDetached(uid, msg, wire);
      } else {
        auditor.check(actor, uid, msg, wire);
      }
    };
  }

  RoomActor actorOf(SimClient c) =>
      registry.actors.firstWhere((a) => a.room.seatOf(c.uid) != null);

  Future<void> idle() async {
    for (final a in registry.actors.toList()) {
      await a.whenIdle();
    }
  }

  Future<int> run(bool Function() done, {List<SimClient>? only}) => drive(
        clock: clock,
        actors: () => registry.actors,
        clients: only ?? clients,
        done: done,
      );

  void expectNoLeaks() {
    expect(auditor.violations, isEmpty);
  }
}

/// Creates a room hosted by [host] and returns its code.
Future<String> createRoom(SimClient host,
    {BotDifficulty d = BotDifficulty.easy, int? seat}) async {
  await host.send(CreateRoom(rid: 'c', botDifficulty: d, seat: seat));
  final room = host.outbox.last<RoomMsg>();
  expect(room, isNotNull, reason: 'createRoom should answer with room');
  return room!.info.code;
}

T lastOf<T extends ServerMsg>(SimClient c) => c.outbox.last<T>()!;

ErrorMsg lastError(SimClient c) => c.outbox.last<ErrorMsg>()!;
