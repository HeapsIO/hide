package hrt.ui;

#if hui

typedef RegisteredCommand = {
	command: hrt.ui.HuiCommands.HuiCommand,
	context: hrt.ui.HuiCommands.ShortcutContext,
	callback: Void -> Void,
};

@:parser(hrt.ui.CssParser)
class HuiElement extends h2d.Flow #if hui implements h2d.domkit.Object #end implements hrt.tools.Macros.ForwardDecls {
	static var SRC =
		<hui-element>
		</hui-element>


	@:p public var enable(default, set) : Bool = true;
	@:p(bgType) var backgroundType(default, set) : String;
	@:p public var displayName: String;
	@:p public var styleEvents: Bool = true;

	/**
		key to use when saving props with the setDisplayState/getDisplayState functions
		If stats with a /, then the path is absolute (doesn't depend on its parent saveDisplayKey)
		If starts with a #, then the path is an ID and will be ignored by other paths (won't appear in the hierarchy)
	**/
	@:p public var saveDisplayKey(null, set): String;

	/**
		Actual path that will be used when using setDisplayState/getDisplayState functions.
		Will be null if :
			- this.saveDisplayKey is null
			- this.saveDisplayKey is not absolute and parent.saveDisplayPath is null
	**/
	public var saveDisplayPath(get, null): String = null;
	var lastStateLoadPath:String = null;


	// If the element is currently focused by the ui
	public var focused(default, null): Bool = false;

	/**Tooltip text that appears when the user hovers on the object for a given time**/
	@:p public var tip(default, set): Null<String> = null;
	function set_tip(v) {tip = v; makeInteractive(); return v;};

	public var onOut(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onOver(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onMove(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onClick(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onPush(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onRelease(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onKeyDown(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onKeyUp(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onTextInput(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onFocus(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onFocusLost(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onWheel(default, set) : hxd.Event->Void = emptyFuncEventVoid;
	public var onDoubleClick(default, set) : hxd.Event->Void = null;

	public var onDragStart(default, set) : Void -> Void = emtpyFuncVoidVoid;
	public var onDragEnd(default, set) : HuiDragOp -> Void = emptyFuncDragVoid; /** Called when the element started a drag opetaion and the operation ended (either cancelled or succesfull) **/
	public var onDragOver(default, set) : HuiDragOp -> Void = emptyFuncDragVoid; /** Called when someone starts to drag an item above this one**/
	public var onDragOut(default, set) : HuiDragOp -> Void = emptyFuncDragVoid; /** Called when someone leave this item **/
	public var onDragMove(default, set) : HuiDragOp -> Void = emptyFuncDragVoid; /** Called when someone is draging an item above this object and moves **/
	public var onDrop(default, set) : HuiDragOp -> Void = emptyFuncDragVoid; /** Called when the user drops a dragged operation on THIS element**/

	public var onAnyDragStart : HuiDragOp -> Void = emptyFuncDragVoid; /** Called when any drag and drop operation has started**/
	public var onAnyDragEnd : HuiDragOp -> Void = emptyFuncDragVoid; /** Called when any drag and drop operation has ended**/

	@:p public var propagateEvents(get, set): Bool;

	public var onChildrenChanged : Void -> Void = emtpyFuncVoidVoid;

	// background-* css properties can be applied before background-type, so the background is built on demand
	@:forwardDecls({ prefix: "background", whitelistMeta: [":p"], renames: ["background" => "backgroundStyle"], copyMeta: [":p", ":t"] })
	public var huiBg(get, never) : HuiBackground;
	@:p var backgroundAlpha(default, set) : Float = 1;
	@:p(filter) var backgroundFilter(never, set) : h2d.filter.Filter;
	public var parentElement(get, never): HuiElement;
	public var childElements(get, never): Array<HuiElement>;
	public var uiBase(get, never) : HuiBase;

	var registeredCommands: Array<RegisteredCommand> = null;
	var hovered = false;

	function set_enable(b) {
		if( !b && dom != null )
			dom.hover = dom.active = dom.focus = focused = false;
		if( dom != null )
			dom.toggleClass("disabled", !b);
		return enable = b;
	}

	function set_backgroundType(v) {
		if (backgroundType == v)
			return v;
		backgroundType = v;
		if (v == "hui") {
			if (background == null)
				buildBackground(null);
		} else if (background != null) {
			background.remove();
			background = null;  // Needed, see addChildAt
		}
		return v;
	}

	// background is managed by backgroundType only
	override function set_backgroundTile(t) {
		return backgroundTile = t;
	}

	function set_saveDisplayKey(v: String) : String {
		if (v == saveDisplayKey)
			return v;
		saveDisplayKey = v;
		if (allocated)
			invalidateSaveDisplayPath();
		return saveDisplayKey;
	}

	function get_saveDisplayPath() : String {
		if (saveDisplayPath != null)
			return saveDisplayPath;
		if (saveDisplayKey == null)
			return null;
		switch (saveDisplayKey.charAt(0)) {
			case "/" | "#":
				saveDisplayPath = saveDisplayKey;
				return saveDisplayPath;
			default:
		}
		var curParent = parentElement;

		while(curParent != null) {
			var parentPath = curParent.saveDisplayPath;
			if (parentPath != null && parentPath.charAt(0) != "#") {
				saveDisplayPath = parentPath + "/" + saveDisplayKey;
				return saveDisplayPath;
			}
			curParent = curParent.parentElement;
		}
		return null;
	}

	function set_onOut(v) {onOut = v; makeInteractive(); return v;};
	function set_onOver(v) {onOver = v; makeInteractive(); return v;};
	function set_onMove(v) {onMove = v; makeInteractive(); return v;};
	function set_onClick(v) {onClick = v; makeInteractive(); return v;};
	function set_onPush(v) {onPush = v; makeInteractive(); return v;};
	function set_onRelease(v) {onRelease = v; makeInteractive(); return v;};
	function set_onKeyDown(v) {onKeyDown = v; makeInteractive(); return v;};
	function set_onKeyUp(v) {onKeyUp = v; makeInteractive(); return v;};
	function set_onTextInput(v) {onTextInput = v; makeInteractive(); return v;};
	function set_onFocus(v) {onFocus = v; makeInteractive(); return v;};
	function set_onFocusLost(v) {onFocusLost = v; makeInteractive(); return v;};
	function set_onWheel(v) {onWheel = v; makeInteractive(); return v;};
	function set_onDoubleClick(v) {onDoubleClick = v; makeInteractive(); return v;};

	function set_onDragStart(v) {onDragStart = v; makeInteractive(); return v;};
	function set_onDragEnd(v) {onDragEnd = v; makeInteractive(); return v;};
	function set_onDragOver(v) {onDragOver = v; makeInteractive(); return v;};
	function set_onDragOut(v) {onDragOut = v; makeInteractive(); return v;};
	function set_onDragMove(v) {onDragMove = v; makeInteractive(); return v;};
	function set_onDrop(v) {onDrop = v; makeInteractive(); return v;};

	function get_propagateEvents() {return interactive?.propagateEvents;}
	function set_propagateEvents(v) {makeInteractive(); return interactive.propagateEvents = v;};

	override function set_overflow(v) {
		if (v == h2d.Flow.FlowOverflow.Scroll) {
			makeInteractive();
		}
		return super.set_overflow(v);
	}

	/* Avoid reflows when visibility don't actually change */
	override function set_visible(b:Bool):Bool {
		if (b != visible)
			return super.set_visible(b);
		return visible;
	}

	override function onAdd() {
		// reset save display path;
		saveDisplayPath = null;

		super.onAdd();

		if (lastStateLoadPath != saveDisplayPath) {
			onLoadState();
		}
	}

	function set_backgroundAlpha(v) { return backgroundAlpha = huiBg.alpha = v; }
	function set_backgroundFilter(v) { return huiBg.filter = v; }

	function get_huiBg() : HuiBackground {
		if (background == null)
			backgroundType = "hui";
		return Std.downcast(background, HuiBackground);
	}
	function get_parentElement() : HuiElement {return Std.downcast(parent, HuiElement);};
	function get_childElements() : Array<HuiElement> {return cast children.filter((e) -> Std.downcast(e, HuiElement) != null);};

	function get_uiBase() : HuiBase {
		var p : h2d.Object = this;
		while(p != null) {
			if (Std.downcast(p, HuiBase) != null)
				return cast p;
			p = p.parent;
		}
		return null;
	}

	var lastClickTime : Float = 0;

	public function new(?parent: h2d.Object) {
		super(parent);
		initComponent();
	}

	public function update(dt: Float) {
		for (c in children) {
			Std.downcast(c, HuiElement)?.update(dt);
		}
	}

	function invalidateSaveDisplayPath() {
		saveDisplayPath = get_saveDisplayPath();
		if (lastStateLoadPath != saveDisplayPath) {
			onLoadState();
			for (c in childElements) {
				c.invalidateSaveDisplayPath();
			}
		}
	}

	public function findParent<T:HuiElement>(?cl: Class<T>, ?filter: T -> Bool) : T {
		var current = this;
		while(current != null) {
			var toClass : T = cl != null ? Std.downcast(current, cl) : cast current;
			if (toClass != null) {
				if (filter == null || filter(toClass))
					return toClass;
			}
			current = current.parentElement;
		}
		return null;
	}

	/** Call a function on every HuiElement in this element tree**/
	public function rec(fn: (e: HuiElement) -> Void) {
		fn(this);
		for (child in this.children) {
			if (child == background)
				continue;
			var e = Std.downcast(child, HuiElement);
			if (e != null) {
				e.rec(fn);
			}
		}
	}

	public function getView() : HuiView<Dynamic> {
		return findParent(HuiView);
	}

	function execCommand(command: hrt.ui.HuiCommands.HuiCommand) {
		uiBase.checkCommand2(command, this);
	}

	function registerCommand(command: hrt.ui.HuiCommands.HuiCommand, context: hrt.ui.HuiCommands.ShortcutContext, cb: Void -> Void) {
		if (context == View || context == FocusedView) {
			if (Std.downcast(this, HuiView) == null) {
				var view = findParent(HuiView);

				if (view == null)
					throw "Cannot register command with View or FocusedView context if it doesn't have a view parent (you are probably in a popup)";

				if (context == View) {
					view.registerCommand(command, context, cb);
					return;
				} else  {
					view.registerCommand(command, context, cb);
					return;
				}
			}
		}

		if (context == View)
			context = ElementAndChildren;

		makeInteractive();
		registeredCommands ??= [];
		unregisterCommand(command);
		registeredCommands.push({command: command, callback: cb, context: context});
	}

	function unregisterCommand(command: hrt.ui.HuiCommands.HuiCommand) {
		if (registeredCommands == null)
			return;
		for (i => registeredCommand in registeredCommands) {
			if (registeredCommand.command == command) {
				registeredCommands.splice(i, 1);
				return;
			}
		}
	}

	public function makeInteractive() {
		if (enableInteractive)
			return;
		enableInteractive = true;
		interactive.cursor = null;

		interactive.name = Type.getClassName(Type.getClass(this));

		interactive.onOver = onOverInternal;
		interactive.onOut = onOutInternal;
		interactive.onMove = onMoveInternal;
		interactive.onClick = onClickInternal;
		interactive.onPush = onPushInternal;
		interactive.onRelease = onReleaseInternal;
		interactive.onReleaseOutside = onReleaseOutsideInternal;
		interactive.onKeyDown = onKeyDownInternal;
		interactive.onKeyUp = onKeyUpInternal;
		interactive.onTextInput = onTextInputInternal;
		interactive.enableRightButton = true;
	}

	public function setWidth(v: Int) {
		minWidth = maxWidth = v;
	}

	public function setHeight(v: Int) {
		minHeight = maxHeight = v;
	}

	override function makeBackground(tile): h2d.ScaleGrid {
		var b = HuiBackground.newPooled();
		b.dom = domkit.Properties.create("hui-background", b);
		return b;
	}

	override function makeScrollBar() {
		var bar = new HuiScrollbar();
		bar.dom.addClass("scrollbar");
		@:privateAccess bar.makeInteractive();
		return bar;
	}

	override function makeScrollBarCursor() {
		var cursor = new HuiElement();
		cursor.dom.addClass("cursor");
		@:privateAccess cursor.makeInteractive();
		cursor.interactive.propagateEvents = true;
		return cursor;
	}

	/**
		Override this to load data with "getDisplayState". It will be
		called when saveDisplayKey is properly initialized
	**/
	function onLoadState() {
		lastStateLoadPath = saveDisplayPath;
	}

	/**
		Add an element as a child of this element at the given position, but
		only uses the "real" elements and not the internal ones like background, scrollbar and interactive
	**/
	function addChildElementAt(e: h2d.Object, pos: Int) {
		var truePos = 0;
		while (pos > 0) {
			var c = getChildAt(truePos);
			if (background != c && scrollBar != c && interactive != c)
				pos --;

			truePos ++;
		}
		addChildAt(e, truePos);
	}

	override function addChildAt(s:h2d.Object, pos:Int) {
		super.addChildAt(s, pos);
		onChildrenChanged();
	}

	override function removeChild(s:h2d.Object) {
		super.removeChild(s);
		onChildrenChanged();
	}

	function removeChildElements() {
		for (child in childElements) {
			if (child.dom.hasClass("scrollbar"))
				continue;
			removeChild(child);
		}
		// very cursed
		for (child in children.copy()) {
			if (child is HuiText) {
				removeChild(child);
			}
		}
	}

	function saveDisplayState(key: String, value : Dynamic) : Void {
		if (saveDisplayPath == null)
			return;

		hide.Ide.inst.projectState.set(saveDisplayPath + ":" + key, value);
	}

	function getDisplayState(key: String, def: Dynamic) : Dynamic {
		if (saveDisplayPath == null)
			return def;

		return hide.Ide.inst.projectState.get(saveDisplayPath + ":" + key) ?? def;
	}

	function clearDisplayState(key: String) : Void {
		if (saveDisplayPath == null)
			return;

		hide.Ide.inst.projectState.remove(saveDisplayPath + ":" + key);
	}

	function getDisplayName() : String {
		return displayName ?? Type.getClassName(Type.getClass(this));
	}

	function checkDragFn(fn: HuiDragOp -> Void, event: hxd.Event) : Bool{
		if (fn != emptyFuncDragVoid) {
			var base = uiBase;
			if (base.currentDrag != null) {
				base.currentDrag.event = event;
				base.currentDrag.acceptDrop = true;
				fn(base.currentDrag);
				base.currentDrag.event = null;
				if (base.currentDrag.acceptDrop)
					event.propagate = false;
				return base.currentDrag.acceptDrop;
			}
		}
		return false;
	}


	function onOverInternal(e: hxd.Event) {
		if (!enable)
			return;
		var uiBase = uiBase;

		uiBase.updateTooltipOver(this);

		if (checkDragFn(onDragOver, e)) {
			@:privateAccess uiBase.currentDrag.setLastOver(this);
			e.propagate = false;
			return;
		}

		e.propagate = interactive.propagateEvents;

		if (uiBase.currentDrag != null)
			return;

		if (styleEvents)
			dom.hover = true;

		onOver(e);
		hovered = true;
	}

	function onOutInternal(e: hxd.Event) {
		if (!enable)
			return;

		if (onDragOut != emptyFuncDragVoid && @:privateAccess uiBase.currentDrag?.lastOver == this && checkDragFn(onDragOut, e)) {
			@:privateAccess uiBase.currentDrag.setLastOver(null);
			e.propagate = false;
			return;
		}

		if (styleEvents)
			dom.hover = false;
		e.propagate = interactive.propagateEvents;

		if (uiBase.currentDrag != null && !hovered)
			return;
		hovered = false;
		onOut(e);
	}

	function onMoveInternal(e: hxd.Event) {
		if (!enable)
			return;

		if (onDragMove != null && @:privateAccess uiBase.currentDrag?.lastOver == this) {
			if (checkDragFn(onDragMove, e)) {
				e.propagate = false;
				return;
			}
		}


		e.propagate = interactive.propagateEvents;

		if (uiBase.currentDrag != null)
			return;

		onMove(e);
	}

	var debugMe = false;

	function onClickInternal(e: hxd.Event) {
		if (!enable)
			return;

		if (e.button == hxd.Key.MOUSE_LEFT) {
			if (onDoubleClick != null) {
				var time = haxe.Timer.stamp();
				if (time - lastClickTime < 0.5) {
					onDoubleClick(e);
					lastClickTime = time;
					return;
				}
				lastClickTime = time;
			}
		}

		// Utility to break on the element under the mouse (to inspect it's state)
		if (hide.App.DEBUG && hxd.Key.isDown(hxd.Key.CONTEXT_MENU)) {
			hl.Api.breakPoint();
			debugMe = !debugMe;
			e.cancel = true;
			e.propagate = false;
			return;
		}

		onClick(e);
	}

	override function reflow() {
		if (debugMe)
			trace("break");
		super.reflow();
	}

	function onPushInternal(e: hxd.Event) {
		if (!enable)
			return;

		dom.active = true;

		uiBase.focusView(this);
		uiBase.focusElement(this, e);

		if (onDragStart != emtpyFuncVoidVoid) {
			var base = uiBase;
			var scene = getScene();
			base.startDragX = scene.mouseX;
			base.startDragY = scene.mouseY;

			scene.startCapture(dragTester.bind(scene), () -> {
				base.startDragX = hxd.Math.NaN;
				base.startDragY = hxd.Math.NaN;
			});
		}

		onPush(e);
	}

	function dragTester(scene: h2d.Scene, e:hxd.Event) {
		e.propagate = true;
		switch (e.kind) {
			case ERelease, EReleaseOutside:
				scene.stopCapture();
			case EMove:
				var base = uiBase;

				// if somehow our element has exited the tree;
				if (base == null) {
					scene.stopCapture();
					return;
				}
				var dist = hxd.Math.distance(base.startDragX - scene.mouseX, base.startDragY - scene.mouseY, 0);
				if (dist > HuiBase.dragDistanceThreshold) {
					scene.stopCapture();
					onDragStart();
				}
			default:
		}
	}

	function startDrag(type: String, data: Dynamic) : HuiDragOp {
		return uiBase.startDragOperation(this, type, data);
	}

	function onReleaseInternal(e: hxd.Event) {
		if (!enable)
			return;

		if (styleEvents)
			dom.active = false;

		onRelease(e);
	}

	function onReleaseOutsideInternal(e: hxd.Event) {
		if (!enable)
			return;

		if (styleEvents)
			dom.active = false;
	}

	function onKeyDownInternal(e: hxd.Event) {
		if (!enable)
			return;

		if (uiBase.checkCommand(e, this))
			return;

		onKeyDown(e);
	}

	function onKeyUpInternal(e: hxd.Event) {
		if (!enable)
			return;

		onKeyUp(e);
	}

	function onTextInputInternal(e: hxd.Event) {
		if (!enable)
			return;

		onTextInput(e);
	}

	function onFocusInternal(e: hxd.Event) {
		if (!enable) {
			//e.cancel = true;
			return;
		}

		focused = true;
		dom.focus = true;

		onFocus(e);
	}

	function onFocusLostInternal(e: hxd.Event) {
		if (!enable)
			return;

		if (focused) {
			focused = false;
			dom.focus = false;

			onFocusLost(e);
		}
	}

	override function onMouseWheel(e: hxd.Event) {
		if (!enable)
			return;


		var base = uiBase;
		var now = haxe.Timer.stamp();

		if (base.lastScrollTime + 0.35 < now) {
			uiBase.scrollFocus = null;
		}

		if (!uiBase.style.inspectModeActive || !hxd.Key.isDown(hxd.Key.SHIFT)) {

			if( (overflow == Scroll) && (base.scrollFocus == null || base.scrollFocus == this) ) {

				var maxScroll = Std.int(contentHeight - calculatedHeight);
				var newPos = hxd.Math.clamp(scrollPosY + e.wheelDelta * scrollWheelSpeed, 0, maxScroll);

				if (newPos != scrollPosY) {
					scrollPosY = newPos;

					// only take focus if we actually did scroll
					uiBase.scrollFocus = this;
					base.lastScrollTime = now;
				}
				e.propagate = uiBase.scrollFocus == null;
			}

			onWheel(e);
		}

	}

	static function emptyFuncEventVoid(e: hxd.Event) { }
	static function emtpyFuncVoidVoid() {}
	static function emptyFuncDragVoid(op: HuiDragOp) {}
}

#end
