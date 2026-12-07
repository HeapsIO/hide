package hrt.prefab.fx;
import hrt.prefab.fx.BaseFX.AdditionalProperties;
import hrt.prefab.Prefab as PrefabElement;
import hrt.prefab.fx.BaseFX.ObjectAnimData;
import hrt.prefab.fx.BaseFX.ShaderAnimation;
import hrt.prefab.fx.BaseFX.BaseFXTools;
import hrt.prefab.fx.BaseFX.AnimData;
import hrt.prefab.fx.Event;

/**
	What part of the FXAnimation loop is currently playing
**/
enum FXPlayState {
	Start;
	Loop;
	End;

	/**localTime reached duration **/
	Finished;
}
@:allow(hrt.prefab.fx.FX)
class FXAnimation extends h3d.scene.Object {
	public static var defaultCullingDistance = 0.0;

	/** The closest FX animation above `obj`, or null **/
	public static function getParent(obj: h3d.scene.Object) : FXAnimation {
		var p = obj.parent;
		while(p != null) {
			var anim = Std.downcast(p, FXAnimation);
			if(anim != null)
				return anim;
			p = p.parent;
		}
		return null;
	}

	public static var debugFX(default, null) = false;
	static var debugRFX : DesaturateRFX;

	// Note : to work, the renderer need to have a Debug pass enabled
	public static function setDebugFX(?enabled: Bool, renderer: h3d.scene.Renderer) {
		if (enabled == null)
			enabled = !debugFX;

		if (debugFX == enabled)
			return;

		debugFX = enabled;
		if (debugFX) {
			debugRFX = new DesaturateRFX();
			renderer.effects.push(debugRFX);
		} else {
			renderer.effects.remove(debugRFX);
			debugRFX = null;
		}
	}

	public var onEnd : Void -> Void;
	public var paused : Bool = false;
	public var playSpeed : Float = 0;
	public var localTime : Float = 0.0;
	public var startDelay : Float = 0.0;
	public var loop(default, set) : Bool = false;
	public var loopStart: Float = -1;
	public var loopEnd: Float = -1;
	public var hasLoopPoints(default, null): Bool = false;
	public var duration : Float;
	public var prefab : FX;

	var fxId = fxCount ++;
	static var fxCount = 0;

	public var debugShader : DebugFXShader;

	function set_loop(v: Bool) {
		loop = v;
		return loop;
	}

	function set_playState(newPlayState: FXPlayState) : FXPlayState {
		playState = newPlayState;
		onPlayStateChange(playState);
		return playState;
	}

	/** Enable automatic culling based on `cullingRadius` and `cullingDistance`. Will override `culled` on every sync. **/
	public var autoCull(default, set) = true;
	public var cullingRadius : Float;
	public var cullingDistance : Float;

	var animData : AnimData;
	var objs : Array<h3d.scene.Object>;
	public var objAnims(get, never) : Array<ObjectAnimData>;
	inline function get_objAnims() return animData?.objects;
	public var events: Array<hrt.prefab.fx.Event.EventInstance>;
	public var emitters : Array<hrt.prefab.fx.Emitter.EmitterObject>;
	public var trails : Array<hrt.prefab.l3d.Trails.TrailObj>;
	public var paramAnims : Array<BaseFX.ParamAnimation> = [];
	public var constraints : Array<hrt.prefab.l3d.Constraint>;
	public var effects : Array<hrt.prefab.rfx.RendererFX>;
	public var shaderTargets : Array<hrt.prefab.fx.ShaderTarget.ShaderTargetObj>;

	public var subFXs : Array<FXAnimation> = [];
	/** The animated parameters of the sub FX, null when none **/
	var subFXParams : Array<BaseFX.SubFXAnimation>;

	public dynamic function onPlayStateChange(newPlayState: FXPlayState) : Void {

	}

	var evaluator : Evaluator;
	var parentFX : FXAnimation;
	var random : hxd.Rand;
	var randSeed : Int;
	var firstSync = true;
	public var playState(default, set) : FXPlayState = End;
	var stopTime : Float = -1;

	public function new(?parent) {
		super(parent);
		randSeed = #if editor 0 #else Std.random(0xFFFFFF) #end;
		random = new hxd.Rand(randSeed);
		evaluator = new Evaluator();
		name = "FXAnimation";
		inheritCulled = true;
	}

