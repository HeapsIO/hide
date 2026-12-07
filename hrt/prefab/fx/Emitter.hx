package hrt.prefab.fx;
import hrt.impl.Gradient;
import hrt.prefab.l3d.Polygon;
import hrt.prefab.fx.Value;
import hrt.prefab.fx.Evaluator;
import hrt.prefab.fx.EmitterParam;

#if editor
import hide.prefab.HideProps;
using hrt.tools.GraphicsTools;
#end

using Lambda;

enum SimulationSpace {
	Local;
	World;
}

enum ParticleScaling {
	Parent;
	None;
}

enum SortMode {
	Depth;
	Instance;
	None;
}

enum AlignMode {
	None;
	Screen;
	Axis;
    Speed;
	ScreenSpeed;
	AxisSpeed;
}

enum AlignLockAxis {
	X;
	Y;
	Z;
	ScreenZ;  // Screen-facing flat polygons rotating around Z
}

enum EmitShape {
	Cone;
	Sphere;
	Box;
	Cylinder;
	Dome;
	Point;
	Line;
}

enum Orientation {
	Forward;
	Normal;
	Speed;
	Random;
}

enum EmitType {
	Infinity;
	Duration;
	Burst;
	BurstDuration;
}

enum SubEmitterKind {
	SpawnOnDeath;
	Follow;
}

enum ParticleColorMode {
	None;
	Colors;
	Gradient;
}

typedef PartArray = #if (hl_ver >= version("1.14.0")) hl.CArray<ParticleInstance> #else Array<ParticleInstance> #end;
// a struct is boxed at each write in an Array (or a haxe.ds.Vector), not in a NativeArray
typedef TrailRefs = #if hl hl.NativeArray<hrt.prefab.l3d.Trails.TrailHead> #else Array<hrt.prefab.l3d.Trails.TrailHead> #end;
typedef MatArray = #if (hl_ver >= version("1.14.0")) hl.CArray<SMatrix3x4> #else Array<SMatrix3x4> #end;
typedef Single = #if (hl_ver >= version("1.13.0")) hl.F32 #else Float #end;

@:publicFields @:struct
class ParticleInstance {
	// use indices to avoid pointers and GC scans
	var prev : Int;
	var next : Int;

	var x : Single;
	var y : Single;
	var z : Single;
	var scaleX : Single;
	var scaleY : Single;
	var scaleZ : Single;

	#if (hl_ver >= version("1.13.0"))
	@:packed var speedAccumulation(default, never) : SVector3;
	@:packed var rotationAccumulation(default, never) : SVector3;
	@:packed var qRot(default, never) : SVector4;
	@:packed var emitOrientation(default, never) : SVector4;  // rotation at emission
	#else
	var speedAccumulation(default, never) = new SVector3();
	var rotationAccumulation(default, never) = new SVector3();
	var qRot(default, never) = new SVector4();
	var emitOrientation(default, never) = new SVector4();
	#end

	var idx : Int;
	var life : Single;
	var lifeTime : Single;
	var random : Single;
	var distToCam : Single;
	var startTime : Single;
	var startFrame : hxd.impl.UInt16;

	inline static var REMOVED_IDX : Int = -1;
	inline static var NONE : Int = -1;

	function new() { }

	function load(p: ParticleInstance) {
		x = p.x;
		y = p.y;
		z = p.z;
		scaleX = p.scaleX;
		scaleY = p.scaleY;
		scaleZ = p.scaleZ;

		speedAccumulation.load(p.speedAccumulation.toVector());
		rotationAccumulation.load(p.rotationAccumulation.toVector());
		qRot.load(p.qRot.toVector());
		emitOrientation.load(p.emitOrientation.toVector());

		idx = p.idx;
		startFrame = p.startFrame;
		life = p.life;
		lifeTime = p.lifeTime;
		random = p.random;
		distToCam = p.distToCam;
		startTime = p.startTime;
		prev = p.prev;
		next = p.next;
	}

	function init(idx: Int, emitter: EmitterObject) {
		x = 0.0;
		y = 0.0;
		z = 0.0;
		scaleX = 1.0;
		scaleY = 1.0;
		scaleZ = 1.0;

		if(this.idx != REMOVED_IDX) emitter.error();
		this.idx = idx;
		speedAccumulation.load(new h3d.Vector());
		rotationAccumulation.load(new h3d.Vector());
		life = 0;
		lifeTime = 0;
		startFrame = 0;
		random = emitter.random.rand();
	}

	inline function add( v1 : h3d.Vector, v2 : h3d.Vector4 ) {
		v1.x += v2.x;
		v1.y += v2.y;
		v1.z += v2.z;
	}

	inline function sub( v1 : h3d.Vector, v2 : h3d.Vector4 ) {
		v1.x -= v2.x;
		v1.y -= v2.y;
		v1.z -= v2.z;
	}

	inline function cross( v1 : h3d.Vector, v2 : h3d.Vector ) {
		v1.x -= v1.y * v2.z - v1.z * v2.y;
		v1.y -= v1.z * v2.x - v1.x * v2.z;
		v1.z -= v1.x * v2.y - v1.y * v2.x;
	}

	inline function getPosition() { return new h3d.Vector(x,y,z); }
	inline function setPosition(x, y, z) {
		this.x = x;
		this.y = y;
		this.z = z;
	}

	inline function setScale( x, y, z ) {
		scaleX = x;
		scaleY = y;
		scaleZ = z;
	}

	function updateAbsPos(emitter: EmitterObject, out: SMatrix3x4) {
		var prefab = emitter.prefab;
		var v = new h3d.Vector4();
		static var absPos = new h3d.Matrix();
		static var localMat = new h3d.Matrix();

		switch( prefab.alignMode ) {
			case Screen|Axis:
				if ( prefab.followRotation ) {
					inline qRot.toQuat().toMatrix(absPos);
					absPos.multiply(emitter.screenRot, absPos);
				} else
					absPos.load(emitter.screenRot);
			case ScreenSpeed:
				// qRot X axis is the speed direction (see update()), projected on the screen plane
				var n = emitter.screenRot.up();
				var dir = qRot.toQuat().getDirection();
				dir = dir - n * dir.dot(n);
				if( dir.lengthSq() < 1e-8 )
					absPos.load(emitter.screenRot);
				else
					h3d.Matrix.lookAtXInline(dir, n, absPos);
			case AxisSpeed:
				var dir = qRot.toQuat().getDirection();
				h3d.Matrix.lookAtXInline(dir, emitter.screenRot.up(), absPos);
			default:
				inline qRot.toQuat().toMatrix(absPos);
		}

		var sx = scaleX;
		var sy = scaleY;
		var sz = scaleZ;

		absPos._11 *= sx;
		absPos._12 *= sx;
		absPos._13 *= sx;
		absPos._21 *= sy;
		absPos._22 *= sy;
		absPos._23 *= sy;
		absPos._31 *= sz;
		absPos._32 *= sz;
		absPos._33 *= sz;

		var t = hxd.Math.clamp(life / lifeTime, 0.0, 1.0);

		var evaluator = emitter.evaluator;

		// Offset in particle orientation, affects actual position (subemitters, trails)
		var pos = new h3d.Vector(x, y, z);
		if(evaluator.getPartOffset(idx, t, v)) {
			var o = new h3d.Vector(v.x, v.y, v.z);
			if(emitter.baseEmitMat != null)
				o.transform3x3(emitter.baseEmitMat);
			o.x *= sx;
			o.y *= sy;
			o.z *= sz;
			static var rot = new h3d.Matrix();
			inline qRot.toQuat().toMatrix(rot);
			o.transform3x3(rot);
			pos.x += o.x;
			pos.y += o.y;
			pos.z += o.z;
		}
		absPos.setPosition(pos);
		absPos.multiply3x4inline(absPos, emitter.parentTransform);

		// Scale
		evaluator.getPartStretch(idx, t, v);
		v.scale3(evaluator.getPartScale(idx, t));
		v.scale3(emitter.curScaleMultiplier);
		localMat.initScale(v.x, v.y, v.z);


		// Pivot
		if(evaluator.getPartPivot(idx, t, v)) {
			localMat.tx = v.x * localMat._11;
			localMat.ty = v.y * localMat._22;
			localMat.tz = v.z * localMat._33;
		}

		// Rotation
		var hasRotation = evaluator.getPartRotation(idx, t, v);
		if(evaluator.partRotationSpeed != VZero) {
			v.x += rotationAccumulation.x;
			v.y += rotationAccumulation.y;
			v.z += rotationAccumulation.z;
			hasRotation = true;
		}
		if(hasRotation) {
			v.scale3(Math.PI / 180.0);
			if(v.x == 0 && v.y == 0)  // optim: most rotations are around Z only, >2x faster
				EmitterHelper.rotateZ(localMat, v.z);
			else
				localMat.rotate(v.x, v.y, v.z);
		}

		// Screen offset, in the frame of the alignment
		if(evaluator.getPartScreenOffset(idx, t, v)) {
			localMat.tx += v.x;
			localMat.ty += v.y;
			localMat.tz += v.z;
		}

		if(emitter.baseEmitMat != null)
			localMat.multiply(emitter.baseEmitMat, localMat);

		absPos.multiply(localMat, absPos);
		out.load(absPos);
	}

