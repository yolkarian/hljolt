# Bodies

A `Body` is a rigid body in a world: a shape, a transform, a motion type and material properties. Create bodies with `World.createBody(shape, settings)`.

## Motion types

| `MotionType` | Moves by | Use for |
| --- | --- | --- |
| `Static` | never moves | level geometry, walls, terrain. Cheapest; lives in `Layers.STATIC`. |
| `Kinematic` | velocities you set, or `moveKinematic` | moving platforms, doors, carried objects. Not affected by forces or collisions, but pushes dynamic bodies. |
| `Dynamic` | the simulation: gravity, forces, impulses, collisions | props, debris, anything that falls or gets pushed. The default. |

## Creating a body

```haxe
var crate = world.createBody(Shape.box(0.4, 0.4, 0.4), {
	x: 2, z: 1,
	friction: 0.6,
	restitution: 0.1,
	userData: "crate-7",
});
var floor = world.createBody(floorMesh, {motion: Static});
var door = world.createBody(Shape.box(0.5, 0.05, 1), {motion: Kinematic, z: 1});
```

`BodySettings` fields, all optional:

| Field | Default | Meaning |
| --- | --- | --- |
| `motion` | `Dynamic` | `Static`, `Kinematic` or `Dynamic`. |
| `layer` | -1 | Object layer; -1 picks `Layers.STATIC` for static bodies and `Layers.MOVING` otherwise. See [object layers](worlds.md#object-layers). |
| `x`, `y`, `z` | 0 | Position of the shape origin (m). |
| `qx`, `qy`, `qz`, `qw` | identity | Rotation quaternion, normalized natively. |
| `friction` | 0.2 | Friction coefficient; the contact uses the combination of both bodies. |
| `restitution` | 0 | Bounciness, 0 (no bounce) to 1. |
| `mass` | 0 | Mass in kg; 0 computes it from the shape density. The inertia is scaled to match. |
| `linearDamping` | 0.05 | Linear velocity damping, dv/dt = -c·v. |
| `angularDamping` | 0.05 | Angular velocity damping. |
| `gravityFactor` | 1 | Multiplier for the world gravity; 0 makes the body float. |
| `sensor` | false | Detect overlaps without a collision response (a trigger). See [Contact events and sensors](contacts.md). |
| `reportContacts` | false | Report contact begin/end events for this body through `World.drainContacts`. |
| `allowSleeping` | true | Let the body fall asleep when it comes to rest. |
| `activate` | true | Wake the body when it is added (ignored for static bodies). |
| `ccd` | false | Continuous collision detection (linear cast) for fast bodies. |
| `userData` | null | Any Haxe value, stored on the `Body`. |

Creating a body throws when the world is full (`maxBodies`), when the layer is out of range, when the shape was disposed, and when a mesh shape is used by a non-static body.

## Reading state

Read state between steps, never during one:

```haxe
var pos = crate.getPosition();               // allocates a Vec3
crate.getPosition(pos);                      // reuses it
var rot = crate.getRotation();
crate.getTransform(pos, rot);                // position and rotation in one native call
var v = crate.getLinearVelocity();           // m/s
var w = crate.getAngularVelocity();          // rad/s
trace(crate.active, crate.motionType);
```

`active` is false while the body sleeps (and always for static bodies).

## Moving bodies

| Call | Effect |
| --- | --- |
| `setPosition(x, y, z, activate)` | Teleport. The body does not sweep through what lies between. |
| `setRotation(q, activate)` | Teleport the rotation. |
| `setTransform(x, y, z, q, activate)` | Both at once. |
| `setLinearVelocity(x, y, z)` | Set the velocity in m/s; wakes the body. |
| `setAngularVelocity(x, y, z)` | Set the angular velocity in rad/s; wakes the body. |
| `addImpulse(x, y, z)` | Instant change of momentum (kg·m/s) at the center of mass, e.g. an explosion or a kick. |
| `addForce(x, y, z)` | Force in N at the center of mass, applied during the next step only; call it every step for a continuous force. |
| `moveKinematic(x, y, z, q, dt)` | Kinematic bodies: sets velocities so the body reaches the target transform after `dt` seconds. |

`activate` (default true) wakes the body so the change takes effect immediately.

### Kinematic bodies

Kinematic bodies are moved by you and push dynamic bodies out of the way. Move them with velocities, not by teleporting, so the bodies they touch react correctly:

```haxe
// a lift moving between z = 0 and z = 3
var identity = new Quat();
var t = 0.0;
function stepLift(dt:Float) {
	t += dt;
	lift.moveKinematic(0, 0, 1.5 - 1.5 * Math.cos(t), identity, dt);
	world.step(dt);
}
```

Characters standing on a kinematic platform ride along (see [Characters](characters.md)).

### Switching between dynamic and kinematic

```haxe
crate.setMotionType(Kinematic);  // the player picked it up: it follows the hand
crate.setMotionType(Dynamic);    // dropped: it falls again
```

`setMotionType` switches between `Dynamic` and `Kinematic`. A body created `Static` cannot become kinematic or dynamic, and a mesh body cannot either; both throw. Switching a body to `Static` deactivates it.

## Sleeping and activation

Bodies that come to rest fall asleep: Jolt stops simulating them until something touches them or you change them. This is what keeps large scenes cheap.

- `activate()` and `deactivate()` wake a body or put it to sleep.
- `BodySettings.allowSleeping: false` keeps one body awake; `world.setSolverSettings(0, 0, false)` disables sleeping everywhere.
- Static sensors only see awake bodies (see [Contact events](contacts.md#sensors)).

## Materials

- `setFriction(v)` and `setRestitution(v)` change the material after creation.
- `setGravityFactor(v)` scales gravity per body: 0 for balloons and floating debris, 2 for a heavy, snappy fall.
- Damping (`linearDamping`, `angularDamping`) is set at creation.

## Continuous collision detection

Small fast bodies can pass through thin walls between two steps. `ccd: true` sweeps the body along its motion (Jolt's `LinearCast` motion quality) to catch that. It costs more per body; use it for projectiles and small fast props, not for everything.

## Sensors and contact events

`sensor: true` turns a body into a trigger volume, and `reportContacts: true` reports when a body starts and stops touching others. Both are covered in [Contact events and sensors](contacts.md). `body.setReportContacts(enabled)` toggles reporting later.

## Bulk reads

Reading every body with `getTransform` costs one native call per body. For many bodies use the bulk reads, which handle any number of bodies in one native call:

```haxe
// once: the ids of the bodies to read
var count = bodies.length;
var ids = new hl.Bytes(count * 4);
for (i in 0...count)
	ids.setI32(i * 4, bodies[i].id);

// every frame
var transforms = new hl.Bytes(count * 28);
world.readTransforms(ids, count, transforms);
// body i: x, y, z, qx, qy, qz, qw as Float32 at transforms + i * 28

var matrices = new hl.Bytes(count * 48);
world.readMatrices(ids, count, matrices);
// body i: 12 Float32 at matrices + i * 48, row by row:
// r00 r01 r02 tx | r10 r11 r12 ty | r20 r21 r22 tz
```

`readMatrices` writes the affine matrix `[R | t]` in the packing of an hxsl `Mat3x4`, ready to upload as GPU instance data. [Using hljolt with Heaps](heaps.md) shows both reads in practice (`BodySync` uses `readTransforms`).

## Identifying bodies

- `body.id` is the native body id: a slot index plus an 8-bit sequence number. It stays the same for the body's lifetime. When a removed body's slot is reused, the new body gets the next sequence number, so a stale id does not match it (the sequence wraps after 256 reuses of one slot).
- `world.getBody(id)` returns the `Body` for an id from a raycast, a contact event or a character's ground query, or null. Characters' inner bodies are not registered (compare ids instead).
- `body.userData` holds any Haxe value; hljolt never touches it.
- `body.valid` is true until the body is removed or its world destroyed.

## Removing bodies

```haxe
crate.remove();              // same as world.removeBody(crate)
```

Removing frees the native body. Removing a body through another world throws, and so does removing a character's inner body (destroy the character instead). Destroying the world removes every body at once.
