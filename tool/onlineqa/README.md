# Online QA kit

Tools for end-to-end online tests: the app on the emulator plays against
headless "friends" on a local server.

| File | What |
|---|---|
| `friend.dart` | Headless **29** friend (options in its header). |
| `poker_friend.dart` | Headless **poker** friend (options in its header). |
| `s.ps1` | Emulator session helpers: `OQ-Begin` / `OQ-End` back up and restore app files and device settings; `WaitTurn`, `PlayCard` (29). |

Self-test of the poker friend (a server on port 0, three friend processes,
a match plus a rematch, a socket drop, idle timeouts + reclaim, setSeats, and
a check that the privacy checker flags planted leaks):

```bash
export PATH="$PATH:/c/src/flutter/bin"
cd server && dart test test/integration/poker_friend_kit_test.dart   # ~20 s
# KIT_VERBOSE=1 prints every friend's log
```

## Run a local server

```powershell
cd server
$env:STORE='sqlite'; $env:SQLITE_PATH='build/qa.db'   # or STORE=memory
C:\src\flutter\bin\dart run bin/server.dart          # ws://0.0.0.0:8080/ws
```

The emulator reaches it at `ws://10.0.2.2:8080/ws`. Optional timer
overrides for faster sessions: `TURN_TIMEOUT_MS`, `DISCONNECT_GRACE_MS`,
`BOT_DELAY_MS`, `POKER_HAND_PAUSE_MS`, `HAND_PAUSE_MS`.

All friend commands below run from the **repo root** with the server's
package config:

```powershell
$F = 'C:\src\flutter\bin\dart', '--packages=server/.dart_tool/package_config.json'
```

## 29 (unchanged)

```powershell
& $F tool/onlineqa/friend.dart --uid f1 --name Asha --code 123456
& $F tool/onlineqa/friend.dart --uid f2 --name Ravi --code 123456 --bid
```

## Poker

The friend sends `hello.games: ["29","poker"]`, plays with an
`EasyPokerBot` / `HardPokerBot` (or `random` / `calling`) from its own
`pokerState` view, acks every hand result, reconnects with `hello{roomId}`
after any drop (server restarts included), logs what it sees (its hole cards,
others' actions, the board, hand results with shown cards, seat control
changes), and checks every frame for hidden information (exit code 2 and a
`PRIVACY VIOLATION` line if any).

**App user hosts, 1–3 friends join** (read the room code in the app's lobby):

```powershell
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456
& $F tool/onlineqa/poker_friend.dart --uid p2 --name Ravi --code 123456 --brain hard
& $F tool/onlineqa/poker_friend.dart --uid p3 --name Mina --code 123456 --idle-hands 3-4
```

**A friend hosts, the app joins** (the code is in the friend's first `room`
line; it starts once 2 humans sit and the app taps Ready; empty seats get
Hard bots):

```powershell
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --create --seats 6 --bots hard --min-humans 2
```

**Two matches with a rematch vote** (each friend votes ready after the first
match; the host starts again once everyone has voted):

```powershell
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --matches 2
```

**Misbehaviour:**

```powershell
# Drop the socket at hands 3 and 8, come back after 5 s (seat kept)
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --drop-at-hand 3,8 --drop-for 5
# Away longer than the 60 s grace: a bot takes the seat, it returns at the next hand
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --drop-at-hand 2 --drop-for 75
# Never act: every turn times out (check/fold), after two the seat goes away + bot
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --idle
# Idle in hands 3-5 only, then reclaimSeat (add --no-reclaim to stay away)
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --idle-hands 3-5
# "App killed": exit at hand 4 with no close frame; rerun with the same uid to rejoin
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --crash-at-hand 4
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha
# Leave mid-match / leave instead of voting for a rematch
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --leave-at-hand 5
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --matches 2 --rematch leave
# Stay in the post-match lobby without voting (blocks the rematch)
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --matches 2 --rematch no
# Never send handAck (the result pause runs its full length)
& $F tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code 123456 --no-ack
```

Host-only options with `--create`: `--seats N` (2–10), `--resize N`
(sends `setSeats` once in the lobby), `--bots easy|hard` (`setBots`),
`--min-humans N`, `--start-after S`, `--bot-for-absent`, `--no-start`.

Notes:
- Keep `--delay` at its default (800 ms) or at least ~300 ms against a real
  server: the per-player action rate limit is 4/s (burst 8). A
  `rate_limited` error makes the friend retry its move after 1 s.
- `--uid` must differ per friend and from the app's uid; reusing a uid
  resumes that player's seat.
- Exit codes: 0 done, 1 gave up / could not join, 2 privacy violation,
  3 `--crash-at-hand`.
