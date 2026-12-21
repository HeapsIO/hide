package hrt.prefab.vlm;

import h3d.scene.pbr.Environment;

enum abstract ProbeMode(String) {
	var Texture;
	var Capture;
}

enum abstract ProbeFadeMode(String) {
	var Linear;
	var Smoothstep;
	var Pow2;
}

enum abstract Shape(String) {
	var Cube;
	var Cylinder;
}

class DebugView extends hxsl.Shader {

	static var SRC = {

		var pixelColor : Vec4;
		@param var source : SamplerCube;
		@param var irrRotation : Vec2;
		@param var power : Float;
		var transformedNormal : Vec3;

		function fragment() {
			var n = vec3(transformedNormal.x * irrRotation.x - transformedNormal.y * irrRotation.y, transformedNormal.x * irrRotation.y + transformedNormal.y * irrRotation.x, transformedNormal.z);
			var color = source.getLod(n, 0).rgb * power;
			pixelColor = vec4(color, 1);
		}

	}
}

class BoundsFade extends hxsl.Shader {

	static var SRC = {

		@const var SMOOTHSTEP : Bool;
		@const var POWER2 : Bool;
		@const var CYLINDRICAL : Bool;

		@param var scale : Vec3;
		@param var fadeDist : Float;

		var pixelRelativePosition : Vec3;
		var pixelColor : Vec4;

		function fragment() {
			var fadeAmount = 1.0;
			var normalizedPos = abs(pixelRelativePosition) * 2.0;
			if ( CYLINDRICAL ) {
				var dist = pow(pow(normalizedPos.x * scale.x, 2.0) + pow(normalizedPos.y * scale.y, 2.0), 0.5);
				fadeAmount = saturate((min(scale.x, scale.y) - dist) / fadeDist);
			} else {
				var maxDist = min(min(scale.x - normalizedPos.x * scale.x, scale.y - normalizedPos.y * scale.y), scale.z - normalizedPos.z * scale.z);
				fadeAmount = saturate(maxDist / fadeDist);
			}
			if( SMOOTHSTEP )
				fadeAmount = smoothstep(0.0, 1.0, fadeAmount);
			else if( POWER2 )
				fadeAmount = fadeAmount * fadeAmount;
			pixelColor.a *= fadeAmount;
		}
	};

}

class BoundsClipping extends hxsl.Shader {

	static var SRC = {

		@global var global : {
			@perObject var modelViewInverse : Mat4;
		};

		var transformedPosition : Vec3;
		var pixelRelativePosition : Vec3;

		function fragment() {
			pixelRelativePosition = (transformedPosition * global.modelViewInverse.mat3x4()).xyz;
			if( abs(pixelRelativePosition.x) > 0.5 || abs(pixelRelativePosition.y) > 0.5 || abs(pixelRelativePosition.z) > 0.5 )
				discard;
		}
	};

}

typedef SharedProbeParams = {
	var texturePath : String;
	var diffSize : Int;
	var specSize : Int;
	var sampleBits : Int;
	var hdrMax : Float;
	var loadTexture : String -> h3d.mat.Texture;
}

@:access(h3d.scene.pbr.Environment)
class SharedProbeEnv {

	public var diffuse(default, null) : h3d.mat.Texture;
	public var specular(default, null) : h3d.mat.Texture;
	public var params(default, null) : SharedProbeParams;

	var cache : Map<String, SharedProbeEnv>;
	var key : String;
	var refs = 0;
	var owned = false;
	var pending : Array<Void -> Void>;

	function new( cache, key, params ) {
		this.cache = cache;
		this.key = key;
		this.params = params;
	}

	public static function acquire( p : SharedProbeParams ) {
		var engine = h3d.Engine.getCurrent();
		var cache : Map<String, SharedProbeEnv> = @:privateAccess engine.resCache.get(SharedProbeEnv);
		if( cache == null ) {
			cache = new Map();
			@:privateAccess engine.resCache.set(SharedProbeEnv, cache);
		}
		var key = '${p.texturePath}|${p.diffSize}|${p.specSize}|${p.sampleBits}|${p.hdrMax}';
		var e = cache.get(key);
		if( e == null ) {
			e = new SharedProbeEnv(cache, key, p);
			cache.set(key, e);
		}
		if( e.refs++ == 0 && !e.loadBaked() )
			e.bake(false);
		return e;
	}

	public function release() {
		if( --refs > 0 )
			return;
		cache.remove(key);
		if( owned ) {
			diffuse.dispose();
			specular.dispose();
		}
		diffuse = null;
		specular = null;
	}

	public function waitReady( f : Void -> Void ) {
		if( pending == null )
			f();
		else
			pending.push(f);
	}