	function update(emitter : EmitterObject, dt : Float, absPos : SMatrix3x4) {
		var v = new h3d.Vector4();

		var t = hxd.Math.clamp(life / lifeTime, 0.0, 1.0);
		var speed = new h3d.Vector();
		speed.set(0,0,0);

		var prefab = emitter.prefab;
		var evaluator = emitter.evaluator;
		var speedAccumulation = this.speedAccumulation.toVector();

		if( life == 0 ) {
			// local speed
			evaluator.getStartSpeed(idx, emitter.curTime, v);
			emitOrientation.rotate(v);
			add(speedAccumulation, v);
			// world speed
			evaluator.getStartWorldSpeed(idx, emitter.curTime, v);
			v.transform3x3(emitter.invTransform);
			add(speedAccumulation, v);
		}

		if(evaluator.getPartAcceleration(idx, t, v)) {
			v.scale3(dt);
			emitOrientation.rotate(v);
			add(speedAccumulation, v);
		}

		if(evaluator.getPartWorldAcceleration(idx, t, v)) {
			v.scale3(dt);
			if(prefab.simulationSpace == Local)
				v.transform3x3(emitter.invTransform);
			add(speedAccumulation, v);
		}

		speed.x += speedAccumulation.x;
		speed.y += speedAccumulation.y;
		speed.z += speedAccumulation.z;

		if(evaluator.getPartSpeed(idx, t, v)) {
			emitOrientation.rotate(v);
			add(speed, v);
		}

		if (evaluator.partDampen != VZero) {
			var dampen = evaluator.getPartDampen(idx, t);
			var scale = Math.exp(dampen* -dt);
			speedAccumulation.scale(scale);
		}

		if(evaluator.getPartWorldSpeed(idx, t, v)) {
			if(prefab.simulationSpace == Local)
				v.transform3x3(emitter.invTransform);
			add(speed, v);
		}

		if (evaluator.partMaxSpeed != VZero) {
			var maxVel = evaluator.getPartMaxSpeed(idx, t);
			var curVelSq = speed.lengthSq();
			if (maxVel * maxVel < curVelSq) {
				speed.normalize();
				speed.scale(maxVel);
			}
		}

		if(prefab.simulationSpace == World) {
			speed.x *= emitter.worldScale.x;
			speed.y *= emitter.worldScale.y;
			speed.z *= emitter.worldScale.z;
		}

		if (evaluator.partStretchVelocity != VZero) {
			var s = evaluator.getPartStretchVelocity(idx, t);
			var sx = hxd.Math.abs(speed.x * absPos._11 + speed.y * absPos._12 + speed.z * absPos._13);
			sx = hxd.Math.min(sx, 0.25);

			absPos._11 *= s * sx;
			absPos._12 *= s * sx;
			absPos._13 *= s * sx;
			absPos._21 *= s * 1.0/sx;
			absPos._22 *= s * 1.0/sx;
			absPos._23 *= s * 1.0/sx;
			absPos._31 *= s * 1.0/sx;
			absPos._32 *= s * 1.0/sx;
			absPos._33 *= s * 1.0/sx;
		}

		x += speed.x * dt;
		y += speed.y * dt;
		z += speed.z * dt;

		if(evaluator.getPartOrbitSpeed(idx, t, v)) {

			var factorOverTime = emitter.curOrbitSpeedMultiplier;
			v.scale3(factorOverTime * (Math.PI / 180.0));

			static var rot = new h3d.Matrix();
			rot.initRotation(v.x * dt, v.y * dt, v.z * dt);

			// Rotate in emitter space and convert back to particle space
			var prevPos = getPosition();
			var pos = prevPos.clone();
			pos.transform(emitter.orbitToEmitter);
			pos.transform3x3(rot);
			pos.transform(emitter.orbitFromEmitter);
			x = pos.x;
			y = pos.y;
			z = pos.z;

			// Take transform into account into local speed
			var delta = getPosition().sub(prevPos);
			delta.scale(1 / dt);
			speed.x += delta.x;
			speed.y += delta.y;
			speed.z += delta.z;
		}

		if(evaluator.partRotationSpeed != VZero) {
			evaluator.getPartRotationSpeed(idx, t, v);
			rotationAccumulation.x += v.x * dt;
			rotationAccumulation.y += v.y * dt;
			rotationAccumulation.z += v.z * dt;
		}

		if(prefab.useCollision) {
			var plane = emitter.collisionPlane;
			var dist = plane.distance(getPosition());
			if(dist < 0) {
				var k = prefab.killOnCollision;
				if(k > 0 && (k >= 1 || emitter.random.rand() < k))
					life = lifeTime;
				var n = plane.getNormal();
				var vn = speedAccumulation.dot(n);
				var e = vn < 0 ? 1 + prefab.elasticity : 1;
				if(vn < 0) {
					speedAccumulation.x -= n.x * vn * e;
					speedAccumulation.y -= n.y * vn * e;
					speedAccumulation.z -= n.z * vn * e;
				}
				x -= n.x * dist * e;
				y -= n.y * dist * e;
				z -= n.z * dist * e;
			}
		}

		this.speedAccumulation.load(speedAccumulation);


		if((prefab.emitOrientation == Speed || prefab.alignMode == Speed || prefab.alignMode == ScreenSpeed || prefab.alignMode == AxisSpeed) && speed.lengthSq() > 0.01) {
			var q = qRot.toQuat();
			inline q.initDirection(speed);
			this.qRot.loadQuat(q);
		}
	}
}

@:build(hrt.prefab.fx.EmitterMacros.buildEvaluator("hrt.prefab.fx.Emitter"))
class EmitterEvaluator extends Evaluator {}

@:access(hrt.prefab.Prefab)
@:allow(hrt.prefab.fx.ParticleInstance)
@:allow(hrt.prefab.fx.Emitter)
class EmitterObject extends h3d.scene.Object {

	public var prefab : Emitter;

	// Game overrides
	public var emitScale : Float = 1.0;
	public var lifeTimeScale : Float = 1.0;

	public var particles : PartArray;
	public var particlesCount : Int;
	public var listHead : Int = ParticleInstance.NONE;
	var partSize : Int;
	
	// particle buffers recycled between emitters, by power of 2 size
	static var partPool : Map<Int, Array<PartArray>> = [];
	// store temp transforms outside ParticleInstance (between updateParticles and updateMeshBatch), for smaller partPool
	static var partAbsPos : MatArray;
	static var partAbsPosSize = 0;

	// rare per-particle refs, outside of ParticleInstance to avoid GC scans
	var partTrails : TrailRefs;  // as long as `particles`, null until the first trail
	var partSubEmitters : Array<Array<EmitterObject>>;  // Follow sub-emitters
	
	public var batch : h3d.scene.MeshBatch;
	public var paramAnims : Array<BaseFX.ParamAnimation>;

	public var isSubEmitter : Bool = false;
	public var relativeScenePosition : Bool = false;
	public var parentEmitter : EmitterObject = null;
	public var enable : Bool;

	public var scene : h3d.scene.Scene;

	public var catchupSpeed = 4; // Use larger ticks when catching-up to save calculations
	var burstTime = 0.0; // Separate from curTime, which can jump
	#if !editor
	public var maxCatchupWindow = 0.5; // How many seconds max to simulate when catching up
	#end

	#if editor
	public var debugGraphics: h3d.scene.Graphics;
	public var debugShape : h3d.scene.Object;

	override function getMaterials( ?a : Array<h3d.mat.Material>, recursive = true ) {
		if( a == null ) a = [];
		if( recursive ) {
			for( o in children )
				if( o != debugShape )
					o.getMaterials(a);
		}
		return a;
	}
	#end

	public var parentNonEmitter : h3d.scene.Object;

	// made from the children of the prefab
	public var particleTemplate : hrt.prefab.Object3D;
	public var subEmitterTemplates : Array<Emitter>;
	public var orphanSubEmitters : Array<EmitterObject>;
	public var trails : hrt.prefab.l3d.Trails.TrailObj;
	public var trailsTemplate : hrt.prefab.l3d.Trails;

	// Ground Collision
	var collisionPlane : h3d.col.Plane;

	public var invTransform = new h3d.Matrix();
	public var screenRot = new h3d.Matrix();
	public var worldScale = new h3d.Vector(1,1,1);

	public dynamic function postParticleUpdate(particle: ParticleInstance, dt: Float) {

	}

	var random: hxd.Rand;
	var randomSeed = 0;
	var subEmitterSeed = 0;
	var emitCount = 0;
	var emitTarget = 0.0;
	var totalBurstCount = 0;
	var nextBurstTime = 0.0;
	var curTime = 0.0;
	var curScaleMultiplier = 1.0;
	var curOrbitSpeedMultiplier = 1.0;
	
	public var evaluator : EmitterEvaluator;

	var numInstances = 0;
	var baseEmitterShader : hrt.shader.BaseEmitter = null;
	var animatedTextureShader : h3d.shader.AnimatedTexture = null;

	var parentTransform = new h3d.Matrix();
	var orbitToEmitter = new h3d.Matrix();
	var orbitFromEmitter = new h3d.Matrix();
	var baseEmitMat : h3d.Matrix;
	var meshTransform = new h3d.Matrix();

	public function new(?parent) {
		super(parent);
		randomSeed = Std.random(0xFFFFFF);
		random = new hxd.Rand(randomSeed);

		#if editor
		debugGraphics = new h3d.scene.Graphics(this.getScene());
		debugGraphics.material.mainPass.setPassName("afterTonemapping");
		#end
	}

	function makeSubEmitter( template : Emitter, parent : h3d.scene.Object ) : EmitterObject {
		var sh = new hrt.prefab.ContextShared(parent, true);
		sh.cloneShaders = true;
		var inst : Emitter = @:privateAccess template.make(sh);
		var emitter : EmitterObject = cast inst.local3d;
		emitter.isSubEmitter = true;
		emitter.parentEmitter = this;
		emitter.setRandSeed(randomSeed + (subEmitterSeed++));
		return emitter;
	}

	override function onAdd() {
		super.onAdd();
		scene = getScene();
	}

	override function onParentChanged() {
		super.onParentChanged();
		scene = getScene();
	}

