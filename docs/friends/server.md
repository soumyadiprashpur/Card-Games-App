# Play with friends: the game server (Milestone 5, private rooms)

Status: design, ready to implement. Companion docs: `app.md` (client), `setup-cost-risks.md` (accounts, costs, policy).
This file **fixes the protocol names**. Section 4.9 maps the provisional names in `app.md` §4.3 to the final ones.

Scope: private rooms only (Milestone 5). Public matchmaking, spectators, chat and coins come later.

---

## 0. Decisions at a glance

| Topic | Decision |
|---|---|
| Server | Dart AOT binary, `shelf` + `shelf_router` + `shelf_web_socket`, in a new `server/` package. It depends on `engine_29` by `path: ../packages/engine_29`. |
| Authority | The server holds the only `MatchState`. Clients receive only their `SeatView`, `legal` and `stateVersion` (PLAN.md §5). |
| Transport | One WebSocket per client at `/ws`, carrying JSON text frames. |
| Hosting | Cloud Run in `asia-south1` (Mumbai, Tier 1, lowest latency to Bengal) with `--timeout 3600 --concurrency 1000 --min-instances 0 --max-instances 1 --session-affinity --cpu 1 --memory 512Mi`. |
| Room state | **In memory, one single-writer actor per room**, with a **write-through to Firestore** on every accepted action. The write is a conditional commit that checks the document's `updateTime`. If it fails, the action is not accepted. A room **lease** (owner instance plus expiry) stops two instances from driving the same room. |
| Why not Redis/Cloud SQL | Memorystore Redis costs about $36/month even when idle and needs VPC wiring. Cloud SQL has no free tier and also needs a connector. Firestore costs $0 at our scale and is already part of the Firebase plan (§9.3). |
| Auth | Firebase **Anonymous Auth**. The server verifies the ID token in `hello` itself: RS256 against Google's published x509 certs, plus checks on aud, iss, exp, iat and sub (§7). |
| Bots | `HardBot` (Hard) / `MediumBot` (Easy) run in a **worker-isolate pool**. Each decision has a 3 s budget, with a fallback to `MediumBot` (§6). |
| Timers | Human turn 30 s, then the bot plays that one move. Disconnect grace 60 s, then the bot plays the seat. A returning player gets the seat back at the **next trick boundary** (PLAN.md §5, app.md §3.4). |

> **Change from PLAN.md §5 ("room state is not kept in server memory"):** PLAN.md asks for the safety property that two writers can never both be accepted against the same version. This design keeps that property in a cheaper way. Memory is the fast path, and every accepted action is still committed to Firestore with a compare-and-set (§3.3) before anyone sees it. If an instance dies or is replaced, no accepted move is lost. Clients reconnect and the room loads on the new instance.

---

## 1. Cloud Run facts that shape the design (checked 2026-12-04)

