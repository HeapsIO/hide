package hide;
#if !editor
#error "Non editor code shouldn't depend on hide"
#end

enum MessageKind {
	Info;
	Error;
}

typedef WindowPos = { x : Int, y : Int, w : Int, h : Int, max : Bool };

typedef LayoutState = {
	var zones : haxe.DynamicAccess<{ views : Array<Dynamic>, selected : Int }>;
	var sizes : { left : Float, right : Float, bottom : Float };
}

class IdeCache {
	public var getTextureCache : Map<String, h3d.mat.Texture> = [];

	public function new() {};
}
@:expose
class Ide extends hide.tools.IdeData {

	public var initializing(default,null) : Bool;

	public var mouseX : Int = 0;
	public var mouseY : Int = 0;

	public var isWindows(get, never) : Bool;
	public var isFocused(get, never) : Bool;

	public var isCDB = false;
	public var isDebugger = false;

	public var gamePad(default,null) : hxd.Pad;

	public var titleBar(default, null) : hide.ui.TitleBar;

	var window : electron.Window;
	var zones : Map<hide.ui.View.DisplayPosition, hide.html.comp.TabViewContainer>;
	var middleZones : hide.html.comp.SplitContainer;
	var layoutSizes : { left : Float, right : Float, bottom : Float };
	var hasSavedSizes : Bool;
	var saveLayoutTimer : haxe.Timer;

	var currentFullScreen(default,set) : hide.ui.View<Dynamic>;
	var maximized : Bool;
	var fullscreen : Bool;
	var updates : Array<Void->Void> = [];
	// any window of the app focused, polled by mainLoop
	var appFocused = true;
	var appFocusPending = false;
	var views : Array<hide.ui.View<Dynamic>> = [];
	var lastClosedTabStates : Array<Dynamic> = [];

	var renderers : Array<h3d.mat.MaterialSetup>;
	var scripts : Map<String,Array<Void->Void>> = new Map();
	var hasReloaded = false;
	public var thumbnailMode : Bool = false;

	var dataTransfer : Map<String, Dynamic> = new Map();
	var sourceMaps = new Map<String, { sources : Array<String>, lines : Array<Array<Int>> }>();

	var hideRoot : hide.Element;
	var errorBanner : js.html.Element;
	var statusIcons : js.html.Element;

	public var show3DIcons = true;
	public var show3DIconsCategory : Map<hrt.impl.EditorTools.IconCategory, Bool> = new Map();

	static var firstInit = true;
	static inline var FILE_LINK = "hide://";
	static inline var PENDING_LINK = "hide-pending-link";

	var customMenus : Array<electron.MenuItem> = [];

	function new() {
		super();
		initPad();
		hxd.System.getClipboardText = () -> electron.Clipboard.get(Text);
		hxd.System.setClipboardText = (text) -> { electron.Clipboard.set(text, Text); return true; };
		var shaderErrors = new Map<String, Bool>();
		h3d.impl.RenderError.onRenderError = (error, msg : String) -> {
			var p = Std.downcast(h3d.impl.RenderContext.get(), h3d.scene.RenderContext)?.drawPass;
			var objName = p == null ? "" : " (" + p.obj.name + ")";
			var text = msg + objName;
			var shader = switch( error ) {
				case Shader(s): s;
				default: p?.shader;
			}
			var key = shader?.id + ":" + text;
			if (!shaderErrors.exists(key)) {
				shaderErrors.set(key, true);
				js.Browser.console.warn(text);
			}
			hide.comp.Scene.getCurrent()?.onRenderError(error, msg);
		};
		#if dx12
		hide.tools.NativeMeshTools.init();
		var cacheDir = js.Node.__dirname + "/jsdx";
		h3d.impl.PipelineCache.PipelineConfigCache.set(new h3d.impl.PipelineCache.PipelineConfigCache(cacheDir + "/psoconfig.dx12"));
		h3d.impl.Driver.setShaderCache(new h3d.impl.ShaderCache(cacheDir + "/shadercache.dx12", Binary));
		#end
		isCDB = Sys.getEnv("HIDE_START_CDB") == "1" || electron.App.name == "CDB";
		isDebugger = electron.App.isDebuggerAttached();
		electron.App.onDebuggerChange((b) -> isDebugger = b);

		var thumb = StringTools.contains(js.Browser.window.location.href, "thumbnail");
		if (thumb) {
			thumbnailMode = true;
			readOnlyConfig = true;
		}

		function wait() {
			if( monaco.ScriptEditor == null && !thumbnailMode ) {
				haxe.Timer.delay(wait, 10);
				return;
			}
			startup();
		}
		wait();
	}

	function initPad() {
		gamePad = hxd.Pad.createDummy();
		hxd.Pad.wait((p) -> gamePad = p);
	}

	function thumbnailInit() {
		var generator = @:privateAccess new hide.tools.ThumbnailGenerator();
	}

	function startup() {

		HideRes.init();

		inst = this;
		window = electron.Window.get();
		// see ElectronMain customTitleBar
		if( !thumbnailMode && Sys.systemName() != "Mac" )
			titleBar = new hide.ui.TitleBar(window);
		var cwd = Sys.getCwd();
		for( a in electron.App.argv ) {
			var pre = "--project-dir=";
			if( StringTools.startsWith(a, pre) )
				projectOverride = a.substr(pre.length);
			else if( StringTools.startsWith(a, "--user-data-dir=") )
				userDataPath = electron.App.dataPath.split("\\").join("/");
			else if( a == "--default-config" )
				defaultConfig = true;
		}
		initConfig(cwd);
		var current = currentProject;
		if( current == "" ) cwd;
		var linkProject = thumbnailMode ? null : getLaunchLinkProject();
		if( linkProject != null )
			current = linkProject;

		var args = js.Browser.document.URL.split("?")[1];
		if( args != null ) {
			var parts = args.split("&");
			var vars = new Map();
			for( p in parts ) {
				var p = p.split("=");
				vars.set(p[0],StringTools.urlDecode(p[1]));
			}
			// the editor state is written by the main window in another process : it can be read while partially written
			var project = vars.get("project");
			if( thumbnailMode && project != null )
				current = project;
		}

		var xMax = 1;
		var yMax = 1;
		for( s in electron.Screen.screens ) {
			if( s.work_area.x + s.work_area.width > xMax )
				xMax = s.work_area.x + s.work_area.width;
			if( s.work_area.y + s.work_area.height > yMax )
				yMax = s.work_area.y + s.work_area.height;
		}
		if( !thumbnailMode ) {
			var wp : WindowPos = globalState.get("windowPos");
			if( wp != null ) {
				if( wp.w > 400 && wp.h > 300 )
					window.resizeTo(wp.w, wp.h);
				if( wp.x >= 0 && wp.y >= 0 && wp.x < xMax && wp.y < yMax)
					window.moveTo(wp.x, wp.y);
				if( wp.max ) {
					window.maximize();
					maximized = true;
				}
			}
		}

		if (!thumbnailMode)
			window.show(true);

		if( !sys.FileSystem.exists(current) || !sys.FileSystem.isDirectory(current) ) {
			if( current != "" ) js.Browser.alert(current+" no longer exists");
			// no project : forced empty without forgetting the saved one
			projectOverride = "";
			current = "";
		}

		setProject(current);
		loadProject();

		if (thumbnailMode) {
			hxd.System.setLoop(mainLoop);
			return;
		}

		js.Browser.window.addEventListener("beforeunload", function() {
			globalState.flush();
			projectState.flush();
		});
		js.Browser.document.addEventListener("mousedown", function(e) {
			mouseX = e.x;
			mouseY = e.y;
		});
		js.Browser.document.addEventListener("mousemove", function(e) {
			mouseX = e.x;
			mouseY = e.y;
		});
		js.Browser.window.addEventListener("contextmenu", function(e : js.html.MouseEvent) {
			if (e.defaultPrevented || js.Browser.document.querySelector(".hide-context-menu:popover-open") != null)
				return;
			e.preventDefault();
			hide.comp.ContextMenu.createFromEvent(e, [{ label : "Reload App", click : reload }]);
		});
		window.on('maximize', function() {
			if(fullscreen) return;
			maximized = true;
			onWindowChange();
		});
		window.on('restore', function() {
			if(fullscreen) return;
			maximized = false;
			onWindowChange();
		});
		window.on('move', function() haxe.Timer.delay(onWindowChange,100));
		window.on('resize', function() haxe.Timer.delay(onWindowChange,100));
		if (!thumbnailMode) {
			window.on('close', function() {
				if( hasReloaded ) return;
				if( !isDebugger )
					for( v in views )
						if( !v.onBeforeClose() )
							return;
				window.close(true);
			});
		}

		window.on("blur", function() { if( h3d.Engine.getCurrent() != null && !hasReloaded ) hxd.Key.initialize(); });

		// handle commandline parameters
		electron.App.onOpen(function(args) {
			if( hasReloaded ) return;
			var isFocusNeeded = false;
			for( arg in args )
				if( !openArg(arg) )
					isFocusNeeded = true;
			if( isFocusNeeded )
				window.focus();
		});

		electron.App.onGpuCrash(function(details) {
			var lost = 'GPU process lost (${details.reason}, exit code ${details.exitCode})';
			hide.tools.CrashReport.log(lost);
			hide.tools.CrashReport.logGpu(lost);
			if( !hasReloaded ) showGpuCrash(details);
		});
		hide.tools.CrashReport.startGpuLog();

		var body = js.Browser.document.body;
		window.on("focus", function() {
			if(fileExists(databaseFile) && getFileText(databaseFile) != lastDBContent) {
				if(js.Browser.window.confirm(databaseFile + " has changed outside of Hide. Do you want to reload?")) {
					loadDatabase(true);
					hide.comp.cdb.Editor.refreshAll(true);
				};
			}
		});
		function dragFunc(drop : Bool, e : js.html.DragEvent) {
			syncMousePosition(e);
			var view = getViewAt(mouseX, mouseY);
			if (view != null) {
				var handled = drop ? view.onDrop(e) : view.onDrag(e);
				if (handled) {
					e.preventDefault();
					e.stopPropagation();
					return true;
				}
			}
			return false;
		}

		body.ondragenter = function(e:js.html.DragEvent) {
			dragFunc(false, e);
			return false;
		};

		body.ondragover = function(e:js.html.DragEvent) {
			dragFunc(false, e);
			return false;
		};
		body.ondrop = function(e:js.html.DragEvent) {
			if(!dragFunc(true, e)) {
				for( f in e.dataTransfer.files )
					openFile(electron.App.getPathForFile(f));
				e.preventDefault();
			}
			return false;
		}
		body.ondragend = function(e: js.html.DragEvent) {
			for (v in views) {
				if (v != null)
					v.onDragEnd(e);
			}
			e.preventDefault();
			e.stopPropagation();
			return true;
		}

		// dispatch global keys based on mouse position
		new Element(body).keydown(function(e) {
			var view = getViewAt(mouseX, mouseY);
			if(view != null) view.processKeyEvent(e);
		});

		hrt.impl.EditorTools.setupIconCategories();

		refreshFont();
	}

