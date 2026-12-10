package hide.html.comp;

import hide.html.WebComponent;

/**
	Number field edited by dragging horizontally (Shift : precise, Ctrl : fast), by clicking its hover arrows (one `step`), or by typing after a click.
	The drag is linear in the space of `expScale` (x = s^l) or `polyScale` (x = l^s) when set.
	The native `input` event bubbles while typing.
	Styled by `--slider-height`, `--slider-background`, `--slider-foreground`, `--slider-border-color` and `--slider-range-fill`.
**/
@:keep
class Slider extends WebComponent {
	@:attr public var unit : Null<String>;

	public var value(default, set) : Float;
	public var min(default, set) : Null<Float>;
	public var max(default, set) : Null<Float>;

	/**
		Drag speed, in linear units per pixel. Defaults to 1/1000 of the range, or 0.01.
	**/
	public var step : Null<Float>;
	public var int(default, set) : Bool;
	public var wrap : Bool;
	public var expScale(default, set) : Null<Float>;
	public var polyScale(default, set) : Null<Float>;

	/**
		Fills the background up to `value` when `min` and `max` are set.
	**/
	public var showRange(default, set) : Bool;

	/**
		Displays "---" instead of `value`.
	**/
	public var indeterminate(default, set) : Bool;

	var input : js.html.InputElement;
	var unitElement : js.html.SpanElement;

	/**
		Called with the new value when the user slides (`isTemporary` until the pointer is released) or types it (`doSnap` false).
	**/
	public dynamic function onValueChange(v : Float, isTemporary : Bool, doSnap : Bool) {
	}

	public function new() {
		super();
		var root = attachShadow({mode: OPEN});
		adoptStyleSheets([styleSheet]);

		input = js.Browser.document.createInputElement();
		root.append(input);
		value = 0;

		function createButton(className : String) {
			var button = js.Browser.document.createButtonElement();
			button.className = className;
			button.tabIndex = -1;
			var icon = js.Browser.document.createElement("hide-icon");
			icon.setAttribute("icon", HideRes.icon.chevron_right.entry.path);
			button.append(icon);
			root.append(button);
			return button;
		}
		var decrementButton = createButton("decrement");
		var incrementButton = createButton("increment");

		function clampLinear(v : Float) : Float {
			var min = min != null ? valueToLinear(min) : null;
			var max = max != null ? valueToLinear(max) : null;
			if (wrap && min != null && max != null) {
				var size = max - min;
				return ((v - min + size) % size) + min;
			}
			if (min != null)
				v = hxd.Math.max(v, min);
			if (max != null)
				v = hxd.Math.min(v, max);
			return v;
		}

		var pressed = false;
		var dragging = false;
		var direction = 0;
		var startX = 0.0;
		var lastX = 0.0;
		var ignoreLockedMoves = 0;
		var subPixelSlide = 0.0;
		var startValueLinear = 0.0;
		var slideValue = 0.0;

		// The document sees the shadow host as the locked element
		function isLocked() {
			return ownerDocument.pointerLockElement == cast this;
		}

		// The lock is granted asynchronously : it can arrive after the release
		function onLockChange(e : js.html.Event) {
			js.Browser.console.log('[SliderLock] ${Std.int(js.Browser.window.performance.now())} ${e.type} locked=${isLocked()} dragging=$dragging'); // TEMP
			if (!isLocked()) {
				if (!dragging) {
					ownerDocument.removeEventListener("pointerlockchange", onLockChange);
					ownerDocument.removeEventListener("pointerlockerror", onLockChange);
				}
				return;
			}
			if (!dragging) {
				ownerDocument.exitPointerLock();
				return;
			}
			// The first movements after the lock are wrong, sometimes by hundreds of pixels
			ignoreLockedMoves = 2;
		}

		function endDrag() {
			js.Browser.console.log('[SliderLock] ${Std.int(js.Browser.window.performance.now())} end dragging=$dragging locked=${isLocked()}'); // TEMP
			pressed = false;
			dragging = false;
			if (isLocked())
				ownerDocument.exitPointerLock();
		}

		root.addEventListener("pointerdown", (e : js.html.PointerEvent) -> {
			var button = (cast e.target : js.html.Element).closest("button");
			if (e.button != 0 || (e.target != input && button == null))
				return;

			direction = button == null ? 0 : button == incrementButton ? 1 : -1;

			e.preventDefault();
			e.stopPropagation();

			input.setPointerCapture(e.pointerId);
			pressed = true;
			dragging = false;
			startX = lastX = e.clientX;
			subPixelSlide = 0;
			startValueLinear = valueToLinear(value);
		});

		root.addEventListener("pointermove", (e : js.html.PointerEvent) -> {
			if (!pressed)
				return;

			e.preventDefault();
			e.stopPropagation();

			// clientX is frozen while locked, movementX is only reliable while locked
			var dx = 0.0;
			if (isLocked()) {
				if (ignoreLockedMoves > 0) {
					ignoreLockedMoves--;
					return;
				}
				dx = e.movementX / ownerDocument.defaultView.devicePixelRatio;
			} else {
				dx = e.clientX - lastX;
				lastX = e.clientX;
			}

			if (!dragging) {
				if (hxd.Math.abs(e.clientX - startX) < 3)
					return;
				dragging = true;
				ownerDocument.addEventListener("pointerlockchange", onLockChange);
				ownerDocument.addEventListener("pointerlockerror", onLockChange);
				js.Browser.console.log('[SliderLock] ${Std.int(js.Browser.window.performance.now())} request locked=${isLocked()}'); // TEMP
				var request : js.lib.Promise<Any> = (cast input).requestPointerLock(); // TEMP
				request?.catchError(err -> js.Browser.console.log('[SliderLock] ${Std.int(js.Browser.window.performance.now())} rejected: ${err.name} ${err.message}')); // TEMP
			}

			var min = min != null ? valueToLinear(min) : null;
			var max = max != null ? valueToLinear(max) : null;

			var mult : Null<Float> = int ? null : step;
			if (min != null && max != null && mult == null) {
				mult = (max - min) / 1000.0;
			}
			if (mult == null) {
				if (int) {
					mult = 0.01 * (step ?? 1.0);
				} else {
					mult = 0.01;
				}
			}
			if (e.ctrlKey) mult *= 10.0;
			if (e.shiftKey) mult /= 10.0;

			subPixelSlide += dx * mult;

			var newValueLinear = clampLinear(startValueLinear + subPixelSlide);

			subPixelSlide = newValueLinear - startValueLinear;

			slideValue = linearToValue(newValueLinear);
			onValueChange(slideValue, true, true);
		});

		root.addEventListener("pointerup", (e : js.html.PointerEvent) -> {
			if (!pressed)
				return;

			e.preventDefault();
			e.stopPropagation();
			var wasDragging = dragging;
			endDrag();

			if (wasDragging) {
				onValueChange(slideValue, false, true);
			} else if (direction != 0) {
				var increment = step ?? 1.0;
				if (e.ctrlKey) increment *= 10.0;
				if (e.shiftKey) increment /= 10.0;
				onValueChange(linearToValue(clampLinear(valueToLinear(value) + direction * increment)), false, true);
			} else {
				input.focus();
				input.select();
			}
		});

		root.addEventListener("pointercancel", (e : js.html.PointerEvent) -> {
			if (!pressed)
				return;

			var wasDragging = dragging;
			endDrag();
			if (wasDragging)
				onValueChange(slideValue, false, true);
		});

		var inputSave = null;
		input.addEventListener("focus", (e : js.html.FocusEvent) -> {
			inputSave = input.value;
		});

		input.addEventListener("keydown", (e : js.html.KeyboardEvent) -> {
			if (e.key == "Enter") {
				e.preventDefault();
				e.stopPropagation();
				input.blur();
			} else if (e.key == "Escape") {
				e.preventDefault();
				e.stopPropagation();
				if (inputSave != null)
					input.value = inputSave;
				inputSave = null;
				input.blur();
			}
		});

		input.addEventListener("blur", (e : js.html.FocusEvent) -> {
			// only trigger a change if the value was edited
			if (input.value == displayValue())
				return;
			var typedValue = Std.parseFloat(input.value);
			if (Math.isNaN(typedValue)) {
				input.value = displayValue();
				return;
			}
			onValueChange(typedValue, false, false);
		});
	}