	public static function getBakedPaths( p : SharedProbeParams ) {
		var path = new haxe.io.Path(p.texturePath);
		path.file += '-probe-d${p.diffSize}-s${p.specSize}-b${p.sampleBits}-h${p.hdrMax}';
		path.ext = "envd";
		var d = path.toString();
		path.ext = "envs";
		return [d, path.toString()];
	}

	function getBakedPath( diffuse : Bool ) {
		return getBakedPaths(params)[diffuse ? 0 : 1];
	}

	function loadBaked() {
		var loader = hxd.res.Loader.currentInstance;
		var d = getBakedPath(true);
		var s = getBakedPath(false);
		if( !loader.exists(d) || !loader.exists(s) ) {
			#if !editor
			trace('Light probe bake $s not found, baking at runtime');
			#end
			return false;
		}
		diffuse = loader.load(d).toImage().toTexture();
		specular = loader.load(s).toImage().toTexture();
		specular.mipMap = Linear;
		owned = false;
		return true;
	}

	public function bake( save : Bool ) {
		var src = params.loadTexture(params.texturePath);
		if( src == null )
			return;
		if( pending == null )
			pending = [];
		src.waitLoad(function() {
			if( refs == 0 )
				return;
			var env = new Environment(src, params.diffSize, params.specSize, params.sampleBits);
			env.hdrMax = params.hdrMax;
			if( owned ) {
				env.diffuse = diffuse;
				env.specular = specular;
			}
			env.compute();
			var cube = @:bypassAccessor env.env;
			if( cube != src )
				cube.dispose();
			diffuse = env.diffuse;
			specular = env.specular;
			owned = true;
			#if editor
			if( save ) saveBaked();
			#end
			var p = pending;
			pending = null;
			for( f in p ) f();
		});
	}

	#if editor
	function saveBaked() {
		var d = hxd.Pixels.toDDSLayers([for( i in 0...6 ) diffuse.capturePixels(i)], true);
		var s = hxd.Pixels.toDDSLayers([for( i in 0...6 ) for( mip in 0...specular.mipLevels ) specular.capturePixels(i, mip)], true);
		sys.io.File.saveBytes(hide.Ide.inst.getPath(getBakedPath(true)), d);
		sys.io.File.saveBytes(hide.Ide.inst.getPath(getBakedPath(false)), s);
	}
	#end
}

@:access(h3d.scene.pbr.Environment)
class LightProbeObject extends h3d.scene.Mesh {

	public var env : Environment;
	public var shared(default, null) : SharedProbeEnv;
	var removedShared : SharedProbeParams;
	public var indirectShader : h3d.shader.pbr.Lighting.Indirect;
	public var boundClippingShader : BoundsClipping;
	public var boundFadeShader : BoundsFade;
	public var fadeDist : Float;
	public var fadeMode : ProbeFadeMode;
	public var shape: Shape;

	public function new(?parent) {
		var probeMaterial = h3d.mat.MaterialSetup.current.createMaterial();
		super(h3d.prim.Cube.defaultUnitCube(), probeMaterial, parent);
		material.castShadows = false;
		material.mainPass.setPassName("lightProbe");
		boundClippingShader = new BoundsClipping();
		material.mainPass.addShader(boundClippingShader);
		indirectShader = new h3d.shader.pbr.Lighting.Indirect();
		indirectShader.drawIndirectDiffuse = true;
		indirectShader.drawIndirectSpecular = true;
		indirectShader.showSky = false;
		indirectShader.gammaCorrect = false;
		material.mainPass.addShader(indirectShader);
		material.mainPass.setBlendMode(Alpha);
		material.mainPass.depthTest = GreaterEqual;
		material.mainPass.culling = Front;
		material.mainPass.depthWrite = false;

		boundFadeShader = new BoundsFade();
		material.mainPass.addShader(boundFadeShader);
	}

	public function clear() {
		if( env.env != null ) {
			env.env.clear(0);
			env.env.realloc = null;
		}
		if( env.diffuse != null ) {
			env.diffuse.clear(0);
			env.diffuse.realloc = null;
		}
		if( env.specular != null ) {
			env.specular.clear(0);
			env.specular.realloc = null;
		}
	}

	public function setShared( s : SharedProbeEnv ) {
		shared?.release();
		shared = s;
		removedShared = null;
	}

	public function isShared() {
		return shared != null || removedShared != null;
	}

	public function resetEnv() {
		if( !isShared() )
			env?.dispose();
		setShared(null);
		env = null;
	}

	public function syncShared() {
		if( shared == null || env == null )
			return;
		env.diffuse = shared.diffuse;
		env.specular = shared.specular;
		if( env.specular != null )
			env.specLevels = env.getMipLevels() - env.ignoredSpecLevels;
	}

	override function onAdd() {
		super.onAdd();
		if( removedShared != null ) {
			shared = SharedProbeEnv.acquire(removedShared);
			removedShared = null;
		}
	}