	function init(def: FX, ?root: PrefabElement) {
		this.prefab = def;
		if(root == null)
			root = def;

		for (shaderTarget in def.flatten(hrt.prefab.fx.ShaderTarget)) {
			if (!shaderTarget.enabled)
				continue;
			shaderTarget.applyShaderTarget(def, shaderTarget.target);
		}

		initSubFXs(root);
		animData = @:privateAccess def.getAnimData(root);
		bindAnims();
		initEmitters(root);

		events = initEvents(root, events);
		var root = BaseFXTools.getFXRoot(def);
		initConstraints(root != null ? root : def);

		trails = findAll((p) -> Std.downcast(p, hrt.prefab.l3d.Trails.TrailObj));
		setParameters(def.parameters);

		initLoop();

		for (p in def.flatten(hrt.prefab.rfx.RendererFX)) {
			var rfx : hrt.prefab.rfx.RendererFX = cast p;
			if (@:privateAccess rfx.instance == null)
				continue;

			if (this.effects == null)
				this.effects = [];
			this.effects.push(rfx);
		}

		resetSelf();
	}

	public function initSubFXs(root: PrefabElement) {
		subFXs = [];

		function rec(elt: PrefabElement) {
			var ref = Std.downcast(elt, hrt.prefab.Reference);
			if (ref != null && (Std.isOfType(ref, SubFX) || Std.isOfType(ref.refInstance, FX))) {
				var anim = Std.downcast(ref.refInstance?.findFirstLocal3d(), FXAnimation);
				if (anim != null) {
					subFXs.push(anim);
				}
				return;
			}

			for (c in BaseFXTools.getAnimatedChildren(elt))
				rec(c);
		}
		rec(root);
	}

	public function initLoop() {
		loopStart = 0;
		loopEnd = duration;
		hasLoopPoints = false;

		if (events == null)
			return;

		for (event in events) {
			var nameLower = event.evt.name.toLowerCase();
			if (nameLower == "loop") {
				loopStart = event.evt.time;
				var duration = event.evt.getDuration();
				if (duration > 0) {
					loopEnd = loopStart + duration;
				}
				hasLoopPoints = true;
			}
			if (nameLower == "end") {
				loopEnd = event.evt.time;
				hasLoopPoints = true;
			}
		}
	}

	public function hasEnd() {
		return loopEnd < duration && loopEnd >= 0;
	}

	public function reset() {
		resetSelf();

		if(parentFX == null) {
			for(c in findAll(o -> Std.downcast(o, FXAnimation))) {
				if(c != this)
					c.reset();
			}
		}

		if (paramAnims != null) {
			for (anim in paramAnims) {
				anim.startedPlaying = false;
			}
		}

	}

	function resetSelf() {
		firstSync = true;
		localTime = 0;
		playState = Start;
	}

	public function rebuildAnims(root : Prefab) {
		animData = new AnimData(root);
		bindAnims();
	}

	function bindAnims() {
		objs = animData.bindObjects();
		paramAnims = animData.bindParams(evaluator);
		subFXParams = animData.bindSubFXs();
	}

	public function setParameter(name: String, value: Float) {
		evaluator.parameters.set(name, value);
	}

	public function getParameter(name: String) : Float {
		return evaluator.parameters.get(name);
	}

	public function getParameterIndex(name: String) {
		return evaluator.parameters.indexOf(name);
	}
	
	public inline function setParameterAt(index: Int, value: Float) {
		evaluator.parameters.setAt(index, value);
	}

	public function getParameters() {
		return evaluator.parameters.keys();
	}

	public function setParameters(params: Array<Parameter>) {
		evaluator.setAllParameters(params);
	}

	public function setRandSeed(seed: Int) {
		randSeed = seed;
		random.init(seed);
		if(emitters != null)
			for(em in emitters)
				em.setRandSeed(randSeed);
	}

	function set_autoCull(b : Bool) {
		if(autoCull && !b)
			culled = false; // Make sure we un-cull FX when auto-cull is disabled
		return autoCull = b;
	}

	public function updateCulling(camera : h3d.Camera) {
		culled = false;
		var scale = getAbsPos().getScale();
		var uniScale = hxd.Math.abs(hxd.Math.max(hxd.Math.max(scale.x, scale.y), scale.z));
		var pos = getAbsPos().getPosition();
		tmpSphere.load(pos.x, pos.y, pos.z, cullingRadius * uniScale);
		if(!camera.frustum.hasSphere(tmpSphere))
			culled = true;

		if(!culled && cullingDistance > 0) {
			var distSq = camera.pos.distanceSq(pos);
			if(distSq > cullingDistance * cullingDistance)
				culled = true;
		}
	}

