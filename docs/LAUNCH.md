# Knuckledust launch checklist

Build 60 · Dec 15, 2026 · Experience 10784154856, start place 115902839804555, group 1104976471

The experience is **public** (checked Dec 15). Everything below the first table is for you to do on the
Creator Dashboard, because Open Cloud can't do it or because it is your decision.

## Already done (checked against the live settings, build 60)

| What | Where | State |
|---|---|---|
| Skip Spin game pass | Game pass 2121403383 | 49 Robux, on sale, icon `docs/store/pass_SkipSpin.png` |
| VIP game pass, Move spin packs (1, 5, 12) | `Config.GamePasses`, `Config.SpinProducts` | On sale since build 44 |
| Admin tuning off for players | `Config.TuningForEveryone = false` | Only admins (group rank 254+, `Config.AdminUserIds`) see F2 |
| Controls panel hidden at the start | `client/HUD` | H or the rail's Controls button opens it |
| Tutorial pointers | `client/Spotlight`, `client/Tutorial` | The screen dims round the button to press; the dummy to hit is outlined |
| Funnels | `server/Analytics`, `shared/Funnels` | Onboarding (14 steps), Shop, Moves, Skip Spin; since build 61 also Playtime, Fight, MapVote, Build, Codes; since build 62 Daily |
| Daily reward | `shared/Daily`, `client/DailyReward`, `Config.DailyRewards` | Since build 62: a seven-day streak (Cash and Move spins), once a UTC day; the rail's Daily button (a red "!" while one waits) replaced Training. The gym is still built but nothing leads there |
| Devices | Experience settings | Computer, phone, tablet and console on; VR off. These are exactly the devices the game has controls for (mouse and keyboard, touch, controller); it has no VR support, so VR players aren't shown it |
| Console rules | `client/Main` | Roblox's console guidelines: a content rating (done) and no chat window. Since build 60 the chat window and its input bar are off on a console (bubbles still show); the Shop tells console players the VIP tag is for chat elsewhere |
| Server size | Place settings | 8 players (`Config.MaxPlayers`) |
| Description | Place settings | Live text is only the first and last lines of the one below; the middle lines are gone |
| Maturity label | Audience → Maturity & Compliance | Questionnaire done: **Mild, ages 16+** (Violence: repeated, mild; Blood: light, unrealistic). Open Cloud's old `ageRating` field reads "unspecified"; that field is separate and doesn't matter |
| Genre | Game details | Action → Battlegrounds & Fighting |

## Still to do (the game is already public)

1. **Thumbnails.** Upload `docs/store/thumb_1.jpg` and `docs/store/thumb_2.jpg` (1920 × 1080)
   on the experience's Thumbnails page in the Creator Dashboard. It shows only Roblox's placeholder now. Open Cloud has no route for experience thumbnails, so this one is manual.
2. **Icon (optional).** Your own icon stays. `docs/store/icon.png` (512 × 512, a steel fist) is
   there if you want a second one to A/B test.
3. **Name.** The title is still "[NEW STYLES🔥] Knuckledust". Styles were removed in build 45, so the
   tag points at something that isn't in the game. Something like "[NEW] Knuckledust" or
   "Knuckledust 🥊 Ragdoll Brawler" fits what's there.
4. **Genre.** Done: **Action**, subgenre **Battlegrounds & Fighting**.
5. **Content questionnaire.** Done; the label is Mild, ages 16+. It declares **light, unrealistic
   blood**, but the game has no blood (punches knock out sand). If you answer "no blood", the label
   may come down and the game reach younger players. Your call: check the other answers still
   cover fistfights, knockouts, deaths, fire that burns fighters and falls off the roof.
6. **Description.** The live one is only "Knuckledust is a physics brawler." and the tutorial line.
   If you want the full one, paste it in:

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
9. **Claim a daily reward.** Join a new server: the Daily window should open by itself a few
   seconds in (after the tutorial for a new account), with today's card pulsing. Press CLAIM:
   the reward toast shows, the card gets a tick and a countdown replaces the button. Leave and
   rejoin: no pop-up, and the window says come back tomorrow. The next day, Day 2 should wait.
10. **Play the tutorial once as a new player** on a fresh account (or reset your profile). Each step
   should dim the screen round the right button: the rail's Moves button, then Spin, then a key
   button, then the fight steps with the dummy outlined in amber, then Fight!.
11. **Prices (optional).** You can change them on the Dashboard. If you do, also update
   `Config.GamePassPrices` / the spin products' `robux` in `src/shared/Config.luau`. Those numbers
   are only what the shop shows.
12. **Make it public.** Done.

## After launch

- **Analytics → Funnels** on the Dashboard. The Onboarding funnel shows where new players drop out
  of the tutorial (steps 3–12 are its ten steps). Step 14 is a new player's first knockout.
  Shop, Moves and Skip Spin are recurring funnels, one per run through. A run closes after 15 minutes
  without a step.
- **Playtime** shows how long a visit lasts (Joined, then 1 to 60 minutes). It's the one to watch for
  Kids and Select: Roblox counts a player as highly engaged partly by playtime in your game, and
  the game reaches players under 16 only after 100 unique plays by highly engaged, age-checked
  players in 60 days (progress: Creator Hub → your game → Publish Settings → Manage Audience).
- **Fight** follows one life in the arena: in it, a hit landed, a knockdown, a knockout, a
  killstreak of 3. A big drop after "In the arena" means new players can't land hits.
- **MapVote** (shown, voted), **Build** (opened, rolled, rolled again) and **Codes** (opened,
  redeemed) show how much those features are used.
- **Daily** (offered, shown, claimed): Offered counts a visit with a reward waiting, so Offered per
  day against Playtime's Joined is roughly how many players come back on a new day. Shown without
  Claimed means the window opened but they shut it.
- The Launch KPIs in `docs/GDD.md` are the targets: D1 ≥ 25 %, D7 ≥ 8 %, average session ≥ 12 min,
  ≥ 60 % of new players spin at least once.
- Music isn't in the game yet.
