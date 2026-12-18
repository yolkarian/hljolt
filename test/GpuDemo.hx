import jolt.*;
import jolt.gpu.*;
import jolt.heaps.*;

/**
	Heaps (Vulkan) + Jolt GPU interop demo and test: a string curtain simulated by Jolt's GPU hair on
	Heaps' own device, drawn by Heaps straight from Jolt's buffer, with a kinematic ball swinging through
	it and dynamic boxes falling on the floor (synced with BodySync).

	  hl bin/demo.hl [--shot file.png] [--frames N] [--check]

	--check compares, after 60 frames, the render positions Heaps reads from its wrapped h3d.Buffer with
	the ones Jolt reads back itself (identical bytes = Heaps draws Jolt's memory) and exits with 1 on a
	mismatch. --shot saves the back buffer after N frames (default 120) and quits.
**/
class GpuDemo extends hxd.App {
	var world:World;
	var gpu:GpuContext;
	var hair:Hair;
	var strands:HairStrands;
	var sync:BodySync;
	var ball:Body;
	var time = 0.;
	var frame = 0;
	var shotPath:String;
	var shotFrames = 120;
	var checkMode = false;

	static function main() {
		h3d.impl.VulkanDriver.DEVICE_NAME = Sys.getEnv("HLJOLT_DEVICE");
		new GpuDemo();
	}

	override function init() {
		var args = Sys.args();
		for (i in 0...args.length)
			switch (args[i]) {
				case "--shot":
					shotPath = args[i + 1];
				case "--frames":
					shotFrames = Std.parseInt(args[i + 1]);
				case "--check":
					checkMode = true;
				default:
			}
		Sys.println('driver: ${engine.driver.getDriverName(true)}');

		world = new World({threads: 2});
		sync = new BodySync(world);
		var floor = world.createBody(Shape.box(4, 4, 0.5, 1000, 0), {motion: Static, z: -0.5});
		var floorMesh = new h3d.scene.Mesh(cube(8, 8, 1), s3d);
		floorMesh.material.color.setColor(0x6b7a8f);
		sync.add(floor, floorMesh);

		gpu = GpuInterop.createContext();
		var c = GpuTest.curtain();
		hair = new Hair(gpu, world, c.vertices, c.counts, {z: 2.0, radius: 0.004, iterationsPerSecond: 1440});
		var b = new h3d.col.Bounds();
		b.addPos(-1.5, -1.5, -1.5);
		b.addPos(1.5, 1.5, 0.1);
		strands = new HairStrands(hair, 0.004, b, s3d);
		strands.material.color.setColor(0xe0b060);

		var rod = new h3d.scene.Mesh(cube(1.2, 0.04, 0.04), s3d);
		rod.setPosition(0, 0, 2.0);
		rod.material.color.setColor(0x704020);

		ball = world.createBody(Shape.convexSphere(0.15), {motion: Kinematic, y: -0.6, z: 1.3}); // hair collides with hulls only
		var sphere = new h3d.prim.Sphere(1, 24, 16);
		sphere.addNormals();
		var ballRoot = new h3d.scene.Object(s3d); // synced, the mesh below carries the scale
		var ballMesh = new h3d.scene.Mesh(sphere, ballRoot);
		ballMesh.scale(0.15);
		ballMesh.material.color.setColor(0xc03030);
		sync.add(ball, ballRoot);

		var box = Shape.box(0.1, 0.1, 0.1);
		for (i in 0...12) {
			var body = world.createBody(box, {x: 0.8 + (i % 3) * 0.25, y: 0.6 + Std.int(i / 3) % 2 * 0.25, z: 0.3 + i * 0.25});
			var m = new h3d.scene.Mesh(cube(0.2, 0.2, 0.2), s3d);
			m.material.color.setColor(0x40a060);
			sync.add(body, m);
		}

		new h3d.scene.fwd.DirLight(new h3d.Vector(-0.4, 0.6, -1), s3d);
		(cast s3d.lightSystem : h3d.scene.fwd.LightSystem).ambientLight.set(0.45, 0.45, 0.5);
		s3d.camera.pos.set(2.8, -3.2, 2.4);
		s3d.camera.target.set(0.3, 0, 1.1);
		engine.backgroundColor = 0x202830;
	}

