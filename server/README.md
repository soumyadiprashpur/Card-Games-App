# cardgame_server

Authoritative game server for online private rooms of 29 (Milestone 5) and
No-Limit Hold'em poker (rooms carry a game type, see "Poker rooms" below).
Design: `docs/friends/server.md`, with `docs/PLAN-friends.md` §0 on top
(one always-on VM, `STORE=memory|sqlite`, no Firestore, no leases).
Game rules come only from `packages/engine_29` and `packages/poker_engine`
(path dependencies); the server never changes them.

Status: **S1–S4 are done and wired**: protocol v1, room actor, WebSocket
transport, turn timers / takeover / reclaim / Skip (`TimerPolicy`), the room
sweep, the SQLite store, and `bin/server.dart` booting all of it
(`STORE=sqlite` reloads open rooms at boot). Deploy files for the Oracle VM
are in `tool/deploy/` (guide: `docs/friends/oracle-setup.md`). Sign-in is
still dev tokens only (`AUTH_MODE=firebase` is not implemented).

## Run the tests

```bash
export PATH="$PATH:/c/src/flutter/bin"   # Git Bash on this PC
cd server
dart pub get
dart analyze
dart test            # 218 tests, ~25 s (room tests on fake time; socket,
                     # restart and bin tests on real sockets)
```

## Architecture

```
 socket (S2) ──frames──► ClientSession ──► RoomRegistry ──► RoomActor (one per room)
                          hello/auth        code→room         FIFO mailbox, single writer
                          ping              uid→room          Engine.apply / viewFor
                                            create/join       commit → RoomStore
                                                              fan-out → Outbox per seat
                                                              bots (BotRunner), Clock, RoomPolicy (S3)
```

- **Single writer.** Every input to a room (client command, bot result,
  timer, connect/disconnect) is a command in the `RoomActor` mailbox,
  processed one at a time and awaited to completion, including the store
  write.
- **Atomic commit.** A change is a new immutable `Room` (state + version +
  dedupe + seats). It is written with `RoomStore.commit` (conditional on the
  room revision, together with the action-log entry) and only then swapped
  in and sent. Nobody sees an unsaved change.
- **Idempotency.** Accepted human `actionId`s are persisted per seat (last
  32); rejected results are cached in memory (LRU 64). A retry returns the
  original outcome with `duplicate:true` plus a fresh `state`, and is never
  re-applied. Bots use `bot-<v>`, timeouts `to-<v>`; a stale version is
  rejected by the engine.
- **Seat from the connection.** No client message names the acting seat.
  The actor maps the authenticated uid to its seat.
- **Privacy.** Clients only ever get `Engine.viewFor(state, mySeat)`, `legal`
  for their own seat (only on their turn and only if human-controlled), and
  whitelisted public events (`room/events.dart`). `ServerMsg` types cannot
  hold a `MatchState`. `PrivacyAuditor` checks every outbound message in the
  tests.
- **Pacing.** A bot moves after `botDelay` (+ jitter, + `trickHold` after a
  trick, + `revealPause` after a reveal). Bots never move while no human is
  connected, or during the hand-end pause (it ends when every connected
  human sends `handAck`, or after `handPause`).

## Module map (`lib/src/`)

