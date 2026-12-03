# Play with friends: app side (Milestone 5, private rooms)

Status: **design, for review**. Nothing here is implemented yet. It covers the app only. The protocol, its
storage and the timers belong to `docs/friends/server.md`. Where this file assumes a message or field, it
marks it **[server]**, and the two files must agree before coding starts.

Baseline it builds on (commit `2031338`):
- `GameController` (`app/lib/src/game/game_controller.dart`) holds a full `MatchState` in a `SavedMatch`.
  It saves each move before showing it, runs bots via `_pump`, and builds `collectingState` for the trick
  collection animation.
- `TableScreen` derives `Engine.viewFor(shown ?? m.state, m.humanSeat)`. **`TableCtx` takes a `SavedMatch`
  and calls `Engine.legalActions(m.state, …)`**, so the table currently needs the full state. An online
  client never has the full state. That coupling is the main thing to refactor (section 4).
- `SeatView` has `toJson()` but **no `fromJson()`**. That has to be added to the engine (step A1).

---

## 1. Identity and display names

| Item | Decision |
|---|---|
| Identity | **Firebase Anonymous Auth** (Milestone 4's guest account) gives a stable `uid` and an ID token. The server checks it on every (re)connect. Linking Google or phone later keeps the same `uid`. |
| Before M4 / local dev | `DevIdentity`: a random UUID kept in `identity.json` and sent as `guest:<uuid>`. Accepted only by a server started with `--dev-auth`. Both sit behind one `IdentityService` interface, so the app code doesn't change between them. |
| Display name | Asked **the first time** the user taps "Play with friends", not at app start, so offline play still needs no setup. 2–16 characters, letters, digits, spaces and Bengali script, trimmed. Suggested default "Player 1234". Stored locally in `profile.json` and sent in `hello`. The server stores it per room, and later in a Firestore profile. Editable in Settings. |
| Avatar | Initial letter on a coloured disc (colour = hash of uid, from 6 theme-safe colours). Cosmetic avatars come in M7. |

First-run name prompt (bottom sheet):
```
┌──────────────────────────────┐
│  What should friends call you? │
│  ┌──────────────────────────┐ │
│  │ Rahul                    │ │
│  └──────────────────────────┘ │
│  Shown on the table to others. │
│            [ Continue ]        │
└──────────────────────────────┘
```

---

## 2. Screens and flows

```
Home ──▶ Play with friends ──┬─▶ Create room ─▶ Lobby (host) ─┐
  ▲                          └─▶ Join room ────▶ Lobby (guest)┤
  │   invite link / deep link ─────────────────▶ Lobby (guest)┤
  │                                                           ▼
  └──── Leave ◀── Match result ◀── Hand result ◀── Online Table
                      │
                      └─▶ Rematch ─▶ Lobby (same seats, everyone "not ready")
```

Routes (go_router, added to `buildRouter`):
- `/friends`: the Create or Join hub
- `/friends/join?code=123456`: Join, with the code filled in
- `/room/:code`: Lobby
- `/room/:code/table`: Online table
- Deep links `https://<domain>/r/:code` and `twentynine://room/:code`, both redirected to `/friends/join?code=…`

Redirect rules:
- If the user has no display name, any `/friends*` or `/room*` route first shows the name sheet.
- If a saved `ActiveRoom` exists at launch, `initialLocation` becomes `/room/:code` instead of `/` (section 3.6).
- The existing offline `resumeMatch` start-up logic still applies to `/table`.

### 2.1 Home
The existing Home screen, with one new button placed below "New match vs bots". The offline "Continue match" button is unchanged.
```
        29
     Card Game
  ─────────────
 [▶ Continue match ]        (offline, if resumable)
 [+ New match vs bots]
 [👥 Play with friends]      ← new (FilledButton.tonal, gold outline)
 [↻ Rejoin room 482913]     ← only if ActiveRoom saved (section 3.6)
  Rules · Stats · Settings
```
The subtitle changes to "Play offline against bots, or online with friends."

### 2.2 Play with friends hub (`/friends`)
```
┌ ← Play with friends ──────────┐
│ Playing as Rahul      [edit]  │
│                               │
│ ┌───────────────────────────┐ │
│ │ ✚ Create a room            │ │
│ │ Invite 1–3 friends. Bots   │ │
│ │ fill the empty seats.      │ │
│ └───────────────────────────┘ │
│ ┌───────────────────────────┐ │
│ │ ⌨ Join with a code         │ │
│ └───────────────────────────┘ │
│  ● Online                     │  ← server reachability (pinged on open)
└───────────────────────────────┘
```

**Create** opens a sheet that reuses the offline difficulty picker's look:
```
 Bots for empty seats
 (•) Easy   Weaker bots: good for new players
 ( ) Hard   Bots play their best
 Match: first to +6 / −6 (fixed)
          [ Create room ]
```
Then: `createRoom{botDifficulty}` → **[server]** returns `{roomCode, roomId, seat:0}` → go to `/room/:code`.
Online difficulty applies **per bot seat**, so the offline Easy rule ("strong partner") does not carry over.

**Join** is a 6-box code field with a numeric keyboard and paste support. It submits by itself once 6 digits are entered.
```
 Enter room code
 ┌─┐┌─┐┌─┐ ┌─┐┌─┐┌─┐
 │4││8││2│ │9││1││3│
 └─┘└─┘└─┘ └─┘└─┘└─┘
 [ Join ]     Got a link? Just tap it.
```
Errors appear inline under the boxes (section 6), never only in a snackbar.

### 2.3 Lobby (`/room/:code`)
The four seats are laid out like the table (You at the bottom, from **your** seat's point of view), and teams are shown by colour: your team gold, opponents cream. Team = seat parity, as in the engine.
```
┌ ← Room 482 913   [Share] ─────┐
│          ┌──────────┐         │
│          │ Priya ●  │ Partner │
│          │ Your team│         │
│          └──────────┘         │
│ ┌────────┐         ┌────────┐ │
│ │ Bot    │  29     │ Amit ● │ │
│ │ (Easy) │ table   │ Opp.   │ │
│ │[Invite]│         │        │ │
│ └────────┘         └────────┘ │
│          ┌──────────┐         │
│          │ You ★host│         │
│          └──────────┘         │
│ Waiting for players… 3 of 4   │
│ Empty seats will be bots.     │
│ [ Start match ]  (host only)  │
│ [ Leave room ]                │
└───────────────────────────────┘
```
- Each seat shows its name, a connection dot (● green connected, ◐ amber reconnecting, ○ grey away), "host" on the host's seat, and "Bot (Easy|Hard)" on empty seats. An empty seat has an **Invite** chip that opens the share sheet.
- **Host controls** (long-press a seat, or a ⋮ menu on the seat):
  - *Move here*: swap your seat with that seat, or with an empty one.
  - *Swap with…*: swap two other players.
  - *Remove from room*: kick, after a confirm dialog. The kicked player sees "The host removed you from the room" and goes back to `/friends`.
  - *Change bot difficulty*.
- Non-hosts can tap an **empty** seat to "Sit here". Swapping with an occupied seat is host-only.
- **Start** is enabled when at least 1 human is seated (2+ is the normal case). With fewer than 4 humans, a confirm dialog reads "Start with 2 bots?". All seat changes are server round-trips; the lobby only re-renders from `lobby` messages **[server]**.
- **Waiting state:** "Waiting for players… n of 4", plus the room's remaining lifetime ("Room closes in 28 min if nobody starts"). A guest sees "Waiting for Rahul to start".
- **Share** opens the Android share sheet via `share_plus` (text in section 5.2). Tapping the code copies it, with a "Code copied" toast.
- **Host leaves:** host moves to the longest-connected human **[server]**. The banner reads "Rahul left. Priya is now the host."
- **Back button:** asks "Leave room?" In the lobby, leaving frees the seat. During a match, see section 2.5 (Leave) and 3.5.

### 2.4 Online table (`/room/:code/table`)
This is the existing `TableScreen`, portrait and landscape layouts unchanged, rendered from an online match source (section 4). The additions are in section 3.

### 2.5 Results, rematch, leave
- **Hand result:** the existing `HandResultPanel`. Its Continue button becomes "Ready (2/4)". The panel stays until every connected human is ready, or until **15 s** have passed **[server: hand-end gate]**, with a thin countdown bar. Bots are always ready. If the gate times out, the next hand starts without you. Your panel closes as soon as the next hand's view arrives (no forced wait). It is never shown twice.
- **Match result:** the existing `MatchResultPanel`, with real names: "Rahul & Priya win 6–2". Its buttons are **Rematch** and **Leave**.
  - Rematch sends `rematchVote`. Seats show ✓ as votes come in. When all humans vote, or the host taps "Start rematch", the server opens a new match in the same room with the same seats.
  - A player who leaves becomes a bot seat in the lobby.
- **Leave** confirms only during a match. It sends `leaveRoom`, clears `ActiveRoom` and goes to `/friends`.
- Online results **don't** change offline `LocalStats`. Online stats live on the server (M4/M6).

---

## 3. Online-specific table UI

All of these are additions inside the existing layout. No new layout branches are needed.

### 3.1 Connection indicator (header)
A small dot plus label in `TableHeader`, in the slot where offline shows "Hand n · Easy bots". Online it reads "Hand n · Room 482913 ●".

| State | Dot | Label (semantics) |
|---|---|---|
| connected, last ping RTT < 300 ms | green | "Online" |
| connected, RTT ≥ 300 ms or a missed pong | amber | "Slow connection" |
| reconnecting | amber, pulsing | "Reconnecting…" |
| offline (no network) | grey | "No internet" |

### 3.2 Names on seats
`TableCtx.name(seat)` comes from the match source's `seatLabel(seat)`:
- Offline (unchanged): "You", "Partner", "Left", "Right" (from `seatName`).
- Online: "You" for yourself, the real name for everyone else. The seat plate adds a small team tag under the name ("Partner" / "Opp.") so the role stays clear. All status text ("Priya bid 18", "Amit revealed trump") goes through the same `seatName` function, which takes a `SeatLabels` object instead of `humanSeat`.

### 3.3 Turn timer ring (humans only)
- **[server]** sends `turnDeadline` (server epoch ms) and `serverNow` with each state message. The client keeps `clockOffset = serverNow − localNow` (smoothed) and draws a gold ring that drains around the on-turn seat's avatar (`SeatPlate`). It turns red for the last 5 s.
- Bots have no ring. They get the existing "thinking" pulse.
- **Your** turn: the bottom bar keeps its gold glow. Haptic tick plus label "8 s left" at 10 s and 5 s, using `SemanticsService.announce` for screen readers.
- The ring is cosmetic. Only the server decides timeouts.

### 3.4 Bot takeover display
- When the server marks a seat as bot-controlled, the plate shows **"Bot · for Rahul"** under a robot badge, with dimmed name text, and the dot goes grey. The status line announces "Rahul is away. A bot is playing for him."
- When Rahul returns at a trick boundary, the plate goes back to normal and a toast reads "Rahul is back".
- **If it was you** and your connection was fine (you timed out by not playing), a banner appears over your hand:
```
┌──────────────────────────────────────────┐
│ ⏸ A bot played for you (timed out).       │
│                       [ I'm back ]        │
└──────────────────────────────────────────┘
```
`I'm back` sends `reclaimSeat`. Control returns at the next trick boundary **[server]**, with the label "You'll take over after this trick". Your cards stay visible and update throughout, but the card and bid controls are disabled.

### 3.5 If YOU disconnect
1. When the socket drops, the table **freezes input**: cards go grey and taps are ignored.
2. A cream "Reconnecting…" banner appears in the `ErrorBanner` slot, with an attempt counter and a [Leave] action.
3. After 3 s offline, a "Your turn timer is still running" note is added if it was your turn.
4. Reconnect uses backoff (section 4.4). On success, the server's view replaces local state, and the banner flashes "Back online" for 1.5 s.
5. If you were gone more than about 60 s, the bot took over, and the reconnect reclaims automatically at the next trick boundary (plan §5). The banner reads "Reconnected. You'll take over after this trick."
6. If the room no longer exists (expired or closed), a dialog reads "This room has closed", then the app goes to `/friends`.
7. A move tapped just before the drop is **not lost silently**. It stays "pending" (the card raised, with a small spinner) and is resent with the **same** `actionId` after reconnect. The server either applies it, or returns the original or a stale-version outcome (section 4.5).

### 3.6 Resume after app kill
`ActiveRoom` is saved locally on join and cleared on leave, kick, room closed or match end plus Leave:
```json
{ "roomCode":"482913", "roomId":"r_…", "seat":2, "serverUrl":"wss://…", "joinedAt":"…" }
```
- At start-up (`main.dart`, loaded like `match`): if it exists, the router opens `/room/:code`, which shows "Rejoining room 482913…", connects and resyncs.
- If the server says the seat is no longer yours, or the room is gone, the app clears `ActiveRoom`, shows the reason and goes Home.
- Pending actions are **not** persisted. After a kill, the user just plays again from the fresh view.
- An offline save and an `ActiveRoom` can both exist. Home shows both buttons.

---

## 4. App architecture

### 4.1 The "match source" abstraction
The table widgets should depend on a **read model plus a command interface**, not on `SavedMatch` or `MatchState`.

```dart
/// lib/src/game/match_source.dart
abstract class TableModel {
  SeatView get view;               // what to draw now (may be a presentation view)
  List<Move> get legal;            // empty unless it is my turn and input allowed
  bool get collecting;             // trick-collection presentation in progress
  CompletedTrick? get collectingTrick;
  bool get awaitingHandAck;        // show HandResultPanel
  bool get matchOver;
  bool get inputLocked;            // busy | pending | reconnecting | bot-controlled
  String? get error;
  SeatLabels get labels;           // names/roles per seat, from my seat
  String get subtitle;             // "Easy bots" | "Room 482913"
  OnlineExtras? get online;        // null offline: connection, timers, takeover, ready counts
}

abstract class MatchCommands {
  Future<String?> play(Move move); // null = accepted; else reason to show
  Future<void> acknowledgeHand();  // offline: save ack; online: send ready
  Future<void> retry();
  Future<void> leaveOrNewMatch();  // offline: newMatch(difficulty); online: rematch vote
}
```

- **`tableSourceProvider`** is a `Provider<(TableModel?, MatchCommands)>`, overridden **per route** with a nested `ProviderScope`:
  - `/table` → `OfflineTableSource`, which adapts `gameProvider`.
  - `/room/:code/table` → `OnlineTableSource`, which adapts `onlineMatchProvider(code)`.
- `TableScreen`, `TableCtx`, `SeatPlate`, `TableHeader`, `ResultPanels`, `sendMove` and `table_actions` read only `tableSourceProvider`.
- **`TableCtx` refactor:** construct it from a `TableModel`, using `legal = model.legal` instead of `Engine.legalActions(m.state, …)`, and `name()` from `labels`. Replace `ctx.m.difficulty.label` with `model.subtitle`.
- The panels take values (scores, result, names) instead of a `SavedMatch`.
- **Offline adapter:** contains no logic, just today's code moved behind the interface:
  - `view = Engine.viewFor(collectingState ?? held ?? m.state, humanSeat)`
  - `legal = Engine.legalActions(m.state, humanSeat)` under today's conditions
  - Commands forward to `GameController`. Offline behaviour and tests must stay identical (this is the regression gate for step B1).

### 4.2 Riverpod providers (new)
| Provider | Type | Purpose |
|---|---|---|
| `identityProvider` | `AsyncNotifier<Identity>` | uid, ID-token getter (Firebase or dev) |
| `profileProvider` | `Notifier<Profile>` | display name (local file) |
| `serverConfigProvider` | `Provider<ServerConfig>` | `wss://` URL from `--dart-define=SERVER_URL`, default prod. Tests override it. |
| `connectionProvider` | `Notifier<ConnectionState>` | owns one `RoomSocket`. Exposes `status`, `rtt`, `attempt`. Sends `ClientMsg` and emits `ServerMsg` as a stream. |
| `lobbyProvider(code)` | `Notifier<LobbyState>` (family, autoDispose off while in the room) | seats, host, ready flags, botDifficulty, phase `lobby\|playing\|ended` |
| `onlineMatchProvider(code)` | `Notifier<OnlineMatchState>` (family) | latest authoritative `SeatView`, `legal`, `stateVersion`, `pending`, takeover map, `turnDeadline`, `clockOffset`, collect presentation |
| `activeRoomProvider` | `Notifier<ActiveRoom?>` | persisted resume record |
| `tableSourceProvider` | see 4.1 | route-scoped |

**No bot pump online.** The server runs the bots. `AppLifecycleListener._syncBots` stays offline-only. Online, the lifecycle only matters for the socket: on `paused`, keep the socket for 30 s, then close it cleanly (the server treats that as a disconnect). On `resumed`, reconnect at once.

### 4.3 Messages (client view; names to be fixed in server.md)
Client → server:
- `hello{token, appVersion, protocol:1, roomCode?, lastVersion?}`
- `createRoom{botDifficulty}`
- `joinRoom{code}`
- `sit{seat}`, `swap{a,b}`, `kick{uid}`, `setBots{difficulty}`, `start`
- `action{actionId, expectedVersion, move}`
- `ready{handNumber}`, `reclaimSeat`, `rematchVote`, `leaveRoom`
- `ping{t}`

Server → client:
- `welcome{uid, serverNow, room?}`
- `lobby{…seats, host, code…}`
- `state{view: SeatView, legal:[Move], stateVersion, turnDeadline?, serverNow, seats:[{uid,name,connected,botControlled}], lastEvent?:{seat, move}, ready?:{handNumber, count, of}}`
- `actionResult{actionId, outcome: accepted|rejected, reason?, stateVersion}`
- `error{code, message}` with codes from section 6
- `pong{t}`
- `kicked`, `roomClosed{reason}`

`lastEvent` (the public move that produced this version) is **required** for the collect animation (4.6).

### 4.4 WebSocket client (`lib/src/online/room_socket.dart`)
- Uses `web_socket_channel` (`IOWebSocketChannel.connect` with `pingInterval: 15s`) and JSON text frames. Each frame is `{"t":"state", ...}`, parsed into sealed `ServerMsg` classes. Unknown `t` values are ignored, for forward compatibility.
- **Reconnect:** exponential backoff, 0.5 s → 1 → 2 → 4 → 8 → 15 s cap, with ±30 % jitter.
  - Reset on a successful `welcome`.
  - Retry immediately when `connectivity_plus` reports the network is back, or the app resumes.
  - After 2 min of failures, show "Can't reach the server" with [Try again] / [Leave], and keep retrying every 15 s.
- Every connect sends `hello` with a **fresh** ID token, from `getIdToken()`, which refreshes on its own. The server answers with `welcome` plus a full `state` (resync). The client **discards** any local view with an older `stateVersion`.
- A heartbeat app-level `ping` every 10 s gives RTT for the indicator. Two missed pongs → force-close and reconnect, which catches half-open sockets on mobile networks.
- The connection is a single owner. Lobby and match notifiers subscribe to its stream, so a route change never opens a second socket.

### 4.5 Authoritative updates, actionId and rejections
**Recommendation: authoritative, no optimistic state changes.** Card games are turn-based, and server round-trips are about 100–300 ms. An optimistic apply would need the full state for `Engine.apply`, which the client doesn't have, and rollbacks of a played card look broken.

Flow for `play(move)`:
1. Guard: if `inputLocked` or `move ∉ legal` → return the reason (the same text as offline).
2. `pending = Pending(actionId: uuidV4(), expectedVersion: view.stateVersion, move)`. The UI shows the chosen card lifted, or the bid button in a busy state, with input locked. This is a *visual* acknowledgement only. The view does not change.
3. Send `action{…}`. Start a 5 s timer. If the timer fires while the socket is still connected, resend with the **same** `actionId`, up to 3 times. After that, show "Still waiting for the server…" and keep the pending state.
4. Matching responses:
   - **`state` with a version above `expectedVersion`:** replace the view and clear `pending`, whether or not the change was our move (bot or timeout races).
   - **`actionResult(rejected, stale_version)`:** clear `pending` and show a soft toast, "The table changed. Try again". The `state` that follows refreshes the view.
   - **`actionResult(rejected, other)`:** clear `pending` and show the reason in a snackbar, like offline `sendMove` does.
   - **Duplicate replies** for a resent `actionId` are idempotent, so applying them twice in the UI is harmless (the version check discards old ones).
5. On reconnect with `pending` still set: resend the same `actionId` after `welcome`. If the resync `state` already has a higher version, drop `pending` instead.

Rule: **only the server's `state.legal` enables controls.** The client never runs `Engine.legalActions` online. `Engine` stays on the client only for pure helpers: card sorting, `trickWinnerIndex` for the animation, and text.

### 4.6 Where the collect / reveal animations hook in
Offline, `_collectionState` rebuilds a `MatchState` that still shows the finished trick. Online, the same presentation is built **from views**:
- On each `state`, compare it with the previous view.
  - If `lastEvent.move is PlayCardMove` and `prev.currentTrick.length == 3`, a trick just completed.
  - In that case, build a presentation view with `SeatView.presentCompletedTrick(prev, next, lastEvent)`. This is a new **pure engine helper** (step A1), unit-tested against `Engine.viewFor(_collectionState(...))` for equality, so offline and online animations match exactly.
  - It also covers the "engine already dealt the next hand" case, using `next.lastHandResult` for winner, points and a forced reveal.
- `OnlineMatchState.collecting` stays set for `trickPauseProvider` (the same 950 ms). Then the real view is shown. Messages that arrive during the hold are **queued and applied in order** after it, so a fast bot's next card never skips the animation.
- **Last-trick reveal hold** (`_held` in `TableScreen`, trick-8 reveal): this keeps working, because it keys off `collecting → awaitingHandAck`. Move it from `TableScreen` state into the source if needed so both sources share it.
- **Reveal banner** (`RevealBanner`) reads only the `SeatView`, so it works unchanged.
- **Animation pacing:** the server already paces bots, so there is **no** extra client-side `revealPauseProvider` pause online. The server should wait about 1.2 s after a reveal before the next bot move **[server]**.

### 4.7 New packages
`web_socket_channel`, `share_plus`, `app_links` (or the go_router built-in deep linking), `uuid`, `connectivity_plus`. Add `firebase_core` and `firebase_auth` with M4. **No** Firebase Dynamic Links: that service was shut down in August 2025.

### 4.8 Files (new, app side)
- `lib/src/game/match_source.dart`
- `lib/src/game/offline_source.dart`
- `lib/src/online/`: `protocol.dart`, `room_socket.dart`, `connection.dart`, `lobby_controller.dart`, `online_match_controller.dart`, `identity.dart`, `active_room.dart`
- `lib/src/ui/friends/`: `friends_hub.dart`, `join_screen.dart`, `name_sheet.dart`, `lobby_screen.dart`, `online_banners.dart`, `turn_ring.dart`

---

## 5. Deep links and invites

### 5.1 Recommendation
- **Primary: Android App Links** at `https://<domain>/r/482913`, for example on Firebase Hosting.
  - Host `/.well-known/assetlinks.json` with the release **and** Play-App-Signing SHA-256 fingerprints.
  - Manifest: `<intent-filter android:autoVerify="true">` for `https`, `host=<domain>`, `pathPrefix=/r/`.
  - Verified links open the app with no chooser.
- **When the app isn't installed**, the same URL serves a tiny page: "Join Rahul's 29 game. Code **482 913**". It has a Play Store button and a "Copy code" button.
- Deferred deep linking through the Play Install Referrer (`&referrer=room%3D482913`) is optional later. Until then, the user types the code after installing.
- **Fallback: a custom scheme** `twentynine://room/482913`, for the dev and debug builds that can't verify App Links and for QR codes in testing. Never put it in user-facing share text (many apps don't make it clickable).
- **Handling:** go_router receives the URI (`flutter_deeplinking_enabled`). A redirect maps `/r/:code` → `/friends/join?code=:code`. Join validates the code and connects. If you are already in a different room, a dialog asks "Leave room 111222 and join 482913?".

### 5.2 Share text
```
Join my 29 card game! 🃏
Room code: 482 913
Tap to join: https://<domain>/r/482913
(Don't have the app? The link shows where to get it.)
```
Sent via `Share.share(text, subject: 'Join my 29 game')`. The code is grouped 3+3 for reading aloud, and the link carries the unspaced code.

---

## 6. Error states and edge cases

| Case | Detected by | What the user sees | Action |
|---|---|---|---|
| Wrong / unknown code | `error{room_not_found}` | Under the boxes: "No room with code 482913. Check the code." | Boxes stay filled; edit and retry |
| Room full (4 humans) | `room_full` | "This room is full." | Back to the hub |
| Match already started, not your seat | `match_in_progress` | "This game has already started." (Spectating comes later.) | Back |
| Kicked | `kicked` | Dialog: "The host removed you from the room." | Clear `ActiveRoom`, go to the hub |
| Host left (lobby) | `lobby` with a new host | Toast: "Rahul left. Priya is now the host." | None |
| Host left (in game) | None | Nothing special: the host's seat goes to a bot. Host matters only in the lobby or for rematch. | None |
| Everyone else left | `seats` | Status: "Your friends left. Bots are playing." | Offer [Leave] |
| Room expired / closed | `roomClosed{reason}` | "This room has closed (inactive)." | Clear `ActiveRoom`, go Home |
| Server down / unreachable | connect fails | Hub: "Can't reach the game server. Check your internet." with Retry. Table: reconnect banner (3.5). | Backoff |
| No internet | `connectivity_plus` | "No internet connection" | Auto-retry when the network returns |
| Version mismatch | `error{upgrade_required, minVersion}` in reply to `hello{appVersion, protocol}` | Blocking dialog: "Update the app to play online." with an [Open Play Store] button. Offline play still works. | Also check the Remote Config `min_online_version` before connecting (M4) |
| Auth failed / token expired | `auth_failed` | Silent token refresh and reconnect once; then "Sign-in problem. Try again." | None |
| Stale move | `rejected stale_version` | Toast: "The table changed. Try again." | None |
| Illegal move (shouldn't happen) | `rejected illegal` | Snackbar with the reason; the view is resynced | Logged to Crashlytics |
| Duplicate tap | Client lock plus the server's `actionId` dedupe | Nothing | None |
| Joined from 2 devices with the same uid | `error{replaced}` on the old socket | "You opened this game on another device." | The old device goes to the hub |
| Display name rejected (profanity / length) | `error{bad_name}` | Inline on the name sheet | None |
| Slow network (RTT > 1 s) | ping | Amber dot. The pending card shows a spinner after 400 ms. | None |
| App backgrounded mid-turn | lifecycle | On return: resync. If your turn timed out, the takeover banner (3.4) appears. | None |
| Deep link while in an offline match | router | The offline match stays saved; Home lists both | None |

---

## 7. Accessibility and clarity (consistent with the current design)
- Same royal maroon and gold theme (`Royal.*`), same type scale, same 48 dp minimum touch targets. Code boxes are 48×56.
- **Never use colour alone.** Each connection dot has a text label (or `Semantics(label: 'Priya, connected')`), each team has a "Partner/Opp." tag, and the ring has "8 s left" text at 10 s and 5 s.
- Every banner (reconnecting, takeover, host change) is a `Semantics(liveRegion: true)`. Turn changes are announced as "Your turn: play a card" (this already exists offline; keep it).
- Large text: lobby seat plates wrap names to 2 lines with ellipsis, and the existing tight-layout tests (360×640, 740×336) are extended to the lobby and the online banners.
- Room codes are always shown grouped "482 913". `Semantics` reads them digit by digit.
- Banners sit in the existing `ErrorBanner` slot above the table, so the table never shifts. Only one banner at a time, by priority: version > reconnecting > takeover > info toast.
- The turn ring respects `MediaQuery.disableAnimations`: it becomes a static segmented ring that updates once a second.

---

## 8. Tests

### 8.1 Unit (pure Dart, `app/test/online/`)
- `protocol_test`: every `ServerMsg` and `ClientMsg` round-trips JSON. Unknown `t` values are ignored. `SeatView.fromJson(view.toJson()) == view` for random engine states (engine test, A1).
- `presentation_test`: `SeatView.presentCompletedTrick` equals `viewFor(_collectionState)` over 200 seeded games, including hand-ending tricks and forced reveals.
- `online_match_controller_test`, using a scripted `FakeConnection`, covers:
  - pending → accepted
  - stale rejection
  - other rejection
  - timeout resend with the same `actionId`
  - reconnect with a pending action (already applied, or not)
  - out-of-order or old `state` versions ignored
  - messages queued during collection
- `backoff_test`: the delay sequence, jitter bounds, reset on welcome, immediate retry on connectivity.

### 8.2 Widget tests with a fake server
- `FakeRoomServer`: an in-process implementation of the server protocol on top of `engine_29`. It holds a real `MatchState`, sends each seat `viewFor` plus `legalActions`, runs `RandomBot` or `MediumBot` instantly, and has hooks to drop, delay, duplicate or reject. It plugs in by overriding `connectionProvider` with a `StreamChannel` pair, with no sockets involved.
- Scenarios, at 360×640 and 740×336:
  - name prompt on first use
  - create → lobby shows bots → start → table renders names
  - join with a wrong code shows the inline error
  - host kick and swap
  - your turn: the ring is visible, the card is lifted while pending, and controls are disabled
  - socket drop → reconnecting banner, input frozen → resync
  - takeover banner and [I'm back]
  - hand-result ready count
  - rematch
  - `upgrade_required` dialog
  - `ActiveRoom` resume route at start
- **Offline regression:** the whole existing suite (95 tests) must pass unchanged after the step B1 refactor.
- Goldens: the lobby, and the table with the reconnecting banner and a "Bot · for Rahul" plate.

### 8.3 Integration with a local server
- `integration_test/online_local_test.dart` runs against `server/` started with `dart run server/bin/server.dart --dev-auth --memory-store --port 8089`. On the emulator, use `ws://10.0.2.2:8089`.
- **4-client run:** one real app plus three headless Dart clients (`server/tool/bot_client.dart`, the same protocol package). A full match to ±6 covers:
  - a forced airplane-mode toggle (or `adb shell svc wifi disable`) mid-trick → reconnect → finish
  - a kill-and-relaunch → `ActiveRoom` resume
  - duplicate sends from the app's retry path
- A privacy assertion runs in the test client: log every frame and check that no other seat's held cards appear (this mirrors the server privacy test).
- Later, the same suite runs against Cloud Run staging with `SERVER_URL` set by dart-define.

---

## 9. Incremental delivery (app side)
Each step merges on its own, with `flutter analyze` clean and tests green. Server steps come from server.md.

| Step | Scope | Verified by |
|---|---|---|
| **A1** (engine) | `SeatView.fromJson`, `Move` JSON, `SeatView.presentCompletedTrick` | Engine round-trip and presentation-equality tests |
| **B1** | Match-source refactor: `TableModel`/`MatchCommands`, `OfflineTableSource`, `TableCtx` built from the model, panels take values, `SeatLabels` | **All existing app tests pass untouched**, plus a device spot-check of an offline match |
| **B2** | Protocol models plus `FakeRoomServer` (test-only) | Unit tests |
| **B3** | `RoomSocket` plus `connectionProvider` (backoff, heartbeat, hello/welcome) | Backoff and fake-channel unit tests |
| **B4** | `OnlineMatchController` plus `OnlineTableSource` (authoritative flow, pending, rejections, collect queue). Debug-only route `/debug/online` against `FakeRoomServer`. | Controller tests, plus a widget test of a full fake match |
| **B5** | Identity (dev UUID, later Firebase anonymous), profile/name sheet, Settings name edit | Widget tests |
| **B6** | Friends hub, Create/Join screens, Lobby (seats, share, host controls, waiting) | Widget tests with the fake server, goldens |
| **B7** | Online table extras: connection dot, names, turn ring, banners, takeover/"I'm back", ready gate, rematch/leave | Widget tests at both tight sizes |
| **B8** | `ActiveRoom` persistence and start-up resume, lifecycle socket handling | Widget test, plus a kill/relaunch on device against the local server |
| **B9** | Deep links: custom scheme first, then App Links plus `assetlinks.json` plus the share text | `adb shell am start -d https://<domain>/r/482913` opens the join screen. Verified with `adb shell pm get-app-links`. |
| **B10** | Integration suite against the local server (4 clients, drops, kill and resume, privacy log) | `integration_test` on the emulator |
| **B11** | Staging: `SERVER_URL` to Cloud Run, Firebase auth on, version gate | Same suite on staging with forced socket drops |

Steps B1–B4 can start before any real server exists. B6 onward needs the server's lobby messages to be frozen in server.md.
