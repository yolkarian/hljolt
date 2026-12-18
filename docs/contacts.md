# Contact events and sensors

hljolt reports when two bodies start and stop touching. Use it for triggers (a door that opens when the player walks through it), impact sounds and particles, pickups, and damage. Events are collected natively during `step` and polled afterwards with `World.drainContacts`.

## Quick example

```haxe
var door = world.createBody(Shape.box(0.5, 0.1, 1), {motion: Static, z: 1, sensor: true});
var vase = world.createBody(Shape.convexHullFromArray(points), {z: 1.2, reportContacts: true});
var player = new Character(world, {innerBodyLayer: Layers.MOVING});

world.step(dt);
world.drainContacts(e -> {
	if (e.begin && e.involves(door.id) && e.other(door.id) == player.body.id)
		enterKitchen();
	if (e.begin && e.involves(vase.id) && e.speed > 2)
		playClink(e.x, e.y, e.z, e.speed);
});
```

## Which pairs report events

Events exist only for pairs where at least one body:

- is a **sensor** (`BodySettings.sensor: true`), or
- has **contact reporting** enabled (`BodySettings.reportContacts: true`, or `body.setReportContacts(true)` later).

Other pairs cost almost nothing: when a contact appears, the listener checks two flags; when one disappears, it checks a counter, and does a locked set lookup only while some reporting contact exists.

`setReportContacts(true)` on a body that already touches something gives no event for the existing contacts; the pair begins with its next new contact point. `setReportContacts(false)` stops new begin events, but a pair that began while reporting was on still gets its end event.

## Event semantics

`World.drainContacts(f)` calls `f` once per event and returns the number of events. The `ContactEvent` fields:

| Field | Begin | End |
| --- | --- | --- |
| `begin` | true | false |
| `body1`, `body2` | the two body ids, `body1 < body2` (unsigned) | same |
| `x`, `y`, `z` | world-space contact point | 0 |
| `nx`, `ny`, `nz` | contact normal from `body1` towards `body2` | 0 |
| `speed` | approach speed along the normal (m/s), never negative | 0 |

Helpers: `e.involves(id)` tests whether a body is part of the pair, and `e.other(id)` returns the partner of `id`.

**Pairs, not contact points.** Jolt tracks contacts per sub-shape pair (one per triangle, per compound part). hljolt merges them per body pair: a pair begins with its first contact point and ends with its last one. A box sliding across a triangle mesh therefore produces one begin and one end, not one per triangle.

**The event object is reused.** `f` receives the same `ContactEvent` instance for every event. Copy the fields you want to keep.

**World calls are allowed in `f`,** for example removing a body that was hit.

## When contacts end

A pair also ends when:

- one of the bodies **falls asleep** (Jolt removes the contacts of sleeping bodies), or
- one of the bodies is **removed**. The end event then arrives during the next `step`.

## Sensors

A sensor body detects overlaps but has no collision response: things pass through it.

- **Static sensors** see awake dynamic bodies and kinematic bodies, including characters' inner bodies. They do not see sleeping bodies: a crate that comes to rest inside a static trigger ends its contact when it falls asleep.
- **Kinematic sensors** with `allowSleeping: false` keep seeing sleeping bodies too.
- A `Character` is only seen through its inner body (`CharacterSettings.innerBodyLayer`, see [Characters](characters.md#inner-body)).

```haxe
// a trigger that also notices sleeping bodies
var zone = world.createBody(Shape.box(2, 2, 1), {motion: Kinematic, sensor: true, allowSleeping: false, z: 1});
```

## Impact speed

`speed` on a begin event is the speed at which the two bodies approached each other along the contact normal, in m/s. It is a good input for impact sound volume and for damage:

```haxe
world.drainContacts(e -> if (e.begin && e.speed > 0.5) {
	var volume = Math.min(1, e.speed / 8);
	sounds.play("thud", e.x, e.y, e.z, volume);
});
```

## Ordering

Jolt reports contacts from its worker threads in no particular order. hljolt sorts them so the result is deterministic:

- events of different `step` calls come in step order;
- within one `step` events are grouped by body pair, in ascending id order;
- each pair's events are in time order. With `collisionSteps > 1`, a fast body that enters and leaves a sensor within one `step` produces its begin before its end.

## Limits

- Up to **65536 events** wait in the native queue. Beyond that new events are dropped and counted; `world.takeDroppedContacts()` returns the count since the last call. Call `drainContacts` every frame and this never happens.
- Draining is linear in the number of events.
- The events are copied into a reusable native buffer, 64 at a time; draining allocates nothing per event.
