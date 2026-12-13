--!strict
-- The spinnable moves: 50 preset moves players win from Move spins (Menu > Moves) and equip on
-- the R / T / C / X hotbar, up to four at a time. Nineteen come from the old classes (shared/Styles),
-- the rest are written here: charges, slides and sweeps that trip, leaping and spinning strikes.
-- They are plain Move data played by the same runner as every class move; the pool-only fields
-- (low, dashTime, hop, spin, trip, power, shove) are read by FighterController, BotService and
-- CombatService.

local Styles = require(script.Parent.Styles)
local Types = require(script.Parent.Types)

type Move = Types.Move

local MovePool = {}

local M = Styles.Make
local V = M.V
local build = M.build
local straight = M.straight
local uppercut = M.uppercut
local kick = M.kick
local ST = M.stance -- arms: the brawler's guard as each move's first and last key
local REST = M.legRest -- legs: standing

MovePool.Rarities = { "Common", "Rare", "Epic", "Legendary" }
MovePool.RarityColor = {
	Common = Color3.fromRGB(190, 190, 196),
	Rare = Color3.fromRGB(80, 160, 255),
	Epic = Color3.fromRGB(190, 90, 255),
	Legendary = Color3.fromRGB(255, 186, 48),
}

local function with(extra: { [string]: any }, rarity: string, desc: string): { [string]: any }
	extra.rarity = rarity
	extra.desc = desc
	return extra
end

