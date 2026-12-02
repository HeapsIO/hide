package hrt.prefab.rfx;

@:prefabIcon(hrt.ui.HuiRes.ui.icons.prefab.renderer_fx)
@:prefabName("Renderer FX")
@:prefabCategory("RFX")
class RendererFX extends Prefab implements h3d.impl.RendererFX {

	@:s var enableInEditor = true;

	var instance : RendererFX;
	var sourceRfx : RendererFX;

	function isInstance() {
		return sourceRfx != null;
	}

	public function start( r : h3d.scene.Renderer ) {
	}

	public function begin( r : h3d.scene.Renderer, step : h3d.impl.RendererFX.Step ) {
	}

	public function end( r : h3d.scene.Renderer, step : h3d.impl.RendererFX.Step ) {
	}

	static function resolveInstance( r : h3d.impl.RendererFX ) : RendererFX {
		var rfx : RendererFX = cast r;
		var i = rfx.isInstance() ? rfx : rfx.instance;
		if( i == null )
			throw "RendererFX is not made";
		return i;
	}

	public final function transition( r1 : h3d.impl.RendererFX, r2 : h3d.impl.RendererFX ) : h3d.impl.RendererFX.RFXTransition {
		var i1 = resolveInstance(r1);
		var i2 = resolveInstance(r2);
		var c : RendererFX = cast i1.clone(null, i1.shared, false);
		var setFactor = c.transitionImpl(i1, i2);
		if( setFactor == null )
			return { effect : i2, setFactor : (f : Float) -> {} };
		return { effect : c, setFactor : setFactor, dispose : c.dispose };
	}

	/**
		Runs once on the transition effect, a clone of `r1`. Returns its `setFactor`, or null to switch to `r2` instantly.
	**/
	function transitionImpl( r1 : RendererFX, r2 : RendererFX ) : Null<Float -> Void> {
		return null;
	}

	public final function modulate( t : Float ) : h3d.impl.RendererFX {
		var i = resolveInstance(this);
		i.modulateImpl(t);
		return i;
	}

	/**
		Runs on an instance. Base values are read from `sourceRfx`.
	**/
	function modulateImpl( t : Float ) {
	}

	function checkEnabled() {
		return enabled #if editor && enableInEditor && !inGameOnly #end;
	}

	override public function make( ?sh:hrt.prefab.Prefab.ContextMake ) : Prefab {


		if (!shouldBeInstanciated())
			return this;

		makeInstance();
		for (c in children)
			makeChild(c);
		postMakeInstance();
		updateInstance();

		return this;
	}

	override function makeInstance() {
		instance = cast this.clone();
		// unlink this.props and instance.props for ScreenShaderGraph
		// because props is cloned by ref
		instance.props = {};
		instance.sourceRfx = this;
	}

	override function updateInstance(?propName : String) {
		if (instance != null) {
			if (propName != null && propName != "props") {
				Reflect.setField(instance, propName, Reflect.field(this, propName));
				return;
			}

			for (f in Reflect.fields(this)) {
				if (f != "props" && f != "sourceRfx")
					Reflect.setField(instance, f, Reflect.field(this, f));
			}
		}
	}

	override function dispose() {
		if (this.instance != null) {
			var scene = this.instance.shared.root3d?.getScene();

			if(scene != null)
				scene.renderer.effects.remove(this.instance);

			var i = this.instance;
			this.instance = null;
			i.dispose();
		}

		super.dispose();
	}

	override function edit2(ctx:hrt.prefab.EditContext2) {
		ctx.build(
			<checkbox field={enableInEditor}/>
		);
	}

	#if editor
	override function getHideProps() : hide.prefab.HideProps {
		return { name : Type.getClassName(Type.getClass(this)).split(".").pop(), icon : "plus-circle" };
	}

	override function edit(ctx:hide.prefab.EditContext) {
		ctx.properties.add(new hide.Element('
		<dl>
			<dt>Enable in Hide</dt><dd><input type="checkbox" field="enableInEditor"/></dd>
		</dl>
		'), this);
	}
	#end

}