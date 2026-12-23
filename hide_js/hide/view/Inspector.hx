package hide.view;

class Inspector extends hide.ui.View<{}> {
	var inspected : hide.ui.View<Dynamic>;
	var content : js.html.Element;

	public function inspect(view : hide.ui.View<Dynamic>) {
		inspected = view;
		var inspector = view?.getInspector();

		var hidden = inspector == null;
		element[0].hidden = hidden;

		if (content == null)
			return;

		if (hidden)
			content.replaceChildren();
		else
			content.replaceChildren(inspector);
	}

	override function processKeyEvent(e : js.jquery.Event) {
		if (super.processKeyEvent(e))
			return true;
		return inspected != null && inspected.processKeyEvent(e);
	}

	override function onRebuild() {
		releaseContent();
		super.onRebuild();
	}

	override function onDisplay() {
		hide.html.Html.build(element[0],
			<hide-panel id="content" class="inspector"></hide-panel>
		);
		this.content = content;
	}

	override function destroy() {
		releaseContent();
		super.destroy();
	}

	function releaseContent() {
		content?.replaceChildren();
		content = null;
	}

	static var _ = hide.ui.View.register(Inspector, { position: Right, width: 320 });
}
