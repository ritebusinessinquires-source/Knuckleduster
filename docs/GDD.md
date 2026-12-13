# Knuckledust — Game Design Document (complete)

Dec 13, 2026 · v2.13 · Status: **playable vertical slice built and published** (see [Implementation status](#implementation-status))

## Overview

A physics-driven bare-knuckle brawler on Roblox where every punch is simulated, and players fight with preset attack styles or moves they build themselves in a keyframe move editor.

| Item | Detail |
|---|---|
| Working title | Knuckledust |
| Genre | Physics fighting / arena brawler |
| Platform | Roblox on PC, mobile and console, all supported at launch |
| Art style | Half Punch look: a stretched-out R6 block body on R15 joints wearing the player's own head, hats, colours and classic clothes; procedural motion standing, physics ragdoll when knocked down; castle-courtyard arena, gold-framed UI |
| Team | Solo developer |
| Audience | Roblox players 10+ who like Battlegrounds and fighting games, plus creative players who enjoy building and sharing |
| Session | 3 to 10 minute drop-in rounds |
| Inspirations | Half Sword (mouse-driven hands, weighted turning), Half Punch (look, ragdoll knockdowns, hold-a-direction get-up, courtyard arena, UI), Gladio Mori (custom move editor) |
| Universe / place | 10784154856 / 115902839804555 |

**The hook:** other brawlers give you fixed swings; this one lets you author the swing. A move made in the editor fights on exactly the same physics as the built-in styles, so a clever creator can out-design the presets.

## Design pillars

Every feature should serve at least one of these four; anything that serves none gets cut.

- **Physics is the damage.** Knockdowns come from mass, speed and where you land the hit, not from health bars and canned animations.
- **Moves are data.** Preset styles and player-made moves use one format and one runtime, so the editor is a first-class feature, not a side mode.
- **Easy to throw, hard to master.** A new player lands a hit in their first 10 seconds; a veteran wins through spacing, timing and move design.
- **Funny on the way to good.** Flailing, stumbling and big knockdown wipeouts are part of the fun and the clips people share.

## Core gameplay loop

1. **Queue or drop in** to an arena round (joining mid-round spawns you straight into the current map).
2. **Fight** with your class: click for basics, **R T C X** for the class's four signature moves (or custom moves you put on those keys), **Q / E** to grab with your left / right hand.
3. **Earn** Cash and XP from knockdowns, wins and round placement.
4. **Improve** by unlocking a new style, buying side-grades, or opening the move editor to tune or build a move.
5. **Test** the move on the training dummy (key 5 in the gym), then take it back into a round.

The outer loop is creative: share move codes, copy a good move someone used on you (kill-feed **Copy** button), and climb the Community board of most-copied moves.

## Combat system

### Active ragdoll fighters

Every fighter is an **active ragdoll** at all times (Half Punch style). Each limb is its own physical part hanging from a ball socket, and a **muscle** at every joint pulls it toward the angle the procedural animation wants. Stance, walk cycle, moves, held hands and get-ups are only targets, computed each frame with no keyframed animation assets: the limbs get there under physics, with weight, lag and overshoot, and they wobble when hit. A **knocked-down fighter's muscles go slack**: it falls limp, tumbles and piles up on the floor, then tightens up again to get up.

- **Look: a stretched-out R6 body on R15 joints (`Body.luau`).** Every fighter is built from blocks in R6's look with rounded edges, made taller: 6.4 studs from soles to the top of the head (R6 is 5.2). Each arm, each leg and the torso reads as one stretched, rounded shape that bends at its joints. The body's outer ends (the top of the chest, shoulders, fists, feet) and every edge along a limb are rounded. **Stretched joints (build 27):** the torso, arms and legs are skinned meshes (`tools/make_skinned_body.py`, one glTF with a mesh per block skinned to a skeleton whose joints are named after the body parts). Near the waist, the elbows, the hips and the knees a block's vertices follow the neighbouring part partly (half and half right at the joint, fading out about a third of a stud in), so when a joint bends both blocks stretch round the bend as one surface: no seam, no ridge, no knuckle. The shoulders and neck stay apart (arms hang beside the chest, the head sits on top). Each block is a MeshPart made on the server at start (`Body.LoadSkins`: `AssetService:CreateMeshPartAsync` with box collisions, so physics sees the same boxes; the uploaded model through `InsertService` if that fails) and named after its joint, so Roblox binds each mesh joint to the connected part of that name and bends the meshes itself: nothing runs per frame. **Every vertex carries the same texture coordinate, the middle of the texture (build 36, model 92655860146869):** the Humanoid paints body colours through a texture laid over each part's mesh, and the build 27–35 meshes had none (all at the texture's corner), so each part picked up a blend of other parts' colours: the left arm showed the wrong colour. If the meshes can't load (or `Config.SkinnedBodies` is off) every block is a plain part wearing the older rounded mesh (`Body.Round`, `tools/make_body_meshes.py`): square at the joints, with a half-round knuckle on one side that fills the outside of a bend.
  - Torso 2 × 2.4 × 1, split at the waist into the chest (1.7) and the hips (0.7).
  - Arms 1 × 3.0 × 1, split at the elbow (1.6 + 1.4; 2.6 before build 24): they hang a little past the hips. There is no hand: the fist is the end of the forearm. Shoulder to elbow and elbow to fist are both 1.1 studs, so a straight arm reaches 2.2.
  - Legs 0.94 × 2.8 × 1, split at the knee (1.4 + 1.4), with a hair of space between them so they don't rub. There is no foot: the sole is the bottom of the shin.
  - Joints: Root, Waist, Neck, Shoulders, Elbows, Hips and Knees (R15's, without wrists and ankles). The shoulders turn about a point on the arm's centre line half its thickness below its top (as R6; 0.15 below before build 24), so an arm raised out to the side or forward meets the chest flush with its top level with the shoulders instead of standing off it. The hips turn about the top of the leg, which keeps the legs out of each other. A fighter's arms never collide with its own head (the fist still can't pass through it).
  - **Players keep their own look:** Roblox builds the avatar (forced to the classic head and standard scale, `Body.Classic`), and its head (with face, hats and hair), other accessories (refitted by their R15 attachment names), body colours and **classic clothing** go onto the block body. Shirts, pants and T-shirts are painted onto the blocks the way R6 shows them: each face of the torso, arms and legs shows its square of the 585 × 559 template, split between the two parts of a limb at the joint (`Body.Dress`). Each picture covers its whole face out to the block's outline (build 36; before, it stopped halfway round the rounded edges and left strips of skin along them), so the rounded edges are covered too: the picture is flat, so over the curve it sits just off the surface rather than bending round it. **On skinned bodies the clothes are wrapped onto the body itself (build 41):** each square is a `Texture` on the block's face, which on a MeshPart lies on the mesh's own surface, so it covers the rounded edges and stretches round the joints with the skin. Before, the flat pictures stayed straight while the body bent under them, and wherever a joint stretched (the waist leaning into a crouch, a thigh lifted to sit) skin-coloured bands showed between them. The hips' underside is clothed too now (it shows between the legs and stretches when a thigh lifts). Two sliders (World tab, Clothing) choose flat pictures, both, or wrapped (`Config.ClothWrap`, default wrapped), and flip the wrapped clothes' offsets (`Config.ClothFlip`; which way a Texture's offset runs isn't documented, so if the wrapped clothes come out scrambled, this puts them right). Rounded-block bodies keep the flat pictures. Layered (3D) clothing can't fit blocks and is left off.
  - Training dummies look like Half Punch's sparring partners (tan skin, maroon vest, dark trousers); sparring bots wear coloured shirts. Hand wraps (a cosmetic) are a band of cloth around each fist.
- **Muscles (`Ragdoll.luau`, `Rig.luau`):** `Ragdoll.Setup` turns each of the 14 limb joints into a `BallSocketConstraint` plus an `AlignOrientation` (the muscle) and switches the limb Motor6Ds off; they stay only as a record of each joint's frames. The Humanoid does nothing: it is held in the `Physics` state with its other states disabled (`Rig.Unpower`), so it never walks, stands or turns the body. The HumanoidRootPart is a massless, non-colliding ghost welded to the pelvis (it only gives the camera and the network something to follow). Each frame the driver sets every muscle's target (`C0 × pose rotation`) and its strength:
  - torque at full strength is a few times the gravity torque of everything hanging below the joint (measured from the body when it is built, at standard gravity 196.2 whatever the world's gravity is): 6× at the waist and neck, 7× shoulders and elbows, 9× hips and knees. So the physics shows: a weakened arm held up sags, punches whip, the body sways;
  - responsiveness (muscle speed) 12 waist, 13 neck, 14–16 arms, 18–20 legs, × √strength, so weaker means laggier as well as softer;
  - `Config.MuscleStrength` (6.3) and `Config.MuscleSpeed` (2.35) scale all of them (lower is floppier, higher looks more animated), with extra per-region multipliers: arms 4.1 strength and 3.4 speed, legs 2.9, torso 1. These and the world's **gravity of 108** (Roblox default 196.2: bodies are light and floaty) and knockback of 3.5 studs/s per damage come from the build 18 playtest tuning (build 31 took the build 30 slider tuning as defaults: knockback 2.1 per damage, damage 0.76 per stud/s, jump 55 studs/s, sturdier balance with a wider stance);
  - every muscle pushes back on what it hangs from (reaction torque): a punch twists the chest, a kick rocks the hips, the head rocks the torso;
  - strength = keyframe stiffness × style jointStrength × consciousness × stamina × support. It dips to 25% for 0.35 s after a hit, so the body staggers and the struck limb flops before it recovers, and to 65% when stamina is below 25;
  - all limbs share one density (0.7); feet have extra grip (friction 0.9) so planted feet hold.
- **Balance (`Balance.luau`, `LegIK.luau`, `Config.Balance`).** Nothing holds a fighter up but forces on its own body:
  - **Lift:** a `VectorForce` on the pelvis and one on the chest (split by the weight above and below the waist) carry the body's weight and hold the pelvis at standing height (95% of straight-legged height, lower for a wide stance, a crouch or a dazed fighter). It is a spring-damper with a small integrator, so a heavy hit makes the body dip and bounce back.
  - **Upright torque:** an `AlignOrientation` on the hips and one on the chest keep them level and turned to where the fighter faces, leaning into acceleration and swaying when dazed.
  - **Drive:** a horizontal force on the pelvis chases the walking speed (80% of the style's walk speed) and brakes after a push; standing still it pulls the hips back over the feet.
  - **Stepping legs:** each foot stays planted until the body's **capture point** (the centre of mass projected 0.14 s ahead with its velocity) leaves the line between the feet by 0.28 studs, or the foot drifts 0.6 studs from where it belongs; then it swings (0.16–0.27 s, re-aimed every frame, at most 2.2 studs from the other foot) to where the centre of mass will be. Walking alternates feet; standing keeps a staggered fighting stance. Two-bone IK turns each foot target into hip, knee and ankle muscle targets with the foot flat on the floor (found by a ray that sees only the world). Legs a move animates (kicks, stomps) are left to the move.
  - **Falling over:** the support factor fades the lift, drive and upright torque (and the muscles, down to 35%) once the capture point is more than 0.8–1.4 studs outside the feet (less margin when dazed) or the chest tips past 38° (gone at 66°). The body then falls under its own weight. A fall (torso tipped past ~63° with the hips down by the floor) is a real knockdown, credited to whoever hit the fighter in the last 4 s ("Fell over" otherwise). **No delay (build 28):** the player's own client simulates its body, so it sees the fall first and reports it at once (the `Fell` remote; the HUD shows DOWN that moment and the server's knockdown follows a round trip later). The server accepts it if its own, slightly older copy of the body is tipping too (or the fighter is coming down from a jump, where that copy can still look upright mid-flip). The server also counts falls on its own (tipped, or pelvis below 42% of standing height, for 0.3 s) for bots and as a backstop. Coming down from a jump there is no grace any more: up in the air a tipped body isn't fallen, but the moment it is down by the floor tipped over (landed on your back) it is. For 1 s after standing up, for 0.4 s after a clean landing, and during a dodge or lunge, support can't drop below 90%.
- **Consciousness (replaces the balance meter).** Hits drain consciousness: the full damage on the head, 35% on the torso, 15% on the limbs. Below 100 the fighter's strength falls (25% left at none, `Balance.Strength`): the muscles weaken, the lift sags, the upright torque softens, the fall margin shrinks, steps get slower and the body sways; below 45 the screen blurs and the HUD says *dazed*. It comes back at 12/s after 2 s without a hit. At 0 the fighter is **knocked out**. A **big hit that floors you** also knocks you out: a hit of 18+ damage (`Config.KnockoutHit`) followed by a fall within 1.5 s. Knocked out, you don't get up: you **respawn** (see Health, knockouts and deaths). **Vignette** (`client/Vignette`): the screen's edges darken while dazed (up to 55%) or down (35%), and while knocked out or dead the picture closes in nearly to black, pulsing slowly like a heartbeat. Respawning, it goes fully black in a fifth of a second (`Config.RespawnFade`), stays black until the new body is there, then opens again in about half a second.
- **Hit reactions:** a hit shoves the body (knockback on the root) and kicks the struck part itself (an impulse of 1.4 × the knockback, `Config.HitReact`), the chest (0.6×) and the head (0.5×): heads snap back, arms get knocked aside, the body rocks, and the muscles pull it all back.
- **Collision:** every limb is a real collider in the `KD_Body` group, which touches the world, other fighters (`KD_Body`), limp bodies (`KD_Rag`) and hit queries (`KD_Hit`). **A fighter's own limbs collide with each other too**: arms can't pass through the head or the other arm, legs can't cross through each other, fists stop at the chest. Only jointed neighbours, forearms against the torso (they tuck into it in most guards) and pairs that already overlap at rest get `NoCollisionConstraint`s; the fist at the end of each forearm has its own invisible collider (`KD_Fist`), so a fist still can't go through your own chest. Hits are still found by queries in the `KD_Hit` group.
- **Posable joints (editor):** RightShoulder, RightElbow, LeftShoulder, LeftElbow, RightHip, RightKnee, LeftHip, LeftKnee. The Waist and Neck are procedural extras: the chest counter-rotates with the arms and leans back from kicks (6° plus 14° at hip height, more for higher kicks: `Config.KickLean`, measured from how high the keyed hip lifts the leg, forward or sideways), and the head counter-balances.
- **Angle convention** (degrees, Euler XYZ): shoulder/hip **+X swings forward**, **+Z raises outward** (right side; left is mirrored), elbow **+X bends**, knee **−X bends**.
- **Pose layers, in order:**
  1. arms: **hands down** at the sides (`Styles.HandsDown`, every fighter and bot), also while attacking: a move moves only the joints its keyframes animate (the other arm stays down; a move's own keys can raise the arm it uses), and a held fist goes only where the mouse puts it. There is no guard pose (build 37): to block, a player holds a fist (or both) up in the way;
  2. arm counter-swing while walking (18° at full speed; the legs belong to the balance's stepping, except in kicks and stomps);
  3. breathing;
  4. held hands (two-bone inverse kinematics puts each fist on its target). The elbow points outward and a little down, so the forearm bends in across the body as in a hook or a guard; where that would twist the shoulder past its limits (fists far across the body or high up), the elbow drops only as far as it must;
  5. the current move, with **weight behind punches** (`FighterPoser.PunchDrive`, every one-handed punch, preset or custom). Through the wind-up the body coils away (30% of the turn). Then, as the fist lands, the hips turn into the punch by 22° (through the balance's yaw), the chest twists another 26° and leans 9° forward, and the fighter steps in at 7 studs/s (moves with their own lunge use that instead). The body holds through the hit and unwinds by the end. The arm the move animates is swung back by the hips' and chest's turn (`FighterPoser.SwingArm`), so a straight punch still goes where the fighter faces, and the head stays on the target. The turn also adds fist speed, so punches hit harder;
  6. the get-up (while rising).
- **The pelvis** is moved only by the balance's forces: the walk bob comes from the stepping legs, crouches lower the lift's target height, and the get-up raises the body by force along its keys' pelvis height and pitch.
- **Knockdown (limp):** the muscles drop to 1.2% (well under gravity, with a slight bias so elbows and knees fold the natural way), the ball sockets' human-ish cone and twist limits switch on (shoulders 115°, hips 85°, knees 100°, neck 45°, waist 35°…) and the balance lets go (no lift, no upright torque). Limbs move to the `KD_Rag` collision group: they hit the floor, props and other bodies (bodies pile up) and standing fighters shove them; `NoCollisionConstraint`s stop touching neighbours (arms against the torso, the two legs) from jittering. The HumanoidRootPart moves to the `KD_Ghost` group (collides with nothing) and rides the pelvis, so the camera follows the body. The standing-only no-collision pairs switch off, so a limp body can land on itself. The knockdown hit flings the body (knockback × 1.6, plus 14 studs/s up, a backwards topple and some random spin), the screen flashes white and red chips scatter. Ground hits kick the struck limb.
  - The server sets the limp tone, limits and drops the balance itself (they replicate), so a body goes limp even if its client is slow to notice. The machine that simulates the fighter also does it at once there and applies the fling.
- **Collapse (K):** go limp on purpose (Half Punch's "give up"). It is a real knockdown: if someone hit you in the last 6 s they get the credit.
- **Getting up (Half Punch style):** the HUD says *DOWN* until the style's down time has passed, then *DOWN — hold a direction*. Hold any direction (WASD, stick, or the touch joystick) and it says *Getting up…* with a progress bar while the body rises over 1.7 s:
  - **face down:** push up on straight arms, chest up with the legs still flat, then swing the legs under into a crouch and stand;
  - **face up:** sit up with hands beside the hips, feet under into a crouch, stand.

  Let go, or get hit, mid-rise and the body drops limp again (*DOWN*), with 0.6 s before you can try again. When the rise starts, the muscles tighten (over the first quarter of the rise, then double strength: a snap would shove the limbs into the floor) and pull the limbs from where they landed into the get-up keys, and the balance lifts the body from where it lies along the keys' pelvis height and pitch (facing where the head pointed when face down, or the feet when face up), so nothing snaps. Near the end the feet plant and the legs straighten under the body. The lift holds the body at the keys' height (it pulls down as well as up) and the body can't rise faster than 8 studs/s while getting up and for half a second after (`Balance.GetUpRise`, build 31), so the legs straightening against the floor can't throw it into the air. Idle players start rising on their own 6 s after they could; bots rise as soon as they can.
- **Turning is weighted:** the body turns toward the camera at up to 300°/s, easing in near the end (120°/s mid-move). The head and chest lead and the hips follow, and the feet shuffle while turning on the spot. While a fist is held, the mouse moves the fist instead of the camera, and the body doesn't turn at all: it keeps the facing it had when the button went down and the chest stays square to it (no lead toward the camera). So a held-hand swing comes out the same wherever the camera points.
- **Replication:** the machine that simulates a fighter runs its muscles and balance: the owning client for players (zero-latency controls), the server for bots and for a player's body while the server holds it (ownership revoked by the movement check). A held body is simulated by the holder's machine for the whole grab (build 38), which drives it for its player from the published attributes (see Grabs). Every limb's position replicates from there, so other clients just see the physics; nothing is posed on watching machines. The balance's force and torque values replicate only from the server, which sends them only when they change noticeably. Attributes carry what the UI and the server need: Style, Downed, the get-up (`GetUpT`, `GetUpFace`), Consciousness, `KD_Move` / `KD_MoveT` and the held-fist aims. Hit checks use the limbs as they replicate.
- Humanoid automatic scaling and the Animator are removed so nothing overrides the joints. If fewer than 8 posable joints are found, the HUD shows a red "Rig problem" line.
- **Build number:** the HUD's bottom-right corner shows the build (`Config.BuildNumber`); a server keeps running the build it started with.
- **No overhead tags (build 37):** no names or bars float above anyone's head (Roblox's own name and health display is off too).
- **Bottom-left corner: only the body icon (build 36).** The class name and the consciousness and stamina bars that sat beside it are gone; the body icon shows injuries, and being dazed shows as the blur and the darkened edges.

### Controls (shipped defaults)

| Action | PC | Controller | Mobile |
|---|---|---|---|
| Move | WASD | Left stick | Thumbstick |
| Look and turn (no button held) | Mouse (locked) | Right stick | Drag empty screen |
| **Take hold of and swing left / right fist** (it starts where it is) | **Hold LMB / RMB, move the mouse** | — | — |
| Move a hand that holds someone (and them with it) | Hold that hand's mouse button, move the mouse | — | — |
| Both fists together (hold them up in front of your face to block) | Hold LMB + RMB | — | — |
| Jab (class basic strike for that hand) | Double-click LMB / RMB | RT (combo) / LT | Punch |
| Straight punch with a held fist | Hold Alt, push the mouse forward | — | — |
| Run (uses 9 stamina/s) | Shift (hold) | Left stick click | — |
| Crouch (down low on bent knees, leaning in, half walking speed, no running) | Ctrl (hold) | — | — |
| Lock-on (pulls the camera toward the nearest opponent in view) | Middle mouse or L (toggle) | Right stick click | — |
| Get up when down | Hold any direction (W A S D) | Left stick | Thumbstick |
| **Hotbar moves 1–4** | **R / T / C / X** (1–4 also work) | X / Y / D-pad left / D-pad right | Tap the hotbar icons |
| Kick (becomes **Stomp** next to a downed fighter) | Z | B | Kick |
| **Grab** with the left / right hand (press: the hand reaches out for 1.5 s and grabs what it touches; press again: let go; both hands lift). Attack while holding = throw (one hand: shove) | **Q / E** (nothing else uses them) | RB (both hands) | Grab (both hands) |
| Respawn now when knocked out or dead | G | RB | Grab |
| **Jump flip** (straight up; spin with W/S = flip forward / back, A/D = cartwheel left / right; let go to stop). Attack in the air for **jump kicks** | **Space**, then WASD in the air; Z, a click or R T C X up there | A, then the left stick; B or any attack | Jump |
| Dodge / step | V (+ WASD direction) | LB + A | Dodge |
| Test move (gym only) | 5 | D-pad down | — |
| Taunt | B | D-pad up | — |
| Break free when grabbed (standing, you can also just fight back) | Mash Q / E (down on the floor: any attack too) | Mash RB | Tap Grab |
| Menu | M | Select | HUD button |
| Controls panel (show / hide) | H | — | HUD button |
| Collapse (go limp on purpose) | K | — | — |
| Move editor | Menu → Moves or the HUD button (no hotkey) | HUD button | HUD button |

The hotbar sits bottom-centre: each key shows the move's **pose icon**, its name and a cooldown sweep. A blue dot marks a custom move that replaced the class move on that key.

**Hand control (Half Sword style).** Holding a mouse button takes hold of that fist, and from then on the mouse moves the fist. This is position control: the mouse's travel since the press is where the fist goes (about 220 px for a full sweep), and the camera stays still. **The fist starts where it is (build 36):** pressing the button doesn't jump the fist up into a guard by the shoulder; it stays where it was (by your side if it hung there) and, as the mouse moves, it eases over to where the mouse puts it, fully there after 0.8 of a full sweep of mouse travel (`Config.HandAnchorTravel`, about 175 px). Swings therefore start from the hand's real place.
- **Swings:** sweep across for a hook, up for an uppercut, a big arc for a haymaker. Toward the fist's own side the fist swings out round the shoulder, the arm opening steadily until a full sweep (offset 1) holds it straight out to the side at shoulder height; dragging past that, or past arm's length any other way, straightens the arm (over-extends).
- **Height and the head:** a held fist never goes much above your head (its centre stops level with the top of the head, `Config.HandMaxHeight` 0), and near the head it stays in front of the face rather than coming back into it, so you can't punch yourself or jam your shoulder into your head.
- **The elbow follows the swing.** Where the fist is sets the arm; how the mouse is moving it turns the elbow, which swings away from the motion: up and out behind a downward swing (an overhand) or a hook across the body, down under an uppercut. A brisk swing (about 900 px/s, `Config.ElbowSwingSpeed` 4 fist offsets/s) turns it all the way (`Config.ElbowSwing` 1.2); a slow drag barely does. The turn picks up within about 0.05 s and settles back to the elbow-out rest over about 0.25 s once the mouse stops. It goes only as far as the shoulder's range allows (less when the fist is far across the body), never costs the fist its target, and never turns the elbow inward (an outward backhand just lowers it). With Alt (straight punch) only the sideways motion counts. The server gets the swing with the fist target, so a body it simulates shows the same elbow.
- **Alt:** up/down instead pushes the fist straight out and back, for a controlled jab.
- **Both buttons:** both fists move together, each from where it is (build 37: they can hit; before, this was a high guard that couldn't). Hold them up in front of your face to block.
- **The hook trick:** hold both, release the punching hand, press it again and swing.
- **Damage** comes from how fast the fist is moving when it lands (below). LMB is the left hand and RMB the right, as originally specified; Half Sword uses the opposite.


### Hits and damage

- **Held-hand hits:** a hand steered with the mouse hits when it is swung at ≥ 12 studs/s into a fighter: the same damage curve as moves, with the part multiplier × 0.7 (`HandDamageScale`), speed capped at 130 (+ the victim's speed), 4 stamina per hit, once per victim per hand every 0.45 s. The server checks reach and that the hand is really at the part on its own posed copy of the attacker (posed from the replicated aim).
- **Damage comes from the speed of the punch** (`shared/HitMath`): the fist's (or foot's) speed relative to the part it lands on. **Power grows much faster than speed** (build 32): damage = 100 (`Config.FullPowerDamage`) × body-part multiplier (head 1.6, upper torso 1.1, arms 0.5–0.55, legs 0.8–0.9; × the style's kick factor for kicks, × what a hurt striking arm or leg leaves) × (speed ÷ 60 studs/s, `Config.FullPowerSpeed`) to the power 2.5 (`Config.PowerCurve`). So **one clean, fast hit to the body or head kills** from full health (100): a hook landing at 55 studs/s does about 88 to the body and 128 to the head, a full-power hit (60) 110 to the body; a jab (~35) does about 29 to the body and 42 to the head; half the speed does under a fifth of the damage. Past 120 the curve bends toward 200 (`Config.MaxHitDamage`) without reaching it. Only inside the move's active window; contacts under 6 studs/s are ignored. **Knockback = damage × 0.65** studs/s (`Config.KnockbackPerDamage`, build 33 tuning), at most 80 (`Config.MaxKnockback`), and it goes the way the fist was travelling. The admin panel (F2) logs every hit's speed, damage and knockback for tuning.
- **Any body part hurts (build 33).** Not only a move's fist or foot: any part of your body that runs into another fighter's body at 20+ studs/s relative (`Config.ImpactMinSpeed`; 35 against a body on the floor, so stepping over one doesn't hurt it) does damage on the same speed curve, × the struck part's multiplier × the striking part's (`Config.ImpactStrikers`: shins and feet 1.0, knees 0.9, headbutts 0.8, forearms and fists outside a move 0.7, shoulders and elbows 0.5, body slams 0.45). So knees and shins in a jump flip, a flying knee, a headbutt or coming down on someone all land: a flying knee at 45 studs/s to the head does about 70, a shin at 45 to the body about 54; walking into someone at the slowest speed that counts does about 3. Only the faster of the two parts strikes (running into someone hurts them, not you), one fighter's impacts on another come at most every 0.35 s, bodies a grip ties together don't hurt each other by being pulled in, and during a move the first part to land on someone is the move's hit on them (no double hits). Whoever simulates the striking body scans it each frame (`shared/Impact`: your client for your body, the server for bots); the server checks that the striking part is near the struck one (allowing for both bodies' lag) and caps the speed at 110 (`Config.ImpactSpeedCap`) plus the victim's own. The kill feed names them (Knee, Kick, Headbutt, Shoulder, Forearm, Body Slam; Flying … in the air).
- **Big hits floor you (build 33).** A hit of 21+ damage (`Config.KnockdownHit`, build 33 tuning; 45 when introduced) knocks you down at once, limp and flung, instead of only shoving you so you slide away on your feet; 42+ (`Config.KnockoutHit`; 70 when introduced) leaves you unconscious. Smaller hits shove you and you stay up if your legs catch it. **Fast-moving attackers' hits count (build 33):** the server's contact checks allow for how far behind it sees a moving body (0.15 s × both bodies' speed, plus a little for the striker's own speed), so jump kicks and flips that land on your screen aren't thrown out as "no contact".
- Part multipliers: Head 1.6 · UpperTorso 1.1 · LowerTorso 1.0 · legs 0.8–0.9 · upper arms 0.55 · forearms (with the fist) 0.5. Strike speed is measured at the fist or the foot (the last 0.6 studs of the forearm or shin).
- Fighters have **Consciousness 100** and **Health 100** (build 27; 150 until build 32). Hits drain consciousness (head ×1.0, torso ×0.35, limbs ×0.15 of the damage); it comes back at 12/s after 2 s without a hit. Low consciousness weakens the body (see Balance). Health takes every hit's full damage, falls and hits on a body lying on the floor, and never comes back by itself, only when you respawn. Fighters are knocked down (limp, then hold a direction to get up) when they **fall over** for real: a hard push, a sweep or a dazed stumble that the stepping legs can't catch.
- **Health, knockouts and deaths (build 27).** Out of consciousness, or floored by a big hit, a fighter is **unconscious** (knocked out); out of health it is **dead** (a killing blow from anywhere, or beating an unconscious body until nothing is left). Either way it lies limp and doesn't get up: it **respawns** 5 s later (`Config.RespawnTime`), or as soon as its player presses **G** (gamepad R1, the touch Grab button; from 0.4 s in). The screen shows UNCONSCIOUS or YOU DIED with the countdown (both respawn). Players get a fresh body at a spawn in their area; bots and dummies go back to their spot on their feet. The `Out` attribute ("KO" / "Dead") and `RespawnAt` (server time) tell the clients; the kill feed tags UNCONSCIOUS and KILLED.
- **Hidden health, injuries and killing blows (build 31).** Health is never shown and hits pop up no numbers: it is the fighter's overall state in the background (the server doesn't even publish it). **A killing blow**, a hit that takes the last of it, **kills the fighter wherever it lands** (an arm or a leg as much as the head) and whatever the fighter is doing: standing, in the air, held, lying down, unconscious or halfway up (a get-up in progress drops limp). (Build 31 called a standing killing blow a knockout; build 32 makes it a death again.) **Tuning the health applies at once** (build 32): everyone keeps the same share of what they had. **Every hit also hurts the part it lands on** (`shared/Injury`): the head, the body, each arm and each leg go from unhurt to as hurt as they get after 90 / 160 / 70 / 90 damage (`Config.Injury`), and stay hurt until you respawn. A hurt arm's shoulder and elbow muscles weaken (down to 50%) and its punches and swings do less (down to 55%); a hurt leg's hip and knee muscles weaken (down to 55%) and its kicks do less; the worse leg slows walking (down to 65%) and lets the legs push the body around less hard (shoves and grips move it more); a hurt body gets stamina back slower, a hurt head comes round slower. Blocking with your arms hurts your arms. The server keeps injuries and publishes them as `Injury<Region>` attributes (0..1); the HUD's body icon colours each part green, amber, red by how hurt it is (grey while down, white where you were just hit).
- Knockback: studs/s per point of damage (`Config.KnockbackPerDamage`), **the way the fist (or foot) was travelling** (build 31): a hook from the side knocks the victim sideways, a straight punch straight back, and (build 34) an uppercut lifts them: the swing counts in all three directions, so the small sideways drift of an uppercut no longer sends the victim sideways. **Uppercut moves launch (build 36):** an uppercut's hit window opens only once the fist is on its way up (no longer at the bottom of the dip, where the lagging physics arm could still be travelling down and slam the victim into the floor), and the move sets its own knock direction (straight up and a little forward, the move's `knock`, in the attacker's frame) instead of the fist's. On a knockdown the upward part of the push counts in full; only the sideways and downward parts are scaled by `KnockdownFling`. 95% of the direction follows the swing (`Config.KnockbackSwing`), the rest points straight away from the attacker along the floor; it never pulls the victim back in. **Downward blows drive down** (build 35, Gang Beasts style): an overhand, a hammer fist or a stomp pushes the body into the floor, so a standing fighter buckles and crumples and a body on the floor is slammed into it. The client sends its fist's velocity against the part it hit with each hit claim; the server only takes the direction from it. (× `KnockdownFling` plus a pop-up on knockdown, `KnockdownLift`, which fades the more the hit drives down: none for a straight-down slam.)
- **Knockdowns score a point.** Get-up time comes from the style (1.5–2.2 s, −0.15 s per Quick Up point, minimum 0.8 s). On standing, consciousness = at least the get-up pool (60) and the fighter is invulnerable for 0.9 s (stops juggling).
- **Ground hits** (kicks and stomps on downed players, every mode) drain 12 from the get-up pool (minimum 10) and push the get-up back 0.45 s, never past 6 s total.
- **No ring-outs.** Falls deal `(drop − 12 studs) × 2.2` damage, max 70. A fall within 6 s of being hit credits the attacker ("Haymaker + fall").
- **Slams (build 42).** A body flung into a wall or anything solid (railings, the bar counter, the AC unit, a water tank, a building) gets hurt: 6 damage at 30 studs/s into the surface, +0.8 per stud/s faster, at most 45 (`Config.SlamMinSpeed`, `SlamDamage`, `SlamDamagePerSpeed`, `MaxSlamDamage`); a throw (55 studs/s) into a wall does 26, enough to knock you down. The server measures it from the bodies' own motion (`server/SlamService`): a body that was flying at least that fast and lost most of that speed within a quarter of a second against a surface facing sideways or down (floors don't count: falls have their own damage). Only a launched body counts (down, held, or hit in the last second), so walking, running or dodging into a wall never hurts. It is credited to whoever is holding the body (they swung it into the wall: "Wall Slam") or to whoever hit it in the last 4 s ("Haymaker + wall slam"). A body slammed into a breakable prop takes half that (`PropSlamScale`; the prop gives way) and the prop takes the hit. Invisible walls only count right behind something you can see (the courtyard's railing).
- **Breakable props (build 42).** Every map has crates, barrels, chairs and tables (`server/PropService`): light, welded wooden pieces that physics knocks about. Any part of a body hitting one at 16 studs/s or more takes that many points off its health (×1.5 for a whole body; crates 45, barrels 60, chairs 30, tables 70: `Config.PropHealth`), so a crate takes a couple of good punches and smashes when someone is thrown into it. At 0 it splinters (the clients throw wooden planks of its colour, `HUD`'s "Break" effect) and comes back 30 s later once nobody is standing there (`Config.PropRespawn`); every prop on a map comes back whole at the start of each round.

### Blocking, grabs and stamina

- **Blocking is physical (build 37).** There is no guard button, guard pose or damage reduction any more (F, the gamepad's LB alone and the touch Guard button are gone; LB + A still dodges). To block, you put your arms between their fist and your head: hold a fist up in front of your face (or both, with both buttons). Limbs are real colliders, so a fist that meets an arm stops there, and the hit is scored on the part nearest the fist (players' held fists and moves, bots' moves), the arm, not the head behind it: an arm takes about half the damage (part multiplier 0.5–0.55) and only 15% of it comes off consciousness, against the full damage on the head. Arms you block with get hurt (injuries). Bots cover up the same way: when someone near them is mid-swing they sometimes bring both fists up in front of the face (`FighterPoser.CoverTarget`) and walk slower while they do.
- **Grabs (reworked in build 28)** are per hand and only hold on. **Q** grabs with the left hand and **E** with the right (gamepad RB and the touch Grab button: both); nothing else is on Q or E. Grabbing is a toggle (build 29): a press sends that hand reaching out in front for 1.5 s (`Config.GripReachTime`); the first body part it touches in that time (within 1.2 studs of the fist, any fighter, standing or down) is taken hold of where the fist touched it, as long as it lies within the class's grab range + 1 stud of the chest. It stays held with nothing held down; pressing the key again lets go (pressed while still reaching, it stops reaching). No prompts show during a grab. Taking hold costs 15 stamina (the second hand joins free) and holding drains 2 stamina/s per hand. **A grip lasts until it's let go (build 37):** no time limit (it was 6 s × grabStrength), and running out of stamina doesn't let go (you're just tired afterwards).
  - **The held part is attached to the hand (build 38, made safe in build 39, `shared/Grip.luau`).** A joint joins the held point to the centre of the holding fist: a two-attachment `AlignPosition` (`KD_GripJoint`) that pulls the hold into the fist and, equally, the fist back onto the hold, so the held body moves with the hand, no gap and no lag, and turns freely about the grip. It is strong but never unlimited (400 studs/s² × the held body's mass per hand, `Config.GripHoldForce`) and closes a gap no faster than 20 studs/s (`Config.GripHoldSpeed`). Build 38 used a rigid `BallSocketConstraint` that snapped shut at once: any time the two bodies were jammed into each other, the rigid joint and the collision fought and threw both players apart. Build 39 also keeps the holding arm (upper arm and forearm) from colliding with any part of the held body (a `KD_GripApart` folder of `NoCollisionConstraint`s per hand), and the holder's machine only forms the joint 0.3 s after the body is handed to it (`Config.GripJoinDelay`), once the ownership has actually arrived: a joint to a body another machine still simulates yanks the holder. A joint only holds steady when both bodies are simulated on the same machine (across two machines each sees the other a moment late and it tears), so **for the whole grab the held body is simulated on the holder's machine**: the server gives the holder's client network ownership of the whole body and marks it `HeldSim` = the holder's UserId (a bot holding someone: the server simulates both, `HeldSim` = 0 on a player's body). The server publishes the grip as two ObjectValues, `KD_Holding` on the holder and `KD_HeldBy` on the held, each with `<Hand>Part`, `<Hand>Point` and `<Hand>Anchor` for every hand that holds.
  - **The holder's machine drives the held body (build 38, `shared/Puppet.luau`).** From what the server publishes: its class, the move it's playing (`KD_Move` / `KD_MoveT`), its mouse-held fists (`KD_AimLeft` / `KD_AimRight`), knocked down or not, consciousness and injuries. So a held fighter on its feet keeps balancing (with the weaker drive of a held body), punching, kicking and raising its fists as its player does, a moment late; it can't walk off (its walking input never reaches the holder). Limp, it's a ragdoll in the holder's hands. Its own client stops driving it while it's held and takes it back, with fresh footing, the moment it's let go. Hits on it go to the holder's client (the Knockback remote carries the body): on its feet it steps, braces or falls; limp it's flung. A player holding a bot drives the bot the same way (the bot's AI still thinks and fights; the server keeps its hands off the body).
  - **An assist carries the weight the joint shouldn't.** An `AlignPosition` at the hold moves the held body toward where the holder's hand is going (the mouse's target included; responsiveness 150, `Config.GripResponsiveness`), capped per axis (below), so the holder's arm isn't left to haul a whole body by its muscles. **Sideways it pushes back on the holder's chest as hard as it pulls (build 40):** its other end is an attachment on the holder's UpperTorso (`KD_GripCarry`, reaction on). In builds 38–39 it pulled one-sidedly, and with the joint tying the bodies together whatever it couldn't reach shoved the pair along: the holder slid off fast in the pulled direction. **Up it only lifts** (`KD_GripLift`, a separate one-attachment AlignPosition, so the holder's legs needn't carry what the arms raise), never more than GripLift × what the held body weighs, so the two bodies can't take off together. **A held body that's down limp weighs little (build 40):** 15% of its weight (`Config.GripHeldWeight`), the rest held up by a `KD_GripFloat` force on every part, so it's easy to lift with one hand and swing about. Whatever the held body does beyond that (bracing, falling, swinging) goes through the joint into the holder's arm, which gives under a weight it can't hold. The build 37 soft pull-back on the holder's chest is gone (`GripStiffness`, `GripSlack`, `GripDamping`, `GripReaction`): the joint is the real reaction. For the moment before the handover lands, the hold aims 0.15 s ahead of a fist that arrives over the network (`Config.GripLead`).
  - **A grip is felt (build 30).** The holding hand stays firm where it caught (its anchor, in the holder's root space, no further out than the arm reaches): it doesn't follow the held body around, so moving away stretches the grip and it pulls, and the holder walking or turning drags the held body with it. While held, a body's legs keep only 35% of their drive (15% against both hands: `GripHeldDrive`, `GripHeldDrive2`), so the grip (the assist's 160 studs/s² with one hand) beats them (about 46): you can't just walk out of it; you break free or knock the hand off. **A held arm can't swing freely:** its shoulder and elbow muscles drop to 30% strength (`GripArmTone`), the grip pins and damps it, and the server cuts its hits (moves and mouse swings) to 35% damage (`GripArmDamage`).
  - **One hand never lifts a body on its feet.** Its assist is capped at 160 studs/s² × the body's mass sideways (60 before build 37, less than the 77 a limp body's floor friction takes, so one hand couldn't drag a limp body at all) and has no upward pull, so it can drag you along the floor but can't pick you up. A limp body (down, not getting up) is the exception (build 36): one hand can lift it a little, up to half its weight (`Config.GripLimpLift`), enough to raise an arm, a head or a shoulder off the floor but not to hold the whole body up. Drag you hard enough and you're pulled off balance: you fall like any other fall (a knockdown, ragdoll) and stay held. **Both hands** pull 1.6× harder and can lift, up to 1.4× the body's weight; the arms draw the hold in to the chest, which is how a body gets picked up. One hand holds at its anchor instead.
  - **Holding hands follow the mouse (build 36).** Hold the mouse button of a hand that holds someone and move the mouse: the hand goes where you put it, like a held fist, and the hold goes with it, so you can pull an arm about, haul a body around, lift it with both hands or tip a standing fighter over. A holding hand doesn't hit anyone; both buttons with both hands holding move them together. Let go of the button and the hand stays where you left it; a hand you haven't moved stays at its anchor (both hands: drawn in to the chest).
  - **Off their feet, they go limp (build 36).** A held fighter lifted off the floor (the pelvis more than 0.6 studs above standing height for 0.15 s, `Config.GripLiftOff`) or pulled off balance falls over: a knockdown, ragdoll, free to be moved around. While anyone holds a downed fighter it can't get up (a get-up in progress stops); it can only start getting up 0.5 s after the last hand lets go (`Config.GripLetGoDown`).
  - **What ends a grip (build 37):** letting go; a hit of 10+ damage on an arm that holds you knocks that hand off (`Config.GripKnockOff`; a weak flail doesn't); mashing the grab keys breaks the whole grip, 7 presses × the holder's grabStrength (× 1.5 against both hands, +1 per Iron Grip point), and the holder can't grab again for 3 s; a throw; the holder going down. A hand only slips off if it's torn more than 10 studs from its hold for a whole second (`GripSlip`, `GripSlipTime`; it was 4.5 studs for 0.3 s, easily reached through the network delay): that means something went badly wrong, never a normal fight.
  - Attacking while holding: with both hands a **throw** (22 × grabStrength damage, 55 studs/s launch; Grappler throws are called **Hip Throw**), with one hand a **shove** at half that. Held fighters can't jump, dodge or grab anyone (build 38: no chains of holds), and nobody can grab a fighter who is holding someone. **Holders can jump and flip (build 40):** whoever they hold comes along (and, lifted off the floor, goes limp and light), and the holding hands keep reaching for their holds in the air, so a flip swings the held body round with you; a holding hand's mouse button still steers it up there. Holders can't dodge or use moves (a move throws), but a free hand can still be raised and swung with the mouse, and a holding hand moved with its mouse button.
- **Stamina 100**, regenerates 22/s after 0.6 s idle. Costs: moves `6 + 0.35 × power`, dodge 18, grab 15 (+2/s per holding hand). Moves need at least half their cost. Below 25 stamina joints weaken (slower swings, easier to topple).
- **Dodge:** 52 studs/s burst in the movement direction (backstep with no input), 0.6 s cooldown.
- **Jump flip (Space):** the body is thrown straight up at 40 studs/s (about 7 studs high and 0.75 s in the air at gravity 108), costing 10 stamina with a 0.5 s cooldown; only from standing on the floor, not mid-move or while held (holding someone, you can: build 40). In the air the fighter drops into the plain default pose (arms straight down at the sides, chest and head square) with the knees bent 28° and the hips 14°, and the controls spin the body about its own axes: W front flip, S back flip, A and D cartwheels. **The spin starts slow and speeds up the longer you hold** (build 27): 120°/s at first, doubling every 0.2 s up to 1080°/s (`Config.FlipSpeed`, `FlipDoubleTime`, `FlipMaxSpeed`), about one full flip in a jump's air time. Letting go stops the spin where it is (the next spin starts slow again); nothing moves the body sideways (it keeps the momentum it jumped with). Grabs, dodges and held fists don't work in the air (a hand that already holds someone keeps holding).
  - **Legs on hinges:** while you spin, the legs swing apart on their hips and straighten as they open (`FighterPoser.AirPose`, up to 75°: `Config.FlipLegSpread`). Flipping splits them front and back, the leading leg up (the right on a front flip, the left on a back flip); cartwheeling opens them sideways in a straddle, the leg on the side you roll toward a little wider; both together do both. They open over about a tenth of a second and close again when you let go. In the air the leg muscles drop to 45% (`Config.AirLegTone`), so the legs also swing loosely with the spin; a kick tenses them again.
  - **Jump kicks:** every move works in the air (Z, a click throws that hand's punch, R T C X). It plays over the air pose and only moves what it keys. A kick in the air is a flying kick: unless the spin is opening the legs, the other leg tucks up under the body as the kicking leg goes out (hip 60°, knee 105°, as far as the kicking leg is raised); spinning keeps the legs split instead (a split kick). Kicks lean back, punches lean in. Nothing pushes off the floor up there, so at its first live frame a move throws the whole body forward by its lunge (a punch by the 7 studs/s step, a kick by at least 16 studs/s: `Config.AirKickPush`), never past 36 studs/s across the ground (`Config.AirMaxSpeed`). A move started before the jump should have landed extends the "coming down from a jump" window to the move's end (and the speed check), so a jump kick still counts as one; a body that comes down tipped over is down at once, mid-kick or not.
  - Coming down near the floor the balance takes over again: land upright and the legs get 0.4 s of extra push (up to 6× gravity) to soak up the drop and can't stumble; land tipped and the body only gets as much support as it is upright, so landing on your head or back topples you. The server checks you stood upright on the floor, charges the stamina and doesn't count a fall until 0.6 s after the jump should have landed; after that a bad landing is a knockdown ("Fell over").

## Classes (preset attack styles)

On first join every player picks a **class** on a full-screen picker that shows each class's R T C X hotbar as pose icons. The chosen class is unlocked for free, equipped, and its moves fill the hotbar immediately. Other classes are bought later in Menu → Classes (Brawler and Boxer free, Kicker 750 Cash / level 3, Grappler 1000 Cash / level 5).

Each class = basic combo + kick + stomp + 4 hotbar moves + stance + stance stats. All moves are plain Move data validated by the same rules as player moves (`tests/run_tests.luau` checks every preset, its bindings and its icon), so any of them can be copied into the editor and changed.

The presets are big and readable (build 25): every one has a deep wind-up before the hit and a follow-through after it. Straights cock the elbow back past the ribs and snap all the way out; hooks load the elbow out and back and carry on past the centre line; uppercuts dip by the hip and drive on up above the head; the overhand loops up over the shoulder and crashes down past the hip; the backfist, forearm smash and clothesline wind across and sweep through. Kicks chamber the knee high (front, push and high kicks to the chest, the stomp right up), snap out and pull the knee back in; the roundhouse turns the knee over and carries round, the low kick loads back and chops through, the knee swings back first and holds at the chest. The wind-up and follow-through frames aren't live, so they cost no power (the budget only counts the active window); they make the moves slower to come out and to recover and easier to read. No fist passes through its own head on any frame (checked with forward kinematics).

| Class | Identity | Click / RMB | Z (kick · stomp) | R | T | C | X | Stance stats |
|---|---|---|---|---|---|---|---|---|
| Brawler | Default all-rounder; wide, heavy swings | Jab / Straight | Front Kick · Stomp | **Haymaker** | **Overhand** | Shoulder Charge | Wild Hook | Walk 16, get-up 2.2 s |
| Boxer | Fast hands, footwork | Jab / Cross | Toe Kick · Stomp | **Hook** | **Uppercut** | Lead Hook | **Slip** (back-step) | Walk 17.5, get-up 1.5 s, kicks ×0.6 |
| Kicker | Long range, punishes approaches | Long Jab / Cross | Push Kick · Stomp | **Roundhouse** | High Kick | **Low Kick** | Backfist | Reach +1.5, kicks ×1.25 |
| Grappler | Close range, throws and clinch | Palm Strike / Forearm Smash | Knee · Stomp | **Headbutt** | Clothesline | Short Hook | Uppercut | Walk 15, grabs ×1.6, grab range 6, reach −0.5; grab = **Collar Tie**, throw = **Hip Throw** |

- Equipping a custom move on R/T/C/X (Menu → Moves → Key buttons) overrides that key's class move; unequipping restores it. Picking a class clears the overrides.
- Later classes (Drunken, Wrestler, Street) ship as content updates — they are just new entries in `Styles.luau`.

### Pose icons

Every move has an **icon**: a cartoony training dummy (yellow skin, red torso, big red gloves, blue legs) frozen mid-move, striking a **black see-through silhouette** where the move hits something, with a yellow impact burst on the striking limb. Icons are rendered live in ViewportFrames from `Icons.luau` pose data (no image uploads), cached per icon.

34 icons ship: Jab, Cross, Double Punch, Hook, Lead Hook, Uppercut, Overhand, Haymaker, Wind Up, Backfist, Palm Strike, Double Palm, Elbow Strike, Hammer Fist, Forearm Smash, Clothesline, Front Kick, Push Kick, Roundhouse, High Kick, Low Kick, Knee, Stomp (on a lying silhouette), Dropkick, Headbutt, Shoulder Charge, Collar Tie, Guard, Slip, Flex, Bow, Shrug, Come Here, Point. Custom moves pick any of them in the editor (**Choose icon**); the server keeps only known icon ids.

## Move editor

Players build a move by posing a copy of their own fighter at up to 8 keyframes, marking when the strike is live, previewing it with a ghost trail and testing it on physics before saving; the server validates every move.

### Move data format (schema v1)

```lua
export type Keyframe = {
    t: number,                      -- seconds from move start
    pose: { [string]: Vector3 },    -- joint name -> target angles (degrees)
    active: boolean?,               -- segment from this frame to the next can deal damage
    strength: number?,              -- 0..1 joint stiffness multiplier
    ease: ("Linear" | "Sine" | "Quad" | "Back")?, -- easing of the segment starting here (default Sine)
}

export type Move = {
    id: string,
    name: string,
    author: number,                 -- UserId (0 = preset)
    hand: "Left" | "Right" | "Kick",-- Kick = right leg
    keyframes: { Keyframe },
    cooldown: number,               -- seconds after the move ends before it can be reused
    version: number,                -- schema version for migrations
    lunge: number?,                 -- studs/s forward (negative = back-step) at the first active frame
    striker: ("Head" | "Torso")?,   -- strike with head/torso instead of hand/foot (headbutt, shoulder charge)
    code: string?,                  -- share code assigned by the server
    icon: string?,                  -- pose icon id (Icons.luau); unknown ids are dropped
}
```

Joints a keyframe omits carry the nearest defined value; joints a move never defines do what they normally do in a fight (the other arm hangs down, the legs step), so presets animate only the limb they use. The editor poses every joint (it fills the ones a move doesn't key with the stance) but saves only the joints a move moves off that stance somewhere, plus the striking limb (`MoveDraft`), so a class move copied into the editor and saved unchanged plays exactly like the class move (tested for every preset under every class's stance). DataStores hold poses as `{x, y, z}` arrays (`MoveCodec`).

### Editor UI

- **Start from a class move…** (under the name): every class's moves, keys first; **Edit copy** loads one as a new draft (saving adds it to your library as your own; the class move stays as it is). Menu → Classes → **Moves as templates** lists the same moves with **Copy** (straight into the library) and **Edit** (opens the editor on a copy).
- **Pose view:** a clone of your fighter on a pedestal in a ViewportFrame. Click a limb to select its joint, drag to rotate (vertical = swing X, horizontal = raise Z, Shift = twist Y), or use the ±5° steppers. **Mirror →** copies one side to the other; **Copy prev** copies the previous keyframe; **Reset joint** returns to stance.
- **Timeline:** numbered keyframe markers (drag to retime, ±0.02 s nudges), active segments highlighted, add/remove keys, per-keyframe live toggle, ease and stiffness.
- **Preview:** play at full speed or 0.25× slow-mo; the ghost trail plots the striking limb's path coloured blue→red by speed, larger dots on live frames.
- **Live stats:** duration, live time, windup, peak speed, reach and power vs. cap, plus the validator's verdict inline.
- **Test:** sends the draft to the server for validation, binds it to key 5 and drops you in the Training gym with dummies (damage readout) and a sparring bot.
- **Library (Menu → Moves):** list, edit, duplicate, delete, equip to hotbar keys E/R/T/C, shows its pose icon and each move's share code. Free players hold 10 moves.
- Works on every platform: mouse on PC; touch-drag on mobile; on console the bumpers cycle joints, the sticks rotate them, the d-pad picks keyframes and Y previews.

### Validation (server-side, on save, on load and before use)

| Rule | Limit | Why |
|---|---|---|
| Keyframes per move | 2 to 8, first at 0 s, ≥ 0.02 s apart | Readable and cheap to network |
| Total duration | 0.25 to 2.0 s | Stops instant or endless moves |
| Windup before first active frame | ≥ 0.12 s | Every hit is readable and blockable |
| Active window | ≤ 0.4 s total | Stops sweeping "always live" moves |
| Joint angles | clamped to per-joint ranges (`JointLimits.luau`) | No impossible bends or clipping exploits |
| Cooldown | 0.3 to 10 s | Stops spam |
| Lunge | −30 to 40 studs/s | Bounded movement |
| Power budget | peak speed × reach × active time ≤ **60** (presets top out at ~54: Push Kick) | Fast, long and wide can't all max together |
| Name | 1–24 characters, filtered via TextService | Roblox policy |

Speed and reach are estimated with forward kinematics of the striking limb on a standard R15 body (`MoveMath.luau`). Invalid moves are rejected with the reason shown inline. Any valid move is legal in every mode, so these limits are what keep ranked fair.

### Sharing

- Every saved move gets a 6-character share code (`KD_MoveCodes_v1` DataStore); entering a code copies it into your library.
- The kill feed has a **Copy** button for the move that knocked someone down (presets copy as editable templates).
- **Community board** (Menu → Community): top 10 moves by copies (`KD_MoveUses_v1` OrderedDataStore).

## Game modes and maps

| Mode | Players | Win condition | Status |
|---|---|---|---|
| Arena FFA | Up to 8 per server | Most knockdowns in a 5-minute round; 15 s intermission with map vote | **Live** |
| Training | Solo | None; 3 dummies (fast consciousness reset, damage numbers), a sparring bot, a fall-test ledge | **Live** |
| Duel | 1v1, best of 5 | First to 3 knockdowns | Update 1 |
| Team Brawl | 3v3 or 4v4 | Last team standing per round | Update 2 |
| King of the Ring | Up to 8 | Longest time holding the ring | Later |

When fewer than 2 people are in the arena, 2 bots join so nobody fights alone.

### Maps

- **The Courtyard** (Half Punch's castle courtyard; map key "Pit"): sandstone tiles with cracks inside a dark timber railing on spiked posts, grey stone castle walls with dark arches, battlements and torches, grass tufts and rocks; no edges; default. Crate stacks in the corners of the ring, barrels by the rails, two market tables with chairs. Outside: round towers on the castle's corners, the keep with its flag behind the north wall, then fields, woods, hills and snowy mountains.
- **Rooftop:** street level plus a roof 22 studs up joined by a ramp staircase; railings have gaps, so knocking someone off deals fall damage. Crates, barrels and a table on the roof; crates, barrels and two cafe tables in the street. The street is a city block: a sidewalk, then buildings shoulder to shoulder all round (their fronts are the edge of the map; build 42), side streets running off between more buildings, towers on the skyline.
- **The Knuckle Bar:** tables and chairs to stumble over (and smash), crates by the counter, barrels in the corners, a long bar and hanging lamps. Outside, over the walls: the street and the city round it.
- **Training Gym:** separate area, always available from the HUD. A row of crates along the east wall to throw people into, barrels, a table and chairs; countryside outside.
- **Admin room:** crates behind the dummies (knock one into them), a table and chairs, barrels; countryside outside.
- **Backdrops (build 42):** every map stands in its own scenery (`MapBuilder`: ground running off 950 studs each way, then things on it fading into the haze of an `Atmosphere`), so no map floats in the sky. The maps now sit 2000 studs apart so each backdrop has its square to itself.
- Maps rotate by vote between rounds (ties broken randomly).

## Progression and monetization

Progress unlocks breadth (styles, cosmetics, editor slots), never raw power, so a free player with a great custom move can beat a paying one.

### Progression

- **XP and levels:** level n → n+1 needs `100 + 40 × (n − 1)` XP. XP: 10 per knockdown, 6 per minute in a round, placement 60/40/25, participation 10.
- **Cash:** start with 150. 5 per knockdown, placement 100/60/40, participation 15 (placing without a knockdown only earns participation).
- **Spend Cash on:** Kicker (750, lvl 3), Grappler (1000, lvl 5), cosmetics (150–900), +2 move slots (400 each, up to +10).
- **Side-grades:** 3 upgrade points total, 300 Cash each, refundable for half: *Quick Up* (−0.15 s get-up) vs *Iron Grip* (one more press to shake off your grabs). Capped so they never decide a fight.

### Monetization (Robux)

| Item | Type | Notes |
|---|---|---|
| Extra move library slots | Game pass | 30 saved moves (free: 10) |
| Cosmetics: hand wraps, auras, hit effects | Cash now; developer products later | Purely visual |
| Taunts (Bow free, Flex, Shrug) | Cash now; developer product later | Purely visual, press T |
| VIP | Game pass | Chat badge, private server discount (the gold name tag went with the overhead tags in build 37) |
| Private servers | Roblox private servers | For friend groups and creators |

Game pass IDs live in `Config.GamePasses`; the shop shows "Coming soon" until they are set. **No pay-to-win:** nothing sold changes damage, balance or stamina.

## Technical architecture and anti-exploit

Each client simulates its own fighter for responsive controls; the server is the authority on every hit, score and saved move.

```
Shared (ReplicatedStorage.Shared): Types, Config, JointLimits, MoveRunner, MoveMath,
        MoveValidator, MoveCodec, Styles, Cosmetics, Icons, Body, FighterPoser, Rig, PoseFK, Remotes
Client: FighterController (procedural driver, balance, hit reporter)
        InputController · CameraController
        HUD · Menu · Editor
Server: CombatService (move starts, hit validator, consciousness, knockdowns and falls, grabs, physics guard)
        MoveService (move validator, library, share codes, board) · ProfileService (DataStore)
        CharacterService · RoundService · BotService · ShopService · MapBuilder
```

### Networking

- Each player owns the physics of their own character parts, so punches feel instant.
- The client tells the server when it starts a move (`MoveStart` with a binding, never a move) and reports hits as claims (victim, part, contact speed, binding). The server applies damage only after validation.
- Opponents' limbs replicate through Roblox physics. A held body moves to the holder's machine for the whole grab, so the hold can be a joint (`shared/Grip.luau`), and that machine drives it from the published attributes (`shared/Puppet.luau`).
- State the UI needs (Consciousness, Stamina, the injuries, Downed, Out, RespawnAt, Grabbed, HeldSim, Grabbing, GrabHands, Style) replicates as model attributes (health stays on the server); grips as the `KD_Holding` / `KD_HeldBy` ObjectValues.

### Anti-exploit checks

- **Move starts:** move resolved server-side from the player's own validated library/style; cooldown, stamina, busy and state checks; latency compensation capped at 0.2 s.
- **Hits:** attacker and victim within reach (7.5 + move reach + style reach + lunge), the move is the one the server saw start and is inside its active window (−0.15 / +0.45 s slack), one hit per victim per swing, contact speed clamped to what the move can produce (`1.6 × peak + 30`, + the victim's own speed, since speed is measured relative to the struck part), victim not invulnerable, 8 claims/s rate limit.
- **Moves:** every saved or loaded move runs through the validator; the server never trusts a move sent at fight time, only the stored validated copy.
- **Physics:** checks for impossible character speed (>45 studs/s) and teleports (>60 studs between checks) outside knockback/dodge/lunge/jump grace windows (a knockback's window is 1 s plus 1 s per 80 studs/s of the hit, so big hits can slide you to a stop); repeat offenders (4 strikes in 10 s) lose network ownership for 3 s.
- **Remotes:** typed payload checks, rejected on bad shape, token-bucket rate limits on every remote.
- **Admin tuning:** while the experience is private, everyone may tune (`Config.TuningForEveryone`; turn it off before going public). Otherwise only admins (group rank `Config.AdminGroupRank` and up, the owner of a user-owned game, `Config.AdminUserIds`, or anyone in Studio) may change physics values; the server checks it on every change and clamps each value to its slider's range. While any value is tuned away from its default, the physics check only logs (speeds and gravity may legitimately be off).

### Admin menu (F2): test room and physics tuning

Admins get an **Admin [F2]** button (top bar and bottom right). The menu's top row takes you to the **admin room** and back, and resets its dummies. The admin room is an empty 90-stud room away from the maps, with a 5-stud floor grid for judging throws and four training dummies (`MapBuilder.Admin`; dummies walk back to their pads and reappear if thrown more than 30 studs). While you are in it, a **hit log** on the left lists your last 8 hits: the part, the punch speed, the damage and the knockback. Like the gym, the room is out of rounds, rewards and arena bots, and you respawn there.

Below that, the menu has sliders (`client/AdminPanel`, `server/AdminService`, `shared/Tuning`) for 138 values, sorted into seven tabs (build 36) across the top of the list: **Combat** (hits, punches, impacts, slams and props), **Body** (muscles, ragdoll, injuries), **Balance** (balance, stepping), **Moving** (movement, jump), **Hands**, **Grabs** and **World** (gravity, clothing). Each tab shows how many of its values are changed. Admins are, for now while the experience is private, everyone (`Config.TuningForEveryone`). The sliders cover muscle strength and speed (all, and per region: arms, legs, waist and neck), hits (full-power hit speed and damage, how steeply power grows with speed, the damage cap, held-hand damage, the slowest hits that count, the knockdown and knockout hits and window, hidden health, respawn time, hit reactions, knockback, its cap and how far it follows the swing), body impacts (slowest contact that hurts, on a standing or a downed body, cooldown, and how hard heads, bodies, shoulders, forearms, knees and shins hit), slams (the slowest slam that hurts, its damage, how fast it grows and its cap, the share a prop slam does) and props (the slowest hit that hurts one, damage per speed, how much harder a body hits, each kind's health, how long until a broken one comes back), injuries (damage that fully hurts an arm, a leg, the head, the body; a hurt arm's strength and damage, a hurt leg's strength, walking speed and drive), punches (hip turn, chest twist, lean, kick lean, wind-up coil, step), jump flips (jump speed, starting spin speed, how fast it speeds up and its top speed, knee bend, how far the legs swing apart with the spin, leg looseness in the air, the jump kick's forward throw, spin torque and responsiveness, landing grace and cushion), grabs (how long a grab press reaches, how much drive a held body keeps against one or both hands, a held arm's muscle strength and hit damage, the joint's strength, how fast it closes a gap and how long it waits after the handover, how much a held limp body weighs, the one-hand assist, two-hand pull and lift, how hard the assist moves the held body, how far ahead it aims at a fist over the network, how far and how long a hand must be torn from its hold to slip off, the hit that knocks a holding hand off, stamina per held hand, how much one hand lifts a limp body, how high a held body must be lifted to go limp, how long after the last hand lets go it stays down), ragdoll looseness and friction, balance (including the fastest rise while getting up), stepping, the crouch (hip height, lean, walking speed), movement, mouse-hand sensitivity, how far the mouse travels before a held fist leaves where it started, the highest a held fist may go, how far the elbow follows the swing, gravity, and how clothing is shown (flat, both or wrapped; flip the wrapped offsets). A change applies to everyone in the server at once (the server publishes it as an attribute of `ReplicatedStorage.KD_Tuning`, every machine reads `Config` live). The fighter keeps playing on the keys while the panel has the mouse. Nothing is saved: the box at the bottom lists every changed value as lines of Luau to paste back into `Config.luau`, and a new server starts from the defaults.

### Project layout

- Rojo project with strict Luau, Wally manifest, Selene and StyLua configs (`default.project.json`, `selene.toml`, `stylua.toml`, `wally.toml`).
- `tests/run_tests.luau` runs the pure shared modules under plain Luau: validates every preset move and checks the validator rejects bad moves.
- Profiles use session locking (`UpdateAsync` lock with JobId, 10-minute stale timeout), autosave every 60 s and `BindToClose`, with schema migration on load, so moves and Cash are never lost or duplicated. In Studio with **Enable Studio Access to API Services** off, every DataStore call fails with a 403: the server stops at the first one and plays on a fresh profile that isn't saved (one warning in the Output says how to turn access on), instead of retrying for two minutes and kicking you.
- Maps are generated from code at server start, so the place file stays small and reviewable.

## Production roadmap

Build the feel first: each phase ends with a playtest gate.

1. **Movement prototype.** The procedural body holds a guard, walks, staggers from hits, falls and gets up. *Gate: it feels good to just move around.* — built
2. **One move, one hit.** Moves from data; contact detection; damage; knockdown and get-up. *Gate: landing a punch feels satisfying.* — built
3. **Styles and netcode.** Brawler and Boxer; server hit validation; 8-player test. *Gate: fights feel fair at ~150 ms ping.* — built, needs the 8-player test
4. **Move editor v1.** Pose, timeline, preview, save to DataStore, validation, equip to slots. *Gate: a new tester builds a working move in under 5 minutes.* — built
5. **Soft launch.** Arena FFA, training, Kicker and Grappler, progression, cosmetics shop, share codes. *Gate: retention and session length worth scaling.* — built; needs game pass IDs, icon/thumbnails, audio
6. **Live updates.** Duels, team modes, new maps and styles, a fuller community board.

## Launch KPIs

| Metric | Target for scaling |
|---|---|
| Time to first landed hit | < 10 s for 80% of new players |
| D1 / D7 retention | ≥ 25% / ≥ 8% |
| Average session | ≥ 12 min |
| Players who open the editor | ≥ 30%; who save a move ≥ 12% |
| Moves copied via codes / kill feed per DAU | ≥ 0.3 |

## Risks and open questions

- **Physics feel varies with ping and frame rate.** Mitigation: tune joint smoothing in `Rig.luau`, the hit window slack and the speed cap after the 8-player test.
- **Power budget tuning.** The cap (60) is set just above the strongest preset; watch the Community board for degenerate moves and tighten per-joint ranges first.
- **Avatar variety.** Solved by design: every fighter uses the same block body, so reach is equal; the head, hats, colours and classic clothes come from the avatar.
- **Audio** (hit thuds, crowd, music) and **VFX polish** are not in the slice yet.
- **Console** is supported in code but must be enabled in the experience settings after the content questionnaire.

## Implementation status

| Area | State |
|---|---|
| Stretched R6 block bodies on R15 joints (no wrists or ankles) with the player's head, hats, colours and classic clothing, procedural stance, walk, weighted turning, Half Sword-style mouse hands (IK), lock-on, run | Implemented |
| Active ragdoll: every limb simulated, driven by muscles (ball socket + AlignOrientation per joint), self-collision between a fighter's own limbs, hit reactions on the struck limb | Implemented, not yet playtested in Roblox |
| Physical balance: lift force under the pelvis and chest, upright torque, capture-point stepping legs with leg IK, real falls that become knockdowns; consciousness (head hits) weakening the body | Implemented (build 13), not yet playtested in Roblox |
| Half Punch-style limp knockdowns (slack muscles, joint limits, collisions, fling), collapse key (K) and hold-a-direction get-up (push-up / sit-up and rise, interruptible) | Implemented, not yet playtested in Roblox |
| Half Punch-style presentation: castle courtyard arena, gold-framed top buttons, controls panel (H), body-silhouette injury icon, red hit chips that stay on the floor, white knockdown flash | Implemented, not yet playtested in Roblox |
| Class picker, R T C X hotbar with 34 pose icons, 4 classes × 9–10 moves, grabs/throws, kicks, stomps, dodge, stamina, fall damage | Implemented |
| Server hit/move validation, rate limits, physics guard | Implemented |
| Admin physics tuning menu (F2): live sliders for muscles, hits, ragdoll, balance, stepping, movement, hands, gravity, with a copyable list of changes; open to everyone while private | Implemented (builds 17–18); its values were baked in as the defaults in build 19 |
| Admin test room (empty room, four dummies, hit log with punch speed, damage and knockback); damage and knockback from punch speed relative to the struck part | Implemented (build 20) |
| Elbow-out held fists; knockouts from big hits that floor you, with a screen vignette; hips, chest, lean and a step behind every punch | Implemented (build 21), not yet playtested in Roblox |
| Space jump flip (default pose, knees bent, WASD spins the body in the air, land on your feet or fall); dodge moved to V | Implemented (build 22), not yet playtested in Roblox |
| Held fists: the elbow turns with the way the mouse swings the fist | Implemented (build 23), not yet playtested in Roblox |
| Longer arms (3.0 studs), R6-style shoulder pivot so raised arms stay joined to the chest, a full sweep to your side straightens the arm out sideways, held fists capped at head height and kept off your own face | Implemented (build 24), not yet playtested in Roblox |
| Jump kicks (any move in the air, flying-kick tuck, forward throw), legs that hinge apart with the spin and hang loose in the air, bigger class moves (wind-ups, follow-throughs, high chambered kicks, kick lean), edit a copy of any class move in the editor | Implemented (build 25), not yet playtested in Roblox |
| Skinned bodies that stretch round the waist, elbows, hips and knees; health; knockouts and deaths that respawn after 5 s or on G, with a fast blackout; flips that start slow and speed up | Implemented (build 27), not yet playtested in Roblox |
| No delay between falling (or landing on your back) and the knockdown; per-hand grabs on Q / E that only hold on (one hand drags and can pull you off balance but never lifts, both hands lift), held fighters keep fighting; hotbar moved to R T C X, kick to Z | Implemented (build 28), not yet playtested in Roblox |
| Grabs are toggles: Q / E reaches that hand out for 1.5 s and holds what it catches until pressed again; no on-screen prompts during grabs | Implemented (build 29), not yet playtested in Roblox |
| Grips are felt: the fist holds firm where it caught, a held body's legs can't out-pull it, a held arm is weak and its hits do 35% | Implemented (build 30), not yet playtested in Roblox |
| Hidden health (no bars, no damage numbers); per-part injuries (hurt arms weaker and softer-hitting, hurt legs slower and weaker, a hurt body tires, a hurt head comes round slower), shown only as the body icon's colours; killing blows knock out from any part, in any state; knockback follows the swing (a side hook knocks sideways); no fling when getting up; the build 30 slider tuning made the defaults | Implemented (build 31), not yet playtested in Roblox |
| One clean, fast hit to the body or head kills: damage grows with speed to the power 2.5 (full power: 100 at 60 studs/s; jabs do a quarter to two fifths), health 100, knockback capped at 80; health tuning applies at once; killing blows are deaths again, the other out state reads UNCONSCIOUS (both respawn) | Implemented (build 32), not yet playtested in Roblox |
| Any body part that runs into someone fast enough hurts (knees and shins in flips, headbutts, shoulders, body slams); hits of 45+ floor you at once (70+ unconscious) instead of sliding you back; fast-moving attackers' hits (jump kicks, flips) no longer rejected for lag | Implemented (build 33), not yet playtested in Roblox |
| Uppercuts knock upward (knockback follows the swing in 3D, never down or back at the attacker); the build 33 slider tuning made the defaults (knockback 0.65 per damage, follows the swing 95%, knockdown at 21 damage, unconscious at 42, narrower stance, longer hit looseness) | Implemented (build 34), not yet playtested in Roblox |
| Downward blows (overhands, hammer fists, stomps) drive the victim down into the floor, Gang Beasts style; the knockdown pop-up fades on slams | Implemented (build 35), not yet playtested in Roblox |
| Body meshes carry texture coordinates (fixes the wrong-coloured left arm); clothing covers the rounded edges; uppercuts launch instead of slamming into the floor; holding hands move with the mouse, and a held fighter lifted or tipped over goes limp and can't get up until let go (one hand can raise a limp body's part); a held fist starts where the hand is; the HUD's corner shows only the body icon; tuning sliders sorted into tabs | Implemented (build 36), not yet playtested in Roblox |
| Grips stick: the hold is pinned to the fist (an AlignPosition, not a soft spring), one hand can drag a limp body (pull 160, was 60), a limp held body is simulated by the holder's machine (no lag), a standing one aims ahead of the fist; no time limit, stamina running out doesn't let go, a hand only slips off when torn 10 studs away for a second, only a solid hit (10+) knocks a hand off; no guard (blocking is putting your arms in the way; hits score on the part nearest the fist); no overhead name tags or bars | Implemented (build 37), not yet playtested in Roblox |
| The grabbed part is attached to the hand with a ball-socket joint: the held body (standing or limp) is simulated by the holder's machine for the whole grab, which drives it for its player from the published moves and held fists (`shared/Puppet.luau`); an assist carries it where the hand is going; held fighters can't grab, and nobody can grab a holder; the holder's pull-back spring and its 3 sliders are gone | Implemented (build 38), not yet playtested in Roblox |
| Grabs stop flinging players apart: the fist-to-hold joint is strong but force-capped and closes gaps slowly (it was rigid and snapped shut), the holding arm doesn't collide with the held body, and the joint waits 0.3 s for the handover; 3 new sliders | Implemented (build 39), not yet playtested in Roblox |
| Held limp bodies weigh 15% (easy to lift and swing); the carry assist pushes back on the holder's chest sideways (the holder no longer slides off in the pulled direction) and its lift is capped by the held body's weight; a held standing body's balance no longer fights being turned; holders can jump and flip with whoever they hold; hold Ctrl to crouch; 4 new sliders | Implemented (build 40), not yet playtested in Roblox |
| Clothing wrapped onto the skinned body (Textures on the mesh surface): it stretches round bent joints instead of showing skin-coloured bands at the waist and hips; the hips' underside is clothed; 2 new sliders (flat / both / wrapped, and flip) | Implemented (build 41), not yet playtested in Roblox |
| Slams: a launched body hitting a wall or solid item is hurt by its speed into it (credited to the holder or last attacker); breakable crates, barrels, chairs and tables on every map (splinter, come back after 30 s and every round); every map has a backdrop fading into haze (countryside, castle towers and keep, a city block); maps 2000 studs apart; the build 41 tuned balance values are the defaults; 13 new sliders | Implemented (build 42), not yet playtested in Roblox |
| Move editor (pose, timeline, preview, trail, test, save, share codes) | Implemented |
| Arena FFA rounds, map vote, 3 maps, training gym, bots | Implemented |
| Profiles (session lock, autosave, migration), Cash/XP/levels, shop, side-grades | Implemented |
| Kill feed copy, community board | Implemented |
| Game passes | Code ready; IDs pending in `Config.GamePasses` |
| Duel, Team Brawl, King of the Ring | Roadmap |
| Audio, thumbnails, icon | To do |