	public function getViews<K,T:hide.ui.View<K>>( cl : Class<T> ) {
		return [for( v in views ) { var t = Std.downcast(v,cl); if( t != null ) t; }];
	}

	function getViewAt(x : Float, y : Float) {
		var pickedEl = js.Browser.document.elementFromPoint(x, y);
		for( v in views ) {
			var viewEl = v.element[0];
			var el = pickedEl;
			while(el != null) {
				if(el == viewEl) return v;
				el = el.parentElement;
			}
		}
		return null;
	}

	function syncMousePosition(e:js.html.MouseEvent) {
		mouseX = e.clientX;
		mouseY = e.clientY;
		for( c in new Element("canvas") ) {
			var s : hide.comp.Scene = (c:Dynamic).__scene;
			if( s != null ) @:privateAccess {
				if (s.window != null) {
					s.window.curMouseX = mouseX;
					s.window.curMouseY = mouseY;
				}
			}
		}
	}

	function get_isWindows() {
		return Sys.systemName() == "Windows";
	}

	function get_isFocused() {
		return appFocused;
	}
	public function focus() {
		window.focus();
	}
	public function blur() {
		window.blur();
	}

	function onWindowChange() {
		if( hasReloaded )
			return;
		var wp : WindowPos = globalState.get("windowPos", { x : 0, y : 0, w : 0, h : 0, max : false });
		wp.max = maximized;
		if( !maximized ) {
			wp.x = window.x;
			wp.y = window.y;
			wp.w = window.width;
			wp.h = window.height;
		}
		globalState.set("windowPos", wp);

		for (v in views)
			v.onResize();
	}

	function initLayout() {
		initializing = true;

		if( projectState.get("layouts") != null )
			projectState.remove("layouts"); // golden layouts
		var state : LayoutState = isCDB ? null : projectState.get("layout");
		layoutSizes = state?.sizes ?? { left : 350, right : 350, bottom : 300 };
		hasSavedSizes = state?.sizes != null;

		if (hideRoot != null) {
			for( v in views.copy() )
				v.destroy();
			hideRoot.remove();
			hideRoot = null;
		}
		hideRoot = new Element('<div class="hide-root"></div>').appendTo(new Element("body"));

		function onResize(_) {
			for( pos => z in zones ) {
				if( z.hidden )
					continue;
				switch( pos ) {
				case Left: layoutSizes.left = z.offsetWidth;
				case Right: layoutSizes.right = z.offsetWidth;
				case Bottom: layoutSizes.bottom = z.offsetHeight;
				default:
				}
			}
			hasSavedSizes = true;
			onLayoutChanged();
		}
		hide.html.Html.build(hideRoot.get(0),
			<hide-split-container id="layout-root" class="layout-root">
				<hide-tab-view-container id="content_left" anchor="previous" size={layoutSizes.left} auto-hide-empty/>
				<hide-split-container id="middle-zones" direction="vertical">
					<hide-tab-view-container id="content_center"/>
					<hide-tab-view-container id="content_bottom" anchor="next" size={layoutSizes.bottom} auto-hide-empty/>
				</hide-split-container>
				<hide-tab-view-container id="content_right" anchor="next" size={layoutSizes.right} auto-hide-empty/>
			</hide-split-container>
		);
		this.middleZones = middleZones;
		zones = new Map();
		for( z in [content_left, content_center, content_bottom, content_right] ) {
			zones.set(z.id, z);
			new js.html.MutationObserver((_, _) -> {
				refreshZones();
				onLayoutChanged();
			}).observe(z, { childList : true });
		}
		layoutRoot.addEventListener("split-resize", onResize);
		middleZones.addEventListener("split-resize", onResize);

		if( errorBanner != null )
			hideRoot.get(0).prepend(errorBanner);
		if( isProjectValid() ) {
			var launcherParent;
			if( titleBar != null ) {
				titleBar.launcher.innerHTML = "";
				launcherParent = titleBar.launcher;
			} else {
				hide.html.Html.build(hideRoot.get(0), <div id="launcherBar" class="launcher-bar"/>);
				hideRoot.get(0).prepend(launcherBar);
				launcherParent = launcherBar;
			}
			new hide.comp.GameLauncherWidget(new Element(launcherParent));
		}

		var initViews = [];
		var selectedViews = [];
		if( state != null ) {
			var order : Array<hide.ui.View.DisplayPosition> = [Left, Center, Bottom, Right];
			for( pos in order ) {
				var z = state.zones.get(pos);
				if( z == null )
					continue;
				var selected = null;
				for( i => s in z.views ) {
					// RefViewer content is not saved
					if( s.componentName == "hide.view.RefViewer" )
						continue;
					var view = addView(s, pos);
					initViews.push(view);
					if( i == z.selected )
						selected = view;
				}
				if( selected != null )
					selectedViews.push(selected);
			}
		}
		refreshZones();

		// register a global shortcut that break in the debugger
		// on Alt+F1. Usefull to debug UI elements that are temporary
		// Note : the debugger window must be open for this to work
		electron.App.registerGlobalShortcut("Alt+F1", () -> js.Lib.debug());

		initializing = false;
		for( v in initViews )
			initView(v);
		for( v in selectedViews )
			v.activate();
		if( views.length == 0 ) {
			if( !isProjectValid() )
				open("hide.view.NoProject", {}, Center);
			else if( isCDB )
				open("hide.view.cdb.CdbTable",{}, function(v) v.fullScreen = true);
			else
				open("hide.view.FileBrowser",{savedLayout: "SingleTree"}, Left);
		}
		if( firstInit ) {
			firstInit = false;
			for( arg in electron.App.argv )
				openArg(arg);
			var pendingLink = js.Browser.window.sessionStorage.getItem(PENDING_LINK);
			if( pendingLink != null ) {
				js.Browser.window.sessionStorage.removeItem(PENDING_LINK);
				openArg(pendingLink);
			}
		}

		hxd.System.setLoop(mainLoop);
	}

	/**
		Creates the view of `state` in the zone `position`, or in its registered one if it can't be docked there.
	**/
	function addView( state : Dynamic, position : hide.ui.View.DisplayPosition ) {
		var name : String = state.componentName;
		if( !hide.ui.View.viewClasses.exists(name) ) {
			state.deletedComponent = name;
			name = "hide.view.Unknown";
		}
		var view = hide.ui.View.createView(name, state);
		var zone = zones.get(position);
		if( zone == null || !@:privateAccess zone.canDropPane(view.element[0], null) )
			zone = zones.get(view.defaultOptions.position);

		var width = view.defaultOptions.width;
		var pos : hide.ui.View.DisplayPosition = zone.id;
		if( width != null && !hasSavedSizes && zone.children.length == 0 && (pos == Left || pos == Right) ) {
			zone.setAttribute("size", "" + width);
			if( pos == Left ) layoutSizes.left = width else layoutSizes.right = width;
		}

		zone.addView(view);
		return view;
	}

	function initView( view : hide.ui.View<Dynamic> ) {
		if( isDebugger ) view.rebuild() else try view.rebuild() catch( e : Dynamic ) error(view+":"+e);
	}

	/**
		Hides the zones of the other views in fullscreen, and the views not linked to the selected center view.
		Empty side zones hide themselves.
	**/
	function refreshZones() {
		if( zones == null )
			return;
		var centerView = zones.get(Center).getSelectedView();
		for( zone in zones ) {
			for( v in zone.views ) {
				var linkedTo = v.defaultOptions.linkedTo;
				if( linkedTo == null )
					continue;
				var hidden = !Lambda.exists(linkedTo, c -> Std.isOfType(centerView, c));
				if( v.element[0].hidden != hidden )
					v.element[0].hidden = hidden;
			}
		}
		refreshInspector();
		for( zone in zones ) {
			if( zone.hasAttribute("auto-hide-empty") && !zone.hasVisiblePanes() )
				continue;
			var hidden = currentFullScreen != null && currentFullScreen.container != zone;
			if( zone.hidden != hidden )
				zone.hidden = hidden;
		}
		var hidden = zones.get(Center).hidden && zones.get(Bottom).hidden;
		if( middleZones.hidden != hidden )
			middleZones.hidden = hidden;
	}

	function refreshInspector() {
		var centerView = zones.get(Center).getSelectedView();
		for( v in getViews(hide.view.Inspector) )
			v.inspect(centerView);
	}