-- The pool's own moves -----------------------------------------------------------------------
local NEW: { Move } = {
	-- sprint into a slide, one leg out ahead along the floor: anyone it reaches goes over
	build("Move.SlideTackle", "Slide Tackle", "Kick", {
		{ t = 0, sh = ST[1], el = ST[2], both = true, hip = REST[1], knee = REST[2] },
		{ t = 0.1, sh = V(-15, 0, 35), el = V(30), both = true, hip = V(35, 0, 5), knee = V(-70) },
		{ t = 0.16, sh = V(-25, 0, 45), el = V(25), both = true, hip = V(78, 0, 5), knee = V(-8), active = true, ease = "Quad" },
		{ t = 0.6, sh = V(-25, 0, 45), el = V(25), both = true, hip = V(74, 0, 5), knee = V(-5) },
		{ t = 0.72, sh = V(10, 0, 20), el = V(60), both = true, hip = V(40, 0, 5), knee = V(-60) },
		{ t = 0.95, sh = ST[1], el = ST[2], both = true, hip = REST[1], knee = REST[2] },
	}, with({ low = 1, lunge = 42, dashTime = 0.5, trip = "Any", power = 0.5, cooldown = 2.5, icon = "Slide" }, "Epic", "Run, drop and slide feet first: trips anyone it reaches")),
	-- down low, the leg swings round at ankle height
	build("Move.LegSweep", "Leg Sweep", "Kick", {
		{ t = 0, hip = REST[1], knee = REST[2] },
		{ t = 0.14, hip = V(5, -45, 55), knee = V(-20) },
		{ t = 0.2, hip = V(8, -35, 58), knee = V(-8), active = true, ease = "Quad" },
		{ t = 0.36, hip = V(14, 70, 58), knee = V(-5) },
		{ t = 0.44, hip = V(14, 85, 48), knee = V(-15) },
		{ t = 0.64, hip = REST[1], knee = REST[2] },
	}, with({ low = 1, trip = "Legs", power = 0.6, cooldown = 1.6, icon = "Sweep" }, "Rare", "Crouch and sweep the legs: a leg hit takes them down")),
	-- head down, shoulder first, a long low run through the target
	build("Move.Spear", "Spear", "Left", {
		{ t = 0, sh = ST[1], el = ST[2], both = true },
		{ t = 0.12, sh = V(30, 0, -30), el = V(120), both = true },
		{ t = 0.18, sh = V(70, 0, -25), el = V(60), both = true, active = true },
		{ t = 0.55, sh = V(72, 0, -22), el = V(55), both = true },
		{ t = 0.62, sh = V(60, 0, -15), el = V(90), both = true },
		{ t = 0.82, sh = ST[1], el = ST[2], both = true },
	}, with({ striker = "Torso", low = 0.6, lunge = 40, dashTime = 0.45, trip = "Any", power = 0.7, cooldown = 2.5, icon = "Spear" }, "Epic", "Low tackle charge: whoever it hits goes down")),
	-- a short chop to the calf
	kick("Move.CalfKick", "Calf Kick", {
		{ 0, REST[1], REST[2] },
		{ 0.1, V(-20, -40, 40), V(-70) },
		{ 0.15, V(-12, -30, 40), V(-55), true, "Quad" },
		{ 0.28, V(5, 60, 30), V(-10) },
		{ 0.36, V(8, 80, 25), V(-18) },
		{ 0.5, REST[1], REST[2] },
	}, with({ trip = "Legs", power = 0.8, cooldown = 0.9, icon = "LowKick" }, "Common", "Quick low kick: a leg hit trips them")),
	-- guard up, a quick hop backwards out of range
	build("Move.HopBack", "Hop Back", "Right", {
		{ t = 0, sh = ST[1], el = ST[2], both = true },
		{ t = 0.08, sh = V(80, 0, -30), el = V(135), both = true, strength = 1 },
		{ t = 0.4, sh = V(80, 0, -30), el = V(135), both = true, strength = 1 },
		{ t = 0.52, sh = ST[1], el = ST[2], both = true },
	}, with({ lunge = -30, hop = 10, cooldown = 1.2, icon = "Guard" }, "Rare", "Hop back out of reach with the guard up")),
	-- a burst forward, shoulder first
	build("Move.Dash", "Dash", "Left", {
		{ t = 0, sh = ST[1], el = ST[2], both = true },
		{ t = 0.06, sh = V(60, 0, -30), el = V(130), both = true },
		{ t = 0.1, sh = V(65, 0, -28), el = V(128), both = true, active = true },
		{ t = 0.34, sh = V(65, 0, -28), el = V(128), both = true },
		{ t = 0.46, sh = ST[1], el = ST[2], both = true },
	}, with({ striker = "Torso", lunge = 50, dashTime = 0.25, power = 0.4, cooldown = 1.2, icon = "ShoulderCharge" }, "Common", "Burst forward: close the gap fast")),
	-- jump forward off the back leg and throw the cross in the air
	build("Move.SupermanPunch", "Superman Punch", "Right", {
		{ t = 0, sh = ST[1], el = ST[2], hip = REST[1], knee = REST[2] },
		{ t = 0.12, sh = V(20, 0, -25), el = V(140), hip = V(-20), knee = V(-50) },
		{ t = 0.18, sh = V(50, 0, -14), el = V(128), hip = V(-40), knee = V(-60), active = true, ease = "Quad" },
		{ t = 0.32, sh = V(96, 0, -4), el = V(0), hip = V(-45), knee = V(-40), active = true, ease = "Linear" },
		{ t = 0.4, sh = V(94, 0, -4), el = V(6), hip = V(-30), knee = V(-30) },
		{ t = 0.62, sh = ST[1], el = ST[2], hip = REST[1], knee = REST[2] },
	}, with({ hop = 16, lunge = 24, power = 1.1, cooldown = 1.6, icon = "Cross" }, "Rare", "Leap in and land a flying cross")),
	-- leap and drive the knee up into the chin
	build("Move.FlyingKnee", "Flying Knee", "Kick", {
		{ t = 0, sh = ST[1], el = ST[2], both = true, hip = REST[1], knee = REST[2] },
		{ t = 0.12, sh = V(85, 0, -30), el = V(100), both = true, hip = V(-30), knee = V(-50) },
		{ t = 0.18, sh = V(90, 0, -30), el = V(95), both = true, hip = V(10), knee = V(-60), active = true, ease = "Quad" },
		{ t = 0.32, sh = V(60, 0, -20), el = V(110), both = true, hip = V(120), knee = V(-145) },
		{ t = 0.42, sh = V(60, 0, -20), el = V(110), both = true, hip = V(115), knee = V(-140) },
		{ t = 0.64, sh = ST[1], el = ST[2], both = true, hip = REST[1], knee = REST[2] },
	}, with({ hop = 20, lunge = 22, power = 1.15, cooldown = 2, knock = Vector3.new(0, 0.8, 0.6), icon = "Knee" }, "Epic", "Jump and drive a knee up into them")),
	-- jump and throw both feet out flat
	build("Move.Dropkick", "Dropkick", "Kick", {
		{ t = 0, sh = ST[1], el = ST[2], both = true, hip = REST[1], knee = REST[2] },
		{ t = 0.12, sh = V(40, 0, 50), el = V(30), both = true, hip = V(80), knee = V(-120), bothLegs = true },
		{ t = 0.18, sh = V(40, 0, 60), el = V(20), both = true, hip = V(85), knee = V(-110), bothLegs = true, active = true, ease = "Quad" },
		{ t = 0.3, sh = V(40, 0, 60), el = V(20), both = true, hip = V(90), knee = V(-2), bothLegs = true },
		{ t = 0.45, sh = V(40, 0, 60), el = V(20), both = true, hip = V(88), knee = V(-5), bothLegs = true },
		{ t = 0.72, sh = ST[1], el = ST[2], both = true, hip = REST[1], knee = REST[2], bothLegs = true },
	}, with({ hop = 18, lunge = 28, power = 1.2, shove = 1.6, cooldown = 3, knock = Vector3.new(0, 0.35, 1), icon = "Dropkick" }, "Legendary", "Jump and launch both feet into them")),
	-- spin all the way round, leave the floor and whip the roundhouse
	kick("Move.TornadoKick", "Tornado Kick", {
		{ 0, REST[1], REST[2] },
		{ 0.22, V(55, -50, 65), V(-130) },
		{ 0.3, V(30, -30, 80), V(-95), true, "Quad" },
		{ 0.46, V(10, 80, 88), V(-8) },
		{ 0.54, V(5, 90, 75), V(-25) },
		{ 0.8, REST[1], REST[2] },
	}, with({ spin = 360, hop = 14, power = 1.25, cooldown = 2.2, icon = "Roundhouse" }, "Legendary", "Spin, jump and whip a roundhouse")),
	-- hop up, knee high, drive the heel down: made for someone on the floor
	kick("Move.JumpingStomp", "Jumping Stomp", {
		{ 0, REST[1], REST[2] },
		{ 0.16, V(105, 0, 5), V(-130) },
		{ 0.22, V(106, 0, 5), V(-128), true, "Quad" },
		{ 0.38, V(10, 0, 0), V(0) },
		{ 0.44, V(12, 0, 0), V(-4) },
		{ 0.64, REST[1], REST[2] },
	}, with({ hop = 16, lunge = 10, power = 1.2, cooldown = 1.8, knock = Vector3.new(0, -1, 0.2), icon = "Stomp" }, "Rare", "Jump and stomp down hard")),
	-- the uppercut that takes you off the floor with it
	uppercut("Move.LeapingUppercut", "Leaping Uppercut", "Right", ST, 0.18, 0.34, 0.6, with({ hop = 14, lunge = 8, power = 1.15, cooldown = 1.8, knock = Vector3.new(0, 1, 0.3), icon = "Uppercut" }, "Epic", "Spring up behind a launching uppercut")),
	-- the arm out like a bar, on the run
	build("Move.RunningLariat", "Running Lariat", "Right", {
		{ t = 0, sh = ST[1], el = ST[2] },
		{ t = 0.08, sh = V(0, -55, 85), el = V(0) },
		{ t = 0.13, sh = V(0, 0, 88), el = V(0) },
		{ t = 0.16, sh = V(0, 0, 88), el = V(0), active = true },
		{ t = 0.5, sh = V(0, 0, 88), el = V(0) },
		{ t = 0.58, sh = V(0, 55, 85), el = V(15) },
		{ t = 0.76, sh = ST[1], el = ST[2] },
	}, with({ lunge = 34, dashTime = 0.5, cooldown = 2, icon = "Clothesline" }, "Rare", "Charge in with the arm out")),
	-- head down, arms swept back, a long run into a headbutt
	build("Move.BullRush", "Bull Rush", "Left", {
		{ t = 0, sh = ST[1], el = ST[2], both = true },
		{ t = 0.12, sh = V(-30, 0, 30), el = V(20), both = true },
		{ t = 0.16, sh = V(-35, 0, 32), el = V(18), both = true, active = true },
		{ t = 0.55, sh = V(-35, 0, 32), el = V(18), both = true },
		{ t = 0.62, sh = V(20, 0, 10), el = V(60), both = true },
		{ t = 0.8, sh = ST[1], el = ST[2], both = true },
	}, with({ striker = "Head", low = 0.4, lunge = 38, dashTime = 0.45, cooldown = 2.2, icon = "Headbutt" }, "Rare", "Head down, charge straight through them")),
	straight("Move.LungeJab", "Lunge Jab", "Left", ST, 0.13, 0.24, 0.3, 0.48, with({ lunge = 24, dashTime = 0.3, cooldown = 0.8, icon = "Jab" }, "Common", "A long stepping jab")),
	-- spin right round and whip the back of the fist out
	build("Move.SpinningBackfist", "Spinning Backfist", "Right", {
		{ t = 0, sh = ST[1], el = ST[2] },
		{ t = 0.18, sh = V(15, 100, 65), el = V(145) },
		{ t = 0.26, sh = V(0, 100, 80), el = V(120), active = true, ease = "Quad" },
		{ t = 0.4, sh = V(0, 10, 85), el = V(10) },
		{ t = 0.46, sh = V(0, -12, 85), el = V(15) },
		{ t = 0.66, sh = ST[1], el = ST[2] },
	}, with({ spin = -360, power = 1.15, cooldown = 1.4, icon = "Backfist" }, "Rare", "Spin and crack them with a backfist")),
	-- spin and swing the heel through at head height
	kick("Move.SpinningHeelKick", "Spinning Heel Kick", {
		{ 0, REST[1], REST[2] },
		{ 0.2, V(40, 0, 30), V(-110) },
		{ 0.28, V(40, 0, 60), V(-60), true, "Quad" },
		{ 0.42, V(35, 0, 85), V(-5) },
		{ 0.5, V(30, 0, 80), V(-15) },
		{ 0.74, REST[1], REST[2] },
	}, with({ spin = -360, power = 1.2, cooldown = 2, icon = "Roundhouse" }, "Epic", "Spin and swing the heel at their head")),
	-- spin and lead with the elbow
	build("Move.SpinningElbow", "Spinning Elbow", "Right", {
		{ t = 0, sh = ST[1], el = ST[2] },
		{ t = 0.16, sh = V(90, 80, 30), el = V(150) },
		{ t = 0.22, sh = V(88, 60, 40), el = V(150), active = true, ease = "Quad" },
		{ t = 0.36, sh = V(80, -30, 70), el = V(140) },
		{ t = 0.42, sh = V(75, -40, 70), el = V(135) },
		{ t = 0.6, sh = ST[1], el = ST[2] },
	}, with({ spin = -360, power = 1.1, cooldown = 1.4, icon = "ElbowStrike" }, "Rare", "Spin round into a back elbow")),
	-- both arms straight out, spinning like a top
	build("Move.Windmill", "Windmill", "Right", {
		{ t = 0, sh = ST[1], el = ST[2], both = true },
		{ t = 0.12, sh = V(0, 0, 88), el = V(0), both = true },
		{ t = 0.16, sh = V(0, 0, 88), el = V(0), both = true, active = true },
		{ t = 0.62, sh = V(0, 0, 88), el = V(0), both = true },
		{ t = 0.8, sh = ST[1], el = ST[2], both = true },
	}, with({ spin = -360, power = 0.7, cooldown = 2.5, icon = "Clothesline" }, "Epic", "Spin with both arms out and hit everything near")),
	-- turn the back on them and drive the heel straight back, then turn to face them again
	kick("Move.SpinningBackKick", "Spinning Back Kick", {
		{ 0, REST[1], REST[2] },
		{ 0.16, V(60, 0, 5), V(-130) },
		{ 0.22, V(40, 0, 5), V(-120), true, "Quad" },
		{ 0.36, V(-55, 0, 5), V(-5) },
		{ 0.44, V(-50, 0, 5), V(-10) },
		{ 0.7, REST[1], REST[2] },
	}, with({ spin = 180, power = 1.25, shove = 1.4, cooldown = 1.8, icon = "PushKick" }, "Epic", "Turn and mule-kick straight back into them")),
	-- leg straight up high, chop the heel down
	kick("Move.AxeKick", "Axe Kick", {
		{ 0, REST[1], REST[2] },
		{ 0.16, V(130, 0, 15), V(-10) },
		{ 0.22, V(135, 0, 10), V(-5), true, "Quad" },
		{ 0.36, V(20, 0, 5), V(0) },
		{ 0.42, V(15, 0, 5), V(-5) },
		{ 0.62, REST[1], REST[2] },
	}, with({ power = 1.1, cooldown = 1.4, knock = Vector3.new(0, -1, 0.3), icon = "HighKick" }, "Rare", "Raise the leg high and chop the heel down")),
	build("Move.HammerFist", "Hammer Fist", "Right", {
		{ t = 0, sh = ST[1], el = ST[2] },
		{ t = 0.14, sh = V(165, 0, 10), el = V(40) },
		{ t = 0.2, sh = V(170, 0, 5), el = V(30), active = true, ease = "Quad" },
		{ t = 0.34, sh = V(60, 0, -5), el = V(15) },
		{ t = 0.4, sh = V(40, 0, -10), el = V(20) },
		{ t = 0.58, sh = ST[1], el = ST[2] },
	}, with({ cooldown = 0.8, knock = Vector3.new(0, -1, 0.2), icon = "HammerFist" }, "Common", "Bring the fist down like a hammer")),
	-- both hands locked together overhead, smashed down
	build("Move.DoubleAxeHandle", "Double Axe Handle", "Right", {
		{ t = 0, sh = ST[1], el = ST[2], both = true },
		{ t = 0.16, sh = V(170, 0, -15), el = V(20), both = true },
		{ t = 0.22, sh = V(172, 0, -18), el = V(15), both = true, active = true, ease = "Quad" },
		{ t = 0.36, sh = V(60, 0, -25), el = V(10), both = true },
		{ t = 0.42, sh = V(45, 0, -25), el = V(15), both = true },
		{ t = 0.62, sh = ST[1], el = ST[2], both = true },
	}, with({ power = 1.2, cooldown = 1.4, knock = Vector3.new(0, -1, 0.3), icon = "HammerFist" }, "Rare", "Both fists overhead, smashed down")),
	-- both palms shoved into the chest
	build("Move.DoublePalm", "Double Palm", "Right", {
		{ t = 0, sh = ST[1], el = ST[2], both = true },
		{ t = 0.12, sh = V(40, 0, -20), el = V(130), both = true },
		{ t = 0.18, sh = V(55, 0, -16), el = V(110), both = true, active = true, ease = "Quad" },
		{ t = 0.3, sh = V(92, 0, -14), el = V(5), both = true },
		{ t = 0.38, sh = V(90, 0, -14), el = V(8), both = true },
		{ t = 0.56, sh = ST[1], el = ST[2], both = true },
	}, with({ lunge = 10, power = 0.6, shove = 2.2, cooldown = 1, knock = Vector3.new(0, 0.15, 1), icon = "DoublePalm" }, "Common", "Shove them away hard with both palms")),
	straight("Move.Corkscrew", "Corkscrew", "Right", ST, 0.2, 0.32, 0.4, 0.62, with({ lunge = 12, power = 1.15, cooldown = 0.9, icon = "Cross" }, "Rare", "A twisting long cross")),
	-- the arm windmills back and down, then rips up through the chin
	build("Move.BoloPunch", "Bolo Punch", "Right", {
		{ t = 0, sh = ST[1], el = ST[2] },
		{ t = 0.12, sh = V(-40, 0, 40), el = V(20) },
		{ t = 0.22, sh = V(-60, 0, 20), el = V(10) },
		{ t = 0.28, sh = V(-20, 0, -10), el = V(60), active = true, ease = "Quad" },
		{ t = 0.42, sh = V(120, 0, -15), el = V(90) },
		{ t = 0.5, sh = V(150, 0, -15), el = V(85) },
		{ t = 0.7, sh = ST[1], el = ST[2] },
	}, with({ power = 1.15, cooldown = 1.2, knock = Vector3.new(0, 1, 0.4), icon = "Uppercut" }, "Rare", "Windmill the arm and rip an uppercut")),
	-- half hook, half uppercut, up under the ribs
	build("Move.ShovelHook", "Shovel Hook", "Right", {
		{ t = 0, sh = ST[1], el = ST[2] },
		{ t = 0.1, sh = V(10, -40, 60), el = V(100) },
		{ t = 0.15, sh = V(12, -30, 55), el = V(95), active = true, ease = "Quad" },
		{ t = 0.28, sh = V(60, 80, 50), el = V(90) },
		{ t = 0.34, sh = V(70, 95, 45), el = V(95) },
		{ t = 0.5, sh = ST[1], el = ST[2] },
	}, with({ cooldown = 0.7, icon = "Hook" }, "Common", "A rising hook up under the ribs")),
	-- dip and dig a hook into the body
	build("Move.BodyShot", "Body Shot", "Left", {
		{ t = 0, sh = ST[1], el = ST[2] },
		{ t = 0.1, sh = V(-10, -50, 70), el = V(80) },
		{ t = 0.15, sh = V(-15, -30, 65), el = V(82), active = true, ease = "Quad" },
		{ t = 0.28, sh = V(-10, 90, 60), el = V(85) },
		{ t = 0.34, sh = V(-5, 100, 58), el = V(90) },
		{ t = 0.5, sh = ST[1], el = ST[2] },
	}, with({ low = 0.5, cooldown = 0.7, icon = "LeadHook" }, "Common", "Duck low and dig a hook into the body")),
	build("Move.ElbowStrike", "Elbow Strike", "Right", {
		{ t = 0, sh = ST[1], el = ST[2] },
		{ t = 0.1, sh = V(80, -40, 80), el = V(150) },
		{ t = 0.14, sh = V(85, -30, 75), el = V(150), active = true, ease = "Quad" },
		{ t = 0.26, sh = V(85, 70, 40), el = V(150) },
		{ t = 0.32, sh = V(80, 80, 35), el = V(145) },
		{ t = 0.48, sh = ST[1], el = ST[2] },
	}, with({ lunge = 6, power = 1.05, cooldown = 0.6, icon = "ElbowStrike" }, "Common", "A short, sharp elbow across")),
	-- the leg arcs in from the outside at head height
	kick("Move.CrescentKick", "Crescent Kick", {
		{ 0, REST[1], REST[2] },
		{ 0.14, V(70, 0, 50), V(-40) },
		{ 0.2, V(100, 0, 45), V(-10), true, "Quad" },
		{ 0.34, V(110, 0, -10), V(-5) },
		{ 0.42, V(90, 0, -20), V(-20) },
		{ 0.62, REST[1], REST[2] },
	}, with({ cooldown = 1.1, icon = "HighKick" }, "Rare", "Arc the leg in at head height")),
	-- turn side-on and drive the heel out
	kick("Move.SideKick", "Side Kick", {
		{ 0, REST[1], REST[2] },
		{ 0.14, V(40, 0, 60), V(-130) },
		{ 0.2, V(30, 0, 75), V(-120), true, "Quad" },
		{ 0.32, V(10, 0, 88), V(-2) },
		{ 0.4, V(10, 0, 85), V(-8) },
		{ 0.62, REST[1], REST[2] },
	}, with({ spin = 90, lunge = 6, shove = 1.3, cooldown = 0.9, icon = "SideKick" }, "Common", "Turn side-on and drive the heel out")),
}

