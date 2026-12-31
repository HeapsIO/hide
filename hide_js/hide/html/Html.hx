package hide.html;

import haxe.macro.Expr;
#if macro
import haxe.macro.Context;
import haxe.macro.Type;
import domkit.MarkupParser;
#end

class Html {
	#if macro
	static var nativeTypes : Map<String, ComplexType>;
	#else
	extern overload static inline function setAttribute(el : js.html.Element, name : String, v : Bool)
		el.toggleAttribute(name, v);

	extern overload static inline function setAttribute(el : js.html.Element, name : String, v : Dynamic)
		el.setAttribute(name, Std.string(v));

	/**
		Starts a drag from the `pointerdown` event `down` : calls `onMove` with the pointer deltas in CSS pixels until the release.
		The pointer is captured on the pressed element, and locked once it moved a few pixels, so the drag is not stopped by the screen edges and a click does not lock.
	**/
	public static function unboundMouseDrag(down : js.html.PointerEvent, onMove : (dx : Float, dy : Float, e : js.html.PointerEvent) -> Void) {
		var element : js.html.Element = cast down.target;
		var doc = element.ownerDocument;
		// A Document or a ShadowRoot : the document sees the shadow host as the locked element
		var root : js.html.ShadowRoot = cast element.getRootNode();
		var pointerId = down.pointerId;
		var lastX = down.clientX;
		var lastY = down.clientY;
		var lockRequested = false;
		var released = false;

		function isLocked() {
			return root.pointerLockElement == element;
		}

		function requestLock() {
			lockRequested = true;

			// The handlers must be chained right after the call, see hxd.Window.requestPointerLock.
			// unadjustedMovement : without it, the first movements after the lock can be off by hundreds of pixels
			try {
				var p : js.lib.Promise<Dynamic> = (cast element).requestPointerLock({unadjustedMovement: true});
				p.then(_ -> {
					// The lock is granted asynchronously : it can arrive after the release
					if (released)
						doc.exitPointerLock();
				}).catchError(_ -> {});
			} catch (_) {
				// No Promise returned (Firefox)
			}
		}

		element.setPointerCapture(pointerId);

		function onPointerMove(e : js.html.PointerEvent) {
			if (e.pointerId != pointerId)
				return;

			// clientX is frozen while locked, movementX is only reliable while locked
			if (isLocked()) {
				var ratio = doc.defaultView.devicePixelRatio;
				onMove(e.movementX / ratio, e.movementY / ratio, e);
				return;
			}

			if (!lockRequested && hxd.Math.distance(e.clientX - down.clientX, e.clientY - down.clientY) >= 3)
				requestLock();

			var dx = e.clientX - lastX;
			var dy = e.clientY - lastY;
			lastX = e.clientX;
			lastY = e.clientY;
			onMove(dx, dy, e);
		}

		function onRelease(e : js.html.PointerEvent) {
			if (e.pointerId != pointerId)
				return;

			released = true;
			if (isLocked())
				doc.exitPointerLock();

			element.removeEventListener("pointermove", onPointerMove);
			element.removeEventListener("pointerup", onRelease);
			element.removeEventListener("pointercancel", onRelease);
		}

		element.addEventListener("pointermove", onPointerMove);
		element.addEventListener("pointerup", onRelease);
		element.addEventListener("pointercancel", onRelease);
	}
	#end

	/**
		List of hide tags that are accepted by the build macro without having a matching component (used for tags that are just used for styling without custom js needs)
	**/
	static final tagWhitelist : Map<String, Bool> = [
		"hide-contents" => true,
		"hide-panel" => true,
		"hide-panel-base" => true,
		"hide-panel-sub" => true,
	];

	/**
		Creates a tree of elements from markup and appends it to `parent`. Nodes with an `id` are declared as typed locals.
		`hide-*` tags create the web component `hide.html.comp.*` if one exists, otherwise it errors if the tag is not registered inside tagWhitelist. These tags and non `hide-*` tags use `document.createElement`.
		Attributes with a code value are set as properties when they start with `on` (event handlers) or name a var of the component that is not an `@:attr`, others with `setAttribute`, the value being converted to a string as in JS, or `toggleAttribute` for a `Bool`.
		`$ident` / `${expr}` in a text appends the value, a `String` or a `js.html.Node`.
		A `<parent>` root node stands for `parent` itself : its attributes are set on `parent` and its children appended to it.
	**/
	public static macro function build(parent : ExprOf<js.html.Element>, dml : Expr) : Expr {
		return makeTree(parent, dml);
	}

	/**
		Same as `build`, without appending the tree: its root must have an `id`, the local holding the root element.
	**/
	public static macro function create(dml : Expr) : Expr {
		return makeTree(null, dml);
	}