	/**
		Closes all the views and goes back to the default layout.
	**/
	function resetLayout() {
		for( v in views.copy() )
			if( !v.close() )
				return;
		projectState.remove("layout");
		initLayout();
	}

	function mainLoop() {
		hxd.Timer.update();
		@:privateAccess hxd.Pad.syncPads();

		// async : the loop does not wait for the main process
		if( !appFocusPending ) {
			appFocusPending = true;
			electron.App.isFocused().then(
				(b) -> { appFocused = b; appFocusPending = false; },
				(_) -> appFocusPending = false
			);
		}

		for( f in updates )
			f();
	}

	public function setFullscreen(b : Bool) {
		if (b) {
			fullscreen = true;
			window.maximize();
			window.enterFullscreen();
		} else {
			window.leaveFullscreen();

			// changing fullscreen triggers spurious "restore" events
			haxe.Timer.delay(function() {
				fullscreen = false;
				if(maximized)
					window.maximize();
			}, 150);
		}
	}

	function set_currentFullScreen(v) {
		if( v == currentFullScreen )
			return v;
		currentFullScreen = v;
		if( !isCDB )
			setFullscreen(v != null);
		refreshZones();
		return v;
	}

	function onLayoutChanged() {
		// views are only destroyed when closed
		for( v in views )
			if( !v.element[0].isConnected )
				js.Browser.console.warn(v + " was removed from the layout without being closed");
		if( initializing || isCDB || zones == null || saveLayoutTimer != null )
			return;
		saveLayoutTimer = haxe.Timer.delay(function() {
			saveLayoutTimer = null;
			projectState.set("layout", saveLayout());
		}, 100);
	}

	function saveLayout() : LayoutState {
		var state : LayoutState = { zones : {}, sizes : layoutSizes };
		for( pos => zone in zones ) {
			var views = [];
			var selected = 0;
			var selectedView = zone.getSelectedView();
			for( i => v in zone.views ) {
				if( v == selectedView )
					selected = i;
				views.push(v.state);
			}
			state.zones.set(pos, { views : views, selected : selected });
		}
		return state;
	}

	public function setClipboard( data : String, type: electron.Clipboard.ClipboardType = Text ) {
		electron.Clipboard.set(data, type);
	}

	public function setClipboardMultiple( datas: Array<electron.Clipboard.ClipboardData> ) {
		electron.Clipboard.setMultiple(datas);
	}

	public function getClipboard(type: electron.Clipboard.ClipboardType = Text) {
		return electron.Clipboard.get(type);
	}


	public function setData(key: String,  data: Dynamic) {
		dataTransfer.set(key, data);
	}

	public function getData(key: String) {
		return dataTransfer.get(key);
	}

	public function popData(key: String) {
		var d = dataTransfer.get(key);
		dataTransfer.remove(key);
		return d;
	}


	public function registerUpdate( updateFun ) {
		updates.push(updateFun);
	}

	public function unregisterUpdate( updateFun ) {
		for( u in updates )
			if( Reflect.compareMethods(u,updateFun) ) {
				updates.remove(u);
				return true;
			}
		return false;
	}

	public function makeSignature( content : String ) {
		var sign = js.node.Crypto.createHash(js.node.Crypto.CryptoAlgorithm.MD5);
		return sign.update(content).digest("base64");
	}

	public function cleanObject( v : Dynamic ) {
		for( f in Reflect.fields(v) )
			if( Reflect.field(v, f) == null )
				Reflect.deleteField(v, f);
	}

	static var textureCacheKey = "TextureCache";

	public function getHideResPath(basePath:String) {
		return getPath("${HIDE}/res/" + basePath);
	}

	// Get a texture from a file on disk. Cache the results
    public function getTexture(fullPath:String) {
		if (fullPath == null)
			return null;


		var engine = h3d.Engine.getCurrent();
		var cache : IdeCache = cast @:privateAccess engine.resCache.get(IdeCache);
		if(cache == null) {
			cache = new IdeCache();
			@:privateAccess engine.resCache.set(IdeCache, cache);
		}

		var texCache = cache.getTextureCache;

		var tex = texCache[fullPath];
		if (tex != null)
			return tex;

        var data = sys.io.File.getBytes(fullPath);
		var res = hxd.res.Any.fromBytes(fullPath, data);
		tex = res.toImage().toTexture();

		texCache.set(fullPath, tex);
		return tex;
	}

	var showErrors = true;
	override function error( e : Dynamic ) {
		if( showErrors ) {
			onIdeError(e);
			if( !js.Browser.window.confirm(e) )
				showErrors = false;
		}

		if( !showErrors && errorBanner == null ) {
			hide.html.Html.build(hideRoot.get(0),
				<div id="banner" class="error-suppressed">
					<button onclick={(_) -> reload()}><i class="icon ico ico-refresh"></i>Reload</button>
					<span>Errors are currently suppressed in the editor. Please save your work and reload.</span>
				</div>
			);
			errorBanner = banner;
			hideRoot.get(0).prepend(banner);
		}

		js.Browser.console.error(e);
	}

	public function quickError( msg : Dynamic, timeoutSeconds : Float = 5.0 ) {
		js.Browser.console.error(msg);

		globalMessage(msg, Error, timeoutSeconds);
	}

	public function formatStack( stack : String ) {
		var e = stack;
		e = ~/\(?chrome-extension:\/\/[a-z0-9\-\.\/]+.js:[0-9]+:[0-9]+\)?/g.replace(e,"");
		e = ~/(file:\/\/\/[^()\s]+\.js):([0-9]+):([0-9]+)/g.map(e, function(r) {
			var file = r.matched(1);
			var map = sourceMaps.get(file);
			if( map == null ) {
				map = loadSourceMap(file);
				sourceMaps.set(file, map);
			}

			var segs = map.lines[Std.parseInt(r.matched(2)) - 1];
			var col = Std.parseInt(r.matched(3)) - 1;
			var i = segs == null ? -1 : segs.length - 3;
			while( i >= 0 && segs[i] > col )
				i -= 3;
			return i < 0 ? r.matched(0) : map.sources[segs[i + 1]] + ":" + (segs[i + 2] + 1);
		});
		e = ~/at ([A-Za-z0-9_\.\$]+)/g.map(e,function(r) { var path = r.matched(1); path = path.split("$hx_exports.").pop().split("$hxClasses.").pop(); return path; });
		return e.split("\t").join("    ");
	}

	function loadSourceMap( file : String ) {
		var map : { sources : Array<String>, mappings : String } = try haxe.Json.parse(sys.io.File.getContent(StringTools.urlDecode(file.substr(8)) + ".map")) catch( e : Dynamic ) null;
		if( map == null )
			return { sources : [], lines : [] };

		var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
		var vlq = [];
		for( i in 0...chars.length )
			vlq[chars.charCodeAt(i)] = i;

		var m = map.mappings;
		var cur = [];
		var lines = [cur];
		var genCol = 0, src = 0, srcLine = 0;
		var field = 0, value = 0, shift = 0;
		for( i in 0...m.length ) {
			var c = StringTools.fastCodeAt(m, i);
			if( c == ";".code ) {
				cur = [];
				lines.push(cur);
				genCol = 0;
				field = 0;
				continue;
			}
			if( c == ",".code ) {
				field = 0;
				continue;
			}

			var d = vlq[c];
			value += (d & 31) << shift;
			if( (d & 32) != 0 ) {
				shift += 5;
				continue;
			}
			var v = (value & 1) == 0 ? value >> 1 : -(value >> 1);
			value = shift = 0;
			switch( field++ ) {
			case 0: genCol += v;
			case 1: src += v;
			case 2:
				srcLine += v;
				cur.push(genCol);
				cur.push(src);
				cur.push(srcLine);
			default:
			}
		}

		var classPaths = hide.tools.ClassPaths.get();
		var sources = [for( s in map.sources ) {
			var path = StringTools.replace(s, "file:///", "");
			var lower = path.toLowerCase();
			for( cp in classPaths )
				if( StringTools.startsWith(lower, cp) ) {
					path = path.substr(cp.length);
					break;
				}
			path;
		}];

		return { sources : sources, lines : lines };
	}

	function loadProject() {
		setWindowTitle();
		hxsl.Cache.clear();

		var localDir = sys.FileSystem.exists(resourceDir) ? resourceDir : projectDir;
		var fsconf = currentConfig.get("fs.config", "default");
		hxd.res.Loader.currentInstance = new CustomLoader(new hxd.fs.LocalFileSystem(localDir,fsconf));
		renderers = [
			new hide.Renderer.MaterialSetup("Default"),
			new hide.Renderer.PbrSetup("PBR"),
		];

		var plugins : Array<String> = currentConfig.get("plugins");
		for ( plugin in plugins )
			loadPlugin(plugin, function() {});

		loadDatabase();

		sourceMaps = new Map();
		if( currentConfig.get("debug.displayErrors")  ) {
			js.Browser.window.onerror = function(msg, url, line, col, error) {
				if( error == null ) return true; // some internal chrome errors are only a msg, skip
				this.error(formatStack(error.stack));
				return true;
			};
		} else
			Reflect.deleteField(js.Browser.window, "onerror");

		waitScripts(function() {
			var extraRenderers = currentConfig.get("renderers");
			for( name in Reflect.fields(extraRenderers) ) {
				var clName = Reflect.field(extraRenderers, name);
				var cl = try js.Lib.eval(clName) catch( e : Dynamic ) null;
				if( cl == null  ) {
					error(clName+" could not be found");
					return;
				}
				renderers.push(Type.createInstance(cl,[]));
			}

			var render = renderers[0];
			var rendererName : String = projectState.get("renderer", currentConfig.get("defaultRenderer"));
			for( r in renderers ) {
				var name = r.displayName == null ? r.name : r.displayName;
				if( name == rendererName ) {
					render = r;
					break;
				}
			}
			h3d.mat.MaterialSetup.current = render;

			if (thumbnailMode) {
				// after the plugins : the generator scene must use the project renderer
				thumbnailInit();
				return;
			}
			initMenu();
			initLayout();
		});
	}

