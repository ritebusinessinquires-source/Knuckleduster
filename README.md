# Knuckledust

A physics-driven bare-knuckle brawler for Roblox: stretched-out, rounded R6-style fighters on R15 joints (skinned meshes that stretch round the joints; wearing the player's
own head, hats, colours and classic clothes) that are active ragdolls (every limb simulated and
driven by muscles toward procedural poses, limbs colliding with each other) kept on their feet only by physics (a lift
force under the hips and chest, an upright torque and legs that step to catch the centre of mass, so they really fall
over), with Half Sword-style mouse hands, consciousness that head hits knock out of you, hidden health (one clean, fast hit to the body
or head kills; unconscious or dead you respawn after 5 s, or press G), per-part injuries (a hurt arm is weaker
and hits softer, hurt legs walk slower), knockback the way the fist was swinging, any body part that runs into someone fast enough
hurting them (knees and shins in flips, headbutts, body slams), big hits that floor you, Half Punch-style limp knockdowns and hold-a-direction get-ups, Space jump flips you spin with WASD (slow at first, then faster and faster) (the legs hinge apart with the spin; kick or punch in the air for jump kicks; land on your feet or you're down the moment you hit the floor), per-hand grabs on Q / E (press to reach and grab, press again to let go) that only hold on (one hand drags and can pull you off balance but can't lift you; both hands can pick you up; hold a holding hand's mouse button to move the held body around, and anyone lifted or tipped over goes limp and can't get up until let go; the grabbed part is attached to the hand by a joint: the held body is simulated by the holder's own machine for the whole grab, so there's no gap and no lag; held limp they're light, and you can jump and flip with them), hold Ctrl to crouch, slams into walls and breakable crates, barrels, chairs and tables (on every map, each standing in its own scenery), no guard button (block by getting your arms in the way), one shared set of basic strikes (jab, straight, front kick) with big wind-ups and follow-throughs, and 50 preset moves
won from Move spins (slide tackles and sweeps that trip, charges, leaping and spinning strikes; equip four on R T C X, watch each one in an animated preview), earned from killstreaks
(a 3-knockdown streak in one life, then every 2nd knockdown after it), level-ups, codes and the tutorial, or bought (points are a score; knockdowns pay XP and Cash, not spins), plus build rolls with trade-off stats (strength, speed, weight, reach, toughness, height; width follows weight).
Floor slams and long falls hurt, the Rooftop's edges are lethal drops, the Office tower's windows smash and drop you 200 studs to the street, the Foundry's conveyor belts carry you into the furnace, and every map has hazards (fire that sets you alight and burns you to death, steam vents, a shocking fuse box). Punches and kicks knock a puff of sand out of whoever they land on, with a dry, sandy hiss, and the body sheds sand as it's knocked away. Everything makes a sound (the menus clank and click like real steel),
and new players start in a tutorial ring where the tutorial plays by itself: spinning, equipping and fighting. Play is continuous: no rounds or winners, just a map vote every 5 minutes between the Rooftop, the Office tower and the Foundry (the time left shows at the top right; with a mouse, the cursor is free while it's up until you pick). The interface is bright and cartoony (teal windows, chunky coloured buttons in thick navy outlines, glossy icons, move cards in their rarity's colour) with a rail of buttons centred on the left edge, and it plays with a mouse and keyboard, a controller (hold LT / RT and move the right stick to swing that fist; menus by D-pad, B backs out) or a touch screen (hold an L / R fist pad and drag your thumb to swing; Kick, Grab, Jump and Run / Crouch / Lock-on buttons); every prompt shows the buttons of whatever you're using.

- Design: [docs/GDD.md](docs/GDD.md)
- Experience: universe `10784154856`, start place `115902839804555`
- Admin menu: press **F2** (or the Admin button on the left rail) in game for the admin test room (dummies and a hit log of punch speed, damage and knockback) and live sliders (126 values, in tabs: Combat, Body, Balance, Moving, Hands, Grabs, World; Combat also holds slams and breakable props, World the clothing settings). Everyone may, while `Config.TuningForEveryone` is on: turn it off before going public. The panel's bottom box lists the changed values to paste back into `src/shared/Config.luau`

## Layout

| Path | Becomes | What |
|---|---|---|
| `src/shared` | `ReplicatedStorage.Shared` | Move format, MoveRunner, MoveMath, validator, joint limits, styles, the spin move pool, builds, points, cosmetics, layered auras (`Aura`), rig, remotes |
| `src/server` | `ServerScriptService.Server` | Combat authority, profiles, Move spins and equipping, map cycle and vote, points and killstreaks, bots, shop (build rolls, spin products, codes, tutorial rewards), map builder (with backdrops and hazards), breakable props, slams (walls and floors), hazards (`HazardService`) |
| `src/client` | `StarterPlayerScripts.Client` | Procedural fighter driver, input for keyboard and mouse, controller and touch (`InputController`, `Device`), camera (lock-on dot), HUD (left rail, level gauge, map timer), menu (Moves, Build, Shop, Codes), Moves panel (spin reel, preview), tutorial, the cartoon UI toolkit and its art (`UI`, `UIAssets`), punch dust (`Dust`), sounds (`Sfx`, `FighterSounds`) |
| `tests` | — | Runs the pure shared modules under plain Luau |
| `tools` | — | `make_skinned_body.py`: the skinned body meshes that stretch round the joints (uploaded to the game's group; ids in `Body.SkinMeshes`); `make_body_meshes.py`: the older rounded, knuckled block meshes used if those can't load (`Body.RoundMeshes`); `make_sfx.py`: the sound sprite (the synthesized effects in one uploaded audio asset; offsets in `client/Sfx`; hits, menu sounds, punch dust and the knockout and kill sounds use recordings from Roblox's sound library); `make_ui_art.py`: the cartoon frames and icon sheet, drawn from scratch and uploaded (it writes `client/UIAssets`); `make_store_art.py`: the Skip Spin pass icon, an experience icon and the two store thumbnails (written to `docs/store/`); `smoke_test.py` + `smoke_server.luau`: headless server boot check; `check_nesting.py`: missing-`end` check |

## Build

```bash
rojo build default.project.json -o build/Knuckledust.rbxl
```

Live-sync into Studio with `rojo serve` and the Rojo plugin.

## Checks

```bash
selene src
```

Before publishing, also:

```bash
python3 tools/check_nesting.py path/to/stylua   # a function swallowed by a missing `end`
python3 tools/smoke_test.py                     # boots the server headlessly on an unpublished version
```

`smoke_test.py` needs `ROBLOX_API_KEY` with place write and Luau execution access.

`tests/run_tests.luau` validates every preset move, checks that bad moves are rejected, and checks
the spin pool (50 moves, odds, spins), builds, points and killstreak spins, hit damage and hit-sound pitch, body scale (height and weight-based width) and floor slams and lethal falls. It needs a Luau runner that provides `loadmodule(path, env)` (see
`tests/shim.luau`); in Studio you can instead require the shared modules from the command bar.

## Publish

With an Open Cloud key that has `universe-places:write` for the universe:

```bash
curl -X POST "https://apis.roblox.com/universes/v1/10784154856/places/115902839804555/versions?versionType=Published" \
  -H "x-api-key: $ROBLOX_API_KEY" -H "Content-Type: application/octet-stream" \
  --data-binary @build/Knuckledust.rbxl
```

## Before launch

The full checklist, with what is already done, is in [`docs/LAUNCH.md`](docs/LAUNCH.md). In short:

- Upload the thumbnails in `docs/store/` on the Creator Dashboard, and fill in the content questionnaire.
- Test a purchase of each pass and spin pack (ids in `src/shared/Config.luau`: `GamePasses`, `SpinProducts`).
- Play it on a phone, a tablet and a console (or a controller on PC): the controller and touch
  controls have only been run against a mock of Roblox's API.
- Then make the experience public, and watch Analytics → Funnels.