	function linearToValue(v : Float) : Float {
		if (expScale != null)
			return hxd.Math.pow(expScale, v);
		if (polyScale != null)
			return hxd.Math.pow(v, polyScale);
		return v;
	}

	function valueToLinear(v : Float) : Float {
		if (expScale != null)
			return hxd.Math.logBase(v, expScale);
		if (polyScale != null)
			return hxd.Math.pow(v, 1.0 / polyScale);
		return v;
	}

	function displayValue() : String {
		return Std.string(int ? value : hxd.Math.fmt(value));
	}

	function refresh() {
		if (indeterminate) {
			input.value = "---";
			return;
		}
		input.value = displayValue();

		if (showRange && min != null && max != null) {
			var min = valueToLinear(min);
			var max = valueToLinear(max);
			var alpha = hxd.Math.clamp((valueToLinear(value) - min) / (max - min)) * 100;
			style.setProperty("--_fill", '$alpha%');
		} else {
			style.removeProperty("--_fill");
		}
	}

	function set_unit(old : Null<String>, v : Null<String>) {
		if (v == null) {
			unitElement?.remove();
			unitElement = null;
			return;
		}
		if (unitElement == null) {
			unitElement = js.Browser.document.createSpanElement();
			unitElement.className = "unit";
			shadowRoot.append(unitElement);
		}
		unitElement.textContent = v;
	}

	function set_value(v : Float) {
		value = v;
		refresh();
		return v;
	}

	function set_min(v : Null<Float>) {
		min = v;
		refresh();
		return v;
	}

	function set_max(v : Null<Float>) {
		max = v;
		refresh();
		return v;
	}

	function set_int(v : Bool) {
		int = v;
		refresh();
		return v;
	}

	function set_expScale(v : Null<Float>) {
		expScale = v;
		refresh();
		return v;
	}

	function set_polyScale(v : Null<Float>) {
		polyScale = v;
		refresh();
		return v;
	}

	function set_showRange(v : Bool) {
		showRange = v;
		refresh();
		return v;
	}

	function set_indeterminate(v : Bool) {
		indeterminate = v;
		refresh();
		return v;
	}

	static var _ = register(Slider, "hide-slider");
}