	function waitScripts( f : Void -> Void ) {
		if( !isScriptLoading() ) {
			f();
			return;
		}
		var wait = scripts.get("");
		if( wait == null ) {
			wait = [];
			scripts.set("",wait);
		}
		wait.push(f);
	}

	function isScriptLoading() {
		for( s in scripts.keys() )
			if( s != "" && scripts.get(s).length > 0 )
				return true;
		return false;
	}

	public function injectCss(data: String) {
		var head = new Element("head");
		var style = new Element("<style>").appendTo(head);
		style.text(data);
	}

	function loadPlugin( file : String, callb : Void -> Void, ?forceType : String ) {
		file = getPath(file);
		var wait = scripts.get(file);
		if( wait != null ) {
			if( wait.length == 0 )
				callb();
			else
				wait.push(callb);
			return;
		}
		wait = [callb];
		scripts.set(file, wait);
		function onLoad() {
			scripts.set(file, []);
			for( w in wait )
				w();
			if( !isScriptLoading() ) {
				wait = scripts.get("");
				scripts.set("",[]);
				for( w in wait ) w();
			}
		}
		function onError() {
			error("Error while loading "+file);
		}
		var type = forceType == null ? haxe.io.Path.extension(file).toLowerCase() : forceType;
		switch ( type ) {
			case "js":
				var e = js.Browser.document.createScriptElement();
				e.addEventListener("load", onLoad);
				e.addEventListener("error", onError);
				e.async = false;
				e.type = "text/javascript";
				e.src = "file://"+file.split("\\").join("/");
				js.Browser.document.body.appendChild(e);
				fileWatcher.register(file,reload);
			case "css":
				var e = js.Browser.document.createLinkElement();
				e.addEventListener("load", onLoad);
				e.addEventListener("error", onError);
				e.rel = "stylesheet";
				e.type = "text/css";
				e.href = "file://" + file.split("\\").join("/");
				js.Browser.document.body.appendChild(e);
				fileWatcher.register(file, () -> reloadCss());
			default: error('Unknown plugin type $type for file $file');
		}
	}

	inline function loadScript( file : String, callb : Void -> Void ) {
		loadPlugin(file, callb);
	}

	public function reload() {
		hasReloaded = true;
		fileWatcher.dispose();
		electron.App.unregisterGlobalShortcut("Alt+F1");
		hide.tools.FileManager.onBeforeReload();
		hide.view.RemoteConsoleView.onBeforeReload();
		js.Browser.location.reload();
	}

	public function reloadCss(path: String = null) {
		var css = new js.jquery.JQuery('link[type="text/css"]');
		css.each(function(i, e) : Void {
			var link : js.html.LinkElement = cast e;
			if (path == null || StringTools.contains(link.href, path)) {
				link.href = link.href.split("?")[0] + "?" + haxe.Timer.stamp();
			}
		});
	}

	public function getCDBContent<T>( sheetName : String ) : Array<T> {
		for( s in database.sheets )
			if( s.name == sheetName ) {
				var s = Reflect.copy(@:privateAccess s.realSheet.sheet);
				s.lines = [for( l in s.lines ) Reflect.copy(l)];
				@:privateAccess cdb.Types.Index.initLines(s);
				return cast s.lines;
			}
		return null;
	}

	public function getUnCachedUrl( path : String ) {
		return "file://" + getPath(path) + "?t=" + fileWatcher.getVersion(path);
	}

	public static var IMG_EXTS = ["jpg", "jpeg", "gif", "png", "raw", "dds", "hdr", "tga"];
	public function chooseImage( onSelect, allowNull=false ) {
		chooseFile(IMG_EXTS, onSelect, allowNull);
	}

	public function chooseFileOptions(onSelect: Null<Array<String>> -> Void, options: {
		?exts : Array<String>,
		?workingDir: String,
		?onlyDirectory: Bool,
		?saveAs: String,
		?isAbsolute: Bool,
		?allowNull: Bool,
		?multiple: Bool,
	} = null) {
		options = options ?? {};

		var defaultPath = resourceDir;
		if (options.workingDir != null && options.workingDir != "#MISSING")
			defaultPath = getPath(options.workingDir);
		if (options.saveAs != null)
			defaultPath = haxe.io.Path.isAbsolute(options.saveAs) ? options.saveAs : defaultPath + "/" + options.saveAs;
		if (isWindows)
			defaultPath = defaultPath.split("/").join("\\");

		function onResult(files: Array<String>) {
			if (files == null) {
				if (options.allowNull) onSelect(null);
				return;
			}
			if (options.isAbsolute != true)
				files = [for (f in files) makeRelative(f)];
			onSelect(files);
		}

		var dialogOptions : electron.Dialog.FileDialogOptions = {
			defaultPath: defaultPath,
			exts: options.exts,
			directory: options.onlyDirectory == true,
			multiple: options.multiple == true,
		};
		if (options.saveAs != null)
			electron.Dialog.saveFile(dialogOptions, (file) -> onResult(file == null ? null : [file]));
		else
			electron.Dialog.openFiles(dialogOptions, onResult);
	}

	public function addStatusIcon(e: hide.Element) {
		if( statusIcons == null ) {
			statusIcons = js.Browser.document.createDivElement();
			statusIcons.classList.add("status-icons");
		}
		var wrapper = js.Browser.document.createDivElement();
		wrapper.classList.add("status-icon");
		for( el in e.get() )
			wrapper.appendChild(el);
		statusIcons.appendChild(wrapper);
	}

	public function chooseFiles( exts : Array<String>, onSelect : Array<String> -> Void, allowNull=false ) {
		chooseFileOptions(onSelect, {exts: exts, allowNull: allowNull, multiple: true});
	}

	public function chooseFile( exts : Array<String>, onSelect : Null<String> -> Void, allowNull = false, workingdir:String = null) {
		chooseFileOptions((files) -> onSelect(files != null ? files.pop() : null), {exts: exts, allowNull: allowNull, workingDir: workingdir});
	}

	public function chooseFileSave( defaultPath : String, onSelect : String -> Void, allowNull=false ) {
		chooseFileOptions((files) -> onSelect(files != null ? files.pop() : null),{saveAs: defaultPath,allowNull: allowNull,});
	}

	public function chooseDirectory( onSelect : String -> Void, ?isAbsolute = false, allowNull=false ) {
		chooseFileOptions((files) -> onSelect(files != null ? files.pop() : null),{isAbsolute: isAbsolute,onlyDirectory: true,allowNull: allowNull,});
	}

	public function search(text : String, ?filesToInclude : Array<String>, ?filesToExclude : Array<String>) : Array<hide.view.RefViewer.Reference> {
		var refs : Array<hide.view.RefViewer.Reference> = [];

		var includeReg : EReg = filesToInclude == null ? null : new EReg('.[.](${[for (i in filesToInclude) '${i}'].join("|")})$', "");
		var exludeReg : EReg = filesToExclude == null ? null : new EReg('.[.](${[for (i in filesToExclude) '${i}'].join("|")})$', "");
		if (text == "")
			return refs;

		var searchReg = new EReg(EReg.escape(text), "g");
		function rec(path : String, file : String) {
			var absPath = path + "/" + file;
			var files = sys.FileSystem.readDirectory(absPath);
			for (f in files) {
				if (f.charAt(0) == "." || (exludeReg != null && exludeReg.match(absPath + "/" + f))) continue;
				if (sys.FileSystem.isDirectory(absPath + "/" + f)) {
					rec(absPath, f);
					continue;
				}

				if (includeReg == null || includeReg.match(absPath + "/" + f)) {
					var content = sys.io.File.getContent(absPath + "/" + f);
					var results = searchReg.split(content);
					if (results.length > 1) {
						var r = { file: f, path: absPath + "/" + f, results: [] };
						var curLen = 0;
						for (idx in 0...(results.length - 1)) {
							var res = results[idx];
							curLen += res.length;
							var contextLength = 15;
							var start = curLen - contextLength + idx * text.length;
							var end = start + text.length + (contextLength * 2);
							r.results.push({ text: content.substring(start, end), goto: () -> {
								var opened = false;

								function getRefInPrefab(rootPrefab: hrt.prefab.Prefab) {
									var hits = [];
									function rec(obj : hrt.prefab.Prefab) {
										for (field in Reflect.fields(obj)) {
											if (Reflect.field(obj, field) == text)
												hits.push(obj);
										}
										for (c in obj.children)
											rec(c);
									}

									rec(rootPrefab);
									return hits[idx];
								}

								var ext = f.substr(f.lastIndexOf('.') + 1);
								switch (ext) {
									case "prefab":
										openFile(absPath + "/" + f, null, (view) -> {
											opened = true;
											var v = Std.downcast(view, hide.view.Prefab);
											v.delaySceneEditor(() -> {
												var p = getRefInPrefab(@:privateAccess v.data);
												if (p != null)
													v.sceneEditor.selectElementsIndirect([p]);
											});
										});

									case "fx":
										openFile(absPath + "/" + f, null, (view) -> {
											opened = true;
											var v = Std.downcast(view, hide.view.FXEditor);
											v.delaySceneEditor(() -> {
												var p = getRefInPrefab(@:privateAccess cast v.data);
												if (p != null)
													@:privateAccess v.sceneEditor.selectElementsIndirect([p]);
											});
										});

									case "cdb":
										var hits : Array<{sheet: cdb.Sheet, path: hrt.tools.CdbUtils.Path}> = [];
										for( rootSheet in database.sheets ) {
											// Don't search through datafiles since we already searched them before with prefabs
											if (rootSheet.props.dataFiles != null && rootSheet.lines == null)
												continue;

											function rec(sheet : cdb.Sheet, objs : Array<Dynamic>, path : hrt.tools.CdbUtils.Path, depth : Int) {
												for (idx => obj in objs) {
													for (c in sheet.columns) {
														if (Reflect.field(obj, c.name) == text) {
															var newPath = new hrt.tools.CdbUtils.Path();
															for (p in path)
																newPath.push(p);
															newPath.push(hrt.tools.CdbUtils.PathPart.Prop(c.name));
															hits.push({ sheet: rootSheet, path: newPath });
														}

														var sub = sheet.getSub(c);
														var v : Dynamic = Reflect.field(obj, c.name);
														var subObjs: Array<Dynamic> = v == null ? null : c.type.match(cdb.Data.ColumnType.TProperties | cdb.Data.ColumnType.TPolymorph) ? [v] : v;
														if (sub != null && subObjs != null) {
															var newPath = new hrt.tools.CdbUtils.Path();
															for (p in path)
																newPath.push(p);
															newPath.push(hrt.tools.CdbUtils.PathPart.Line(idx, c.name));
															rec(sub, subObjs, newPath, depth+1);
														}
													}
												}
											}

											var path = new hrt.tools.CdbUtils.Path();
											rec(rootSheet, rootSheet.lines, path, 0);
										}


										if (hits[idx] != null)
											hide.comp.cdb.Editor.openReference2(hits[idx].sheet, hits[idx].path);

									default:
										hide.tools.IdeData.showFileInExplorer(absPath + "/" + f);
								}
							}});
						}
						refs.push(r);
					}
				}
			}
		}

		var path = projectDir.substr(0, projectDir.lastIndexOf("/"));
		var file = projectDir.substring(projectDir.lastIndexOf("/") + 1);
		rec(path, file);

		return refs;
	}

