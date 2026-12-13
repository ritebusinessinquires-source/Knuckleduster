--!strict
-- Shared data types. Preset styles and player-made moves use the exact same Move format
-- ("Moves are data" pillar), so everything here is used by both client and server.

export type Pose = { [string]: Vector3 } -- joint name -> target angles (degrees, Euler XYZ)

-- Body measurements the procedural animation needs, read from each rig (Rig.Driver).
export type BodyInfo = {
	lieDrop: number, -- how far the pelvis drops from standing to lying on its back on the floor
	shoulders: { [string]: Vector3 }, -- "Left"/"Right" shoulder pivots in HumanoidRootPart space
	l1: number, -- shoulder to elbow
	l2: number, -- elbow to the fist (the end of the forearm)
	hips: { [string]: Vector3 }, -- "Left"/"Right" hip pivots in LowerTorso space
	thigh: number, -- hip to knee
	shin: number, -- knee to the sole (no ankle: the foot is the end of the shin)
	ankleDrop: number, -- how far above the floor the stepping legs aim the sole
	standHeight: number, -- pelvis (LowerTorso centre) above the floor, legs straight
	head: Vector3, -- the head's centre in HumanoidRootPart space (standing straight)
	headSize: Vector3,
}

export type Ease = "Linear" | "Sine" | "Quad" | "Back"

export type Keyframe = {
	t: number, -- seconds from move start
	pose: Pose, -- joint name -> target angles (degrees)
	active: boolean?, -- strike can deal damage from this frame until the next keyframe
	strength: number?, -- 0..1 joint stiffness multiplier
	ease: Ease?, -- easing of the segment that starts at this keyframe
}

export type Hand = "Left" | "Right" | "Kick"
export type Striker = "Head" | "Torso"

export type Move = {
	id: string,
	name: string,
	author: number, -- UserId (0 = built-in preset)
	hand: Hand,
	keyframes: { Keyframe },
	cooldown: number,
	version: number, -- schema version for migrations
	lunge: number?, -- studs/s forward (negative = back step) applied at the first active frame
	striker: Striker?, -- strike with head/torso instead of the hand/foot implied by `hand`
	code: string?, -- share code, assigned by the server when saved
	icon: string?, -- pose icon id from Icons.luau
	-- which way a clean hit throws the target whatever the fist was doing as it landed, in the
	-- attacker's frame (X right, Y up, Z forward): an uppercut launches (built-in moves only)
	knock: Vector3?,
	-- (the spinnable pool moves, shared/MovePool.luau; all optional)
	low: number?, -- 0..1: the body drops into a crouch for the move (slides, sweeps, body shots)
	dashTime: number?, -- seconds the lunge drives the body (default 0.22): slides and charges run on
	hop: number?, -- studs/s upward at the first live frame: leaping moves leave the floor
	spin: number?, -- degrees the body turns through the wind-up (+ = left); a full 360 ends facing the same way, less turns back after the hit
	trip: ("Legs" | "Any")?, -- a hit on a leg ("Legs") or anywhere ("Any") sweeps the victim off their feet
	power: number?, -- damage multiplier (sweeps and slides hit soft: the trip is the point)
	shove: number?, -- knockback multiplier
	rarity: string?, -- "Common" / "Rare" / "Epic" / "Legendary"
	desc: string?, -- one line for the Moves screen
}

export type StanceStats = {
	walkSpeed: number,
	getUpTime: number, -- seconds on the ground after a knockdown
	jointStrength: number, -- multiplier on joint torque
	kickDamage: number, -- multiplier on Kick moves
	grabStrength: number, -- multiplier on throw damage / grab hold time
	grabRange: number, -- studs
	reach: number, -- extra hit-validation reach (studs)
}

export type Style = {
	id: string,
	name: string,
	identity: string,
	signature: string,
	unlockText: string,
	price: number, -- Cash; 0 = free
	levelReq: number,
	stance: Pose,
	stats: StanceStats,
	moves: { [string]: Move }, -- move id -> move
	bindings: { [string]: string }, -- Basic1/Basic2/Kick/Stomp/Slot1..4 -> move id
	order: number,
}

export type HitClaim = {
	victim: Model,
	part: string,
	speed: number,
	binding: string,
	time: number,
}

return {}