	override function onRemove() {
		super.onRemove();
		if( shared != null ) {
			removedShared = shared.params;
			shared.release();
			shared = null;
			if( env != null ) {
				env.diffuse = null;
				env.specular = null;
			}
		} else if( removedShared == null )
			env?.dispose();
	}

	override function emit( ctx : h3d.scene.RenderContext ) {

		syncShared();
		if( env == null || env.diffuse == null || env.specular == null )
			return;

		indirectShader.cameraPosition = ctx.camera.pos;
		indirectShader.irrLut = env.lut;
		indirectShader.irrDiffuse = env.diffuse;
		indirectShader.irrSpecular = env.specular;
		indirectShader.irrSpecularLevels = env.specLevels;
		indirectShader.irrPower = env.power * env.power;
		indirectShader.irrRotation.set(Math.cos(env.rotation), Math.sin(env.rotation));

		var r : h3d.scene.pbr.Renderer = cast ctx.scene.renderer;
		if( r != null ) {
			if( material.mainPass.getShader(h3d.shader.pbr.PropsImport) == null )
				@:privateAccess material.mainPass.addShader(r.pbrProps);
			var props : h3d.scene.pbr.Renderer.RenderProps = r.props;
			indirectShader.emissivePower = props.emissive;
		}

		boundFadeShader.scale.load(getAbsPos().getScale());
		boundFadeShader.fadeDist = fadeDist;
		boundFadeShader.CYLINDRICAL = shape == Cylinder;
		switch fadeMode {
			case Linear:
				boundFadeShader.POWER2 = false;
				boundFadeShader.SMOOTHSTEP = false;
			case Smoothstep:
				boundFadeShader.POWER2 = false;
				boundFadeShader.SMOOTHSTEP = true;
			case Pow2:
				boundFadeShader.POWER2 = true;
				boundFadeShader.SMOOTHSTEP = false;
		}

		super.emit(ctx);
	}
}

@:access(h3d.scene.pbr.Environment)
@:prefabIcon(HuiRes.ui.icons.prefab.light_probe)
@:prefabName("Light Probe")
class LightProbe extends Object3D {

	// Probe
	@:s public var mode : ProbeMode = Texture;

	// Fade
	@:s public var fadeDist : Float = 0.0;
	@:s public var fadeMode : ProbeFadeMode = Linear;
	@:s public var shape : Shape = Cube;

	// Texture Mode
	@:s public var texturePath : String = null;
	@:s public var hdrMax : Float = 10.0;
	@:s public var rotation : Float = 0.0;

	// Capture Mode
	@:s public var bounce : Int = 1;

	@:s public var emissive : Float = 1.0;

	// Shared
	@:s public var power : Float = 1.0;
	@:s public var sampleBits : Int = 12;
	@:s public var diffSize : Int = 16;
	@:s public var specSize : Int = 64;
	@:s public var ignoredSpecLevels : Int = 2;

	// Debug
	@:s public var debugDisplay : Bool = true;
	@:s public var sphereRadius : Float = 0.5;

	override function makeInstance() : Void {
		// Duplicate Name Fix - Prevent baked data conflict
		var root : Prefab = this;
		while( root.parent != null ) {
			root = root.parent;
		}
		var probeList : Array<LightProbe> = cast root.findAll(LightProbe);
		function isUsed( n : String ) {
			for( p in probeList )
				if( p != this && p.name == n )
					return true;
			return false;
		}
		if( name == null || isUsed(name) ) {
			var curIndex = 0;
			while( isUsed("lightProbe_" + curIndex) )
				curIndex++;
			name = "lightProbe_" + curIndex;
		}

		var lpo = new LightProbeObject(shared.current3d);
		lpo.material.castShadows = false;
		lpo.material.mainPass.setPassName("lightProbe");
		lpo.ignoreCollide = true;
		local3d = lpo;
		local3d.name = name;

		#if editor
		var wire = new h3d.scene.Box(lpo);
		wire.thickness = 2.0;
		wire.material.mainPass.setPassName("overlay");
		wire.name = "wire_select";
		wire.color = 0xFFFFFF;
		wire.ignoreCollide = true;
		wire.material.shadows = false;
		wire.visible = false;
		wire.material.mainPass.depthTest = Always;

		var previewSphereDiffuse = new h3d.scene.Mesh(h3d.prim.Sphere.defaultUnitSphere(), lpo);
		previewSphereDiffuse.name = "preview_sphere_diffuse";
		previewSphereDiffuse.material.mainPass.setPassName("overlay");
		previewSphereDiffuse.material.mainPass.addShader(new DebugView());
		previewSphereDiffuse.material.castShadows = false;

		var previewSphereSpecular = new h3d.scene.Mesh(h3d.prim.Sphere.defaultUnitSphere(), lpo);
		previewSphereSpecular.name = "preview_sphere_specular";
		previewSphereSpecular.material.mainPass.setPassName("overlay");
		previewSphereSpecular.material.mainPass.addShader(new DebugView());
		previewSphereSpecular.material.castShadows = false;
		#end

		updateInstance(texturePath == null ? null : "texturePath");
	}