	static var tmpSphere = new h3d.col.Sphere();
	override function syncRec(ctx:h3d.scene.RenderContext) {
		if (debugFX) {
			if (debugShader == null) {
				debugShader = new DebugFXShader();

				debugShader.setPriority(-99999);

				var mats = getMaterials(true);

				for (m in mats) {
					var pass = m.allocPass("debug", true);
					if (pass.getShader(DebugFXShader) == null) {
						pass.addShader(debugShader);
					}
					pass.depthTest = Always;
					pass.setBlendMode(None);
					pass.culling = None;
				}

				if (emitters != null) {
					for (emitter in emitters) {
						emitter.batch.shadersChanged = true;
					}
				}
			}

			if (fixedPosition) {
				// display fixed position fx in red (color is in hsv)
				debugShader.color.set(0.0,1.0,1.0);
			} else {
				// Hash color of fx with its id so each fx has a different color
				debugShader.color.set((fxId * 1.618033988749) % 1.0, 0.75, 0.75);
			}
		} else if (debugShader != null) {
			var mats = getMaterials(true);
			for (m in mats) {
				m.removePass(m.getPass("debug"));
			}
			debugShader = null;

			if (emitters != null) {
				for (emitter in emitters) {
					emitter.batch.shadersChanged = true;
				}
			}
		}

		var changed = posChanged;
		if( changed ) calcAbsPos();

		if( autoCull )
			updateCulling(ctx.camera);

		var old = ctx.visibleFlag;
		if( !visible || (culled && inheritCulled) )
			ctx.visibleFlag = false;

		var fullSync = ctx.visibleFlag || alwaysSyncAnimation || firstSync;
		var finishedPlaying = false;

		if (firstSync) {
			if (ctx.scene != null && effects != null) {
				var renderer = ctx.scene.renderer;
				for (rfx in effects) {
					if (@:privateAccess rfx.instance == null)
						continue;

					renderer.effects.push(@:privateAccess rfx.instance);
				}
			}
		}

		var needIncrement = false;
		var curTime = localTime;

		if((playSpeed > 0 && !paused) || firstSync) {
			if (parentFX == null) {
				var dt = firstSync ? 0 : ctx.elapsedTime * playSpeed;

				setTimeInternal(curTime + dt, dt, false, fullSync);
			}
		}

		for (t in trails ?? []) {
			t.timeScale = 0.0;
		}

		if(fullSync)
			super.syncRec(ctx);

		if(playState == Start && localTime >= duration && duration > 0) {
			stop(onEnd);
		}

		if(playState == End && localTime >= duration) {
			playState = Finished;
			finishedPlaying = true;
		}

		if(finishedPlaying) {
			Event.stopAllEvents(events);
			if (onEnd != null ) {
				onEnd();  // Delay until after syncRec, to avoid calling syncRec on children
			}
		}

		firstSync = false;
		ctx.visibleFlag = old;
	}

	static var closest : Map<h3d.scene.Object, {instance: EventInstance, distance: Float, jumpTo: Float}> = [];


	/**
		Jump or rewind in time instantly in the current fx
	**/
	public function seek(newTime: Float, fullsync: Bool = true) {
		setTimeInternal(newTime, 0, true, fullsync);
	}

	/**
		Increase the current playtime of the animation by a small ammount
	**/
	public function update(dt: Float, fullsync: Bool = true) {
		setTimeInternal(localTime + dt, dt, false, fullsync);
	}

	/**
		Prefer using seek or update depending on the context
	**/
	@:deprecated("Use seek() instead")
	public function setTime(newTime: Float, fullsync: Bool = true) {
		seek(newTime, fullsync);
	}

	// Root FX applies playSpeed in syncRec, sub FX use playSpeed relative to their parent
	inline function localSpeed() {
		return parentFX != null ? playSpeed : 1.0;
	}

	/**
		newTime is the new time to set, relative to the "parent" timeline
		dt is the relative delta of time since the last "parent" update
		Depending on how the parent loops, `newTime != lastTime + dt`, that's why the two arguments exists
	**/
	public function setTimeInternal(newTimeParent:Float, dt: Float, isSeek: Bool, fullSync: Bool = true) {

		var oldLocalTime = localTime;
		var scale = localSpeed();
		localTime = (newTimeParent - startDelay) * scale;
		var parentDt = dt;
		dt *= scale;

		if (isSeek && loop) {
			if (loopEnd > 0 && localTime >= loopEnd) {
				playState = End;
			} else if (localTime < loopStart) {
				playState = Start;
			} else {
				playState = Loop;
			}
		}
		else if (loop) {
			if (playState == Start) {
				if (localTime >= loopStart) {
					playState = Loop;
				}
			}

			if (playState == Loop && isSeek) {
				if (loopEnd > 0 && localTime >= loopEnd) {
					playState = End;
				} else if (localTime < loopStart) {
					playState = Start;
				}
			}

			if (playState == Loop) {
				localTime = oldLocalTime + dt;
				if (loopEnd > 0 && loopEnd - loopStart > 0) {
					localTime = ((localTime - loopStart) % (loopEnd - loopStart)) + loopStart;
				}
			}

			if (playState == End) {
				// Fast forward to end of loop if we are still in the loop
				if (loopEnd > 0 && stopTime >= 0) {
					var loopCatchTime = loopEnd - stopTime;
					var passedTime = localTime - stopTime;
					if(loopCatchTime > 0.1) { // Catch up lerp from loop
						if(passedTime < 0.1)
							localTime = hxd.Math.lerp(stopTime, loopEnd, passedTime / 0.1);
						else if(localTime < loopEnd)
							localTime = loopEnd;
					}
				}
			}
		}

		// before the sub FX update: their emitters read their parameters, culled or not
		if (subFXParams != null) {
			for (s in subFXParams)
				for (p in s.data.params)
					s.anim.evaluator.parameters.set(p.name, evaluator.getFloat(p.value, localTime));
		}

		for (subFX in subFXs) {
			subFX.setTimeInternal(localTime, dt, isSeek, fullSync);
		}

		if (fullSync) {
			syncAnims(localTime, dt);
		}


		if(paramAnims != null) {
			for(anim in paramAnims) {
				if (fullSync || (anim.startedPlaying && anim.syncCulled)) {
					anim.setTime(localTime);
					anim.startedPlaying = true;
				}
			}
		}

		syncParticles(localTime, dt, isSeek, fullSync);

		if (fullSync) {

			for (t in trails ?? []) {
				t.update(hxd.Math.max(dt, 0.0));
			}

			#if editor
			if (isSeek || hxd.Math.abs(parentDt) > hxd.Timer.dt * 1.5) {
				fixEventSeek();
			}
			#end
		}

		if( playState != Finished )
			Event.updateEvents(events, localTime, oldLocalTime, duration);
	}

