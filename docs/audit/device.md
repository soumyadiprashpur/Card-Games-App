# Android emulator audit

## Baseline

The emulator was running the December 3, 18:48 debug build. These observations come from that build. The current worktree contains later fixes, so repeat the checks on a fresh APK.

| Check | Baseline observation | Local evidence under `app/build/deviceqa/` |
|---|---|---|
| Private trump and forced 7th card | The bidder can see the card and private caption. In portrait, East's played card crowds the TRUMP title. The forced-play prompt uses a low-contrast spade. | `audit2-p-seventh-forced.png`, `audit2-l-seventh-forced.png` |
| Landscape action rail | Last trick, Skip and Reveal trump are reachable at full size. The trick counter wraps its final number onto another line. Short landscape needs separate verification. | `audit2-l-skip.png` |
| Joker | The previous audit captured the face-down card, confirmation, banner and public No trump state in landscape. | `audit2-l-joker-hidden.png`, `audit2-l-joker-confirm.png`, `audit2-l-joker-banner.png`, `audit2-l-joker-revealed.png` |

## Current-build checks

- Build and install from the verified app and engine source.
- Check the table in both orientations, including 360×640 portrait and 740×336 landscape. Check visibility, spacing and relative sizes of hand cards, trick cards, labels, score and controls.
- Exercise the six-option picker, private and public trump, human and bot reveal, Joker, forced 7th card on trick 8, Last trick, Skip, Hold, and an offline Hard-mode restart.
- Keep the user's emulator match and stats intact when using fixture saves. Keep run screenshots and summaries in the ignored build folder.