| Path | What |
|---|---|
| `config.dart` | `ServerConfig`: every timer and limit (server.md §5.1, §8), `fromEnv`, `ServerConfig.test`. |
| `clock/clock.dart` | `Clock` / `ClockTimer` interfaces, `SystemClock`. |
| `clock/fake_clock.dart` | `FakeClock` (`advance`, `advanceToNextTimer`). |
| `protocol/client_messages.dart` | Sealed `ClientMsg` (+ `BotDifficulty`), strict `fromJson` (§4.2, §8.3). |
| `protocol/server_messages.dart` | Sealed `ServerMsg`: `Welcome`, `RoomMsg`/`RoomInfo`, `StateMsg`, `PokerStateMsg`, `ActionResult`, `ErrorMsg`, `Pong`, `HostChanged`, `Kicked`, `Left`, `RoomClosed`, `ServerRestarting`, `HandAckStatus`; `toJson` and `fromJson`. |
| `protocol/events.dart` | `PublicEvent`, `EventKind`. |
| `protocol/errors.dart` | `ErrorCode` (wire names, retryable), `ProtocolException`. |
| `protocol/validation.dart` | Field checks, `sanitizeName`, `compareAppVersions`, JSON depth. |
| `protocol/codec.dart` | `decodeClientFrame` (size, depth, parse), `encodeServerMsg`, `ridOf`. |
| `auth/authenticator.dart` | `Authenticator` interface, `AuthedUser`, `AuthException`. |
| `auth/dev_authenticator.dart` | `dev:<uid>` tokens; refuses to construct in production env. |
| `bots/bot_runner.dart` | `BotRunner` interface (`decide` for 29, `decidePoker` for poker), `BotJob`, `PokerBotJob`, `InlineBotRunner`, `defaultBotFor` (Easy = MediumBot, Hard = HardBot), `defaultPokerBotFor` (Easy = EasyPokerBot, Hard = HardPokerBot). |
| `net/outbox.dart` | `Outbox`: the only way room code talks to a client. |
| `store/room_store.dart` | `RoomStore` interface + `StoredRoom`, `CommittedAction`, `RoomCommit`, exceptions. |
| `store/memory_store.dart` | `InMemoryRoomStore` (deep copies via JSON; failure injection; counters). |
| `store/sqlite_store.dart` | `SqliteRoomStore`, `openSqliteStore` (S4). |
| `net/server_app.dart` | `bootServer` (what `bin/` runs), `buildServer`, `openStoreFor`, `ServerApp` (start / graceful shutdown). |
| `room/room_model.dart` | Immutable `Room`, `Seat`, `ActiveMatch`, `DedupeEntry` + JSON. |
| `room/room_actor.dart` | `RoomActor`: mailbox, lobby, match, commit, fan-out, bots, hand pause, Skip batching, `stop()`. Implements `RoomControl`. The game-specific parts are overridable hooks (`_withNewMatch`, `_onAction`, `_broadcastState`, `_sendState`, `_atReclaimBoundary`, `_autoMove`, `_scheduleBot`, `_joinOrder`, `_setSeats`, `progress`, …). |
| `room/poker_room_actor.dart` | `PokerRoomActor extends RoomActor` (a `part` of `room_actor.dart`): the poker hooks — `pokerAction` via `PokerEngine.apply`, `pokerState` fan-out, check/fold on timeout, reclaim at the hand boundary, `setSeats`, wins and the post-match lobby. |
| `room/room_policy.dart` | S3 hooks: `RoomPolicy` (no-op default), `RoomControl`, `CommitInfo`, `ActionSource`. |
| `room/timer_policy.dart` | `TimerPolicy`: turn timers, away, disconnect grace / takeover, automatic reclaim, host migration, idle close, Skip. Game-independent (reads `RoomControl.progress`), so it drives poker rooms too. |
| `room/sweeper.dart` | `Sweeper`: periodic close of expired / idle rooms + store purge. |
| `room/registry.dart` | `RoomRegistry`: create (codes, limits), join, load from store, membership index. |
| `room/codes.dart` | `IdGenerator` (codes, roomIds, seeds, dealer, jitter from an injected `Random`), `pickFreeCode`. |
| `room/events.dart` | `publicEvents(prev, action, next)`: the event whitelist. |
| `session/client_session.dart` | `ClientSession`: per-connection protocol state (hello, auth, version gate, routing), `CloseCodes`. |
| `testing/*` (exported by `package:cardgame_server/testing.dart`) | `RecordingOutbox`, `SimClient` + `drive`, `PrivacyAuditor`, `fastTestBot`, `FakeClock`. |

Tests:
- `test/protocol/` (schemas); `test/store/` (store contract on memory and
  SQLite, SQLite faults / races / restart);
- `test/room/lobby_test.dart` (hello, create/join, codes, lobby commands,
  close, reconnect), `match_test.dart` (full matches, dedupe, stale,
  rejects, commit failures, hand pause, races, determinism),
  `events_test.dart` (whitelist + derivability), `privacy_test.dart` (the
  privacy scan + negative controls);
- S3: `test/room/timer_turn_test.dart` (turn timer, deadlines, timeouts,
  away, races), `timer_takeover_test.dart` (grace, takeover, reclaim, reload,
  host migration, idle closes), `timer_skip_test.dart` (Skip votes and
  play-out), `sweeper_test.dart`, `room_control_test.dart`
  (`broadcastState`, `autoMove`, `reclaimAtBoundary`, `stop`);
- `test/net/` (transport: protocol, rate limits; helpers in `support.dart`);
- `test/integration/`: `matches_test.dart` (4 socket clients: matches,
  drops, restart), `bin_smoke_test.dart` (`dart run bin/server.dart` with
  memory and with SQLite across a restart), `restart_timers_test.dart`
  (A→B restart on one SQLite file with TimerPolicy: the stopped server
  never commits again), `e2e_sqlite_test.dart` (the end-to-end scenario
  below); helpers in `fake_time_support.dart` (`FakeTimePump`).
- Shared room-test helpers: `test/support/harness.dart`.

## Decisions taken in S1 (where server.md left room)

- Production uses `Random.secure()` for `IdGenerator`; tests pass a seeded
  `Random`. Codes are unique among open rooms (in-memory index + store check
  + `CodeTakenException` retry).
