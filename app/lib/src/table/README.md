# Table match source (`lib/src/table/`)

The table screen (`ui/table_screen.dart` and every table widget) draws only
from a **`TableModel`** and acts only through **`MatchCommands`**. It never
sees `SavedMatch` or `MatchState` and never calls `Engine.legalActions`. An
online client has only a `SeatView` and the server's legal list, and that is
enough to drive the same screen. See docs/friends/app.md §4.1.

| File | What |
|---|---|
| `table_model.dart` | The contract: `TableModel`, `MatchCommands`, `SeatLabels`, `OnlineExtras`, `OnlineSeat`, `VoteCount`, `ConnectionStatus`. Pure data, no Riverpod. |
| `table_source.dart` | `tableModelProvider` and `matchCommandsProvider`. Both default to offline. Import this file from widgets. |
| `offline_table_source.dart` | `offlineTableModel(GameSession, canSkip:)` and `OfflineMatchCommands`, which wrap `gameProvider`. |

## Providers (per route)

```dart
final tableModelProvider    = Provider<TableModel>(...);    // default: offline
final matchCommandsProvider = Provider<MatchCommands>(...); // default: offline
```

Both declare `dependencies: const []`, so they can be overridden in a
**nested** `ProviderScope`. `/table` uses the defaults. The online route
(`app.dart`) mounts the same `TableScreen` inside `OnlineTableScope`
(`online_table_source.dart`):

```dart
GoRoute(
  path: '/room/:code/table',
  builder: (_, state) => RoomGuard(
    code: state.pathParameters['code']!,
    onTable: true,
    child: const OnlineTableScope(child: TableScreen()),
  ),
),
```

`OnlineTableScope` does the overrides itself, in its own nested scope:
`tableModelProvider` ← `onlineTableModelProvider` (built from
`onlineRoomProvider`), `matchCommandsProvider` ← `onlineMatchCommandsProvider`,
and `trickCollectedProvider` ← its release callback. It also turns on
`OnlineRoomController.holdAfterTrick`, releases a collection hold the table
could not animate (safety timer `OnlineTableScope.collectFallback`), and
drops a stale hand acknowledgement when the server's hand pause ends.

`app/test/table/table_source_test.dart` mounts the table exactly this way,
with a model built only from a JSON round-tripped `SeatView` and legal list.

## `TableModel`: what an online source must fill in

A new immutable snapshot every time anything changes. Field by field:

| Field | Offline (today) | Online (what to put) |
|---|---|---|
| `view` (`SeatView`) | `Engine.viewFor(collectingState ?? state, humanSeat)` | The latest authoritative `state.view`. While collecting, the presentation view `SeatView.presentCompletedTrick(prev, next, lastEvent)`. |
| `legal` (`List<Move>`) | `Engine.legalActions` when it is my turn, not collecting and no result waiting; else `[]` | The server's `state.legal`, but `[]` while `collecting`, while `awaitingHandAck`, or while a move is pending. **Only this list enables controls.** |
| `collecting` | `collectingState != null` | `true` for the 950 ms collection hold (`trickPauseProvider`). Queue `state` messages that arrive meanwhile and apply them in order afterwards. |
| `awaitingHandAck` | the saved hand result is not yet acknowledged | During the server's hand-end pause: I haven't sent `handAck` yet (`handToAck`), or I have and others are still reading (only when the server reports `handAck`; my own ack is remembered in `ackedHandProvider` until the server lists me). Closes when the pause ends. |
| `busy` | `GameSession.busy` | Input locked: a pending action, reconnecting, or a bot playing for me. |
| `canSkip` | `GameController.canSkip` | `state.canSkip`. The vote count is in `online.skip`. |
| `error` | `GameSession.error` | A sentence for the cream banner (its Retry calls `retry()`), or `null`. |
| `subtitle` | `'Easy bots'` | `'Room 482913'`. Shown as "Hand n · subtitle". |
| `handResultRevealForced` | `resultRevealForced(r, log)` (log for old saves) | `view.lastHandResult?.revealForced ?? false`. |
| `labels` (`SeatLabels`) | `SeatLabels(humanSeat)`: You / Partner / East / West | `SeatLabels(mySeat, names: [...4 names by seat])`. My seat is still "You". Plates then add a "Partner" / "Opp." tag. |
| `online` (`OnlineExtras?`) | `null` (nothing extra is drawn) | `connection` (header dot), `seats[i].connected` / `.botControlled` (plate dot, "Bot · for Rahul"), `turnDeadline` (on the **local** clock, offset already applied) and `turnLimit` (the server's `turnLimitMs`; the 45 s / 30 s phase default only for an older server) for the gold/red ring. `VoteCount`s (`done`, `total`, `mine`, `complete`): `handReady` ("Continue · Ready 2/4", then "Waiting for others (2/4)…"), `skip` ("Skip 1/2", disabled after my vote, "Skipping…" when complete), `rematch` ("Rematch 2/3", post-match lobby only). `reconnectAttempt` / `nextRetryAt` / `serverUnreachable` for the reconnect banner. |

`TableModel.none(error: ...)` means there is nothing to draw: offline, no
match; online, not joined or synced yet. The table then shows only the error
banner and a Home button. An online lobby or "Rejoining…" screen should
normally cover this state before `TableScreen` is shown.

`matchOver` is derived (`!collecting && view.phase == matchEnd`).

### Rendering rules the table applies (so sources don't have to)

- The Hand Result panel is shown when `awaitingHandAck && !collecting`. The
  Match Result panel is shown when `matchOver` and no hand result waits.
  The final hand's result always shows first ("Hand n · final hand"), then
  the match result: offline because its acknowledgement is saved, online
  because `awaitingHandAck` stays true at match end until I press Continue
  (remembered only in `ackedHandProvider`; nothing is sent, and it works
  while reconnecting).
- Online extras that the table draws: the reconnect banner ("Reconnecting…
  attempt 3 · retrying in 4 s", ticking; "Can't reach the server" with Retry
  when `serverUnreachable`), the vote counts above, and the host-change banner
  (`OnlineTableScope` wraps the table in `HostChangeToast(banner: true)`,
  which takes `hostChange.message` once, calls `clearHostChange()` and
  hands the message down through `HostChangeNotice` for 4 s;
  `OnlineBannerSlot` draws it as a maroon/gold `HostChangeBanner` above the
  table, so it never covers the hand or the actions. The lobby shows a
  themed floating SnackBar instead).
- Online labels that grow ("Continue · Ready 2/4", "Skipping…", "Rematch
  2/3") scale down on a narrow screen instead of being cut. Offline labels
  and widgets are unchanged.
- On a change from `collecting` to `awaitingHandAck` for the same hand, with
  `revealTrick == 8` and `handResultRevealForced`, `TableScreen` keeps the
  finished-trick view up for `lastTrickRevealHold` (1.5 s), then shows the
  result. This works for both sources, because it only compares models.
- Nobody is on turn (no glow) while `collecting`, while a result waits, or
  at match end.
- The collecting trick drawn is `view.completedTricks.last`.

## `MatchCommands`

| Method | Offline | Online |
|---|---|---|
| `Future<String?> play(Move)` | `GameController.play` | Guard (`busy`, `move ∉ legal`), set pending, send `action{actionId, expectedVersion, move}`. Return `null` once sent or accepted, or the rejection reason (shown in a SnackBar). |
| `Future<void> acknowledgeHand()` | saves the acknowledgement | `ackHand()` (sends `handAck`), and remembers the hand in `ackedHandProvider` |
| `Future<void> skip()` | `skipToHandEnd` | `skipVote(true)` |
| `Future<void> retry()` | `GameController.retry` | reconnect now, or resend the pending action |
| `void clearError()` | `GameController.clearError` | clear the banner |
| `Future<void> playAgain()` | `newMatch(sameDifficulty)` | `rematchVote` |
| `void leave(BuildContext)` | `context.go('/29')` | confirm during a match, send `leaveRoom`, clear `ActiveRoom`, go to `/friends` |

Every Home button on the table (header, match result, empty table) calls
`leave(context)`.

## Engine helpers for online

- `SeatView.presentCompletedTrick(prev, next, PlayedCard last)` builds the
  collection view from two views and `lastEvent`. Use it when
  `lastEvent.move is PlayCardMove && prev.currentTrick.length == 3`.
  `packages/engine_29/test/presentation_test.dart` tests it for
  equality with the offline `trickCollectionState(...)` for every seat and
  every trick of whole matches.
- `SeatView.fromJson` / `Move.fromJson` for the wire.