	public function refreshFont() {
		var font = currentConfig.get("hide.useAlternateFont") ? "Verdana" : "Inter";
		var size = currentConfig.get("hide.useAlternateFont") ? "9pt" : "9.5pt";
		js.Browser.document.documentElement.style.setProperty("--default-font", font);
		js.Browser.document.documentElement.style.setProperty("--default-font-size", size);

	}

	/**
		Iterate throught all the strings in the project that could contain a path, replacing
		the value by what `callb` returns. The callb must call `changed()` if it changed the path.
		When `mustContain` is set, the prefab and props files whose text contains none of these strings are skipped.
	**/
	public var customFilepathRefFilters : Array<(ctx : FilterPathContext) -> Void> = [];
	public function filterPaths(callb: (ctx : FilterPathContext) -> Void, ?mustContain : Array<String>) {
		var context = new FilterPathContext(callb);

		var adaptedFilter = function(name: String) {
			return context.filter(name, context.currentObject);
		}

		function filterContent(content:Dynamic) {
			var visited = new Map<{}, Bool>();
			function browseRec(obj:Dynamic, parent: Dynamic) : Dynamic {
				switch( Type.typeof(obj) ) {
				case TObject:
					if( visited.exists(cast obj)) return null;
					visited.set(cast obj, true);
					for( f in Reflect.fields(obj) ) {
						var v : Dynamic = Reflect.field(obj, f);
						v = browseRec(v, obj);
						if( v != null ) Reflect.setField(obj, f, v);
					}
				case TClass(Array):
					if( visited.exists(cast obj)) return null;
					visited.set(cast obj, true);
					var arr : Array<Dynamic> = obj;
					for( i in 0...arr.length ) {
						var v : Dynamic = arr[i];
						v = browseRec(v, arr);
						if( v != null ) arr[i] = v;
					}
				case TClass(String):
					return context.filter(obj, parent);
				default:
				}
				return null;
			}
			for( f in Reflect.fields(content) ) {
				if (f == "children")
					continue;
				var v = browseRec(Reflect.field(content,f), content);
				if( v != null ) Reflect.setField(content,f,v);
			}
		}

		{
			var currentPath : String = null;
			var currentPrefab: hrt.prefab.Prefab = null;
			context.getRef = () -> {
				var p = currentPath; // needed capture
				var cp = currentPrefab; // needed capture
				return {str: '$p:${cp.getAbsPath()}', goto: () -> openFile(getPath(p), null, (view) -> {
					var pref = Std.downcast(view, hide.view.Prefab);
					if (pref != null) {
						pref.delaySceneEditor(() -> {
							pref.sceneEditor.selectElementsIndirect([cp]);
						});
					}
					else {
						var fx = Std.downcast(view, hide.view.FXEditor);
						fx.delaySceneEditor(() -> {
							@:privateAccess fx.sceneEditor.selectElementsIndirect([cp]);
						});
					}
				})};
			};

			filterPrefabs(function(p:hrt.prefab.Prefab, path: String) {
				context.changed = false;
				currentPath = path;
				currentPrefab = p;
				context.currentObject = p;
				p.source = context.filter(p.source, p);
				var h = p.getHideProps();
				if( h.onResourceRenamed != null )
					h.onResourceRenamed(adaptedFilter);
				else {
					filterContent(p);
				}
				return context.changed;
			}, mustContain);
		}

		{
			var currentPath : String = null;
			context.getRef = () -> {
				var p = currentPath;
				return {str: p, goto : hide.tools.IdeData.showFileInExplorer.bind(getPath(p))};
			}

			filterProps(function(content:Dynamic, path: String) {
				context.changed = false;
				currentPath = path;
				filterContent(content);
				return context.changed;
			}, mustContain);
		}


		context.changed = false;
		var tmpSheets = [];

		var currentSheet : cdb.Sheet = null;
		var currentColumn : String = null;
		var currentObject : Dynamic = null;
		context.getRef = () -> {
			var cs = currentSheet;
			var cc = currentColumn;
			var sheets = cdb.Sheet.getSheetPath(cs, cc);

			var path = hide.comp.cdb.Editor.splitPath({s: sheets, o: currentObject});
			return {str: sheets[0].s.name+"."+path.pathNames.join("."), goto: hide.comp.cdb.Editor.openReference2.bind(sheets[0].s, path.pathParts)};
		};

		for( sheet in database.sheets ) {
			if( sheet.props.dataFiles != null && sheet.lines == null ) {
				// we already updated prefabs, no need to load data files
				tmpSheets.push(sheet);
				@:privateAccess sheet.sheet.lines = [];
			}
			for( c in sheet.columns ) {
				switch( c.type ) {
				case TFile:
					for( obj in sheet.getObjects() ) {
						currentSheet = sheet;
						currentColumn = c.name;
						currentObject = obj;
						var path = Reflect.field(obj.path[obj.path.length - 1], c.name);
						var v : Dynamic = context.filter(path, obj.path[obj.path.length - 1]);
						if( v != null ) Reflect.setField(obj.path[obj.path.length - 1], c.name, v);
					}
				case TTilePos:
					for( obj in sheet.getObjects() ) {
						currentSheet = sheet;
						currentColumn = c.name;
						currentObject = obj;

						var tilePos : cdb.Types.TilePos = Reflect.field(obj.path[obj.path.length - 1], c.name);
						if (tilePos != null) {
							var v : Dynamic = context.filter(tilePos.file, tilePos);
							if (v != null) Reflect.setField(tilePos, 'file', v);
						}
					}
				default:
				}
			}
		}
		if( context.changed ) {
			saveDatabase();
			hide.comp.cdb.Editor.refreshAll(true);
		}
		for( sheet in tmpSheets )
			@:privateAccess sheet.sheet.lines = null;

		for (customFilter in customFilepathRefFilters) {
			customFilter(context);
		}
	}

	public function filterPrefabs( callb : (hrt.prefab.Prefab, path: String) -> Bool, ?mustContain : Array<String> ) {
		var exts = Lambda.array({iterator : @:privateAccess hrt.prefab.Prefab.extensionRegistry.keys });
		exts.push("prefab");
		var todo = [];
		browseFiles(function(path) {
			var ext = path.split(".").pop();
			if( exts.indexOf(ext) < 0 ) return;
			var content = sys.io.File.getContent(getPath(path));
			if( !containsAny(content, mustContain) ) return;
			var prefab = parsePrefab(path, content);
			var changed = false;
			function filterRec(p) {
				if( callb(p, path) ) changed = true;
				for( ps in p.children )
					filterRec(ps);
			}
			filterRec(prefab);
			if( !changed ) return;
			@:privateAccess todo.push(function() sys.io.File.saveContent(getPath(path), toJSON(prefab.serialize())));
		});
		for( t in todo )
			t();
	}

	public function filterProps( callb : (data: Dynamic, path: String) -> Bool, ?mustContain : Array<String> ) {
		var exts = ["props", "json", "prefab"];
		var todo = [];
		browseFiles(function(path) {
			var ext = path.split(".").pop();
			if( exts.indexOf(ext) < 0 ) return;
			var text = sys.io.File.getContent(getPath(path));
			if( !containsAny(text, mustContain) ) return;
			try {
				var content = parseJSON(text);
				var changed = callb(content, path);
				if( !changed ) return;
				todo.push(function() sys.io.File.saveContent(getPath(path), toJSON(content)));
			} catch (e) {};
		});
		for( t in todo )
			t();
	}

	function containsAny( text : String, strings : Array<String> ) {
		if( strings == null )
			return true;
		for( s in strings ) {
			if( text.indexOf(s) >= 0 )
				return true;
		}
		return false;
	}