- Connection status is runtime-only (not persisted); after a reload every
  seat is disconnected until it reconnects.
- `createRoom` while already seated answers `already_in_room` with `roomId`
  (server.md §3.2 said "the existing one is returned"; §4.7 has the error).
- After a match ends the room goes back to `lobby` in the **same** commit as
  the final action; `room.match` keeps the finished state so results can be
  re-sent. Seats left mid-match become empty then.
- `kicked`/`left`/`roomClosed` detach the connection from the room but do not
  close the socket (the app can stay on the hub and create/join again).
- A resync `state` (reconnect, duplicate, rejection) has `events: []`; only
  the broadcast right after a commit carries that action's events.
- `trumpRevealed` events also carry `choice` and `suit` (public once revealed).
- Store retries on a transient error are immediate (up to `commitAttempts`).
- `reclaimSeat` is already handled (applies at the next trick boundary),
  because it is a protocol message; the *timers* that take seats away are S3.
- `skipVote` is implemented by `TimerPolicy` (S3); with the plain
  `RoomPolicy` it answers `bad_request`.

### Protocol additions after v1 (optional fields; old clients ignore them)

- Post-match `ready`: after `matchEnded` every human (host included) is
  `ready:false` until they vote with `ready{true}`; before the first match
  the host reads ready. The host can start without voting. A client keeps
  the result up until its own seat is ready.
- `handPause` default 15 s (was 8 s; `HAND_PAUSE_MS`), still ending as soon
  as every connected human acks.
- With `AUTH_MODE=dev`, loopback peers skip the per-IP limits (an emulator
  via 10.0.2.2 and local test friends all arrive as 127.0.0.1);
  `LIMIT_LOOPBACK=1` / `NetLimits.limitLoopbackInDev` turns them back on.
  Per-uid and per-connection limits always apply.

- `start{botForAbsent: true}`: the host starts although seated humans are
  offline. Each offline human keeps the seat, which starts bot-controlled
  (`control: bot`, not `away`); `TimerPolicy` hands it back at a trick
  boundary once they reconnect. Connected humans must still be ready
  (`not_ready` otherwise). Without the flag, an offline human still blocks.

- `room.expiresAt` (created + `roomMaxAge`) and `room.idleClosesAt` (post-match
  lobby only: last commit + `postMatchIdleClose`), server epoch ms.
- `state.turnLimitMs`: the full turn length, set exactly when `turnDeadline`
  is (`config.turnTimeoutFor(phase)`).
- `state.handAck {hand, acked, needed}`: set exactly while `pauseUntil` is.
  `needed` = connected human seats, `acked` ⊆ `needed`. Every ack that does
  not end the pause, and every connect / disconnect during it, re-sends the
  current `state` (same version, `events: []`, no commit).
- `hostChanged {playerId, name, previousPlayerId, previousName, reason}`
  (`reason`: `left` | `disconnected`): to everyone still connected, right
  before the `room` that shows the new host. Never carries a uid. Clients
  that do not know it drop it (unknown `t`).

### Poker rooms (2026-12-05; protocol v1 additions)

Full field reference: `docs/friends/server.md` §13. In short:

- **Client → server.**
  - `hello.games?: ["29","poker"]` — games the client can play; absent =
    29 only. Joining a poker room without `"poker"` → `upgrade_required`.
  - `createRoom.game?: "29"|"poker"` (absent = `"29"`: old clients get 29),
    `createRoom.seats?: 2..10` (poker only, default 6; a 29 room must have
    4), `createRoom.seat?` 0..seats-1 for poker.
  - `setSeats{seats: 2..10}` — new; poker lobby, host only. Grow = empty
    seats at the end. Shrink = humans in removed seats **move** to the
    lowest free seats (empty first, then bot seats, whose bots are
    dropped), in order; more humans than seats → `room_full`, nothing
    changes. A finished match's state is dropped.
  - `pokerAction{actionId, expectedVersion, move: PokerMove JSON}` — new;
    poker rooms only. `move`: `fold` / `check` / `call` / `bet{amountTo}` /
    `raise{amountTo}` / `allIn` (street totals). Same dedupe, stale,
    reject and rate-limit rules as `action`. (`action` is `bad_request` in
    a poker room, `pokerAction` / `setSeats` in a 29 room; `skipVote` is
    `bad_request` in poker.)
  - `sit` / `swap` / `joinRoom.seat` parse up to seat 9 in the server's
    session (`ClientMsg.fromJson(maxSeat: maxSeatIndex)`); the room answers
    `bad_request` for a seat it does not have, and so does the session for
    a client in no room (v1's 0..3 rule; `ClientMsg.fromJson`'s default is
    still 0..3).
  - `handAck{handNumber}` acks the hand whose result is shown.
