package hide.comp;

class DynamicChainEditor {
	public var element(default, null) : js.html.Element;

	var model : hide.view.Model;
	var skin : h3d.scene.Skin;
	var chain : h3d.anim.skin.DynamicChain;
	var joints : Array<h3d.scene.Skin.Joint>;

	public function new(model : hide.view.Model, joints : Array<h3d.scene.Skin.Joint>) {
		this.model = model;
		this.joints = joints;
		this.skin = joints[0].skin;

		var skinData = skin.getSkinData();
		this.chain = Lambda.find(skinData.dynamicChains, (c) -> c.anchor == joints[0].name);
		this.chain ??= Lambda.find(skinData.dynamicChains, (c) -> Lambda.exists(c.getJoints(skinData), (j) -> j.joint.name == joints[0].name));

		var bonesCount = chain?.getJoints(skin.getSkinData()).length;
		var hasChain = joints.length == 1 && this.chain != null;
		element = js.Browser.document.createDivElement();
		hide.html.Html.build(element, <parent class="group" name="Dynamic Chain">
			<div if(hasChain)>
				<dt>Anchor</dt><dd>${chain.anchor}</dd>
				<dt>Bones</dt><dd>${Std.string(bonesCount)}</dd>
				<dt title="Rigidity of the bones">Stiffness</dt><dd><hide-slider id="stiffness" value={chain.stiffness} min={0} max={1} step={0.01} showRange={true}/></dd>
				<dt title="Reduction of the amplitude of the oscillation movement">Damping</dt><dd><hide-slider id="damping" value={chain.damping} min={0} max={1} step={0.01} showRange={true}/></dd>
				<dt title="Reduction factor applied on the force">Resistance</dt><dd><hide-slider id="resistance" value={chain.resistance} min={0} max={1} step={0.01} showRange={true}/></dd>
				<dt title="Elasticity of the bones">Slackness</dt><dd><hide-slider id="slackness" value={chain.slackness} min={0} max={1} step={0.01} showRange={true}/></dd>
				<dt></dt><dd><hide-button label="Delete Chain" onclick={() -> model.deleteDynamicChain(skin, chain)}/></dd>
			</div>
			<div if(!hasChain)>
				<dt></dt><dd><hide-button label="Create Chain" onclick={() -> model.createDynamicChain(skin, joints[0].name)}/></dd>
			</div>
		</parent>);

		if (hasChain) {
			var sliders = ["stiffness" => stiffness, "damping" => damping, "resistance" => resistance, "slackness" => slackness];
			for (param => slider in sliders) {
				var savedValue = slider.value;
				slider.onValueChange = (v, isTemporary, _) -> {
					slider.value = hxd.Math.clamp(v);
					Reflect.setField(this.chain, param, slider.value);

					if (!isTemporary) {
						var oldValue = savedValue;
						var newValue = slider.value;
						savedValue = newValue;
						model.undo.change(Custom((isUndo) -> {
							Reflect.setField(this.chain, param, isUndo ? oldValue : newValue);
							chain.apply(skin.getSkinData());
							model.refreshSkinJoints(skin);
						}));
					}

					chain.apply(skin.getSkinData());
				};
			}
		}
	}
}
