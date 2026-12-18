import haxe.Timer;
import jolt.*;

/**
	hljolt test + benchmark (HashLink). Exits with code 1 when a check fails.

	1. 500 dynamic boxes dropped on a ~100k-triangle static mesh (single thread and thread pool)
	2. raycasts (hit, miss, layer mask, ignored body) and ray throughput
	3. CharacterVirtual walking up stairs and a ramp, pushing a crate
	4. shapes (sphere, capsule, convex hull, offset), body getters/setters, layers, removal, destroy
	5. determinism: identical checksums for repeated runs and different thread counts
**/
class Main {
	static var failures = 0;
	static var checks = 0;

	static function check(cond:Bool, what:String) {
		checks++;
		if (!cond) {
			failures++;
			Sys.println('  FAIL: $what');
		} else
			Sys.println('  ok: $what');
	}

	static inline function ms(t0:Float):Float {
		return (Timer.stamp() - t0) * 1000;
	}

	static function r(v:Float, digits = 2):Float {
		var p = Math.pow(10, digits);
		return Math.round(v * p) / p;
	}

	static function near(a:Float, b:Float, eps = 1e-3):Bool {
		return Math.abs(a - b) <= eps;
	}

	// ---------------------------------------------------------------- scene helpers

	/** Floor grid + 4 walls + 24-gon prisms as raw triangle soup (CCW from outside). **/
	static function buildMesh(targetTris:Int):{vertices:haxe.io.Bytes, indices:haxe.io.Bytes, tris:Int} {
		var v = new Array<Float>();
		var ix = new Array<Int>();
		function quad(ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float, cx:Float, cy:Float, cz:Float, dx:Float, dy:Float, dz:Float) {
			var b = Std.int(v.length / 3);
			for (f in [ax, ay, az, bx, by, bz, cx, cy, cz, dx, dy, dz])
				v.push(f);
			for (i in [b, b + 1, b + 2, b, b + 2, b + 3])
				ix.push(i);
		}
		function box(x0:Float, y0:Float, z0:Float, x1:Float, y1:Float, z1:Float) {
			quad(x1, y0, z0, x1, y1, z0, x1, y1, z1, x1, y0, z1); // +X
			quad(x0, y0, z0, x0, y0, z1, x0, y1, z1, x0, y1, z0); // -X
			quad(x0, y1, z0, x0, y1, z1, x1, y1, z1, x1, y1, z0); // +Y
			quad(x0, y0, z0, x1, y0, z0, x1, y0, z1, x0, y0, z1); // -Y
			quad(x0, y0, z1, x1, y0, z1, x1, y1, z1, x0, y1, z1); // +Z
			quad(x0, y0, z0, x0, y1, z0, x1, y1, z0, x1, y0, z0); // -Z
		}
		var n = 40, s = 20.0;
		for (i in 0...n)
			for (j in 0...n) {
				var x0 = -s * 0.5 + i * s / n, x1 = x0 + s / n;
				var y0 = -s * 0.5 + j * s / n, y1 = y0 + s / n;
				quad(x0, y0, 0, x1, y0, 0, x1, y1, 0, x0, y1, 0);
			}
		box(-10.2, -10.2, 0, -10, 10.2, 3);
		box(10, -10.2, 0, 10.2, 10.2, 3);
		box(-10, -10.2, 0, 10, -10, 3);
		box(-10, 10, 0, 10, 10.2, 3);
		var rings = 0, seg = 24;
		while (ix.length / 3 < targetTris - 50) {
			var cx = -8 + (rings % 16) * 1.0;
			var cy = -8 + (Std.int(rings / 16) % 16) * 1.0;
			var rad = 0.35, h = 0.9 + (rings % 5) * 0.05;
			for (k in 0...seg) {
				var a0 = k / seg * Math.PI * 2, a1 = (k + 1) / seg * Math.PI * 2;
				var x0 = cx + Math.cos(a0) * rad, y0 = cy + Math.sin(a0) * rad;
				var x1 = cx + Math.cos(a1) * rad, y1 = cy + Math.sin(a1) * rad;
				quad(x0, y0, 0, x1, y1, 0, x1, y1, h, x0, y0, h);
				quad(cx, cy, h, x0, y0, h, x1, y1, h, cx, cy, h);
			}
			rings++;
		}
		var vb = haxe.io.Bytes.alloc(v.length * 4);
		for (i in 0...v.length)
			vb.setFloat(i * 4, v[i]);
		var ib = haxe.io.Bytes.alloc(ix.length * 4);
		for (i in 0...ix.length)
			ib.setInt32(i * 4, ix[i]);
		return {vertices: vb, indices: ib, tris: Std.int(ix.length / 3)};
	}