	static function cube(sx:Float, sy:Float, sz:Float):h3d.prim.Cube {
		var c = new h3d.prim.Cube(sx, sy, sz, true);
		c.addNormals();
		return c;
	}

	override function update(_) {
		var dt = 1 / 60; // fixed step: deterministic shots
		time += dt;
		ball.moveKinematic(0, -0.6 * Math.cos(time * 1.6), 1.3, new Quat(), dt);
		world.step(dt);
		hair.update(dt);
		gpu.execute(); // no CPU wait: Heaps renders this frame after it on the same queue
		strands.onSimulated();
		sync.sync();
	}

	override function render(e:h3d.Engine) {
		super.render(e);
		frame++;
		if (checkMode && frame == 60)
			checkZeroCopy();
		if (shotPath != null && frame == shotFrames) {
			var bb:h3d.mat.Texture = @:privateAccess (cast e.driver : h3d.impl.VulkanDriver).backBuffer;
			var pix = hxd.Pixels.alloc(e.width, e.height, bb.format);
			e.driver.captureRenderBuffer(pix);
			pix.convert(RGBA);
			for (i in 0...pix.width * pix.height)
				pix.bytes.set(i * 4 + 3, 255); // the back buffer alpha is not meaningful
			sys.io.File.saveBytes(shotPath, pix.toPNG());
			Sys.println('saved $shotPath ${pix.width}x${pix.height} frame=$frame');
			finish();
		}
	}

	function checkZeroCopy() {
		var n = hair.vertexCount;
		var heapsView = haxe.io.Bytes.alloc(n * 12);
		strands.positions.readBytes(heapsView, 0, n * 3); // Heaps copies from the h3d.Buffer it draws with
		var joltView = new hl.Bytes(n * 12);
		hair.readRenderPositions(joltView); // Jolt's own readback
		var same = true, moving = false;
		for (i in 0...n * 3) {
			var a = heapsView.getFloat(i * 4), b = joltView.getF32(i * 4);
			if (a != b || !Math.isFinite(a))
				same = false;
		}
		// tips must hang below the rod, not sit at the modeled pose's origin
		for (s in 0...GpuTest.STRANDS)
			if (heapsView.getFloat(((s * GpuTest.VERTS) + GpuTest.VERTS - 1) * 12 + 8) < -1.0)
				moving = true;
		Sys.println('zero-copy check: ${same ? "ok" : "FAIL"} (Heaps buffer bytes == Jolt GPU buffer bytes, $n vertices), strands hanging: ${moving ? "ok" : "FAIL"}');
		if (!same || !moving) {
			finish();
			Sys.exit(1);
		}
		if (shotPath == null)
			checkLifetime();
	}

	// ends the run: the hair is destroyed
	function checkLifetime() {
		// removing and re-adding the strands keeps the wrapper usable
		strands.remove();
		s3d.addChild(strands);
		strands.onSimulated();
		var readded = !strands.positions.isDisposed();
		// destroying the hair during rendering releases the wrapper; the memory is freed by the next update
		var view = strands.positions;
		hair.destroy();
		var threw = false;
		try
			jolt.heaps.GpuInterop.markWritten(view)
		catch (e:Dynamic)
			threw = true;
		var released = view.isDisposed() && view.source == null && !hair.renderPositions.alive && threw;
		Sys.println('lifetime check: re-added strands ${readded ? "ok" : "FAIL"}, destroy releases the wrapper ${released ? "ok" : "FAIL"}');
		if (!readded || !released) {
			finish();
			Sys.exit(1);
		}
		finish();
	}

	function finish() {
		strands.remove();
		hair.destroy(); // no-op when already destroyed
		gpu.dispose(); // called from render(): only fine because the process exits before Heaps submits the frame
		world.destroy();
		hxd.System.exit();
	}
}
