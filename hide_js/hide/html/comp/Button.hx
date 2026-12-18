package hide.html.comp;

import hide.html.WebComponent;

/**
	Button showing its `icon` (path from `res`) and `label` attributes, then its children, in a row. Size from the inherited `--button-size` (`big`, `medium`, `small`, `tiny`), or its own `button-<size>` class. Classes : `dropdown` (adds an arrow after the children), `small-dropdown` (narrow arrow button next to another one).
	Setting `oncheck(event, checked)` makes it a toggle : a click flips the `checked` attribute.
	Setting `onmenu(event)` calls it on click, or on hover while a popup opened from a sibling, or from an element of the same root `hide-toolbar`, is open (closing it).
**/
@:keep
class Button extends WebComponent {
	public var oncheck : (e : js.html.Event, checked : Bool) -> Void;
	public var onmenu : (e : js.html.Event) -> Void;

	@:attr public var icon : Null<String>;
	@:attr public var label : Null<String>;

	var iconElement : Icon;
	var labelElement : js.html.SpanElement;

	public function new() {
		super();
		var root = attachShadow({mode: OPEN});
		adoptStyleSheets([styleSheet]);
		root.append(js.Browser.document.createSlotElement());

		addEventListener("click", (e) -> {
			if (oncheck != null)
				oncheck(e, toggleAttribute("checked"));
			if (onmenu != null)
				onmenu(e);
		});

		function getRootToolbar(el : js.html.Element) {
			var root : js.html.Element = null;
			var toolbar = el.closest("hide-toolbar");
			while (toolbar != null) {
				root = toolbar;
				toolbar = toolbar.parentElement?.closest("hide-toolbar");
			}
			return root;
		}

		addEventListener("popuppointerover", (e : js.html.CustomEvent) -> {
			var popup : hide.comp.Popup = e.detail;
			if (onmenu == null || popup == null)
				return;

			var owner = switch (popup.getAnchor().object) {
				case Element(e): e;
				default: null;
			}
			if (owner == null || owner == this || contains(owner))
				return;

			var toolbar = getRootToolbar(this);
			var isSibling = owner.parentElement == parentElement || (toolbar != null && getRootToolbar(owner) == toolbar);
			if (!isSibling)
				return;

			popup.close();
			onmenu(e);
		});
	}

	function set_icon(old : Null<String>, v : Null<String>) {
		if (old == v)
			return;

		if (v == null) {
			iconElement?.remove();
			iconElement = null;
			return;
		}
		if (iconElement == null) {
			iconElement = Icon.create();
			shadowRoot.prepend(iconElement);
		}
		iconElement.setAttribute("icon", v);
	}

	function set_label(old : Null<String>, v : Null<String>) {
		if (old == v)
			return;

		if (v == null) {
			labelElement?.remove();
			labelElement = null;
			return;
		}
		if (labelElement == null) {
			labelElement = js.Browser.document.createSpanElement();
			labelElement.className = "label";
			if (iconElement != null)
				iconElement.after(labelElement);
			else
				shadowRoot.prepend(labelElement);
		}
		labelElement.textContent = v;
	}

	static var _ = register(Button, "hide-button");
}
