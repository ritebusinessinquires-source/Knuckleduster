# Knuckledust launch checklist

Build 57 · Dec 14, 2026 · Experience 10784154856, start place 115902839804555, group 1104976471

The experience is still **private**. Everything below the first table is for you to do on the
Creator Dashboard, because Open Cloud can't do it or because it is your decision.

## Already done (build 57)

| What | Where | State |
|---|---|---|
| Skip Spin game pass | Game pass 2121403383 | 49 Robux, on sale, icon `docs/store/pass_SkipSpin.png` |
| VIP game pass, Move spin packs (1, 5, 12) | `Config.GamePasses`, `Config.SpinProducts` | On sale since build 44 |
| Admin tuning off for players | `Config.TuningForEveryone = false` | Only admins (group rank 254+, `Config.AdminUserIds`) see F2 |
| Controls panel hidden at the start | `client/HUD` | H or the rail's Controls button opens it |
| Tutorial pointers | `client/Spotlight`, `client/Tutorial` | The screen dims round the button to press; the dummy to hit is outlined |
| Funnels | `server/Analytics`, `shared/Funnels` | Onboarding (14 steps), Shop, Moves, Skip Spin |
| Devices | Experience settings | Computer, phone, tablet and console on; VR off |
| Server size | Place settings | 8 players (`Config.MaxPlayers`) |
| Description | Place settings | Set (499 characters, below) |
| Age rating | Experience settings | 13+ (already set) |

## To do before going public

1. **Thumbnails.** Upload `docs/store/thumb_1.jpg` and `docs/store/thumb_2.jpg` (1920 × 1080)
   on the experience's Thumbnails page in the Creator Dashboard. It shows only Roblox's placeholder now. Open Cloud has no route for experience thumbnails, so this one is manual.
2. **Icon (optional).** Your own icon stays. `docs/store/icon.png` (512 × 512, a steel fist) is
   there if you want a second one to A/B test.
3. **Name.** The title is still "[NEW STYLES🔥] Knuckledust". Styles were removed in build 45, so the
   tag points at something that isn't in the game. Something like "[NEW] Knuckledust" or
   "Knuckledust 🥊 Ragdoll Brawler" fits what's there.
4. **Genre.** Publish Settings → Game Details: **Action**, subgenre **Battlegrounds & Fighting**.
   It can only be changed once every 30 days, so set it once, before going public.
5. **Content questionnaire.** The age rating already reads 13+. Check that its answers still cover
   what's in the game now: fistfights, knockouts, deaths, fire that burns fighters, falls off the roof.
6. **Description.** Check that it shows on the experience page. If it doesn't, paste it in:

   > Knuckledust is a physics brawler. Every fighter is an active ragdoll: hold a mouse button and your fist follows the mouse, so a punch lands as hard as you swing it.
   >
   > - Damage comes from mass and speed: swing harder, hit harder
   > - Knock fighters out, slam them into walls, throw them off the roof
   > - Spin for 50 moves and put four on your hotbar
   > - Three maps: Rooftop, Office and Foundry
   > - Play on computer, phone, tablet and console
   >
   > New here? The tutorial teaches you everything in about two minutes.

7. **Test a purchase of each item.** In Studio a purchase is only simulated (no Robux), so test the
   logic there first, then buy once for real in a live server.
   Buy Skip Spin from the padlocked Skip button during a spin: the reel should stop on your move at once.
   Then buy it from Menu → Shop on a second account. Also buy a 1-spin pack and VIP.
8. **Play it on real devices.** Test a phone, a tablet and a console, or at least a controller on PC.
   The touch and controller controls, the tutorial pointers and the Skip button have only run against
   a mock of Roblox's API, never in a Roblox client.
9. **Play the tutorial once as a new player** on a fresh account (or reset your profile). Each step
   should dim the screen round the right button: the rail's Moves button, then Spin, then a key
   button, then the fight steps with the dummy outlined in amber, then Fight!.
10. **Prices (optional).** You can change them on the Dashboard. If you do, also update
   `Config.GamePassPrices` / the spin products' `robux` in `src/shared/Config.luau`. Those numbers
   are only what the shop shows.
11. **Make it public.** Experience settings → Visibility → Public, when you're ready.

## After launch

- **Analytics → Funnels** on the Dashboard. The Onboarding funnel shows where new players drop out
  of the tutorial (steps 3–12 are its ten steps). Step 14 is a new player's first knockout.
  Shop, Moves and Skip Spin are recurring funnels, one per run through. A run closes after 15 minutes.
- The Launch KPIs in `docs/GDD.md` are the targets: D1 ≥ 25 %, D7 ≥ 8 %, average session ≥ 12 min,
  ≥ 60 % of new players spin at least once.
- Music isn't in the game yet.