	override function getPreloadFiles() {
		if( mode != Texture || texturePath == null )
			return [];
		var baked = SharedProbeEnv.getBakedPaths(getSharedParams());
		var loader = hxd.res.Loader.currentInstance;
		return loader.exists(baked[0]) && loader.exists(baked[1]) ? baked : [texturePath];
	}

	override function updateInstance(?propName : String ) {
		super.updateInstance(propName);
		var lpo : LightProbeObject = cast local3d;
		lpo.fadeDist = fadeDist;
		lpo.fadeMode = fadeMode;
		lpo.shape = shape;
		if (shape == Cylinder) {
			var minScale = hxd.Math.min(getAbsPos().getScale().x, getAbsPos().getScale().y);
			getAbsPos()._11 = minScale;
			getAbsPos()._22 = minScale;
		}

		// Full Reset
		if( propName == "mode" )
			lpo.resetEnv();

		switch mode {
			case Texture:
				var s = texturePath == null ? null : SharedProbeEnv.acquire(getSharedParams());
				lpo.setShared(s);
				if( s == null )
					lpo.env = null;
				else {
					if( lpo.env == null )
						lpo.env = new Environment(null);
					lpo.env.power = power;
					lpo.env.hdrMax = hdrMax;
					lpo.env.rotation = hxd.Math.degToRad(rotation);
					lpo.env.sampleBits = sampleBits;
					lpo.env.ignoredSpecLevels = ignoredSpecLevels;
					lpo.env.specSize = specSize;
					lpo.env.diffSize = diffSize;
					lpo.syncShared();
				}

			case Capture:
				if( lpo.isShared() )
					lpo.resetEnv();
				if( lpo.env == null )
					lpo.env = new Environment(null);

				lpo.env.power = power;
				lpo.env.sampleBits = sampleBits;
				lpo.env.ignoredSpecLevels = ignoredSpecLevels;
				lpo.env.diffSize = diffSize;
				lpo.env.specSize = specSize;

				loadBinary(lpo.env);
		}

		updatePreviewSphere();
	}

	function updatePreviewSphere() {
		#if editor
		var lpo : LightProbeObject = cast local3d;
		var previewSphereDiffuse : h3d.scene.Mesh = Std.downcast(lpo.find( o -> o.name == "preview_sphere_diffuse" ? o : null), h3d.scene.Mesh);
		var previewSphereSpecular : h3d.scene.Mesh = Std.downcast(lpo.find( o -> o.name == "preview_sphere_specular" ? o : null), h3d.scene.Mesh);
		var parentScale = lpo.getAbsPos().getScale();

		// Don't use scale from parent for preview phere
		function updateScale( m : h3d.scene.Mesh ) {
			m.scaleX = sphereRadius / parentScale.x;
			m.scaleY = sphereRadius / parentScale.y;
			m.scaleZ = sphereRadius / parentScale.z;
		}

		if( previewSphereDiffuse != null ) {
			previewSphereDiffuse.visible = debugDisplay;
			previewSphereDiffuse.x = (sphereRadius + (sphereRadius * 0.5)) / parentScale.x;
			var s = previewSphereDiffuse.material.mainPass.getShader(DebugView);
			if( lpo.env != null ) {
				if( lpo.shared != null )
					lpo.shared.waitReady(() -> s.source = lpo.shared?.diffuse);
				else
					s.source = lpo.env.diffuse;
				s.irrRotation.set(Math.cos(lpo.env.rotation), Math.sin(lpo.env.rotation));
				s.power = lpo.env.power * lpo.env.power;
			}

			updateScale(previewSphereDiffuse);
		}
		if( previewSphereSpecular != null ) {
			previewSphereSpecular.visible = debugDisplay;
			previewSphereSpecular.x = -(sphereRadius + (sphereRadius * 0.5)) / parentScale.x;
			var s = previewSphereSpecular.material.mainPass.getShader(DebugView);
			if( lpo.env != null ) {
				if( lpo.shared != null )
					lpo.shared.waitReady(() -> s.source = lpo.shared?.specular);
				else
					s.source = lpo.env.specular;
				s.irrRotation.set(Math.cos(lpo.env.rotation), Math.sin(lpo.env.rotation));
				s.power = lpo.env.power * lpo.env.power;
			}

			updateScale(previewSphereSpecular);
		}
		#end
	}

	override function applyTransform() {
		super.applyTransform();
		updatePreviewSphere();
	}