- **Server → client.**
  - `room.game` (`"29"`/`"poker"`) and `room.seatCount` (4, or 2..10) are
    always sent; `room.seats` has `seatCount` entries; `seats[].wins?`
    (poker: matches won in this room, moves with the player); `teamWins`
    is `[0,0]` in poker.
  - `pokerState` (new; instead of `state` in poker rooms): `roomId`,
    `stateVersion`, `view` (`PokerSeatView` JSON: own hole cards only;
    others only in `shown` of finished hands), `legal` (`PokerLegalActions`
    JSON; empty unless it is your turn, the room is playing and you are
    human-controlled — use it, not `view.legal`), `turnSeat?`,
    `turnDeadline?`, `turnLimitMs?`, `pauseUntil?`, `handAck?`,
    `serverNow`, `seats[]` (`seat`, `control`, `connected`, `away`).
- **Behaviour** (`PokerRoomActor`): single writer, commit before
  broadcast, idempotent ids, stale rejection, SQLite persistence and
  restart-resume (snapshot adds `game` and `poker`; 29 snapshots
  unchanged), the lobby (sit, swap, kick, ready, start, `setBots` → Easy /
  Hard poker bots fill empty seats, `setSeats`, host migration); 30 s per
  action then **check if legal, else fold** (`to-<v>`), two timeouts →
  away + bot until `reclaimSeat`; 60 s disconnect grace → bot; the seat
  returns at the next **hand** boundary; pause after each hand
  (`pokerHandPause` 6 s, `POKER_HAND_PAUSE_MS`, or all `handAck`s; acting
  in the pause counts as the ack, so it can end the pause; a restart
  inside the pause resumes it for the time left); busted players stay
  seated as spectators; match end → lobby with the winner's `wins + 1`
  and rematch votes like 29. A bot that fails or picks an illegal move
  checks / folds instead (a table never stalls); a timeout whose commit
  fails (`storage_unavailable`) re-arms the turn timer (29 too). Both
  games: an `actionId` from an earlier match of the room (accepted,
  rejected, or arriving after that match ended) is answered `match_over`
  and never applied in a later match, even if its `expectedVersion`
  matches (versions restart at 0; ids kept in memory per player); a repeat
  `reclaimSeat` while the hand-back is pending is answered with `room` and
  writes nothing.
- **Tests:** `test/room/poker_room_test.dart` (20),
  `test/room/poker_attack_test.dart` (attack tests: bad bots, the pause,
  restarts in lobby / pause / post-match, validation, races, big bot
  tables), `test/room/rematch_safety_test.dart` (29 timeout retry,
  reclaim no-op, old moves after a rematch in both games) and
  `test/integration/poker_socket_test.dart` (4 socket
  clients, full match).
  `PrivacyAuditor` checks every `pokerState`; `SimClient` plays poker
  (`hello` now declares both games); `fastTestPokerBot` for speed.

---

## Extension contracts

Each later step adds **new files** and plugs into the interfaces below. If a
step really needs to change an S1 file, keep the change minimal, keep all
existing tests passing, and do not change protocol names or the commit path.

### S2: transport (WebSocket server, 4-client harness)

Create:
- `bin/server.dart`: read `ServerConfig.fromEnv(Platform.environment)`,
  build `InMemoryRoomStore` (S4 adds sqlite), `DevAuthenticator` (when
  `authMode == dev`), `InlineBotRunner()`, `SystemClock()`,
  `RoomRegistry(..., ids: IdGenerator(Random.secure()))`; serve `/ws`,
  `/healthz`, `/readyz`; `GET /` → 404; SIGTERM: send
  `ServerRestarting(retryAfterMs: 1000)` and close sockets with
  `CloseCodes.restart` (1012).
- `lib/src/net/socket_connection.dart`: `class SocketConnection implements
  Outbox` over a `WebSocketChannel`: one ordered send queue,
  `encodeServerMsg(msg)` per message, `send` never throws, drops after
  `close`, unique `id`.
- `lib/src/net/ws_handler.dart`: per socket, create one `ClientSession(
  outbox: conn, auth, registry, config, clock)`. For each text frame: close
  1009 if longer than `config.maxFrameBytes`, close 1003 on binary frames,
  else `await session.handleFrame(text)` (frames of one socket in order).
  On socket close: `session.connectionClosed()`. Enforce
  `config.helloDeadline` (close 4000), ping timeout (`config.pingTimeout`),
  idle socket close (`config.idleSocketClose`, 4003).
- `lib/src/net/rate_limit.dart`: token buckets of server.md §8.2, applied in
  the handler **before** `handleFrame`; answer
  `ErrorMsg(code: ErrorCode.rateLimited, retryAfterMs: ...)`, close
  `CloseCodes.policy` (4008) on repeated breaches.
