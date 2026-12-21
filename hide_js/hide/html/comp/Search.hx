package hide.html.comp;

import hide.html.WebComponent;

/**
	Search field with a clear button. Up / Down browse the searches typed so far.
	Focusing the host focuses the field. The `has-search` custom state matches when the field is not empty.
**/
@:keep
class Search extends WebComponent {
	@:attr public var placeholder : Null<String>;

	/**
		Setting it doesn't call `onSearch`.
	**/
	public var value(get, set) : String;

	var input : js.html.InputElement;
	var internals : hide.html.ElementInternals;

	/**
		Called on each edit (`enter` false), and when the edit is committed (`enter` true).
	**/
	public dynamic function onSearch(search : String, enter : Bool) : Void {
	}

	/**
		Called after the clear button emptied the search. Focuses the closest focusable ancestor by default.
	**/
	public dynamic function onClear() : Void {
		parentElement?.closest("[tabindex]")?.focus();
	}

	public function new() {
		super();
		var root = attachShadow(cast {mode: "open", delegatesFocus: true});
		adoptStyleSheets([styleSheet]);
		internals = attachInternals();

		hide.html.Html.build(cast root,
			<parent>
				<input id="inputElement" type="text" aria-label="Search"/>
				<hide-icon class="search-icon" icon={HideRes.icon.search.entry.path}/>
				<hide-button class="clear-button transparent button-tiny" title="Clear search" aria-label="Clear search" icon={HideRes.icon.close.entry.path} onclick={() -> {
					clear();
					onClear();
				}}/>
			</parent>
		);
		input = inputElement;

		var history : Array<String> = [];
		// Steps back from the newest search, 0 when not browsing
		var historyIndex = 0;
		var registerSignature = 0;

		input.addEventListener("input", (_) -> {
			function register(signature : Int) {
				if (signature != registerSignature || input.value == "" || history[history.length - 1] == input.value)
					return;
				history.push(input.value);
				historyIndex = 0;
			}

			registerSignature++;
			var signature = registerSignature;
			haxe.Timer.delay(() -> register(signature), 2000);
			refreshState();
			onSearch(input.value, false);
		});

		input.addEventListener("change", (_) -> onSearch(input.value, true));

		input.addEventListener("keydown", (e : js.html.KeyboardEvent) -> {
			var up = e.key == "ArrowUp";
			if (!up && (e.key != "ArrowDown" || historyIndex == 0))
				return;

			e.preventDefault();
			e.stopPropagation();

			if (history.length == 0)
				return;

			if (up)
				historyIndex = Std.int(hxd.Math.min(historyIndex + 1, history.length));
			else
				historyIndex--;
			value = historyIndex == 0 ? "" : history[history.length - historyIndex];
			onSearch(input.value, true);
		});
	}

	/**
		Empties the field and calls `onSearch`.
	**/
	public function clear() {
		value = "";
		onSearch("", true);
	}

	public function hasFocus() : Bool {
		return shadowRoot.activeElement == input;
	}

	/**
		Focuses the field and selects its text.
	**/
	public function select() {
		input.select();
		input.focus();
	}

	function refreshState() {
		if (input.value != "")
			internals.states.add("has-search");
		else
			internals.states.delete("has-search");
	}

	function get_value() : String {
		return input.value;
	}

	function set_value(v : String) : String {
		input.value = v;
		refreshState();
		return v;
	}

	function set_placeholder(old : Null<String>, v : Null<String>) {
		if (v == null)
			input.removeAttribute("placeholder");
		else
			input.placeholder = v;
	}

	static var _ = register(Search, "hide-search");
}