	function saveBinary( env : Environment) {

		var diffuse = hxd.Pixels.toDDSLayers([for( i in 0...6 ) env.diffuse.capturePixels(i)], true);
		var specular = hxd.Pixels.toDDSLayers([for( i in 0...6 ) for( mip in 0...env.getMipLevels() ) env.specular.capturePixels(i,mip)],true);

		var totalBytes = 4 + 4; //ignoredSpecLevels + sampleBits
		var data = haxe.io.Bytes.alloc(totalBytes);
		var curPos = 0;
		data.setInt32(curPos, env.sampleBits); 			curPos += 4;
		data.setInt32(curPos, env.ignoredSpecLevels); 	curPos += 4;

		shared.savePrefabDat("envd", "dds", name, diffuse);
		shared.savePrefabDat("envs", "dds", name, specular);
		shared.savePrefabDat("data", "bake", name, data);
	}

	function loadBinary( env : Environment) {

		var diffuse = shared.loadPrefabDat("envd", "dds", name);
		var specular = shared.loadPrefabDat("envs", "dds", name);
		var data = shared.loadPrefabDat("data", "bake", name);

		if( data == null || specular == null || diffuse == null )
			return false;

		env.diffuse = diffuse.toImage().toTexture();
		env.diffSize = env.diffuse.width;
		env.specular = specular.toImage().toTexture();
		env.specular.mipMap = Linear;
		env.specSize = env.specular.width;
		env.specLevels = @:privateAccess env.getMipLevels() - env.ignoredSpecLevels;

		var curPos = 0;
		var bytes = data.entry.getBytes();
		env.sampleBits = bytes.getInt32(curPos); 		curPos += 4;
		env.ignoredSpecLevels = bytes.getInt32(curPos); curPos += 4;

		return true;
	}

	override function edit2( ctx : hrt.prefab.EditContext2 ) {
		super.edit2(ctx);
		ctx.build(
			<root>
				<category("Probe")>
					<select field={mode} onValueChange={(b) -> ctx.rebuildInspector()}/>
				</category>
				<category("Environment")>
					<file type="texture" field={texturePath} if(mode == Texture)/>
					<slider field={rotation} min="0" max="360" wrap if(mode == Texture)/>
					<range(0, 10) field={power}/>
					<range(1, 3) field={bounce} if(mode == Capture)/>
					<range(0, 1) field={emissive} if(mode == Capture)/>
					<button("Bake") id="bakeTextureBtn" if(mode == Texture)/>
					<line label="View">
						<button("Diffuse") id="showDiff" single-edit/>
						<button("Specular") id="showSpecular" single-edit/>
					</line>
					<line full if(mode == Capture)>
						<button("Bake") id="bakeBtn"/>
						<button("Clear") id="clearBtn"/>
					</line>
					<line full if(mode == Capture)>
						<button("Export") id="exportBtn"/>
						<button("Import") id="importBtn"/>
					</line>
				</category>
				<category("Resolution")>
					<range(1, 512) label="Diffuse" field={diffSize}/>
					<range(1, 2048) label="Specular" field={specSize}/>
					<range(1, 12) label="Sample Count" field={sampleBits}/>
					<range(0, 3) field={ignoredSpecLevels}/>
				</category>
				<category("Fade")>
					<select field={fadeMode}/>
					<range(0, 10) field={fadeDist}/>
				</category>
				<category("Shape")>
					<select field={shape}/>
				</category>
				<category("Debug")>
					<checkbox field={debugDisplay}/>
					<range(0.1, 4) field={sphereRadius}/>
				</category>
			</root>
		);

		if( mode == Texture ) {
			bakeTextureBtn.onClick = function() {
				bakeTexture();
			}
		}

		function view( diffuse : Bool ) {
			var path = getBakedViewPath(diffuse);
			if( path == null )
				ctx.quickError("Not baked yet");
			else
				ctx.openFile(path);
		}
		showDiff.onClick = () -> view(true);
		showSpecular.onClick = () -> view(false);

		if( mode == Capture ) {
			bakeBtn.onClick = function() {
				var lpo : LightProbeObject = cast local3d;
				var captureSize = specSize;

				// Start with a black texture, need to override the default env
				resetCaptureTextures(lpo.env);
				lpo.clear();

				if( lpo.env.env == null || lpo.env.env.width != captureSize ) {
					if( lpo.env.env != null )
						lpo.env.env.dispose();
					lpo.env.env = new h3d.mat.Texture(captureSize, captureSize, [Cube, Target], RGBA32F);
				}

				var probeBaker = new ProbeBaker();
				@:privateAccess probeBaker.emissive = emissive;
				if( bounce > 1 ) {
					var tmPTexturePath = new h3d.mat.Texture(captureSize, captureSize, [Cube, Target], RGBA32F);
					var curCapture : h3d.mat.Texture = tmPTexturePath;
					for( b in 0 ... bounce ) {
						probeBaker.captureEnvironment(lpo.getAbsPos().getPosition(), captureSize, ctx.s3d, curCapture);
						var tmp = lpo.env.env;
						lpo.env.env = curCapture;
						lpo.env.compute();
						curCapture = tmp;
					}
					curCapture.dispose();
				}
				else {
					probeBaker.captureEnvironment(lpo.getAbsPos().getPosition(), captureSize, ctx.s3d, lpo.env.env);
					lpo.env.compute();
				}

				probeBaker.dispose();

				saveBinary(lpo.env);
			}
			clearBtn.onClick = function() {
				var lpo : LightProbeObject = cast local3d;
				lpo.env.createTextures();
				lpo.clear();
				shared.savePrefabDat("envd", "dds", name, null);
				shared.savePrefabDat("envs", "dds", name, null);
				shared.savePrefabDat("data", "bake", name, null);
			}
			exportBtn.onClick = function() {
				ctx.quickError("Not implemented. Use old editor");
			}
			importBtn.onClick = function() {
				ctx.quickError("Not implemented. Use old editor");
			}
		}
	}