- Tests in `test/net/`: real `HttpServer` on port 0 + `web_socket_channel`
  clients. Reuse `PrivacyAuditor` (call `check`/`checkDetached` on each
  decoded frame, with the actor found via `registry.actors`) and the
  `ServerMsg.fromJson` parser.

Must not touch: `room/`, `protocol/` message shapes, `store/`. Never
serialize anything but `ServerMsg` to a socket.

### S3: timers, takeover, reclaim, host migration, Skip

Create `lib/src/room/timer_policy.dart`:
`class TimerPolicy extends RoomPolicy` and pass
`policyFactory: TimerPolicy.new` (or a closure) to `RoomRegistry`.

Hooks (called inside the mailbox, synchronous, must not throw):
- `bind(RoomControl room)`: keep `room`; `room.clock`, `room.config`.
- `onCommitted(CommitInfo info)`: after every commit + fan-out. Use
  `info.next.match?.state` (turn, phase, version), `info.source`
  (`human`/`bot`/`timeout`), `info.next.seats[i].timeouts`. Typical work:
  (re)start the turn timer for a human-controlled seat on turn (when
  `!room.handPauseActive && room.anyHumanConnected`); after a `timeout`
  action, if `timeouts >= config.awayAfterTimeouts`, call
  `room.setSeatControl(seat, SeatControl.bot, away: true)`.
- `onConnectionChanged(seat, connected)`: start/cancel the disconnect grace
  (`config.disconnectGrace` → `setSeatControl(seat, SeatControl.bot)`), host
  migration in the lobby (`config.hostDisconnectMigration` →
  `room.migrateHost()`), and the idle close (`config.roomIdleClose` →
  `room.closeRoom('idle')`).
- `onHandPauseEnded()`: start the turn timer if a human is on turn.
- `turnDeadlineMs()`: epoch ms of the running turn timer (goes into
  `state.turnDeadline`), else null.
- `skipStatus()` / `onSkipVote(seat, accept)`: Skip online (§5.6). For the
  "run the rest with MediumBot" part, call `room.timeoutMove`-like
  primitives or add a new `RoomControl` method in a minimal actor change.
- `dispose()`: cancel every timer.

`RoomControl` methods (each enqueues a mailbox command and re-checks its
preconditions, so a late timer is harmless; never `await` them inside a
hook, awaiting from a timer callback is fine):
`timeoutMove(seat, expectedVersion)` (bot of the room's difficulty plays
the human's move with id `to-<v>`; dropped if the version moved or the
seat is not human-controlled), `setSeatControl(seat, control, {away})`,
`migrateHost()`, `closeRoom(reason)`, `enqueue(work)`, plus
`isConnected`, `anyHumanConnected`, `handPauseActive`.

Already provided by S1: `reclaimSeat` applies at the trick boundary;
`Seat.timeouts` increments on `timeout` actions and resets on human actions
and reclaim; the hand pause; bots pause with no human connected. The room
sweep (`config.sweepInterval`, `roomMaxAge`, `postMatchIdleClose`) goes in
a new `lib/src/room/sweeper.dart` that iterates `registry.actors` and calls
`closeRoom`, plus `registry.purgeExpired()`.

Tests in `test/room/timers_test.dart` with `FakeClock` and the harness
(`Harness(policyFactory: ...)`).

Must not touch: the commit path in `room_actor.dart` (`_commit`,
`_action`), the protocol, the store.

### S4: SQLite store

Create `lib/src/store/sqlite_store.dart`:
`class SqliteRoomStore implements RoomStore` (e.g. `package:sqlite3`).
The full contract is in the library doc of `store/room_store.dart`:
- `insertRoom` (revision 1; `CodeTakenException` if a non-closed room has
  the code; `StoreConflictException` if the roomId exists);
- `loadRoom`, `findOpenRoomByCode`, `findOpenRoomForUid` (members table or
  JSON column), `listActiveRooms`, `loadActions`;
- `commit(RoomCommit)`: **one transaction**: `UPDATE rooms SET ... WHERE
  room_id = ? AND revision = expectedRevision`; zero rows →
  `StoreConflictException`; insert the `CommittedAction` row in the same
  transaction; `SQLITE_BUSY`/IO errors → `StoreUnavailableException` with
  nothing written;
- `purgeExpired(nowMs)` deletes rooms and their actions;
- a partial unique index on `code WHERE status != 'closed'`;
- returned objects are copies; WAL mode; `close()`.

Wire it in `bin/server.dart` when `config.store == StoreKind.sqlite`
(`config.sqlitePath`), and call `registry.loadActiveRooms()` at boot.
Tests: `test/store/sqlite_store_test.dart` must call
`runRoomStoreContract('SqliteRoomStore', () async => ...)` from
`test/store/room_store_contract.dart`, plus a restart test: play part of a
match, build a **new** `RoomRegistry` on a reopened store, reconnect with
`hello{roomId}`, check the version continues and a re-sent `actionId` is a
duplicate (same as `match_test.dart` "dedupe survives a reload").

