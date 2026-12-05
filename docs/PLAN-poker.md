# Plan: Poker + generic "Card Games" app (2026-12-05)

The user asked for Poker alongside 29: the same "Play with bots" (Easy/Hard) and "Play with friends" modes. The app gets a generic name, and you choose 29 or Poker inside it.

## Decisions (defaults; the user can change them)
- **Variant:** No-Limit Texas Hold'em.
- **Table size** (user decision, 2026-12-05):
  - **Offline:** always 6 players (you + 5 bots), no choice.
  - **Online:** the host picks 2–10 players when creating the room and can change it in the lobby. Empty seats can be filled with Easy/Hard bots.
- **Format: sit-and-go.**
  - Everyone starts with 1,000 chips.
  - Blinds 10/20 and rise every 10 hands (10/20, 15/30, 25/50, 50/100, 75/150, 100/200, 150/300, 200/400, …).
  - No antes in v1.
  - The match ends when one player holds all the chips.
  - Offline, a human who busts sees the result screen with **Play again**, or can **Watch** the bots finish.
- **Play chips only.** No real money, no purchases tied to poker in v1.
- **Rules details:**
  - Dealer button, small/big blind.
  - Heads-up rule: the button posts the small blind and acts first preflop, last postflop.
  - Min-raise = the last full raise size (at least the big blind).
  - All-in with side pots.
  - A short all-in raise doesn't reopen betting to players who already acted.
  - Showdown order: the last aggressor shows first. In v1, everyone still in shows at showdown (no mucking), which keeps it simple.
  - Odd chips go to the first winner left of the button.
  - Ties split the pot.
  - Best 5 of 7 cards, standard ranking (A can be low in A-2-3-4-5).