	static var meshCache:{vertices:haxe.io.Bytes, indices:haxe.io.Bytes, tris:Int};

	/** Drops `count` boxes on the mesh, steps `frames` frames; returns timings and a transform checksum. **/
	static function boxBench(threads:Int, count:Int, frames:Int, seed:Int, verbose:Bool) {
		if (meshCache == null)
			meshCache = buildMesh(100000);
		var world = new World({maxBodies: 2048, threads: threads});
		var t0 = Timer.stamp();
		var meshShape = Shape.meshFromBytes(meshCache.vertices, meshCache.indices);
		var floor = world.createBody(meshShape, {motion: Static, friction: 0.6});
		var meshMs = ms(t0);
		meshShape.dispose(); // the body keeps its own reference

		var rng = seed;
		inline function rnd() {
			rng = (rng * 1103515245 + 12345) & 0x7FFFFFFF;
			return rng / 2147483647.0;
		}
		var boxShape = Shape.box(0.25, 0.25, 0.25, 250);
		var ids = new hl.Bytes(count * 4);
		var bodies = [];
		for (i in 0...count) {
			var col = i % 10, row = Std.int(i / 10) % 10, lay = Std.int(i / 100);
			var b = world.createBody(boxShape, {
				x: -3.0 + col * 0.65 + (rnd() - 0.5) * 0.02,
				y: -3.0 + row * 0.65 + (rnd() - 0.5) * 0.02,
				z: 0.3 + lay * 0.55,
				friction: 0.5,
				restitution: 0.1
			});
			ids.setI32(i * 4, b.id);
			bodies.push(b);
		}
		world.optimizeBroadPhase();

		var errors = 0;
		for (i in 0...30)
			errors |= world.step(1 / 60);
		var sum = 0.0, max = 0.0;
		for (f in 0...frames) {
			var tf = Timer.stamp();
			errors |= world.step(1 / 60);
			var d = ms(tf);
			sum += d;
			if (d > max)
				max = d;
		}

		var out = new hl.Bytes(count * 7 * 4);
		world.readTransforms(ids, count, out);
		var checksum = 0.0, minZ = 1e9, finite = true;
		for (i in 0...count * 7) {
			var f:Float = out.getF32(i * 4);
			if (!Math.isFinite(f))
				finite = false;
			checksum += f * ((i % 97) + 1);
		}
		for (i in 0...count) {
			var z:Float = out.getF32((i * 7 + 2) * 4);
			if (z < minZ)
				minZ = z;
		}

		// ray throughput: 10k vertical rays onto the mesh
		var hit = new RayHit(), hits = 0;
		var tr = Timer.stamp();
		for (i in 0...10000)
			if (world.raycast(-9.5 + (i % 100) * 0.19, -9.5 + Std.int(i / 100) * 0.19, 5, 0, 0, -10, hit))
				hits++;
		var rayMs = ms(tr);

		var res = {
			stepMs: sum / frames,
			stepMaxMs: max,
			meshMs: meshMs,
			checksum: checksum,
			minZ: minZ,
			finite: finite,
			errors: errors,
			active: world.activeBodyCount,
			bodies: world.bodyCount,
			threads: world.threadCount,
			rayUs: rayMs * 1000 / 10000,
			hits: hits,
			floorId: floor.id
		};
		if (verbose)
			Sys.println('  threads=$threads (jobs=${res.threads}) bodies=${res.bodies} meshTris=${meshCache.tris} addMesh=${r(meshMs, 1)}ms '
				+ 'step avg=${r(res.stepMs, 3)}ms max=${r(max, 2)}ms active=${res.active} rays=${r(res.rayUs, 3)}us/ray hits=$hits '
				+ 'mem=${r(World.nativeMemory() / 1048576, 1)}MB peak=${r(World.nativeMemoryPeak() / 1048576, 1)}MB');
		world.destroy();
		return res;
	}

	// ---------------------------------------------------------------- tests

