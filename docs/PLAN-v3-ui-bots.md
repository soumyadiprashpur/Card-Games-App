# Plan v3: clear table UI, trump reveal, stronger bots (2026-12-03)

Source: user feedback after playing, plus 5 reference screenshots of other 29 apps
(TRUMP card on the table, big cards, Last-hand and Skip buttons, bid bubbles, clear points),
and three audit agents (code vs references, trump-reveal flow, live emulator).

User requirements (verbatim intent):
1. "The trump revealing thing should be updated."
2. "The app should be easy to use and clearly all things should be visible."
3. "If I set the trump then it should properly be visible what I have set, and also if the
   trump is revealed to everyone or it is only known to me."
4. Bots: only **Easy** and **Hard** (Medium is renamed Hard).
   - Hard: all three bots play as strongly as possible.
   - Easy: my **partner is strong** (Hard), the **two opponents are weaker** (today's Medium).

Keep: royal maroon & gold theme, ruleset v2.0 (no rule changes), sixes for the match score,
both orientations, the trick-collect animation.

---

## A. Engine: record the reveal (packages/engine_29)
- `MatchState`/`MatchDraft`/JSON: add `int? revealedBy`, `int? revealTrick` (1-based trick number in
  which trump was revealed) and `bool revealForced` (true when the 7th card was played to reveal).
  Set them in `_reveal` for both CallReveal and the forced 7th-card play; reset them at hand start.
  New JSON keys are read as optional, so format-2 saves still load (no format bump).
- `SeatView`: expose all three. They are public information (only set once trump is revealed).
- `HandResult`: add `Suit? trumpSuit`, `bool trumpRevealed` and `int? revealedBy`, so the result
  panel can say "Trump ♥ Hearts (7th card) · revealed by West in trick 3" or
  "Trump ♣ Clubs · never revealed". Read as optional in JSON.
- Tests: golden or unit tests for a called reveal, a forced 7th-card reveal, a Joker reveal and a
  never-revealed hand; the info-leak test still passes (the new fields are null before the reveal).

## B. Bots (packages/engine_29/lib/src/bots.dart + new file(s))
- `HardBot`: Monte-Carlo determinization (PIMC). It uses only `SeatView`, legal moves and the given
  `Rng`, so it stays deterministic and resume-safe and passes the info-leak test.
  - **Sampling:** worlds are dealt consistent with the view: unseen cards split by hand counts,
    known voids (a seat that didn't follow suit has none of that suit), the bidder's face-down card,
    and the hidden trump choice for non-bidders, weighted by inference from bidding where cheap.
  - **Moves:** each legal move (including CallReveal and ClaimPair) is evaluated across the sampled
    worlds by play-out to the end of the hand: a fast heuristic policy, with exact search when few
    cards remain. The objective is the hand result (made or set × multiplier); card-point margin
    breaks ties.
  - **Other decisions:** bidding, trump choice (all 6 options) and doubling/redoubling are decided
    by simulation or simulation-tuned rules, not fixed thresholds.
  - **Time budget:** about 150 ms average per decision and at most about 400 ms in `dart test` (JIT).
  - **Strength:** Hard beats Medium by a clear margin on seeds it hasn't seen (duplicate deals or
    seat-swapped matches), with the result reported.
- `MediumBot` stays as the Easy-mode opponent, and `EasyBot` stays for tests.
- Simulation tests stay under about 3 minutes in total.

## C. App: difficulty and controller
- `Difficulty { easy, hard }`. Saves containing `"medium"` load as `hard`.
  `botFor(seat, humanSeat)`: Hard → `HardBot` for all three. Easy → `HardBot` for the partner and
  `MediumBot` for the opponents.
- Skip fast-play uses `HardBot` for the human's cards.
- Hard-bot thinking runs off the UI thread (`Isolate.run`), behind a provider that tests override
  to run synchronously.
- After any trump reveal, the bot loop waits `revealPauseProvider` (about 1200 ms; zero in tests)
  so the reveal banner can be read before the next card is played.
- Home difficulty dialog shows Easy ("Strong partner, weaker opponents") and Hard ("Everyone plays
  their best").

## D. Table UI (app/lib/src/ui)
### D1. TRUMP slot on the felt (main fix)
A labelled **TRUMP** card in the bottom-right of the felt, sized about like a trick card. It appears
once a contract exists. It has these states:

| Who / when | Shows | Caption |
|---|---|---|
| Not bidder, hidden | card back | "TRUMP · hidden" + "<Bidder> chose" |
| **I am bidder, hidden** | my choice face-up but dimmed with a lock badge (♥ / JOKER / 7th card; with 7th card, the actual card) | **"🔒 Only you know"** |
| Revealed (anyone) | ivory face, big suit symbol in suit colour, or for 7th card the actual card; gold glow | **"👁 Revealed to everyone"** + "by West · trick 3" |
| Revealed Joker | plum tile "NO TRUMP" | "👁 Revealed · Joker" |

- **Flip animation:** rotateY, about 450 ms, when the trump is revealed.
- **Reveal banner:** a centred gold banner for about 2.5 s, e.g. "West revealed trump: ♥ Hearts",
  "Partner revealed: JOKER · no trump", or "North played the 7th card: J♥ · Hearts is trump".
- **Calling for a reveal:** when `CallRevealMove` is legal, the slot pulses gold with "Tap to
  reveal", and a big gold **Reveal trump** button appears. Both open a confirm dialog: "Reveal trump?
  Everyone will see it. If you then hold a trump you must play it." For the bidder it reads "Reveal
  your trump (♥ Hearts)?".
- **Forced 7th card:** the slot is tappable with the prompt "You must reveal and play your 7th card
  (J♥)". The 7th card leaves the hand row and lives in the slot.
- **Top-bar trump chip** (always visible):
  - "Trump: hidden" with a card-back icon;
  - for the bidder before the reveal, "♥ Hearts 🔒 only you";
  - after the reveal, "♥ Hearts 👁 everyone" or "No trump 👁".
- **Trump cards marked:** once the viewer knows trump (the bidder always, others after the reveal),
  trump cards get a small gold corner marker in the hand and in the trick.
- **Prompts name the suit:** "Trump is ♥ Hearts: you must play a Hearts card"; "No Hearts: play any
  card"; "You can't follow ♠: play any card, or reveal trump".

### D2. Clear, big, readable table
- **Header:**
  - one compact row: [Home] [YOUR TEAM <pts> | "<Bidder> bid 18 ×2" + trump chip | <pts> OPPONENTS] [Rules];
  - a slim second row: match sixes (Us/Them) and "Hand N".
  - Hand points are 22–26 px bold, labels 12 px or more.
- **Seat plates:**
  - a circle avatar (initial) with a gold ring that glows on turn;
  - a name tag of 14 px or more, a "D" chip for the dealer and a "BID 18" gavel badge on the bidder;
  - in the auction, a large **bid bubble** next to each seat ("17", "HOLD 17", "PASS"); passed seats dimmed.
- **Your turn:** a large "YOUR TURN" label above the hand, and the hand bar glows; otherwise
  "West is playing…" in 15 px white.
- **Trick cards:** bigger (about 44–90 dp), placed in front of each seat; the winning card is
  gold-ringed with "Won by East" during the hold.
- **Hand:**
  - portrait with more than 4 cards: **two rows of 4**, about 80–90 dp wide;
  - 4 or fewer cards: one big row;
  - landscape: an overlapping fan of about 70 dp cards;
  - playable cards are raised and the others dimmed only when choosing a card.
- **Card faces:**
  - rank about 0.30w and corner suit about 0.26w;
  - a big centre suit;
  - the points badge at 11 px or more in a gold pill.
- **Fixed button row** above the hand: [Last trick] … [Skip]. Skip is disabled until allowed, so
  the layout never jumps; the reason goes in a caption or tooltip.
- **Last trick viewer:** a dialog with the 4 cards by seat, the winner highlighted and the trick
  points; it also notes "Trump revealed in this trick by West" when it applies.
- **Won tricks:** small stacked card-back piles per team with ×N, which open the last-trick viewer.
- **Bidding controls:** a stepper [−] [17] [+], plus **Bid 17** or **Hold 17** and **Pass** (about
  52 dp tall).
- **Double/redouble:** a centred card on the felt, so the hand doesn't jump.
- **Trump picker:** card-shaped tiles, [7th CARD][JOKER] on row 1 and the 4 suits on row 2,
  40–48 px symbols, "you hold N"; a full-width confirm button "Make ♥ Hearts trump". The hand stays
  visible underneath.
- **Text floor:** 12 px secondary, 14–16 px game-state text, high contrast (white/textSoft) for
  anything gameplay-critical.
- **Landscape:**
  - a thin top scoreboard instead of the 170 dp side panel;
  - seat plates, the TRUMP slot and piles around the felt;
  - actions in a column on the right edge;
  - the picker as one row of 6.
- **Hand result panel:** the real trump suit, how it was chosen, and who revealed it and when, or
  "never revealed".

## D3. Extra items from the live emulator audit
- **Two seats highlighted at once** (e.g. West and East): only `view.turn` may glow; investigate and fix.
- **Trick result:** show "East won · 3 pts" during the hold. Don't advance the trick counter or
  "Your turn" until the collect animation ends.
- **Header contrast:** ♠/♣ glyphs must be readable on maroon (use an ivory chip, never dark glyphs on
  maroon). No truncated trump text.
- **Match score clarity:** next to the sixes, show the plain number (e.g. "+3"/"−5"), and a "Match
  point!" warning when a team is one hand from ±6.
- **Hand result timing:** the result dialog must show over the finished hand, not the next deal
  (render the table from the finished hand while `awaitingHandAck`, or hide the felt behind the
  overlay). Add a per-team points summary.
- **Bidding box:** never show "You vs —". Show "Waiting for <seat>" or the opener prompt instead.
- **Doubling:** explain the stakes ("Double: the hand counts ×2"). Make "No double" the default
  (filled) button. While bots decide, the status reads "West is deciding whether to double…".
- **Grammar:** "1 card" vs "2 cards". Explain the corner point numbers via the Last-trick viewer's
  points or the Rules screen.
- **Landscape:** the hint must never overlap the cards.

## E. Order of work (each verified before the next)
1. A (engine reveal info), alone, because it changes engine files everything else compiles against.
2. B (bots) and C+D (app) in parallel by separate agents (no shared files).
3. Verify in parallel: `dart test`, `flutter analyze`, `flutter test`; emulator screenshots in
   portrait and landscape covering each table state and reveal case, compared with the references
   and these requirements; bot strength report.
4. Fix everything found, then re-verify until clean.
5. Update CHECKLIST.md and install on the emulator.

## F. Verification checklist
- [ ] Bidder sees their own trump at all times, with "Only you know" or "Revealed to everyone".
- [ ] Non-bidders see a face-down TRUMP card until the reveal, then the suit, who revealed it and the trick.
- [ ] Bot reveal: banner plus flip, readable before the next card.
- [ ] Human reveal: tap the slot or the Reveal button → confirm → must-play-trump prompt names the suit.
- [ ] 7th card forced reveal and Joker reveal shown correctly.
- [ ] Hand cards are about 80 dp or more in portrait (2×4), and no layout overflow at 360×740, 412×915, 740×360 or 915×412.
- [ ] Last trick, Skip (fixed position), bid bubbles, hand points, your-turn label.
- [ ] Easy/Hard only; old "medium" saves load; Easy partner = HardBot, opponents = MediumBot.
- [ ] HardBot beats MediumBot clearly; decisions within the time budget; the info-leak test passes.