	function fixEventSeek() {
		var time = localTime;

		if (events == null)
			return;

		var closest : Map<h3d.scene.Object, {instance: EventInstance, distance: Float, jumpTo: Float}> = [];

		for (instance in events) {
			var event = Std.downcast(instance.evt, hrt.prefab.fx.AnimEvent);
			if (event == null)
				continue;

			var previous = hrt.tools.MapUtils.getOrPut(closest, event.findFirstLocal3d(), {instance: instance, distance: hxd.Math.POSITIVE_INFINITY, jumpTo: 0.0});
			if (previous.distance == 0)
				continue;

			var firstFrame = event.time;
			var toFirstFrame = firstFrame - time;
			if (toFirstFrame >= 0 && toFirstFrame < previous.distance) {
				previous.instance = instance;
				previous.distance = toFirstFrame;
				previous.jumpTo = 0.0001;
			}

			var anim = event.animation != null ? event.shared.loadAnimation(event.animation) : null;
			var duration = event.duration > 0 ? event.duration : (anim?.getDuration() ?? 0.0);
			var lastFrame = event.time + duration;
			var toLastFrame = time - lastFrame;
			if (toLastFrame >= 0 && toLastFrame < previous.distance) {
				previous.instance = instance;
				previous.distance = toLastFrame;
				previous.jumpTo = duration-0.0001;
			}

			// We are currently playing this animation
			if (toFirstFrame < 0 && toLastFrame < 0) {
				previous.instance = null;
				previous.distance = 0;
				continue;
			}
		}

		for (obj in closest) {
			if (obj.instance == null) // can be null if we are in the middle of the animation
				continue;
			obj.instance.setTime(obj.jumpTo);
		}
	}

	function syncParticles(newTime: Float, dt: Float, seek: Bool, full: Bool) {
		if(emitters != null) {
			for(em in emitters) {
				em.setTime(newTime, dt, seek, em.visible && full);
			}
		}
	}

	static var tempMat = new h3d.Matrix();
	static var tempVec = new h3d.Vector4();