	#if macro
	static function makeTree(parent : Null<Expr>, dml : Expr) : Expr {
		var str = switch (dml.expr) {
			case EMeta({name: ":markup"}, {expr: EConst(CString(s))}): s;
			default: Context.error("Markup expected", dml.pos);
		}
		var pinf = Context.getPosInfos(dml.pos);
		function makePos(pmin : Int, pmax : Int)
			return Context.makePosition({min: pmin, max: pmax, file: pinf.file});
		function error(msg : String, pmin : Int, pmax : Int) : Dynamic
			return Context.error(msg, makePos(pmin, pmax));

		function nativeType(tag : String) : ComplexType {
			if (nativeTypes == null) {
				// Maps tags to the types of the `create*Element` helpers, which call `createElement(tag)`
				nativeTypes = [];
				var doc = switch (Context.getType("js.html.HTMLDocument")) {
					case TInst(c, _): c.get();
					default: throw "assert";
				}
				var helper = ~/^create\w+Element$/;
				for (f in doc.fields.get()) {
					var e = helper.match(f.name) ? f.expr() : null;
					if (e == null)
						continue;
					var tag = null;
					function find(e : TypedExpr)
						switch (e.expr) {
							case TConst(TString(s)): tag = s;
							default: haxe.macro.TypedExprTools.iter(e, find);
						}
					find(e);
					switch (Context.follow(f.type)) {
						case TFun(_, ret) if (tag != null): nativeTypes.set(tag, Context.toComplexType(ret));
						default:
					}
				}
			}
			return nativeTypes.get(tag) ?? macro : js.html.Element;
		}

		var vars : Array<Var> = [];

		function isComponentVar(component : Null<haxe.macro.Type>, name : String) {
			var c = switch (component) {
				case TInst(c, _): c.get();
				default: return false;
			}
			while (c != null && !c.isExtern) {
				var f = Lambda.find(c.fields.get(), f -> f.name == name);
				if (f != null)
					return !f.meta.has(":attr");
				c = c.superClass?.t.get();
			}
			return false;
		}

		function node(m : Markup, isRoot = false) : Expr {
			var p = makePos(m.pmin, m.pmax);
			var tag = switch (m.kind) {
				case Node(tag): tag;
				default: error("Node expected", m.pmin, m.pmax);
			}
			if (m.arguments?.length > 0)
				error("Arguments are not supported", m.pmin, m.pmax);
			var type : ComplexType;
			var create : Expr;
			var isHide = StringTools.startsWith(tag, "hide-");
			var path = "hide.html.comp." + domkit.CssParser.cssToHaxe(tag.substr(5), false);
			var component = isHide ? (try Context.getType(path) catch (_) null) : null;
			if (tag == "parent") {
				if (!isRoot || parent == null)
					error("<parent> is only allowed as the root node of build", m.pmin, m.pmax);
				type = macro : js.html.Element;
				create = parent;
			} else if (component != null) {
				type = Context.toComplexType(component);
				create = macro @:pos(p) $p{path.split(".")}.create();
			} else {
				if (isHide && !tagWhitelist.exists(tag))
					error('Unknown web component $path', m.pmin, m.pmax);
				type = nativeType(tag);
				create = macro @:pos(p) (cast js.Browser.document.createElement($v{tag}) : $type);
			}

			var exprs = [macro @:pos(p) var __el : $type = $create];
			for (a in m.attributes) {
				var ap = makePos(a.pmin, a.pmax);
				switch (a.value) {
					case null:
						exprs.push(macro @:pos(ap) __el.setAttribute($v{a.name}, ""));
					case RawValue(v):
						if (a.name == "id") {
							var name = domkit.CssParser.cssToHaxe(v, true);
							if (Lambda.exists(vars, v -> v.name == name))
								error('Duplicate id $name', a.pmin, a.pmax);
							vars.push({name: name, type: type, expr: macro null});
							exprs.push(macro @:pos(ap) $i{name} = __el);
						}
						exprs.push(macro @:pos(ap) __el.setAttribute($v{a.name}, $v{v}));
					case Code(e):
						if (a.name == "id")
							error("id must be a constant", a.pmin, a.pmax);
						if (StringTools.startsWith(a.name, "on") || isComponentVar(component, a.name))
							exprs.push(macro @:pos(ap) $p{["__el", a.name]} = $e);
						else
							exprs.push(macro @:pos(ap) @:privateAccess hide.html.Html.setAttribute(__el, $v{a.name}, $e));
				}
			}

			function child(c : Markup) : Expr {
				var cp = makePos(c.pmin, c.pmax);
				var e = switch (c.kind) {
					case Node(_): macro @:pos(cp) __el.append(${node(c)});
					case Text(text): macro @:pos(cp) __el.append($v{text});
					case CodeBlock(code): macro @:pos(cp) __el.append(${Context.parseInlineString(code, cp)});
					case For(it):
						var it = switch (it.expr) {
							case EParenthesis(e): e;
							default: it;
						}
						macro @:pos(cp) for ($it) $b{c.children.map(child)};
					default: error("Unsupported markup", c.pmin, c.pmax);
				}
				return c.condition == null ? e : macro @:pos(cp) if (${c.condition.cond}) $e;
			}
			for (c in m.children)
				exprs.push(child(c));
			exprs.push(macro __el);
			return macro @:pos(p) $b{exprs};
		}

		try {
			var parser = new MarkupParser();
			parser.allowRawText = true;
			var root = parser.parse(str, pinf.file, pinf.min).children[0];
			var init = node(root, true);
			if (parent == null && !Lambda.exists(root.attributes, a -> a.name == "id"))
				error("The root must have an id", root.pmin, root.pmax);
			// Declares the id variables in the caller scope, `_` builds the tree
			var build = parent == null || root.kind.match(Node("parent")) ? init : macro $parent.append($init);
			vars.push({name: "_", expr: macro {$build; true;}});
		} catch (e : domkit.Error) {
			Context.error(e.message, makePos(e.pmin, e.pmax));
		}
		return {expr: EVars(vars), pos: dml.pos};
	}
	#end
}