	function init(prefab: Emitter) {
		this.prefab = prefab;
		var anim = hrt.prefab.fx.FX.FXAnimation.getParent(this);
		if(anim != null)
			evaluator.parameters = @:privateAccess anim.evaluator.parameters;

		updateParentNonEmitter();

		if( batch != null )
			batch.remove();

		baseEmitMat = null;
		meshTransform.identity();
		var meshPrimitive : h3d.prim.MeshPrimitive = null;
		var meshMaterial : h3d.mat.Material = null;
		if (particleTemplate != null) {
			baseEmitMat = particleTemplate.getTransform();

			var empty3d = new h3d.scene.Object();
			var clone = particleTemplate.clone(new hrt.prefab.ContextShared(empty3d));
			#if editor
			clone.setEditor(prefab.shared.editor, prefab.shared.scene);
			#end
			@:privateAccess clone.makeInstance();
			var loc3d = Object3D.getLocal3d(clone);

			var mesh = Std.downcast(loc3d, h3d.scene.Mesh);
			if( mesh == null ) {
				for( i in 0...loc3d.numChildren ) {
					mesh = Std.downcast(loc3d.getChildAt(i), h3d.scene.Mesh);
					if( mesh != null ) {
						break;
					}
				}
			}

			if (mesh != null) {
				meshPrimitive = Std.downcast(mesh.primitive, h3d.prim.MeshPrimitive);
				meshMaterial = mesh.material;
				var absPos = mesh.getAbsPos();
				static var invEmitMat = new h3d.Matrix();
				invEmitMat.initInverse(baseEmitMat);
				meshTransform.multiply(absPos, invEmitMat);
				if (prefab.applyMeshTransform)
					baseEmitMat.load(absPos);
				mesh.remove();
			}

			empty3d.remove();

			if(baseEmitMat.isIdentityEpsilon(0.01))
				baseEmitMat = null;
		}

		if (meshPrimitive == null ) {
			var shape : Shape = Quad;
			var cache = Polygon.getPrimCache();
			meshPrimitive = cache.get(shape);
			if(meshPrimitive == null) {
				var prim = Polygon.createPrimitive(shape);
				prim.incref();
				cache.set(shape, prim);
				meshPrimitive = prim;
			}
		}

		if(meshPrimitive != null ) {

			batch = new h3d.scene.MeshBatch(meshPrimitive, meshMaterial, null);
			addChildAt(batch, 0);
			batch.name = "emitter";
			batch.calcBounds = false;

			// like findAll() but skips sub-emitters and Trails
			function findRec<T:Prefab>( p : Prefab, cl : Class<T>, ?out : Array<T> ) : Array<T> {
				if( out == null ) out = [];
				for( c in p.children ) {
					if( Std.isOfType(c, Emitter) || Std.isOfType(c, hrt.prefab.l3d.Trails) )
						continue;
					var v = c.to(cl);
					if( v != null && checkEnabled(v) )
						out.push(v);
					findRec(c, cl, out);
				}
				return out;
			}

			// Setup mats
			var materials = findRec(prefab, hrt.prefab.Material);
			for( mat in materials )
				@:privateAccess mat.makeInstance();

			// Setup shaders
			var anims = @:privateAccess prefab.animData;
			var reuseAnims = #if (editor || editor_hl) false #else anims != null #end; // in the editor, the shaders may have been edited
			if( !reuseAnims )
				@:privateAccess prefab.animData = anims = hrt.prefab.fx.BaseFX.AnimData.ofShaders(findRec(prefab, hrt.prefab.Shader), true);
			paramAnims = anims.bindShaders(evaluator, batch);

			// Animated textures animations
			var frameCount = prefab.frameCount == 0 ? prefab.frameDivisionX * prefab.frameDivisionY : prefab.frameCount;
			if( frameCount > 1 && prefab.spriteSheet != null ) {
				var tex = hxd.res.Loader.currentInstance.load(prefab.spriteSheet).toTexture();
				var meanLifeTime = evaluator.getMean(evaluator.lifeTime, 0);
				animatedTextureShader = new h3d.shader.AnimatedTexture(tex, prefab.frameDivisionX, prefab.frameDivisionY, frameCount, frameCount * prefab.animationCycles / meanLifeTime);
				animatedTextureShader.useSourceUVs = prefab.animationUseSourceUVs;
				animatedTextureShader.startTime = @:privateAccess scene?.renderer.ctx.globalTime ?? 0.0;
				animatedTextureShader.loop = prefab.animationLoop;
				animatedTextureShader.blendBetweenFrames = prefab.animationBlendBetweenFrames;
				animatedTextureShader.setPriority(1);
				batch.material.mainPass.addShader(animatedTextureShader);
			}

			baseEmitterShader = new hrt.shader.BaseEmitter();
			baseEmitterShader.meshTransform.load(meshTransform);
			baseEmitterShader.meshTransformInverse.initInverse(meshTransform);
			batch.material.mainPass.addShader(baseEmitterShader);

			var s = baseEmitterShader;
			if( prefab.randomColorMode != ParticleColorMode.None ) {
				s.randomMode = prefab.randomColorMode;
				s.randomColor1.setColor(prefab.randomColor1);
				s.randomColor2.setColor(prefab.randomColor2);
				if( prefab.randomColorMode == ParticleColorMode.Gradient )
					s.randomGradient = hrt.impl.Gradient.textureFromData(prefab.randomGradient, false);
			}
			if( prefab.fadeColorMode != ParticleColorMode.None ) {
				s.fadeMode = prefab.fadeColorMode;
				s.fadeColor1.setColor(prefab.fadeColor1);
				s.fadeColor2.setColor(prefab.fadeColor2);
				if( prefab.fadeColorMode == ParticleColorMode.Gradient )
					s.fadeGradient = hrt.impl.Gradient.textureFromData(prefab.fadeGradient, false);
			}
			if( prefab.fadeIn > 0 || prefab.fadeOut > 0 ) {
				s.alphaFade = true;
				s.fadeIn = prefab.fadeIn;
				s.fadeOut = prefab.fadeOut;
			}

		}

		// Dispose previous particles
		if(particles != null) {
			for(i in 0...particlesCount) {
				clearInstance(i);
			}
			disposeParticles();
		}

		if(trails != null && trails.numTrails != prefab.maxCount) {
			trails.remove();
			trails = null;
		}

		particlesCount = prefab.maxCount;
		reset();
	}

	public static function checkEnabled(prefab: Prefab) {
		#if editor
		if (prefab.shared.editor?.isHidden(prefab) == true)
			return false;
		#end
		return prefab.enabled;
	}

	override function onRemove() {
		if (orphanSubEmitters != null) {
			for (sub in orphanSubEmitters) {
				sub.remove();
			}
			orphanSubEmitters = null;
		}

		for (i in 0...numInstances) {
			clearInstance(i);
		}
		numInstances = 0;
		listHead = ParticleInstance.NONE;
		if(particles != null)
			disposeParticles();

		#if editor
		debugGraphics.remove();
		#end

		scene = null;
		super.onRemove();
	}


	public function softReset() {
		totalBurstCount = 0;
		nextBurstTime = 0;
		burstTime = 0;
		enable = true;
	}

	public function reset() {
		softReset();
		random.init(randomSeed);
		numInstances = 0;
		curTime = -prefab.delay;
		warmUpDone = false;
		emitCount = 0;
		emitTarget = 0;
		listHead = ParticleInstance.NONE;

		if(particles != null) {
			for(i in 0...particlesCount) {
				clearInstance(i);
			}
		}

		if(orphanSubEmitters != null) {
			for( s in orphanSubEmitters )
				s.remove();
			orphanSubEmitters = null;
		}

		if (trails != null) {
			trails.reset();
		}
	}

	function error(?kind : String) {
		var path = name;
		var obj : h3d.scene.Object = this.parent;
		while (obj != null) {
			var name = (obj.name != null && obj.name.length > 0) ? obj.name : Type.getClassName(Type.getClass(obj));
			path = name + "/" + path;
			obj = obj.parent;
		}
		trace('curTime: $curTime, numInstances: $numInstances, emitCount: $emitCount');
		var fx = hrt.prefab.fx.FX.FXAnimation.getParent(this);
		if(fx != null)
			trace("parent fx: " + fx.prefab.name);
		throw (kind != null ? kind : "emitter error") + ' ($path)';
	}

	#if emitter_check_list
	public var enableListCheck = false;
	inline function checkList() {
		if(enableListCheck)
			doCheckList();
	}

	function doCheckList() {
		var i = listHead;
		var tail = ParticleInstance.NONE;
		var count = 0;
		while(i != ParticleInstance.NONE) {
			++count;
			var p = particles[i];
			if(p.idx == ParticleInstance.REMOVED_IDX)
				error();
			if(p.next != ParticleInstance.NONE) {
				if(particles[p.next].prev != i) error();
				i = p.next;
			}
			else {
				tail = i;
				break;
			}
		}
		if(count != numInstances) error();
		i = tail;
		count = 0;
		while(i != ParticleInstance.NONE) {
			++count;
			i = particles[i].prev;
		}
		if(count != numInstances) error();
	}
	#else
	inline function checkList() { }
	#end

	function allocParticles() {
		var size = hxd.Math.nextPOT(particlesCount);
		var free = partPool.get(size);
		particles = free != null && free.length > 0 ? free.pop() : #if (hl_ver >= version("1.14.0")) hl.CArray.alloc(ParticleInstance, size) #else [for(i in 0...size) new ParticleInstance()] #end;
		partSize = size;
		for(i in 0...particlesCount)
			particles[i].idx = ParticleInstance.REMOVED_IDX;
	}

	function allocAbsPos() {
		if(particlesCount <= partAbsPosSize)
			return;
		var size = hxd.Math.nextPOT(hxd.Math.imax(particlesCount, 256));
		partAbsPos = #if (hl_ver >= version("1.14.0")) hl.CArray.alloc(SMatrix3x4, size) #else [for(i in 0...size) new SMatrix3x4()] #end;
		partAbsPosSize = size;
	}

	function disposeParticles() {
		var free = partPool.get(partSize);
		if(free == null)
			partPool.set(partSize, free = []);
		free.push(particles);
		particles = null;
		partTrails = null;  // its slots are cleared
	}

	function allocInstance() {
		if(numInstances >= prefab.maxCount) error("allocInstance");
		if(particles == null)
			allocParticles();
		var slot = numInstances++;
		var p = particles[slot];
		p.init(Evaluator.particleSeed(random), this);
		p.prev = ParticleInstance.NONE;
		p.next = listHead;
		if(listHead != ParticleInstance.NONE)
			particles[listHead].prev = slot;
		listHead = slot;
		if (trails != null) {
			if(partTrails == null) partTrails = #if hl new hl.NativeArray(partSize) #else [] #end;
			partTrails[slot] = trails.allocTrail();
		}
		checkList();
		return slot;
	}

	// releases what the particle of `slot` holds: its Follow sub-emitters go to this emitter until they end
	function clearInstance(slot: Int) {
		var subs = partSubEmitters != null ? partSubEmitters[slot] : null;
		if (subs != null) {
			if(orphanSubEmitters == null) orphanSubEmitters = [];
			for (sub in subs) {
				orphanSubEmitters.push(sub);
				sub.enable = false;
			}
			partSubEmitters[slot] = null;
		}
		var trail = partTrails != null ? partTrails[slot] : null;
		if (trail != null) {
			if (trails != null)
				@:privateAccess trails.disposeTrail(trail);
			partTrails[slot] = null;
		}
		particles[slot].idx = ParticleInstance.REMOVED_IDX;
	}

	function disposeInstance(idx: Int) {
		checkList();
		if(numInstances <= 0)
			error("dispose");
		--numInstances;

		// stitch list after remove
		var o = particles[idx];

		if(o.idx == ParticleInstance.REMOVED_IDX) error("double dispose");

		// Transfer remaining subemitter to this emitter array
		clearInstance(idx);

		var prev = o.prev;
		var next = o.next;
		if(prev != ParticleInstance.NONE) {
			if(particles[prev].next == next) error();
			particles[prev].next = next;
		}
		else {
			if(listHead != idx) error();
			if(listHead == next) error();
			listHead = next;
		}
		if(next != ParticleInstance.NONE) {
			if(particles[next].prev == prev) error();
			particles[next].prev = prev;
		}

		// remove swap
		var last = numInstances;
		if(idx < last) {
			var swap = particles[last];
			if(swap.idx == ParticleInstance.REMOVED_IDX) error();
			o.load(swap);
			swap.idx = ParticleInstance.REMOVED_IDX;
			if(o.prev != ParticleInstance.NONE)
				particles[o.prev].next = idx;
			if(o.next != ParticleInstance.NONE)
				particles[o.next].prev = idx;
			if(listHead == last)
				listHead = idx;
			if(partTrails != null) {
				partTrails[idx] = partTrails[last];
				partTrails[last] = null;
			}
			if(partSubEmitters != null) {
				partSubEmitters[idx] = partSubEmitters[last];
				partSubEmitters[last] = null;
			}
		}

		checkList();
		return idx;
	}

