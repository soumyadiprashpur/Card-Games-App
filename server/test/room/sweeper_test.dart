// S3: the periodic room sweep (server.md §3.2 "Close", §3.6). Uses the
// default (no-timer) RoomPolicy so the sweep alone closes rooms, plus one
// run with TimerPolicy to check they coexist.
import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/src/room/sweeper.dart';
import 'package:cardgame_server/src/room/timer_policy.dart';
import 'package:cardgame_server/testing.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

Future<void> sweepFor(Harness h, Sweeper sw, Duration total) async {
  final end = h.clock.nowMs() + total.inMilliseconds;
  while (h.clock.nowMs() < end) {
    h.clock.advance(h.config.sweepInterval);
    await sw.lastSweep;
    await h.idle();
  }
}

void main() {
  test('room older than 12 h closes as expired (host still connected)',
      () async {
    final h = Harness(seed: 51);
    final c = await h.client('u0');
    await createRoom(c);
    final a = h.registry.actors.single;
    final sw = Sweeper(registry: h.registry)..start();
    await sweepFor(h, sw, const Duration(hours: 11, minutes: 59));
    expect(h.registry.actors, hasLength(1));
    await sweepFor(h, sw, const Duration(minutes: 1));
    expect(h.registry.actors, isEmpty);
    expect(lastOf<RoomClosed>(c).reason, 'expired');
    expect((await h.store.loadRoom(a.roomId))!.status, 'closed');
    sw.stop();
    h.expectNoLeaks();
  });

  test('no connected human for 15 min → idle; a reconnect resets it',
      () async {
    final h = Harness(seed: 52);
    final c = await h.client('u0');
    await createRoom(c);
    final a = h.registry.actors.single;
    final sw = Sweeper(registry: h.registry);
    await c.session.connectionClosed();
    expect((await sw.sweep()).closed, 0); // first sighting
    h.clock.advance(const Duration(minutes: 10));
    expect((await sw.sweep()).closed, 0);
    // Back, then gone again: the count restarts.
    final c2 = SimClient(
        uid: 'u0',
        name: 'Again',
        registry: h.registry,
        clock: h.clock,
        rng: h.rng);
    h.attachAuditor(c2.outbox, 'u0');
    await c2.hello(roomId: a.roomId);
    expect((await sw.sweep()).closed, 0);
    await c2.session.connectionClosed();
    expect((await sw.sweep()).closed, 0);
    h.clock.advance(const Duration(minutes: 14, seconds: 59));
    expect((await sw.sweep()).closed, 0);
    h.clock.advance(const Duration(seconds: 1));
    final r = await sw.sweep();
    expect(r.idle, 1);
    await h.idle();
    expect(h.registry.actors, isEmpty);
    expect((await h.store.loadRoom(a.roomId))!.snapshot['closeReason'],
        'idle');
    h.expectNoLeaks();
  });

  test('post-match lobby idle 15 min → idle; closed rooms are purged '
      'after retention', () async {
    final h = Harness(seed: 53);
    final c = await h.client('u0');
    await createRoom(c);
    await c.send(const Start());
    final a = h.registry.actors.single;
    await h.run(() => a.room.status == RoomStatus.lobby);
    final sw = Sweeper(registry: h.registry);
    h.clock.advance(const Duration(minutes: 14));
    expect((await sw.sweep()).closed, 0);
    h.clock.advance(const Duration(minutes: 1));
    expect((await sw.sweep()).postMatchIdle, 1);
    await h.idle();
    expect(lastOf<RoomClosed>(c).reason, 'idle');
    expect(await h.store.loadRoom(a.roomId), isNotNull);

    h.clock.advance(h.config.closedRetention - const Duration(seconds: 1));
    expect((await sw.sweep()).purged, 0);
    h.clock.advance(const Duration(seconds: 1));
    expect((await sw.sweep()).purged, 1);
    expect(await h.store.loadRoom(a.roomId), isNull);
    expect(await h.store.loadActions(a.roomId), isEmpty);
    h.expectNoLeaks();
  });

  test('with TimerPolicy: the policy closes idle rooms first, the sweep '
      'only caps age; stop() leaves no timer', () async {
    final h = Harness(seed: 54, policyFactory: TimerPolicy.new);
    final c = await h.client('u0');
    await createRoom(c);
    final other = await h.client('u9');
    await createRoom(other);
    final sw = Sweeper(registry: h.registry)..start();
    await other.session.connectionClosed();
    await sweepFor(h, sw, const Duration(minutes: 15));
    expect(h.registry.actors, hasLength(1), reason: 'u9 room closed idle');
    await sweepFor(h, sw, const Duration(hours: 12));
    expect(h.registry.actors, isEmpty);
    expect(lastOf<RoomClosed>(c).reason, 'expired');
    sw.stop();
    expect(sw.isRunning, isFalse);
    expect(h.clock.pendingTimers, 0);
    h.expectNoLeaks();
  });
}