	function browseFiles( callb : String -> Void ) {
		function browseRec(path) {
			if( path == ".tmp" ) return;
			if( path == ".backed" ) return;

			var entries = node.Fs.readdirSync(resourceDir + "/" + path, { withFileTypes : true });
			for( entry in entries ) {
				var p = path == "" ? entry.name : path + "/" + entry.name;
				var isDir : Bool = entry.isSymbolicLink() ? js.node.Fs.statSync(resourceDir + "/" + p).isDirectory() : entry.isDirectory();
				if( isDir ) {
					browseRec(p);
					continue;
				}
				callb(p);
			}
		}
		browseRec("");
	}

	public function setWindowTitle( ?text : String ) {
		if( text != null ) {
			window.title = text;
			titleBar?.setTitle(text, true);
			return;
		}
		var title = currentConfig.get("hide.windowTitle");
		window.title = title != null ? title : ((isCDB ? "CastleDB" : "HIDE") + " - " + projectDir);
		titleBar?.setTitle(isProjectValid() ? getProjectName(projectDir) : "No project", false);
	}

	public function getProjectName( dir : String ) : String {
		var props = dir + "/res/props.json";
		if( sys.FileSystem.exists(props) ) {
			var name : String = Reflect.field(parseJSON(sys.io.File.getContent(props)), "project.name");
			if( name != null )
				return name;
		}
		return new haxe.io.Path(dir).file;
	}

	public function switchProject( dir : String ) {
		for( v in views )
			if( !v.onBeforeClose() )
				return;
		setProject(dir);
		reload();
	}

	public function runCommand(cmd, ?callb:String->Void) {
		var c = cmd.split("%PROJECTDIR%").join(projectDir);
		var slash = isWindows ? "\\" : "/";
		c = c.split("/").join(slash);
		js.node.ChildProcess.exec(c, function(e:js.node.ChildProcess.ChildProcessExecError,_,_) callb(e == null ? null : e.message));
	}

	public function chooseProject() {
		chooseDirectory(function(dir) {
			if( dir == null ) return;
			if( StringTools.endsWith(dir,"/res") || StringTools.endsWith(dir,"\\res") )
				dir = dir.substr(0,-4);
			setProject(dir);
			reload();
		}, true);
	}

	public function addCustomMenu(item: electron.MenuItem) {
		customMenus.push(item);
	}

	public function initMenu() {

		var menuHTML = "<content>"+new Element("#mainmenu").html() + currentConfig.get("menu.extra")+"</content>";
		var menu = new Element(menuHTML);

		// project
		var recents = recentProjects;
		if( recents.length > 0 )
			menu.find(".project .recents").html("");
		for( v in recents.copy() ) {
			if( !sys.FileSystem.exists(v) ) {
				recents.remove(v);
				globalState.set("recentProjects", recents);
				continue;
			}
			new Element("<menu>").attr("label",v).appendTo(menu.find(".project .recents")).click((_) -> switchProject(v));
		}
		menu.find(".project .open").click((_) -> chooseProject());
		menu.find(".project .clear").click(function(_) {
			globalState.set("recentProjects", []);
			initMenu();
		});
		menu.find(".project .exit").click(function(_) {
			electron.App.quit();
		});
		menu.find(".project .clear-local").click(function(_) {
				electron.App.clearCache();
			try sys.FileSystem.deleteFile(userDataPath + "/preferences.json") catch( e : Dynamic ) {};
			try sys.FileSystem.deleteFile(userDataPath + "/editorState.json") catch( e : Dynamic ) {};
			js.Browser.location.reload();
		});
		menu.find(".build-files").click(function(_) {
			hrt.impl.BuildTools.buildAllFiles(resourceDir + "/", function(percent, currentFile) {
				setWindowTitle('($percent%) $currentFile');
			}, function(msg) {
				error(msg);
			}, function(count, errCount) {
				setWindowTitle();
			});
		});

		for( r in renderers ) {
			var name = r.displayName != null ? r.displayName : r.name;
			new Element("<menu type='checkbox'>").attr("label", name).prop("checked",r == h3d.mat.MaterialSetup.current).appendTo(menu.find(".project .renderers")).click(function(_) {
				if( r != h3d.mat.MaterialSetup.current ) {
					projectState.set("renderer", name);
					reload();
				}
			});
		}

		// view
		menu.get(0).querySelector(".view .debug").addEventListener("click", (_) -> window.toggleDevTools());
		var comps = menu.find("[component]");
		for( c in comps.elements() ) {
			var cname = c.attr("component");
			var cl = Type.resolveClass(cname);
			if( cl == null ) error("Missing component class "+cname);
			var state = c.attr("state");
			if( state != null ) try haxe.Json.parse(state) catch( e : Dynamic ) error("Invalid state "+state+" ("+e+")");

			var position : hide.ui.View.DisplayPosition = c.attr("position");
			c.click(function(_) {
				open(cname, state == null ? null : haxe.Json.parse(state), position);
			});
		}

		// database
		var db = menu.find(".database");
		db.find(".dbView").click(function(_) {
			open("hide.view.cdb.CdbTable",{});
		});
		db.find(".dbCompress").prop("checked",database.compress).click(function(_) {
			database.compress = !database.compress;
			saveDatabase();
		});
		db.find(".dbExport").click(function(_) {
			hide.comp.cdb.DataFiles.load();
			var lang = new cdb.Lang(@:privateAccess database.data);
			var xml = lang.buildXML();
			xml = String.fromCharCode(0xFEFF) + xml; // prefix with BOM
			chooseFileSave("export.xml", function(f) {
				if( f != null ) sys.io.File.saveContent(getPath(f), xml);
			});
		});
		db.find(".dbImport").click(function(_) {
			chooseFile(["xml"], function(file) {
				hide.comp.cdb.DataFiles.load();
				var lang = new cdb.Lang(@:privateAccess database.data);
				var xml = sys.io.File.getContent(getPath(file));
				lang.apply(xml);
				saveDatabase(true);

				for( file in @:privateAccess hide.comp.cdb.DataFiles.watching.keys() ) {
					if( sys.FileSystem.isDirectory(getPath(file)) )
						continue;
					var p = loadPrefab(file);
					lang.applyPrefab(p);
					savePrefab(file, p);
				}

				hide.comp.cdb.Editor.refreshAll();
				message("Import completed");
			});
		});

		var proofing = projectState.get("dbProofread") == true;
		db.find(".dbProofread").prop("checked", proofing).click(function(_) {
			projectState.set("dbProofread", !proofing);
			for( v in getViews(hide.view.cdb.CdbTable) )
				v.applyProofing();
			initMenu();
		});

		function setDiff(f) {
			databaseDiff = f;
			projectUserConfig.set("cdb.databaseDiff", f);
			loadDatabase();
			hide.comp.cdb.Editor.refreshAll();
			initMenu();
			for( v in getViews(hide.view.cdb.CdbTable) )
				v.rebuild();
		}
		db.find(".dbCreateDiff").click(function(_) {
			chooseFileSave("cdb.diff", function(name) {
				if( name == null ) return;
				if( name.indexOf(".") < 0 ) name += ".diff";
				sys.io.File.saveContent(getPath(name),"{}");
				setDiff(name);
			});
		});
		db.find(".dbLoadDiff").click(function(_) {
			chooseFile(["diff"], function(f) {
				if( f == null ) return;
				setDiff(f);
			});
		});
		db.find(".dbCloseDiff").click(function(_) {
			setDiff(null);
		}).attr("disabled", databaseDiff == null ? "disabled" : null);
		db.find(".dbCustom").click(function(_) {
			open("hide.view.cdb.CdbCustomTypes",{});
		});
		db.find(".dbFormulasEnable").prop("checked",currentConfig.get("hide.enableDBFormulas")).click(function(_) {
			userConfig.set("hide.enableDBFormulas", !currentConfig.get("hide.enableDBFormulas"));
			hide.comp.cdb.Editor.refreshAll();
		});
		db.find(".dbFormulas").click(function(_) {
			open("hide.comp.cdb.FormulasView",{ path : currentConfig.get("cdb.formulasFile") });
		});

		// Categories
		{
			function setCategories( cats : Array<String> ) {
				projectState.set("dbCategories", cats);
				for( v in getViews(hide.view.cdb.CdbTable) )
					v.applyCategories(cats);
				initMenu();
			}
			var visibleCats : Array<String> = projectState.get("dbCategories");
			var allCats = hide.comp.cdb.Editor.getCategories(database);
			var showAll = db.find(".dbCatShowAll");
			for(cat in allCats) {
				var isShown = visibleCats == null || visibleCats.indexOf(cat) >= 0;
				new Element("<menu type='checkbox'>").attr("label",cat).prop("checked", isShown).insertBefore(showAll).click(function(_){
					var cats = visibleCats ?? allCats.copy(); // Init with all cats
					if(isShown)
						cats.remove(cat);
					else
						cats.push(cat);
					setCategories(cats);
				});
			}
			new Element("<separator>").insertBefore(showAll);

			db.find(".dbCatShowAll").click(function(_) {
				setCategories(null);
			});
			db.find(".dbCatHideAll").click(function(_) {
				setCategories([]);
			});
		}

		menu.get(0).querySelector(".layout .reset").addEventListener("click", (_) -> resetLayout());

		menu.find(".capture-transparentBG").click(function(_) {
			var currentView = zones.get(Center).getSelectedView();

			if (currentView == null) {
				quickError("No active main view");
				return;
			}

			var scene : hide.comp.Scene = null;
			var modelView = Std.downcast(currentView, hide.view.Model);
			if (modelView != null)
				scene = @:privateAccess modelView.scene;
			var prefabView = Std.downcast(currentView, hide.view.Prefab);
			if (prefabView != null)
				scene = @:privateAccess prefabView.scene;
			var fxView = Std.downcast(currentView, hide.view.FXEditor);
			if (fxView != null)
				scene = @:privateAccess fxView.scene;

			if (scene == null) {
				quickError("Active view isn't capturable");
				return;
			}

			chooseFileSave("capture.png", (path) -> {
				var renderer = Std.downcast(scene.s3d.renderer, h3d.scene.pbr.Renderer);
				if(renderer == null) {
					quickError("Renderer not available for screen capture");
					return;
				}

				var textureRes = currentConfig.get("hide.screenCaptureResolution");
				var renderTexture = new h3d.mat.Texture(Std.int(textureRes * scene.s3d.camera.screenRatio), textureRes, [Target], RGBA);
				renderTexture.depthBuffer = new h3d.mat.Texture(renderTexture.width, renderTexture.height, Depth24Stencil8);
				renderTexture.clear(0, 0);
				var prevBackgroundColor = scene.engine.backgroundColor;
				var prevSkyMode = renderer.skyMode;
				var props : h3d.scene.pbr.Renderer.RenderProps = renderer.props;
				var prevForceDirectDiscard = props.forceDirectDiscard;

				// setOutputTarget() restores the size of the default depth, not the scene's (dx12 : shared driver)
				var prevWidth = scene.engine.width, prevHeight = scene.engine.height;
				scene.engine.backgroundColor &= 0x00FFFFFF;
				scene.s3d.setOutputTarget(scene.engine, renderTexture);
				renderer.skyMode = Hide;
				props.forceDirectDiscard = true;

				scene.s3d.render(scene.engine);
				scene.s3d.setOutputTarget();
				@:privateAccess scene.engine.width = prevWidth;
				@:privateAccess scene.engine.height = prevHeight;

				scene.engine.backgroundColor = prevBackgroundColor;
				renderer.skyMode = prevSkyMode;
				props.forceDirectDiscard = prevForceDirectDiscard;

				var pixels = renderTexture.capturePixels();
				var absPath = getPath(path);
				sys.io.File.saveBytes(absPath, pixels.toPNG());
				quickMessage('Screen capture saved at ${path}');
			});
		});

		menu.find(".screen-capture").click(function(_) {
			var currentView : hide.ui.View<Dynamic> = null;
			for (v in views) {
				if (v.isActive())
					currentView = v;
			}

			var scene : hide.comp.Scene = null;
			var modelView = Std.downcast(currentView, hide.view.Model);
			if (modelView != null)
				scene = @:privateAccess modelView.scene;
			var prefabView = Std.downcast(currentView, hide.view.Prefab);
			if (prefabView != null)
				scene = @:privateAccess prefabView.scene;
			var fxView = Std.downcast(currentView, hide.view.FXEditor);
			if (fxView != null)
				scene = @:privateAccess fxView.scene;

			if (scene == null) {
				quickError("Active view isn't capturable");
				return;
			}

			chooseFileSave("capture.png", (path) -> {
				var textureRes = currentConfig.get("hide.screenCaptureResolution");


				var renderTexture = new h3d.mat.Texture(Std.int(textureRes * scene.s3d.camera.screenRatio), textureRes, [Target]);
				renderTexture.depthBuffer = new h3d.mat.Texture(renderTexture.width, renderTexture.height, Depth24Stencil8);
				var prevWidth = scene.engine.width, prevHeight = scene.engine.height;
				scene.s3d.setOutputTarget(scene.engine, renderTexture);
				scene.s3d.render(scene.engine);
				scene.s3d.setOutputTarget();
				@:privateAccess scene.engine.width = prevWidth;
				@:privateAccess scene.engine.height = prevHeight;

				var pixels = renderTexture.capturePixels();
				var absPath = getPath(path);
				sys.io.File.saveBytes(absPath, pixels.toPNG());
				quickMessage('Screen capture saved at ${path}');
			});
		});

		// analysis
		var analysis = menu.find(".analysis");
		analysis.find(".memprof").click(function(_) {
			#if (hashlink >= "1.15.0")
			open("hide.view.MemProfiler",{});
			#else
			quickMessage("Memory Profiler not available. Please update hashlink to version 1.15.0 or later.");
			#end
		});
		analysis.find(".remoteconsole").click(function(_) {
			open("hide.view.RemoteConsoleView",{});
		});
		analysis.find(".devtools").click(function(_) {
			open("hide.view.DevTools",{});
		});
		analysis.find(".gpudump").click(function(_) {
			var path = hide.tools.MemDump.gpudump();
			quickMessage('Gpu mem dumped at ${path}.');
		});

		var reports = menu.find(".reports");
		reports.find(".shaderreport").click(function(_) {
			open("hide.view.ReportView", { kind : "shaders" });
		});
		reports.find(".modelreport").click(function(_) {
			open("hide.view.ReportView", { kind : "models" });
		});

		var settings = menu.find(".settings");
		settings.find('.user-settings').click(function(_) {
			open("hide.view.settings.UserSettings", {});
		});
		settings.find('.project-settings').click(function(_) {
			open("hide.view.settings.ProjectSettings", {});
		});

		var finalMenu = new hide.ui.Menu(menu).root;
		for (custom in customMenus) {
			finalMenu.append(custom);
		}

		window.menu = finalMenu;
		titleBar?.setMenu(finalMenu);
	}