	function doEmit( count : Int ) {
		if( count == 0 )
			return;

		// the values are not made yet
		if( evaluator == null )
			return;

		@:privateAccess var globalTime = scene?.renderer.ctx.globalTime ?? curTime;

		if (count > 0) {

			if (trailsTemplate != null && trails == null) {
				trails = trailsTemplate.create(this, prefab.maxCount);
				trailsTemplate.local3d = trails;
				trails.autoTrackPosition = false;
				for( mat in trailsTemplate.findAll(hrt.prefab.Material, checkEnabled) )
					@:privateAccess mat.makeInstance();
				for( shader in trailsTemplate.findAll(hrt.prefab.Shader, checkEnabled) )
					@:privateAccess shader.makeInstance();
			}

			static var emitterQuat = new h3d.Quat();
			static var mat = new h3d.Matrix();
			static var invParent = new h3d.Matrix();
			switch( prefab.simulationSpace ) {
				case Local:
					var parentPos = parentNonEmitter.getAbsPos();
					invParent.initInverse(parentPos);
					mat.multiply(getAbsPos(), invParent);
					if( prefab.particleScaling == None ) {
						// the particles are not scaled by the parent, their positions still are
						var s = parentPos.getScale();
						mat.scale(s.x, s.y, s.z);
					}
					emitterQuat.load(getRotationQuat());
				case World:
					mat.load(getAbsPos());
					var s = mat.getScale();
					mat.prependScale(1.0/s.x, 1.0/s.y, 1.0/s.z);
					emitterQuat.initRotateMatrix(mat);
					emitterQuat.normalize();
			}
			var frameCount = prefab.frameCount == 0 ? prefab.frameDivisionX * prefab.frameDivisionY : prefab.frameCount;
			for( i in 0...count ) {
				var offset = new h3d.Vector();
				static var orient = new h3d.Quat();

				var slot = allocInstance();
				var part = particles[slot];
				part.startTime = globalTime;
				part.lifeTime = hxd.Math.max(0.01, evaluator.getLifeTime(part.idx, curTime) * lifeTimeScale);

				orient.identity();
				var dir = new h3d.Vector();
				var hasDir = false;

				switch( prefab.emitShape ) {
					case Box:
						offset.set(random.srand(0.5), random.srand(0.5), random.srand(0.5));
						if( prefab.emitSurface ) {
							var max = Math.max(Math.max(Math.abs(offset.x), Math.abs(offset.y)), Math.abs(offset.z));
							offset.scale(0.5 / max);
						}
						if( prefab.emitOrientation == Normal ) {
							dir.load(offset);
							hasDir = true;
						}
					case Cylinder:
						var z = random.rand();
						var dx = 0.0, dy = 0.0;
						var shapeAngle = hxd.Math.degToRad(evaluator.getEmitAngle(curTime)) / 2.0;
						var a = random.srand(shapeAngle);
						if(prefab.emitSurface) {
							dx = Math.cos(a)*(prefab.emitRad2*z + prefab.emitRad1*(1.0-z));
							dy = Math.sin(a)*(prefab.emitRad2*z + prefab.emitRad1*(1.0-z));
						}
						else {
							dx = Math.cos(a)*(prefab.emitRad2*z + prefab.emitRad1*(1.0-z))*random.rand();
							dy = Math.sin(a)*(prefab.emitRad2*z + prefab.emitRad1*(1.0-z))*random.rand();
						}
						offset.set(dx * 0.5, dy * 0.5, z - 0.5);
						if( prefab.emitOrientation == Normal )
							orient.initRotation(0, 0, hxd.Math.atan2(dy, dx));
					case Sphere:
						do {
							offset.x = random.srand(1.0);
							offset.y = random.srand(1.0);
							offset.z = random.srand(1.0);
						}
						while( offset.lengthSq() > 1.0 );
						if( prefab.emitSurface )
							offset.normalize();
						offset.scale(0.5);
						if( prefab.emitOrientation == Normal ) {
							dir.load(offset);
							hasDir = true;
						}
					case Dome:
						var zMin = 1.0 - 2.0 * hxd.Math.clamp(prefab.emitDomeHeight, 0, 1);
						if( prefab.emitSurface ) {
							var z = zMin + (1.0 - zMin) * random.rand();
							var r = Math.sqrt(1.0 - z * z);
							var a = random.rand() * Math.PI * 2;
							offset.set(Math.cos(a) * r, Math.sin(a) * r, z);
						}
						else {
							var r = zMin > 0 ? Math.sqrt(1.0 - zMin * zMin) : 1.0;
							do {
								offset.x = random.srand(r);
								offset.y = random.srand(r);
								offset.z = zMin + (1.0 - zMin) * random.rand();
							}
							while( offset.lengthSq() > 1.0 );
						}
						if( prefab.emitDomeFlip )
							offset.z = -offset.z;
						offset.scale(0.5);
						if( prefab.emitOrientation == Normal ) {
							dir.load(offset);
							hasDir = true;
						}
					case Point:
						offset.set(0, 0, 0);
						if( prefab.emitOrientation == Normal ) {
							do {
								dir.x = random.srand(1.0);
								dir.y = random.srand(1.0);
								dir.z = random.srand(1.0);
							}
							while( dir.lengthSq() > 1.0 || dir.lengthSq() < 1e-6 );
							hasDir = true;
						}
					case Line:
						offset.set(random.srand(0.5), 0, 0);
						if( prefab.emitOrientation == Normal ) {
							var a = random.rand() * Math.PI * 2;
							dir.set(0, Math.cos(a), Math.sin(a));
							hasDir = true;
						}
					case Cone:
						offset.set(0, 0, 0);
						var theta = random.rand() * Math.PI * 2;
						var shapeAngle = hxd.Math.degToRad(evaluator.getEmitAngle(curTime)) / 2.0;
						var phi = shapeAngle * random.rand();
						dir.x = Math.cos(phi) * scaleX;
						dir.y = Math.sin(phi) * Math.sin(theta) * scaleY;
						dir.z = Math.sin(phi) * Math.cos(theta) * scaleZ;
						dir.normalize();
						hasDir = true;
				}
				if( hasDir )
					inline orient.initDirection(dir);

				if( prefab.emitOrientation == Random )
					orient.initRotation(random.srand(Math.PI), random.srand(Math.PI), random.srand(Math.PI));

				switch( prefab.simulationSpace ) {
					case Local:
						offset.transform(mat);
						part.setPosition(offset.x, offset.y, offset.z);
						orient.multiply(emitterQuat, orient);
						part.qRot.loadQuat(orient);
						part.emitOrientation.loadQuat(orient);
					case World:
						offset.transform(getAbsPos());
						if( relativeScenePosition )
							part.setPosition(offset.x - scene.x, offset.y - scene.y, offset.z - scene.z);
						else
							part.setPosition(offset.x, offset.y, offset.z);
						orient.multiply(emitterQuat, orient);
						part.qRot.loadQuat(orient);
						part.emitOrientation.loadQuat(orient);

						part.setScale(worldScale.x, worldScale.y, worldScale.z);
				}
				if(prefab.animationLoop)
					part.startFrame = random.random(frameCount);

				if (subEmitterTemplates != null) {
					for (template in subEmitterTemplates) {
						if (template.subEmitterKind != SubEmitterKind.Follow) {
							continue;
						}

						var emitter = makeSubEmitter(template, this);
						emitter.ignoreParentTransform = true;
						emitter.updateParentNonEmitter();
						if(partSubEmitters == null) partSubEmitters = [];
						var subs = partSubEmitters[slot];
						if (subs == null)
							partSubEmitters[slot] = subs = [];
						subs.push(emitter);
					}
				}
			}
		}

		emitCount += count;
	}

	function updateParentNonEmitter() {
		parentNonEmitter = parent;
		var parentEmitterTmp = parentEmitter;
		while (parentEmitterTmp != null) {
			parentNonEmitter = parentEmitterTmp.parent;
			parentEmitterTmp = parentEmitter.parentEmitter;
		}
	}

	inline function getBurstCount() {
		return EmitterHelper.getBurstCount(evaluator, evaluator.burstParticleCount, curTime, totalBurstCount, randomSeed);
	}

	inline function getRate() {
		return EmitterHelper.getRate(evaluator, evaluator.emitRate, curTime, prefab.emitRateChangeTime, randomSeed);
	}

	function advanceBursts( time : Float, emit : Bool ) : Int {
		var limitCount = prefab.emitType == Burst;
		var limitDuration = prefab.emitType == BurstDuration;
		var total = limitCount ? EmitterHelper.getBurstTotal(evaluator, evaluator.burstCount, randomSeed) : 0;
		while( !limitCount || totalBurstCount < total ) {
			var interval = EmitterHelper.getBurstInterval(evaluator, evaluator.burstInterval, nextBurstTime, totalBurstCount, randomSeed);
			if( interval <= 0 )
				break;
			var due = emit ? nextBurstTime <= time : nextBurstTime < time;
			var fitsDuration = !limitDuration || nextBurstTime + interval <= prefab.emitDuration;
			if( !due || !fitsDuration )
				break;
			if( emit )
				doEmit(hxd.Math.ceil(hxd.Math.min(prefab.maxCount - numInstances, getBurstCount())));
			totalBurstCount++;
			nextBurstTime += interval;
		}
		return total;
	}

