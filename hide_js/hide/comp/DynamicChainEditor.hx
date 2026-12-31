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

		var hasChain = joints.length == 1 && this.chain != null;
		var isChainAnchor = hasChain && this.chain.anchor == joints[0].name;
		var bonesCount = chain?.getJoints(skin.getSkinData()).length;

		element = js.Browser.document.createDivElement();
		hide.html.Html.build(element, <parent class="group dynamic-chain" name="Dynamic Chain">
			<div if(isChainAnchor)>
				<dt>Anchor</dt><dd>${chain.anchor}</dd>
				<dt>Bones</dt><dd>${Std.string(bonesCount)}</dd>
				<dt title="Rigidity of the bones">Stiffness</dt><dd><hide-slider id="stiffness" value={chain.stiffness} min={0} max={1} step={0.01} showRange={true}/></dd>
				<dt title="Reduction of the amplitude of the oscillation movement">Damping</dt><dd><hide-slider id="damping" value={chain.damping} min={0} max={1} step={0.01} showRange={true}/></dd>
				<dt title="Reduction factor applied on the force">Resistance</dt><dd><hide-slider id="resistance" value={chain.resistance} min={0} max={1} step={0.01} showRange={true}/></dd>
				<dt title="Elasticity of the bones">Slackness</dt><dd><hide-slider id="slackness" value={chain.slackness} min={0} max={1} step={0.01} showRange={true}/></dd>
				<dt title="Should dynamic movement be applied on existing animation movement or not">Additive</dt><dd><input id="additive" type="checkbox" checked={chain.additive}/></dd>
				<dt title="Lock axis">Lock axis</dt><dd class="checkboxs"><label>X</label><input id="lockAxisX" type="checkbox" checked={chain.lockAxis.x == 1}/><label>Y</label><input id="lockAxisY" type="checkbox" checked={chain.lockAxis.y == 1}/><label>Z</label><input id="lockAxisZ" type="checkbox" checked={chain.lockAxis.z == 1}/></dd>
				<dt title="Force applied on the bones">Force</dt><dd class="vector"><hide-slider id="forceX" value={chain.globalForce.x}/><hide-slider id="forceY" value={chain.globalForce.y}/><hide-slider id="forceZ" value={chain.globalForce.z}/></dd>
				<hide-button label="Delete Chain" onclick={() -> model.deleteDynamicChain(skin, chain)}/>
			</div>
			<div if(hasChain && !isChainAnchor)>
				<text>${joints[0].name} is set by the chain ${chain?.anchor}</text>
				<hide-button label={'Go to ${chain.anchor}'} onclick={() -> selectAnchor(model, skin, chain)}/>
			</div>
			<div if(!hasChain)>
				<hide-button label="Create Chain" onclick={() -> model.createDynamicChain(skin, joints[0].name)}/>
			</div>
		</parent>);

		if (isChainAnchor) {
			var sliders = ["stiffness" => stiffness, "damping" => damping, "resistance" => resistance, "slackness" => slackness];
			for (param => slider in sliders) {
				var savedValue = slider.value;
				slider.onValueChange = (v, isTemporary, _) -> {
					slider.value = hxd.Math.clamp(v);
					setParam(param, slider.value);
					if (!isTemporary) {
						recordUndo(param, savedValue, slider.value);
						savedValue = slider.value;
					}
				};
			}

			additive.onchange = () -> {
				setParam("additive", additive.checked);
				recordUndo("additive", !additive.checked, additive.checked);
			};

			for (input in [lockAxisX, lockAxisY, lockAxisZ]) {
				input.onchange = () -> {
					var oldValue = chain.lockAxis;
					var newValue = new h3d.Vector(lockAxisX.checked ? 1 : 0, lockAxisY.checked ? 1 : 0, lockAxisZ.checked ? 1 : 0);
					setParam("lockAxis", newValue);
					recordUndo("lockAxis", oldValue, newValue);
				};
			}

			var savedForce = chain.globalForce;
			for (slider in [forceX, forceY, forceZ]) {
				slider.onValueChange = (v, isTemporary, _) -> {
					slider.value = v;
					var force = new h3d.Vector(forceX.value, forceY.value, forceZ.value);
					setParam("globalForce", force);
					if (!isTemporary) {
						recordUndo("globalForce", savedForce, force);
						savedForce = force;
					}
				};
			}
		}
	}

	public static function selectAnchor(model : hide.view.Model, skin : h3d.scene.Skin, chain : h3d.anim.skin.DynamicChain) {
		for (data in @:privateAccess model.tree.itemMap) {
			var joint = Std.downcast(data.item, h3d.scene.Skin.Joint);
			if (joint != null && joint.skin == skin && joint.name == chain.anchor) {
				model.setSelection([joint]);
				return;
			}
		}
	}

	function setParam(param : String, value : Dynamic) {
		Reflect.setField(chain, param, value);
		chain.apply(skin.getSkinData());
	}

	function recordUndo(param : String, oldValue : Dynamic, newValue : Dynamic) {
		model.undo.change(Custom((isUndo) -> {
			setParam(param, isUndo ? oldValue : newValue);
			model.refreshSkinJoints(skin);
		}));
	}
}