	function resetCaptureTextures( env : Environment ) {
		for( t in [env.diffuse, env.specular] )
			if( t != null && t.flags.has(Target) )
				t.dispose();
		env.diffuse = null;
		env.specular = null;
		env.diffSize = diffSize;
		env.specSize = specSize;
		env.createTextures();
	}

	function getSharedParams() : SharedProbeParams {
		return { texturePath : texturePath, diffSize : diffSize, specSize : specSize, sampleBits : sampleBits, hdrMax : hdrMax, loadTexture : (path) -> shared.loadTexture(path) };
	}

	function getBakedViewPath( diffuse : Bool ) : String {
		var path = if( mode == Texture )
			texturePath == null ? null : SharedProbeEnv.getBakedPaths(getSharedParams())[diffuse ? 0 : 1];
		else
			shared.getPrefabDatPath(diffuse ? "envd" : "envs", "dds", name);
		return path != null && hxd.res.Loader.currentInstance.exists(path) ? path : null;
	}

	function bakeTexture() {
		var lpo : LightProbeObject = cast local3d;
		if( lpo.shared == null )
			return;
		lpo.shared.bake(true);
		updateInstance();
	}

	#if editor

	function exportData( env : Environment ) : haxe.io.Bytes {

		var diffusePixels : Array<hxd.Pixels> = [ for( i in 0 ... 6) env.diffuse.capturePixels(i) ];
		var mipLevels = env.getMipLevels();
		var specularPixels : Array<hxd.Pixels> =
		 [
			for( i in 0 ... 6 ) {
				for( m in 0 ... mipLevels ) {
					env.specular.capturePixels(i, m);
				}
			}
		];

		var totalBytes = 0;
		totalBytes += 4 + 4 + 4 + 4; // diffSize + specSize + ignoredSpecLevels + sampleBits
		for( p in diffusePixels )
			totalBytes += p.bytes.length;
		for( p in specularPixels )
			totalBytes += p.bytes.length;

		var bytes = haxe.io.Bytes.alloc(totalBytes);

		var curPos = 0;
		bytes.setInt32(curPos, env.sampleBits); 		curPos += 4;
		bytes.setInt32(curPos, env.diffSize); 			curPos += 4;
		bytes.setInt32(curPos, env.specSize); 			curPos += 4;
		bytes.setInt32(curPos, env.ignoredSpecLevels); 	curPos += 4;

		for( p in diffusePixels ) {
			bytes.blit(curPos, p.bytes, 0, p.bytes.length);
			curPos += p.bytes.length;
		}

		for( p in specularPixels ) {
			bytes.blit(curPos, p.bytes, 0, p.bytes.length);
			curPos += p.bytes.length;
		}

		return bytes;
	}

	function importData( env : Environment, bytes : haxe.io.Bytes ) {

		var curPos = 0;
		env.sampleBits = bytes.getInt32(curPos); 		curPos += 4;
		env.diffSize = bytes.getInt32(curPos); 			curPos += 4;
		env.specSize = bytes.getInt32(curPos); 			curPos += 4;
		env.ignoredSpecLevels = bytes.getInt32(curPos); curPos += 4;
		env.createTextures();

		var diffSize = hxd.Pixels.calcStride(env.diffuse.width, env.diffuse.format) * env.diffuse.height;
		for( i in 0 ... 6 ) {
			var diffByte = bytes.sub(curPos, diffSize);
			curPos += diffByte.length;
			var diffPixels = new hxd.Pixels(env.diffuse.width, env.diffuse.height, diffByte, env.diffuse.format);
			env.diffuse.uploadPixels(diffPixels, 0, i);
		}

		var mipLevels = env.getMipLevels();
		env.specLevels = mipLevels - ignoredSpecLevels;
		for( i in 0 ... 6 ) {
			for( m in 0 ... mipLevels ) {
				var mipMapSize = hxd.Pixels.calcStride(env.specular.width >> m, env.specular.format) * env.specular.height >> m;
				var specByte = bytes.sub(curPos, mipMapSize);
				curPos += specByte.length;
				var specPixels = new hxd.Pixels(env.specular.width >> m, env.specular.height >> m, specByte, env.specular.format);
				env.specular.uploadPixels(specPixels, m, i);
			}
		}
	}