	function syncAnims(t: Float, dt: Float) {
		if(objAnims != null) {
			for(i in 0...objAnims.length) {
				var anim = objAnims[i];
				var obj = objs[i];
				if(obj == null)
					continue;
				if(anim.scale != null || anim.rotation != null || anim.position != null) {
					var e = anim.elt;
					inline function eval(v: Value, base: Float) return v == null ? base : evaluator.getFloat(v, t);
					var m = tempMat;
					if(anim.scale != null) {
						var s = anim.scale;
						if(s.x != null && s.x == s.y && s.x == s.z) {
							var sc = evaluator.getFloat(s.x, t);  // Optim: get curve only once for uniform scales
							m.initScale(sc, sc, sc);
						} else {
							var sx = eval(s.x, e.scaleX);
							var sy = eval(s.y, e.scaleY);
							var sz = eval(s.z, e.scaleZ);
							m.initScale(sx, sy, sz);
						}
					}
					else
						m.initScale(e.scaleX, e.scaleY, e.scaleZ);

					inline function radians(deg: Float) return hxd.Math.degToRad(deg);
					var rot = anim.rotation;
					if(rot != null)
						m.rotate(
							radians(eval(rot.x, e.rotationX)),
							radians(eval(rot.y, e.rotationY)),
							radians(eval(rot.z, e.rotationZ)));
					else if(e.rotationX != 0 || e.rotationY != 0 || e.rotationZ != 0)
						m.rotate(radians(e.rotationX), radians(e.rotationY), radians(e.rotationZ));

					var pos = anim.position;
					if(pos != null)
						m.translate(eval(pos.x, e.x), eval(pos.y, e.y), eval(pos.z, e.z));
					else
						m.translate(e.x, e.y, e.z);
					obj.setTransform(m);
				}

				if(anim.visibility != null) {
					var visible = anim.elt.visible;
					#if editor
					var editor = anim.elt.shared.editor;
					visible = visible && (editor?.isVisible(anim.elt) ?? true);
					#end
					obj.visible = visible && evaluator.getFloat(anim.visibility, t) > 0.5;
				}

				if(anim.color != null) {
					switch(anim.color) {
						case VCurve(_) | VParamCurve(_):
							for(mat in obj.getMaterials())
								mat.color.a = evaluator.getFloat(anim.color, t);
						default:
							for(mat in obj.getMaterials())
								mat.color.load(evaluator.getVector(anim.color, t, tempVec));
					}
				}

				if( anim.additionalProperties != null ) {
					switch(anim.additionalProperties) {
						case None :
						case PointLight( color, power, size, range ) :
							var l = Std.downcast(obj, h3d.scene.pbr.PointLight);
							if( l != null ) {
								if( color != null ) {
									var v = evaluator.getVector(color, t, tempVec);
									l.color.set(v.x, v.y, v.z);
								}
								if( power != null ) l.power = evaluator.getFloat(power, t);
								if( size != null ) l.size = evaluator.getFloat(size, t);
								if( range != null ) l.range = evaluator.getFloat(range, t);
							}
						case DirLight(color, power):
							var l = Std.downcast(obj, h3d.scene.pbr.DirLight);
							if( l != null ) {
								if( color != null ) {
									var v = evaluator.getVector(color, t, tempVec);
									l.color.set(v.x, v.y, v.z);
								}
								if( power != null ) l.power = evaluator.getFloat(power, t);
							}
						case SpotLight(color, power, range, angle, fallOff):
							var l = Std.downcast(obj, h3d.scene.pbr.SpotLight);
							if( l != null ) {
								if( color != null ) {
									var v = evaluator.getVector(color, t, tempVec);
									l.color.set(v.x, v.y, v.z);
								}
								if( power != null ) l.power = evaluator.getFloat(power, t);
								if( range != null ) l.range = evaluator.getFloat(range, t);
								if( angle != null ) l.angle = evaluator.getFloat(angle, t);
								if( fallOff != null ) l.fallOff = evaluator.getFloat(fallOff, t);
							}
					}
				}
			}
		}

		if (effects != null) {
			for (e in effects)
				@:privateAccess e.updateInstance();
		}
	}


	public function stop(instant: Bool = false, onEnd: () -> Void = null) {
		this.onEnd = onEnd;
		playState = End;
		if (loopEnd < 0 || loopEnd == duration)
			instant = true;
		if (instant == true) {
			if (localTime < duration)
				setTimeInternal(startDelay + duration / localSpeed(), 0, true, true);
		} else {
			stopTime = localTime;
		}
	}

	function initEvents(elt: PrefabElement, ?out : Array<Event.EventInstance> ) : Array<Event.EventInstance> {
		if (elt == null || @:privateAccess !elt.shouldBeInstanciated() || elt.findFirstLocal3d() == null)
			return out;

		if( Std.isOfType(elt, IEvent) ) {
			var asEvent = cast(elt, IEvent);
			var eventObj = asEvent.prepare();
			if(eventObj != null) {
				if(out == null) out = [];
				out.push(eventObj);
			}
		}

		for(child in BaseFXTools.getAnimatedChildren(elt)) {
			out = initEvents(child, out);
		}
		return out;
	}

	function initEmitters(elt: PrefabElement) {
		if (emitters != null)
			emitters.resize(0);

		function rec(elt: PrefabElement) {
			if(!elt.enabled) return;
			var em = Std.downcast(elt, hrt.prefab.fx.Emitter);
			if(em != null)  {
				var local3d = Object3D.getLocal3d(em);
				if (local3d != null) {
					if(emitters == null) emitters = [];
					var emobj : hrt.prefab.fx.Emitter.EmitterObject = cast local3d;
					emobj.setRandSeed(randSeed);
					emitters.push(emobj);
				}
			}
			else {
				for(c in BaseFXTools.getAnimatedChildren(elt)) {
					rec(c);
				}
			}
		}
		rec(elt);
	}

	function initConstraints(elt : PrefabElement ){
		if(elt == null || @:privateAccess !elt.shouldBeInstanciated()) return;
		var co = Std.downcast(elt, hrt.prefab.l3d.Constraint);
		if(co != null) {
			if(constraints == null) constraints = [];
			constraints.push(co);
		}

		var sub = Std.downcast(elt, SubFX);
		if (sub != null) {
			initConstraints(sub.refInstance);
		}
		for(c in elt.children) {
			initConstraints(c);
		}
	}

