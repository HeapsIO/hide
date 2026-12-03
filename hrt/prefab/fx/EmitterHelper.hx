package hrt.prefab.fx;

using Lambda;
import hrt.prefab.fx.EmitterParam;
import hrt.prefab.fx.Emitter.PartArray;
import hrt.prefab.fx.Emitter.ParticleInstance;

typedef PropertyDef = {
	> hrt.prefab.Props.PropDef,
	?animate: Bool,
	?groupName: String,
	?sameLine: Bool,
	?line: String
}

enum abstract EmissionRandom(Int) to Int {
	var Rate = 0;
	var BurstParticles = 1;
	var BurstInterval = 2;
	var BurstCount = 3;
}

class EmitterHelper {

	static function getMode(p: Prefab, name: String, comp: Int) : ParamMode {
		if (p is IEmitter)
			return (cast p : IEmitter).getMode(name, comp);
		// a shader param without mode is the constant of its props
		var shader : hrt.prefab.Shader = cast p;
		var size = shaderParamSize(shader, name);
		return shader.particleParams?.get(EmitterParam.curveName(name, size, comp))
			?? Constant(EmitterParam.baseComponent(Reflect.field(shader.props, name), size, comp));
	}

	static function setMode(p: Prefab, name: String, comp: Int, m: ParamMode) {
		if (p is IEmitter) {
			(cast p : IEmitter).setMode(name, comp, m);
			return;
		}
		var shader : hrt.prefab.Shader = cast p;
		var size = shaderParamSize(shader, name);
		var key = EmitterParam.curveName(name, size, comp);
		shader.particleParams?.remove(key);
		switch (m) {
			case Constant(k):
				if (size == 1)
					Reflect.setField(shader.props, name, k);
				else {
					var prop : Array<Dynamic> = Reflect.field(shader.props, name);
					if (!Std.isOfType(prop, Array)) {
						prop = [for (j in 0...size) EmitterParam.baseComponent(prop, size, j)];
						Reflect.setField(shader.props, name, prop);
					}
					prop[comp] = k;
				}
			case null:
			default:
				if (shader.particleParams == null)
					shader.particleParams = [];
				shader.particleParams.set(key, m);
		}
		if (shader.particleParams != null && !shader.particleParams.iterator().hasNext())
			shader.particleParams = null;
	}

	static function shaderParamDefault(shader: hrt.prefab.Shader, name: String) : Dynamic {
		var dyn = Std.downcast(shader, hrt.prefab.DynamicShader);
		var inits = dyn == null ? null : @:privateAccess dyn.shaderDef.inits;
		return inits == null ? null : inits.find(i -> i.variable.name == name)?.value;
	}

	static function shaderParamSize(shader: hrt.prefab.Shader, name: String) {
		return EmitterParam.getParamSize(shader.getShaderDefinition().data.vars.find(v -> v.name == name));
	}

	static inline function stepRandom( i : Int, seed : Int, stream : EmissionRandom ) : Float {
		return (hxd.Rand.inlineHash(i, seed + stream) & 0xFFFFFF) / 0x1000000;
	}

	// the emission rate at `time`: its random goes to a new value every `changeTime`
	public static function getRate( ev : Evaluator, rate : Value, time : Float, changeTime : Float, seed : Int ) : Float {
		var step = time / Math.max(changeTime, 0.01), i = Math.floor(step);
		return ev.getAtRandom(rate, time, hxd.Math.lerp(stepRandom(i, seed, Rate), stepRandom(i + 1, seed, Rate), step - i));
	}

	// the particles emitted from 0 to `time`, approximated for a random rate by the middle of its range
	public static function getRateSum( ev : Evaluator, rate : Value, time : Float ) : Float {
		return switch( rate ) {
		case VRandom(_, min, max): (min + max) * 0.5 * time;
		case VRandomCurve(_, c, _, _): c.getSum(time);
		case VRandomParamCurve(_, pc, _, _): ev.getSum(VParamCurve(pc), time);
		case VCurveRange(_, a, b): (a.getSum(time) + b.getSum(time)) * 0.5;
		default: ev.getSum(rate, time);
		}
	}