	public function showFileInResources(path: String) {
		var filebrowsers = getViews(hide.view.FileBrowser);

		function reveal(filebrowser: hide.view.FileBrowser) {
			if (@:privateAccess filebrowser.fancyTree == null)
				filebrowser.onDisplay();
			filebrowser.reveal(path);
		}

		function find(visibleOnly: Bool, match: hide.view.FileBrowser.Layout -> Bool) {
			for (filebrowser in filebrowsers)
				if ((!visibleOnly || filebrowser.isActive()) && match(filebrowser.state.savedLayout))
					return filebrowser;
			return null;
		}

		// reveal the file in the first Tree mode filebrowser
		var tree = find(true, (l) -> l == hide.view.FileBrowser.Layout.SingleTree);
		if (tree != null) {
			reveal(tree);
			var gallery = find(false, (l) -> l == hide.view.FileBrowser.Layout.SingleMiniature);
			if (gallery != null)
				reveal(gallery);
			return;
		}

		// reveal the file in any other visible file browser
		var split = find(true, (l) -> l != hide.view.FileBrowser.Layout.SingleTree && l != hide.view.FileBrowser.Layout.SingleMiniature);
		if (split != null) {
			reveal(split);
			return;
		}

		// reveal the file in any other file browser
		if (filebrowsers.length > 0) {
			reveal(filebrowsers[0]);
			filebrowsers[0].activate();
			return;
		}

		// Create a new filebrowser
		open("hide.view.FileBrowser", {savedLayout: hide.view.FileBrowser.Layout.SingleTree}, null, (v) -> reveal(cast v), Left);
	}

	public function openFile( file : String, ?onCreate, ?onOpen) {
		var ext = Extension.getExtension(file);
		if( ext == null ) return;
		hide.tools.CrashReport.log("open " + file);
		// look if already open
		var path = makeRelative(file);
		for( v in views )
			if( Type.getClassName(Type.getClass(v)) == ext.component && v.state.path == path ) {
				v.activate();
				if (onOpen != null ) onOpen(v);
				return;
			}
		open(ext.component, { path : path }, onCreate, onOpen);
	}

	public function openArg( arg : String ) : Bool {
		if( StringTools.startsWith(arg, FILE_LINK) )
			return openLink(arg);
		if( StringTools.startsWith(arg, "cdb://") )
			return hide.view.RemoteConsoleView.onOpenUri(arg);
		if( sys.FileSystem.exists(arg) )
			openFile(arg);
		return false;
	}

	public function getFileLink( path : String ) {
		var parts = [for( p in makeRelative(path).split("/") ) StringTools.urlEncode(p)];
		return FILE_LINK + StringTools.urlEncode(getProjectName(projectDir)) + "/" + parts.join("/");
	}

	function openLink( uri : String ) : Bool {
		var target = getLinkTarget(uri);
		if( target == null )
			return hide.view.RemoteConsoleView.onOpenUri(uri);
		if( target.dir == projectDir ) {
			openFile(target.file);
			return false;
		}
		window.focus();
		for( v in views )
			if( !v.onBeforeClose() )
				return false;
		js.Browser.window.sessionStorage.setItem(PENDING_LINK, uri);
		setProject(target.dir);
		reload();
		return false;
	}

	function getLinkTarget( uri : String ) : { dir : String, file : String } {
		var path = StringTools.urlDecode(uri.substr(FILE_LINK.length).split("#")[0].split("?")[0]);
		while( StringTools.endsWith(path, "/") )
			path = path.substr(0, path.length - 1);
		var slash = path.indexOf("/");
		if( slash <= 0 )
			return null;
		var dir = findProject(path.substr(0, slash));
		if( dir == null )
			return null;
		var file = dir + "/res/" + path.substr(slash + 1);
		if( !isLinkFile(file) )
			return null;
		return { dir : dir, file : file };
	}

	function isLinkFile( file : String ) {
		return sys.FileSystem.exists(file) && !sys.FileSystem.isDirectory(file);
	}

	function findProject( name : String ) : String {
		for( dir in [projectDir].concat(recentProjects) ) {
			dir = dir.split("\\").join("/");
			if( dir != "" && sys.FileSystem.isDirectory(dir) && getProjectName(dir).toLowerCase() == name.toLowerCase() )
				return dir;
		}
		return null;
	}

	function getLaunchLinkProject() : String {
		for( arg in electron.App.argv ) {
			if( !StringTools.startsWith(arg, FILE_LINK) )
				continue;
			var target = getLinkTarget(arg);
			if( target != null )
				return target.dir;
		}
		return null;
	}

