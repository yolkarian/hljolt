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
		Sys.println('${checks - failures}/$checks checks passed in ${r(ms(t0) / 1000, 1)}s');
		if (failures > 0) {
			Sys.println('FAILED: $failures check(s)');
			Sys.exit(1);
		}
		Sys.println("ALL TESTS PASSED");
	}
}
