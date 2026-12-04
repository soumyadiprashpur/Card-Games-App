import 'package:cardgame_server/src/net/rate_limit.dart';
import 'package:cardgame_server/testing.dart';
import 'package:test/test.dart';

void main() {
  test('TokenBucket: burst, then refill rate, retryAfter', () {
    final clock = FakeClock();
    final b = TokenBucket(capacity: 3, perSecond: 2, clock: clock);
    expect([b.take(), b.take(), b.take()], [null, null, null]);
    final wait = b.take();
    expect(wait, 500);
    clock.advance(const Duration(milliseconds: 499));
    expect(b.take(), isNotNull);
    clock.advance(const Duration(milliseconds: 1));
    expect(b.take(), isNull);
    clock.advance(const Duration(seconds: 10));
    expect(b.isFull, isTrue);
  });

  test('KeyedLimiter: per key, N per window', () {
    final clock = FakeClock();
    final l =
        KeyedLimiter(limit: 5, window: const Duration(hours: 1), clock: clock);
    for (var i = 0; i < 5; i++) {
      expect(l.hit('a'), isNull);
    }
    final w = l.hit('a');
    expect(w, closeTo(12 * 60 * 1000, 1));
    expect(l.hit('b'), isNull);
    clock.advance(const Duration(minutes: 12));
    expect(l.hit('a'), isNull);
    expect(l.hit('a'), isNotNull);
  });

  test('WindowCounter counts inside a sliding window', () {
    final clock = FakeClock();
    final c = WindowCounter(window: const Duration(minutes: 1), clock: clock);
    expect(c.add(), 1);
    clock.advance(const Duration(seconds: 30));
    expect(c.add(), 2);
    clock.advance(const Duration(seconds: 31));
    expect(c.add(), 2);
  });

  test('JoinLockout: after N failures, doubling up to the max; success resets',
      () {
    final clock = FakeClock();
    final j = JoinLockout(
        threshold: 5,
        base: const Duration(seconds: 60),
        maxLockout: const Duration(minutes: 3),
        clock: clock);
    void fail5() {
      for (var i = 0; i < 5; i++) {
        expect(j.retryAfter('k'), isNull);
        j.failure('k');
      }
    }

    fail5();
    expect(j.retryAfter('k'), 60000);
    clock.advance(const Duration(seconds: 60));
    expect(j.retryAfter('k'), isNull);
    fail5();
    expect(j.retryAfter('k'), 120000);
    clock.advance(const Duration(seconds: 120));
    fail5();
    expect(j.retryAfter('k'), 180000); // capped
    clock.advance(const Duration(seconds: 180));
    fail5();
    expect(j.retryAfter('k'), 180000);
    expect(j.retryAfter('other'), isNull);
    j.success('k');
    expect(j.retryAfter('k'), isNull);
    // After a success the lockout starts again at the base.
    fail5();
    expect(j.retryAfter('k'), 60000);
  });

  test('defaults match server.md §8.2', () {
    const l = NetLimits();
    expect(l.messagesPerSecond, 10);
    expect(l.messageBurst, 30);
    expect(l.actionsPerSecond, 4);
    expect(l.actionBurst, 8);
    expect(l.breachesBeforeClose, 3);
    expect(l.joinsPerUidPerMinute, 10);
    expect(l.joinsPerIpPerMinute, 30);
    expect(l.failedJoinsBeforeLockout, 5);
    expect(l.lockoutBase, const Duration(seconds: 60));
    expect(l.lockoutMax, const Duration(hours: 1));
    expect(l.newSocketsPerIpPerMinute, 20);
    expect(l.maxConnections, 1000);
    expect(l.maxSocketsPerUid, 3);
  });
}
