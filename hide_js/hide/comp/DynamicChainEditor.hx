package hide.comp;

class DynamicChainEditor {
	public var element(default, null) : js.html.Element;

	public function new(model : hide.view.Model, skin : h3d.scene.Skin, chain : h3d.anim.skin.DynamicChain) {
		var bonesCount = chain.getJoints(skin.getSkinData()).length;

		element = js.Browser.document.createDivElement();
		hide.html.Html.build(element, <parent class="group" name="Dynamic Chain">
			<dt>Anchor</dt><dd>${chain.anchor}</dd>
			<dt>Bones</dt><dd>${Std.string(bonesCount)}</dd>
			<dt></dt><dd><hide-button label="Delete chain" onclick={() -> model.deleteDynamicChain(skin, chain)}/></dd>
		</parent>);
	}
}
