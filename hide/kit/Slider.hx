package hide.kit;

#if domkit

class Slider<T:Float> extends Widget<T> {
	/**
		If set, the slider won't go bellow the given value
	**/
	public var min(default, set) : Null<T> = null;

	/**
		If set, the slider won't go above the given value
	**/
	public var max(default, set) : Null<T> = null;

	/**
		Override the default step for editing the curve. Note that if min and max are set the step will be calculated accordingly, but setting
		this will override the automatically calculated value.
		The step basically control how much each value is rounded each time the slider is moved. Note that at the moment,
		values pasted from the clipboard or manually entered by the user using the keyboard are allowed to bypass the step value.
	**/
	public var step : Null<T> = null;

	/**
		If set, value will be rounded at this number of decimals
	**/
	public var decimals : Null<Int> = null;

	/**
		If set, the slider will use an exponential curve (e^x) for editing values.
	**/
	public var exp : Bool = false;

	/**
		If set, the slider will use a polynomial curve (x^n) for editing values.
		if true, n will be equal to 2, if set to a float, n will be equal to that float instead
	**/
	public var poly : Dynamic = false;

	/**
		If true, when the user reaches the min or max value, the value will wrap to the max / min value respectively
	**/
	public var wrap: Bool = false;

	/**
		If set, the value of this slider will be rounded to the nearest int
	**/
	public var int : Bool = false;

	/**
		If set, a unit will be displayed along the value like this "10.0 m/s"
	**/
	public var unit : String = null;


	#if js
	var slider: hide.html.comp.Slider;
	#elseif hui
	var slider: hrt.ui.HuiSlider;
	#else
	var slider : Dynamic = null;
	#end

	public var showRange: Bool = false;

	function parseScaleParam(param: Dynamic, def: Float) : Null<Float>  {
		if (param is Bool) {
			if (param == false)
				return null;
			return def;
		} else if (param is Float || param is Int) {
			return cast param;
		} else if (param is String) {
			return Std.parseFloat(param);
		} else {
			throw "unknown type";
		}
		return null;
	}

	function makeInput() : NativeElement {
		var expScale = parseScaleParam(exp, 1.2);
		var polyScale = parseScaleParam(poly, 2.0);

		if (expScale != null && polyScale != null) {
			throw "Slider can't be both exp and poly";
		}

		if (value == null)
			value = getDefaultFallback();

		#if js

		slider = hide.html.comp.Slider.create();
		slider.unit = unit;
		slider.step = step;
		slider.int = int;
		slider.wrap = wrap;
		slider.expScale = expScale;
		slider.polyScale = polyScale;

		if (tooltip == null)
			slider.title = "Shift : Precise movement\nCtrl : Fast Movement";

		slider.onValueChange = (v, isTemporary, doSnap) -> slideTo(cast v, isTemporary, doSnap);
		slider.addEventListener("input", (e: js.html.InputEvent) -> broadcastValueChange(true));

		return slider;
		#elseif hui
		var s = new hrt.ui.HuiSlider();
		s.decimals = decimals;
		if (int)
			s.decimals = 0;
		s.value = value;
		s.min = min;
		s.max = max;
		s.defaultValue = defaultValue;
		s.step = step;
		s.wrap = wrap;
		slider = s;
		s.onValueChanged = (tempChanges : Bool) -> {
			var oldValue = value;
			value = cast s.value;

			var group = Std.downcast(parent, SliderGroup);
			if (group != null && group.isLocked) {
				var changeDelta : Float = (value:Float) / (oldValue:Float);

				var sliders : Array<Widget<Dynamic>> = [];
				for (sibling in parent.children) {
					var siblingSlider : Slider<T> = Std.downcast(sibling, Slider);

					if (siblingSlider == null)
						continue;

					sliders.push(siblingSlider);
					if (sibling == this)
						continue;

					if (Math.isFinite(changeDelta)) {
						if (siblingSlider.int) {
							siblingSlider.value = cast Std.int(changeDelta * siblingSlider.value);
						} else {
							siblingSlider.value = cast changeDelta * (cast siblingSlider.value:Float);
						}
					} else {
						// if we divided by zero, just set the value to be equal to the new one
						siblingSlider.value = cast value;
					}
				}

				parent?.change(
					{callback: () -> {
					for (slider in sliders) {
						slider.changeBehaviorInternal(tempChanges);
					}
				}, isTemporaryEdit: tempChanges, recordUndo: !noUndo});
			} else {
				broadcastValueChange(tempChanges);
			}

		}
		return s;
		#else
		return null;
		#end
	}

	function snap(value: Float) : T {
		var snap : Float = step != null ? 1.0/step : (int ? 1.0 : 100);
		return cast hxd.Math.round(value * snap) / snap;
	}

	function slideTo(newValue: T, isTemporary: Bool, doSnap: Bool = true) {
		var group = Std.downcast(parent, SliderGroup);
		if (doSnap || int)
			newValue = snap(newValue);

		if (group != null && group.isLocked) {
			var changeDelta : Float = (newValue:Float) / (value:Float);

			var sliders : Array<Widget<Dynamic>> = [];
			for (sibling in parent.children) {
				var siblingSlider = Std.downcast(sibling, Slider);
				if (siblingSlider == null)
					continue;

				if (Math.isFinite(changeDelta)) {
					siblingSlider.value = cast snap(changeDelta * siblingSlider.value);
				} else {
					// if we divided by zero, just set the value to be equal to the new one
					siblingSlider.value = cast newValue;
				}

				sliders.push(siblingSlider);
			}

			parent?.change({
				callback: () -> {
				for (slider in sliders) {
					slider.changeBehaviorInternal(isTemporary);
				}
			}, isTemporaryEdit: isTemporary, recordUndo: !noUndo});
		}
		else {
			value = newValue;
			broadcastValueChange(isTemporary);
		}
	}

	inline function set_min(v) {
		min = v;
		syncValueUI();
		return v;
	}

	inline function set_max(v) {
		max = v;
		syncValueUI();
		return v;
	}

	override function customIndeterminate():Bool {
		return true;
	}

	override function syncValueUI() {
		if (slider == null)
			return;

		#if js
		slider.min = min;
		slider.max = max;
		slider.showRange = showRange;
		slider.indeterminate = isIndeterminate();
		slider.value = value;
		#elseif hui
		if (isIndeterminate())
			return;
		slider.value = value;
		#end
	}

	function getDefaultFallback() : T {
		return cast 0;
	}

	function stringToValue(obj: String) : Null<T> {
		var unser = Std.parseFloat(obj);
		if (Math.isNaN(unser))
			return null;
		return cast unser;
	}
}

#end