	// the particles of the burst number `burst`, a range drawn for each burst (both bounds included)
	public static function getBurstCount( ev : Evaluator, count : Value, time : Float, burst : Int, seed : Int ) : Int {
		var u = stepRandom(burst, seed, BurstParticles);
		return switch( count ) {
		case VRandom(_, min, max): Std.int(hxd.Math.lerp(Math.min(min, max), Math.max(min, max) + 1, u));
		default: Std.int(ev.getAtRandom(count, time, u));
		}
	}

	// the number of bursts, a range drawn once per emitter (both bounds included). A fractional count is rounded up, as the old Float burstCount
	public static function getBurstTotal( ev : Evaluator, count : Value, seed : Int ) : Int {
		var u = stepRandom(0, seed, BurstCount);
		return switch( count ) {
		case VRandom(_, min, max): Std.int(hxd.Math.lerp(Math.min(min, max), Math.max(min, max) + 1, u));
		default: Math.ceil(ev.getAtRandom(count, 0, u));
		}
	}

	// the time between the burst number `burst` and the next one, a range drawn for each burst.
	// A constant <= 0 stops the bursts (as before), a random one is at least 1ms
	public static function getBurstInterval( ev : Evaluator, interval : Value, time : Float, burst : Int, seed : Int ) : Float {
		return switch( interval ) {
		case VZero: 0;
		case VConst(v): v;
		default: Math.max(ev.getAtRandom(interval, time, stepRandom(burst, seed, BurstInterval)), 0.001);
		}
	}

	public static inline function rotateZ( m : h3d.Matrix, angle : Float ) {
		var c = Math.cos(angle);
		var s = Math.sin(angle);
		var a = m._11, b = m._12;
		m._11 = a * c - b * s; m._12 = a * s + b * c;
		a = m._21; b = m._22;
		m._21 = a * c - b * s; m._22 = a * s + b * c;
		a = m._31; b = m._32;
		m._31 = a * c - b * s; m._32 = a * s + b * c;
		a = m._41; b = m._42;
		m._41 = a * c - b * s; m._42 = a * s + b * c;
	}

	// Depth sort of the particle list (linked by slots of `parts`), back to front by their `distToCam`, stable.
	// A natural merge sort: the list is cut into the runs already in order, which are then merged.
	// The particles are about in order from the last frame, the new ones being at the head at any depth:
	// one pass when nothing moved, a few merges for new particles or small moves.
	// Versions tried before:
	// - a plain merge sort (haxe.ds.ListSort) costs the same n log n every frame, about 20% of the emitter update;
	// - an insertion sort is as fast when little moved, but n^2 when a lot did (fast camera turn): it needed
	//   a budget of moves and a merge sort past it, an arbitrary threshold, and both sorts paid in the worst case.
	// Here the worst case is a merge sort of single particles plus the pass, with nothing to tune.
	public static function depthSort( parts : PartArray, list : Int ) : Int {
		// bins[i] : NONE or the merge of 2^i runs, the earlier runs in the higher bins
		static var bins = [for( i in 0...32 ) NONE];
		var top = 0;
		while( list != NONE ) {
			// cut the run starting at `list`
			var run = list, last = list;
			list = parts[last].next;
			while( list != NONE && inOrder(parts, last, list) ) {
				last = list;
				list = parts[list].next;
			}
			parts[last].next = NONE;
			var i = 0;
			while( i < top && bins[i] != NONE ) {
				run = merge(parts, bins[i], run);
				bins[i] = NONE;
				i++;
			}
			if( i == top ) top++;
			bins[i] = run;
		}
		var head = NONE;
		for( i in 0...top ) {
			if( bins[i] != NONE )
				head = head == NONE ? bins[i] : merge(parts, bins[i], head);
			bins[i] = NONE;
		}
		if( head != NONE )
			parts[head].prev = NONE;
		return head;
	}

	static inline var NONE = ParticleInstance.NONE;