Must not touch: `room/`, `protocol/`, the store interface (extend only if
the contract test is extended for both stores).

## Storage (S4: SQLite)

`lib/src/store/sqlite_store.dart`: `SqliteRoomStore implements RoomStore`,
plus `Future<RoomStore> openSqliteStore(String path)` for `bin/` (wire it
when `config.store == StoreKind.sqlite`, then `registry.loadActiveRooms()`
at boot). Tests: `test/store/sqlite_store_test.dart` (the shared contract
on a file and on `:memory:`, migrations, conflicts, injected faults at every
point of a write, real `SQLITE_BUSY`, purge, two-connection and 8-isolate
races, and a restart-and-resume match compared move by move with an
uninterrupted run).

**Database.** One file (`SQLITE_PATH`, e.g. `/var/lib/cardgame/rooms.db`),
with `-wal`/`-shm` next to it. Pragmas at open: `journal_mode=WAL`,
`synchronous=FULL`, `busy_timeout=5000`, `foreign_keys=ON`.

| Table | Contents |
|---|---|
| `schema_migrations(version, applied_at_ms)` | Applied schema versions. Migrations are a list in `sqlite_store.dart`, applied in order at open, each in its own transaction. Append new ones; never edit a released one. A file with a newer version than the server knows is refused. |
| `rooms` | `room_id` PK, `code`, `status`, `revision`, `member_uids` (JSON, order kept), `snapshot` (`Room.toJson()` as JSON text), `updated_at_ms`, `expire_at_ms`. Partial unique index `rooms_open_code ON rooms(code) WHERE status != 'closed'`. |
| `room_members(room_id, uid)` | Lookup index for `findOpenRoomForUid`; rewritten on every commit. |
| `room_actions` | The action log, PK `(room_id, revision)`. |

**Writes.** `insertRoom`, `commit` and `purgeExpired` each run in one
`BEGIN IMMEDIATE` transaction with prepared statements. `commit` is
`UPDATE rooms ... WHERE room_id = ? AND revision = expected`; 0 rows →
`StoreConflictException`; then the members and the action row; then
`COMMIT`. Any error rolls the whole transaction back: unique-code violation
→ `CodeTakenException`; `BUSY`/`LOCKED`/`IOERR`/`FULL`/`NOMEM`/`CANTOPEN`/
`READONLY`/`PROTOCOL` → `StoreUnavailableException`; anything else is
rethrown (a bug). `purgeExpired` deletes the rooms, their members and their
action logs. Test hooks: `faultHook` (throw at `SqliteFaultPoint`s inside a
write), `failNextCommits`, `commitCount`.

**Native SQLite library.** `package:sqlite3` 3.x uses Dart build hooks
(stable in this SDK). By default its hook downloads a prebuilt SQLite for
the target (`sqlite3.dll` on Windows x64, `libsqlite3.so` on Linux arm64)
from the package's GitHub release, checks it against a sha256 pinned in the
package, and caches it in `.dart_tool/hooks_runner/`. So:
- **Windows dev / tests:** nothing to install. `dart test` runs the hook
  (first run needs internet once).
- **Oracle VM (Linux ARM64):** build on the VM (or in an arm64 container)
  with `dart build cli` (not `dart compile exe`, which does not bundle
  native assets). The output is `build/cli/linux_arm64/bundle/` with
  `bin/<server>` and `lib/libsqlite3.so`; deploy the whole `bundle/`
  folder. Checked here on Windows: the bundle contains `lib/sqlite3.dll`
  and reports SQLite 3.54.1.
