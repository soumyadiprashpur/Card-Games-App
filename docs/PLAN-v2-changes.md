# Plan: rule corrections (bidding duel, 6 trump options), Skip, 6s scoreboard, UI rework

## Context
You tried the app and corrected how your 29 is played. The engine (ruleset v1.3) currently:
- runs a simple round-robin auction (after East bids, North acts next)
- hides trump only as one of the bidder's 4 cards placed face down

What you want instead:
- **Bidding** as a duel between two players at a time, with a right to "hold" (equal the bid)
- **Trump** chosen from 6 options: ♠, ♥, ♦, ♣, Joker, 7th card
- **Skip**, offered once the bid is achieved, or once the opponents have 13+ points (if a K–Q pair could still be shown) or 28 − bid + 1 points (if not)
- **Score** shown with two sixes per team
- **New UI** in both portrait and landscape, with an animation of the 4 trick cards flying to whoever won the trick

This changes the rules engine, its tests and the bots, so it becomes **ruleset v2.0**. The UI rework starts with a mockup for you to approve.

## 1. Ruleset v2.0 (`docs/RULES.md`), your answers written up
**Bidding duel.** Seats in order from the dealer's right (anticlockwise), e.g. S, E, N, W.
- The first two seats duel. The first seat is the **holder**, the second the **challenger**.
- The holder opens: bid 16–28, or pass. If the holder passes before any bid, the next seat in line becomes the new holder and opens.
- The challenger must **bid higher** or pass.
- The holder answers a challenger's bid by **holding** (equalling it, shown as "Hold 17") or bidding higher. Or the holder passes.
- When either player passes they're out. The one remaining (**the duel winner holds**) duels the next seat to enter, and so on.
- The last player left wins the contract. If all four pass, the hand is thrown in (⚠ as before).
- Example: S 16 → E 17 → S holds 17 → E 18 → S passes → E (holder) vs N → …
- A challenger facing 28 can only pass. A bid of 28 no longer ends the auction on the spot, because the holder may hold 28.

**Choosing trump** (after the first 4 cards, before doubling). The bidder secretly picks one of **6 options**, all always offered:
- **♠ / ♥ / ♦ / ♣:** a secret choice; no card is set aside.
- **Joker:** no trump, but it stays hidden. When someone calls for a reveal, "No trump" is shown. The caller has no trump to play, so they may play any card.
- **7th card:** after the second deal, the bidder's 7th card (the 3rd card of their second batch of 4) sets trump. The bidder sees it, but it's set aside face down and can't be played until trump is revealed. Today's face-down and forced-reveal rules apply to it.

**Effects of the new trump options:**
- **Never revealed:** with a suit or Joker, trump can stay hidden all hand. In that case trump had no power and play was as if there were no trump (⚠ confirm). The "trump always revealed by trick 8" rule now holds only for 7th card.
- **Marriage** needs a revealed trump *suit*, so it's impossible with Joker.
- **Unchanged:** doubling, the bidder's-right first lead, CallReveal and must-play-trump, mid-trick reveal (⚠), scoring and ±6.
- **Worked examples** get rewritten: duel/hold auctions, all 6 trump options, Joker reveal, a 7th-card forced reveal, and a never-revealed suit. The full-hand replay H1 gets regenerated.

