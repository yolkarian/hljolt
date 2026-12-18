import haxe.Timer;
import jolt.*;
import jolt.gpu.*;

/**
	GPU hair test (needs jolt.hdll built with -DHLJOLT_GPU=ON and a Vulkan GPU). Uses a standalone
	Vulkan device, so it needs no window. Exits with code 1 when a check fails.

	A curtain of strands hangs from a rod; a kinematic ball (a convex hull: hair only collides with hulls)
	crosses it at 1.2 m/s. Checks that the roots stay pinned, the strands hang down to their full length,
	the ball pushes them aside without letting them through, moving the hair moves the roots, and
	destroy/dispose work.
**/
class ReleaseProbe implements GpuBuffer.GpuBufferUser {
	public var released = 0;

	public function new() {}

	public function onGpuBufferReleased():Void {
		released++;
	}
}

class GpuTest {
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

	static function r(v:Float, digits = 3):Float {
		var p = Math.pow(10, digits);
		return Math.round(v * p) / p;
	}

	public static inline var STRANDS = 32;
	public static inline var VERTS = 20;
	public static inline var LENGTH = 1.2;
	public static inline var SPACING = 0.03;

	/** Strands along X hanging from z = 0 down to -LENGTH (hair space). **/
	public static function curtain():{vertices:hl.Bytes, counts:Array<Int>} {
		var v = new hl.Bytes(STRANDS * VERTS * 12);
		var counts = [];
		for (s in 0...STRANDS) {
			counts.push(VERTS);
			for (k in 0...VERTS) {
				var o = (s * VERTS + k) * 12;
				v.setF32(o, (s - (STRANDS - 1) / 2) * SPACING);
				v.setF32(o + 4, 0);
				v.setF32(o + 8, -LENGTH * k / (VERTS - 1));
			}
		}
		return {vertices: v, counts: counts};
	}