- **Fallback (no download allowed, or use the distro's SQLite):** add to
  `pubspec.yaml`
  `hooks: {user_defines: {sqlite3: {source: system}}}` and
  `apt install libsqlite3-dev` (provides `libsqlite3.so`; the runtime-only
  `libsqlite3-0` has just `libsqlite3.so.0`, which can be named with a full
  path via `name: {linux: /usr/lib/aarch64-linux-gnu/libsqlite3.so.0}`).
  Needs SQLite ≥ 3.27 for `backupTo` (`VACUUM INTO`); Ubuntu 20.04+ is fine.

**Backup.** `tool/backup.sh [DB_PATH] [BACKUP_DIR]` (needs
`apt install sqlite3`): online `.backup` to `rooms-<UTC stamp>.db`,
`PRAGMA integrity_check`, gzip, delete local copies older than `KEEP_DAYS`
(14), and upload with the `oci` CLI when `OCI_BUCKET` is set. Safe while the
server runs. Cron, nightly:

```
17 3 * * * SQLITE_PATH=/var/lib/cardgame/rooms.db /opt/cardgame/tool/backup.sh >>/var/log/cardgame/backup.log 2>&1
```

**Restore.**

```bash
sudo systemctl stop cardgame-server           # or: docker stop cardgame
cd /var/lib/cardgame
mv rooms.db rooms.db.broken; rm -f rooms.db-wal rooms.db-shm
gunzip -c /var/backups/cardgame/rooms-20261204T031700Z.db.gz > rooms.db
# (from Object Storage: oci os object get --bucket-name "$OCI_BUCKET" \
#    --name rooms-....db.gz --file - | gunzip > rooms.db)
sqlite3 rooms.db 'PRAGMA integrity_check;'    # must print: ok
chown cardgame:cardgame rooms.db
sudo systemctl start cardgame-server          # boot reloads open rooms
```

Rooms resume at the state of the backup; moves after it are lost, and
clients resync from the server's `state` on reconnect. Never copy only
`rooms.db` from a running server without its `-wal` file; use the script.

---

## S2: transport (done)

Files: `bin/server.dart`, `lib/src/net/server_app.dart` (**`buildServer`:
the single wiring function**), `lib/src/net/socket_connection.dart`
(RFC 6455 codec + `SocketConnection implements Outbox`),
`lib/src/net/ws_handler.dart` (`WsEndpoint`, `ConnectionHandler`,
`ServerLogger`), `lib/src/net/rate_limit.dart` (`NetLimits`, buckets,
lockout), `lib/src/net/http_routes.dart` (`/ws`, `/healthz`, `/readyz`,
else 404), `Dockerfile` (+ `Dockerfile.dockerignore`). Tests:
`test/net/` (protocol, rate limits; helpers in `test/net/support.dart`:
`TestServer`, `WsClient`, `WsPlayer`, `TcpProxy`, `RawWs`) and
`test/integration/` (4 clients over real sockets: full matches + rematch,
privacy scan via a send tap, forced drops through a TCP proxy, restart on
a second server with the same store, shutdown).

Decisions:
- The server uses its own small WebSocket codec on the raw socket instead
  of `dart:io` `WebSocket`, because `dart:io` refuses to send close code
  1012 and buffers whole messages; this codec checks the frame header, so
  an inbound message over `maxFrameBytes` is refused (1009) unbuffered.
  No compression is negotiated. Test clients use `web_socket_channel`.
- Close codes: 1009 oversize, 1003 binary, 1002 protocol error, 1007 bad
  UTF-8, 4000 no/bad hello in `helloDeadline`, 4003 ping timeout (no
  inbound frame for `pingTimeout`) and idle (authenticated, not in a room,
  no non-ping message for `idleSocketClose`), 4008 rate-limit breaches /
  too many sockets per IP / second hello, 4002 replaced (also the oldest
  socket beyond 3 per uid), 1013 + `server_full` over `maxConnections`,
  1012 + `serverRestarting{retryAfterMs:1000}` on shutdown.
- Rate limits (§8.2) live in `NetLimits` (not `ServerConfig`), except
  `createsPerUidPerHour`. Only breaches of the all-messages bucket count
  toward the 4008 close. Failed joins = a `room_not_found` reply to a
  `joinRoom`.
- Client IP = first `X-Forwarded-For` entry when the peer is loopback or
  `TRUST_PROXY=1` (Caddy in a separate container), else the TCP peer.
- Shutdown (SIGTERM/SIGINT): stop listening and reading frames, wait for
  each room to go idle (≤ 3 s), send `serverRestarting`, close 1012, let
  rooms process the disconnects, close bots and store, exit.
- Logs: one JSON line per event on stdout (`severity`, `msg`, `time`, ...);
  uids hashed (sha256, 12 hex); no tokens or game state; `metrics` line
  every 60 s (`sockets_open`, `rooms_open`).

### Run locally

```bash
export PATH="$PATH:/c/src/flutter/bin"
cd server
STORE=memory AUTH_MODE=dev PORT=8080 dart run bin/server.dart
# PowerShell: $env:STORE="memory"; $env:AUTH_MODE="dev"; $env:PORT="8080"; dart run bin/server.dart
curl http://127.0.0.1:8080/healthz      # ok

# With SQLite (rooms survive a restart; the folder is created if missing):
STORE=sqlite SQLITE_PATH=./data/rooms.db AUTH_MODE=dev PORT=8080 dart run bin/server.dart
# PowerShell: $env:STORE="sqlite"; $env:SQLITE_PATH="data\rooms.db"; $env:AUTH_MODE="dev"; dart run bin/server.dart
# Log: {"msg":"rooms_loaded","rooms":N} then {"msg":"listening",...,"store":"SqliteRoomStore"}.
# Ctrl+C = graceful shutdown; start again and the open rooms are reloaded.
sqlite3 data/rooms.db 'SELECT code, status, revision FROM rooms;'   # inspect (sqlite3 CLI)

# The deployable bundle (what the VM runs; includes the native SQLite lib):
dart build cli -o build/cli/windows_x64     # → bundle/bin/server(.exe) + bundle/lib/
```

`BIND_ADDRESS=127.0.0.1` makes the server listen on loopback only (the
Oracle VM setup, behind Caddy); the default is all interfaces.

- Android emulator: `ws://10.0.2.2:8080/ws` (the emulator's alias for the
  PC's loopback); the app sends `token: "dev:<uid>"`.
- Phone over USB: `adb reverse tcp:8080 tcp:8080`, then `ws://127.0.0.1:8080/ws`.
- Docker (from the repo root): `docker build -f server/Dockerfile -t
  cardgame-server .` then `docker run -p 8080:8080 -e STORE=memory -e
  AUTH_MODE=dev cardgame-server`. On the Oracle ARM VM build on the VM (or
  `docker buildx build --platform linux/arm64 ...`); Caddy terminates TLS
  and proxies `wss://<domain>/ws` to `127.0.0.1:8080`. The image is built
  with `dart build cli`, so the native SQLite library is in it.

## Wiring and S3 integration (done)

`bin/server.dart` → `bootServer(config)` (`net/server_app.dart`):
1. `openStoreFor(config)`: `InMemoryRoomStore` or `openSqliteStore(SQLITE_PATH)`
   (a failure to open logs `store_open_failed` and exits 1);
2. `buildServer`: registry with `policyFactory: TimerPolicy.new` (default),
   a `Sweeper` (started by `start()`, stopped by `shutdown()`), dev auth,
   `InlineBotRunner`, `SystemClock`, `Random.secure()` ids;
3. `registry.loadActiveRooms()` (every open room back in memory; each
   seat's disconnect grace starts at load, §3.5), then listen.

Tests boot the same way (`TestServer.start` calls `bootServer` with a fake
clock / fast bots / a send tap as needed).

**`RoomControl` additions** (actor side, for `TimerPolicy`):
- `broadcastState()`: re-sends the current `state` to everyone without a
  commit. Skip vote changes use it (it replaced a workaround that made an
  extra commit and reset the voter's timeout count).
- `autoMove(seat, expectedVersion, {difficulty, countsAsTimeout, unpaced})`:
  the server plays a move for any seat (`to-<v>` for a human-controlled
  seat, `bot-<v>` for a bot seat). Skip calls it with `difficulty: easy`
  (MediumBot), `countsAsTimeout: false`, `unpaced: true`, so the rest of the
  hand is played with no pacing. Each move is still a normal commit, and the
  fan-out is batched to **one `state` per trick** (all of that trick's
  events in it, so `events[].v` can be lower than `stateVersion`). Held
  events are flushed before any other mailbox command and whenever the
  mailbox runs empty. `timeoutMove` is the same path with the room's
  difficulty and `countsAsTimeout: true`.
- `reclaimAtBoundary(seat)`: sets `pendingReclaim` (or hands back at once
  at a boundary). The hand-back happens inside the commit that completes
  the trick, so the bot never moves for that seat after the boundary.
  `TimerPolicy` uses it for the automatic reclaim after a disconnect
  takeover. If the player is offline again by then, a fresh grace check
  runs.

**Shutdown safety.** `ServerApp.shutdown()` stops the sweeper, drains the
sockets, lets rooms process the disconnects, then `registry.stopAll()`:
every actor is `stop()`ped (bot, hand-pause and policy timers cancelled,
policy disposed). A stopped actor refuses every later command, and
`_commit` refuses to write, so a late timer or bot result of an old server
can never write to a store (SQLite file) a new server is using. The stored
rooms stay open for the next boot. Tested in
`test/integration/restart_timers_test.dart` (every A timer fired after
shutdown → zero commits; B resumes the match).

**End-to-end** (`test/integration/e2e_sqlite_test.dart`): `bootServer` with
a SQLite temp file, TimerPolicy, production bots and timers on a
`FakeClock`, 4 socket clients behind TCP proxies, and the privacy auditor
on every frame. Steps:
1. a drop past the 60 s grace → bot takeover;
2. reconnect mid-trick → hand-back at the trick boundary;
3. a turn timeout fired at exactly the announced `turnDeadline`;
4. a Skip vote play-out (unpaced, one state per trick, no lost events);
5. a server restart mid-match resuming from the SQLite file.

**Deploy:** `tool/deploy/cardgame-server.service` (systemd,
`Restart=always`, env file), `tool/deploy/cardgame.env.example`,
`tool/deploy/Caddyfile` (automatic TLS for a DuckDNS name, `/ws` →
`127.0.0.1:8080`), and the step-by-step guide
`docs/friends/oracle-setup.md`.