	function tick( dt : Float, full=true) {
		if (scene == null)
			scene = getScene();

		#if editor
		debugGraphics.clear();
		#end

		// An orphan sub-emitter removes itself once done (stopped and no particle left)
		var isDone = !enable && (particles == null || numInstances <= 0);
		var orphans = isSubEmitter ? parentEmitter.orphanSubEmitters : null;
		if( isDone && orphans != null && orphans.remove(this) ) {
			remove();
			return;
		}

		curScaleMultiplier = evaluator.getScaleMultiplier(curTime);
		curOrbitSpeedMultiplier = evaluator.getOrbitSpeedMultiplier(curTime);

		if(orphanSubEmitters != null) {
			for( se in orphanSubEmitters ) {
				se.tick(dt);
				#if editor
				if (debugGraphics.visible) {
					debugGraphics.lineStyle(0,0x770077);
					debugGraphics.drawPointCross(se.x, se.y, se.z, 0.05);
				}
				#end
			}
		}

		if( evaluator == null )
			return;

		if( parentNonEmitter != null ) {
			if (prefab.particleScaling == None) {
				worldScale.set(1.0,1.0,1.0);
			}
			else {
				worldScale.load(parentNonEmitter.getAbsPos().getScale());
			}
			invTransform.load(parentNonEmitter.getInvPos());
		}

		if( enable && emitScale > 0. && curTime >= 0) {
			switch prefab.emitType {
				case Infinity:
					emitTarget += getRate() * emitScale * dt;
					var delta = hxd.Math.ceil(hxd.Math.min(prefab.maxCount - numInstances, emitTarget - emitCount));
					doEmit(delta);
					if( isSubEmitter && (parentEmitter == null || parentEmitter.parent == null) )
						enable = false;
				case Duration:
					if( curTime < prefab.emitDuration ) {
						emitTarget += getRate() * emitScale * dt;
						var delta = hxd.Math.ceil(hxd.Math.min(prefab.maxCount - numInstances, emitTarget - emitCount));
						doEmit(delta);
					}
					if( isSubEmitter && curTime >= prefab.emitDuration )
						enable = false;
				case BurstDuration:
					advanceBursts(burstTime, true);
					if( isSubEmitter && curTime > prefab.emitDuration )
						enable = false;
				case Burst:
					var total = advanceBursts(burstTime, true);
					if( isSubEmitter && totalBurstCount >= total )
						enable = false;

			}
		}

		if( full )
			updateAlignment();

		updateParticles(full, dt);

		if( full )
			updateMeshBatch();

		// tick sub-emitters after the mesh batch (they rewrite partAbsPos)
		if( partSubEmitters != null ) {
			for( i in 0...numInstances ) {
				var subs = partSubEmitters[i];
				if( subs != null )
					for( sub in subs )
						sub.tick(dt, true);
			}
		}

		curTime += dt;
		if( curTime > 0 )
			burstTime += dt;
	}

	function updateAlignment() {
		if(prefab.alignMode == Screen || prefab.alignMode == ScreenSpeed || prefab.alignMode == AxisSpeed) {
			var cam = scene?.camera;
			if (cam == null)
				return;
			static var invCam = new h3d.Matrix();
			invCam.initInverse(cam.mcam);

			if(prefab.simulationSpace == Local) {  // Compensate parent rotation
				static var invParent = new h3d.Matrix();
				invParent.load(parentNonEmitter.getAbsPos());
				var s = invParent.getScale();
				invParent.prependScale(1.0 / s.x, 1.0 / s.y, 1.0 / s.z);
				invParent.invert();
				invCam.multiply(invCam, invParent);
			}

			screenRot.initRotationAxis(new h3d.Vector(1,0,0),Math.PI);  // Flip Y axis so Y is pointing down
			screenRot.multiply(screenRot, invCam);
		}
		else if(prefab.alignMode == Axis) {
			var cam = scene?.camera;
			if (cam == null)
				return;
			var lockAxis = new h3d.Vector();
			var rightAxis = new h3d.Vector();
			var upAxis = new h3d.Vector();
			switch prefab.alignLockAxis {
				case X:
					lockAxis.set(1, 0, 0);
					rightAxis.set(0, 1, 0);
					upAxis.set(0, 0, 1);
				case Y:
					lockAxis.set(0, 1, 0);
					rightAxis.set(0, 0, 1);
					upAxis.set(1, 0, 0);
				case Z:
					lockAxis.set(0, 0, 1);
					rightAxis.set(1, 0, 0);
					upAxis.set(0, 1, 0);
				case ScreenZ:
					lockAxis.set(0, 0, 1);
					rightAxis.set(0, 1, 0);
					upAxis.set(-1, 0, 0);
			}
			var lookAtPos = new h3d.Vector();
			lookAtPos.load(cam.pos);

			if ( prefab.followRotation ) {
				var invAbsPos = getInvPos();
				lookAtPos.transform(invAbsPos);
			} else {
				var invParent = parentNonEmitter.getInvPos();
				lookAtPos.transform(invParent);
				lookAtPos.x -= x;
				lookAtPos.y -= y;
				lookAtPos.z -= z;
			}

			lookAtPos.x *= lockAxis.x != 0.0 ? 0.0 : 1.0;
			lookAtPos.y *= lockAxis.y != 0.0 ? 0.0 : 1.0;
			lookAtPos.z *= lockAxis.z != 0.0 ? 0.0 : 1.0;
			lookAtPos.normalize();

			var angle = hxd.Math.acos(rightAxis.dot(lookAtPos));
			if(upAxis.dot(lookAtPos) < 0)
				angle = -angle;

			screenRot.initRotationAxis(lockAxis, angle);
			if(prefab.alignLockAxis == ScreenZ) {
				var mat = new h3d.Matrix();
				mat.initRotationAxis(new h3d.Vector(1.0, 0.0, 0.0),-Math.PI/2);
				inline screenRot.multiply(mat, screenRot);
			}
		}
	}

	function depthSort() {
		checkList();
		listHead = EmitterHelper.depthSort(particles, listHead);
		checkList();
	}

	function updateMeshBatch() {
		if(batch == null) return;
		batch.begin(hxd.Math.nextPOT(prefab.maxCount));

		static var worldMat = new h3d.Matrix();
		inline function emit(i: Int) {
			var p = particles[i];
			if (p.life > p.lifeTime)
				return;
			inline worldMat.load(partAbsPos[i].toMatrix());
			batch.worldPosition = worldMat;
			for( anim in paramAnims ) {
				var t = hxd.Math.clamp(p.life / p.lifeTime, 0.0, 1.0);
				anim.setTime(t);
			}
			if( animatedTextureShader != null ){
				animatedTextureShader.startTime = p.startTime;
				animatedTextureShader.startFrame = p.startFrame;
			}

			baseEmitterShader.life = p.life;
			baseEmitterShader.lifeTime = p.lifeTime;
			baseEmitterShader.random = p.random;

			batch.emitInstance();
		}

		switch(prefab.sortMode) {
			case Depth, Instance:
				if(prefab.sortMode == Depth)
					depthSort();
				var i = listHead;
				while(i != ParticleInstance.NONE) {
					emit(i);
					i = particles[i].next;
				}
			case None:
				for(i in 0...numInstances)
					emit(i);
		}
	}

	function updateParticles(full: Bool, dt: Float) {
		if (scene == null)
			return;

		switch(prefab.simulationSpace){
			// Particles in Local are spawned next to emitter in the scene tree,
			// so emitter shape can be transformed (especially scaled) without affecting children
			case Local : parentTransform.load(parentNonEmitter.getAbsPos());
			case World : parentTransform.load(scene.getAbsPos());
			// Optim: set to null if identity to skip multiply in particle updates
		}

		if (prefab.particleScaling == None) {
			var scale = parentTransform.getScale();
			parentTransform.scale(1.0/scale.x, 1.0/scale.y, 1.0/scale.z);
		}

		if (prefab.useCollision) {
			var m = new h3d.Matrix();
			m.initInverse(parentTransform);
			m.multiply(parentNonEmitter.getAbsPos(), m);
			collisionPlane = h3d.col.Plane.Z();
			collisionPlane.transform(m);
			collisionPlane.normalize();
		}

		// Particle space <-> emitter space, for orbit speed
		if (evaluator.partOrbitSpeed != VZero) {
			orbitToEmitter.multiply(parentTransform, getInvPos());
			orbitFromEmitter.initInverse(orbitToEmitter);
		}

		var camPos = scene.camera.pos;

		allocAbsPos();
		checkList();
		var i = 0;
		while(i < numInstances) {
			var p = particles[i];
			var trail = partTrails != null ? partTrails[i] : null;
			if(p.life > p.lifeTime) {
				if (trails != null && trail != null && trail.numPoints > 0) {
					// trail still fading out, keep particle slot alive until all points expire
					trails.updateTrail(trail, dt, trail.x, trail.y, trail.z);
					++i;
				} else {
					// SUB EMITTER
					if( subEmitterTemplates != null ) {
						for (template in subEmitterTemplates) {
							if (template.subEmitterKind != SubEmitterKind.SpawnOnDeath) {
								continue;
							}
							var emitter = makeSubEmitter(template, scene);
							p.updateAbsPos(this, partAbsPos[i]);
							var pos = partAbsPos[i].getPosition();
							emitter.setPosition(pos.x - scene.x, pos.y - scene.y, pos.z - scene.z);
							if(orphanSubEmitters == null) orphanSubEmitters = [];
							orphanSubEmitters.push(emitter);
						}
					}
					i = disposeInstance(i);
				}
			}
			else {
				p.update(this, dt, partAbsPos[i]);
				var subs = partSubEmitters != null ? partSubEmitters[i] : null;
				if (subs != null)
					placeFollowSubEmitters(p, partAbsPos[i], subs);
				postParticleUpdate(p, dt);

				if(full) {
					p.updateAbsPos(this, partAbsPos[i]);
					if(p.distToCam < 0 || prefab.sortMode == Depth)
						p.distToCam = camPos.distanceSq(partAbsPos[i].getPosition());
				}
				p.life += dt;  // After updateAbsPos(), which uses current life

				if (trails != null) {
					if (full || subs != null) {
						var pos = partAbsPos[i].getPosition();
						trails.updateTrail(trail, dt, pos.x, pos.y, pos.z);
					} else
						trails.updateTrail(trail, dt, trail.x, trail.y, trail.z);
				}
				++i;
			}
		}
		checkList();
	}

	function placeFollowSubEmitters(p: ParticleInstance, absPos: SMatrix3x4, subs: Array<EmitterObject>) {
		p.updateAbsPos(this, absPos);
		var abs = absPos.getPosition();
		for (sub in subs) {
			sub.setPosition(abs.x - scene.x, abs.y - scene.y, abs.z - scene.z);

			#if editor
			if (debugGraphics.visible) {
				debugGraphics.lineStyle(0,0xFF00FF);
				debugGraphics.drawPointCross(sub.x, sub.y, sub.z, 0.05);
			}
			#end
		}
	}

	public function hasActiveParts() : Bool {
		if(particles == null)
			return false;

		inline function isActive(p : ParticleInstance){
			return p.idx != ParticleInstance.REMOVED_IDX && p.life <= p.lifeTime;
		}

		for(i in 0...particlesCount){
			var p = particles[i];
			if(isActive(p))
				return true;
		}

		return false;
	}

