# Characters

`Character` wraps Jolt's `CharacterVirtual`: a capsule controller for players and NPCs. It is not a rigid body. Each `update` sweeps the capsule through the world, slides along walls, walks up slopes up to a maximum angle, climbs stairs, sticks to the floor when walking down, rides moving platforms and pushes dynamic bodies.

## Creating a character

```haxe
var player = new Character(world, {
	x: 0, y: 0, z: 0.05,     // feet position
	radius: 0.3,
	height: 1.7,
	maxSlopeAngle: 50,
	innerBodyLayer: Layers.MOVING,
});
```

`CharacterSettings` fields, all optional:

| Field | Default | Meaning |
| --- | --- | --- |
| `x`, `y`, `z` | 0 | Initial position of the bottom of the capsule (the feet). |
| `radius` | 0.3 | Capsule radius (m). |
| `height` | 1.7 | Total capsule height including both caps (m). |
| `maxSlopeAngle` | 45 | Steepest walkable slope, in degrees. Steeper ground makes the character slide. |
| `maxStrength` | 100 | Maximum force (N) the character applies when it pushes dynamic bodies. |
| `padding` | 0.02 | Distance kept between the capsule and the world (m). |
| `predictiveContactDistance` | 0.1 | Contacts closer than this are detected ahead of time (m). |
| `layer` | `Layers.MOVING` | Object layer used to decide what the character collides with. |
| `innerBodyLayer` | -1 | Layer of an optional kinematic inner body that follows the capsule; -1 for none. See [inner body](#inner-body). |
| `stepUp` | 0.3 | Highest stair step climbed automatically (m); 0 disables stair walking. |
| `stickToFloor` | 0.3 | Distance the character snaps down to stay on the floor when walking down slopes and stairs (m); 0 disables it. |

**Up direction.** The character's up axis is the opposite of the world gravity at the moment the character is created: +Z with the default gravity, +Y with `gravityY: -9.81`. Set the gravity before creating characters.

## Moving a character

```haxe
// every fixed step, before world.step
var speed = 4.0;
var state = player.update(dt, inputX * speed, inputY * speed, 0, jumpPressed ? 5.0 : 0);
world.step(dt);
```

`update(dt, vx, vy, vz, jumpSpeed)`:

- `(vx, vy, vz)` is the desired velocity in m/s, usually horizontal. The vertical part of the motion is driven by gravity and the ground: the character falls when it is in the air and stays on the ground otherwise.
- `jumpSpeed > 0` jumps with that upward speed (m/s) when the character is on the ground; it is ignored in the air.
- The call moves the character for `dt` seconds, then refreshes its state fields and returns the new `groundState`.

Call `update` from the world's thread, between `step` calls. Characters are not moved by `step` itself.

After `update`, read:

| Field | Meaning |
| --- | --- |
| `x`, `y`, `z` | Feet position. |
| `vx`, `vy`, `vz` | Linear velocity. |
| `groundState` | See below. |
| `supported` | True when standing on something that supports the character (`OnGround` or `OnSteepGround`). |

`refresh()` re-reads these fields from the native character, for example after a teleport.

## Ground state

| `GroundState` | Meaning |
| --- | --- |
| `OnGround` | Standing on walkable ground. |
| `OnSteepGround` | Touching ground steeper than `maxSlopeAngle`; the character slides down. |
| `NotSupported` | Touching something that does not support it, e.g. the edge of a ledge; it falls. |
| `InAir` | Touching nothing. |

More about the ground:

```haxe
var n = player.getGroundNormal();        // zero vector in the air
var gv = player.getGroundVelocity();     // velocity of a moving platform
var groundId = player.getGroundBodyId(); // -1 if none
var ground = world.getBody(groundId);
```

## Stairs, slopes and platforms

- **Stairs:** steps up to `stepUp` high are climbed while walking into them. Set `stepUp: 0` to disable it.
- **Walking down:** `stickToFloor` keeps the character on the ground when it walks down slopes or stairs instead of launching off every edge.
- **Slopes:** ground up to `maxSlopeAngle` is walkable; steeper ground is `OnSteepGround` and the character slides.
- **Moving platforms:** standing on a kinematic or dynamic body carries the character along; `getGroundVelocity` reports the platform's velocity.
- **Pushing:** the character pushes dynamic bodies with at most `maxStrength` newtons.

`setStepSettings(stepUp, stickToFloor)` changes the stair and floor settings later, for example to disable stair walking while crouching.

## Inner body

A `CharacterVirtual` is invisible to the rest of the world: raycasts do not hit it and sensors do not see it. Set `innerBodyLayer` to give the character a kinematic inner body that follows the capsule:

```haxe
var player = new Character(world, {innerBodyLayer: Layers.MOVING});

// sensors report it
world.drainContacts(e -> {
	if (e.begin && e.involves(door.id) && e.other(door.id) == player.body.id)
		openDoor();
});

// raycasts hit it: ignore it for the player's own camera ray
world.raycast(eyeX, eyeY, eyeZ, dx, dy, dz, hit, Layers.ALL, player.body);
```

- `player.body` is the inner body, or null when the character has none. It is moved by the character on every `update`; only read from it.
- It is not registered in the world (`world.getBody` returns null for its id, so that the world does not keep dropped characters alive). Compare ids instead.
- It is removed together with the character; removing it directly throws.
- It also pushes dynamic bodies on layers it collides with. If the character's own pushing is enough, put the inner body on a layer that does not collide with props.
- It counts towards `maxBodies`. Creating a character throws when its inner body does not fit.

## Teleporting

```haxe
player.setPosition(0, 0, 10);   // keeps the velocity
player.setVelocity(0, 0, 0);    // reset it too
```

## Destroying

```haxe
player.destroy();
```

`destroy` frees the native character and its inner body. Destroying the world destroys its characters too. A character that is only dropped is freed by its GC finalizer: the finalizer queues it, and the world deletes it on its next `step` (the GC may run on another thread while the world steps).

## Cost

A character update costs about 2 µs in the test scene (see [Benchmarks](benchmarks.md)), so dozens of NPC characters are affordable.