| Fact | Consequence | Source |
|---|---|---|
| WebSockets are supported. A socket is an HTTP request, so it is **cut at the request timeout: max 60 min, default 5 min**. | Set `--timeout 3600`. Every client must **auto-reconnect** at any close; the server treats it as an ordinary reconnect. A whole match can run longer than 60 min. | [WebSockets](https://docs.cloud.google.com/run/docs/triggering/websockets), [Request timeout](https://docs.cloud.google.com/run/docs/configuring/request-timeout) |
| When the timeout hits, Cloud Run closes the connection (HTTP 504), but the container keeps running. | Server-side room state survives a cut socket. | [Request timeout](https://docs.cloud.google.com/run/docs/configuring/request-timeout) |
| Session affinity is **best effort**, based on a cookie (30-day TTL). It breaks when an instance hits max concurrency or CPU, or stops. | Never rely on it. With `max-instances 1` it barely matters. | [Session affinity](https://docs.cloud.google.com/run/docs/configuring/session-affinity) |
| Instances do not share memory. Google suggests Memorystore Pub/Sub or Firestore for cross-instance sync. | Hence the single instance, the lease and the Firestore CAS. | [WebSockets](https://docs.cloud.google.com/run/docs/triggering/websockets) |
| Up to **1,000 concurrent requests per instance**. | Up to about 250 four-player rooms per instance in socket terms. CPU for HardBot is the real limit (§6). | [WebSockets](https://docs.cloud.google.com/run/docs/triggering/websockets) |
| `max-instances` "can be exceeded for a brief period" (for example, traffic spikes). | Two instances can briefly coexist. The lease plus the conditional commit make this safe (§3.4). | [Max instances](https://docs.cloud.google.com/run/docs/configuring/max-instances) |
| An instance with an open WebSocket is **active and billed** (instance-based). | Cost is driven by hours in which at least one socket is open. Close idle sockets (§10.4). | [WebSockets](https://docs.cloud.google.com/run/docs/triggering/websockets) |
| Shutdown sends SIGTERM, then SIGKILL after **10 s**. The port comes from `$PORT` (default 8080). | SIGTERM handler: send `serverRestarting`, release leases, close sockets with code 1012 (§10.3). | [Container contract](https://docs.cloud.google.com/run/docs/container-contract) |
| Free tier, instance-based: **240k vCPU-s + 450k GiB-s per month** per billing account, applied at Tier 1 prices. Beyond it: $0.000018/vCPU-s and $0.000002/GiB-s. | Light use is free. Always-on costs about $45/month (§10.5). | [Cloud Run pricing](https://cloud.google.com/run/pricing) |
| `asia-south1` (Mumbai) is Tier 1. | Good latency and the cheap tier. | [Locations](https://docs.cloud.google.com/run/docs/locations) |

---

## 2. Package layout (`server/`)

```
server/
  pubspec.yaml          # engine_29 (path), shelf, shelf_router, shelf_web_socket, web_socket_channel,
                        # http, dart_jsonwebtoken (RS256 + x509), googleapis (firestore/v1), googleapis_auth; dev: test, lints
  bin/server.dart       # reads env, wires everything, serves /ws /healthz /readyz, SIGTERM handler
  lib/src/
    config.dart         # env: PORT, STORE=memory|firestore, AUTH_MODE=firebase|dev, FIREBASE_PROJECT_ID, timers
    clock.dart          # Clock + Timer abstraction (FakeClock in tests)
    protocol/
      messages.dart     # sealed ClientMsg / ServerMsg, strict fromJson validation (§4)
      errors.dart       # ErrorCode enum (§4.7)
    auth/
      token_verifier.dart        # interface: Future<AuthedUser> verify(String token)
      firebase_verifier.dart     # §7
      dev_verifier.dart          # "dev:<uid>:<name>" tokens, local only
    room/
      registry.dart     # code -> roomId, roomId -> RoomActor, uid -> roomId; create/load/evict
      room_actor.dart   # single-writer mailbox; lobby + match logic; timers (§3)
      room_model.dart   # Room snapshot (seats, host, status, match, dedupe) + toJson/fromJson
      events.dart       # publicEvents(prev, action, next) -> List<PublicEvent>  (§4.6, no-leak tested)
      codes.dart        # 6-digit code generation (Random.secure) and reservation
    bots/
      bot_pool.dart     # worker isolates, job queue, 3 s budget, fallback (§6)
    store/
      room_store.dart   # interface: load, create, commit(snapshot, precondition), acquireLease, releaseLease, deleteExpired
      memory_store.dart # tests and local dev; injectable failures and latency
      firestore_store.dart
    net/
      connection.dart   # one per socket: auth state, rate limiter, send queue, ping
      rate_limit.dart   # token buckets (§8.2)
    ops/log.dart        # structured JSON logs (§10.1)
  test/ ...             # §9
  Dockerfile            # built from the repo root (needs ../packages/engine_29)
  cloudbuild.yaml
```

The engine stays unchanged. Two optional engine helpers would make life easier but are not required:
- `SeatView.fromJson`, so a bot worker could take a view instead of the full state.
- `SeatView.presentCompletedTrick`, which app.md A1 already plans on the client.

---

## 3. Rooms

### 3.1 Room model (in memory, mirrored in Firestore `rooms/{roomId}`)

| Field | Type | Notes |
|---|---|---|
| `roomId` | string | `r_` + 20 random base32 chars. Never guessable. Used for resume. |
| `code` | string | 6 digits, unique among open rooms. Freed when the room closes. |
| `status` | `lobby` / `playing` / `closed` | After a match ends the room goes back to `lobby` (the post-match lobby, §3.2). |
| `hostUid` | string | |
| `seats[4]` | `{kind: empty/human/bot, uid?, name?, playerId?, joinedAt?, ready, connected, control: human/bot, away, leftMatch}` | `playerId` is a short room-scoped ID (`p1`…). Other players' Firebase uids are **never** sent to clients. |
| `botDifficulty` | `easy` / `hard` | Easy uses `MediumBot` for all bot seats. Hard uses `HardBot`. |
| `match` | `{state: MatchState.toJson(), matchNo, startedAt}` or null | The full state is **server only**. |
| `dedupe` | map `seat:actionId -> {result, code?, version}` | Accepted results only, last 32 per seat (§3.3). |
| `teamWins` | `[int, int]` | Matches won in this room, for the rematch screen. |
| `createdAt`, `updatedAt`, `expireAt` | timestamps | `expireAt` drives a Firestore TTL policy (§3.6). |
| `lease` | `{owner: instanceId, until: ts}` | §3.4. |

Other Firestore documents:
- `codes/{code}` → `{roomId, expireAt}`. Created with an "exists = false" precondition, so a code collision is retried.
- `memberships/{uid}` → `{roomId, expireAt}`. Lets a client that lost its local `ActiveRoom` find its room again.
- `rooms/{roomId}/hands/{matchNo-handNo}` → the raw action log for that hand. Written once at hand end, for debugging and disputes. Server only.

Firestore security rules **deny all client access** to `rooms`, `codes`, `memberships` and their subcollections. Only the server's service account (`roles/datastore.user`) touches them.

### 3.2 Lifecycle

```
createRoom ──► LOBBY ──start──► PLAYING ──matchEnd──► LOBBY (post-match: rematch) ──start──► PLAYING …
                 │                 │                     │
                 └───── all humans gone / expiry / host closes ──────► CLOSED (code freed, TTL delete)
```

| Step | Rules |
|---|---|
| **Create** | The host sends `createRoom{botDifficulty, seat?}`. The server makes `roomId` and a code (`Random.secure`, 6 digits, retried until unique). The host sits at their chosen seat (default S=0). Limit: **one open room per uid** (an existing one is returned) and **5 creates per uid per hour**. |
| **Join** | `joinRoom{code, seat?}` takes the requested empty seat. With none requested, the order is: the host's partner seat first if empty, then other empty seats. Seats 0 and 2 are team NS; 1 and 3 are team EW (`Seats.team`). Only allowed in `lobby`. During `playing` a new uid gets `room_in_progress`; a uid already seated is treated as a resume. A full room gives `room_full`. |
| **Lobby** | `sit{seat}` moves yourself to an empty seat. The host can `swap{a,b}` (any two seats, which also swaps teams), `kick{playerId}` and `setBots{botDifficulty}`. Each human toggles `ready{ready}`. The host counts as ready. |
| **Start** | Host only. Needs every seated human `ready` and connected. Empty seats become bots of `botDifficulty`. The server creates `Engine.newMatch(matchSeed: secure random 32-bit, firstDealer: random 0–3)`, sets status `playing` and commits. The seed never leaves the server (`SeatView` hides it). |
| **Play** | `action` messages go through the actor (§3.3). Bots and timers use the same path. |
| **Hand end** | The engine deals the next hand at once and keeps `lastHandResult`. The server enforces a **hand pause**: no bot move and no turn timer until every connected human sends `handAck{handNumber}` (the pause then ends early), or **15 s** pass, whichever comes first. |
| **Match end** | `phase == matchEnd`: `teamWins` is updated and status goes back to `lobby` with the same seats. All `ready` flags reset, except that bots stay bots. Each human sees results plus [Rematch] (sends `ready{true}`) or [Leave]. The host's `start` begins the next match with a fresh seed and `firstDealer` rotated by 1. |
| **Leave** | `leave`. In the lobby the seat empties. During play the seat becomes a bot for the rest of the match (`leftMatch=true`), and that uid **cannot** reclaim it. This is different from a disconnect. If the host leaves, see §5.4. |
| **Close** | Any of: no seated human connected for **15 min** (lobby or playing); a post-match lobby idle for **15 min**; room age over **12 h**; the last human leaves. On close: send `roomClosed{reason}`, close sockets, free the code, set `status=closed`, `expireAt = now + 24 h`. |

### 3.3 The room actor: single writer, atomic commit, idempotency

Each room is a `RoomActor` with a FIFO **mailbox**. All inputs become commands processed **one at a time, awaited to completion**, including the Firestore write: client messages, bot results, timer fires, connects and disconnects. Dart's single thread alone is not enough, because `await store.commit()` yields. The explicit queue is what makes the room single-writer.

`ActionCmd{seat, actionId, expectedVersion, move, source: human|bot|timeout}` is processed as follows:

1. **Seat comes from the connection**, never from the client. The server looks up the uid's seat. If that seat is currently bot-controlled, a human action gets `seat_bot_controlled`, and a bot or timeout action for a human-controlled seat is dropped.
2. **Dedupe first:** if `dedupe[seat:actionId]` exists, or the in-memory rejected-result cache (LRU of 64) does, reply with the **stored** result and `duplicate: true`, then send a fresh `state`. Nothing is applied.
3. **Validate** (§8.3) and run `Engine.apply(state, GameAction(seat, move, actionId, expectedVersion))`.
   - **Rejected** (`wrongVersion`→`stale_version`, `notYourTurn`→`not_your_turn`, `illegalMove`→`illegal_move`, `matchOver`→`match_over`): cache it in memory, send `actionResult{accepted:false, code}`, then send that client its current `state`. Nothing is written to Firestore.
   - **Accepted:** build `next = room.copy(match.state = s', dedupe += {seat:actionId → accepted @ v'})`. Then **commit**: `store.commit(next, precondition: updateTime == lastUpdateTime)`. This is a single Firestore `documents.commit` with `currentDocument.updateTime`, so it costs one write and no read.
     - Success: swap in `next`, store the new `updateTime`, broadcast (§4.5), then reschedule timers and bots.
     - Precondition failed: another instance owns the room. Drop the room from memory, send `error{room_moved}` to its sockets and close them with code 4001. Clients reconnect and land on the owner.
     - Transient error: retry up to 3 times within 3 s total. If it still fails, send `actionResult{accepted:false, code: storage_unavailable, retryable:true}`. State is unchanged, so the client's resend with the same `actionId` is safe.
4. Bot actions use `actionId = "bot-<version>"` and timeout actions use `"to-<version>"`, so a re-fired timer cannot double-apply.

What this guarantees:
- **Exactly one action is accepted per version.** Everything is serialized, and the engine rejects anything with a stale `expectedVersion`.
- **A move is persisted before anyone sees it.** State, version and dedupe entry are written in one document, which is the atomic commit PLAN.md §5 asks for.
- **An identical retry returns the original outcome** (accepted or rejected) and is never re-applied. Accepted outcomes survive restarts because they are persisted. Rejected outcomes are cached in memory only. If that cache is lost, a re-evaluated retry is rejected again anyway, because its `expectedVersion` is stale or the move is still illegal.

Lobby commands (`sit`, `swap`, `start`, …) go through the same mailbox and are persisted with the same conditional commit.

### 3.4 Lease (several instances, restarts)

- On load, the actor takes the lease in a Firestore transaction. It succeeds if `lease.until < now` or `lease.owner == me`. It then sets `{owner: instanceId, until: now+30 s}`, and a renew timer runs every 10 s.
- On SIGTERM: send `serverRestarting{retryAfterMs: 1000}`, release all leases (`until = 0`), close sockets with code 1012.
- If a new instance gets a client for a room whose lease is still live elsewhere, it waits up to 2 × 1 s and retries. If the lease is still held, it replies `error{room_busy, retryable}`, and the client backs off and reconnects. Session affinity usually puts the client back on the owner anyway.
- **Safety does not depend on the lease.** The lease prevents two instances from both working on a room. The `updateTime` precondition is what guarantees that two of them can never both commit.

### 3.5 Loading a room on a fresh instance

`hello{roomId}` or `joinRoom{code}` for a room that is not in memory runs:
1. Load from the store.
2. Take the lease.
3. `MatchState.fromJson` and dedupe from the document.
4. Every seat starts `connected=false`. Each seat's disconnect grace starts now, so returning players don't lose seats to an instance restart.
5. Restart timers from the current state: the turn timer starts fresh at 30 s; a bot on turn is scheduled.

### 3.6 Expiry and cleanup

- In memory, a sweep every 60 s applies the close rules in §3.2 and evicts closed rooms.
- In Firestore, **TTL policies** on `rooms.expireAt`, `codes.expireAt` and `memberships.expireAt` delete old documents for free (24 h after close). An open room keeps `expireAt = now + 24 h`, refreshed at most once an hour, so crashed rooms also disappear.
- Codes are reused only after their `codes/{code}` document is gone or points to a closed room.

---

## 4. Protocol (v1)

### 4.1 Framing

- WebSocket at `wss://<service>/ws`. UTF-8 JSON text frames only (binary frames close the socket with 1003). Maximum frame size **8 KB** inbound (close 1009).
- Every message is an object with `"t"` (the type). Requests may carry `"rid"` (a client request ID, string of at most 36 chars). The direct reply echoes it as `"re"`.
- Unknown `t` from the client gives `error{bad_request}`. Unknown fields are ignored. The client ignores unknown `t` values from the server (app.md §4.4).
- Times are server epoch milliseconds. Every `state` carries `serverNow` so clients can compute the clock offset.
- `hello` must be the first message and arrive within **10 s**, otherwise close 4000.

### 4.2 Client → server

| `t` | Fields (all required unless `?`) | When / who | Reply |
|---|---|---|---|
| `hello` | `protocol:int (=1)`, `token:string` (Firebase ID token), `appVersion:string` (e.g. `"1.4.0+12"`), `name:string` (2–16 chars), `roomId?:string`, `lastVersion?:int` | First message on every (re)connect | `welcome`, then `room` + `state` if in a room; or `error` |
| `createRoom` | `botDifficulty:"easy"|"hard"`, `seat?:0-3` | Not in an open room | `room` |
| `joinRoom` | `code:"^[0-9]{6}$"`, `seat?:0-3` | Not in an open room | `room` (+ `state` if resuming a match) |
| `sit` | `seat:0-3` | Lobby; target seat empty | `room` broadcast |
| `swap` | `a:0-3`, `b:0-3` | Lobby, host | `room` broadcast |
| `kick` | `playerId:string` | Lobby, host (not themselves) | `room` broadcast; the kicked client gets `kicked` |
| `setBots` | `botDifficulty` | Lobby, host | `room` broadcast |
| `ready` | `ready:bool` | Lobby (also used as the post-match rematch vote) | `room` broadcast |
| `start` | `botForAbsent?:bool` (optional). With `true`, offline seated friends don't block the start: a bot plays each such seat and the friend takes it back at the next trick boundary after reconnecting. A connected friend who isn't ready still blocks. | Lobby, host | `room` + `state` broadcast |
| `action` | `actionId:string` (UUID v4, at most 64 chars), `expectedVersion:int`, `move:Move JSON` (engine `Move.toJson`, e.g. `{"type":"playCard","card":"JH"}`) | Playing, your turn, your seat human-controlled | `actionResult` (+ `state` broadcast if accepted) |
| `handAck` | `handNumber:int` | Playing, after a hand ends | none (ends the hand pause early) |
| `reclaimSeat` | (none) | Playing, your seat is bot-controlled because of a timeout or disconnect (not `leftMatch`) | `room` broadcast; control returns at the trick boundary |
| `skipVote` | `accept:bool` | Playing, `canSkip` true (§5.6) | `state` broadcast |
| `leave` | (none) | Any | `left`, then socket closed by the client |
| `ping` | `ts:int` (client clock) | Every 10 s | `pong` |

Poker rooms (protocol v1 additions, all optional for 29 clients): `hello.games`, `createRoom.game` / `createRoom.seats`, `setSeats`, `pokerAction`, seats up to 9 in `sit` / `swap` / `joinRoom` / `createRoom.seat`. See **§13**.

### 4.3 Server → client

| `t` | Fields | Notes |
|---|---|---|
| `welcome` | `re?`, `uid`, `name`, `serverNow`, `protocol:1`, `roomId?` | `roomId` is set if the uid has an open room (from `memberships`) |
| `room` | `roomId`, `code`, `status`, `hostPlayerId`, `botDifficulty`, `you:{playerId, seat}`, `seats:[{seat, kind, playerId?, name?, ready, connected, control:"human"|"bot", away, leftMatch}]`, `teamWins:[int,int]`, `matchNo` | Sent on every lobby or seat change, and on connect |
| `state` | `roomId`, `stateVersion`, `view` (= `Engine.viewFor(state, mySeat).toJson()`), `legal:[Move JSON]` (empty unless it is your turn **and** your seat is human-controlled), `turnSeat?`, `turnDeadline?` (epoch ms; null for bots or during pauses), `pauseUntil?`, `serverNow`, `canSkip:bool`, `skip?:{votes:[seat], needed:[seat]}`, `seats:[{seat, control, connected, away}]`, `events:[PublicEvent]` (events since the previous version, at most 20) | Sent per seat after each accepted action and on resync. The `events` of the last action replace app.md's `lastEvent`. |
| `actionResult` | `re?`, `actionId`, `accepted:bool`, `duplicate:bool`, `code?` (§4.7), `stateVersion` (current) | Always followed by a `state` when rejected or duplicate |
| `error` | `re?`, `code`, `message` (English, for logs), `retryable:bool`, `retryAfterMs?`, `minAppVersion?` | |
| `pong` | `ts` (echo), `serverNow` | |
| `kicked` | (none) | The socket closes after it |
| `left` | (none) | |
| `roomClosed` | `reason: "idle"|"expired"|"hostClosed"|"empty"` | |
| `serverRestarting` | `retryAfterMs` | Reconnect after the delay (with jitter) |

Poker rooms add `room.game`, `room.seatCount`, `seats[].wins` and the `pokerState` message (it replaces `state` there). `room.game` and `room.seatCount` are sent for 29 rooms too (`"29"`, `4`). See **§13**.

### 4.4 What each client receives (privacy)

- Only `Engine.viewFor(state, seat)` is ever serialized for a client. **No code path serializes `MatchState` to a socket.** A protocol test enforces this (§9.2). The `Connection.send` API only takes `ServerMsg` types, and none of them holds a `MatchState`.
- `legal` comes from `Engine.legalActions(state, seat)` for the client's own seat only.
- Public events are built by a whitelist function (§4.6), never by dumping the action.
- `room.seats` carries names and room-scoped `playerId`s, never uids or tokens.

### 4.5 Broadcast after a commit

For each seated, connected human, send `state` (their own view plus legal) with `events`. Bot seats get nothing. The order is: the actor's commit completes → `actionResult` to the sender → `state` to all four (the sender included). Messages to one socket keep their order because there is a single send queue per connection.

### 4.6 Public events (whitelist)

`events: [{v: stateVersion, kind, seat?, ...}]` is derived from `(prev, action, next)`:

| Move / transition | Event | Fields |
|---|---|---|
| `bid` / `pass` | `bid` / `pass` | `seat`, `value?` |
| `chooseTrump` | `trumpChosen` | `seat` only. **The choice is never included.** |
| `double` / `noDouble` / `redouble` / `noRedouble` | same name | `seat` |
| `playCard` | `cardPlayed` | `seat`, `card`, `fromFaceDown:bool` (a forced 7th-card reveal is public once played) |
| a trick completes | `trickWon` | `winner`, `points`, `trickNumber` |
| `callReveal`, or a forced reveal | `trumpRevealed` | `by`, `card` (= `revealedTrumpCard`), `forced` |
| `claimPair` | `pairClaimed` | `seat` |
| hand scored or thrown in | `handEnded` | `handNumber`, `result` (= `next.lastHandResult.toJson()`; public at that point by the view's rules) |
| match end | `matchEnded` | `winnerTeam`, `scores` |
| room events (in `room`/`state`) | `seatBot`, `seatReclaimed`, `playerLeft`, `hostChanged`, `disconnected`, `reconnected` | `seat` |

UI strings such as "West revealed trump" are built by the client from these events. A no-leak test (§9.1) checks that every event field can be derived from **each** seat's post-action `SeatView` plus the previous one.

### 4.7 Error and reject codes

| Code | Meaning | Retryable |
|---|---|---|
| `bad_request` | Malformed JSON, missing or invalid field, unknown `t` | no |
| `unauthenticated` | Token missing, bad signature, wrong project | no (get a new token) |
| `token_expired` | `exp` passed | yes (refresh the token, reconnect) |
| `upgrade_required` | `protocol` ≠ 1 or `appVersion` < min (`minAppVersion` given) | no |
| `rate_limited` | §8.2 (`retryAfterMs` given) | yes |
| `room_not_found` | Bad code or `roomId`, or the room is closed (same reply for both, to avoid an oracle) | no |
| `room_full` / `room_in_progress` | Join refused | no |
| `already_in_room` | createRoom/joinRoom while seated elsewhere (the reply includes `roomId`) | no |
| `not_host` / `not_in_room` / `seat_taken` / `not_ready` | Lobby command refused | no |
| `stale_version` / `not_your_turn` / `illegal_move` / `match_over` | Engine `Rejected` codes | no (resync) |
| `seat_bot_controlled` | Your seat is with the bot; send `reclaimSeat` | no |
| `room_moved` / `room_busy` | Another instance owns the room | yes |
| `storage_unavailable` | Firestore commit failed after retries | yes (same `actionId`) |
| `server_full` | Room or connection cap reached (§8.2) | yes |
| `internal` | Bug (logged with a correlation ID) | yes |

### 4.8 Example

```json
→ {"t":"action","rid":"7","actionId":"5f0c…","expectedVersion":41,"move":{"type":"playCard","card":"JH"}}
← {"t":"actionResult","re":"7","actionId":"5f0c…","accepted":true,"duplicate":false,"stateVersion":42}
← {"t":"state","roomId":"r_…","stateVersion":42,"view":{…SeatView…},"legal":[],"turnSeat":1,
   "turnDeadline":1733300030000,"serverNow":1733300000123,"canSkip":false,
   "seats":[{"seat":0,"control":"human","connected":true,"away":false},…],
   "events":[{"v":42,"kind":"cardPlayed","seat":0,"card":"JH","fromFaceDown":false}]}
```

### 4.9 Mapping from app.md §4.3 (provisional) to final names

| app.md | Final | Why |
|---|---|---|
| `hello{roomCode?}` | `hello{roomId?}` + `name` | Resuming by the unguessable `roomId`; the code is only for joining |
| `kick{uid}` | `kick{playerId}` | Uids are not shared |
| `ready{handNumber}` | `handAck{handNumber}` | `ready` is the lobby flag |
| `rematchVote` | `ready{true}` in the post-match lobby | One mechanism |
| `leaveRoom` | `leave` | |
| `lobby{…}` | `room{…}` | Also sent while playing (seat control and connection changes) |
| `state.lastEvent` | `state.events[]` (the last one is the action's own event) | Several events per action (card, trick, reveal, hand end) |
| `actionResult.outcome` | `accepted:bool` + `duplicate` + `code` | |
| `stale_version` and others | unchanged (snake_case) | |

---

## 5. Disconnects, timers, takeover, host migration

### 5.1 Parameters (in `config.dart`, overridable by env for tests)

| Name | Default | Meaning |
|---|---|---|
| `turnTimeout` | 30 s (auction, doubling, play); 45 s (trump choice) | Human on turn and connected |
| `disconnectGrace` | 60 s | After this, the seat goes to the bot until reclaimed |
| `awayAfterTimeouts` | 2 in a row | The seat is marked `away`, and the bot plays it at bot speed until `reclaimSeat` |
| `botDelay` | 700 ms (+0–300 ms jitter) | Pacing so humans can follow |
| `trickHold` | 1,200 ms after the 4th card | Matches the client's collect animation (app.md §4.6) |
| `revealPause` | 1,200 ms after a reveal before the next bot move | app.md §4.6 |
| `handPause` | until all `handAck`s, maximum 15 s (`HAND_PAUSE_MS`) | §3.2 |
| `roomIdleClose` | 15 min with no connected human | §3.2 |

### 5.2 Disconnect and reconnect

| Event | Server behaviour |
|---|---|
| Socket closes or 2 pings are missed (30 s with no inbound frame) | `connected=false`, broadcast `room`. If it is their turn, the **normal turn timer keeps running**. Start the grace timer. |
| Turn timer fires (connected or not) | Enqueue a `timeout` action. The bot of the room's difficulty picks the move for that seat, and it goes through the normal commit with `actionId "to-<v>"`. This counts toward `awayAfterTimeouts`. |
| Grace expires | `control=bot`, broadcast `seatBot`. Bots play that seat with normal pacing. |
| Reconnect (`hello` with a valid token whose uid is seated, before or after grace) | Replace the old socket, since the newest connection wins (the old one gets close 4002). Send `welcome`, `room`, `state`. Within grace, control was never lost. After grace, it is a **pending reclaim**. |
| `reclaimSeat`, or a reconnect after the seat went to the bot | Control returns at the **next trick boundary**: when `currentTrick` is empty, before the next card or auction move. If the seat is on turn at that moment, its timer starts fresh. Bot jobs already queued for that seat are discarded when they return (the seat is no longer bot-controlled, or the version moved). Broadcast `seatReclaimed`. |
| A player sends any `action` while `away` but still human-controlled | Accepted normally, and `away` clears. |
| All seated humans disconnected | **The room pauses**: no bot moves, no timers, so no CPU is spent on games nobody watches. The 15-min close timer starts. |

### 5.3 Race: human move against a timeout or bot move

Both arrive in the mailbox with `expectedVersion = v`. Whichever is processed first commits `v+1`. The second gets `stale_version` from the engine (bot or timeout results are silently dropped). The human then receives `actionResult{stale_version}` and a `state`, which the UI shows as "The table changed" (app.md §4.5). Tests in §9 cover this at the exact same tick.

### 5.4 Host migration

- The host's powers are lobby-only: `start`, `swap`, `kick`, `setBots`.
- If the host **leaves** or is **kicked out by expiry**: the new host is the connected human with the earliest `joinedAt`, otherwise the earliest-joined seated human. If no human is seated, the room closes. Broadcast `hostChanged`.
- If the host merely **disconnects** in the lobby for more than 60 s, the same migration happens. The old host keeps their seat and can still play.

### 5.5 Kicks and abuse

- A kicked uid cannot rejoin that room (an in-memory and persisted `bannedUids` list on the room).
- There is no kicking during play. A troublesome player can be outlasted: the room's humans `leave` and create a new room.

### 5.6 Skip (RULES.md §10) online

- When `Engine.canSkip(state)` is true, `state.canSkip=true`. A human sends `skipVote{accept:true}`.
- When **every connected, human-controlled seat** has accepted (bots always accept), the actor runs the rest of the hand with `MediumBot` for all seats. There is no pacing delay, each action goes through the normal commit, and the events are batched into one `state` per trick.
- Votes reset when the hand ends or when any vote is `accept:false`.

---

## 6. Bots on the server

- **Selection:** Easy = `MediumBot()` for every bot seat. Hard = `HardBot()`, the app default. Deterministic randomness comes from `botRng(matchSeed, stateVersion, seat)` via `botAction(state, bot)`, so a room restored after a restart makes the same choices.
- **Isolate pool:** `max(1, cpus)` long-lived worker isolates (1 on a 1-vCPU instance). The main isolate does only I/O, actors and Firestore.
  - A job is `{jobId, roomId, version, seat, difficulty, stateJson}`. The worker runs `MatchState.fromJson`, then `botAction`, and returns `move.toJson()`.
  - Jobs are FIFO with **per-room fairness**: at most 1 in-flight job per room.
- **Budget:** HardBot measured 10.8–12.6 ms mean and up to about 180 ms worst case per decision on desktop JIT (HANDOFF.md). AOT on Cloud Run should be similar.
  - Deadline **3 s** per job. On timeout, kill and respawn the worker, and compute a `MediumBot` move on the main isolate instead (sub-millisecond).
  - Results are applied only if the room's version and seat control are unchanged.
- **Load shedding:** if the pool queue is longer than 40 jobs, new Hard jobs use `MediumBot` until the queue is under 20. A `bot_degraded` counter is logged.
- **Anti-abuse:** every room needs at least one human, and bots never move while no human is connected (§5.2). There is one open room per uid, 5 creates per uid per hour, and a maximum of **200 open rooms per instance** (`server_full` beyond that).

---

## 7. Authentication (Firebase Anonymous Auth)

The client signs in anonymously (FlutterFire `signInAnonymously`) and sends `getIdToken()` in `hello`. On every reconnect it sends a fresh token. Anonymous sign-in is free and keeps its uid until the app data is cleared.

`FirebaseVerifier.verify(token)` follows the [Firebase rules for third-party JWT libraries](https://firebase.google.com/docs/auth/admin/verify-id-tokens):

1. Decode the header. Require `alg == "RS256"` and a `kid` present in the key set.
2. Key set: GET `https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com`. This is a map `kid -> PEM cert`. Cache it for the `Cache-Control: max-age`. Refetch on an unknown `kid`, at most once a minute. Parse with `RSAPublicKey.cert(pem)` from `dart_jsonwebtoken`.
3. Verify the signature, then check the claims, allowing 60 s of clock skew:
   - `exp > now` and `iat <= now`
   - `aud == FIREBASE_PROJECT_ID` and `iss == "https://securetoken.google.com/" + FIREBASE_PROJECT_ID`
   - `sub` is non-empty with at most 128 chars, and `auth_time <= now`
4. The result is `AuthedUser{uid: sub, provider: firebase.sign_in_provider}`. Any provider is accepted, so a later link to Google keeps the uid.

Notes:
- The token is checked **once per socket**. ID tokens last 1 h and Cloud Run cuts sockets at 60 min, so a socket never outlives its token by much. No mid-socket re-auth is needed.
- Display name: from `hello.name`, sanitized (§8.3) and stored per seat. It is not unique. Duplicates in a room get " (2)" appended.
- **Dev mode** (`AUTH_MODE=dev`, refused when `K_SERVICE` is set, i.e. on Cloud Run): token `dev:<uid>` is accepted as is. It is used by tests and the local emulator. As an alternative, the Firebase Auth Emulator's unsigned tokens can be accepted with `AUTH_MODE=emulator`, which is also local only.
- Tokens are never logged or stored. Display names are not secrets.

---

## 8. Security and privacy

### 8.1 Hidden information

| Risk | Control |
|---|---|
| Full state reaching a client | Only `SeatView.toJson()` per seat. `ServerMsg` types cannot carry a `MatchState`. Privacy test: for every message to seat X across full matches, no card from another seat's hand or the deck appears unless it is public (played, or the revealed trump card), and `trumpChoice`/`trumpSuit` stay null for non-bidders before the reveal. |
| Event leaks (for example, the trump choice) | Whitelisted events (§4.6) plus a derivability test. |
| Timing side channels (the bidder's choice) | The trump-choice turn uses the same timer and bot pacing for everyone. Bot think time is padded to `botDelay`, so a slow HardBot decision cannot reveal a hard position. |
| Seed leak, so deals could be predicted | `matchSeed` comes from `Random.secure`, is never sent, and is never logged at info level. |
| Action log | Server only (Firestore `hands` subcollection; rules deny client access). |

### 8.2 Rate limits (token buckets, per connection unless stated)

| What | Limit | On breach |
|---|---|---|
| All inbound messages | 10/s, burst 30 | `rate_limited`. Close 4008 after 3 breaches in a minute. |
| `action` | 4/s, burst 8 | `rate_limited` |
| `createRoom` | 5 per uid per hour | `rate_limited` |
| `joinRoom` | 10 per uid per minute **and** 30 per IP per minute (IP = first `X-Forwarded-For` entry) | `rate_limited` |
| Failed joins (bad code) | After 5 in a row per uid or IP: a lockout of 60 s that doubles each time, up to 1 h | `rate_limited{retryAfterMs}` |
| `hello` | 1 per socket. New sockets: 20 per IP per minute | Close 4008 |
| Connections | 1,000 per instance (Cloud Run), and 3 sockets per uid at once (the newest kept, §5.2) | `server_full` |
| Unauthenticated socket | 10 s to send `hello` | Close 4000 |
| Idle authenticated socket not in a room | 5 min | Close 4003 (saves money, §10.4) |

**Brute-forcing the code:** the code space is 10⁶, and there are at most 200 open rooms, so a random guess hits with probability about 2×10⁻⁴. At 30 tries per IP per minute with lockouts, an attacker on one IP gets about 5 tries per few minutes, and on average needs thousands of IPs per hour to find any room. The damage is also limited:
- Join works only in `lobby`.
- The host sees the joiner and can `kick` (which also bans that uid).
- `room_not_found` is the same reply for bad and closed codes.

### 8.3 Input validation

- Strict schemas per `t`: types, ranges (`seat` 0–3), `code` against `^[0-9]{6}$`, `actionId` against `^[A-Za-z0-9-]{8,64}$`, `expectedVersion` 0 ≤ v ≤ 10⁶.
- `move` must parse with `Move.fromJson`. `FormatException` becomes `bad_request`. The move must also be in `Engine.legalActions` (the engine checks this again).
- Name: trim, NFC-normalize, strip control and bidi-override characters, 2–16 characters, letters, digits, spaces and Bengali script (matches app.md §1). Otherwise use "Player NNNN".
- The JSON depth is limited to 8, and frames are capped at 8 KB.
- The server never trusts client-sent seat, version or uid fields beyond the checks above.

---

## 9. Testing plan

All tests are pure Dart (`dart test` in `server/`) with `FakeClock`, `MemoryStore` (injectable latency and failures) and a synchronous `FakeBotPool` unless noted.

### 9.1 Unit: room actor and helpers

| Test | Asserts |
|---|---|
| Lobby flow | create → code is 6 digits and unique; join auto-seat order; `sit`/`swap` (teams follow seats); `kick` and its ban; `ready`/`start` rules; `not_host` paths |
| Start | Empty seats become bots of the chosen difficulty; seed and dealer come from a secure RNG (injectable); status `playing`; version 0 committed |
| Accepted action | Version +1; one store commit containing state, version and dedupe together; `actionResult` precedes `state`; each seat gets its own view |
| Duplicate `actionId` | Second send: `duplicate:true`, the same result, no second commit (the store commit count is unchanged). Also after an actor reload from the store (the persisted dedupe is used). |
| Stale `expectedVersion` | `stale_version` plus a resync `state`; no commit |
| Not your turn / illegal / match over / bot-controlled seat | Correct codes; no commit |
| Commit failure | Transient: retried, then `storage_unavailable`, state unchanged, and a resend with the same ID succeeds once the store recovers. Precondition: the room is evicted and its sockets get `room_moved`. |
| Timers | Turn timeout → bot move with `to-<v>`; 2 timeouts → `away`; grace → `seatBot`; reclaim waits for the trick boundary; the hand pause ends early when every connected human has sent `handAck`; the room pauses when all humans are gone; idle close after 15 min |
| Race at the same tick | Human action and timeout enqueued at the same FakeClock instant, in both orders: exactly one commit for `v+1`; the other gets `stale_version` or is dropped |
| Host migration | Leave or disconnect in the lobby → earliest-joined human; last human leaves → closed |
| Public events | For a few hundred seeded bot matches: each event field is derivable from the views (no-leak); `trumpChosen` has no choice field; `cardPlayed.fromFaceDown` is correct |
| Token verifier | Fixed test keys: good token; bad `alg`/`kid`/signature; wrong `aud`/`iss`; expired; future `iat`; empty `sub`; key-cache refresh on an unknown `kid` |
| Rate limits and validation | Each limit in §8.2; each schema rule in §8.3 |
| Bot pool | Determinism (same state gives the same move as `botAction`); timeout gives the fallback and a respawned worker; stale results dropped; load shedding |

### 9.2 Protocol tests (real `HttpServer` on port 0, `web_socket_channel` clients, dev auth)

- `hello` handshake, version gate (`upgrade_required`), 10-s `hello` deadline, and an 8-KB frame (close 1009).
- **Privacy scan:** record every frame each client receives during 20 full matches (4 bot-driven clients). Check the §8.1 privacy assertion, and assert that no frame contains the keys `hands`, `deck` or `matchSeed`.

### 9.3 Four-client integration (local, in process)

A harness starts the server with `MemoryStore`. Four `SimClient`s connect; each plays a seeded random legal move from its own `legal` list, sometimes waits until its timeout, and resends with the same `actionId` with probability 0.1.
1. A full match to `matchEnd`, then a rematch, then `leave` by all → room closed.
2. **Forced socket drops:** a small TCP proxy between clients and server (`ServerSocket` piping to the server) can sever any client's connection at random moments, including between `action` and `actionResult`. Check that the client reconnects with `hello{roomId}`, resends its pending action, and that the final per-seat action count shows no double-apply.
3. **Drop longer than grace:** the bot takes over, then the player reconnects and reclaims at the trick boundary. The scores still sum correctly.
4. **Server restart:** stop server A mid-match (SIGTERM path) and start server B on the **same** `MemoryStore`. The clients resume, the version continues, and the dedupe works across the restart.
5. **Two instances at once:** A and B share the store, and both get a command for the same room. Only one commit wins; the other gets `room_moved`. The match completes.
6. **Load:** 100 rooms × 4 SimClients with Hard bots in 2 seats. Log the p50/p99 commit latency and event-loop lag. Targets: p99 under 50 ms with MemoryStore, and no `bot_degraded` on 1 vCPU at 50 rooms.

### 9.4 Firestore emulator tests

Run the `FirestoreStore` contract tests (the same suite as `MemoryStore`) against `firebase emulators:start --only firestore`, using the `FIRESTORE_EMULATOR_HOST` override on the `googleapis` root URL. These cover:
- conditional commit success and precondition failure;
- lease acquire, steal after expiry, and release;
- code reservation collisions.

### 9.5 Repeat on Cloud Run (staging service `cardgame-server-staging`)

- The same SimClient harness runs on this PC against `wss://…run.app/ws`. It uses real anonymous tokens from the Identity Toolkit REST `accounts:signUp` endpoint (`returnSecureToken: true`, with the web API key) and `AUTH_MODE=firebase`.
- **Force the 60-min cut quickly:** deploy staging with `--timeout 300`, so every socket is cut at 5 minutes, and play 3 full matches. No double-apply and no lost moves are allowed.
- **Redeploy mid-match** (`gcloud run deploy` of the same image with a new env var). This exercises SIGTERM, lease release and resume on the new revision.
- Forced drops via the proxy, the duplicate-send storm, and the human-against-timeout race at `turnTimeout=3s`.
- Then the Android emulator, and two phones over mobile data, with the real app (app.md §8.3).

---

## 10. Local development and operations

### 10.1 Logging and metrics

- One JSON line per event on stdout: `{"severity":"INFO","msg":"commit","roomId":"r_…","v":42,"seat":0,"src":"human","ms":18,"logging.googleapis.com/trace":…}`. Cloud Logging parses `severity` and `message` automatically.
- Logged: connect/disconnect (uid **hashed**), room create/start/close, commit latency, rejections by code, rate-limit hits, bot latency and fallbacks, lease events.
- Never logged: tokens, hands, `matchSeed`, full state. On `internal` errors, a redacted snapshot (`version`, `phase`, `turn`) is logged.
- Log-based metrics: `rooms_open`, `sockets_open` (gauge, logged every 60 s), `commit_ms` (distribution), `reject_count{code}`, `bot_fallback_count`. Alert on `internal` > 0 per 5 min.

### 10.2 Health

- `GET /healthz` returns 200 if the process is alive (liveness probe).
- `GET /readyz` returns 200 if the store answered within 2 s in the last 30 s (the startup probe). This keeps Cloud Run from routing to an instance that cannot commit.
- `GET /` returns 404 (no information leak). There is no admin endpoint in v1.

### 10.3 Shutdown (SIGTERM, 10 s budget)

1. Stop accepting sockets.
2. Let each actor finish its current command (at most 3 s).
3. Send `serverRestarting{retryAfterMs:1000}`.
4. Release leases.
5. Close sockets with 1012.
6. Exit.

All accepted actions are already persisted, so nothing needs flushing.

### 10.4 Running on this Windows PC with the Android emulator

```powershell
cd C:\Users\soumy\Desktop\CardGame\server
C:\src\flutter\bin\dart.bat pub get
$env:PORT="8080"; $env:STORE="memory"; $env:AUTH_MODE="dev"
C:\src\flutter\bin\dart.bat run bin/server.dart      # listens on 0.0.0.0:8080
```

- **Android emulator:** the app uses `--dart-define=SERVER_URL=ws://10.0.2.2:8080/ws`. `10.0.2.2` is the emulator's alias for the host's loopback.
- **Physical phone over USB:** run `adb reverse tcp:8080 tcp:8080`, then use `ws://127.0.0.1:8080/ws`. On Wi-Fi, use the PC's LAN IP and allow `dart.exe` through Windows Defender Firewall (private networks) when prompted.
- **Cleartext `ws://`** is blocked by default on Android 9+. Add a **debug-only** `network_security_config.xml` that allows cleartext to `10.0.2.2` and `127.0.0.1` (`app/android/app/src/debug/`). Release builds use `wss://` only.
- The app in dev mode sends `token: "dev:<random-uid>"`. The server refuses dev tokens on Cloud Run.
- **Optional, closer to production:** `firebase emulators:start --only auth,firestore` (needs Node and Java), with `STORE=firestore`, `FIRESTORE_EMULATOR_HOST=localhost:8081` and `AUTH_MODE=emulator`.
- Tests: `C:\src\flutter\bin\dart.bat test` in `server/`.

### 10.5 Deploy (gcloud, from the repo root)

`server/Dockerfile`, with the build context at the repo root so `packages/engine_29` is available:

```dockerfile
FROM dart:stable AS build
WORKDIR /src
COPY packages/engine_29 packages/engine_29
COPY server server
WORKDIR /src/server
RUN dart pub get && dart compile exe bin/server.dart -o /out/server
FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /out/server /app/server
EXPOSE 8080
ENTRYPOINT ["/app/server"]
```

`server/cloudbuild.yaml` runs `docker build -f server/Dockerfile -t $_IMAGE .` and then pushes. A root `.gcloudignore` excludes `app/`, `**/build/`, `**/.dart_tool/` and `docs/`.

```bash
REGION=asia-south1; PROJECT=<project-id>
IMAGE=$REGION-docker.pkg.dev/$PROJECT/cardgame/server:$(git rev-parse --short HEAD)
gcloud builds submit --config server/cloudbuild.yaml --substitutions _IMAGE=$IMAGE .
gcloud run deploy cardgame-server --image $IMAGE --region $REGION \
  --service-account cardgame-server@$PROJECT.iam.gserviceaccount.com \
  --allow-unauthenticated --timeout 3600 --concurrency 1000 \
  --min-instances 0 --max-instances 1 --cpu 1 --memory 512Mi \
  --session-affinity --cpu-boost \
  --set-env-vars STORE=firestore,AUTH_MODE=firebase,FIREBASE_PROJECT_ID=$PROJECT,MIN_APP_VERSION=1.0.0
```

- `--allow-unauthenticated` is needed because the app authenticates in `hello`, not through Cloud Run IAM.
- Do not enable end-to-end HTTP/2, which [breaks WebSockets](https://docs.cloud.google.com/run/docs/triggering/websockets).
- Optional: map a custom domain later. The `*.run.app` URL works with `wss://`.
- **Rollback:** `gcloud run services update-traffic cardgame-server --to-revisions <prev>=100`.

**Scaling past one instance (later, not M5):** raise `--max-instances`. The lease plus `room_busy`/`room_moved` already keep it correct. To make it efficient, add room-to-instance routing, for example by storing the owner's instance URL in the lease and giving each Cloud Run revision URL its own path. Revisit only above about 150 concurrent rooms.

### 10.6 Cost estimate (instance-based billing, Tier 1, 1 vCPU / 512 MiB, min-instances 0)

| Usage | Instance-hours with any socket open per month | Cloud Run | Firestore (≈ 1 write per action, ~600–900 actions per match, plus a few per room) | Total |
|---|---|---|---|---|
| Friends testing, a few evenings | ~15–60 h → ≤ 216k vCPU-s, **inside the free 240k** | $0 | under 20k writes/day free (about 25 matches/day) | **$0** |
| Busy evenings, ~200 h | 720k vCPU-s → (720k − 240k) × $0.000018 ≈ $8.6; memory 360k GiB-s, free | ≈ $9 | 50 matches/day ≈ 40k writes → about 20k over × $0.09/100k ≈ $0.02/day | **≈ $10/month** |
| Always some socket open (730 h) | 2.63M vCPU-s → ≈ $43; memory ≈ $1.7 | ≈ $45 | 200 matches/day ≈ $4/month | **≈ $50/month** |

Small extras: Artifact Registry above 0.5 GB and Cloud Build minutes above the free allowance cost cents. Firebase Anonymous Auth is free. Firestore figures come from [Firestore pricing](https://cloud.google.com/firestore/pricing): 50k reads, 20k writes and 20k deletes free per day; $0.03 per 100k reads and $0.09 per 100k writes in the Standard edition. For comparison, Memorystore Basic 1 GB costs ≈ $0.049/GiB-h, about **$36/month** fixed ([Memorystore pricing](https://cloud.google.com/memorystore/docs/redis/pricing)).

Setting `--max-instances 1` (`setup-cost-risks.md` suggested 2) caps runaway spend. Correctness is unaffected either way (§3.4).

### 10.7 What the USER must do manually (once)

Details and screenshots are in `setup-cost-risks.md` §2.
1. Create a **Firebase project**, which also creates the GCP project, and **upgrade to Blaze** (billing). Cloud Run needs billing.
2. Set a **budget alert**: Billing → Budgets, $5 and $20 thresholds, email.
3. Firebase console:
   - Authentication → enable **Anonymous**.
   - Add the Android app (final `applicationId`) and download `google-services.json`.
   - Create a **Firestore** database in Native mode, location `asia-south1`.
   - Publish rules that deny all client access to `rooms`, `codes` and `memberships`.
4. Install the **Google Cloud CLI** on Windows, then run `gcloud auth login` and `gcloud config set project <id>`.
5. Enable the APIs: `gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com firestore.googleapis.com`.
6. Create the image repository: `gcloud artifacts repositories create cardgame --repository-format=docker --location=asia-south1`.
7. Create the service account `cardgame-server` and grant it `roles/datastore.user`.
8. Create the Firestore **TTL policies**: `gcloud firestore fields ttls update expireAt --collection-group=rooms --enable-ttl`, and the same for `codes` and `memberships`.
9. Tell Claude the project ID and web API key. The key is used only by the staging test harness, and is not a secret in Firebase's model.

---

## 11. Implementation order (each step tested before the next, per CHECKLIST.md)

| Step | Deliverable | Verified by |
|---|---|---|
| S1 | `server/` skeleton, config, `/healthz`, Dockerfile builds locally (`dart compile exe`) | Unit tests, curl |
| S2 | `protocol/messages.dart` + validation + error codes | Schema unit tests |
| S3 | `MemoryStore` + `RoomActor` lobby (create/join/sit/swap/kick/ready/start), codes, registry | §9.1 lobby tests |
| S4 | Match path: action commit, dedupe, broadcast, public events | Dedupe, stale, privacy and no-leak tests |
| S5 | Timers, disconnect/grace/reclaim, host migration, room pause and close | FakeClock tests, race tests |
| S6 | Bot pool (isolates, budget, fallback, shedding) | Bot-pool tests, load test |
| S7 | Dev auth + WebSocket server + rate limits | §9.2 protocol tests |
| S8 | Four-client harness with a drop proxy and a restart test | §9.3 |
| S9 | `FirebaseVerifier` + `FirestoreStore` + lease | Verifier unit tests, §9.4 emulator tests |
| S10 | Cloud Run staging deploy + §9.5 runs, then production deploy | CHECKLIST M5 items "Deployed on Cloud Run" and "Four-client tests … on Cloud Run" |

---

## 12. Sources

- Cloud Run WebSockets (timeout, reconnect, concurrency 1,000, cross-instance sync, billing, HTTP/2): https://docs.cloud.google.com/run/docs/triggering/websockets
- Cloud Run request timeout (max 60 min, default 5 min, 504 behaviour): https://docs.cloud.google.com/run/docs/configuring/request-timeout
- Cloud Run session affinity (best effort, cookie TTL 30 days): https://docs.cloud.google.com/run/docs/configuring/session-affinity
- Cloud Run max instances (can be briefly exceeded): https://docs.cloud.google.com/run/docs/configuring/max-instances
- Cloud Run container contract (SIGTERM, 10 s, `PORT`): https://docs.cloud.google.com/run/docs/container-contract
- Cloud Run pricing (free tier 240k vCPU-s / 450k GiB-s instance-based; $0.000018/vCPU-s): https://cloud.google.com/run/pricing
- Cloud Run locations (asia-south1 Tier 1): https://docs.cloud.google.com/run/docs/locations
- Firebase: verify ID tokens with a third-party JWT library: https://firebase.google.com/docs/auth/admin/verify-id-tokens
- Firestore pricing and free quota: https://firebase.google.com/docs/firestore/pricing, https://cloud.google.com/firestore/pricing
- Memorystore for Redis pricing: https://cloud.google.com/memorystore/docs/redis/pricing

Pricing figures were checked through search snippets on 2026-12-04, because the pricing pages did not render fully. Confirm them in the Google Cloud pricing calculator before relying on them for billing.

---

## 13. Poker rooms (protocol v1 additions, 2026-12-05)

A room carries a **game type**: `"29"` (the default) or `"poker"` (No-Limit Hold'em sit-and-go, rules in `docs/POKER-RULES.md`, engine `packages/poker_engine`). The game is fixed when the room is created. Everything below is backward compatible: a client that never sends the new fields gets exactly the old 29 behaviour, and a client that does not know `pokerState` / `game` never ends up in a poker room (see `hello.games`).

### 13.1 Client → server

| `t` / field | Type | Meaning |
|---|---|---|
| `hello.games?` | list of strings (≤ 8, each ≤ 16 chars) | Games this client can play: `["29","poker"]`. Absent = `["29"]` (every client from before poker). `joinRoom` into a poker room without `"poker"` here answers `error{upgrade_required}` (resuming a room you are already seated in is not affected). |
| `createRoom.game?` | `"29"` \| `"poker"` | Absent = `"29"` (old clients get 29). Anything else: `bad_request`. |
| `createRoom.seats?` | int, `PokerConfig.minSeats..maxSeats` (2..10) | Poker only; default **6**. For `"29"` it must be absent or 4 (else `bad_request`). |
| `createRoom.seat?` | int | 29: 0..3. Poker: 0..`seats-1`. The host's seat (default 0). |
| `setSeats` | `seats:int` (2..10) | **New.** Poker lobby, host only (`not_host`, `room_in_progress` otherwise; `bad_request` in a 29 room). Changes the seat count before a match (also in the post-match lobby). Growing adds empty seats at the end. **Shrinking moves** every human in a removed seat to the lowest free remaining seat (empty seats first, then seats held by bots, which are dropped); humans keep their order. If there are more humans than the new count it is refused with `room_full` and nothing changes. A finished match's state is dropped (its seats no longer match). Reply: `room` broadcast. |
| `sit.seat`, `swap.a/b`, `joinRoom.seat?` | int | Parsed up to 9 (`maxSeatIndex`). The room rejects a seat it does not have with `bad_request`; so does a client in no room (exactly as v1 did for seats above 3). |
| `pokerAction` | `actionId:string` (8–64 chars `[A-Za-z0-9-]`), `expectedVersion:int`, `move:PokerMove JSON` | **New.** Poker rooms only (`bad_request` in a 29 room; `action` is `bad_request` in a poker room). `move` is `PokerMove.toJson()`: `{"type":"fold"}`, `{"type":"check"}`, `{"type":"call"}`, `{"type":"bet","amountTo":40}`, `{"type":"raise","amountTo":120}`, `{"type":"allIn"}`. Amounts are the street total ("raise to"). Reply: `actionResult` (+ `pokerState` broadcast). Same rules as `action`: no seat field (the seat comes from the connection), dedupe by `actionId` (a retry answers `duplicate:true` and is never re-applied; the last 32 accepted ids per seat are persisted, rejected results cached in memory), `stale_version` when `expectedVersion` is not the current version, `not_your_turn`, `illegal_move` (amount outside the legal range, check when facing a bet, …), `seat_bot_controlled`, `match_over`, `storage_unavailable` (retryable). Counts toward the `action` rate limit. |
| `handAck` | `handNumber:int` | Poker too: the number of the hand whose result was shown (the last of `view.recentHandResults`). |
| `ready`, `start`, `kick`, `setBots`, `reclaimSeat`, `leave` | unchanged | `setBots` sets the difficulty of the bots that fill every empty seat at `start` (Easy = `EasyPokerBot`, Hard = `HardPokerBot`). `start{botForAbsent}` works as in 29. `skipVote` is `bad_request` in poker (no Skip). |

### 13.2 Server → client

**`room`** (both games):

| Field | Type | Meaning |
|---|---|---|
| `game` | `"29"` \| `"poker"` | Always sent (29 rooms: `"29"`). |
| `seatCount` | int | 4 for 29; 2..10 for poker. `seats` has exactly this many entries. |
| `seats[].wins?` | int | Poker only (absent for 29 and for empty seats): matches this seat's player has won in the room. It moves with the player on `sit` / `swap` / `setSeats`. |
| `teamWins` | `[int,int]` | 29 only; always `[0,0]` in a poker room. |

All other `room` fields are unchanged (`hostPlayerId`, `botDifficulty`, `you`, `seats[]`, `matchNo`, `expiresAt?`, `idleClosesAt?`, …).

**`pokerState`** (new; poker rooms only, instead of `state`). Sent per seat after every accepted action, on (re)connect / resync, and while the hand pause runs (ack counts, connects); resyncs keep the version.

| Field | Type | Meaning |
|---|---|---|
| `roomId` | string | |
| `stateVersion` | int | Version of the match (restarts at 0 with every match). |
| `view` | `PokerSeatView` JSON | `PokerEngine.viewFor(state, mySeat).toJson()`: `seat` (yours), `stateVersion`, `config` (`seats`, `startingStack`, `levels`, `handsPerLevel`), `handNumber`, `phase` (`preflop`/`flop`/`turn`/`river`/`showdown`/`handEnd`/`matchEnd`), `button`, `smallBlindSeat`, `bigBlindSeat`, `smallBlind`, `bigBlind`, `stacks[]`, `busted[]`, `bustOrder[]`, `committed[]` (this street), `totalCommitted[]` (this hand), `folded[]`, `allIn[]`, `board[]` (card codes like `"AS"`, `"TD"`), `myHoleCards[]` (**your** two cards; empty when busted), `turn?`, `currentBet`, `minRaiseTo`, `lastAggressor?`, `pots[]` (`amount`, `eligible[]`), `history[]` (this hand's actions: `seat`, `kind`, `street`, `amountTo`, `added`, `allIn`), `legal` (see below), `lastHandResult?`, `recentHandResults[]` (hands finished by the action that produced this version, oldest first: `handNumber`, `board`, `endedByFold`, `pots[]` with `winners`/`shares`/`handDescription`, `shown[]` (seat, cards, rank — everyone still in at showdown shows), `contributed[]`, `payouts[]`, `stacksAfter[]`, `bustedSeats[]`), `winner?` (at match end). Never other seats' hole cards except inside `shown` of a finished hand; never the deck or the seed. |
| `legal` | `PokerLegalActions` JSON | `seat`, `canFold`, `canCheck`, `callAmount`, `raise?` (`kind`: `bet`\|`raise`, `min`, `max`: street totals), `presets[]` (`kind`: `halfPot`/`threeQuarterPot`/`pot`/`allIn`, `amountTo`, `move`), `canAllIn`, `allInTo`. **Empty (`PokerLegalActions.none`) unless it is your turn, the room is playing and your seat is human-controlled.** Clients must use this, not `view.legal` (which the engine fills from the state alone). |
| `turnSeat?` | int | Seat on turn. |
| `turnDeadline?` | int (epoch ms) | When the human on turn times out: the server then **checks for them if checking is legal, else folds** (`timeout` action `to-<v>`). Null for bots, during the hand pause, and with no human connected. |
| `turnLimitMs?` | int | Full turn length (30 000), set exactly when `turnDeadline` is. |
| `pauseUntil?` | int (epoch ms) | The pause after a hand (results on screen): `config.pokerHandPause` (**6 s**, `POKER_HAND_PAUSE_MS`), or until every connected human sent `handAck`. Bots and turn timers wait meanwhile. The next hand is already dealt (the view shows it), and the human on turn may act. |
| `handAck?` | `{hand, acked[], needed[]}` | Set exactly while `pauseUntil` is: `needed` = connected human seats (busted players included), `acked` ⊆ `needed`. |
| `serverNow` | int | |
| `seats[]` | `{seat, control, connected, away}` | As in `state`. |

There is no `events` list: the view's `history` and `recentHandResults` carry what happened.

### 13.3 Room behaviour (PokerRoomActor)

`PokerRoomActor extends RoomActor` (`server/lib/src/room/poker_room_actor.dart`, a `part` of `room_actor.dart`) and shares the mailbox, the commit path, connections, the lobby and the room fan-out; only the game hooks differ. The same `TimerPolicy` drives both games (it reads the match through the game-independent `RoomControl.progress`).

- **Guarantees as in 29:** single writer; the new `Room` (state + dedupe + seats) is committed to the store (with the action log entry) before anything is sent; idempotent `actionId`s; stale versions rejected by the engine; seat from the connection; bots deterministic (`pokerBotAction`).
- **Persistence:** the room snapshot adds `game: "poker"` and `poker: {state: PokerState JSON, matchNo, startedAtMs}` (29 snapshots are unchanged). SQLite restart-resume works as for 29 (every seat starts disconnected; graces start at load).
- **Lobby:** sit, swap, kick, ready, host start, `setBots`, `setSeats`, host migration (disconnected host for 60 s in the lobby, or a leaving host → `hostChanged`). Join order: the first free seat.
- **Timers:** 30 s per action, then check/fold. Two timeouts in a row → `away`, a bot plays the seat until `reclaimSeat`. Disconnect → 60 s grace → a bot plays the seat; when the player is back, the seat returns at the **next hand boundary** (at once during the hand pause, else in the commit that ends the current hand), so the bot never acts for that seat in the new hand.
- **Busted players** keep their seat and stay room members: they keep receiving `pokerState` (no hole cards, empty `legal`) and are counted for hand acks.
- **Match end:** the commit of the final action puts the room back in the lobby: the winner's seat gets `wins + 1`, humans who left mid-match lose their seat, every human is `ready:false` (rematch votes, as in 29), and `room.poker` keeps the finished state so the final `pokerState` (phase `matchEnd`, `winner`, the last hand's result) can be re-sent.
- **Privacy:** only `PokerEngine.viewFor(state, mySeat)` is ever serialized; `PrivacyAuditor` checks every `pokerState` in the tests (exact view, no card except own hole cards, the board and shown cards, `legal` only on your own human-controlled turn).

### 13.4 Tests

`server/test/room/poker_room_test.dart` (fake clock): old-client create → 29; poker create / limits; `hello.games` gate; game-specific messages refused; lobby (seats up to 9, `setSeats` grow/shrink/move/refuse); full matches (10 seats: 3 humans + 7 bots to the end and a rematch; heads-up with resends; 2/3/6/9 seats with Hard bots); idempotent retry, stale, illegal, not your turn; hand pause; busted spectators; timeout check/fold and away + reclaim; a move racing its timeout (exactly one commit); disconnect → takeover → reclaim at the hand boundary; host migration; restart mid-hand from SQLite; privacy negative controls. `server/test/integration/poker_socket_test.dart`: 4 WebSocket clients play a full poker match (6 seats, 2 Hard bots) with a reconnect and the privacy auditor on every frame.