	public function setRandSeed(seed: Int) {
		randomSeed = seed ^ prefab.seed;
		reset();
	}

	#if editor
	public var tickTime : Float = 0;
	#end


	var lastParentTime = 0.0;
	var warmUpDone = false;
	public function setTime(parentTime: Float, dt: Float, seek: Bool, full: Bool) {
		var localTime = (parentTime-prefab.delay) * prefab.timeScale;
		var targetTime = localTime + prefab.warmUpTime;
		// Only exists because the warm up currently shifts the emitter's curves (emitRate...),
		// which it probably shouldn't, but some FX rely on it
		var followTime = warmUpDone ? targetTime : localTime;
		if (!full) {
			curTime = followTime;
			return;
		}

		if (seek && parentTime < lastParentTime) {
			reset();
			updateMeshBatch();  // Make sure mesh batch is reset even when no tick is called()
			#if !editor
			curTime = localTime;
			#else
			if (localTime < 0) {
				curTime = localTime;
			}
			#end
		}
		else if (!seek) {
			if (parentTime < lastParentTime) {
				softReset();
				curTime = followTime;
				burstTime = hxd.Math.max(0, curTime);
				// the bursts before the previous tick time are skipped
				var skipTime = burstTime - dt * prefab.timeScale;
				if (prefab.emitType == Burst) {
					if (evaluator != null && totalBurstCount >= advanceBursts(skipTime, false))
						enable = false;
				} else if (prefab.emitType == BurstDuration) {
					if (evaluator != null)
						advanceBursts(skipTime, false);
					if (burstTime > prefab.emitDuration)
						enable = false;
				}
			}
		}
		lastParentTime = parentTime;
		warmUpDone = true;

		var abs = this.getAbsPos();
		baseEmitterShader.emitPosition.set(abs.tx, abs.ty, abs.tz);

		var catchupDelta = targetTime - curTime;

		var seek = seek || (catchupDelta > 1.5 * dt);

		inline function partialUpdate() {
			updateAlignment();
			allocAbsPos();
			for(i in 0...numInstances)
				particles[i].updateAbsPos(this, partAbsPos[i]);
			updateMeshBatch();
		}

		if (!seek) {
			if (dt == 0) {
				#if editor
				return partialUpdate();  // in editor, keep updating graphics during pause so they pick up inspector changes
				#else
				return;
				#end
			}
			#if editor
			var start = haxe.Timer.stamp();
			#end
			tick(dt * prefab.timeScale, true);
			#if editor
			var end = haxe.Timer.stamp();
			tickTime = end - start;
			#end
			return;
		}

		if(hxd.Math.abs(targetTime - curTime) < 1e-6) {  // Time imprecisions can occur during accumulation
			return partialUpdate();
		}


		#if !editor  // Limit catchup time to avoid spikes when showing long running FX
		var longCatchup = catchupDelta > maxCatchupWindow;
		if(longCatchup) {
			var firstWarmup = curTime <= 0.0 && prefab.warmUpTime > 0;
			catchupDelta = firstWarmup ? prefab.warmUpTime : maxCatchupWindow;
			curTime = targetTime - catchupDelta;
			emitTarget = emitCount; // drop missed emissions

			// Force sort after long time invisible
			for(i in 0...numInstances)
				particles[i].distToCam = -1;
		}
		#end

		var catchupTickRate = hxd.Timer.wantedFPS * prefab.timeScale / catchupSpeed;
		var numTicks = hxd.Math.ceil(catchupTickRate * catchupDelta);
		for(i in 0...numTicks)
		{
			#if editor
			var start = haxe.Timer.stamp();
			#end
			tick(catchupDelta / numTicks, i == (numTicks - 1));
			#if editor
			var end = haxe.Timer.stamp();
			tickTime = end - start;
			#end
		}
	}

	override function addBoundsRec( b : h3d.col.Bounds, relativeTo : h3d.Matrix ) {
		if( posChanged ) {
			posChanged = false;
			calcAbsPos();
		}
	}
}

@:prefabName("Emitter")
@:prefabIcon(hrt.ui.HuiRes.ui.icons.prefab.emitter)
@:build(hrt.prefab.fx.EmitterMacros.build("hrt.prefab.fx.Emitter.EmitterEvaluator"))
class Emitter extends Object3D implements hrt.prefab.fx.EmitterParam.IEmitter {

	@:group("Properties")
	@:s @:range(0, null) @:disp("Time Scale", "Time multiplier of the simulation")
	public var timeScale : Float = 1.0;
	@:s @:range(0, null) @:disp("Start Delay", "Time before the start of the emitter, in seconds")
	public var delay : Float = 0.0;
	@:s @:range(0, null) @:disp("Warm Up", "Time simulated before the start, in seconds: the emitter starts already filled")
	public var warmUpTime : Float = 0.0;
	@:s @:range(0, null) @:disp("Seed", "Changes the random values of the emitter, to differentiate two identical emitters")
	public var seed : Int = 0;
	@:s @:disp("Simulation Space", "Local: the particles move with the emitter. World: once emitted, they no longer follow it")
	public var simulationSpace : SimulationSpace = SimulationSpace.Local;
	@:s @:disp("Particle Scaling", "Whether the particles are scaled by the parents of the emitter")
	public var particleScaling : ParticleScaling = ParticleScaling.Parent;
	@:s @:disp("Apply Mesh Transform", "The particles take the transform of the mesh of the emitter")
	public var applyMeshTransform : Bool = false;
	@:s @:disp("Sort Mode", "Depth: back to front from the camera. Instance: in their emission order. None: not sorted")
	public var sortMode : SortMode = SortMode.Depth;
	@:s @:disp("Sub Emitter Mode", "For a sub emitter: spawned at the death of each particle of its parent, or following each of them")
	public var subEmitterKind : SubEmitterKind = SubEmitterKind.SpawnOnDeath;

	@:group("Emission")
	@:s @:disp("Type", "Infinity: emits at its rate. Duration: emits at its rate during a duration. Burst / Burst Duration: groups of particles at regular intervals")
	public var emitType : EmitType = EmitType.Infinity;
	@:s @:range(0, null) @:disp("Duration", "Emission duration, in seconds")
	public var emitDuration : Float = 1.0;
	@:param(PFloat(0), Emission, 5.) @:disp("Rate", "Number of particles emitted per second. A Range changes it at random between min and max, every Rate Change Time")
	public var emitRate : ParamMode;
	@:s @:range(0.01, null) @:disp("Rate Change Time", "Random rate: every this many seconds a new random rate is picked between min and max, and the rate goes to it during this time")
	public var emitRateChangeTime : Float = 1.0;
	@:param(PFloat(1), Emission, 1.) @:noCurve @:disp("Burst Count", "Number of bursts. A Range draws it once per emitter, between min and max")
	public var burstCount : ParamMode;
	@:param(PFloat(0), Emission, 1.) @:noCurve @:disp("Burst Interval", "Time between two bursts, in seconds. A Range draws it for each burst, between min and max")
	public var burstInterval : ParamMode;
	@:param(PFloat(1), Emission, 1.) @:disp("Particles Per Burst", "Number of particles emitted by each burst. A Range draws it for each burst, between min and max")
	public var burstParticleCount : ParamMode;
	@:s @:range(0, null) @:disp("Max Count", "Maximum number of particles alive at the same time: no particle is emitted beyond")
	public var maxCount : Int = 20;
	@:param(PFloat(0), Spawn, 1.) @:disp("Lifetime", "Life duration of the particle, in seconds")
	public var lifeTime : ParamMode;

	@:group("Emit Shape")
	@:s @:disp("Shape", "Volume in which the particles are emitted")
	public var emitShape : EmitShape = EmitShape.Sphere;
	@:s @:range(0, 360.0) @:animate @:disp("Angle", "Opening angle of the cone, or angle of the cylinder sector, in degrees")
	public var emitAngle : Float = 30.0;
	@:s @:range(0, null) @:disp("Bottom Radius", "Radius of the bottom of the cylinder")
	public var emitRad1 : Float = 1.0;
	@:s @:range(0, null) @:disp("Top Radius", "Radius of the top of the cylinder")
	public var emitRad2 : Float = 1.0;
	@:s @:range(0, null) @:disp("Dome Height", "Height of the dome: 0.5 for a half sphere, 1 for a full sphere")
	public var emitDomeHeight : Float = 0.5;
	@:s @:disp("Flip Dome", "Flips the dome upside down")
	public var emitDomeFlip : Bool = false;
	@:s @:disp("Surface", "Emits on the surface of the shape instead of in its volume")
	public var emitSurface : Bool = false;
	@:s @:disp("Orientation", "Initial orientation of the particles: the emitter one, the normal of the shape, their speed, or random")
	public var emitOrientation : Orientation = Orientation.Forward;

	@:group("Particle Movement")
	@:param(PVec(3), Spawn) @:disp("Start Speed", "Initial speed in the emitter orientation")
	public var startSpeed : ParamVec;
	@:param(PVec(3), Spawn) @:disp("Start World Speed", "Initial speed in world space")
	public var startWorldSpeed : ParamVec;
	@:param(PVec(3), Particle) @:disp("Speed", "Speed in the emitter orientation, added to the velocity without being accumulated")
	public var partSpeed : ParamVec;
	@:param(PVec(3), Particle) @:disp("World Speed", "Speed in world space, added to the velocity without being accumulated")
	public var partWorldSpeed : ParamVec;
	@:param(PVec(3), Particle) @:disp("Acceleration", "Acceleration in the emitter orientation, accumulated in the velocity")
	public var partAcceleration : ParamVec;
	@:param(PVec(3), Particle) @:disp("World Acceleration", "Acceleration in world space (gravity, wind...), accumulated in the velocity")
	public var partWorldAcceleration : ParamVec;
	@:param(PVec(3, -360, 360), Particle) @:disp("Orbit Speed", "Rotation speed around the emitter, in degrees per second")
	public var partOrbitSpeed : ParamVec;
	@:s @:range(0, null) @:animate @:disp("Orbit Speed Multiplier", "Multiplier of the orbit speed of all the particles, animated over the emitter time")
	public var orbitSpeedMultiplier : Float = 1;

	@:group("Limit Velocity")
	@:param(PFloat(0), Particle) @:disp("Dampen", "Damping of the accumulated velocity (start speed and accelerations), per second")
	public var partDampen : ParamMode;
	@:param(PFloat(0), Particle) @:disp("Max Speed", "Maximum speed of the particle")
	public var partMaxSpeed : ParamMode;