	static inline function inOrder( parts : PartArray, a : Int, b : Int ) {
		return parts[a].distToCam >= parts[b].distToCam;
	}

	// Merge of two sorted, non empty lists, `a` first when equal. Stops when one is done: the `prev` of the rest are kept.
	static function merge( parts : PartArray, a : Int, b : Int ) : Int {
		var head = NONE, tail = NONE;
		while( true ) {
			var e;
			if( inOrder(parts, a, b) ) {
				e = a;
				a = parts[a].next;
			} else {
				e = b;
				b = parts[b].next;
			}
			if( tail == NONE )
				head = e;
			else
				parts[tail].next = e;
			parts[e].prev = tail;
			tail = e;
			if( a == NONE || b == NONE ) {
				var rest = a == NONE ? b : a;
				parts[tail].next = rest;
				parts[rest].prev = tail;
				break;
			}
		}
		return head;
	}

	#if domkit

	static function editParam(ctx: EditContext2, prefab: Prefab, def: ParamDef, allowed: Array<ModeKind>, parent: hide.kit.Element) {
		var size = def.def.length;
		var label = def.disp ?? hide.tools.StringUtils.camelToSpaceCase(def.name);
		var range = switch (def.t) {
			case PFloat(min, max), PVec(_, min, max): { min: min, max: max };
			default: { min: null, max: null };
		}
		// the clock of the param: kit-param-emission, kit-param-spawn, kit-param-particle
		var kindClass = "kit-param-" + def.kind.getName().toLowerCase();

		var timeDesc = switch (def.kind) {
			case Emission: "Read at each emission step, curves over emitter time";
			case Spawn: "Read at the spawn of a particle, curves over emitter time";
			case Particle: "Read over the life of the particle (0 to 1)";
		};
		var tooltip = (def.desc == null ? "" : def.desc + "\n") + timeDesc;
		var comps = [for (i in 0...size) i];
		var value = [for (i in comps) shownMode(prefab, def, i)];

		function applyMode(comps: Array<Int>, mode: Null<ModeKind>) {
			var before = getModeCurves(prefab);
			ctx.recordPrefabUndoWithChildren(prefab, () -> {
				for (i in comps)
					setParamMode(prefab, def, i, mode == null ? null : convert(prefab, def, i, mode));
				removeUnusedModeCurves(prefab, before);
			});
			ctx.rebuildInspector();
		}

		function contextMenu(i: Int) : Array<hrt.ui.HuiMenu.MenuItem> {
			var m = shownMode(prefab, def, i);
			var kind : ModeKind = m == null ? Constant : cast m.getName();
			var items : Array<hrt.ui.HuiMenu.MenuItem> = [];
			if (size > 1)
				items.push({ isSeparator: true, label: label + " " + compName(i) });
			if (allowed.length > 1) {
				for (mode in allowed)
					items.push({ label: hide.tools.StringUtils.camelToSpaceCase(mode), radio: () -> kind == mode, click: () -> applyMode([i], mode) });
				items.push({ isSeparator: true });
			}
			items.push({ label: size == 1 ? "Remove" : "Remove " + compName(i), click: () -> applyMode([i], null), enabled: isSet(prefab, def, i) });
			return items;
		}

		function setupVectorHeader(line: hide.kit.Line) {
			line.label = label;
			line.unset = !isAnySet(prefab, def);
			line.menuItems = () -> [
				{ isSeparator: true, label: label },
				{ label: "Remove all", click: () -> applyMode(comps, null), enabled: isAnySet(prefab, def) },
			];
		}

		var line = null;
		var isCompact = size > 1 && Lambda.foreach(value, m -> m == null || m.match(Constant(_)));
		if (isCompact) {
			line = new hide.kit.Line(parent, def.name);
			line.classList.push(kindClass);
			line.stealLabel = false;
			line.tooltip = tooltip;
			setupVectorHeader(line);
		}

		for (i in comps) {
			var menuOwners : Array<hide.kit.Element> = [];
			if (!isCompact) {
				line = new hide.kit.Line(parent, def.name + (size == 1 ? "" : compName(i)));
				line.classList.push(kindClass);
				line.stealLabel = false;
				line.tooltip = tooltip;
				if (size == 1) {
					line.label = label;
					line.unset = !isSet(prefab, def, i);
					menuOwners.push(line);
				} else {
					if (i == 0)
						setupVectorHeader(line);
					var name = new hide.kit.Text(line, "comp", compName(i));
					name.classList.push("kit-param-comp");
					name.unset = !isSet(prefab, def, i);
					menuOwners.push(name);
				}
			}
			var wasSet = isSet(prefab, def, i);
			function slider(sid: String, label: String, value: Float) {
				var s = new hide.kit.Slider<Float>(line, sid);
				if (size > 1)
					menuOwners.push(s);
				s.label = label;
				s.value = value;
				s.min = range.min;
				s.max = range.max;
				s.defaultValue = def.def[i];
				s.showRange = range.min != null && range.max != null;
				s.onValueChange = (temp) -> {
					updateParamInstance(prefab, true);
					if (!temp && isSet(prefab, def, i) != wasSet)
						ctx.rebuildInspector();
				}
				return s;
			}

			function curveEditor(?spread: hide.kit.Curve.TrackSpread, ?onSpreadChange: hide.kit.Curve.TrackSpread -> Void) {
				var g = new hide.kit.Curve(line, "curve", (size == 1 ? label : label + " " + compName(i)) + " - " + prefab.name);
				// over the emitter time, else over the particle life
				if (def.kind != Particle)
					g.maxTime = Math.POSITIVE_INFINITY;
				g.onValueChange = (_) -> updateParamInstance(prefab, false);
				if (onSpreadChange != null)
					g.onSpreadChange = onSpreadChange;
				if (size > 1)
					menuOwners.push(g);
				var edited = getEditableCurve(prefab, EmitterParam.curveKey(def, i));
				if (edited == null)
					g.addTrack(null, spread);
				else
					for (d in edited.datas)
						g.addTrack(d, spread);
				if (g.tracks.length == 2) {
					g.addBand(g.tracks[0], g.tracks[1]);
					g.tracks[0].name = "Min";
					g.tracks[1].name = "Max";
				}
			}

			switch (value[i]) {
				case null, Constant(_):
					var v = switch (value[i]) {
						case Constant(c): c;
						case null, _: def.def[i];
					}

					var s = slider("value" + (isCompact ? compName(i) : ""), isCompact ? compName(i) : "", v);
					s.unset = !wasSet;
					@:privateAccess s.onFieldChange = (_) -> {
						setParamMode(prefab, def, i, Constant(s.value));
						s.unset = s.value == def.def[i];
					}

				case Range(min, max):
					var minSlider = slider("min", "Min", min);
					var maxSlider = slider("max", "Max", max);
					function bound() {
						minSlider.max = range.max == null ? maxSlider.value : Math.min(range.max, maxSlider.value);
						maxSlider.min = range.min == null ? minSlider.value : Math.max(range.min, minSlider.value);
					}

					// typing sends the unchanged value: no edit, that would refresh the field being typed
					function apply() {
						if (minSlider.value == min && maxSlider.value == max)
							return;
						min = minSlider.value;
						max = maxSlider.value;
						bound();
						setParamMode(prefab, def, i, Range(min, max));
					}

					@:privateAccess minSlider.onFieldChange = (_) -> {
						if (minSlider.value > maxSlider.value)
							minSlider.value = maxSlider.value;
						apply();
					}
					@:privateAccess maxSlider.onFieldChange = (_) -> {
						if (maxSlider.value < minSlider.value)
							maxSlider.value = minSlider.value;
						apply();
					}
					bound();
				case Curve, CurveRange:
					curveEditor();
				case RandomCurve(spreadMin, spreadMax):
					curveEditor({ min: spreadMin, max: spreadMax }, sp -> setParamMode(prefab, def, i, RandomCurve(sp.min, sp.max)));
			}
			for (o in menuOwners)
				o.menuItems = () -> contextMenu(i);
		}
	}