- **App name:** "Card Games" (Android label and the in-app title). The package ID stays `com.example.twentynine` for now (the final ID is still the user's decision).

## Architecture
```
packages/engine_29      (existing, unchanged)
packages/poker_engine   (NEW, pure Dart, no Flutter)
server/                 (rooms get a `game` field: "29" | "poker")
app/                    (game picker; 29 code unchanged; new app/lib/src/poker/**)
```

### packages/poker_engine: contract (other agents code against this)
Same style as engine_29: immutable state, `Engine.apply(state, action) -> Accepted | Rejected`, JSON round-trip, deterministic seeded RNG, per-seat views with no leaks.
- `PokerConfig { int seats (2..6); int startingStack = 1000; List<BlindLevel> levels; int handsPerLevel = 10; }`
- `PokerState` (JSON `format: 1`), with fields:
  - **match:** `matchSeed`, `stateVersion`, `config`, `handNumber`;
  - **table:** `button`, `stacks[seat]`, `busted[seat]`;
  - **hand:** `phase` (`preflop|flop|turn|river|showdown|handEnd|matchEnd`), `board` (0–5 cards), hole cards per seat (private), `committed[seat]` this street, `totalCommitted[seat]` this hand, `folded[seat]`, `allIn[seat]`;
  - **betting:** `turn` (seat or null), `currentBet`, `minRaiseTo`, `lastAggressor`, `pots` (main and side, with eligible seats);
  - **results:** `lastHandResult` (winners per pot, amounts, shown hands with hand category names, e.g. "Two pair, Kings and 9s"), `winner` at match end.
- **Moves:**
  - `FoldMove`, `CheckMove`, `CallMove`, `BetMove(amountTo)` and `RaiseMove(amountTo)`, `AllInMove`; amounts are the street total ("raise to").
  - `NextHandMove` is not needed: the engine deals the next hand at once and keeps `lastHandResult`, like engine_29.
- `PokerEngine.newMatch({required int matchSeed, required PokerConfig config})`
- `PokerEngine.legalActions(state, seat)` returns the legal moves. Bet and raise come as one `RaiseRange{min,max}` descriptor plus helper presets (½ pot, ¾ pot, pot, all-in) clamped to legal amounts.
- `PokerEngine.apply(state, PokerAction{seat, move})` returns Accepted/Rejected.
- `PokerEngine.viewFor(state, seat)` returns a `PokerSeatView` with:
  - own hole cards only, and others' hole cards only when shown at showdown;
  - public stacks, bets, pots, board and the history of this hand's actions;
  - `toJson`/`fromJson`.
- **Hand evaluator:** `evaluate7(cards) -> HandRank` (comparable; category plus kickers; `describe()`). It must be fast, because Hard bot equity uses it thousands of times per decision.
- **Bots:** `PokerBot.choose(PokerSeatView v, List<PokerMove> legal, Rng rng)`. They must be isolate-sendable and const-constructible.
  - **EasyPokerBot:**
    - loose-passive: calls too often, rarely raises, small random bluffs, folds trash to big bets;
    - beatable by a sensible human.
  - **HardPokerBot:**
    - preflop: position-aware opening and 3-bet ranges by stack depth in big blinds, including push/fold when short (under about 12 bb);
    - postflop: Monte Carlo equity against opponents' estimated ranges (narrowed by their actions), pot odds and implied odds, bet sizing by board texture, some balanced bluffs and semi-bluffs, and no calling off light;
    - it must beat EasyPokerBot clearly in simulation (tests assert a win-rate threshold) and decide in under about 300 ms on a phone.
- **Tests:** evaluator correctness (all categories, kickers, wheel, ties); side pots with 3 all-ins of different sizes; heads-up blinds and order; min-raise and short all-in reopening; JSON round-trip and resume; no hidden-card leaks in views; a 10k random-match simulation with chip conservation (total chips constant); Hard beats Easy.
- `docs/POKER-RULES.md`: the rules above, written clearly.

### App (Flutter)
- **Shell:**
  - The Home screen becomes a **game picker**: two big tiles, **29** and **Poker**, in the royal maroon & gold theme.
  - Picking a game opens that game's hub: **Play with bots** (Easy/Hard, plus a player count for poker), **Play with friends**, **Rules**.
  - The existing 29 Home content moves into the 29 hub unchanged in behaviour. "Rejoin room" and resume stay working.
  - Rename the label and title to "Card Games".
- **Poker (`app/lib/src/poker/**`):**
  - `PokerController` (Riverpod; bots run in `Isolate.run`; delays like 29; autosave and resume with its own save file).
  - Poker table screen, portrait and landscape:
    - an oval felt with up to 6 seat plates (name, stack, current bet chip, dealer button, SB/BB, folded/all-in state, a turn-timer ring online);
    - the board cards in the middle and the pot(s);
    - your 2 hole cards big at the bottom;
    - action bar: Fold / Check or Call N / Raise with a slider and presets (½ pot, ¾ pot, Pot, All-in);
    - hand-result banner ("Rahul wins 340 with a Flush"), with showdown cards revealed;
    - match result screen.
  - Reuse `PlayingCard` from the 29 UI.
  - Same layout rules as 29: test at 360x580, 360x640, 412x915 and 700x284 / 740x336, with nothing cut off or overlapping.
- **Online:**
  - The protocol gets `game` on create; the server runs a `PokerRoomActor` with the same guarantees (single writer, idempotent actionIds, stale-version rejection, SQLite persistence, timers with bot takeover, reconnect).
  - Poker seats 2–10; the host picks the seat count and bots.
  - The app's friends lobby shows the game, and the poker table works online.

## Ownership (parallel agents)
| Agent | Owns | Phase |
|---|---|---|
| Poker engine | `packages/poker_engine/**`, `docs/POKER-RULES.md` | 1 |
| App shell | `app/lib/src/app.dart` (routes/title), `app/lib/src/ui/home_screen.dart`, new `app/lib/src/ui/hub/**`, AndroidManifest label, related tests | 1 |
| Poker app (offline) | `app/lib/src/poker/**`, `app/test/poker/**`, app pubspec dependency on poker_engine | 2 (after the engine API exists) |
| Poker online | `server/**` poker parts, `app/lib/src/online/**` poker parts, poker lobby/table online wiring | 2 |

The main session verifies (engine, server, app tests twice), commits, pushes, and updates HANDOFF.md.