	static function testBoxes() {
		Sys.println("1) 500 boxes on a ~100k-triangle static mesh");
		var single = boxBench(0, 500, 300, 12345, true);
		var pooled = boxBench(-1, 500, 300, 12345, true);
		for (res in [single, pooled]) {
			check(res.bodies == 501, 'body count ${res.bodies} == 501 (threads=${res.threads})');
			check(res.errors == 0, 'step reported no errors (${res.errors})');
			check(res.finite, "all transforms finite");
			check(res.minZ > -0.5, 'no box fell through the mesh (min z=${r(res.minZ, 3)})');
			check(res.hits == 10000, 'all 10000 rays hit the mesh (${res.hits})');
		}
	}

	static function testRaycast() {
		Sys.println("2) raycasts");
		var world = new World({threads: 0, numLayers: 3});
		var floor = world.createBody(Shape.box(10, 10, 0.5, 1000, 0), {motion: Static, z: -0.5});
		var crate = world.createBody(Shape.box(0.5, 0.5, 0.5), {x: 3, z: 0.5, layer: 2, activate: false});
		var hit = new RayHit();

		check(world.raycast(0, 0, 2, 0, 0, -4, hit), "ray down hits the floor");
		check(near(hit.fraction, 0.5) && near(hit.z, 0) && near(hit.nz, 1) && hit.bodyId == floor.id, 'floor hit: $hit');
		check(world.getBody(hit.bodyId) == floor, "getBody(hit.bodyId) returns the floor body");
		check(!world.raycast(0, 0, 2, 0, 0, 4, hit) && hit.bodyId == -1, "ray up misses");
		check(world.raycast(3, 0, 3, 0, 0, -4, hit) && hit.bodyId == crate.id && near(hit.z, 1, 2e-3), 'ray hits the crate top: $hit');
		check(world.raycast(3, 0, 3, 0, 0, -4, hit, Layers.mask(Layers.STATIC)) && hit.bodyId == floor.id, "layer mask skips the crate");
		check(world.raycast(3, 0, 3, 0, 0, -4, hit, Layers.ALL, crate) && hit.bodyId == floor.id, "ignored body is skipped");
		check(world.raycast(-2, 0, 0.5, 8, 0, 0, hit) && near(hit.x, 2.5, 2e-3) && near(hit.nx, -1), 'side hit on the crate: $hit');

		var t0 = Timer.stamp(), hits = 0;
		for (i in 0...10000)
			if (world.raycast(-5 + i * 0.001, 0, 5, 0, 0, -10, hit))
				hits++;
		Sys.println('  raycast throughput (simple scene): ${r(ms(t0) * 1000 / 10000, 3)}us/ray hits=$hits');
		world.destroy();
	}

