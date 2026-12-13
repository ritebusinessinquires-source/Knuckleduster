# Knuckledust

A physics-driven bare-knuckle brawler for Roblox: stretched-out, rounded R6-style fighters on R15 joints (skinned meshes that stretch round the joints; wearing the player's
own head, hats, colours and classic clothes) that are active ragdolls (every limb simulated and
driven by muscles toward procedural poses, limbs colliding with each other) kept on their feet only by physics (a lift
force under the hips and chest, an upright torque and legs that step to catch the centre of mass, so they really fall
over), with Half Sword-style mouse hands, consciousness that head hits knock out of you, hidden health (one clean, fast hit to the body
or head kills; unconscious or dead you respawn after 5 s, or press G), per-part injuries (a hurt arm is weaker
and hits softer, hurt legs walk slower), knockback the way the fist was swinging, any body part that runs into someone fast enough
hurting them (knees and shins in flips, headbutts, body slams), big hits that floor you, Half Punch-style limp knockdowns and hold-a-direction get-ups, Space jump flips you spin with WASD (slow at first, then faster and faster) (the legs hinge apart with the spin; kick or punch in the air for jump kicks; land on your feet or you're down the moment you hit the floor), per-hand grabs on Q / E (press to reach and grab, press again to let go) that only hold on (one hand drags and can pull you off balance but can't lift you; both hands can pick you up; hold a holding hand's mouse button to move the held body around, and anyone lifted or tipped over goes limp and can't get up until let go; the grabbed part is attached to the hand by a joint: the held body is simulated by the holder's own machine for the whole grab, so there's no gap and no lag; held limp they're light, and you can jump and flip with them), hold Ctrl to crouch, slams into walls and breakable crates, barrels, chairs and tables (on every map, each standing in its own scenery), no guard button (block by getting your arms in the way), four preset styles with big wind-ups and follow-throughs, and a keyframe move editor whose moves fight on exactly the same physics as
the presets (start one from an editable copy of any class move).

- Design: [docs/GDD.md](docs/GDD.md)
- Experience: universe `10784154856`, start place `115902839804555`
- Admin menu: press **F2** (or the Admin button) in game for the admin test room (dummies and a hit log of punch speed, damage and knockback) and live sliders (138 values, in tabs: Combat, Body, Balance, Moving, Hands, Grabs, World; Combat also holds slams and breakable props, World the clothing settings). Everyone may, while `Config.TuningForEveryone` is on: turn it off before going public. The panel's bottom box lists the changed values to paste back into `src/shared/Config.luau`

## Layout

| Path | Becomes | What |
|---|---|---|
| `src/shared` | `ReplicatedStorage.Shared` | Move format, MoveRunner, MoveMath, validator, joint limits, styles, cosmetics, rig, remotes |
| `src/server` | `ServerScriptService.Server` | Combat authority, profiles, moves/share codes, rounds, bots, shop, map builder (with backdrops), breakable props, slams |
| `src/client` | `StarterPlayerScripts.Client` | Procedural fighter driver, input, camera, HUD, menu, move editor |
| `tests` | — | Runs the pure shared modules under plain Luau |
| `tools` | — | `make_skinned_body.py`: the skinned body meshes that stretch round the joints (uploaded to the game's group; ids in `Body.SkinMeshes`); `make_body_meshes.py`: the older rounded, knuckled block meshes used if those can't load (`Body.RoundMeshes`) |

## Build

```bash
rojo build default.project.json -o build/Knuckledust.rbxl
```

Live-sync into Studio with `rojo serve` and the Rojo plugin.

## Checks

```bash
selene src
```

`tests/run_tests.luau` validates every preset move against the editor rules and checks that bad
moves are rejected. It needs a Luau runner that provides `loadmodule(path, env)` (see
`tests/shim.luau`); in Studio you can instead require the shared modules from the command bar.

## Publish

With an Open Cloud key that has `universe-places:write` for the universe:

```bash
curl -X POST "https://apis.roblox.com/universes/v1/10784154856/places/115902839804555/versions?versionType=Published" \
  -H "x-api-key: $ROBLOX_API_KEY" -H "Content-Type: application/octet-stream" \
  --data-binary @build/Knuckledust.rbxl
```

## Before launch

- Create the game passes and put their IDs in `src/shared/Config.luau` (`GamePasses`).
- Enable API access to DataStores is automatic for published games; in Studio turn on
  *Game Settings → Security → Enable Studio Access to API Services* to test saving.
- Add an icon and thumbnails, and enable console in the experience settings once the
  content questionnaire is done.
