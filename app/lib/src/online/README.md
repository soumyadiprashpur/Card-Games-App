# Online client core (`lib/src/online/`)

The client side of "Play with friends" (docs/friends/app.md §1, §4.2–4.6, §6).
There are no screens here yet. The server is authoritative: the client never
runs `Engine.apply` or `Engine.legalActions` online. It shows the latest
`state` it received, and enables only what `state.legal` allows.

| File | What |
|---|---|
| `protocol.dart` | Client models of protocol v1 (server.md §4): `ClientMessage` (`HelloMsg`, `CreateRoomMsg`, `JoinRoomMsg`, `SitMsg`, `SwapMsg`, `KickMsg`, `SetBotsMsg`, `ReadyMsg`, `StartMsg`, `ActionMsg`, `HandAckMsg`, `ReclaimSeatMsg`, `SkipVoteMsg`, `LeaveMsg`, `PingMsg`) and `ServerMessage` (`WelcomeMsg`, `RoomMsg`/`RoomSnapshot`/`RoomSeat`, `StateMsg`/`SeatStatus`/`RoomEvent`, `ActionResultMsg`, `ErrorMsg`, `PongMsg`, `HostChangedMsg`, `KickedMsg`, `LeftMsg`, `RoomClosedMsg`, `ServerRestartingMsg`). Also `ErrorCode` (adds `unknown`), `friendlyError(code)` and `friendlyRoomClosed(reason)`, which give the app.md §6 texts. |
| `room_socket.dart` | `RoomSocket` is the one WebSocket. It handles `hello`, reconnects, the heartbeat and close codes. It also defines `TokenSource`/`DevTokenSource`, `BackoffPolicy`, `ConnectionStatus` and `ServerCloseCodes`. |
| `online_store.dart` | `OnlineIdentity` (guest uid + display name), `ActiveRoom` (resume record: room id/code, seat, server URL, and `game` (`OnlineGame?`, saved with every room snapshot that changes the room, seat or game; null in older saves = unknown, treated as 29 until the room arrives)), `validateDisplayName`, `suggestedDisplayName`, and `OnlineStore` with two implementations: `FileOnlineStore` (atomic files) and `MemoryOnlineStore` (tests). |
| `online_providers.dart` | Providers for the server URL, app version, store, identity, token source and socket factory. |
| `online_room_controller.dart` | `OnlineRoomController` / `onlineRoomProvider`: lobby + match state and every command. |

The app never imports `package:cardgame_server`. That package is a
**dev_dependency**, and only `test/online/**` uses it:
- `protocol_compat_test.dart` round-trips every message through the server's own codecs.
- `online_room_test.dart` drives the real server in process.

## Wiring (for `main.dart` / routes, later)

```dart
final online = FileOnlineStore(Directory('${docs.path}/online'));
ProviderScope(overrides: [
  onlineStoreProvider.overrideWithValue(online),
  initialActiveRoomProvider.overrideWithValue(await loadInitialActiveRoom(online)),
  // optional: onlineServerUrlProvider (default: --dart-define=SERVER_URL,
  // else ws://10.0.2.2:8080/ws), onlineAppVersionProvider.
], child: ...)
```

The files `identity.json` and `active_room.json` live in their own folder,
separate from `FileLocalStore`'s records.

- If `initialActiveRoomProvider` is non-null at start-up, Home offers "Rejoin room": it opens `/proom/:code` when the saved `game` is poker, else `/room/:code` (the room guard moves an old, game-less save of a poker room to `/proom/...` once the room arrives), and the guard calls `connect()`. The state shows `resuming: true` until the room arrives.
- On app `resumed`, call `reconnectNow()`. After a long `paused`, call `disconnect()`.

## `onlineRoomProvider` (Notifier<OnlineRoomState>)

### State (`OnlineRoomState`, immutable)

