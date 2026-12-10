package hrt.prefab.fx;

@:prefabIcon(HuiRes.ui.icons.prefab.sub_fx)
@:prefabName("Sub FX")
@:prefabClean
class SubFX extends Reference implements hrt.prefab.fx.Event.IEvent{

	@:s public var time(default, set) : Float;
	@:s public var loop(default, set) : Bool;
	@:s public var speed(default, set) : Float = 1.0;
	@:s public var duration : Float;

	var instance : BaseFX.IFXAnimation;

	public var hidden:Bool = false;
	public var lock:Bool = false;
	public var selected:Bool = false;


	override function postMakeInstance() : Void {
		var fxanim : BaseFX.IFXAnimation = null;
		if (Std.isOfType(refInstance, FX2D))
			fxanim = Std.downcast(refInstance.findFirstLocal2d(), hrt.prefab.fx.FX2D.FX2DAnimation);
		else if (refInstance != null)
			fxanim = refInstance.findFirstLocal3d().find(o -> Std.downcast(o, hrt.prefab.fx.FX.FXAnimation));

		if(fxanim != null) {
			fxanim.startDelay = time;
			fxanim.loop = loop;
			fxanim.playSpeed = speed;
			instance = fxanim;
		}
	}

	function set_time(v) {
		#if editor
		if(instance != null)
			instance.startDelay = v;
		#end
		return time = v;
	}

	function set_speed(v) {
		#if editor
		if(instance != null)
			instance.playSpeed = v;
		#end
		return speed = v;
	}

	public function getDuration() {
		if (instance != null)
			return instance.duration / speed;
		return 0.0;
	}

	#if editor
	// stretching the strip changes the playback speed
	public function setDuration(v : Float) : Void {
		if (instance != null && instance.duration > 0 && v > 0)
			speed = instance.duration / v;
	}
	#end

	function set_loop(v) {
		#if editor
		if(instance != null)
			instance.loop = v;
		#end
		return loop = v;
	}

	public function getEventPrefab() { return this; }

	public function prepare() : Event.EventInstance {
		return {
			evt: this
		};
	}

	override function updateInstance(?propName:String) {
		super.updateInstance(propName);

		if (propName == "loop") {
			postMakeInstance();
		}
	}

	override function edit2( ctx : hrt.prefab.EditContext2 ) {
		ctx.build(
			<category("Event")>
				<slider field={time} defaultValue={0.0}/>
				<checkbox field={loop}/>
				<slider field={speed} min={0.01} defaultValue={1.0}/>
			</category>
		);
		super.edit2(ctx);
	}

	#if editor

	public function getDisplayInfo(ctx:hide.prefab.EditContext) {
		var ref : BaseFX = (Std.downcast(resolve(), FX) : BaseFX) ?? Std.downcast(resolve(), FX2D);
		return {
			label: ref != null ? new haxe.io.Path(source).file + (speed != 1 ? ' x${hxd.Math.fmt(speed)}' : "") : "null",
			length: ref != null ? ref.duration / speed : 1.0,
			loop: loop
		};
	}

	override function getHideProps() : hide.prefab.HideProps {
		return {
			icon : "play-circle", name : "SubFX"
		};
	}
	#end

	static var _ = Prefab.register("subFX", SubFX);

}