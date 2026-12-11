package hrt.prefab.fx;

@:prefabIcon(HuiRes.ui.icons.prefab.gradient)
class Gradient extends Prefab {
	@:s public var data : hrt.impl.Gradient.GradientData = hrt.impl.Gradient.getDefaultGradientData();

	public function new(parent, shared: ContextShared) {
		super(parent, shared);
	}

	public function getColor(time: Float, ?out: h3d.Vector4) : h3d.Vector4 {
		return hrt.impl.Gradient.evalData(data, time, out);
	}

	public function makeVal() : Value {
		var g = new hrt.impl.Gradient();
		g.data = data;
		return VGradient(g);
	}

	public static function getGradient(parent: Prefab, name: String, onlyEnabled=true) : Gradient {
		var lowerName = name.toLowerCase();
		for (c in parent.children) {
			if (onlyEnabled && !c.enabled)
				continue;
			#if editor
			if (parent.shared.editor?.isHidden(c))
				continue;
			#end
			var g = Std.downcast(c, Gradient);
			if (g != null && g.name?.toLowerCase() == lowerName)
				return g;
		}
		return null;
	}

	override function edit2(ctx: hrt.prefab.EditContext2) {
		super.edit2(ctx);
		var colorModes = [for (i => mode in hrt.impl.ColorSpace.colorModes) { label: mode.name, value: i }];
		ctx.build(
			<category("Parameters")>
				<gradient label="Gradient" field={data} isEditingSettings={false} id="gradient-box"/>
				<select(["Linear", "Constant", "Cubic"]) label="Interpolation" field={data.interpolation} id="interpolation-select"/>
				<select(colorModes) label="Color Space" field={data.colorMode} id="color-mode-select"/>
			</category>
		);
		interpolationSelect.onValueChange = (_) -> gradientBox.refreshFields();
		colorModeSelect.onValueChange = (_) -> gradientBox.refreshFields();
	}

	#if editor
	override function getHideProps() : hide.prefab.HideProps {
		return { icon : "eyedropper", name : "Gradient", allowParent : FX.inFX, allowChildren : _ -> false };
	}
	#end

	static var _ = Prefab.register("fxgradient", Gradient);
}