| Getter | Meaning |
|---|---|
| `connection` (`ConnectionStatus`) | `idle`, `connecting`, `online`, `reconnecting`, `replaced`, `upgradeRequired`, `authFailed` or `stopped`. Also `online` (bool) and `rtt`. |
| `serverUnreachable` | While not online: the last attempt could not open a socket at all (server down / no network), vs. a dropped socket that is reconnecting. "Can't reach the server" vs "Reconnecting…". |
| `reconnectAttempt` / `nextRetryAt` | While `reconnecting`: the attempt number (1, 2, 3, … counting up on every retry, from `RoomSocket.attemptChanges`) and when the next try starts (local `DateTime`). 0 / null once online. |
| `room` (`RoomSnapshot?`) | `code`, `roomId`, `status` (`lobby`/`playing`/`closed`), `seats[4]` (`kind` empty/human/bot, `name`, `playerId`, `ready`, `connected`, `botControlled`, `away`, `leftMatch`), `hostPlayerId`/`hostSeat`, `botDifficulty`, `youSeat`, `teamWins`, `matchNo`, and (newer servers) `expiresAt` / `idleClosesAt` / `closesAt` / `closesBecause` (`expired` or `idle`), all server epoch ms. |
| `mySeat`, `isHost`, `inRoom`, `playing` | Shortcuts. |
| `match` (`OnlineMatch?`) | `view` (`SeatView`, own seat only), `stateVersion`, `legal` (raw), `turnSeat`, `turnDeadline` (server ms), `turnLimitMs` (the full turn length), `pauseUntil`, `handAck` (`HandAckStatus`: `hand`, `acked`, `needed`), `canSkip`, `skip` (`SkipStatus`: `votes`, `needed`, `count`, `running`), `seats` (`SeatStatus`), `events` (this version's public events), `lastEvent`, `previousView` (the view one version earlier, for the collect animation), `completedTrick`, `matchOver`. It is kept after the match ends, so the results can still show. It is cleared when you leave the room. |
| `legal` | **Use this.** It is empty while `inputLocked`. |
| `inputLocked` | True when not online, a move is pending, `collecting` is set, your seat is bot-controlled, or the server sent no legal moves. |
| `pending` (`PendingAction?`) | The move waiting for its answer: `actionId`, `expectedVersion`, `move`, `resends`, `accepted`. Use it to lift the card or show a spinner. |
| `busy` | `pending != null` or a lobby request in flight (`requestsInFlight`). |
| `handToAck` | The hand number whose result should show. `ackHand()` clears it. Also set by a resync (reconnect / resume) that lands in the hand-end pause, unless this seat already acknowledged that hand. |
| `handAck` | During the hand-end pause: who has pressed Continue (`acked.length` / `needed.length`, "Ready 2/4"). Null otherwise or from an older server. |
| `skip`, `mySkipVote` | `match.skip` (null when Skip is not offered) and whether I accepted it. `skip.count`/`skip.needed.length` gives "Skip 1/2"; `skip.running` means the server is playing the hand out. |
| `turnLimit` | The full length of the current turn (`Duration`, from `state.turnLimitMs`), with `turnDeadlineLocal`. Null from older servers. |
| `roomClosesAtLocal` | When the room closes (age cap, or post-match lobby idle), local epoch ms; `room.closesBecause` says which. |
| `hostChange` (`HostChange?`) | Set by `hostChanged`: `previousName`, `name`, `reason` (`left` / `disconnected`), `youAreHost`, and `message` ("Rahul left. Priya is now the host." / "… You are now the host."). `clearHostChange()` clears it. |
| `collecting` | The trick-collection hold (see below). |
| `names` | Per seat: the player's name, "Bot", or null for an empty seat. |
| `connected` | Per seat (bots count as connected). All `false` while this client is not online: the flags are unknown then (`seatsConnectionKnown` is false), so no green dots during "Reconnecting…". |
| `myReady`, `awaitingRematchVote`, `rematchVotes` | After a match the room is back in the lobby and `ready` is each player's rematch vote (the host's too; before the first match the host always reads ready). `awaitingRematchVote` = match over, lobby, and I have not voted: keep showing the match result. `rematch()` votes. `rematchVotes` = (humans ready, humans seated). |
| `botForPlayer(seat)` | The human's name when a bot plays their seat ("Bot · for Rahul"), else null. |
| `mySeatBotControlled` | Show the "I'm back" banner, which calls `reclaimSeat()`. |
| `turnDeadlineLocal` | The deadline in local epoch ms, corrected by `clockOffsetMs`, for the turn ring. |
| `error` / `errorCode` | A sticky friendly error, e.g. upgrade required. `clearError()` clears it. |
| `notice` | A soft toast, e.g. "The table changed. Try again." or "Still waiting for the server…". `clearNotice()` clears it. |
| `exit` (`RoomExit?`) | Navigate away when this is set. It has `kind` (`left`, `kicked`, `closed`, `replaced`, `upgradeRequired` or `authFailed`) and a friendly `message`. `clearExit()` clears it. |
| `resuming` | Rejoining a saved room. |
| `uid` | Own uid, from `welcome`. |

