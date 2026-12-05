# Poker rules (No-Limit Texas Hold'em, sit-and-go)

These are the rules that `packages/poker_engine` implements. The engine is
the referee: the app and the server only show what it says.

## 1. The match

- Offline: always 6 players (you and 5 bots). Online: the host picks 2 to 10
  players, and can fill empty seats with bots.
- Everyone starts with **1,000 chips**. Chips are play chips only.
- The match is a **sit-and-go**: you play hand after hand until one player
  holds every chip. That player wins the match.
- A player who has no chips left after a hand is **out** (busted). If two
  or more players go out in the same hand, the one who started that hand
  with fewer chips is placed lower. If they started the hand with the same
  number of chips, the one sitting nearer the button's left (earlier in the
  dealing order) is placed lower.

### Blinds

There are no antes. Two forced bets start each hand:

- the **small blind**, posted by the player to the left of the dealer button;
- the **big blind**, posted by the next player to the left.

The blinds go up every **10 hands**:

| Hands   | Blinds  |
|---------|---------|
| 1–10    | 10/20   |
| 11–20   | 15/30   |
| 21–30   | 25/50   |
| 31–40   | 50/100  |
| 41–50   | 75/150  |
| 51–60   | 100/200 |
| 61–70   | 150/300 |
| 71–80   | 200/400 |
| 81–90   | 300/600 |
| 91–100  | 400/800 |
| 101–110 | 500/1000 |
| 111–120 | 700/1400 |
| 121–130 | 1000/2000 |

After that, the blinds double every 10 hands.

A player who cannot cover a blind posts everything they have and is
all-in. If the big blind is short, the other players only need to match the
biggest blind actually posted (blinds 10/20 with a big blind of only 5: a
call is 10). A raise must still be at least a full big blind (here, to 30).
If nobody else can bet against the small blind, it does not act: the hand is
played out and the part of its blind that the big blind could not match goes
back to it.

### The dealer button

The button moves one seat to the left (to the next player still in the
match) every hand. The first button is chosen at random.

**Heads-up (two players left):** the button posts the small blind and acts
**first** before the flop, then **last** on every later street.

## 2. A hand

1. Each player gets two private cards (**hole cards**), dealt one at a time
   starting left of the button.
2. **Preflop** betting. The first player to act is the one left of the big
   blind (heads-up: the button).
3. The **flop**: three shared cards face up on the table (the **board**).
   Betting.
4. The **turn**: a fourth board card. Betting.
5. The **river**: a fifth board card. Betting.
6. **Showdown**, if two or more players are still in.

After the flop, betting starts with the first player still in to the left of
the button. A card is burned (set aside unseen) before the flop, the turn
and the river.

If everyone but one player folds, that player wins the pot at once and no
cards are shown.

If all players still in are all-in (or all but one), there is no more
betting: the rest of the board is dealt and the hand goes to showdown.

The next hand is dealt straight away; the result of the hand just played is
kept so it can be shown on screen.

## 3. Betting

On your turn you may:

- **Fold**: give up the hand. (Only when there is a bet to call; if you can
  check, you check instead.)
- **Check**: pass without betting, when there is nothing to call.
- **Call**: match the current bet. If you have fewer chips than that, you
  call with everything (all-in).
- **Bet**: the first bet on a street after the flop. The minimum bet is the
  big blind.
- **Raise**: increase the current bet. Before the flop the big blind counts
  as the opening bet, so the first voluntary increase is a raise.
- **All-in**: put in every chip you have.

This is **no-limit**: you can bet or raise any amount up to all your chips.

Amounts are always the **total for this street** ("raise to 120"), not the
amount added.

### Minimum raise

A raise must be at least as big as the **last full bet or raise on this
street** (and never less than the big blind).

Example, blinds 10/20: a player raises to 60 (a raise of 40). The next
raise must be to at least 100. If someone then raises to 250 (a raise of
150), the next raise must be to at least 400.

You may always go all-in for less than a minimum raise.

### A short all-in does not reopen the betting

If a player goes all-in for **less than a full raise**, the players who have
already acted on this street may only **call or fold** when the action comes
back to them. They may raise again only if a full raise has been made since
they last acted. Players who had not yet acted may still raise as normal.

Example, blinds 10/20: Ann raises to 100 (a raise of 80). Ben calls 100.
Cara goes all-in for 150 (a raise of only 50). Dev, who has not acted yet,
may raise; the minimum raise is to 230. Dev just calls. When the action gets
back to Ann and Ben, they may only call the extra 50 or fold.

Each short all-in is judged on its own.

The same goes for an all-in **bet** smaller than the big blind after the
flop: players who have already checked may only call or fold, and the
smallest raise is the all-in amount plus one big blind.

### Uncalled bets

If a bet or raise is not fully called, the part nobody matched goes straight
back to the player who made it before the pot is awarded.

## 4. Showdown