	static function testCharacter() {
		Sys.println("3) CharacterVirtual: stairs, ramp, pushing");
		var world = new World({threads: 2});
		world.createBody(Shape.box(10, 10, 0.5, 1000, 0), {motion: Static, z: -0.5});
		// 6 steps of 17 cm, 30 cm deep, then a landing at 1.02 m and a 25 degree ramp
		for (i in 0...6) {
			var top = (i + 1) * 0.17;
			world.createBody(Shape.box(0.6, 0.15, top * 0.5, 1000, 0), {motion: Static, y: 1.0 + i * 0.30 + 0.15, z: top * 0.5});
		}
		world.createBody(Shape.box(0.6, 0.4, 0.51, 1000, 0), {motion: Static, y: 3.2, z: 0.51});
		var ang = 25.0 * Math.PI / 180, len = 3.0;
		var q = Quat.fromAxisAngle(1, 0, 0, ang);
		world.createBody(Shape.box(0.6, len * 0.5, 0.05, 1000, 0), {
			motion: Static,
			y: 4.0 + Math.cos(ang) * len * 0.5,
			z: 1.02 + Math.sin(ang) * len * 0.5 - 0.02,
			qx: q.x,
			qy: q.y,
			qz: q.z,
			qw: q.w
		});
		var crate = world.createBody(Shape.box(0.2, 0.2, 0.2, 250), {x: 2.0, z: 0.2, friction: 0.4});

		var ch = new Character(world, {z: 0.05});
		var dt = 1 / 60;
		var stairs = false, landing = false, rampTop = false;
		var t0 = Timer.stamp();
		for (f in 0...360) {
			ch.update(dt, 0, 1.6, 0);
			if (ch.y > 2.0 && ch.z > 0.8)
				stairs = true;
			if (ch.y > 2.9 && ch.z > 0.95)
				landing = true;
			if (ch.y > 5.5 && ch.z > 1.9)
				rampTop = true;
		}
		var charUs = ms(t0) * 1000 / 360;
		Sys.println('  character final=(${r(ch.x)}, ${r(ch.y)}, ${r(ch.z)}) state=${ch.groundState} supported=${ch.supported} avg update=${r(charUs, 2)}us');
		check(stairs && landing, "character climbed the stairs to the landing");
		check(rampTop, "character walked up the ramp");
		check(ch.groundState == OnGround && ch.supported, "character ends on the ground");
		check(near(ch.getGroundNormal().z, 1, 1e-2), "ground normal points up");

		// jump
		var z0 = ch.z;
		ch.update(dt, 0, 0, 0, 5.0);
		var peak = ch.z;
		for (f in 0...30) {
			ch.update(dt, 0, 0, 0);
			if (ch.z > peak)
				peak = ch.z;
		}
		check(peak > z0 + 0.5, 'character jumped (peak +${r(peak - z0)}m)');

		// pushing: a second character (no stair stepping) walks into the crate
		var pusher = new Character(world, {x: 2.0, y: -1.0, z: 0.05, stepUp: 0});
		for (f in 0...120) {
			pusher.update(dt, 0, 1.6, 0);
			world.step(dt);
		}
		var cp = crate.getPosition();
		Sys.println('  pusher=(${r(pusher.x)}, ${r(pusher.y)}, ${r(pusher.z)}) crate=(${r(cp.x)}, ${r(cp.y)}, ${r(cp.z)})');
		check(cp.y > 0.3, "character pushed the crate");

		ch.setPosition(-5, -5, 0.05);
		check(near(ch.x, -5) && near(ch.y, -5), "character teleport");
		ch.destroy();
		world.destroy();
		var threw = false;
		try
			pusher.update(dt, 0, 0, 0)
		catch (e:Dynamic)
			threw = true;
		check(threw, "using a character after World.destroy throws");
	}