	public function open( component : String, state : Dynamic, ?onCreate : hide.ui.View<Dynamic> -> Void, ?onOpen : hide.ui.View<Dynamic> -> Void, ?positionOverride: hide.ui.View.DisplayPosition ) {
		if (zones == null)
			return;
		if( state == null ) state = {};

		var viewConfig = hide.ui.View.viewClasses.get(component);
		if( viewConfig == null )
			throw "Unknown component " + component;

		state.componentName = component;
		for( v in views ) {
			if( v.viewClass == component && haxe.Json.stringify(v.state) == haxe.Json.stringify(state) ) {
				v.activate();
				if( onCreate != null ) onCreate(v);
				if ( onOpen != null ) onOpen(v);
				return;
			}
		}

		var view = addView(state, positionOverride ?? viewConfig.options.position);
		initView(view);
		view.activate();
		if( onCreate != null ) onCreate(view);
		if ( onOpen != null ) onOpen(view);
	}

	public function reopenLastClosedTab() {
		var state = lastClosedTabStates.pop();
		if( state != null && state.componentName != null ) {
			open(state.componentName, state);
		}
	}

	var deduplicateMessages : Map<String, {element: Element, timer: haxe.Timer}> = [];

	public function globalMessage(message: String, kind: MessageKind, timeoutSeconds : Float = 5.0) {
		var str = StringTools.htmlEscape(Std.string(message));
		str = StringTools.replace(str, "\n", "<br/>");

		var element = switch(kind) {
			case Info:
				new Element('
				<div class="message">
					<div class="icon ico ico-info-circle"></div>
					<div class="text">${str}</div>
				</div>');
			case Error:
				new Element('
				<div class="message error">
					<div class="icon ico ico-warning"></div>
					<div class="text">${str}</div>
				</div>');
		}

		final mergeMessageDelayMs = 200;

		function timeMessage(element: Element) {
			var timer = haxe.Timer.delay(() -> {
				deduplicateMessages.remove(str);
				haxe.Timer.delay(() -> {
					element.get(0).ontransitionend = function(_){
						element.remove();
					};
					element.removeClass("show");
				}, Std.int(timeoutSeconds * 1000.0 - mergeMessageDelayMs));
			}, mergeMessageDelayMs);
			deduplicateMessages.set(str, {element: element, timer: timer});
		}

		var prev = deduplicateMessages.get(str);
		// if there is already a message with the same message as ours, restart it
		if (prev != null) {
			prev.timer.stop();
			deduplicateMessages.remove(str);
			timeMessage(prev.element);
			return;
		}

		var body = new Element('body');
		var messages = body.find("#message-container");
		if (messages.length == 0) {
			messages = new Element('<div id="message-container"></div>');
			body.append(messages);
		}

		messages.append(element);

		haxe.Timer.delay(() -> {
			element.addClass("show");
		}, 10);

		timeMessage(element);
	}

	public function quickMessage( text : String, timeoutSeconds : Float = 5.0 ) {
		js.Browser.console.log(text);

		globalMessage(text, Info, timeoutSeconds);
	}

	public function message( text : String ) {
		js.Browser.window.alert(text);
	}

	public function confirm( text : String ) {
		return js.Browser.window.confirm(text);
	}

	public function ask( text : String, ?defaultValue = "" ) {
		return electron.Dialog.prompt(text, defaultValue);
	}

	var delayedSvnStatusCallbacks : Array<(files : Array<String>) -> Void> = null;

	function onSvnStatusFinished(callbacks: Array<(files : Array<String>) -> Void>, error: Dynamic, stdOut: String, stderr: String) {
		var modifiedFiles : Array<String> = [];
		var outputs : Array<String> = stdOut.split("\r\n");
		for (o in outputs) {
			if (o.length == 0)
				continue;

			o = StringTools.replace(o, '\\', "/");
			var file = getPath(o.substr(o.indexOf("res/") + 4));
			modifiedFiles.push(file);
		}
		for (callback in callbacks) {
			callback(modifiedFiles);
		}

		if (delayedSvnStatusCallbacks != null && delayedSvnStatusCallbacks.length > 0) {
			var oldCallbacks = delayedSvnStatusCallbacks;
			delayedSvnStatusCallbacks = [];
			execSvnCommand(onSvnStatusFinished.bind(oldCallbacks));
		} else {
			delayedSvnStatusCallbacks = null;
		}
	}

	function execSvnCommand(callback: (error: Dynamic, stdOut: String, stderr: String) -> Void) {
		js.node.ChildProcess.exec('svn status', { cwd: projectDir }, callback);
	}

	public function getSVNModifiedFiles(callback: (files : Array<String>) -> Void) : Void{
		if (!isSVNAvailable())
			throw "SVN not available";

		if (delayedSvnStatusCallbacks == null) {
			delayedSvnStatusCallbacks = [];
			execSvnCommand(onSvnStatusFinished.bind([callback]));
		} else {
			hide.tools.Extensions.ArrayExtensions.pushUnique(delayedSvnStatusCallbacks, callback);
		}
	}

	public function isSVNAvailable() {
		return js.node.ChildProcess.spawnSync("svn",["--version"]).status == 0 &&
		js.node.ChildProcess.spawnSync("where.exe", ["TortoiseProc.exe"]).status == 0 &&
		js.node.ChildProcess.spawnSync("svn", ["info", getPath(projectDir)]).status == 0;
	}

	public static dynamic function onIdeError(e: Dynamic) {}

	public static var inst : Ide;

	static function main() {
		h3d.impl.RenderContext.STRICT = false; // prevent errors with bad renderer
		new Ide();
	}


	public static function getGitCommitHashAndDate():String {

		// Check if there is changes in git. If thats the case, we are certainly on a dev machine
		var out = "";
		try {
			out = js.node.ChildProcess.execSync('git status --porcelain=v1');
		} catch (_) {
			return "";
		}

		if (out.length > 0) {
			return "dev";
		}

		try {
			out = js.node.ChildProcess.execSync('git log --pretty=format:"%h(%cs)" -n 1');
		} catch (_) {
			return "";
		}

		return out;
	}

	var gpuCrash : hide.comp.Modal.Modal2;

	/** the GPU process was lost (TDR, driver crash) : the display recovers, but it should be reported **/
	function showGpuCrash( details : Dynamic ) {
		if( gpuCrash != null ) return;
		gpuCrash = new hide.comp.Modal.Modal2(new Element("body"), "The GPU crashed", null, false);
		gpuCrash.element.addClass("gpu-crash");
		var panel = new Element('<div>
			<p>The GPU process of Chromium was lost (${details.reason}, exit code ${details.exitCode}). The display has recovered, but this crash should be reported.</p>
			<p>Create a report and send it to the tools programmers, with what you were doing.</p>
			<p class="path"></p>
			<div class="buttons">
				<fancy-button class="create"><span class="label">Create report</span></fancy-button>
				<fancy-separator></fancy-separator>
				<fancy-button class="close"><span class="label">Close</span></fancy-button>
			</div>
		</div>').appendTo(gpuCrash.content);
		panel.find(".create").click(function(_) {
			electron.App.createCrashReport(hide.tools.CrashReport.getInfo()).then(
				(file) -> panel.find(".path").text("Report created : " + file),
				(e) -> panel.find(".path").text("Report failed : " + e)
			);
		});
		panel.find(".close").click(function(_) {
			gpuCrash.close();
			gpuCrash = null;
		});
	}




}


class CustomLoader extends hxd.res.Loader {

	var pathKeys = new Map<String,{}>();

	function getKey( path : String ) {
		var k = pathKeys.get(path);
		if( k == null ) {
			k = {};
			pathKeys.set(path, k);
		}
		return k;
	}

	override function loadCache<T:hxd.res.Resource>( path : String, c : Class<T> ) : T {
		var engine = h3d.Engine.getCurrent();
		var i = Std.downcast(@:privateAccess engine.resCache.get(getKey(path)), c);
		if( i == null ) {
			i = Type.createInstance(c, [fs.get(path)]);
			// i = new hxd.res.Image(fs.get(path));
			// streamed images are registered in a static list never purged : thumbnails load at full resolution
			var img = hide.Ide.inst.thumbnailMode ? Std.downcast((i : hxd.res.Resource), hxd.res.Image) : null;
			if( img != null )
				img.disableStreaming = true;
			@:privateAccess engine.resCache.set(getKey(path), i);
		}
		return i;
	}

	override function cleanCache() {
		var engine = h3d.Engine.getCurrent();
		for (k in pathKeys) {
			var res = Std.downcast(@:privateAccess engine.resCache.get(k), hxd.res.Resource);
			if (res == null)
				continue;
			@:privateAccess engine.resCache.remove(k);
			res.entry.unwatch(engine.id);
			var img = Std.downcast(res, hxd.res.Image);
			if (img != null)
				@:privateAccess img.tex?.dispose();
		}
		super.cleanCache();
	}

}

@:allow(hide.Ide)
class FilterPathContext {
	public var valueCurrent: String;
	public var currentObject: Dynamic;
	var valueChanged: String;

	public var filterFn: (FilterPathContext) -> Void;

	var changed = false;
	public function new(filterFn: (FilterPathContext) -> Void) {
		this.filterFn = filterFn;
	};

	public function change(newValue) : Void {
		changed = true;
		valueChanged = newValue;
	}

	public function filter(valueCurrent: String, obj: Dynamic) {
		this.valueCurrent = valueCurrent;
		this.currentObject = obj;
		valueChanged = null;
		var prevChanged = changed;
		changed = false;
		filterFn(this);
		var res = changed ? valueChanged : valueCurrent;
		changed = prevChanged || changed;
		return res;
	}

	public var getRef : () -> {str: String, ?goto: () -> Void};
}