	public static function edit(ctx: EditContext2, emitter: Prefab, hidden: Array<String>, changed: (name: String, temp: Bool) -> Void) {

		var categories = new Map<String, hide.kit.Category>();
		function getCategory(name: String) {
			var cat = categories.get(name);
			if (cat == null) {
				cat = new hide.kit.Category(ctx.root, name, name);
				categories.set(name, cat);
			}
			return cat;
		}

		function isShown(f: EmitterField) {
			return switch (f) {
				case Property(p): !hidden.contains(p.name);
				case Param(p): !hidden.contains(p.name);
			}
		}
		var fields = [for (f in (cast emitter : IEmitter).getFields()) if (isShown(f)) f];
		// the line of a property followed by `sameLine` ones: named by its `line`, the widgets keep their labels,
		// else it takes the label of the first one and the others show none
		var line : hide.kit.Line = null;
		for (i => f in fields) {
			switch (f) {
				case Property(p) if (p.sameLine == true && line != null):
					var widget = editProperty(line, emitter, p, changed);
					if (widget != null && line.label == null)
						widget.label = null;
				case Property(p):
					var parent : hide.kit.Element = getCategory(p.groupName ?? "Emitter");
					line = switch (fields[i + 1]) {
						case Property(next) if (next.sameLine == true):
							var l = new hide.kit.Line(parent, p.name + "Line");
							if (p.line != null) {
								l.label = p.line;
								l.stealLabel = false;
							} else
								l.tooltip = p.desc;
							l;
						case null, _: null;
					}
					var widget = editProperty(line ?? parent, emitter, p, changed);
					if (line != null && line.label == null && widget != null)
						widget.classList.push("kit-line-first");
				case Param(p):
					line = null;
					editParam(ctx, emitter, p, p.noCurve ? [Constant, Range] : [Constant, Range, Curve, RandomCurve, CurveRange], getCategory(p.groupName));
			}
		}
	}

