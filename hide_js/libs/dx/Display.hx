package dx;

import dx.Dx12;

private class Target {
	// one written by the GPU, one read by WebGPU, one for the next frame
	public static inline var COUNT = 3;

	public var width : Int;
	public var height : Int;
	public var textures : Array<GpuResource> = [];
	public var imports : Array<Dynamic> = [];
	// written by the GPU, or read by WebGPU work not completed yet : not overwritten
	public var busy = [for( _ in 0...COUNT ) false];
	// written this frame, -1 when the frame is skipped
	public var current = -1;
	public var displayed = false;
	public var released = false;
	// Display.generation at creation : recreated with the device
	public var gen : Int;
	// same with the device of the driver
	public var driverGen = h3d.impl.DX12Driver.generation;
	public function new( width, height, gen ) {
		this.width = width;
		this.height = height;
		this.gen = gen;
	}
}

private typedef Frame = { canvas : js.html.CanvasElement, target : Target, index : Int };

/**
	Displays the scenes in the page : each scene renders into its own texture (see hide.comp.Scene),
	copied into one of the textures of its canvas shared with Chromium, imported once with
	Electron's sharedTexture module and drawn with WebGPU into the canvas once the GPU has written it.
	The scenes rendered in the same task are presented together, by a microtask : after the main loop
	or the resize of a canvas, before the paint.
**/
class Display {

	static var device : Dynamic;
	static var pipeline : Dynamic;
	static var sampler : Dynamic;
	static var format : String;
	// incremented when the device is lost : the targets and contexts of the previous one are recreated
	static var generation = 0;
	// presents the GPU can be late of, without blocking the page in the driver
	static inline var MAX_PENDING = 2;
	static var pending = 0;
	static var presentQueued = false;
	// copied since the last present
	static var frames : Array<Frame> = [];
	static var releases : Array<Void -> Void> = [];