-- The class moves in the pool, and their rarity --------------------------------------------
local FROM_CLASSES: { { string } } = {
	{ "Brawler.WildHook", "Common", "A big looping hook" },
	{ "Brawler.ShoulderCharge", "Rare", "Charge in shoulder first" },
	{ "Brawler.Haymaker", "Rare", "Everything behind one huge hook" },
	{ "Brawler.Overhand", "Rare", "Loop the fist over the top and down" },
	{ "Boxer.LeadHook", "Common", "A tight hook off the lead hand" },
	{ "Boxer.LeadUppercut", "Rare", "Lead-hand uppercut that lifts them" },
	{ "Boxer.Hook", "Common", "The rear hook" },
	{ "Boxer.Uppercut", "Rare", "Rear uppercut that launches them" },
	{ "Boxer.Slip", "Rare", "Duck and step back out of the way" },
	{ "Kicker.Backfist", "Common", "Whip the back of the fist out" },
	{ "Kicker.LowKick", "Common", "Chop the thigh" },
	{ "Kicker.HighKick", "Rare", "Kick straight up at the head" },
	{ "Kicker.Roundhouse", "Rare", "Whip the shin round" },
	{ "Kicker.PushKick", "Common", "Push them away with the sole" },
	{ "Grappler.ShortHook", "Common", "A short hook in close" },
	{ "Grappler.Headbutt", "Rare", "Grab and drive the forehead in" },
	{ "Grappler.Clothesline", "Rare", "Run through them with the arm out" },
	{ "Grappler.ForearmSmash", "Common", "Smash the forearm across" },
	{ "Grappler.Knee", "Common", "Drive the knee up" },
}