	static function editProperty(parent: hide.kit.Element, emitter: Prefab, p: PropertyDef, changed: (name: String, temp: Bool) -> Void) : hide.kit.Widget<Dynamic> {
		switch (p.t) {
			case PVec(n, min, max) if (p.name.toLowerCase().indexOf("color") < 0):
				var line = new hide.kit.Line(parent, p.name);
				line.label = p.disp ?? hide.tools.StringUtils.camelToSpaceCase(p.name);
				line.tooltip = p.desc;
				var vec : Array<Float> = Reflect.field(emitter, p.name);
				for (i in 0...n) {
					var s = new hide.kit.Slider<Float>(line, p.name + i);
					s.label = compName(i);
					s.value = vec[i];
					s.min = min;
					s.max = max;
					s.showRange = min != null && max != null;
					@:privateAccess s.onFieldChange = (_) -> vec[i] = s.value;
					s.onValueChange = (temp) -> changed(p.name, temp);
				}
				return null;
			default:
				var widget = parent.buildProp(p, emitter);
				if (widget == null)
					return null;
				if (!p.animate)
					widget.anim = null;
				widget.onValueChange = (temp) -> changed(p.name, temp);
				return widget;
		}
	}


	static function compName(i: Int) {
		return EmitterParam.COMPONENTS[i].toUpperCase();
	}

	static function isDefault(def: ParamDef, i: Int, m: ParamMode) {
		return switch (m) {
			case null: true;
			case Constant(v): v == def.def[i];
			default: false;
		}
	}

	static function shownMode(prefab: Prefab, def: ParamDef, i: Int) : ParamMode {
		// a curve mode whose curve was deleted shows the default value
		return EmitterParam.cleanupMode(prefab, def, i, getMode(prefab, def.name, i));
	}

	static function isSet(prefab: Prefab, def: ParamDef, i: Int) {
		return !isDefault(def, i, shownMode(prefab, def, i));
	}