	static function main() {
		Sys.println('hljolt GPU test (HashLink ${Sys.systemName()})');
		if (!GpuContext.supported) {
			Sys.println("FAILED: jolt.hdll was built without GPU support");
			Sys.exit(1);
		}
		var t0 = Timer.stamp();
		var gpu = GpuContext.createStandalone();
		Sys.println('  standalone Vulkan context in ${r((Timer.stamp() - t0) * 1000, 1)}ms');

		var world = new World({threads: 2});
		world.createBody(Shape.box(5, 5, 0.5, 1000, 0), {motion: Static, z: -0.5});
		var ballR = 0.15;
		// hair only collides with convex hulls
		var ball = world.createBody(Shape.convexSphere(ballR), {motion: Kinematic, x: 0, y: -0.6, z: 1.3});

		var c = curtain();
		var rodZ = 2.0;
		t0 = Timer.stamp();
		// 1440 iterations/s instead of 360: the ball crosses at 1.2 m/s, faster than the default sub-steps resolve
		var hair = new Hair(gpu, world, c.vertices, c.counts, {z: rodZ, radius: 0.004, iterationsPerSecond: 1440});
		Sys.println('  hair with ${hair.vertexCount} vertices in ${r((Timer.stamp() - t0) * 1000, 1)}ms');
		check(hair.vertexCount == STRANDS * VERTS && hair.renderPositions.count == STRANDS * VERTS && hair.renderPositions.stride == 12,
			"render buffer covers every vertex");

		var out = new hl.Bytes(hair.vertexCount * 12);
		inline function px(i:Int):Float return out.getF32(i * 12);
		inline function py(i:Int):Float return out.getF32(i * 12 + 4);
		inline function pz(i:Int):Float return out.getF32(i * 12 + 8);

		// settle: the ball waits beside the curtain
		var dt = 1 / 60;
		var gpuMs = 0.0;
		for (f in 0...90) {
			world.step(dt);
			hair.update(dt);
			var tg = Timer.stamp();
			gpu.execute();
			gpu.wait();
			gpuMs += (Timer.stamp() - tg) * 1000;
		}
		Sys.println('  update+execute+wait: ${r(gpuMs / 90, 3)}ms per frame');
		hair.readRenderPositions(out);
		var finite = true, rootErr = 0.0, minTipDrop = 1e9;
		for (i in 0...hair.vertexCount)
			if (!Math.isFinite(px(i)) || !Math.isFinite(py(i)) || !Math.isFinite(pz(i)))
				finite = false;
		for (s in 0...STRANDS) {
			var root = s * VERTS, tip = root + VERTS - 1;
			var rx = (s - (STRANDS - 1) / 2) * SPACING;
			rootErr = Math.max(rootErr, Math.abs(px(root) - rx) + Math.abs(py(root)) + Math.abs(pz(root)));
			minTipDrop = Math.min(minTipDrop, pz(root) - pz(tip));
		}
		check(finite, "all simulated positions are finite");
		check(rootErr < 1e-3, 'roots stay pinned (error ${r(rootErr, 5)})');
		check(minTipDrop > LENGTH * 0.95 && minTipDrop < LENGTH * 1.05, 'strands hang down to their length (drop ${r(minTipDrop)})');

		// swing the ball through the curtain along +Y at z = 1.3 (0.7 m below the rod)
		var maxPush = 0.0, minDist = 1e9;
		var q = new Quat();
		for (f in 0...60) {
			var by = -0.6 + 1.2 * f / 59;
			ball.moveKinematic(0, by, 1.3, q, dt);
			world.step(dt);
			hair.update(dt);
			gpu.execute();
			hair.readRenderPositions(out);
			var bp = ball.getPosition();
			for (i in 0...hair.vertexCount) {
				maxPush = Math.max(maxPush, Math.abs(py(i)));
				var dx = px(i) - bp.x, dy = py(i) - bp.y, dz = pz(i) + rodZ - bp.z;
				minDist = Math.min(minDist, Math.sqrt(dx * dx + dy * dy + dz * dz));
			}
		}
		Sys.println('  ball pass: max strand displacement ${r(maxPush)}m, closest vertex to the ball center ${r(minDist)}m (radius $ballR)');
		check(maxPush > 0.2, "the ball pushes the strands aside");
		check(minDist > ballR * 0.8, "strand vertices stay outside the ball");

		// moving the hair moves the roots
		hair.setTransform(0.5, 0, rodZ);
		for (f in 0...30) {
			world.step(dt);
			hair.update(dt);
			gpu.execute();
		}
		hair.readRenderPositions(out);
		var root0 = pz(0), rootX = px(0);
		check(Math.abs(rootX + (STRANDS - 1) / 2 * SPACING) < 1e-3 && Math.abs(root0) < 1e-3, "roots stay pinned in hair space after setTransform");
		check(hair.x == 0.5, "hair transform updated");

		// two steps recorded before one execute equal two executed steps
		var twice = new Hair(gpu, world, c.vertices, c.counts, {x: 3, z: rodZ, radius: 0.004});
		var once = new Hair(gpu, world, c.vertices, c.counts, {x: 3, z: rodZ, radius: 0.004});
		twice.setTransform(3.3, 0, rodZ);
		once.setTransform(3.3, 0, rodZ);
		once.update(dt);
		gpu.execute();
		once.update(dt);
		gpu.execute();
		twice.update(dt);
		twice.update(dt);
		gpu.execute();
		var a = new hl.Bytes(hair.vertexCount * 12), b = new hl.Bytes(hair.vertexCount * 12);
		once.readRenderPositions(a);
		twice.readRenderPositions(b);
		var diff = 0.0;
		for (i in 0...hair.vertexCount * 3)
			diff = Math.max(diff, Math.abs(a.getF32(i * 4) - b.getF32(i * 4)));
		check(diff < 1e-5, 'updating twice before execute equals update+execute twice (max diff ${r(diff, 6)})');

		// destroy releases the render buffer at once and tells its users
		var probe = new ReleaseProbe();
		hair.renderPositions.addUser(probe);
		hair.destroy();
		hair.destroy();
		check(!hair.alive && !hair.renderPositions.alive && hair.renderPositions.handle == null && probe.released == 1,
			"destroy releases the render buffer and tells its users once");
		var threw = false;
		try
			hair.update(dt)
		catch (e:Dynamic)
			threw = true;
		check(threw, "updating a destroyed hair throws");
		threw = false;
		try
			hair.renderPositions.addUser(new ReleaseProbe())
		catch (e:Dynamic)
			threw = true;
		check(threw, "a released buffer refuses new users");
		once.update(dt); // frees the destroyed hair's GPU objects
		gpu.execute();
		gpu.wait();

		var probe2 = new ReleaseProbe();
		twice.renderPositions.addUser(probe2);
		gpu.dispose();
		check(!once.alive && !twice.alive && !twice.renderPositions.alive && probe2.released == 1, "dispose releases every hair of the context");
		threw = false;
		try
			gpu.execute()
		catch (e:Dynamic)
			threw = true;
		check(threw, "using a disposed context throws");
		twice.destroy(); // no-op after dispose
		world.destroy();

		Sys.println('${checks - failures}/$checks checks passed');
		if (failures > 0) {
			Sys.println('FAILED: $failures check(s)');
			Sys.exit(1);
		}
		Sys.println("ALL GPU TESTS PASSED");
	}
}