	static function testShapesAndBodies() {
		Sys.println("4) shapes, bodies, layers");
		var world = new World({threads: 0, numLayers: 3});
		world.createBody(Shape.box(20, 20, 0.5, 1000, 0), {motion: Static, z: -0.5});

		var sphere = world.createBody(Shape.sphere(0.5), {x: -4, z: 2});
		var capsule = world.createBody(Shape.capsule(0.5, 0.25), {x: -2, z: 2});
		var hull = world.createBody(Shape.convexHullFromArray([0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 1, 1, 1]), {x: 0, z: 2});
		var offset = world.createBody(Shape.offset(Shape.sphere(0.3), 0, 0, 0.5), {x: 2, z: 2});
		var ghost = world.createBody(Shape.box(0.3, 0.3, 0.3), {x: 4, z: 2, layer: 2});
		var sensor = world.createBody(Shape.box(1, 1, 1), {motion: Static, x: 6, z: 1, sensor: true});
		world.setLayerCollision(Layers.STATIC, 2, false);
		check(!world.getLayerCollision(0, 2) && world.getLayerCollision(1, 2), "layer collision matrix");

		var kin = world.createBody(Shape.box(0.5, 0.5, 0.1), {motion: Kinematic, x: 8, z: 1});
		var dt = 1 / 60;
		var q = new Quat();
		for (f in 0...180) {
			kin.moveKinematic(8, f * dt, 1, q, dt);
			world.step(dt);
		}
		var p = new Vec3();
		check(near(sphere.getPosition(p).z, 0.5, 0.02), 'sphere rests on the floor (z=${r(p.z, 3)})');
		check(near(capsule.getPosition(p).z, 0.75, 0.02), 'Z-axis capsule stands upright on its cap (z=${r(p.z, 3)})');
		check(hull.getPosition(p).z > -0.05 && hull.getPosition(p).z < 1.0, 'convex hull rests on the floor (z=${r(p.z, 3)})');
		check(near(offset.getPosition(p).z, -0.2, 0.03), 'offset sphere rests on its offset shape (z=${r(p.z, 3)})');
		check(ghost.getPosition(p).z < -1, 'layer 2 body falls through the static floor (z=${r(p.z, 1)})');
		check(sensor.getPosition(p).z == 1, "sensor stays in place");
		check(near(kin.getPosition(p).y, 179 * dt, 0.05), 'kinematic body follows its target (y=${r(p.y, 3)})');

		sphere.setPosition(-4, 0, 3);
		sphere.setLinearVelocity(1, 2, 3);
		sphere.setAngularVelocity(0, 0, 1);
		var v = sphere.getLinearVelocity();
		var w = sphere.getAngularVelocity();
		check(near(v.x, 1) && near(v.y, 2) && near(v.z, 3) && near(w.z, 1), "velocity setters/getters");
		check(sphere.active, "body is active after setting a velocity");
		var rot = Quat.fromAxisAngle(0, 0, 1, Math.PI / 2);
		sphere.setRotation(rot);
		var rq = sphere.getRotation();
		check(near(rq.z, rot.z) && near(rq.w, rot.w), "rotation setter/getter");
		sphere.addImpulse(0, 0, 100);
		world.step(dt);
		check(sphere.getLinearVelocity(v).z > 3, "impulse changes velocity");

		var count = world.bodyCount;
		capsule.remove();
		check(world.bodyCount == count - 1 && !capsule.valid && sphere.valid, "body removal");
		check(near(world.getGravity().z, -9.81), "default gravity is -Z (Z up)");

		var threw = false;
		try
			world.createBody(Shape.mesh(new hl.Bytes(36), 3, new hl.Bytes(12), 1), {motion: Dynamic})
		catch (e:Dynamic)
			threw = true;
		check(threw, "dynamic mesh body is rejected with an exception");

		world.destroy();
		check(!world.alive, "world destroyed");
		threw = false;
		try
			world.step(dt)
		catch (e:Dynamic)
			threw = true;
		check(threw, "stepping a destroyed world throws");

		// Y-up world: characters follow the gravity direction
		var yup = new World({threads: 0, gravityX: 0, gravityY: -9.81, gravityZ: 0});
		yup.createBody(Shape.box(10, 0.5, 10, 1000, 0), {motion: Static, y: -0.5});
		var c = new Character(yup, {y: 1});
		for (f in 0...120)
			c.update(dt, 1, 0, 0);
		check(c.groundState == OnGround && near(c.y, 0, 0.05) && c.x > 1.5, 'Y-up character walks on the floor (${r(c.x)}, ${r(c.y)}, ${r(c.z)})');
		yup.destroy();
	}