## 2. Engine changes (`packages/engine_29`)
- **`state.dart`:**
  - Add `auctionHolder`, `auctionChallenger` and `nextEntrant` (index into the seat order starting at the dealer's right).
  - Add `trumpChoice` (enum `TrumpChoice { spades, hearts, diamonds, clubs, joker, seventhCard }`).
  - `trumpSuit` becomes null for Joker. `faceDown` is used only for 7th card.
  - The JSON `format` goes to 2.
- **`moves.dart`:** `ChooseTrumpMove(TrumpChoice)` replaces `ChooseTrumpMove(Card)`. A hold is a `BidMove` equal to the current bid, offered to the holder only.
- **`engine.dart`:**
  - Rewrite `_onBid`/`_onPass` and the auction part of `legalActions` for the duel.
  - `_onChooseTrump` stores the choice. For 7th card, `_secondDeal` sets `faceDown` from the bidder's batch.
  - `_reveal` handles Joker, a secret suit and 7th card.
  - The marriage check requires `trumpSuit != null`.
  - New `Engine.canSkip(state)`, implementing **your Skip rule**. During play, Skip is offered when either:
    1. the bidding team's points ≥ the bid (the target, adjusted by any marriage already claimed), or
    2. the opponents' points ≥ a threshold:
       - **13** if a K–Q pair could still be shown;
       - otherwise **28 − bid + 1**. For example, bid 20 → opponents need 9.

    "A pair could still be shown" uses only public information, so the button never hints at a hidden trump. It's true when no pair has been claimed yet and the K and Q of a possible trump suit are both unplayed: the revealed suit if trump is revealed, any suit while trump is hidden, and never once Joker is revealed.

    Skip only fast-forwards: the remaining tricks are actually played out by the bot logic, so the score is always computed by the normal rules.
- **`view.dart`:** `trumpChoice` is visible only to the bidder until the reveal, then to everyone. No leak of Joker vs suit.
- **`bots.dart`:**
  - Auction: hold when the hand estimate ≥ the current bid.
  - Trump choice: longest suit; Joker if no suit has 2+ cards; 7th card rarely, only with a weak 4-card hand.
  - Re-tune Medium and re-check that it beats Easy.
- **Tests (`test/`):**
  - Rewrite the golden tests for v2.0.
  - Add duel/hold transition tests, every trump option, `handDecided` cases, and an info-leak check that `trumpChoice` stays hidden.
  - Update the simulation invariants: "revealed by trick 8" only for 7th card.
  - Keep the resume test and the 10k simulation.

## 3. Mockup first (needs your approval)
Build an HTML mockup **Artifact** of the game table in **portrait and landscape** showing:
- the 4 seats and the current turn
- your hand
- bid controls with **Hold**
- the **6-option trump picker**
- the **Skip** button
- the **sixes scoreboard**

Scoreboard: each team has a red 6 and a black 6. A positive score shows that many pips on the red 6, a negative score the same on the black 6, and 0 leaves both covered.

You review it, and Flutter work starts only after the design is agreed.

## 4. Flutter UI rework (`app/lib/src/ui/`) after approval
- `table_screen.dart`: a responsive layout. `LayoutBuilder` picks portrait or landscape by aspect ratio, and both orientations are allowed.
- New widgets:
  - `six_score.dart`: a 6-card with pips revealed or covered, red and black.
  - `trump_picker.dart`: the 6 options.
  - `trick_area.dart`: after the 4th card, a short pause, then the 4 cards **slide to the winner's seat and fade** (about 400 ms).
- Bid panel: Pass, the higher bids, and **Hold N** when you're the holder.
- **Skip** button during play when `Engine.canSkip` is true. The controller then fast-plays the remaining tricks with no delay (your cards chosen by the Medium bot logic) until the hand ends.
- `game_controller.dart`:
  - add `skipToHandEnd()`
  - add a pause after each trick so the animation shows before the next bot move
  - bump the save `format` to 2 (old saves are set aside safely; the loader already handles that)

## 5. Order of work (each step verified before the next)
1. RULES.md v2.0 with examples.
2. Engine + tests.
3. Bots + strength check.
4. Mockup → your approval.
5. Flutter rework.
6. App tests and emulator checks in both orientations.

Then update PLAN.md, CHECKLIST.md and the in-app Rules screen.

## 6. Verification
- `dart test` in the engine:
  - golden tests for every new example
  - duel/hold paths (including holder passing first, holding 28, all pass)
  - all 6 trump choices
  - Joker reveal (any card legal, no marriage)
  - 7th-card forced reveal
  - `canSkip` cases:
    - bid made
    - opponents at 12 vs 13 with a pair possible
    - opponents at exactly 28 − bid + 1 with no pair possible
    - trump hidden vs revealed
    - Joker revealed
  - info-leak check (scrambling hidden cards and the hidden trump choice changes nothing)
  - 10k simulation
  - resume identical
- Medium beats Easy on games it hasn't seen.
- `flutter test`: full matches at phone sizes in **portrait and landscape** with no layout errors, the Skip flow, the trump picker showing 6 options, Hold offered only to the holder, and the sixes showing the right pips for scores −6…+6.
- Emulator: screenshots in both orientations, and the trick-collection animation seen running.

## Open items (⚠ to confirm with your players)
- all four pass → thrown in
- mid-trick reveal applies to the whole trick
- trump never revealed → played as no trump