	@:group("Particle Transform")
	@:param(PVec(3), Particle) @:disp("Offset", "Moves the particle along its own axes, without changing its movement")
	public var partOffset : ParamVec;
	@:param(PVec(3), Particle) @:disp("Screen Offset", "Moves the particle along the screen axes when it faces the camera (X right, Y down, Z toward the camera)")
	public var partScreenOffset : ParamVec;
	@:param(PVec(3), Particle) @:disp("Pivot", "Pivot of the particle, relative to its size")
	public var partPivot : ParamVec;
	@:param(PVec(3, 0, 360), Particle) @:disp("Rotation", "Rotation of the particle, in degrees")
	public var partRotation : ParamVec;
	@:param(PVec(3, -360, 360), Particle) @:disp("Rotation Speed", "Rotation speed of the particle, in degrees per second, accumulated over its life and added to its Rotation")
	public var partRotationSpeed : ParamVec;
	@:param(PFloat(), Particle, 1.) @:disp("Scale", "Uniform scale of the particle")
	public var partScale : ParamMode;
	@:s @:range(0, null) @:animate @:disp("Scale Multiplier", "Multiplier of the scale of all the particles, animated over the emitter time")
	public var scaleMultiplier : Float = 1;
	@:param(PVec(3), Particle, [1., 1., 1.]) @:disp("Stretch", "Scale of the particle on each of its axes")
	public var partStretch : ParamVec;
	@:param(PFloat(0), Particle) @:disp("Stretch By Velocity", "Stretches the particle along its velocity")
	public var partStretchVelocity : ParamMode;

	@:group("Alignment")
	@:s @:disp("Align Mode", "Alignment of the particles: none, facing the screen, around an axis, or along their speed")
	public var alignMode : AlignMode = AlignMode.None;
	@:s @:disp("Lock Axis", "Axis around which the particles rotate to face the camera")
	public var alignLockAxis : AlignLockAxis = AlignLockAxis.ScreenZ;
	@:s @:disp("Follow Rotation", "The aligned particles keep their own rotation and the one of the emitter")
	public var followRotation : Bool = false;

	@:group("Rendering")
	@:s @:disp("Random Color", "Multiplies the color of each particle (alpha included) by a random color, taken between two colors or in a gradient")
	public var randomColorMode : ParticleColorMode = ParticleColorMode.None;
	@:s @:sameLine @:t(PColor) @:disp("Color 1", "First bound of the random color")
	public var randomColor1 : Int = 0xFF000000;
	@:s @:sameLine @:t(PColor) @:disp("Color 2", "Second bound of the random color")
	public var randomColor2 : Int = 0xFFFFFFFF;
	@:s @:sameLine @:disp("Gradient", "Gradient in which the random color is taken")
	public var randomGradient : GradientData;
	@:s @:disp("Fade Color", "Multiplies the color of each particle (alpha included) by a color faded over its life, from a color to another or along a gradient")
	public var fadeColorMode : ParticleColorMode = ParticleColorMode.None;
	@:s @:sameLine @:t(PColor) @:disp("Start Color", "Color at the birth of the particle")
	public var fadeColor1 : Int = 0xFFFFFFFF;
	@:s @:sameLine @:t(PColor) @:disp("End Color", "Color at the death of the particle")
	public var fadeColor2 : Int = 0x00FFFFFF;
	@:s @:sameLine @:disp("Gradient", "Gradient along which the color fades, over the life of the particle")
	public var fadeGradient : GradientData;
	@:s @:range(0, 1) @:line("Alpha Fade") @:disp("In", "Part of the particle life over which its alpha goes from 0 to 1, at its birth (0: none)")
	public var fadeIn : Float = 0;
	@:s @:range(0, 1) @:sameLine @:disp("Out", "Part of the particle life over which its alpha goes from 1 to 0, before its death (0: none)")
	public var fadeOut : Float = 0;

	@:group("Sprite Sheet Animation")
	@:s @:t(PFile(["jpg", "png"])) @:disp("Sheet", "Texture containing the frames of the animation")
	public var spriteSheet : String;
	@:s @:range(0) @:disp("Frames", "Number of frames, 0 for all the cells of the sheet")
	public var frameCount : Int = 0;
	@:s @:range(1) @:disp("Divisions X", "Number of columns of the sheet")
	public var frameDivisionX : Int = 1;
	@:s @:range(1) @:disp("Divisions Y", "Number of rows of the sheet")
	public var frameDivisionY : Int = 1;
	@:s @:range(0, 2.0) @:disp("Cycles", "Number of times the animation is played during the life of a particle")
	public var animationCycles : Float = 1.0;
	@:s @:disp("Loop", "Loops the animation, each particle starting on a random frame")
	public var animationLoop : Bool = true;
	@:s @:disp("Use Source UV", "Keeps the UVs of the mesh inside each frame")
	public var animationUseSourceUVs : Bool = true;
	@:s @:disp("Blend Frames", "Blends two consecutive frames for a smooth animation")
	public var animationBlendBetweenFrames : Bool = true;

	@:group("Ground Collision")
	@:s @:disp("Use Collision", "The particles bounce on the ground plane")
	public var useCollision : Bool = false;
	@:s @:range(0, 1.0) @:disp("Elasticity", "Bounce of the particles: 0 makes them slide on the ground, 1 bounces them with their whole speed")
	public var elasticity : Float = 1.0;
	@:s @:range(0, 1.0) @:disp("Kill Chance On Collision", "Probability for a particle to die when it touches the ground")
	public var killOnCollision : Float = 0.0;

	@:group("Debug")
	@:s @:disp("Show Debug", "Draws a cross at the position of each sub emitter")
	public var viewDebug : Bool = false;

	public function new(parent, shared: ContextShared) {
		super(parent, shared);
		applyMeshTransform = true;  // old emitters stay false, new ones true by default
	}

	override function save() {
		var data = super.save();
		saveParams(data);
		if( !FX.inFXData(this) )
			data.version = FX.VERSION;
		return data;
	}

	override function load( obj : Dynamic ) {
		super.load(obj);
		loadParams(obj);
		// Negative warmup time is an old version of delay
		if( warmUpTime < 0 ) {
			delay = -warmUpTime;
			warmUpTime = 0;
		}
		if( randomGradient == null && randomColorMode == ParticleColorMode.Gradient )
			randomGradient = hrt.impl.Gradient.getDefaultGradientData();
		if( fadeGradient == null && fadeColorMode == ParticleColorMode.Gradient )
			fadeGradient = hrt.impl.Gradient.getDefaultGradientData();
	}

	override function copy(obj:Prefab) {
		super.copy(obj);
		copyParams(cast obj);
	}

	override function getPreloadFiles():Array<String> {
		var files = super.getPreloadFiles();
		if( spriteSheet != null ) files.push(spriteSheet);
		return files;
	}

	override function updateInstance(?propName : String ) {
		super.updateInstance(propName);
		var emitterObj = Std.downcast(local3d, EmitterObject);

		// if we are in a subEmitter
		if (emitterObj == null) {
			parent.updateInstance();
			return;
		}

		var template : Object3D = cast children.find(
			c -> EmitterObject.checkEnabled(c) &&
			(c.name == null || c.name.indexOf("collision") == -1) &&
			c.to(Object3D) != null &&
			c.to(Object3D).visible &&
			c.to(Emitter) == null &&
			c.to(hrt.prefab.l3d.Trails) == null);

		emitterObj.evaluator = makeEvaluator();
		emitterObj.particleTemplate = template;

		// SUB-EMITTER
		var subEmitterTemplates : Array<Prefab> = children.filter( p -> EmitterObject.checkEnabled(p) && Std.downcast(p, Emitter) != null && p.to(Object3D).visible);
		emitterObj.subEmitterTemplates = subEmitterTemplates.length > 0 ? [for (s in subEmitterTemplates) cast s] : null;

		// TRAILS
		var trailsTemplate : hrt.prefab.l3d.Trails = cast children.find(p -> EmitterObject.checkEnabled(p) && Std.isOfType(p, hrt.prefab.l3d.Trails) && p.to(Object3D).visible);
		emitterObj.trailsTemplate = trailsTemplate;

		// DEBUG
		#if editor
		emitterObj.debugGraphics.visible = viewDebug;
		#end

		emitterObj.init(this);

		var fx = hrt.prefab.fx.FX.FXAnimation.getParent(emitterObj);
		if (fx != null)
			emitterObj.setRandSeed(@:privateAccess fx.randSeed);

		#if editor
		if(propName == null || ["emitShape", "emitAngle", "emitRad1", "emitRad2", "emitDomeHeight", "emitDomeFlip"].indexOf(propName) >= 0)
			updateEmitShape(emitterObj);
		#end
	}

	override function makeChild(p:Prefab) {
	};

	@:persist var animData : hrt.prefab.fx.BaseFX.AnimData;

	override function makeObject(parent3d: h3d.scene.Object) : h3d.scene.Object {
		return new EmitterObject(parent3d);
	}

	#if (editor || editor_hl)

	override function onEditorTreeChanged(child: Prefab) : hrt.prefab.Prefab.TreeChangedResult {
		return Rebuild;
	}

	static var REFRESH_PARAMS = ["emitShape", "alignMode", "useCollision", "emitType", "randomColorMode", "fadeColorMode"];

	function getHiddenFields() : Array<String> {
		var hidden = [];
		inline function hide(name: String)
			hidden.push(name);

		if(!(emitShape == Cone || emitShape == Cylinder))
			hide("emitAngle");
		if(emitShape != Cylinder) {
			hide("emitRad1");
			hide("emitRad2");
		}
		if(emitShape != Dome) {
			hide("emitDomeHeight");
			hide("emitDomeFlip");
		}
		if(emitShape == Point || emitShape == Line)
			hide("emitSurface");

		switch(alignMode) {
			case None | Screen | Speed | ScreenSpeed | AxisSpeed:
				hide("alignLockAxis");
			default:
		}

		var isSub = findParent(Emitter) != null;
		if (!isSub) {
			hide("subEmitterKind");
		}

		if( !useCollision ) {
			hide("elasticity");
			hide("killOnCollision");
		}

		if(randomColorMode != ParticleColorMode.Colors) {
			hide("randomColor1");
			hide("randomColor2");
		}
		if(randomColorMode != ParticleColorMode.Gradient)
			hide("randomGradient");
		if(fadeColorMode != ParticleColorMode.Colors) {
			hide("fadeColor1");
			hide("fadeColor2");
		}
		if(fadeColorMode != ParticleColorMode.Gradient)
			hide("fadeGradient");

		switch (emitType) {
			case Infinity:
				hide("burstCount");
				hide("burstInterval");
				hide("burstParticleCount");
				hide("emitDuration");
			case Duration:
				hide("burstCount");
				hide("burstInterval");
				hide("burstParticleCount");
			case Burst:
				hide("emitDuration");
				hide("emitRate");
			case BurstDuration:
				hide("burstCount");
				hide("emitRate");
		}
		// read only by a random rate, which bursts do not use
		var randomRate = switch (getMode("emitRate", 0)) {
			case Range(_), RandomCurve(_), CurveRange: true;
			case null, _: false;
		}
		if (!randomRate || emitType == Burst || emitType == BurstDuration)
			hide("emitRateChangeTime");
		return hidden;
	}