	public static function init( tries = 5 ) {
		h3d.impl.DX12Driver.BUFFER_COUNT = MAX_PENDING + 1;
		if( device != null ) return;
		var gpu : Dynamic = js.Syntax.code("navigator.gpu");
		if( gpu == null ) {
			js.Browser.console.error("DX12 display : no WebGPU in this page, nothing is shown");
			return;
		}
		// the GPU of the addon (Dx12.create) : the shared textures do not cross adapters
		gpu.requestAdapter({ powerPreference : "high-performance" }).then(function( adapter : Dynamic ) {
			// none while the GPU process (re)starts, after a reload of the page : asked again
			if( adapter == null ) {
				if( tries > 1 ) js.Browser.window.setTimeout(() -> init(tries - 1), 200);
				else js.Browser.console.error("DX12 display : no WebGPU adapter, nothing is shown");
				return null;
			}
			return adapter.requestDevice();
		}).then(function( dev : Dynamic ) {
			if( dev == null ) return;
			device = dev;
			// lost with the GPU process (TDR, driver crash) : a new device once it has restarted
			dev.lost.then(function( info : Dynamic ) {
				if( device != dev || info.reason == "destroyed" ) return;
				js.Browser.console.warn("DX12 display : WebGPU device lost (" + info.message + "), recreating it");
				device = null;
				generation++;
				init(20);
			});
			format = gpu.getPreferredCanvasFormat();
			var module = device.createShaderModule({ code : "
				struct V { @builtin(position) pos : vec4f, @location(0) uv : vec2f };
				@vertex fn vs( @builtin(vertex_index) i : u32 ) -> V {
					let p = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
					return V(vec4f(p * 2.0 - 1.0, 0.0, 1.0), vec2f(p.x, 1.0 - p.y));
				}
				@group(0) @binding(0) var s : sampler;
				@group(0) @binding(1) var t : texture_external;
				@fragment fn fs( v : V ) -> @location(0) vec4f { return textureSampleBaseClampToEdge(t, s, v.uv); }
			" });
			pipeline = device.createRenderPipeline({
				layout : "auto",
				vertex : { module : module, entryPoint : "vs" },
				fragment : { module : module, entryPoint : "fs", targets : [{ format : format }] },
			});
			sampler = device.createSampler({ magFilter : "nearest", minFilter : "nearest" });
		});
	}

	static function isValid( target : Target, tex : h3d.mat.Texture ) {
		return target != null && target.gen == generation && target.driverGen == h3d.impl.DX12Driver.generation
			&& target.width == tex.width && target.height == tex.height;
	}

	/** false while the GPU is late : rendering another frame would block the page in the driver **/
	public static function canRender( canvas : js.html.CanvasElement, tex : h3d.mat.Texture ) {
		if( device == null )
			return pending < MAX_PENDING;
		var target : Target = (cast canvas).__dxTarget;
		// a new size is rendered at once, the canvas would flicker during a resize
		return !isValid(target, tex) || (pending < MAX_PENDING && target.busy.contains(false));
	}

	/** displays `tex` in the canvas with the next present : copied into a shared texture, (re)created when its size changes **/
	public static function display( canvas : js.html.CanvasElement, tex : h3d.mat.Texture ) {
		if( !presentQueued ) {
			presentQueued = true;
			js.Browser.window.queueMicrotask(present);
		}
		// the next scene of the task starts as after a present : a capture would restore the target of this one with another depth
		h3d.impl.DX12Driver.inst.setRenderTarget(null);

		// nothing is shown without WebGPU : not imported in a GPU process being restarted
		if( device == null ) return;
		var target : Target = (cast canvas).__dxTarget;
		if( !isValid(target, tex) ) {
			release(canvas);
			target = new Target(tex.width, tex.height, generation);
			(cast canvas).__dxTarget = target;
			var sharedTexture : Dynamic = js.Syntax.code("require('electron').sharedTexture");
			try {
				for( i in 0...Target.COUNT ) {
					var res : GpuResource = js.Syntax.code("__dx12.js_shared_texture_create({0}, {1})", tex.width, tex.height);
					target.textures.push(res);
					var handle : Float = js.Syntax.code("__dx12.js_shared_texture_handle({0})", res);
					var buf = new js.lib.DataView(new js.lib.ArrayBuffer(8));
					hlemu.Struct.setNum64(buf, 0, handle);
					var nodeBuf = js.Syntax.code("Buffer.from({0})", buf.buffer);
					target.imports.push(sharedTexture.subtle.importSharedTexture({
						pixelFormat : "rgba",
						codedSize : { width : tex.width, height : tex.height },
						handle : { ntHandle : nodeBuf },
					}));
				}
			} catch( e : Dynamic ) {
				release(canvas);
				js.Lib.rethrow();
			}
		}
		// a texture WebGPU has finished reading, the frame is not displayed when there is none
		var prev = target.current;
		target.current = -1;
		for( k in 1...target.textures.length + 1 ) {
			var i = (prev + k) % target.textures.length;
			if( !target.busy[i] ) {
				target.current = i;
				break;
			}
		}
		if( target.current < 0 ) return;
		var driver = h3d.impl.DX12Driver.inst;
		@:privateAccess {
			// the copy runs with the frame : tex must not be released before
			driver.markUsed(tex);
			driver.transition(tex.t, COPY_SOURCE);
			driver.flushTransitions();
			var dst = driver.tmp.dstTextureLocation;
			var src = driver.tmp.srcTextureLocation;
			dst.res = target.textures[target.current];
			dst.type = SUBRESOURCE_INDEX;
			dst.subResourceIndex = 0;
			src.res = tex.t.res;
			src.type = SUBRESOURCE_INDEX;
			src.subResourceIndex = 0;
			driver.frame.commandList.copyTextureRegion(dst, 0, 0, 0, src, null);
		}
		frames = frames.filter(f -> f.canvas != canvas);
		frames.push({ canvas : canvas, target : target, index : target.current });
	}

	static function getContext( canvas : js.html.CanvasElement ) : Dynamic {
		var context : Dynamic = (cast canvas).__dxContext;
		if( context == null || (cast canvas).__dxContextGen != generation ) {
			context = canvas.getContext("webgpu");
			context.configure({ device : device, format : format, alphaMode : "opaque" });
			(cast canvas).__dxContext = context;
			(cast canvas).__dxContextGen = generation;
		}
		return context;
	}

	static function present() {
		var frames = frames, releases = releases;
		Display.frames = [];
		Display.releases = [];
		presentQueued = false;
		h3d.impl.DX12Driver.inst.present();

		for( f in frames )
			f.target.busy[f.index] = true;
		var firstFrames = frames.filter(f -> !f.target.displayed);
		var nextFrames = frames.filter(f -> f.target.displayed);
		pending++;
		onPresentDone(function() {
			pending--;
			for( f in nextFrames ) draw(f);
			for( r in releases ) r();
		});

		// first frames at their size : displayed before the paint
		if( firstFrames.length == 0 ) return;
		js.Syntax.code("__dx12.js_present_wait({0})", getQueue());
		for( f in firstFrames ) {
			f.target.displayed = true;
			draw(f);
		}
	}

	static function getQueue() {
		return @:privateAccess h3d.impl.DX12Driver.inst.directQueue;
	}

	static function onPresentDone( callback : Void -> Void ) {
		js.Syntax.code("__dx12.js_on_present_done({0}, {1})", getQueue(), callback);
	}

	static function draw( f : Frame ) {
		// resized, disposed or device lost since the present
		if( f.target.released || device == null || f.target.gen != generation ) return;
		try drawFrame(f.canvas, f.target, f.index) catch( e : Dynamic ) {
			// not displayed, its texture is reused
			f.target.busy[f.index] = false;
			js.Browser.console.error("DX12 display", e);
		}
	}

	static function drawFrame( canvas : js.html.CanvasElement, target : Target, index : Int ) {
		if( canvas.width != target.width ) canvas.width = target.width;
		if( canvas.height != target.height ) canvas.height = target.height;
		var context = getContext(canvas);
		var frame : Dynamic = target.imports[index].getVideoFrame();
		var ext = device.importExternalTexture({ source : frame });
		var bind = device.createBindGroup({ layout : pipeline.getBindGroupLayout(0), entries : [
			{ binding : 0, resource : sampler },
			{ binding : 1, resource : ext },
		] });
		var enc = device.createCommandEncoder();
		var pass = enc.beginRenderPass({ colorAttachments : [{
			view : context.getCurrentTexture().createView(), loadOp : "clear", storeOp : "store", clearValue : [0, 0, 0, 1],
		}] });
		pass.setPipeline(pipeline);
		pass.setBindGroup(0, bind);
		pass.draw(3);
		pass.end();
		device.queue.submit([enc.finish()]);
		frame.close();
		// rejected when the device is lost : the target is then recreated
		device.queue.onSubmittedWorkDone().then(_ -> target.busy[index] = false, _ -> {});
	}

	public static function release( canvas : js.html.CanvasElement ) {
		var target : Target = (cast canvas).__dxTarget;
		if( target == null ) return;
		(cast canvas).__dxTarget = null;
		target.released = true;
		function free( _ ) {
			for( t in target.imports ) t.release();
			for( r in target.textures ) js.Syntax.code("__dx12.js_shared_texture_release({0})", r);
		}
		// after the copies writing them, then the WebGPU work reading them (none when their device is lost, its promises are rejected)
		function freeUnused() {
			if( device != null && target.gen == generation ) device.queue.onSubmittedWorkDone().then(free, free) else free(null);
		}
		if( presentQueued ) releases.push(freeUnused) else onPresentDone(freeUnused);
	}
}