	static function testContactsAndFeatures() {
		Sys.println("6) contacts, sensors, compound, motion type, inner body, matrices, handles");
		var dt = 1 / 60;
		var world = new World({threads: 2, numLayers: 3});
		var floor = world.createBody(Shape.box(20, 20, 0.5, 1000, 0), {motion: Static, z: -0.5});

		// disposed shapes throw instead of crashing
		var gone = Shape.box(0.5, 0.5, 0.5);
		gone.dispose();
		var threw = false;
		try
			world.createBody(gone)
		catch (e:Dynamic)
			threw = true;
		check(threw, "creating a body with a disposed shape throws");
		threw = false;
		try
			gone.volume
		catch (e:Dynamic)
			threw = true;
		check(threw, "reading a disposed shape throws");
		threw = false;
		try
			Shape.offset(gone, 0, 0, 1)
		catch (e:Dynamic)
			threw = true;
		check(threw, "offsetting a disposed shape throws");

		// contact events: a box dropped from 1.25 m hits the floor at ~4.95 m/s
		var crate = world.createBody(Shape.box(0.25, 0.25, 0.25, 1000, 0), {z: 1.5, reportContacts: true});
		var begins = [], ends = [];
		function collect(e:ContactEvent) {
			if (e.begin)
				begins.push({a: e.body1, b: e.body2, nz: e.nz, z: e.z, speed: e.speed});
			else
				ends.push({a: e.body1, b: e.body2});
		}
		for (f in 0...90) {
			world.step(dt);
			world.drainContacts(collect);
		}
		var hit = begins.length > 0 ? begins[0] : null;
		check(begins.length == 1 && hit.a == floor.id && hit.b == crate.id, 'one begin event floor-crate (${begins.length})');
		check(hit != null && near(hit.nz, 1, 1e-3) && near(hit.z, 0, 0.05), 'contact normal +z from floor to crate at the floor ($hit)');
		check(hit != null && hit.speed > 4.5 && hit.speed < 5.5, 'impact speed ~4.95 m/s (${hit == null ? -1 : r(hit.speed)})');
		crate.setPosition(5, 5, 3);
		for (f in 0...5) {
			world.step(dt);
			world.drainContacts(collect);
		}
		check(ends.length == 1 && ends[0].a == floor.id && ends[0].b == crate.id, 'end event after lifting the crate (${ends.length})');
		var quiet = world.createBody(Shape.box(0.25, 0.25, 0.25), {x: -5, z: 0.3});
		for (f in 0...30)
			world.step(dt);
		check(world.drainContacts(collect) == 0, "bodies without reportContacts produce no events");

		// sensor: a sphere falling through a static trigger volume
		var trigger = world.createBody(Shape.box(1, 1, 0.5), {motion: Static, x: 3, z: 3, sensor: true});
		var ball = world.createBody(Shape.sphere(0.2), {x: 3, z: 5});
		var inside = 0, left = 0;
		for (f in 0...120) {
			world.step(dt);
			world.drainContacts(e -> if (e.involves(trigger.id) && e.other(trigger.id) == ball.id) {
				if (e.begin) inside++ else left++;
			});
		}
		check(inside == 1 && left == 1, 'sensor reports enter and exit of a falling ball ($inside/$left)');

		// a fast ball crosses a thin sensor within one step of 3 collision steps: begin, then end
		var gate = world.createBody(Shape.box(0.1, 1, 1), {motion: Static, x: 8, y: 8, z: 3, sensor: true});
		var bullet = world.createBody(Shape.sphere(0.05), {x: 7.7, y: 8, z: 3, gravityFactor: 0, linearDamping: 0, allowSleeping: false});
		bullet.setLinearVelocity(18, 0, 0);
		var crossing = [];
		world.step(3 / 60, 3);
		world.drainContacts(e -> if (e.involves(gate.id)) crossing.push(e.begin ? "begin" : "end"));
		check(crossing.join(",") == "begin,end", 'begin and end in one step stay in time order ($crossing)');
		bullet.remove();

		// reporting enabled while already touching: old contacts are ignored, the pair begins with its next one
		var seamFloor = world.createBody(Shape.compound([
			{shape: Shape.box(1, 1, 0.5, 1000, 0), x: -1, z: -0.5},
			{shape: Shape.box(1, 1, 0.5, 1000, 0), x: 1, z: -0.5}
		]), {motion: Static, y: 12, z: 5, friction: 0});
		var slider = world.createBody(Shape.box(0.2, 0.2, 0.2), {x: -0.6, y: 12, z: 5.2, friction: 0, allowSleeping: false});
		for (f in 0...30)
			world.step(dt);
		world.drainContacts(e -> {});
		slider.setReportContacts(true);
		var sliding = [];
		for (f in 0...90) {
			slider.setLinearVelocity(1, 0, slider.getLinearVelocity().z);
			world.step(dt);
			world.drainContacts(e -> if (e.involves(slider.id) && e.other(slider.id) == seamFloor.id) sliding.push(e.begin ? "begin" : "end"));
		}
		check(sliding.join(",") == "begin" && slider.getPosition().x > 0.3, 'enabling reports while touching gives no false end ($sliding)');
		slider.remove();
		seamFloor.remove();

		// character inner body: seen by sensors and raycasts
		var player = new Character(world, {x: -3, y: -6, z: 0.05, innerBodyLayer: 2});
		var door = world.createBody(Shape.box(1, 0.2, 1), {motion: Static, x: -3, y: -4, z: 1, sensor: true});
		var entered = false;
		for (f in 0...90) {
			player.update(dt, 0, 1.5, 0);
			world.step(dt);
			world.drainContacts(e -> if (e.begin && e.involves(door.id) && e.other(door.id) == player.body.id) entered = true);
		}
		check(player.body != null && player.body.characterOwned && player.body.valid, "character has an inner body");
		check(entered, "a static sensor detects the character's inner body");
		var ray = new RayHit();
		check(world.raycast(player.x, player.y, 3, 0, 0, -4, ray) && ray.bodyId == player.body.id, "raycast hits the inner body");
		check(world.raycast(player.x, player.y, 3, 0, 0, -4, ray, Layers.ALL, player.body) && ray.bodyId == floor.id, "raycast can ignore the inner body");
		threw = false;
		try
			player.body.remove()
		catch (e:Dynamic)
			threw = true;
		check(threw, "removing an inner body directly throws");
		var bodiesWithPlayer = world.bodyCount;
		player.destroy();
		check(world.bodyCount == bodiesWithPlayer - 1 && player.body == null, "destroying the character removes its inner body");
		var full = new World({threads: 0, maxBodies: 16}); // the smallest world
		var pebble = Shape.sphere(0.1);
		for (i in 0...16)
			full.createBody(pebble, {x: i});
		threw = false;
		try
			new Character(full, {innerBodyLayer: 1})
		catch (e:Dynamic)
			threw = true;
		check(threw, "a character whose inner body does not fit throws");
		full.destroy();

		// temporary memory too small for a step: Jolt's allocations fall back to the heap instead of aborting
		var tight = new World({threads: 2, tempAllocatorBytes: 64 * 1024});
		tight.createBody(Shape.box(5, 5, 0.5, 1000, 0), {motion: Static, z: -0.5});
		var smallBox = Shape.box(0.2, 0.2, 0.2);
		var top:Body = null;
		for (i in 0...100)
			top = tight.createBody(smallBox, {x: (i % 5) * 0.5, y: Std.int(i / 5) % 5 * 0.5, z: 0.3 + Std.int(i / 25) * 0.5});
		for (f in 0...60)
			tight.step(dt);
		check(top.getPosition().z < 1.7, 'a world with too little temporary memory keeps stepping (top crate z=${r(top.getPosition().z)})');
		tight.destroy();

		// compound shape
		var chairShape = Shape.compound([
			{shape: Shape.box(0.25, 0.25, 0.03, 500, 0.01), z: 0.45},
			{shape: Shape.box(0.25, 0.03, 0.3, 500, 0.01), y: -0.22, z: 0.78},
			{shape: Shape.box(0.03, 0.03, 0.21, 500, 0.01), x: 0.2, y: 0.2, z: 0.21},
			{shape: Shape.box(0.03, 0.03, 0.21, 500, 0.01), x: -0.2, y: 0.2, z: 0.21},
			{shape: Shape.box(0.03, 0.03, 0.21, 500, 0.01), x: 0.2, y: -0.2, z: 0.21},
			{shape: Shape.box(0.03, 0.03, 0.21, 500, 0.01), x: -0.2, y: -0.2, z: 0.21}
		]);
		var bmin = new Vec3(), bmax = new Vec3();
		chairShape.getBounds(bmin, bmax);
		var com = chairShape.getCenterOfMass();
		check(near(bmin.z + com.z, 0, 1e-3) && near(bmax.z + com.z, 1.08, 1e-3) && near(bmax.y + com.y, 0.25, 1e-3),
			'compound bounds in body space (min z ${r(bmin.z + com.z, 3)}, max z ${r(bmax.z + com.z, 3)})');
		var chair = world.createBody(chairShape, {x: 6, y: -6, z: 0.2});
		for (f in 0...120)
			world.step(dt);
		var cp = chair.getPosition();
		var cq = chair.getRotation();
		check(near(cp.z, 0, 0.02) && near(Math.abs(cq.w), 1, 1e-3), 'compound chair stands on its legs (z=${r(cp.z, 3)})');

		// mass override, gravity factor, damping
		var heavy = world.createBody(Shape.sphere(0.2), {x: -8, y: 8, z: 3, mass: 10, gravityFactor: 0, linearDamping: 0});
		heavy.addImpulse(0, 0, 10);
		world.step(dt);
		check(near(heavy.getLinearVelocity().z, 1, 1e-3), "10 kg body gains 1 m/s from a 10 Ns impulse without gravity");
		var damped = world.createBody(Shape.sphere(0.2), {x: -6, y: 8, z: 3, gravityFactor: 0, linearDamping: 5});
		damped.setLinearVelocity(1, 0, 0);
		for (f in 0...60)
			world.step(dt);
		check(damped.getLinearVelocity().x < 0.02, 'linear damping slows the body (v=${r(damped.getLinearVelocity().x, 4)})');

		// motion type switching (carrying a prop)
		var prop = world.createBody(Shape.box(0.1, 0.1, 0.1), {x: 8, y: 8, z: 2});
		prop.setMotionType(Kinematic);
		for (f in 0...30)
			world.step(dt);
		check(prop.motionType == Kinematic && near(prop.getPosition().z, 2, 1e-4), "kinematic prop ignores gravity");
		prop.setMotionType(Dynamic);
		for (f in 0...30)
			world.step(dt);
		check(prop.motionType == Dynamic && prop.getPosition().z < 1.5, "dynamic again: the prop falls");
		threw = false;
		try
			floor.setMotionType(Dynamic)
		catch (e:Dynamic)
			threw = true;
		check(threw, "a static body cannot become dynamic");

		// matrices: 90 degrees around Z at (1, 2, 3)
		var q = Quat.fromAxisAngle(0, 0, 1, Math.PI / 2);
		var turned = world.createBody(Shape.box(0.1, 0.1, 0.1), {motion: Kinematic, x: 1, y: 2, z: 3, qx: q.x, qy: q.y, qz: q.z, qw: q.w});
		var ids = new hl.Bytes(4);
		ids.setI32(0, turned.id);
		var m = new hl.Bytes(48);
		world.readMatrices(ids, 1, m);
		var expect = [0., -1, 0, 1, 1, 0, 0, 2, 0, 0, 1, 3];
		var ok = true;
		for (i in 0...12)
			if (!near(m.getF32(i * 4), expect[i], 1e-5))
				ok = false;
		check(ok, "readMatrices writes [R | t] rows");

		// bodies of another world
		var other = new World({threads: 0});
		threw = false;
		try
			other.removeBody(quiet)
		catch (e:Dynamic)
			threw = true;
		check(threw && quiet.valid, "removing a body through another world throws");
		other.destroy();
		world.destroy();
	}

