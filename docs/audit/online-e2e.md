# Online end-to-end test (2026-12-05, emulator + local SQLite server, HEAD 8d3ff1a)
**Setup:** Tester (the emulator) + headless friends Asha and Ravi (`tool/onlineqa/friend.dart`) + a Hard bot.
- One full match of 5 hands, then a rematch.
- Evidence: app/build/onlineqa-20261204-221707/ (git-ignored).

**PASS:**
- server and APK;
- name prompt, hub, create room (Hard), code read, friends join, lobby (names, teams, ready, dots, "Start with 1 bot?");
- real names on the table, the turn ring on other seats;
- trump privacy as bidder and non-bidder (portrait and landscape);
- reveal flow; Last trick; hand-result gate;
- a friend killed → "Bot · for Asha" after about 70 s → restart → reclaim at the trick boundary;
- our turn timeout → "A bot is playing for you" → "I'm back";
- app killed → Rejoin works;
- **server hard-killed mid-match → Reconnecting → restart on the same SQLite file → state v202 kept, all back about 8 s after boot**;
- rematch; landscape; device restore.

## Bugs / UX
1. **HIGH:** the match result never shows online.
   - Cause: the server keeps every seat ready:true after matchEnded, so roomRouteFor (ui/friends/room_guard.dart:31) goes straight to the lobby.
   - Fix: reset non-host ready at match end (server room_actor.dart around line 536), or track a local rematch vote; give the host a "Back to lobby" button.
2. MED: "You is playing…" when it's my seat but a bot or a reconnect is acting (table_actions.dart waitingText).
3. **MED-HIGH:** no countdown for my own turn. The ring is only on the 3 SeatPlates. The timers fired 3 times without warning (auto-bid 17/16, auto trump pick), then a bot took the seat.
   - Fix: show the ring or a seconds bar by YOUR TURN.
4. MED: relaunching during an online match opens the offline /table (app.dart:19); the online room is only a Home button while its timers hand the seat to a bot.
   - Fix: start on Home or show a Rejoin prompt when an active room exists.
5. MED: the hand result covers the table while a bot plays my seat; Continue is disabled with no explanation (busy includes mySeatBotControlled, online_table_source.dart:146).
6. LOW: the hand result closes itself after the server's 8 s pause, so slow readers miss it.
7. LOW: during "Reconnecting…" the other seats keep green dots; "turn timer still running" shows even when the server is down.
8. LOW: name-field semantics say "5 characters remaining" while the counter shows 6/16 (stale).
9. LOW: the landscape header cuts the room code ("Room 506 3…").
10. LOW: a 5-card hand wraps 4+1 in portrait when one row would fit.
11. INFO: timeout moves use the bot and can bid, not just pass.

# Re-run at 6e76196 (2026-12-05 ~05:30): all 10 fixes PASS
**Setup:** a 5-hand match plus a rematch, and host-change in the lobby and mid-match. Server logs have no ERROR or WARN.
- Evidence: app/build/onlineqa-20261205-052209/.

**New features PASS:**
- Skip votes (1/3 → 2/3);
- host-change toast ("Hema left. You are now the host.");
- "Room closes in 15 min if nobody starts a rematch";
- rematch;
- "This game has already started" when joining a running room.

**New issues:**
1. LOW-MED: the host-change SnackBar covers the hand mid-match and uses the light Material style (host_change_toast.dart). Fix: a themed top banner on the table.
2. LOW: a lobby seat label is cut off: "Reconnecting · Not re…" (lobby_screen.dart ~72).
3. INFO: the last hand of a match goes straight to the match result, so the final hand's breakdown is never shown. Check whether intended.
4. INFO: the host can't start a rematch while a seated friend is offline and not ready (no bot replacement path; kick works).
5. INFO: a guest who hasn't tapped Ready sees "Waiting for Hema to start" and could be prompted to tap I'm ready.