	static function isAnySet(prefab: Prefab, def: ParamDef) {
		return Lambda.exists([for (i in 0...def.def.length) i], i -> isSet(prefab, def, i));
	}

	static function setParamMode(prefab: Prefab, def: ParamDef, i: Int, m: ParamMode) {
		// a shader always keeps its constant in its props, the default included
		if (!(prefab is IEmitter))
			setMode(prefab, def.name, i, m ?? Constant(def.def[i]));
		else
			setMode(prefab, def.name, i, isDefault(def, i, m) ? null : m);
	}

	static function convert(prefab: Prefab, def: ParamDef, i: Int, mode: ModeKind) : ParamMode {
		var base = def.def[i];
		var key = EmitterParam.curveKey(def, i);
		var cur = getEditableCurve(prefab, key);
		function at(k: Int, t: Float) { return cur?.datas[k]?.getVal(t) ?? base; }
		// the keys of the current curve remapped from 0..1 to `from`..`to`, or a line
		function data(src: Bool, from: Float, to: Float) { return newModeData(src ? cur : null, from, to); }
		// the spread of a RandomCurve, `spread + slope * value`
		function spread(spreadMin: Float, spreadMax: Float) {
			var c = cur?.datas[0];
			return EmitterParam.spreadLine(c == null ? { min: base, max: base } : c.getValueRange(), spreadMin, spreadMax);
		}
		function curve(datas: Array<hrt.impl.Curve>) { setModeCurve(prefab, key, datas); }
		var m = shownMode(prefab, def, i) ?? Constant(base);
		var f0 = base, f1 = base, t0 = base, t1 = base;
		switch (m) {
			case Constant(v): f0 = f1 = t0 = t1 = v;
			case Range(min, max): f0 = t0 = min; f1 = t1 = max;
			case Curve: f0 = f1 = at(0, 0); t0 = t1 = at(0, 1);
			case RandomCurve(spreadMin, spreadMax):
				var l = spread(spreadMin, spreadMax), v0 = at(0, 0), v1 = at(0, 1);
				var a0 = l.spread + l.slope * v0, a1 = l.spread + l.slope * v1;
				f0 = v0 - a0; f1 = v0 + a0; t0 = v1 - a1; t1 = v1 + a1;
			case CurveRange: f0 = at(0, 0); t0 = at(0, 1); f1 = at(1, 0); t1 = at(1, 1);
		}
		var fm = (f0 + f1) * 0.5, tm = (t0 + t1) * 0.5;
		return switch [mode, m] {
			case [Constant, _]: Constant(tm);
			case [Range, _]: Range(t0, t1);
			case [Curve, Curve]: m;
			case [Curve, CurveRange]: curve([data(true, 0, 1)]); Curve;
			case [Curve, RandomCurve(_)]: Curve;
			case [Curve, _]: curve([data(false, fm, tm)]); Curve;
			case [RandomCurve, RandomCurve(_)]: m;
			case [RandomCurve, Curve]: RandomCurve(0, 0);
			case [RandomCurve, CurveRange]: curve([data(true, 0, 1)]); RandomCurve(0, 0);
			// a line from fm to tm: `spreadMin` is the spread at its lowest end
			case [RandomCurve, _]:
				curve([data(false, fm, tm)]);
				fm <= tm ? RandomCurve((f1 - f0) * 0.5, (t1 - t0) * 0.5) : RandomCurve((t1 - t0) * 0.5, (f1 - f0) * 0.5);
			case [CurveRange, CurveRange]: m;
			case [CurveRange, Curve]: curve([data(true, 0, 1), data(false, f1, t1)]); CurveRange;
			// v -+ (spread + slope * v): the values of the curve remapped
			case [CurveRange, RandomCurve(spreadMin, spreadMax)]:
				var l = spread(spreadMin, spreadMax);
				curve([data(true, -l.spread, 1 - l.slope - l.spread), data(true, l.spread, 1 + l.slope + l.spread)]);
				CurveRange;
			case [CurveRange, _]: curve([data(false, f0, t0), data(false, f1, t1)]); CurveRange;
		}
	}