	public function resolveConstraints( caster : h3d.scene.Object ) {
		if( constraints == null ) return;
		for( co in constraints ) {
			if( !co.enabled )
		 		continue;

			var objectName = co.object.split(".").pop();
			var targetName = co.target.split(".").pop();

			var isInFX = co.object.split(".")[1] == "FXRoot";
			var srcObj = objectName == "FXRoot" ? this : isInFX ? this.getObjectByName(objectName) : caster.getObjectByName(objectName);
			var targetObj = caster.getObjectByName(targetName);
			if( srcObj != null && targetObj != null ) {
				srcObj.follow = targetObj;
				srcObj.followPositionOnly = co.positionOnly;
			}
		}
	}

	override function onRemove() {
		if ( effects != null ) {
			var scene = getScene();
			if ( scene != null ) {
				for (rfx in effects) {
					if (@:privateAccess rfx.instance == null)
						continue;
					scene.renderer.effects.remove(@:privateAccess rfx.instance);
				}
			}
		}

		if (shaderTargets != null)
			for (st in shaderTargets)
				st.remove();

		super.onRemove();
	}
}

enum abstract ParameterType(String) {
	var TBlend;
}
typedef Parameter = {
	var type: ParameterType;
	var name: String;
	var color: Int;
	var def: Dynamic;
};

@:prefabHideInAddMenu
class FX extends Object3D implements BaseFX {

	@:s public var duration : Float;
	@:s public var startDelay : Float = 0.0;
	@:c public var scriptCode : String;
	@:s public var cullingRadius : Float;
	@:s public var cullingDistance : Float;
	@:s public var markers : Array<{t: Float}> = [];

	@:s public var parameters : Array<Parameter> = [];

	@:persist var animData : AnimData;

	function getAnimData(root: PrefabElement) : AnimData {
		#if !(editor || editor_hl)
		if(animData != null)
			return animData;
		#end
		return animData = new AnimData(root);
	}

	#if editor
	static var identRegex = ~/^[A-Za-z_][A-Za-z0-9_]*$/;
	#end

	public function new(parent:Prefab, contextShared: ContextShared) {
		super(parent, contextShared);
		duration = 5.0;
		cullingRadius = 3.0;
		version = VERSION;
	}

	/**
		Version of the data of an FX, saved on its root (and on an emitter out of any FX), 0 when missing.
		Older data is upgraded when its file is read (`upgradeFile`) with `-D fx-migration`. Without it, the data must be
		current (`checkVersion`).
	**/
	public static inline var VERSION = 2;

	/** The version of the loaded data (0 when missing in the data), `VERSION` for an FX created in code **/
	@:s public var version : Int = 0;

	/** Whether `p` is in FX data: under an FX, or under an emitter out of any FX (the root of its FX data) **/
	public static function inFXData( p : Prefab ) {
		return p.findParent(Prefab, c -> c is BaseFX || c is Emitter || c is Emitter2D) != null;
	}

	#if fx_migration
	/**
		Upgrades in place `data`, the data of the file `path` as it is stored, when it is read (`hrt.prefab.Resource`):
		its FX data and the overrides of its references (`readRaw` reads the files they override, as they are stored).
		Prefabs are only loaded from current data: read from a file this way, or serialized from loaded prefabs (copy / paste, undo...).
	**/
	public static function upgradeFile( data : Dynamic, path : String, readRaw : String -> Dynamic ) {
		hide.tools.migrate.Migrate.upgradeOnRead(data, path, readRaw);
	}
	#end

	/**
		Without `-D fx-migration` the files are not upgraded when they are read: the FX data of a project not migrated
		is a mistake, caught when the FX is made.
	**/
	public static function checkVersion( p : Prefab, version : Int ) {
		if( version != VERSION )
			throw '${p.shared.currentPath} ${p.getAbsPath()}: FX data of version $version, this build reads version $VERSION. '
				+ 'Migrate the project with the hide migration tool (hide/migrate.hxml), or upgrade it on load with -D fx-migration';
	}

	public static function inFX( p : Prefab ) {
		return p.findParent(Prefab, c -> c is BaseFX, true) != null;
	}

	override function copy( obj : Prefab ) {
		super.copy(obj);
	}

	override function make( ?sh:hrt.prefab.Prefab.ContextMake) : Prefab  {
		#if !fx_migration
		checkVersion(this, version);
		#end
		var prevClone = shared.cloneShaders;
		shared.cloneShaders = true;
		var fromRef = shared.parentPrefab != null;
		var useFXRoot = #if editor fromRef #else true #end;
		var root = BaseFXTools.getFXRoot(this);
		var r = null;
		if(useFXRoot && root != null){
			var childrenBackup = _children;
			_children = [root];
			r = super.__makeInternal(sh);
			_children = childrenBackup;
		}
		else
			r = super.__makeInternal(sh);
		shared.cloneShaders = prevClone;
		return r;
	}

