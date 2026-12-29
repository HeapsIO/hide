package hide.html.comp;

import hide.html.WebComponent;

/**
	Lays out its `<label>text<input/></label>` children in two aligned columns : right aligned texts (up to 100px wide, then wrapped), and inputs filling the remaining width.
	Other children span both columns.
**/
@:keep
class Form extends WebComponent {
	public function new() {
		super();
		var root = attachShadow({mode: OPEN});
		adoptStyleSheets([styleSheet]);
		root.append(js.Browser.document.createSlotElement());
	}

	static var _ = register(Form, "hide-form");
}
