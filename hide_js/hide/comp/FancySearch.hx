package hide.comp;

typedef SearchRanges = Array<Int>;

typedef SearchQuery = Array<String>;
class FancySearch extends hide.comp.Component {
	var open = false;
	var input : js.html.InputElement;

	var thresholdRegister : Int = 2000; // ms
	var currentRegisterSignature : Int = 0;
	var searchHistory : Array<String> = [];
	var searchIdx : Int = 0;

	public override function new(parent: Element = null, target: Element = null) {
		var el = new hide.Element('
			<fancy-search>
				<input type="text" class="search-field">
				<fancy-icon class="search-icon fi-search"></fancy-icon>
			</fancy-search>
		');
		if (target != null) {
			target.replaceWith(el);
		}
		super(parent, el);

		input = cast element.get(0).querySelector(".search-field");

		var clearButton = hide.html.comp.Button.create();
		clearButton.className = "clear-button transparent button-tiny";
		clearButton.title = "Clear search";
		clearButton.setAttribute("aria-label", "Clear search");
		clearButton.icon = Std.string(HideRes.icon.close);
		clearButton.onclick = (_) -> {
			setValue("");
			onClear();
		}
		element.get(0).append(clearButton);

		input.addEventListener("input", refreshClearButton);

		input.oninput = (e) -> {
			function register(signature : Int) {
				if (signature != currentRegisterSignature || input.value == "" || searchHistory[searchHistory.length - 1] == input.value)
					return;
				searchHistory.push(input.value);
				searchIdx = searchHistory.length - 1;
			}

			currentRegisterSignature++;
			haxe.Timer.delay(() -> register(currentRegisterSignature), thresholdRegister);
			onSearch(e.target.value, false);
		}

		input.onchange = (e) -> {
			onSearch(e.target.value, true);
		}

		input.onkeydown = (e) -> {
			var down = e.keyCode == 40;
			var up = e.keyCode == 38;

			if (!down && !up)
				return;

			e.preventDefault();
			e.stopPropagation();

			if (searchHistory.length == 0)
				return;

			if (up) {
				searchIdx = Std.int(hxd.Math.max(0, searchIdx - 1));
				input.value = searchHistory[searchIdx];
				refreshClearButton();
				onSearch(e.target.value, true);
			}

			if (down) {
				searchIdx = Std.int(hxd.Math.min(searchIdx + 1, searchHistory.length));
				input.value = searchIdx == searchHistory.length ? "" : searchHistory[searchIdx];
				refreshClearButton();
				onSearch(e.target.value, true);
			}
		}
	}

	function refreshClearButton() {
		element.get(0).classList.toggle("has-search", input.value != "");
	}

	public function getValue() {
		return input.value;
	}

	public function setValue(value: String) {
		input.value = value;
		refreshClearButton();
		onSearch(value, true);
	}

	public dynamic function onSearch(search: String, enter: Bool) : Void {};

	/** Called after the clear button emptied the search. Focuses the closest focusable ancestor by default. **/
	public dynamic function onClear() : Void {
		element.get(0).parentElement?.closest("[tabindex]")?.focus();
	}

	public function hasFocus() : Bool {
		return js.Browser.document.activeElement ==  input;
	}

	public function blur() : Void {
		input.blur();
	}

	public function focus() : Void {
		input.select();
		input.focus();
	}

	public static function createSearchQuery(search: String, spaceIsAnd: Bool = true) : SearchQuery {
		if (search == null || search == "")
			return null;

		return if (spaceIsAnd) {
			StringTools.trim(search).split(" ");
		} else {
			[search];
		}
	}

	public static function computeSearchRanges(haystack: String, query: SearchQuery, caseSensitive: Bool = false) : SearchRanges {
		if (query == null)
			return null;

		var ranges : SearchRanges = [];
		for (needle in query) {
			var startPos = ranges[0] == 0 ? ranges[1] : 0;
			while(true) {
				var pos = haystack.toLowerCase().indexOf(needle, startPos);
				if (pos < 0)
					return null;

				// skip the ranges we already matched
				for (i in 0...ranges.length>>1) {
					if (pos >= ranges[2*i] && pos < ranges[2*i+1]) {
						startPos = ranges[2*i+1];
						continue;
					}
				}

				ranges.push(pos);
				ranges.push(pos + needle.length);
				break;
			}
		}
		if (ranges.length==0)
			return null;

		// Sort the array of ranges
		for (i in 0...ranges.length >> 1) {
			for (j in i*2...ranges.length >> 1) {
				if (ranges[i*2] > ranges[j*2]) {
					var swap1 = ranges[i*2];
					var swap2 = ranges[i*2+1];

					ranges[i*2] = ranges[j*2];
					ranges[i*2+1] = ranges[j*2+1];

					ranges[j*2] = swap1;
					ranges[j*2+1] = swap2;
				}
			}
		}
		return ranges;
	}
}