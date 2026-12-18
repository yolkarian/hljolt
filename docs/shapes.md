# Shapes

A `Shape` is collision geometry. Shapes are immutable, reference counted on the native side, and can be shared by any number of bodies, also across worlds. Create a shape once per kind of object (every crate can use the same box) rather than once per body.

## Overview

| Factory | Geometry | Bodies |
| --- | --- | --- |
| `Shape.box(hx, hy, hz, density, convexRadius)` | Box with half extents | any |
| `Shape.sphere(radius, density)` | Sphere | any |
| `Shape.capsule(halfHeight, radius, density, axis)` | Cylinder with hemispherical caps | any |
| `Shape.convexHull(points, count, density, convexRadius)` | Convex hull of `hl.Bytes` points | any |
| `Shape.convexHullFromArray(points, density, convexRadius)` | Convex hull of a flat `Array<Float>` | any |
| `Shape.convexSphere(radius, segments, density)` | Sphere approximated by a convex hull | any |
| `Shape.mesh(vertices, vertexCount, indices, triangleCount)` | Triangle mesh from `hl.Bytes` | static only |
| `Shape.meshFromBytes(vertices, indices)` | Triangle mesh from `haxe.io.Bytes` | static only |
| `Shape.meshFromArrays(vertices, indices)` | Triangle mesh from arrays | static only |
| `Shape.offset(inner, x, y, z, rotation)` | Another shape, translated and rotated | like `inner` |
| `Shape.compound(parts)` | Several shapes, each placed in body space | any (static only if a part is a mesh) |

All parameters after the geometry are optional. Every dimension is in meters, densities in kg/m³ (default 1000).

## Primitives

```haxe
var crate = Shape.box(0.5, 0.5, 0.5);                // 1 m cube, 1000 kg
var ball = Shape.sphere(0.11, 80);                   // a football-sized, light ball
var pillar = Shape.capsule(1.0, 0.25);               // 2 m cylinder + caps along Z
var log = Shape.capsule(1.5, 0.2, 600, 0);           // along X (axis 0 = X, 1 = Y, 2 = Z)
```

- **Box:** `hx`, `hy`, `hz` are half extents. `convexRadius` (default 0.05 m) rounds the edges, which makes collision detection faster and more robust; it is clamped to the smallest half extent. Use 0 for exact sharp boxes such as level geometry.
- **Sphere:** the cheapest shape.
- **Capsule:** `halfHeight` is half the length of the cylinder part, without the caps, so the total length is `2 * halfHeight + 2 * radius`. `axis` defaults to Z.

## Convex hulls

```haxe
// a wedge: points as a flat array of x, y, z
var wedge = Shape.convexHullFromArray([0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1]);

// or from hl.Bytes holding Float32 triplets, e.g. vertices of a render mesh
var hull = Shape.convexHull(points, pointCount);
```

Jolt computes the hull of the points, so the input may contain interior points. Hulls are the right shape for most props: vases, rocks, furniture parts. A hull has at most 256 vertices: Jolt stops adding vertices when it reaches that limit, so very detailed inputs are approximated. Dozens of points are plenty for collision and keep building fast.

`Shape.convexSphere(radius, segments)` builds a sphere as a hull (`segments` around, `segments / 2` rings). Use it for bodies that must push [GPU strands](gpu.md): Jolt 5.7's hair solver only collides with convex hull shapes.

## Triangle meshes

```haxe
// Float32 x, y, z per vertex; Int32 i0, i1, i2 per triangle
var level = Shape.mesh(vertexBytes, vertexCount, indexBytes, triangleCount);
world.createBody(level, {motion: Static});

// from haxe.io.Bytes (12 bytes per vertex and per triangle) or from arrays
var floor = Shape.meshFromArrays([-10, -10, 0, 10, -10, 0, 10, 10, 0, -10, 10, 0], [0, 1, 2, 0, 2, 3]);
```

- **Static only.** A mesh has no volume, so it can only be used by `MotionType.Static` bodies; anything else throws. For moving objects use hulls or a compound of hulls.
- **One-sided triangles.** Wind triangles counter-clockwise when seen from the side bodies should collide with. A floor wound clockwise lets bodies fall through it from above.
- **The data is copied.** You can free or reuse the buffers afterwards. Degenerate and duplicate triangles are removed.
- **Building is the expensive part.** A 100k-triangle mesh takes about 35 ms to build (see [Benchmarks](benchmarks.md)); build level meshes once, at load time, and share the shape.

## Offset and compound shapes

```haxe
// a shape moved away from the body origin
var handle = Shape.offset(Shape.box(0.05, 0.05, 0.3), 0, 0, 0.8);

// a chair: every part has its own position and rotation in body space
var seat = Shape.box(0.25, 0.25, 0.03);
var back = Shape.box(0.25, 0.03, 0.3);
var leg = Shape.box(0.02, 0.02, 0.22);
var chair = Shape.compound([
	{shape: seat, z: 0.45},
	{shape: back, y: -0.22, z: 0.75},
	{shape: leg, x: 0.22, y: 0.22, z: 0.22},
	{shape: leg, x: -0.22, y: 0.22, z: 0.22},
	{shape: leg, x: 0.22, y: -0.22, z: 0.22},
	{shape: leg, x: -0.22, y: -0.22, z: 0.22},
]);
seat.dispose(); back.dispose(); leg.dispose(); // the compound keeps its own references
```

- `Shape.offset(inner, x, y, z, rotation)` places one shape; `rotation` is a `Quat` (identity when omitted).
- `Shape.compound(parts)` takes `CompoundPart` values: `shape`, the position `x/y/z` and the rotation `qx/qy/qz/qw`, all optional except `shape`. The compound is static (its parts cannot change), which is what Jolt calls a `StaticCompoundShape`; the body that uses it can still be dynamic.
- A compound that contains a mesh part can only be used by static bodies.

**Center of mass.** Jolt centers offset and compound shapes on their center of mass internally. hljolt hides this for body transforms: a body's position is always the shape origin (where the parts were placed from), not the center of mass. Two queries expose it:

```haxe
var com = chair.getCenterOfMass();        // in body space
var min = new Vec3(), max = new Vec3();
chair.getBounds(min, max);                // relative to the center of mass
// bounds in body space: min + com .. max + com
```

## Density and mass

The mass of a dynamic body comes from its shape's volume and density: a 1 m cube at the default 1000 kg/m³ weighs 1000 kg. Two ways to get the mass you want:

- pass a `density` to the shape factory (all bodies using the shape get that density), or
- set `BodySettings.mass` on the body (overrides the shape; the inertia is scaled to match).

`shape.volume` gives the volume in m³ (0 for meshes). Density does not matter for static and kinematic bodies.

## Lifetime

Shapes are reference counted:

- the `Shape` object holds one reference;
- every body using the shape holds its own reference;
- a compound or offset shape holds references to its parts.

`shape.dispose()` releases the `Shape` object's reference right away. The native shape is freed when the last reference is gone, so disposing a shape right after creating the bodies that use it is safe and recommended for one-off shapes. A disposed `Shape` object throws when it is used again (`createBody`, `offset`, `compound`, `getBounds`, `volume`).

Shapes that are not disposed are released by their GC finalizer, which only drops the reference; this is safe even while a world is stepping on another thread.

## Shapes and GPU strands

[GPU strands](gpu.md) only collide with convex hull shapes in Jolt 5.7, also when the hull is a part of a compound. Boxes, spheres and capsules are ignored by the strands. Give bodies that should push hair or cords a hull: `Shape.convexSphere`, or `Shape.convexHull` with the corners of a box.