	override function getHideProps() : hide.prefab.HideProps {
		return { icon : "map-o", name : "LightProbe" };
	}

	override function setSelected(b : Bool ) {
		if (local3d == null)
			return true;
		var w = local3d.find( o -> o.name == "wire_select" ? o : null);
		if( w != null )
			w.visible = b;
		return true;
	}

	override function edit( ctx : hide.prefab.EditContext ) {
		super.edit(ctx);

		var captureModeParams =
		'<div class="group" name="Environment" >
			<dt>Power</dt><dd><input type="range" min="0" max="10" field="power"/></dd>
			<dt>Bounce</dt><dd><input type="range" min="1" max="3" step="1" field="bounce"/></dd>
			<dt>Emissive</dt><dd><input type="range" min="0" max="1" field="emissive"/></dd>
			<br>
			<div align="center">
				<input type="button" value="Bake" class="bake" />
			</div>
			<div align="center">
				<input type="button" value="Clear" class="clear" />
			</div>
			<br>
			<div align="center">
				<input type="button" value="Export" class="export" />
			</div>
			<div align="center">
				<input type="button" value="Import" class="import" />
			</div>
			<div align="center">
				<input type="button" value="View Diffuse" class="viewDiffuse" />
				<input type="button" value="View Specular" class="viewSpecular" />
			</div>
			<br>
		</div>
		<div class="group" name="Resolution">
			<dl>
				<dt>Diffuse</dt><dd><input type="range" min="1" max="512" step="1" field="diffSize"/></dd>
				<dt>Specular</dt><dd><input type="range" min="1" max="2048" step="1" field="specSize"/></dd>
				<dt>Sample Count</dt><dd><input type="range" min="1" max="12" step="1" field="sampleBits"/></dd>
				<dt>Ignored Spec Levels</dt><dd><input type="range" min="0" max="3" step="1" field="ignoredSpecLevels"/></dd>
			</dl>
		</div>';

		var textureModeParams =
		'<div class="group" name="Environment">
			<dl>
				<dt>Texture</dt><dd><input type="texturepath" field="texturePath"/></dd>
				<dt>Rotation</dt><dd><input type="range" min="0" max="360" field="rotation"/></dd>
				<dt>Power</dt><dd><input type="range" min="0" max="10" field="power"/></dd>
			</dl>
			<div align="center">
				<input type="button" value="Bake" class="bakeTexture" />
			</div>
			<div align="center">
				<input type="button" value="View Diffuse" class="viewDiffuse" />
				<input type="button" value="View Specular" class="viewSpecular" />
			</div>
		</div>
		<div class="group" name="Resolution">
			<dl>
				<dt>Diffuse</dt><dd><input type="range" min="1" max="512" step="1" field="diffSize"/></dd>
				<dt>Specular</dt><dd><input type="range" min="1" max="2048" step="1" field="specSize"/></dd>
				<dt>Sample Count</dt><dd><input type="range" min="1" max="12" step="1" field="sampleBits"/></dd>
				<dt>Ignored Spec Levels</dt><dd><input type="range" min="0" max="3" step="1" field="ignoredSpecLevels"/></dd>
			</dl>
		</div>
		<div class="group" name="HDR">
			<dl>
				<dt>Threshold</dt><dd><input type="range" min="0" max="1" step="0.1" field="threshold"/></dd>
				<dt>Scale</dt><dd><input type="range" min="0" max="10" field="scale"/></dd>
			</dl>
		</div>';

		var props = new hide.Element('
			<div class="group" name="Probe">
				<dl>
					<dt>Mode</dt>
					<dd>
						<select field="mode">
							<option value="Texture">Texture</option>
							<option value="Capture">Capture</option>
						</select>
					</dd>
				</dl>
			</div>
			' + (mode == Texture ? textureModeParams : captureModeParams) + '
			<div class="group" name="Fade">
				<dl>
					<dt>Mode</dt>
						<dd>
							<select field="fadeMode">
								<option value="Linear">Linear</option>
								<option value="Smoothstep">SmoothStep</option>
								<option value="Pow2">Power</option>
							</select>
						</dd>
					<dt>Distance</dt><dd><input type="range" min="0" max="10" field="fadeDist"/></dd>
				</dl>
			</div>
			<div class="group" name="Shape">
				<dl>
					<dt>Shape</dt>
						<dd>
							<select field="shape">
								<option value="Cube">Cube</option>
								<option value="Cylinder">Cylinder</option>
							</select>
						</dd>
				</dl>
			</div>
			<div class="group" name="Debug">
				<dl>
					<dt>Debug Display</dt><dd><input type="checkbox" field="debugDisplay"/></dd>
					<dt>Sphere Radius</dt><dd><input type="range" min="0.1" max="4" field="sphereRadius"/></dd>
				</dl>
			</div>
		');
		ctx.properties.add(props, this, function(pname) {
			ctx.onChange(this, pname);
			if( pname == "mode" )
				ctx.rebuildProperties();
		});

		props.find(".bakeTexture").click((_) -> bakeTexture());
		function view( diffuse : Bool ) {
			var path = getBakedViewPath(diffuse);
			if( path == null )
				hide.Ide.inst.message("Not baked yet");
			else
				ctx.ide.openFile(path);
		}
		props.find(".viewDiffuse").click((_) -> view(true));
		props.find(".viewSpecular").click((_) -> view(false));

		var clearButton = props.find(".clear");
		if( clearButton != null ) {
			clearButton.click(function(_) {
				var lpo : LightProbeObject = cast local3d;
				lpo.env.createTextures();
				lpo.clear();
				shared.savePrefabDat("envd", "dds", name, null);
				shared.savePrefabDat("envs", "dds", name, null);
				shared.savePrefabDat("data", "bake", name, null);
				ctx.properties.undo.change(Custom(function(undo) {
					// TO DO
				}));
			});
		}

		var exportButton = props.find(".export");
		if( exportButton != null ) {
			exportButton.click(function(_) {

				var lpo : LightProbeObject = cast local3d;
				if( lpo.env == null || lpo.env.specular == null || lpo.env.diffuse == null ) {
					hide.Ide.inst.message("Capture is empty.");
					return;
				}

				var data = exportData(lpo.env);
				function saveData( name : String ) {
					var path = ctx.ide.getPath(name)+"/"+this.name+"_export.bake";
					sys.io.File.saveBytes(path, data);
				}
				ctx.ide.chooseDirectory(saveData);

			});
		}

		var importButton = props.find(".import");
		if( importButton != null ) {
			importButton.click(function(_) {

				var lpo : LightProbeObject = cast local3d;

				function loadData( name : String ) {

					if( name == "null" )
						return;

					var b = hxd.res.Loader.currentInstance.load(name).entry.getBytes();

					if( lpo.env != null )
						lpo.env.dispose();

					lpo.env = new Environment(null);
					importData(lpo.env, b);

					// Upate the prefab
					sampleBits = lpo.env.sampleBits;
					diffSize = lpo.env.diffSize;
					specSize = lpo.env.specSize;
					ignoredSpecLevels = lpo.env.ignoredSpecLevels;

					// Save the import
					shared.savePrefabDat("probe", "bake", this.name, b);

					ctx.onChange(this, null);
					ctx.rebuildProperties();
				}

				ctx.ide.chooseFile(["bake"], loadData);

				ctx.properties.undo.change(Custom(function(undo) {
					// TO DO
				}));

			});
		}

		var bakeButton = props.find(".bake");
		if( bakeButton != null ) {
			bakeButton.click(function(_) {

				var lpo : LightProbeObject = cast local3d;
				var captureSize = specSize;

				// Start with a black texture, need to override the default env
				resetCaptureTextures(lpo.env);
				lpo.clear();

				if( lpo.env.env == null || lpo.env.env.width != captureSize ) {
					if( lpo.env.env != null )
						lpo.env.env.dispose();
					lpo.env.env = new h3d.mat.Texture(captureSize, captureSize, [Cube, Target], RGBA32F);
				}

				var probeBaker = new ProbeBaker();
				@:privateAccess probeBaker.emissive = emissive;
				if( bounce > 1 ) {
					var tmPTexturePath = new h3d.mat.Texture(captureSize, captureSize, [Cube, Target], RGBA32F);
					var curCapture : h3d.mat.Texture = tmPTexturePath;
					for( b in 0 ... bounce ) {
						probeBaker.captureEnvironment(lpo.getAbsPos().getPosition(), captureSize, ctx.scene.s3d, curCapture);
						var tmp = lpo.env.env;
						lpo.env.env = curCapture;
						lpo.env.compute();
						curCapture = tmp;
					}
					curCapture.dispose();
				}
				else {
					probeBaker.captureEnvironment(lpo.getAbsPos().getPosition(), captureSize, ctx.scene.s3d, lpo.env.env);
					lpo.env.compute();
				}

				probeBaker.dispose();

				saveBinary(lpo.env);

				ctx.onChange(this, null);
			});
		}
	}

	#end

	static var _ = Prefab.register("lightProbe", LightProbe);
}