	override function makeObject(parent3d:h3d.scene.Object):h3d.scene.Object {
		var fxanim = createInstance(parent3d);
		fxanim.duration = duration;
		fxanim.cullingRadius = cullingRadius;
		fxanim.cullingDistance = cullingDistance > 0 ? cullingDistance : FXAnimation.defaultCullingDistance;

		var p = fxanim.parent;
		while(p != null) {
			var fx = Std.downcast(p, FXAnimation);
			if(fx != null) {
				fxanim.parentFX = fx;
				break;
			}
			p = p.parent;
		}

		var fromRef = shared.parentPrefab != null;
		#if editor
		// only play if we are as a reference
		if( fromRef ) fxanim.playSpeed = 1.0;
		#else
		fxanim.playSpeed = 1.0;
		#end

		return fxanim;
	}

	override function updateInstance(?propName : String ) {
		super.updateInstance(null);
		var fxanim = Std.downcast(local3d, FXAnimation);
		fxanim.duration = duration;
		fxanim.cullingRadius = cullingRadius;

		fxanim.setParameters(parameters);
	}

	public override function postMakeInstance() {
		var root = BaseFXTools.getFXRoot(this);
		var fxAnim = Std.downcast(local3d, FXAnimation);
		if (fxAnim == null)
			return;

		fxAnim.init(this, root);
	}

	public function setTarget(target : h3d.scene.Object) {
		for (shaderTarget in this.findAll(hrt.prefab.fx.ShaderTarget))
			shaderTarget.target = target;
	}

	function createInstance(parent: h3d.scene.Object) : FXAnimation {
		return new FXAnimation(parent);
	}

	#if (editor || editor_hl)

	override function onEditorTreeChanged(child: Prefab) : hrt.prefab.Prefab.TreeChangedResult {
		return Rebuild;
	}

	#end

	#if editor

	public function refreshObjectAnims() : Void {
		Std.downcast(local3d, FXAnimation).rebuildAnims(this);
	}