Each player still in makes their best five-card hand from their two hole
cards and the five board cards (any combination: both, one or none of their
own cards). Everyone still in shows their cards (no mucking). The last
player who bet or raised on the final betting street shows first; if
everyone checked, the first player left of the button shows first. The rest
show in order around the table.

### Hand ranking (best first)

1. **Straight flush**: five in a row, all the same suit. The best is A-K-Q-J-10
   (a **royal flush**).
2. **Four of a kind**: four cards of one rank.
3. **Full house**: three of one rank plus two of another ("Kings full of 3s").
4. **Flush**: five cards of the same suit.
5. **Straight**: five ranks in a row. The ace can be high (A-K-Q-J-10) or low
   (5-4-3-2-A, the lowest straight); it cannot wrap round (Q-K-A-2-3 is not a
   straight).
6. **Three of a kind**.
7. **Two pair**.
8. **One pair**.
9. **High card**.

Suits never rank: hands that are equal after all five cards **split** the pot.

Within a category, the higher ranks win, then the remaining cards
(**kickers**) in order. For example, A-A-K-8-5 beats A-A-Q-J-10; and with two
pair K-K-9-9, the fifth card decides.

### Split pots and odd chips

When a pot is split, it is divided as evenly as possible. Any odd chips left
over go one at a time to the winners in seat order, starting with the first
winner to the **left of the button**.

## 5. All-ins and side pots

You can never win more from each opponent than you put in yourself. When a
player is all-in with fewer chips than others are betting, the chips are
split into a **main pot** and one or more **side pots**:

- The main pot holds, from every player, up to the amount the smallest
  all-in player put in. Everyone still in can win it.
- Each side pot holds the next layer of chips, and only the players who put
  chips into that layer can win it.
- Chips from players who folded stay in the pots, but those players can't win
  anything.

Each pot is awarded separately, to the best hand among the players who can
win it.

### Worked example 1: three all-ins of different sizes

Four players: Ann has 100 chips, Ben 300, Cara 600 and Dev 1,000. Before the
flop Cara goes all-in for 600, Dev calls 600, Ann goes all-in for 100 and Ben
goes all-in for 300.

| Pot        | Layer      | Built from                | Amount | Who can win it   |
|------------|------------|---------------------------|--------|------------------|
| Main pot   | 0–100      | 100 × 4 players           | 400    | Ann, Ben, Cara, Dev |
| Side pot 1 | 100–300    | 200 × 3 (Ben, Cara, Dev)  | 600    | Ben, Cara, Dev   |
| Side pot 2 | 300–600    | 300 × 2 (Cara, Dev)       | 600    | Cara, Dev        |

Dev bet 600 but nobody else could match more than 600, so nothing comes back
to him in this case. (If Dev had gone all-in for 1,000 instead of calling,
the 400 nobody matched would be returned to him first.)

At showdown Ann has a pair of aces, Ben kings, Cara queens and Dev only
seven-high:

- Ann wins the main pot: **400**.
- Ben has the best hand among Ben, Cara and Dev: **600**.
- Cara beats Dev for side pot 2: **600**.

Ann turned 100 into 400, Ben 300 into 600, Cara broke even and Dev lost 600.

### Worked example 2: a folded player's chips, and a split side pot

Three players see a flop after each put in 100 (pot 300). On the flop Eve
goes all-in for her last 50. Finn raises to 250 and Gus calls 250.

| Pot        | Built from                          | Amount | Who can win it |
|------------|-------------------------------------|--------|----------------|
| Main pot   | 100 × 3 preflop + 50 × 3 on the flop | 450    | Eve, Finn, Gus |
| Side pot   | 200 × 2 (Finn, Gus)                 | 400    | Finn, Gus      |

On the turn Finn bets 300 and Gus folds. Nobody calls Finn's 300, so it goes
straight back to him. Gus's 250 stays in the pots, even though he can no
longer win them, so the side pot now has Finn as its only contender.

At showdown Eve's two pair beats Finn's one pair. Eve wins the main pot of
**450**; Finn takes the side pot of **400**, which only he could win.

If instead Eve and Finn had tied, they would split the 450 main pot, 225
each, and Finn would still take the side pot alone.

## 6. Differences from casino rules (v1)

- There are no antes, no straddles and no time bank. Online, a player who runs
  out of time (30 s) checks if possible, otherwise folds; after two timeouts in
  a row a bot plays the seat until the player taps "I'm back".
- Everyone still in at showdown shows their cards; you can't muck.
- The button simply moves to the next player still in the match each hand
  (no "dead button"). So when players bust, someone can post the big blind
  twice in a row (for example when the button busts with three players
  left).
- A short big blind is only matched, not topped up: casinos usually make
  everyone call the full big blind; here a call is the bigger blind actually
  posted (see "Blinds").
- If several short all-ins together add up to a full raise, they still don't
  reopen the betting: each one is judged on its own.
- If you can check, you cannot fold.