MovePool.List = {} :: { Move } -- every pool move, in a stable order
MovePool.ById = {} :: { [string]: Move }
MovePool.Rarity = {} :: { [string]: string }
MovePool.Desc = {} :: { [string]: string }

for _, entry in FROM_CLASSES do
	local move = Styles.FindMove(entry[1])
	assert(move, `MovePool: no class move {entry[1]}`)
	table.insert(MovePool.List, move)
	MovePool.ById[move.id] = move
	MovePool.Rarity[move.id] = entry[2]
	MovePool.Desc[move.id] = entry[3]
end
for _, move in NEW do
	table.insert(MovePool.List, move)
	MovePool.ById[move.id] = move
	MovePool.Rarity[move.id] = move.rarity or "Common"
	MovePool.Desc[move.id] = move.desc or ""
end

-- Any move a fighter can play by id: a pool move or a class move.
function MovePool.Find(id: string): Move?
	return MovePool.ById[id] or Styles.FindMove(id)
end

-- How likely each rarity is on a spin (relative weights; Config.RarityWeights overrides).
MovePool.Weights = { Common = 55, Rare = 30, Epic = 12, Legendary = 3 }

-- Picks a move for a spin from those not in `owned` (`r`: 0..1 random numbers). The rarity is
-- rolled first (among rarities that still have unowned moves), then a move within it. Returns nil
-- once every move is owned.
function MovePool.Pick(owned: { [string]: boolean }, rand: () -> number, weights: { [string]: number }?): string?
	local w = weights or MovePool.Weights
	local byRarity: { [string]: { string } } = {}
	local total = 0
	for _, move in MovePool.List do
		if not owned[move.id] then
			local r = MovePool.Rarity[move.id]
			local list = byRarity[r]
			if not list then
				list = {}
				byRarity[r] = list
				total += w[r] or 0
			end
			table.insert(list, move.id)
		end
	end
	if total <= 0 then
		-- (only rarities weighted 0 left: pick from whatever is unowned)
		for _, move in MovePool.List do
			if not owned[move.id] then
				return move.id
			end
		end
		return nil
	end
	local roll = rand() * total
	for _, rarity in MovePool.Rarities do
		local list = byRarity[rarity]
		if list then
			roll -= w[rarity] or 0
			if roll <= 0 then
				return list[math.clamp(math.floor(rand() * #list) + 1, 1, #list)]
			end
		end
	end
	for _, rarity in MovePool.Rarities do
		local list = byRarity[rarity]
		if list then
			return list[#list]
		end
	end
	return nil
end

-- The body's turn through a move (degrees on top of the facing, + = left): spins finish halfway
-- through the live window; a full turn ends facing the same way, a part turn swings back to the
-- front over the recovery.
local function smooth(a: number): number
	a = math.clamp(a, 0, 1)
	return a * a * (3 - 2 * a)
end
function MovePool.SpinYaw(move: Move, t: number, first: number?, last: number?, duration: number): number
	local spin = move.spin
	if not spin or spin == 0 or t <= 0 or t >= duration then
		return 0
	end
	local a0 = first or 0
	local a1 = last or duration
	local done = math.max(0.05, math.min(duration, a0 + (a1 - a0) * 0.5))
	local turned = spin * smooth(t / done)
	if math.abs(spin) >= 360 then
		return turned
	end
	local back = (t - a1) / math.max(0.05, duration - a1)
	return turned * (1 - smooth(back))
end

return MovePool