### Commands (`ref.read(onlineRoomProvider.notifier)`)

All of these return `Future<String?>`: `null` on success, otherwise the
friendly text to show inline.

- `connect()` opens the socket and resumes the saved room if there is one.
- `createRoom(BotDifficulty, {seat})`
- `joinRoom(code, {seat})` accepts `"482 913"`. It checks the format first, and a wrong code gives "No room with code … Check the code."
- `sit(seat)`
- `swap(a, b)`
- `kick(seat)` (host only)
- `setBots(d)`
- `setReady(bool)`
- `start({botForAbsent})` (host only). `botForAbsent: true` starts although seated friends are offline: a bot plays each offline seat until its player reconnects (the lobby asks "Ravi is offline. Start with a bot in their seat?"). Connected friends must still be ready.
- `rematch()`, which sends `ready{true}` after a match
- `reclaimSeat()`
- `leave()` always ends out of the room and clears `ActiveRoom`.
- `play(Move)`: see "Moves" below.

These do not return a result:
- `ackHand()`
- `skipVote(bool)`
- `retry()` resends the pending move now, or reconnects.
- `reconnectNow()`
- `disconnect()`
- `setCollecting(bool)`
- `clearError()`, `clearNotice()`, `clearExit()`, `clearHostChange()`
- `holdAfterTrick` (a field: see "Trick collection" below)

### Moves (authoritative)

`play(move)` checks that you are online, nothing is pending, you are not
collecting, your seat is human-controlled, and `move ∈ match.legal`. Then it:

1. Creates `PendingAction` with a UUID v4 `actionId` and `expectedVersion = stateVersion`, and sends `action`.
2. Resends with the **same** `actionId` every 5 s while online, up to 3 times. After that it sets the notice "Still waiting for the server…" and keeps the move pending.
3. After a reconnect (`welcome`), resends the same `actionId`. The server dedupes it, so a move is never applied twice. If the resync `state` already has a newer version, the move is dropped from pending.
4. Handles the answers:
   - `accepted`: the future completes with `null`. Input stays locked until the `state` with the new version arrives.
   - `stale_version`: the future completes with "The table changed. Try again." and sets `notice`. The following `state` refreshes the view.
   - Another rejection: the future completes with the friendly reason.
   - A retryable rejection (`storage_unavailable`): the move stays pending and is resent.
   - Any `state` newer than `expectedVersion` also clears the pending move. That covers races with a bot or a timeout.

Incoming `state`s older than the current version of the same match are
ignored. A new match (a rematch) is accepted even though its version number
is lower.

### Trick collection (`collecting`)

While `collecting` is true, incoming `state`, `room` and `actionResult`
messages are queued. `setCollecting(false)` applies them in order.

With `holdAfterTrick = true`, the controller sets `collecting` itself right
after applying a state whose events contain `trickWon`. Its `previousView`
still shows the full trick. Messages then queue until the UI calls
`setCollecting(false)` after the animation (offline: `trickPauseProvider`,
950 ms). Each queued state is applied one version at a time. Whenever the
version went up by exactly one, `previousView` holds the view before it.
**The adapter must clear `collecting` after each hold, or the table
freezes.**

### Mapping to the A1 `TableModel` / `MatchCommands`

| TableModel | From `OnlineRoomState` |
|---|---|
| `view` | `match.view`, or a presentation built from `match.previousView` + `match.lastEvent` while `collecting` |
| `legal` | `legal` |
| `collecting` | `collecting` |
| `labels` | `mySeat` + `names` ("You" for `mySeat`) |
| `subtitle` | `'Room ${room.code}'` |
| `busy` / `error` | `busy` / `error ?? notice` |
| names, connection per seat | `names`, `connected`, plus `connection` for the header dot |
| `turnDeadline` | `turnDeadlineLocal` |
| `botForPlayer` | `botForPlayer(seat)` |
| awaiting hand ack / match over | `handToAck != null` / `match.matchOver` |