	override function edit( ctx : hide.prefab.EditContext ) {
		var props = new hide.Element('
			<div class="group" name="FX Scene">
				<dl>
					<dt>Duration</dt><dd><input type="number" value="0" field="duration"/></dd>
					<dt>Culling radius</dt><dd><input type="number" field="cullingRadius"/></dd>
					<dt>Culling distance</dt><dd><input type="number" field="cullingDistance"/></dd>
				</dl>
			</div>');
		ctx.properties.add(props, this, function(pname) {
			ctx.onChange(this, pname);
		});

		var param = new hide.Element('
			<div class="group flex-props fx-params" name="Parameters">
				<dl id="params">
				</dl>
				<dl>
				<dt></dt><dd><input type="button" value="Add Parameter" id="addParamButton"/></dd>
				</dl>
			</div>
		'
		);

		function isParameterNameUnique(name: String) {
			for (p in parameters) {
				if (p.name == name) return false;
			}
			return true;
		}

		function rebuildParameters() {
			var params = param.find("#params");
			(params.get(0):Dynamic).replaceChildren();
			if (parameters != null) {
				for (i => p in parameters) {
					var line = new hide.Element('<div class="hover-parent"/>');
					line.appendTo(params);
					var elem = new hide.Element('<dt class="flex"><div id="color"></div><span id="name" contenteditable class="fill"></span></dt>').appendTo(line);
					var editable = new hide.comp.ContentEditable(null, elem.find("#name"));
					editable.value = p.name;
					editable.spellcheck = false;
					editable.onChange = function(v: String) {
						var error = false;
						if (!identRegex.match(v)) {
							hide.Ide.inst.quickMessage('Parameter name "$v" is not a valid identifier');
							error = true;
						}
						else if (!isParameterNameUnique(v)) {
							hide.Ide.inst.quickMessage('Parameter "$v" already exists');
							error = true;
						}
						if (error) {
							editable.value = p.name;
							return;
						}

						var old = p.name;
						var fn = function(isUndo: Bool) {
							var from = isUndo ? v : old;
							var to = isUndo ? old : v;
							p.name = to;

							// rename all curves driven by this param
							var curves = flatten(Curve);
							for (c in curves) {
								if (c.param == from) {
									c.param = to;
								}
							}

							editable.value = p.name;
							ctx.onChange(this, "parameters");
							ctx.rebuildPrefab(this);
						}
						ctx.properties.undo.change(Custom(fn));
						fn(false);
					};

					var colorPicker = new hide.comp.ColorPicker.ColorBox(null, elem.find("#color"), true, false);
					colorPicker.value = p.color;
					colorPicker.element.width(8);
					colorPicker.element.height(16);
					var lastColor = p.color;
					colorPicker.onChange = function(temp: Bool) {
						if (temp) {
							p.color = colorPicker.value;
							ctx.onChange(this, "parameters");
						}
						else {
							var old = lastColor;
							var current = colorPicker.value;
							var fn = function(isUndo : Bool) {
								p.color = isUndo ? old : current;
								colorPicker.value = p.color;
								ctx.rebuildPrefab(this, false);
							}
							ctx.properties.undo.change(Custom(fn));
							fn(false);
						}
					}

					var dd = new hide.Element('<dd class="flex">').appendTo(line);
					var range = new hide.comp.Range(dd, new hide.Element('<input min="0" max="1" type="range"/>'));
					var btn = new hide.Element('<div class="tb-group small hover-reveal"><div class="button2"><div class="icon ico ico-times"></div></div></div>').appendTo(dd);
					btn.find(".button2").get(0).onclick = function(e) {
						var fn = function(isUndo: Bool) {
							if (!isUndo) {
								parameters.splice(i, 1);
							}
							else {
								parameters.insert(i, p);
							}
							rebuildParameters();
							ctx.onChange(this, "parameters");
						}
						ctx.properties.undo.change(Custom(fn));
						fn(false);
					}

					range.value = p.def;
					var lastDef = p.def;
					range.onChange = function(temp: Bool) {
						if (temp) {
							p.def = range.value;
							ctx.onChange(this, "parameters");
						}
						else {
							var old = lastDef;
							var current = range.value;
							lastDef = current;
							var fn = function(isUndo: Bool) {
								p.def = isUndo ? old : current;
								range.value = p.def;
								ctx.onChange(this, "parameters");
							}
							ctx.properties.undo.change(Custom(fn));
							fn(false);
						}
					}
				}
			}
		}



		param.find("#addParamButton").get(0).onclick = (_) -> {

			var color = hrt.impl.ColorSpace.HSLtoiRGB(new h3d.Vector4((parameters.length * 0.618033988749895) % 1.0, 0.75, 0.5), null).toInt(false);
			var paramName = "newParam";
			var i = 0;
			while (!isParameterNameUnique(paramName)) {
				i ++;
				paramName = 'newParam$i';
			}
			var newElem = {type: TBlend, name: paramName, color: color, def: 0.0};
			var fn = function(isUndo: Bool) {
				if (!isUndo) {
					parameters.push(newElem);
				} else {
					parameters.pop();
				}
				ctx.onChange(this, "parameters");
				rebuildParameters();
			}
			ctx.properties.undo.change(Custom(fn));
			fn(false);
		};

		ctx.properties.add(param);

		rebuildParameters();

	}

	override function getHideProps() : hide.prefab.HideProps {
		return { icon : "cube", name : "FX", allowParent: _ -> false};
	}
	#end

	// TOCO(ces) : restore extension support
	static var _ = Prefab.register("fx", FX, "fx");
}

class DebugFXShader extends hxsl.Shader {
	static var SRC = {
		@param var color : Vec4;

		@:import h3d.shader.ColorSpaces;
		@const var reverseDepth : Bool;


		var output : { color : Vec4 };
		function fragment() {
			var c = color.rgb;

			output.color.rgb = hsv2rgb(color.rgb);
			if (output.color.a < 0.01)
				discard;
			output.color.a = 1.0;
		}
	}
}
class Desaturate extends h3d.shader.ScreenShader {
	static var SRC = {
		@param var texture: Sampler2D;

		function fragment() {
			var input = texture.get(calculatedUV);
			pixelColor.rgb = vec3((input.r + input.g + input.g) / 3.0);
		}
	}
}

class DesaturateRFX implements h3d.impl.RendererFX {
	var desaturatePass = new h3d.pass.ScreenFx(new Desaturate());
	public var enabled: Bool = true;

	public function new() {

	}

	public function start(r : h3d.scene.Renderer) {
	}

	public function begin(r : h3d.scene.Renderer, step: h3d.impl.RendererFX.Step) {
		if (step == Overlay) {
			var pbr = Std.downcast(r, h3d.scene.pbr.Renderer);
			desaturatePass.shader.texture = @:privateAccess pbr.textures.ldr;
			desaturatePass.render();
		}
	}

	public function end(r : h3d.scene.Renderer, step: h3d.impl.RendererFX.Step) {

	}

	public function dispose() : Void {};

	// Volumetric RFX
	public function modulate( t : Float ) : h3d.impl.RendererFX {
		return this;
	};

	public function transition( r1 : h3d.impl.RendererFX, r2 : h3d.impl.RendererFX ) : h3d.impl.RendererFX.RFXTransition {
		return {effect: this, setFactor : (f: Float) -> {}}
	};
}