	static function testGcDuringStep() {
		Sys.println("7) GC on another thread during step, finalized characters");
		var world = new World({maxBodies: 2048, threads: -1});
		world.createBody(Shape.box(20, 20, 0.5, 1000, 0), {motion: Static, z: -0.5});
		var shape = Shape.box(0.25, 0.25, 0.25);
		for (i in 0...400)
			world.createBody(shape, {x: (i % 20) * 0.6 - 6, y: Std.int(i / 20) * 0.6 - 6, z: 0.3 + (i % 3) * 0.6});
		var running = true, collections = 0;
		var lock = new sys.thread.Lock();
		sys.thread.Thread.create(() -> {
			while (running) {
				var junk = [for (i in 0...2000) [i, i + 1]];
				if (junk.length == 2000)
					collections++;
				hl.Gc.major();
			}
			lock.release();
		});
		var t0 = Timer.stamp();
		for (f in 0...120) {
			// characters with inner bodies dropped without destroy(): their finalizers run on the other
			// thread, possibly while the world steps
			new Character(world, {x: f * 0.01, z: 2, innerBodyLayer: 1});
			world.step(1 / 60);
		}
		running = false;
		lock.wait();
		var bodiesBefore = world.bodyCount;
		hl.Gc.major();
		world.step(1 / 60);
		Sys.println('  120 steps with ${collections} GC cycles on another thread in ${r(ms(t0), 1)}ms, bodies ${bodiesBefore} -> ${world.bodyCount}');
		check(collections > 0, "the other thread collected while the world stepped");
		check(world.bodyCount < 401 + 120, "finalized characters released their inner bodies");
		world.destroy();
	}

	static function testDeterminism() {
		Sys.println("5) determinism");
		var a = boxBench(0, 200, 120, 42, false).checksum;
		var b = boxBench(0, 200, 120, 42, false).checksum;
		var c = boxBench(3, 200, 120, 42, false).checksum;
		Sys.println('  checksums: threads0=$a threads0=$b threads3=$c');
		check(a == b, "two single-threaded runs give identical results");
		check(a == c, "single-threaded and 3-worker runs give identical results");
	}

	static function main() {
		Sys.println('hljolt test (HashLink ${Sys.systemName()})');
		var t0 = Timer.stamp();
		testBoxes();
		testRaycast();
		testCharacter();
		testShapesAndBodies();
		testDeterminism();
		testContactsAndFeatures();
		testGcDuringStep();
		Sys.println('${checks - failures}/$checks checks passed in ${r(ms(t0) / 1000, 1)}s');
		if (failures > 0) {
			Sys.println('FAILED: $failures check(s)');
			Sys.exit(1);
		}
		Sys.println("ALL TESTS PASSED");
	}
}