	#end

	override function edit2( ctx : hrt.prefab.EditContext2 ) {
		super.edit2(ctx);

		function onChange(pname: String, isTemp: Bool) {
			if (pname == "randomColorMode")
				randomGradient = randomColorMode == ParticleColorMode.Gradient ? hrt.impl.Gradient.getDefaultGradientData() : null;
			if (pname == "fadeColorMode")
				fadeGradient = fadeColorMode == ParticleColorMode.Gradient ? hrt.impl.Gradient.getDefaultGradientData() : null;
			if (pname == "warmUpTime" && warmUpTime < 0) {
				warmUpTime = 0;
				ctx.quickError("Warm up time can no longer be negative. Use the Delay property instead");
			}
			if (!isTemp && REFRESH_PARAMS.contains(pname))
				ctx.rebuildInspector();
		}

		EmitterHelper.edit(ctx, this, getHiddenFields(), onChange);
	}

	#if editor

	override function setSelected(b : Bool ) {
		var emitterObj = Std.downcast(local3d, EmitterObject);
		if(emitterObj == null)
			return false;
		if(emitterObj.debugShape != null)
			emitterObj.debugShape.visible = b;

		if( false && emitterObj.batch != null ) {  // Disabling, selection causes crashes
			if( b ) {
				var shader = new h3d.shader.FixedColor(0xffffff);
				var p = emitterObj.batch.material.allocPass("highlight");
				p.culling = None;
				p.depthWrite = false;
				p.addShader(shader);
				@:privateAccess p.batchMode = true;
			}
			else {
				emitterObj.batch.material.removePass(emitterObj.batch.material.getPass("highlight"));
			}
			emitterObj.batch.shadersChanged = true;
		}
		return false;
	}

	function updateEmitShape(emitterObj: EmitterObject) {

		var debugShape = emitterObj.debugShape;
		if(debugShape == null) {
			debugShape = new h3d.scene.Object(emitterObj);
			debugShape.name = "_highlight";
			debugShape.visible = false;
			emitterObj.debugShape = debugShape;
		}

		debugShape.removeChildren();

		var mesh : h3d.scene.Mesh = null;
		switch(emitShape) {
			case Cylinder: {
				var rad1 = emitRad1 * 0.5;
				var rad2 = emitRad2 * 0.5;
				var angle = hxd.Math.degToRad(emitAngle);

				inline function circle(npts, f) {
					for(i in 0...(npts+1)) {
						var t = Math.PI + (i / npts) * angle + (Math.PI*2 - angle) * 0.5;
						var c = hxd.Math.cos(t);
						var s = hxd.Math.sin(t);
						f(i, c, s);
					}
				}

				var g = new h3d.scene.Graphics(debugShape);
				g.material.mainPass.setPassName("overlay");
				g.lineStyle(1, 0xffffff);
				circle(32, function(i, c, s) {
					if(i == 0)
						g.moveTo(c * rad1, s * rad1, -0.5);
					else
						g.lineTo(c * rad1, s * rad1, -0.5);
				});
				circle(32, function(i, c, s) {
					if(i == 0)
						g.moveTo(c * rad2, s * rad2, 0.5);
					else
						g.lineTo(c * rad2, s * rad2, 0.5);
				});
				g.lineStyle(1, 0xffffff);
				circle(8, function(i, c, s) {
					g.moveTo(c * rad1, s * rad1, -0.5);
					g.lineTo(c * rad2, s * rad2, 0.5);
				});
				g.ignoreCollide = true;
				mesh = g;
			}
			case Box: {
				mesh = new h3d.scene.Box(0xffffff, true, debugShape);
			}
			case Cone: {
				inline function circle(npts, f) {
					for(i in 0...(npts+1)) {
						var t = (i / npts) * hxd.Math.PI * 2.0;
						var c = hxd.Math.cos(t);
						var s = hxd.Math.sin(t);
						f(i, c, s);
					}
				}

				var g = new h3d.scene.Graphics(debugShape);
				g.material.mainPass.setPassName("overlay");
				var angle = hxd.Math.degToRad(emitAngle) / 2.0;
				var rad = hxd.Math.sin(angle);
				var dist = hxd.Math.cos(angle);
				g.lineStyle(1, 0xffffff);
				circle(32, function(i, c, s) {
					if(i == 0)
						g.moveTo(dist, c * rad, s * rad);
					else
						g.lineTo(dist, c * rad, s * rad);
				});
				g.lineStyle(1, 0xffffff);
				circle(4, function(i, c, s) {
					g.moveTo(0, 0, 0);
					g.lineTo(dist, c * rad, s * rad);
				});
				g.ignoreCollide = true;
				mesh = g;
			}
			case Sphere:
				mesh = new h3d.scene.Sphere(0xffffff, 0.5, true, debugShape);
			case Point, Line: {
				var g = new h3d.scene.Graphics(debugShape);
				g.material.mainPass.setPassName("overlay");
				g.lineStyle(1, 0xffffff);
				g.moveTo(-0.5, 0, 0);
				g.lineTo(0.5, 0, 0);
				if(emitShape == Point) {
					g.moveTo(0, -0.5, 0);
					g.lineTo(0, 0.5, 0);
					g.moveTo(0, 0, -0.5);
					g.lineTo(0, 0, 0.5);
				}
				g.ignoreCollide = true;
				mesh = g;
			}
			case Dome: {
				var maxPhi = Math.acos(1.0 - 2.0 * hxd.Math.clamp(emitDomeHeight, 0, 1));
				var sz = emitDomeFlip ? -0.5 : 0.5;
				var g = new h3d.scene.Graphics(debugShape);
				inline function pt(phi : Float, t : Float, first : Bool) {
					var r = Math.sin(phi) * 0.5;
					if(first)
						g.moveTo(Math.cos(t) * r, Math.sin(t) * r, Math.cos(phi) * sz);
					else
						g.lineTo(Math.cos(t) * r, Math.sin(t) * r, Math.cos(phi) * sz);
				}
				g.material.mainPass.setPassName("overlay");
				g.lineStyle(1, 0xffffff);
				for(j in 0...4) {
					var phi = maxPhi * (4 - j) / 4;
					for(i in 0...33)
						pt(phi, i / 32 * Math.PI * 2, i == 0);
				}
				for(k in 0...8) {
					var t = k / 8 * Math.PI * 2;
					for(i in 0...17)
						pt(maxPhi * i / 16, t, i == 0);
				}
				g.ignoreCollide = true;
				mesh = g;
			}
		}

		if(mesh != null) {
			var mat = mesh.material;
			mat.mainPass.setPassName("overlay");
			mat.shadows = false;
		}

		return debugShape;
	}

	function onChildUpdate(p: Prefab) {
		shared.editor.queueRebuild(this);
	}

	override function getHideProps() : HideProps {
		return { icon : "asterisk", name : "Emitter", allowParent : function(p) return p.to(FX) != null || p.findParent(FX) != null, onChildUpdate: onChildUpdate};
	}
	#end

	static var _ = Prefab.register("emitter", Emitter);

}

@:publicFields @:struct
class SVector3 {
	var x : Single;
	var y : Single;
	var z : Single;
	public function new() { }

	inline function toVector() {
		return new h3d.Vector(x, y, z);
	}
	inline function load(v: h3d.Vector) {
		this.x = v.x;
		this.y = v.y;
		this.z = v.z;
	}
}

@:publicFields @:struct
class SVector4 {
	var x : Single;
	var y : Single;
	var z : Single;
	var w : Single;

	public function new() { }


	inline function toQuat() {
		return new h3d.Quat(x, y, z, w);
	}

	inline function load(v: h3d.Vector4) {
		this.x = v.x;
		this.y = v.y;
		this.z = v.z;
		this.w = v.w;
	}

	inline function loadQuat(q: h3d.Quat) {
		this.x = q.x;
		this.y = q.y;
		this.z = q.z;
		this.w = q.w;
	}

	inline function toVector() {
		return new h3d.Vector4(x, y, z, w);
	}

	// When `this` represents a quaternion, rotate v directly
	// same result as `v.transform3x3(quat.toMatrix())`
	inline function rotate(v: h3d.Vector4) {
		// v + 2w (q x v) + 2 q x (q x v)
		var tx = 2 * (y * v.z - z * v.y);
		var ty = 2 * (z * v.x - x * v.z);
		var tz = 2 * (x * v.y - y * v.x);
		var vx = v.x + w * tx + (y * tz - z * ty);
		var vy = v.y + w * ty + (z * tx - x * tz);
		var vz = v.z + w * tz + (x * ty - y * tx);
		v.x = vx;
		v.y = vy;
		v.z = vz;
	}
}

// affine transform, the last column is (0, 0, 0, 1)
@:publicFields @:struct
class SMatrix3x4 {
	var _11 : Single; var _12 : Single; var _13 : Single;
	var _21 : Single; var _22 : Single; var _23 : Single;
	var _31 : Single; var _32 : Single; var _33 : Single;
	var _41 : Single; var _42 : Single; var _43 : Single;

	public function new() { }

	public inline function getPosition() {
		var v = new h3d.Vector();
		v.set(_41,_42,_43);
		return v;
	}

	inline function toMatrix() {
		var m = new h3d.Matrix();
		m._11 = _11; m._12 = _12; m._13 = _13; m._14 = 0;
		m._21 = _21; m._22 = _22; m._23 = _23; m._24 = 0;
		m._31 = _31; m._32 = _32; m._33 = _33; m._34 = 0;
		m._41 = _41; m._42 = _42; m._43 = _43; m._44 = 1;
		return m;
	}

	inline function load(m : h3d.Matrix) {
		_11 = m._11; _12 = m._12; _13 = m._13;
		_21 = m._21; _22 = m._22; _23 = m._23;
		_31 = m._31; _32 = m._32; _33 = m._33;
		_41 = m._41; _42 = m._42; _43 = m._43;
	}

}
