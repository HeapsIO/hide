package hide.html.comp;

import hide.html.WebComponent;

/**
	Number field edited by dragging horizontally (Shift : precise, Ctrl : fast), or by typing after a click.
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
	public dynamic function onSlide(v : Float, isTemporary : Bool, doSnap : Bool) {
	}

	public function new() {
		super();
		var root = attachShadow({mode: OPEN});
		adoptStyleSheets([styleSheet]);

		input = js.Browser.document.createInputElement();
		root.append(input);
		value = 0;

		var capture = false;
		var hasMoved = false;
		var ignoreMoveEvents = 2;
		var subPixelSlide = 0.0;
		var startValueLinear = 0.0;
		var slideValue = 0.0;
		input.addEventListener("pointerdown", (e : js.html.PointerEvent) -> {
			if (e.button != 0)
				return;

			e.preventDefault();
			e.stopPropagation();

			input.setPointerCapture(e.pointerId);
			input.requestPointerLock();
			subPixelSlide = 0;
			startValueLinear = valueToLinear(value);
			capture = true;
			hasMoved = false;
			ignoreMoveEvents = 2;
		});

		input.addEventListener("pointermove", (e : js.html.PointerEvent) -> {
			if (!capture)
				return;

			// Ignore nth move events to remove some weirdness with display scaling
			if (ignoreMoveEvents > 0) {
				ignoreMoveEvents--;
				return;
			}

			e.preventDefault();
			e.stopPropagation();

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

			subPixelSlide += e.movementX / ownerDocument.defaultView.devicePixelRatio * mult;

			var newValueLinear = startValueLinear + subPixelSlide;

			if (wrap && min != null && max != null) {
				var size = max - min;
				newValueLinear = ((newValueLinear - min + size) % size) + min;
			} else {
				if (min != null)
					newValueLinear = hxd.Math.max(newValueLinear, min);
				if (max != null)
					newValueLinear = hxd.Math.min(newValueLinear, max);
			}

			subPixelSlide = newValueLinear - startValueLinear;

			slideValue = linearToValue(newValueLinear);
			onSlide(slideValue, true, true);
			hasMoved = true;
		});

		input.addEventListener("pointerup", (e : js.html.PointerEvent) -> {
			if (!capture)
				return;

			e.preventDefault();
			e.stopPropagation();
			capture = false;
			ownerDocument.exitPointerLock();

			if (!hasMoved) {
				input.focus();
				input.select();
			} else {
				onSlide(slideValue, false, true);
			}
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
			onSlide(Std.parseFloat(input.value), false, false);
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
			input.style.setProperty("--_fill", '$alpha%');
		} else {
			input.style.removeProperty("--_fill");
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
