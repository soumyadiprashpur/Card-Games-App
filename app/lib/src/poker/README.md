# Poker in the app (`lib/src/poker/`)

No-Limit Hold'em sit-and-go on top of `packages/poker_engine` (rules:
docs/POKER-RULES.md). Offline is always 6 players (you + 5 bots); the table
layout handles 2–10 seats so the online table can reuse it.

The table screen draws **only** from a `PokerTableModel` and acts **only**
through `PokerCommands`. It never sees `PokerState`, the controller or the
save. An online client that has a `PokerSeatView` (from the server) can
drive the same screen by overriding two providers.

| File | What |
|---|---|
| `poker_table_model.dart` | The contract: `PokerTableModel`, `PokerCommands`. Pure data, no Riverpod. |
| `poker_table_source.dart` | `pokerTableModelProvider`, `pokerCommandsProvider` (default: offline), `offlinePokerTableModel`, `OfflinePokerCommands`. Import this from widgets. |
| `poker_controller.dart` | `PokerController` / `pokerProvider` (offline match), `PokerSession`, bot thinker/delay providers. |
| `poker_saved_match.dart` | `PokerSavedMatch` (what is saved), bot names, difficulty → bot. |
| `poker_store.dart` | `PokerStore` (`FilePokerStore` = `poker.json` next to the 29 save, `MemoryPokerStore`), `pokerStoreProvider`. |
| `poker_routes.dart` | `PokerDifficulty`, `PokerTableArgs`, `PokerRoutes` (re-exported by `ui/hub/poker_hook.dart`). |
| `poker_text.dart` | Chip amounts ("1,250"), ordinals, header text, hand-result lines. |
| `ui/poker_table_screen.dart` | `PokerTableScreen`, `PokerBotsGate`, `PokerNewTableScreen` (new-match launcher), `pokerContinueButton`. |
| `ui/poker_felt.dart`, `ui/poker_felt_layout.dart` | The oval, plates, pot, board; seat positions for 2–10 seats, portrait and landscape. |
| `ui/poker_seat_plate.dart` | `PokerSeatInfo` (what a plate shows), `PokerPlateBox`, `PokerSeatPlate`, `PokerBetChip`, `PokerMarker`. |
| `ui/poker_actions.dart` | `PokerActionBar` (Fold / Check or Call N / Bet or Raise), `PokerRaisePanel` (presets, slider, "Raise to N"). |
| `ui/poker_panels.dart` | Hand result, bust ("You finished 4th"), match end ("You won the table!"), watching bar, error banner. |
| `ui/poker_card.dart` | `PokerCardFace`, `PokerCardPill` (showdown cards on plates), `PokerCardSlot`. |
| `ui/poker_rules_screen.dart` | `/poker/rules` with a hand-ranking chart. |

## Routes

See `ui/hub/poker_hook.dart`. `/poker/table/<difficulty>/<seats>` (the hub
always sends 6) asks "Start a new match?" if a saved match is resumable,
starts the match and replaces itself with `/poker/table`, the offline table
(wrapped in `PokerBotsGate`). Rules is pushed from the table, so Back returns
to it.

## Providers (override per route for online)

```dart
final pokerTableModelProvider = Provider<PokerTableModel>(...); // default: offline
final pokerCommandsProvider   = Provider<PokerCommands>(...);   // default: offline
```

Both declare `dependencies: const []`, so an online route can mount the same
screen in a nested scope:

```dart
GoRoute(
  path: '/room/:code/poker',
  builder: (_, state) => ProviderScope(
    overrides: [
      pokerTableModelProvider.overrideWith((ref) => ...from the room...),
      pokerCommandsProvider.overrideWith((ref) => OnlinePokerCommands(...)),
    ],
    child: const PokerTableScreen(), // no PokerBotsGate online
  ),
),
```

## `PokerTableModel`: what a source fills in