| MatchCommands | Controller |
|---|---|
| `play(move)` | `play(move)` |
| `ackHand()` | `ackHand()` |
| `skip()` | `skipVote(true)` |
| `retry()` | `retry()` |
| `clearError()` | `clearError(); clearNotice()` |
| `leave()` | `leave()` (or `rematch()` after the match) |

## Poker rooms (game-aware controller)

The same `onlineRoomProvider` runs poker rooms; nothing changes for 29.
Protocol: `docs/friends/server.md` §13 (server side: `server/README.md`
"Poker rooms").

### Protocol models (`protocol.dart`)

- `OnlineGame` (`twentyNine` = `"29"`, `poker`), `supportedGames`
  (`["29","poker"]`, sent as `hello.games` by the app's socket; the
  provider passes it to `RoomSocket(games:)`), `minPokerSeats` /
  `maxPokerSeats` (2 / 10, from `PokerConfig`), `defaultPokerSeats` (6).
- `CreateRoomMsg(game:, seats:)`, `SetSeatsMsg(seats)`,
  `PokerActionMsg(actionId, expectedVersion, move: PokerMove)`,
  `HelloMsg(games:)`.
- `RoomSnapshot.game` / `isPoker` / `seatCount` (`seats` has that many
  entries), `RoomSeat.wins` (poker: matches won in the room).
- `PokerStateMsg`: `view` (`PokerSeatView`, own hole cards only), `legal`
  (`PokerLegalActions`, empty unless it is my human-controlled turn),
  `turnSeat`, `turnDeadline`, `turnLimitMs`, `pauseUntil`, `handAck`,
  `serverNow`, `seats` (`SeatStatus`).

### State (`OnlineRoomState`) — poker parts

| Getter | Meaning |
|---|---|
| `isPoker` | The room plays poker (`room.game`). |
| `poker` (`OnlinePokerMatch?`) | Latest snapshot: `view`, `legal` (raw), `stateVersion`, `matchNo`, `turnSeat`, `turnDeadline`, `turnLimitMs`, `pauseUntil`, `handAck`, `serverNow`, `seats`, `matchOver`. Kept after the match ends; cleared on leaving. |
| `pokerLegal` | **Use this** for the action bar: `PokerLegalActions.none` while `pokerInputLocked`. |
| `pokerInputLocked` | Offline, a move pending, my seat bot-controlled, a result still showing, or not my turn. |
| `pokerResults` | Finished hands not yet dismissed, oldest first (several after back-to-back all-ins; the final hand too). Each hand is queued once, also after a resync during the pause, unless I already acked it. |
| `currentPokerResult` | `pokerResults.first`, or null. |
| `pokerResultHoleCards` | My two cards in that hand (shown at showdown, or remembered from earlier views; empty if unknown). |
| `pokerMatchOver` | Match over and its last result dismissed. |
| `names`, `connected` | Now one entry per seat (`room.seatCount`). |
| `turnDeadlineLocal`, `turnLimit`, `handAck`, `awaitingRematchVote` | Also read the poker snapshot in a poker room. |
| `pending.pokerMove` | The poker move waiting for its answer (`pending.move` is the 29 move; exactly one is set). |

Everything else (`room`, `mySeat`, `isHost`, `connection`, `serverUnreachable`,
`reconnectAttempt`, `busy`, `error`, `notice`, `exit`, `hostChange`,
`mySeatBotControlled`, `botForPlayer(seat)`, `myReady`, `rematchVotes`,
`roomClosesAtLocal`) works the same in both games.

### Commands — poker parts

- `createPokerRoom(BotDifficulty, {seats, seat})` — `seats` 2..10
  (default 6). (`createRoom` stays the 29 create.)
- `setSeats(n)` — host, lobby: change the seat count. Players in removed
  seats move down to free seats (bots there are dropped); "This room is
  full." when there are more players than seats.
- `setBots(d)` — Easy / Hard poker bots for the empty seats at start.
- `playPoker(PokerMove)` — same pending / resend-with-the-same-actionId /
  dedupe / stale handling as `play`; refused while a result is showing.
- `continuePokerResult()` — dismisses `currentPokerResult` and sends
  `handAck` for that hand (the server's ~6 s pause ends early once every
  connected human has).
