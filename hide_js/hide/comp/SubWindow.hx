package hide.comp;

class SubWindow {
	public var window(default, null) : js.html.Window;
	public var anchor : js.html.Element;
	public var title(get, set) : String;
	function get_title() return doc.title;
	function set_title(v: String) {
		titleText.textContent = v;
		return doc.title = v;
	}
	/** content size, without the title bar **/
	public var minWidth(default, set) : Int = 0;
	public var minHeight(default, set) : Int = 0;
	function set_minWidth(v: Int) {
		minWidth = v;
		win.setMinimumSize(minWidth, minHeight + TITLE_BAR_HEIGHT);
		return v;
	}
	function set_minHeight(v: Int) {
		minHeight = v;
		win.setMinimumSize(minWidth, minHeight + TITLE_BAR_HEIGHT);
		return v;
	}

	var doc : js.html.HTMLDocument;
	var root : js.html.Element;
	var titleText : js.html.Element;
	var timer : haxe.Timer;
	var parentWindow : js.html.Window;
	var win : electron.Window;
	var closing = false;

	static inline var TITLE_BAR_HEIGHT = 22; // .sub-window-title-bar height

	/**
		`width` and `height` are the content size, without the title bar.
		Without `key`, the window bounds are not saved.
		`parent` gets the focus back when the window is closed while focused (main window by default).
		Without `visible`, the window stays hidden until `show` is called.
	**/
	public function new(width: Int, height: Int, ?key: String, ?x: Float, ?y: Float, ?parent: js.html.Window, visible = true) {
		var main = js.Browser.window;
		parentWindow = parent ?? main;
		var bounds : { x: Float, y: Float, w: Float, h: Float } = key != null ? hide.Ide.inst.globalState.get(key) : null;
		height += TITLE_BAR_HEIGHT;
		bounds ??= { x: x ?? main.screenX + (main.outerWidth - width) / 2, y: y ?? main.screenY + (main.outerHeight - height) / 2, w: width, h: height };

		var screen = main.screen;
		bounds.x = Math.max(screen.availLeft, Math.min(bounds.x, screen.availLeft + screen.availWidth - bounds.w));
		bounds.y = Math.max(screen.availTop, Math.min(bounds.y, screen.availTop + screen.availHeight - bounds.h));

		var sub = electron.Window.openSub(bounds.x, bounds.y, bounds.w, bounds.h, visible);
		window = sub.dom;
		win = sub.win;
		untyped window.__subWindow = this;
		doc = cast window.document;

		doc.open();
		doc.write("<!DOCTYPE html><html><head></head><body></body></html>");
		doc.close();

		for (s in js.Browser.document.querySelectorAll('link[rel="stylesheet"]')) {
			var link : js.html.LinkElement = cast doc.createElement("link");
			link.rel = "stylesheet";
			link.href = (cast s : js.html.LinkElement).href;
			doc.head.appendChild(link);
		}
		doc.body.classList.add("kit-sub-window");

		var titleBar = doc.createDivElement();
		titleBar.classList.add("sub-window-title-bar");
		titleText = doc.createSpanElement();
		titleBar.appendChild(titleText);
		var closeButton = doc.createButtonElement();
		closeButton.title = "Close";
		closeButton.innerHTML = '<i class="ico ico-close"></i>';
		closeButton.addEventListener("click", (_) -> close());
		titleBar.appendChild(closeButton);
		doc.body.appendChild(titleBar);

		root = doc.createElement("kit-root");
		doc.body.appendChild(root);

		window.addEventListener("resize", (_) -> onResize());
		window.addEventListener("keydown", (e) -> onKeyDown(e));
		window.addEventListener("beforeunload", (e) -> {
			if (!closing && onBeforeClose != null) {
				e.preventDefault();
				haxe.Timer.delay(close, 0);
				return;
			}
			// window.open takes the content bounds, screenX includes the invisible resize border on the left
			if (key != null)
				hide.Ide.inst.globalState.set(key,{ x: window.screenX + (window.outerWidth - window.innerWidth) / 2, y: window.screenY, w: window.innerWidth, h: window.innerHeight });
			main.removeEventListener("beforeunload", forceClose);
			timer.stop();
			onClose();
		});
		main.addEventListener("beforeunload", forceClose);

		// Manage closing of the window if anchor disappear
		timer = new haxe.Timer(300);
		timer.run = () -> if (anchor != null && !js.Browser.document.body.contains(anchor)) forceClose();
	}

	public function setContent(content: js.html.Element) {
		root.replaceChildren(content);
	}

	public function close() {
		if (onBeforeClose == null || onBeforeClose())
			forceClose();
	}

	public function forceClose() {
		closing = true;
		// not when closed by a focus loss
		if (doc.hasFocus() && !parentWindow.closed) {
			// the DOM focus() does not activate the native window
			var parent : SubWindow = untyped parentWindow.__subWindow;
			(parent != null ? parent.win : electron.Window.get()).focus();
		}
		window.close();
	}

	public function focus() {
		window.focus();
	}

	public function show() {
		win.show();
	}

	public dynamic function onKeyDown(e: js.html.KeyboardEvent) {}
	public dynamic function onResize() {}
	public var onBeforeClose : Void -> Bool;
	public dynamic function onClose() {}
}
