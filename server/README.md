# cardgame_server

Authoritative game server for online private rooms of 29 (Milestone 5).
Design: `docs/friends/server.md`, with `docs/PLAN-friends.md` §0 on top
(one always-on VM, `STORE=memory|sqlite`, no Firestore, no leases).
Game rules come only from `packages/engine_29` (path dependency); the server
never changes them.

Status: **S1 (foundation)** is done: protocol v1, room actor, in-memory store,
dev auth, inline bots, fake clock, tests. No sockets yet (S2), no turn
timers (S3), no SQLite (S4).

## Run the tests

```bash
export PATH="$PATH:/c/src/flutter/bin"   # Git Bash on this PC
cd server
dart pub get
dart analyze
dart test            # ~5 s, all fake time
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
| `protocol/server_messages.dart` | Sealed `ServerMsg`: `Welcome`, `RoomMsg`/`RoomInfo`, `StateMsg`, `ActionResult`, `ErrorMsg`, `Pong`, `Kicked`, `Left`, `RoomClosed`, `ServerRestarting`; `toJson` and `fromJson`. |
| `protocol/events.dart` | `PublicEvent`, `EventKind`. |
| `protocol/errors.dart` | `ErrorCode` (wire names, retryable), `ProtocolException`. |
| `protocol/validation.dart` | Field checks, `sanitizeName`, `compareAppVersions`, JSON depth. |
| `protocol/codec.dart` | `decodeClientFrame` (size, depth, parse), `encodeServerMsg`, `ridOf`. |
| `auth/authenticator.dart` | `Authenticator` interface, `AuthedUser`, `AuthException`. |
| `auth/dev_authenticator.dart` | `dev:<uid>` tokens; refuses to construct in production env. |
| `bots/bot_runner.dart` | `BotRunner` interface, `BotJob`, `InlineBotRunner`, `defaultBotFor` (Easy = MediumBot, Hard = HardBot). |
| `net/outbox.dart` | `Outbox`: the only way room code talks to a client. |
| `store/room_store.dart` | `RoomStore` interface + `StoredRoom`, `CommittedAction`, `RoomCommit`, exceptions. |
| `store/memory_store.dart` | `InMemoryRoomStore` (deep copies via JSON; failure injection; counters). |
| `room/room_model.dart` | Immutable `Room`, `Seat`, `ActiveMatch`, `DedupeEntry` + JSON. |
| `room/room_actor.dart` | `RoomActor`: mailbox, lobby, match, commit, fan-out, bots, hand pause. Implements `RoomControl`. |
| `room/room_policy.dart` | S3 hooks: `RoomPolicy` (no-op default), `RoomControl`, `CommitInfo`, `ActionSource`. |
| `room/registry.dart` | `RoomRegistry`: create (codes, limits), join, load from store, membership index. |
| `room/codes.dart` | `IdGenerator` (codes, roomIds, seeds, dealer, jitter from an injected `Random`), `pickFreeCode`. |
| `room/events.dart` | `publicEvents(prev, action, next)`: the event whitelist. |
| `session/client_session.dart` | `ClientSession`: per-connection protocol state (hello, auth, version gate, routing), `CloseCodes`. |
| `testing/*` (exported by `package:cardgame_server/testing.dart`) | `RecordingOutbox`, `SimClient` + `drive`, `PrivacyAuditor`, `fastTestBot`, `FakeClock`. |

Tests: `test/protocol/` (schemas), `test/store/` (store contract + memory
store), `test/room/lobby_test.dart` (hello, create/join, codes, lobby
commands, close, reconnect), `test/room/match_test.dart` (full matches,
dedupe, stale, rejects, commit failures, hand pause, races, determinism),
`test/room/events_test.dart` (whitelist + derivability), and
`test/room/privacy_test.dart` (the privacy scan + negative controls).
Shared helpers: `test/support/harness.dart`.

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
- `skipVote` answers `bad_request` until S3's policy implements it.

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