- `sit`, `swap`, `kick`, `setReady`, `start({botForAbsent})`, `rematch()`,
  `reclaimSeat()` (the seat comes back at the next hand), `leave()`,
  `retry()` — unchanged. `ackHand()` / `skipVote()` are 29 only.

### Mapping for `OnlinePokerTableSource` (to `app/lib/src/poker/` `PokerTableModel` / `PokerCommands`)

| `PokerTableModel` | From `OnlineRoomState` `s` |
|---|---|
| (no table yet) | `PokerTableModel.none(loading: s.resuming \|\| !s.online, error: s.error)` while `s.poker == null` |
| `view` | `s.poker!.view` (`view.seat` = `s.mySeat`) |
| `names` | `s.names` with `'You'` for `s.mySeat`, `'Bot'` for bots, `'Seat n'` for null; optionally `"Bot · for <name>"` from `s.botForPlayer(i)` |
| `legal` | `s.pokerLegal` (already none while a result shows, a move is pending, offline, or bot-controlled) |
| `pendingResults` | `s.pokerResults` |
| `resultHoleCards` | `s.pokerResultHoleCards` |
| `busy` | `s.busy` |
| `error` | `s.error ?? s.notice` |
| `subtitle` | `'Room ${s.room!.code}'` |
| `watching` | `true` once my seat is busted (online a busted player stays as a spectator), or a local flag set by `watch()` |
| `canPlayAgain` | `true` (guests vote, the host starts) |

| `PokerCommands` | Controller |
|---|---|
| `act(move)` | `playPoker(move)` |
| `continueAfterResult()` | `continuePokerResult()` |
| `retry()` | `retry(); clearError(); clearNotice()` |
| `watch()` | local flag only (no server call) |
| `newMatch()` | `rematch()` (the rematch vote); the host then `start()`s from the lobby |
| `leave(context, home:)` | `leave()`, then navigate |

Online-only extras the table can show (not in `PokerTableModel` yet): the
turn ring (`s.turnDeadlineLocal`, `s.turnLimit`, `s.poker!.turnSeat`),
per-seat connection dots (`s.connected`, `s.seatsConnectionKnown`), the
"I'm back" banner (`s.mySeatBotControlled` → `reclaimSeat()`), "Ready 2/4"
during the hand pause (`s.handAck`), reconnect status (`s.connection`,
`s.serverUnreachable`, `s.reconnectAttempt`), the host-change banner
(`s.hostChange`), wins per seat (`s.room!.seats[i].wins`), and the room
closing time (`s.roomClosesAtLocal`). The lobby uses `s.room!.seatCount`,
`setSeats` and `setBots`; `s.room!.isPoker` picks the poker lobby/table.

Tests: `test/online/poker_protocol_compat_test.dart` (every poker message
through the server's codecs) and `test/online/online_poker_test.dart`
(controller against the in-process server: create with a seat count,
`setSeats`, join, full match with results, rematch votes, reconnect
mid-hand, a 29-only client refused).

## RoomSocket

- **Hello:** every (re)connect sends `hello{protocol:1, token, appVersion, name, roomId?, lastVersion?, games?}` (`games` when the socket was built with it; the app passes `supportedGames`). The token comes from `TokenSource.token()`: `DevTokenSource` → `dev:<uid>` today, Firebase later. The hello has request id `"hello"`, so an `error` answering it carries `re: "hello"`.
- **Backoff:** 0.5 s doubling to a 15 s cap, ±30 % jitter. It resets on `welcome`. `serverRestarting{retryAfterMs}` sets the next delay instead.
- **Heartbeat:** a `ping` every 10 s. Two unanswered pings force a reconnect. Pongs give `rtt` and `clockOffsetMs`.
- **Close codes:**
  - 4002 (replaced, another device) is terminal: no reconnect.
  - 1012 (restart), 4001 (room moved, retried from a short delay), 4000, 4003, 4008 and others reconnect with backoff.
- **Errors answering the hello:**
  - `upgrade_required` → `upgradeRequired`, which is terminal. `minAppVersion` is set.
  - `unauthenticated` / `token_expired` → one retry with `token(refresh: true)`, then `authFailed`.
- **Test hooks** (`@visibleForTesting`): `debugOnFrame`, `debugOutbound` (rewrite or drop a send) and `debugDropInbound`.