| Field | Offline | Online |
|---|---|---|
| `view` (`PokerSeatView`) | `PokerEngine.viewFor(state, humanSeat)` | the server's view for my seat (`PokerSeatView.fromJson`). `view.seat` is drawn at the bottom; a spectator view may use -1. |
| `names` (by seat) | "You" + bot names | player names; my seat may stay "You" (result lines then read "You win 340 …"). |
| `legal` | `view.legal` when no result is pending, not busy, no error; else `PokerLegalActions.none` | the server's legal descriptor, but `none` while a result is shown, while an action is pending, or when it isn't my turn. **Only this enables the buttons.** |
| `pendingResults` | `state.recentHandResults` newer than the acknowledged hand | results from the views received since the last Continue (a `state` message may carry several in `recentHandResults`; append each new `handNumber` once). |
| `resultHoleCards` | my hole cards of that hand (saved with each action) | my `myHoleCards` from the last view of that hand (the next view already has new cards). |
| `busy` | an action/save in flight | an action sent and not yet answered, reconnecting. |
| `error` | failed save or bot (Retry calls `retry`) | a sentence for the cream banner, or null. |
| `subtitle` | "Easy bots" | e.g. "Room 4821". Shown in the header after "next level in N hands". |
| `watching` | I'm out and chose Watch | I'm out and staying as a spectator. |
| `canPlayAgain` | true | false if the room has no rematch. |
| `loading` (`PokerTableModel.none`) | the save is being read | joining / waiting for the first view. |

Derived by the model (sources don't compute these): `currentResult`
(`pendingResults.first`), `matchOver` (match end and no result waiting),
`iAmOut`, `showBust`, `turnSeat` (no highlight while a result or the match
end shows), `placeOf(seat)` (from `bustOrder` and `winner`).

### What the table does with it

- During a hand: plates (name, stack, bet chip, D/SB/BB, FOLD dimmed,
  ALL-IN tag, gold ring on turn, "Check"), pot(s), board, my two cards, and
  the action bar for `legal`.
- With `currentResult`: the result's board, payouts (`+340`) and stacks,
  showdown cards on the plates, my result cards, and the result panel with
  one line per pot ("You win 340 with a Flush, Ace high", "Main pot: …",
  "Side pot: Ann and Ben split 600 (300 each) with …"), then who went out.
  Continue → `continueAfterResult()`; the next pending result follows.
- `showBust`: "You finished 4th" with Play again / Watch bots / Home.
- `matchOver`: "You won the table!" or "<name> won the table · You finished
  2nd", Play again / Home.

## `PokerCommands`

| Method | Offline | Online |
|---|---|---|
| `Future<String?> act(PokerMove)` | `PokerController.act` (saved before shown) | guard, send `action{actionId, expectedVersion, move}`; null once sent, or the reason (SnackBar). Amounts are street totals: `RaiseMove(120)` = "raise to 120"; the panel sends `AllInMove` for the top of the range. |
| `continueAfterResult()` | acknowledges `pendingResults.first` (saved) | drop the first pending result locally (and send a hand ack if the server waits for one). |
| `retry()` | clears the error, restarts bots | reconnect / resend. |
| `watch()` | `watchBots()` (bots play on; results auto-advance) | stay as spectator. |
| `newMatch()` | same difficulty and seats | rematch vote. |
| `leave(context, {home})` | `/poker` (or `/` with `home`); the match stays saved | confirm, leave the room. |

## Offline controller

- Bots: Easy → `EasyPokerBot`, Hard → `HardPokerBot` (on `Isolate.run`; on
  failure the Easy bot plays that move). Each bot action waits 600–900 ms
  (`pokerBotDelayProvider`), overlapping the thinking.
- Bots run only while `PokerBotsGate` says so: location exactly
  `/poker/table`, the table route current (not covered by Rules) and the
  app in the foreground. Pausing cancels the pending delay.
- Every accepted action is saved (whole `PokerSavedMatch`, `poker.json`)
  before it is shown; a failed save keeps the previous state and shows the
  error with Retry. The save is read at start-up in the background;
  `pokerResumeBanner` shows "Continue poker" once it is known to be
  resumable.