	static function setModeCurve(owner: Prefab, name: String, datas: Array<hrt.impl.Curve>) {
		var c = hrt.prefab.fx.Curve.getCurve(owner, name);
		if (c == null) {
			c = new hrt.prefab.fx.Curve(owner, owner.shared);
			c.name = name;
		}
		c.datas = datas;
		c.blendMode = datas.length == 2 ? hrt.prefab.fx.Curve.CurveBlendMode.Range : None;
		c.param = null;
		c.refPath = null;
	}

	static function newModeData(src: Curve, from: Float, to: Float) : hrt.impl.Curve {
		var d = new hrt.impl.Curve();
		if (src == null) {
			d.addKey(0, from, Linear);
			d.addKey(1, to, Linear);
			return d;
		}
		@:privateAccess d.copyFromDynamic(hrt.prefab.Diff.deepCopy(src.data.copyToDynamic(null)));
		for (k in d.keys) {
			k.value = hxd.Math.lerp(from, to, k.value);
			for (h in [k.prevHandle, k.nextHandle])
				if (h != null)
					h.dv *= to - from;
		}
		return d;
	}

	static function getModeCurves(owner: Prefab) : Array<Curve> {
		var names = [];
		var shader = Std.downcast(owner, hrt.prefab.Shader);
		if (shader != null) {
			if (shader.particleParams != null)
				names = [for (k => m in shader.particleParams) if (EmitterParam.isCurveMode(m)) k];
		}
		else {
			var emitter : IEmitter = cast owner;
			for (f in emitter.getFields())
				switch (f) {
					case Param(p):
						for (i in 0...p.def.length)
							if (EmitterParam.isCurveMode(emitter.getMode(p.name, i)))
								names.push(EmitterParam.curveKey(p, i));
					default:
				}
		}
		var curves = [];
		for (n in names) {
			var c = hrt.prefab.fx.Curve.getCurve(owner, n);
			if (c != null)
				curves.push(c);
		}
		return curves;
	}

	static function removeUnusedModeCurves(owner: Prefab, before: Array<Curve>) {
		var after = getModeCurves(owner);
		for (c in before)
			if (!after.contains(c))
				c.remove();
	}

	static function getEditableCurve(owner: Prefab, name: String) : Curve {
		var c = hrt.prefab.fx.Curve.getCurve(owner, name);
		return c != null && (c.isPlain() || c.blendMode == hrt.prefab.fx.Curve.CurveBlendMode.Range) ? c : null;
	}

	// Build inspector for the params of a shader under an emitter, false if the shader is not under one
	public static function editParticleShader(ctx: EditContext2, shader: hrt.prefab.Shader, props: Array<hrt.prefab.Props.PropDef>, parent: hide.kit.Element) : Bool {
		if (getParticleEmitter(shader) == null)
			return false;
		var shaderDef = shader.getShaderDefinition();
		for (prop in props) {
			var v = Lambda.find(shaderDef.data.vars, v -> v.name == prop.name);
			var size = EmitterParam.getParamSize(v);
			if (size == 0) {
				switch (v.type) {
					case TVec(3 | 4, VFloat) if (v.name.toLowerCase().indexOf("color") >= 0):
						editColor(ctx, shader, prop, parent);
					default:
						parent.buildProp(prop, shader.props);
				}
				continue;
			}
			var value : Dynamic = shaderParamDefault(shader, prop.name);
			var base = [for (i in 0...size) EmitterParam.baseComponent(value, size, i)];
			var t : hrt.prefab.Props.PropType = switch (prop.t) {
				case PFloat(_), PVec(_): prop.t;
				case PInt(min, max): PFloat(min, max);
				default: PFloat(0, 1);
			}
			editParam(ctx, shader, { name: prop.name, t: t, def: base, kind: Particle, groupName: null }, [Constant, Curve], parent);
		}
		return true;
	}

	// a color of a particle shader: a constant, or a gradient over the particle life (a child named like the param)
	static function editColor(ctx: EditContext2, shader: hrt.prefab.Shader, prop: hrt.prefab.Props.PropDef, parent: hide.kit.Element) {
		var g = Gradient.getGradient(shader, prop.name, false);

		function setGradient(on: Bool, reset = false) {
			if (on == (g != null) && !reset)
				return;
			ctx.recordPrefabUndoWithChildren(shader, () -> {
				if (reset) {
					// what the color widget resets to
					Reflect.setField(shader.props, prop.name, hrt.prefab.Diff.deepCopy(prop.def ?? [0., 0., 0., 1.]));
				}
				if (on) {
					var c : Dynamic = Reflect.field(shader.props, prop.name);
					function comp(i: Int) : Float { var v : Dynamic = Std.isOfType(c, Array) ? c[i] : null; return v ?? 1.0; }
					var color = new h3d.Vector4(comp(0), comp(1), comp(2), comp(3)).toColor();
					var ng = new Gradient(shader, shader.shared);
					ng.name = prop.name;
					ng.data.stops = [{ position: 0, color: color }, { position: 1, color: color }];
				} else
					g?.remove();
			});
			updateParamInstance(shader, false);
			ctx.rebuildInspector();
		}

		var widget : hide.kit.Widget<Dynamic>;
		if (g == null) {
			widget = parent.buildProp(prop, shader.props);
			widget.anim = null;
		} else {
			var w = new ParticleGradient(parent, prop.name);
			// the param, not the gradient: back to its default color
			w.onReset = () -> setGradient(false, true);
			w.label = prop.disp ?? hide.tools.StringUtils.camelToSpaceCase(prop.name);
			w.tooltip = "Over the life of the particle";
			w.value = g.data;
			// the gradient is a child: the edits of the shader do not record it
			w.noUndo = true;
			var before = hrt.prefab.Diff.deepCopy(g.data);
			@:privateAccess w.onFieldChange = (_) -> g.data = w.value;
			w.onValueChange = (temp) -> {
				updateParamInstance(shader, true);
				if (temp)
					return;
				var old = before, cur = hrt.prefab.Diff.deepCopy(g.data);
				before = cur;
				ctx.recordUndo((isUndo) -> {
					g.data = hrt.prefab.Diff.deepCopy(isUndo ? old : cur);
					updateParamInstance(shader, true);
					ctx.rebuildInspector();
				}, [g]);
			}
			widget = cast w;
		}
		widget.menuItems = () -> [
			{ label: "Color", radio: () -> g == null, click: () -> setGradient(false) },
			{ label: "Gradient", radio: () -> g != null, click: () -> setGradient(true) },
		];
	}

	static function updateParamInstance(prefab: Prefab, fromWidget: Bool) {
		var shader = Std.downcast(prefab, hrt.prefab.Shader);
		if (shader != null)
			@:privateAccess getParticleEmitter(shader)?.updateInstance();
		else if (!fromWidget)
			@:privateAccess prefab.updateInstance();
	}

	// stops at a trail: its shaders are not particle shaders
	static function getParticleEmitter(shader: hrt.prefab.Shader) : Emitter {
		var p = shader.parent;
		while (p != null && !(p is Emitter) && !(p is hrt.prefab.l3d.Trails))
			p = p.parent;
		return Std.downcast(p, Emitter);
	}

	#end
}

#if domkit

// a gradient over the particle life, a child of its shader: its reset and paste make their own undo
private class ParticleGradient extends hide.kit.Gradient {
	public var onReset : Void -> Void;

	override function resetSelf() {
		onReset();
	}

	override function pasteSelf(obj: Dynamic) {
		if (obj.value != null) {
			value = obj.value;
			broadcastValueChange(false);
		}
	}

	override function pasteSelfString(str: String) {
		var v = stringToValue(str);
		if (v != null) {
			value = v;
			broadcastValueChange(false);
		}
	}
}

enum abstract ModeKind(String) to String {
	var Constant;
	var Range;
	var Curve;
	var RandomCurve;
	var CurveRange;
}

#end
