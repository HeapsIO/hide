package hide.comp;

typedef SceneErrorMessage = {
	title : String,
	?details : String,
	/** Passed to `Scene.onSceneGoto` **/
	?contextObject : Any,
	/** Defaults to true **/
	?log : Bool,
}

class Scene extends hide.comp.Component implements h3d.IDrawable {

	static var UID = 0;

	var id = ++UID;
	var window : hxd.Window;
	public var canvas : js.html.CanvasElement;
	var hmdCache = new Map<String, hxd.fmt.hmd.Library>();
	var texCache = new Map<String, h3d.mat.Texture>();
	var pathsMap = new Map<String, String>();
	var cleanup = new Array<Void->Void>();
	var defaultCamera : h3d.Camera;
	var listeners = new Array<Float -> Void>();
	public var config : hide.Config.ReadOnlyConfig;
	public var engine : h3d.Engine;
	public var width(get, never) : Int;
	public var height(get, never) : Int;
	public var s2d : h2d.Scene;
	public var s3d : h3d.scene.Scene;
	public var benchmarks : Array<h3d.impl.Benchmark> = [];
	public var sevents : hxd.SceneEvents;
	public var speed : Float = 1.0;
	public var isPaused = false;
	public var visible(default, null) : Bool = true;
	public var editor : hide.comp.SceneEditor;
	public var autoDisposeOutOfDocument : Bool = true;
	public var autoUpdate : Bool = true;

	var currentRenderProps: hrt.prefab.Reference;

	public var errorMessageBox : js.html.DivElement;
	var unFocusedTime = 0.;
	// since the last render
	var renderTime = 0.;
	#if dx12
	var target : dx.SceneTarget;
	#end

	public static var cache : h3d.prim.ModelCache = new h3d.prim.ModelCache();

	public function new(config, parent, el) {
		super(parent,el);
		this.config = config;
		element.addClass("hide-scene-container");
		canvas = cast new Element("<canvas class='hide-scene' style='width:100%;height:100%'/>").appendTo(element)[0];
		canvas.addEventListener("mousemove",function(_) {
			var active = canvas.ownerDocument.activeElement;
			while (active?.shadowRoot?.activeElement != null)
				active = active.shadowRoot.activeElement;

			switch(active?.tagName) {
				// Don't steal focus if we are curently editing an input
				case "INPUT", "TEXTAREA":
					return;
				default:
					canvas.focus();
			}
		});

		// Prevent mouse from disapearing when clicking on the canvas when it wasn't focused (when an input node was focused for example)
		canvas.addEventListener("mousedown",function(e: js.html.MouseEvent) {
			if(canvas.ownerDocument.activeElement != canvas) {
				canvas.focus();
				e.preventDefault();
			}
		});

		// Capture mouse during drags (usefull when dragging the gizmo around so it doesn't loose focus)
		canvas.addEventListener("pointerdown", function(e: js.html.PointerEvent) {
			if(canvas.ownerDocument.activeElement == canvas) {
				// Sometimes pointer capture fails
				try {
					canvas.setPointerCapture(e.pointerId);
				} catch (e) {

				}
			}
		});

		canvas.addEventListener("mouseleave",function(_) canvas.blur());
		canvas.oncontextmenu = function(e){
			e.stopPropagation();
			e.preventDefault();
			return false;
		};
		canvas.addEventListener("keydown", function(e: js.html.KeyboardEvent) {
			if (e.altKey && e.shiftKey && !e.ctrlKey && e.code == "KeyK") {
				e.preventDefault();
				openDebugMenu();
			}
		});

		errorMessageBox = js.Browser.document.createDivElement();
		errorMessageBox.className = "error-message";
		element.get(0).append(errorMessageBox);
		clearErrorMessage();

		untyped canvas.__scene = this;
		haxe.Timer.delay(delayedInit,0); // wait canvas added to window
	}

	public function dispose() {
		for( c in cleanup )
			c();
		cleanup = [];
		ide.unregisterUpdate(sync);
		if (s2d != null) {
			@:privateAccess s2d.window.removeResizeEvent(s2d.checkResize);
			s2d.dispose();
		}
		if ( s3d != null )
			s3d.dispose();
		#if dx12
		if( canvas != null )
			dx.Display.release(canvas);
		if( target != null ) {
			window.removeResizeEvent(onWindowResize);
			target.dispose();
			target = null;
		}
		#end
		if (engine != null && engine.driver != null) {
			// TextureStream keeps the streamed images in a static list until their stream changes
			for (r in @:privateAccess engine.resCache) {
				var img = Std.downcast(r, hxd.res.Image);
				if (img?.stream != null) {
					img.stream.cancel();
					@:privateAccess img.stream = null;
				}
			}

			// streamed images loaded outside of resCache (Embed, Ide.getTexture...)
			@:privateAccess for (s in hxd.res.TextureStream.streams.copy()) {
				if (s.texture.mem != engine.mem)
					continue;
				s.cancel();
				s.image.stream = null;
				s.registered = false;
				hxd.res.TextureStream.streams.remove(s);
			}

			engine.dispose();
			@:privateAccess engine.driver = null;
		}
		if (canvas != null) {
			untyped canvas.__scene = null;
			canvas = null;
		}
		if( h3d.Engine.getCurrent() == engine ) @:privateAccess h3d.Engine.CURRENT = null;
		untyped js.Browser.window.$_ = null; // jquery can sometimes leak s2d
		@:privateAccess haxe.NativeStackTrace.lastError = null; // possible leak there
		if ( window != null )
			window.dispose();
	}

	public function addListener(f) {
		listeners.push(f);
	}

	public function removeListener(f) {
		for( f2 in listeners )
			if( Reflect.compareMethods(f,f2) ) {
				listeners.remove(f2);
				break;
			}
	}

	function delayedInit() {
		// disposed before the delay
		if( canvas == null )
			return;
		canvas.id = "webgl";
		window = @:privateAccess new hxd.Window(canvas);
		window.propagateKeyEvents = true;
		window.setCurrent();
		h3d.impl.MemoryManager.enableTrackAlloc(Ide.inst.currentConfig.get("hide.trackGpuAlloc"));
		hxd.res.TextureStream.ENABLED = Ide.inst.currentConfig.get("hide.textureStreaming");
		engine = @:privateAccess new h3d.Engine();
		@:privateAccess engine.resCache.set(Scene, this);
		engine.backgroundColor = 0xFF111111;
		canvas.id = null;
		var ready = false;
		engine.onResized = function() {
			if( s2d == null ) return;
			setCurrent();
			visible = engine.width > 32 && engine.height > 32; // 32x32 when hidden !
			if( !visible ) {
				// GPU memory only used by the visible scenes, reallocated by the next render
				@:privateAccess s3d.ctx.textures.dispose();
				#if dx12
				dx.Display.release(canvas);
				#end
			}

			s2d.scaleMode = Resize; // setter call
			onResize();

			// the ResizeObserver runs after the frame render : render again at the new size before the paint
			if( ready )
				sync();
		};
		engine.onReady = function() {
			if( engine.driver == null ) return;
			new Element(canvas).on("resize", function() {
				window.setCurrent();
				@:privateAccess window.checkResize();
			});
			setCurrent();
			// Fix scaling bug when engine is init on a screen with small scaling then move to a screen with bigger scaling
			window.maxPixelRatio = Math.POSITIVE_INFINITY;
			#if dx12
			// the driver is shared by the scenes : each one renders into its own texture,
			// resized with the canvas instead of the driver
			engine.autoResize = false;
			window.addResizeEvent(onWindowResize);
			target = new dx.SceneTarget(engine.width, engine.height);
			#end
			hxd.Key.initialize();
			s2d = new h2d.Scene();
			s3d = new h3d.scene.Scene();

			sevents = new hxd.SceneEvents(window);
			sevents.addScene(s2d);
			sevents.addScene(s3d);
			@:privateAccess window.checkResize();
			preOnReady();
			onReady();
			onResize();
			sync();
			ide.registerUpdate(sync);
			ready = true;
		};
		engine.init();
	}

	#if dx12
	// h3d.Engine.onWindowResize, without the driver
	function onWindowResize() {
		var w = hxd.Math.imax(32, window.width), h = hxd.Math.imax(32, window.height);
		if( w != engine.width || h != engine.height ) {
			@:privateAccess engine.width = w;
			@:privateAccess engine.height = h;
			target.resize(w, h);
		}
		engine.onResized();
	}
	#end

	function get_width() {
		return engine.width;
	}

	function get_height() {
		return engine.height;
	}


	public var enableNewErrorSystem = false;
	var errorMessageTimer : haxe.Timer;
	var errorThisFrame: Bool = false;
	var currentError : SceneErrorMessage;
	var errorDetailsShown = false;

	function setErrorMessage(error: SceneErrorMessage) {
		var fullText = error.details != null ? error.title + "\n" + error.details : error.title;
		if (error.log ?? true)
			js.Browser.console.error(fullText);

		// Called several times per frame (e.g. once per failing pass) : only show the first error of the frame,
		// and only rebuild the dom when it changes, so the buttons stay clickable
		if (errorThisFrame)
			return;
		errorThisFrame = true;
		var prev = currentError;
		currentError = error;
		if (prev != null && prev.title == error.title && prev.details == error.details && prev.contextObject == error.contextObject)
			return;

		var doc = js.Browser.document;
		errorMessageBox.innerHTML = "";
		errorMessageBox.style.visibility = "visible";

		var title = doc.createDivElement();
		title.innerText = error.title;
		errorMessageBox.append(title);

		var buttons = doc.createDivElement();
		buttons.className = "buttons";
		errorMessageBox.append(buttons);

		function addButton(label: String, onClick: Void -> Void) {
			var button = doc.createElement("fancy-button");
			var span = doc.createSpanElement();
			span.className = "label";
			span.innerText = label;
			button.append(span);
			button.onclick = (_) -> onClick();
			buttons.append(button);
			return span;
		}

		var goTo = error.contextObject != null ? onSceneGoto(error.contextObject) : null;
		if (goTo != null)
			addButton("Go To", goTo);

		if (error.details != null) {
			var pre = doc.createPreElement();
			pre.textContent = error.details;
			var more : js.html.SpanElement = null;
			function refresh() {
				more.innerText = errorDetailsShown ? "Less Info" : "More Info";
				if (errorDetailsShown)
					title.after(pre);
				else
					pre.remove();
			}
			more = addButton("", () -> { errorDetailsShown = !errorDetailsShown; refresh(); });
			refresh();
		}

		addButton("Copy Error", () -> {
			ide.setClipboard(fullText);
			ide.quickMessage("Error copied to clipboard");
		});
	}

	/** Returns a callback that goes to the source of an error, or null to hide the "Go To" button **/
	public dynamic function onSceneGoto(contextObject : Any) : Null<Void -> Void> {
		return null;
	}

	function preOnReady() {
	}

	function clearErrorMessage() {
		currentError = null;
		errorMessageBox.innerHTML = "";
		errorMessageBox.style.visibility = "collapse";
	}

	public function init( ?root : h3d.scene.Object ) {
		var autoHide : Array<String> = config.get("scene.autoHide");
		function initRec( obj : h3d.scene.Object ) {
			for(n in autoHide)
				if(obj.name != null && obj.name.indexOf(n) == 0)
					obj.visible = false;
			for( o in obj )
				initRec(o);
		}
		if( root == null ) {
			root = s3d;
			engine.backgroundColor = Std.parseInt("0x"+config.get("scene.backgroundColor").substr(1)) | 0xFF000000;
		}
		initRec(root);
	}

	public function setCurrent() {
		engine.setCurrent();
		window.setCurrent();
		#if dx12
		if( target != null )
			target.bind();
		#end
	}

	function checkCurrent() {
		if( h3d.Engine.getCurrent() != engine )
			throw "Invalid current engine : use setCurrent() first";
	}

	public function hasFocus() {
		return canvas.ownerDocument.activeElement == canvas;
	}

	function doSync() {
		// no defaultView : its window (SubWindow) was closed
		if( canvas.ownerDocument.defaultView == null || new Element(canvas).parents("html").length == 0) {
			if (autoDisposeOutOfDocument) {
				dispose();
			}
			return;
		}

		// the canvas can be moved to another window (SubWindow)
		@:privateAccess window.checkCanvasWindow();

		if( !visible || pendingCount > 0)
			return;
		var dt = isPaused ? 0 : hxd.Timer.tmod * speed / 60;
		if( benchmarks.length == 0 && !Ide.inst.isFocused && Ide.inst.currentConfig.get("hide.unfocusCPUSavingMode") ) {
			// refresh at 1FPS
			unFocusedTime += dt;
			if( unFocusedTime < 1 ) return;
			unFocusedTime -= 1;
			dt = 1;
		} else
			unFocusedTime = 0;
		errorThisFrame = false;
		setCurrent();
		sevents.checkEvents();
		renderTime += dt;
		s2d.setElapsedTime(renderTime);
		s3d.setElapsedTime(renderTime);
		for( f in listeners )
			f(dt);
		onUpdate(dt);
		#if dx12
		if( !dx.Display.canRender(canvas, target.output) ) {
			// the error of the last render remains
			errorThisFrame = currentError != null;
			return;
		}
		#end
		renderTime = 0;
		#if dx12
		// the driver is shared by the scenes : rendered into the output texture, displayed in the canvas.
		target.bind();
		engine.render({ render : function( e : h3d.Engine ) {
			e.pushTarget(target.output);
			e.clear(e.backgroundColor, 1, 0);
			render(e);
			e.popTarget();
		}});
		dx.Display.display(canvas, target.output);
		@:privateAccess hxd.System.lastPresentTime = @:privateAccess engine.lastTime;
		#else
		engine.render(this);
		#end
	}

	function sync() {
		if (!autoUpdate)
			return;
		if ( ide.isDebugger )
			doSync();
		else {
			try {
				doSync();
			} catch (e:haxe.Exception) {
				var e = errorHandler(e);
				if (e != null) {
					js.Lib.rethrow();
				}
			}
		}
		if (!errorThisFrame) {
			clearErrorMessage();
		}
	}

	/** Called when heaps fails to render with this scene current, each frame while the error remains **/
	public dynamic function onRenderError(error : h3d.impl.RenderError.RenderErrorKind, msg : String) {
		var p = Std.downcast(h3d.impl.RenderContext.get(), h3d.scene.RenderContext)?.drawPass;
		var nl = msg.indexOf("\n");
		var title = (nl < 0 ? msg : msg.substr(0, nl)) + (p == null ? "" : " (" + p.obj.name + ")");
		setErrorMessage({ title: title, details: nl < 0 ? null : msg.substr(nl + 1), contextObject: p?.obj, log: false });
	}

	public dynamic function errorHandler(e:haxe.Exception) : Null<haxe.Exception> {
		if (!enableNewErrorSystem)
			return e;
		setErrorMessage({ title: e.message, details: ide.formatStack(cast (e, js.lib.Error).stack) });
		return null;
	}

	var debugObjects : Map<String, h3d.scene.Object> = [];

	function openDebugMenu() {
		if (s3d == null)
			return;
		function item(name: String, make: () -> h3d.scene.Object) : Array<hrt.ui.HuiMenu.MenuItem> {
			var obj = debugObjects.get(name);
			return [
				{ label: "Add " + name, enabled: obj == null, click: () -> {
					var o = make();
					o.name = "Debug " + name;
					s3d.addChild(o);
					debugObjects.set(name, o);
				}},
				{ label: "Clear " + name, enabled: obj != null, click: () -> {
					obj.remove();
					debugObjects.remove(name);
				}},
			];
		}
		var items = item("missing buffer", () -> new h3d.scene.Mesh(new h3d.prim.Cube(1, 1, 1, true)));
		items.push({ isSeparator: true });
		items = items.concat(item("missing shader variable", () -> {
			var cube = new h3d.prim.Cube(1, 1, 1, true);
			cube.addNormals();
			var mesh = new h3d.scene.Mesh(cube);
			mesh.material.mainPass.addShader(new hrt.shader.UVDebug());
			mesh;
		}));
		items.push({ isSeparator: true });
		items = items.concat(item("throwing sync", () -> new ThrowingSyncObject()));
		ContextMenu.createFromPoint(ide.mouseX, ide.mouseY, items);
	}

	var loadQueue : Array<Void->Void> = [];
	var pendingCount : Int = 0;

	function loadTextureData( img : hxd.res.Image, onReady : h3d.mat.Texture -> Void, ?target : h3d.mat.Texture ) {
		if( !img.getFormat().useLoadBitmap ) {
			// immediate read
			if( target == null )
				target = img.toTexture();
			else {
				var pix = img.getPixels();
				target.resize(pix.width, pix.height);
				target.uploadPixels(pix);
			}
			if( onReady != null ) {
				onReady(target);
				onReady = null;
			}
			return target;
		}

		if( target == null ) {
			var size = img.getSize();
			target = new h3d.mat.Texture(size.width,size.height);
			target.clear(0x102030);
			target.flags.set(Loading);
		}

		if( pendingCount < 10 ) {
			pendingCount++;
			_loadTextureData(img,function() {
				target.flags.unset(Loading);
				pendingCount--;
				var f = loadQueue.shift();
				if( f != null ) f();
				onReady(target);
			}, target);
		} else {
			loadQueue.push(loadTextureData.bind(img,onReady,target));
		}
		return target;
	}

	function _loadTextureData( img : hxd.res.Image, onReady : Void -> Void, t : h3d.mat.Texture ) {
		var path = ide.getPath(img.entry.path);
		var img = new Element('<img src="${ide.getUnCachedUrl(path)}" crossorigin="anonymous"/>');
		function onLoaded() {
			if( engine.driver == null ) return;
			setCurrent();
			var bmp : js.html.ImageElement = cast img[0];
			t.resize(bmp.width, bmp.height);
			#if dx12
			var data = new hxd.BitmapData(bmp.width, bmp.height);
			@:privateAccess data.ctx.drawImage(bmp, 0, 0);
			engine.driver.uploadTextureBitmap(t, data, 0, 0);
			data.dispose();
			#else
			untyped bmp.ctx = { getImageData : function(_) return bmp, canvas : { width : 0, height : 0 } };
			engine.driver.uploadTextureBitmap(t, cast bmp, 0, 0);
			#end
			t.realloc = onLoaded;
			t.flags.unset(Loading);
			@:privateAccess if( t.waitLoads != null ) {
				var arr = t.waitLoads;
				t.waitLoads = null;
				for( f in arr ) f();
			}
			if( onReady != null ) {
				onReady();
				onReady = null;
			}
		}
		img.on("load", onLoaded);
		function onChange() {
			img.attr("src", ide.getUnCachedUrl(path));
		}
		ide.fileWatcher.register( path, onChange, true, element );
		cleanup.push(function() { ide.fileWatcher.unregister( path, onChange ); });
	}

	public function listAnims( path : String, customFilter : (f:String) -> Bool = null ) {
		var isDir = sys.FileSystem.isDirectory(ide.getPath(path));

		var config = hide.Config.loadForFile(ide, path);

		var dirs : Array<String> = config.get("hmd.animPaths");
		if( dirs == null ) dirs = [];
		dirs = [for( d in dirs ) haxe.io.Path.join([ide.resourceDir, d])];


		var parts = path.split("/");
		var anims = [];

		if (!isDir) {
			parts.pop();
			dirs.unshift(ide.getPath(parts.join("/")));

			var lib = loadHMD(path, false);
			if (lib == null)
				return [];
			if( lib.header.animations.length > 0 )
				anims.push(ide.getPath(path));
		} else {
			dirs.unshift(haxe.io.Path.join([ide.resourceDir, path]));
		}

		function loadAnims( path : String, rec : Bool ) {
			for( f in try sys.FileSystem.readDirectory(path) catch( e : Dynamic ) [] ) {
				var file = f.toLowerCase();
				var filePath = path+"/"+f;
				if( h3d.anim.Animation.isAnimation(f) && (StringTools.endsWith(file,".hmd") || StringTools.endsWith(file,".fbx")) )
					anims.push(filePath);
				if (customFilter != null && customFilter(f))
					anims.push(filePath);
				if( rec && sys.FileSystem.isDirectory(ide.getPath(filePath)) )
					loadAnims(filePath, rec);
			}
		}

		for( dir in dirs ) {
			var dir = dir;
			var recursive = StringTools.endsWith(dir, "*");
			if( recursive ) dir = dir.substr(0,-1);
			if( StringTools.endsWith(dir, "/") ) dir = dir.substr(0,-1);
			loadAnims(dir, recursive);
		}
		return anims;
	}

	public function animationName( path : String ) {
		var name = path.split("/").pop();
		if( StringTools.startsWith(name.toLowerCase(), "anim_") )
			name = name.substr(5);
		name = name.substr(0, -4);
		if( StringTools.endsWith(name,"_loop") )
			name = name.substr(0,-5);
		return name;
	}

	public function loadModel( path : String, mainScene = false, reload = false ) {
		checkCurrent();
		var lib = loadHMD(path, false, reload);
		return lib?.makeObject(texturePath -> loadTexture(path, texturePath));
	}

	public function loadAnimation( path : String ) {
		setCurrent();
		var lib = loadHMD(path,true);
		return lib?.loadAnimation();
	}

	function resolvePathImpl( modelPath : String, filePath : String ) {
		inline function exists(path) return sys.FileSystem.exists(path);
		var fullPath = ide.getPath(filePath);
		if( exists(fullPath) )
			return fullPath;

		// swap drive letter
		if( fullPath.charAt(1) == ":" && fullPath.charAt(0) != ide.projectDir.charAt(0) ) {
			fullPath = ide.projectDir.charAt(0) + fullPath.substr(1);
			if( exists(fullPath) )
				return fullPath;
		}

		if( modelPath == null )
			return null;

		filePath = filePath.split("\\").join("/");
		modelPath = ide.getPath(modelPath);

		var path = modelPath.split("/");
		path.pop();
		var relToModel = path.join("/") + "/" + filePath.split("/").pop();
		if( exists(relToModel) )
			return relToModel;

		return null;
	}

	function resolvePath(modelPath : String, filePath : String) {
		var key = modelPath + ":" + filePath;
		var p = pathsMap.get(key);
		if(p != null)
			return p;
		p = resolvePathImpl(modelPath, filePath);
		pathsMap.set(key, p);
		return p;
	}

	public function loadTextureDotPath( path : String, ?onReady ) {
		var path = path.split(".").join("/");
		var t = resolvePath(null, path + ".png");
		if( t == null )
			t = resolvePath(null, path + ".jpg");
		if( t == null )
			t = resolvePath(null, path + ".jpeg");
		if( t == null )
			t = path;
		return loadTexture("", t, onReady);
	}

	public function loadTexture( modelPath : String, texturePath : String, ?onReady : h3d.mat.Texture -> Void, async=false, ?uncompressed: Bool = false) {
		checkCurrent();
		var path = resolvePath(modelPath, texturePath);
		if( path == null ) {
			ide.quickError("Could not load texture " + { modelPath : modelPath, texturePath : texturePath });
			return null;
		}
		var t = texCache.get(path);
		if( t != null ) {
			if( onReady != null ) haxe.Timer.delay(onReady.bind(t), 1);
			return t;
		}
		var relPath = StringTools.startsWith(path, ide.resourceDir) ? path.substr(ide.resourceDir.length+1) : path;

		function loadUncompressed() {
			var bytes = sys.io.File.getBytes(path);
			return hxd.res.Any.fromBytes(path, bytes);
		}

		var res = try hxd.res.Loader.currentInstance.load(relPath) catch( e : hxd.res.NotFound ) {
			loadUncompressed();
		};

		if (uncompressed)
			res = loadUncompressed();

		if( onReady == null ) onReady = function(_) {};
		try {
			var img = res.toImage();
			img.enableAsyncLoading = async;
			t = loadTextureData(img, onReady, t);
			t.setName( ide.makeRelative(path));
			texCache.set(path, t);
		} catch( error : Dynamic ) {
			ide.quickError("Could not load texure " + texturePath + ":\n" + Std.string(error));
			return null;
		};
		return t;
	}

	function loadHMD( path : String, isAnimation : Bool, reload = false ) {
		checkCurrent();
		var fullPath = ide.getPath(path);
		var key = fullPath;
		var hmd = hmdCache.get(key);

		if( !reload && hmd != null )
			return hmd;

		var relPath = StringTools.startsWith(path, ide.resourceDir) ? path.substr(ide.resourceDir.length+1) : path;
		var e;
		if( reload )
			@:privateAccess hxd.res.Loader.currentInstance.cache.remove(path);
		e = try {
			hxd.res.Loader.currentInstance.load(relPath);
		} catch( e : hxd.res.NotFound ) {
			ide.quickError('Failed to load HMD at path $path : $e');
			null;
		}
		if( e == null ) {
			if (!sys.FileSystem.exists(fullPath)) {
				ide.quickError('Failed to load HMD at path $path : Missing file');
				return null;
			}
			var data = sys.io.File.getBytes(fullPath);
			if( data.get(0) != 'H'.code ) {
				var hmdOut = new hxd.fmt.fbx.HMDOut(fullPath);
				hmdOut.absoluteTexturePath = (e == null);
				hmdOut.loadFile(data);
				var hmd = hmdOut.toHMD(null, !isAnimation);
				var out = new haxe.io.BytesOutput();
				new hxd.fmt.hmd.Writer(out).write(hmd);
				data = out.getBytes();
			}
			e = hxd.res.Any.fromBytes(path, data);
		}
		hmd = e.toModel().toHmd();

		if (!reload && e != null) {
			e.watch(function() {
				if (sys.FileSystem.exists(ide.getPath(e.entry.path))) {
					var lib = e.toModel().toHmd();
					hmdCache.set(key, lib);
					editor?.onResourceChanged(lib);
				}
			});
			cleanup.push(function() {
				e.watch(null);
			});
		}

		hmdCache.set(key, hmd);
		return hmd;
	}

	public function resetCamera( ?obj : h3d.scene.Object, distanceFactor = 1. , ?maxDist: Float) {

		if( defaultCamera != null ) {
			s3d.camera.load(defaultCamera);
			return;
		}

		if( obj == null ) obj = s3d;
		var b = obj.getBounds();
		if( b.isEmpty() )
			return;
		var dx = Math.max(Math.abs(b.xMax),Math.abs(b.xMin));
		var dy = Math.max(Math.abs(b.yMax),Math.abs(b.yMin));
		var dz = Math.max(Math.abs(b.zMax),Math.abs(b.zMin));
		var dist = Math.max(Math.max(dx * 6, dy * 6), dz * 4) * distanceFactor;
		if (maxDist != null) {
			dist = Math.min(maxDist, dist);
		}
		var ang = Math.PI / 4;
		var zang = Math.PI * 0.4;
		s3d.camera.pos.set(Math.sin(zang) * Math.cos(ang) * dist, Math.sin(zang) * Math.sin(ang) * dist, Math.cos(zang) * dist);
		s3d.camera.target.set(0, 0, (b.zMax + b.zMin) * 0.5);
	}


	public function resetCamera2( ?obj : h3d.scene.Object, distanceFactor = 1., ?maxDist: Float) {

		if( defaultCamera != null ) {
			s3d.camera.load(defaultCamera);
			return;
		}

		if( obj == null ) obj = s3d;
		var b = obj.getBounds();
		if( b.isEmpty() )
			return;
		var s = b.toSphere();
		var r = s.r;

		var dist = (r) / hxd.Math.tan(hxd.Math.degToRad(s3d.camera.fovY/2)) * distanceFactor;

		//var debug = new h3d.scene.Sphere(s.r, true, obj.getScene());
		// debug.x = s.x;
		// debug.y = s.y;
		// debug.z = s.z;

		if (maxDist != null) {
			dist = Math.min(maxDist, dist);
		}
		var ang = Math.PI / 4;
		var zang = Math.PI * 0.4;
		s3d.camera.pos.set(s.x + Math.sin(zang) * Math.cos(ang) * dist, s.y + Math.sin(zang) * Math.sin(ang) * dist, s.z + Math.cos(zang) * dist);
		s3d.camera.target.set(s.x, s.y, s.z);
	}

	public function render( e : h3d.Engine ) {
		if (Ide.inst.currentConfig.get("sceneeditor.tog-scene-render", false))
			return;

		for (b in benchmarks)
			b.begin();
		s3d.render(e);
		s2d.render(e);
		for (b in benchmarks)
			b.end();
	}

	public function setRenderProps(path: String) {
		var pbrRenderer = Std.downcast(s3d.renderer, h3d.scene.pbr.Renderer);
		if ( pbrRenderer != null ) {
			pbrRenderer.env = h3d.scene.pbr.Environment.getDefault();
		}

		if (currentRenderProps != null) {
			currentRenderProps.shared.root3d.remove();
			currentRenderProps.dispose();
		}
		currentRenderProps = null;

		if (path == null) {
			return;
		}
		currentRenderProps = new hrt.prefab.Reference(null, new hide.prefab.ContextShared(null, new h3d.scene.Object(s3d)));
		currentRenderProps.shared.scene = this;
		currentRenderProps.editorInit(path);

		currentRenderProps.make();

		if (currentRenderProps.refInstance != null) {
			var renderProps = currentRenderProps.refInstance.getOpt(hrt.prefab.RenderProps, true);
			if (renderProps != null)
				renderProps.applyProps(s3d.renderer);

			for (light in currentRenderProps.refInstance.findAll(hrt.prefab.Light, true)) {
				if (@:privateAccess light.icon != null)
					@:privateAccess light.icon.visible = false;
			}
		}
	}

	public dynamic function onUpdate(dt:Float) {
	}

	public dynamic function onReady() {
	}

	public dynamic function onResize() {
	}

	public static function getNearest( e : Element ) : Scene {
		while( e.length > 0 ) {
			var c : Dynamic = e.find("canvas")[0];
			if( c != null && c.__scene != null )
				return c.__scene;
			e = e.parent();
		}
		return null;
	}

	public static function getCurrent() : Scene {
		return @:privateAccess h3d.Engine.getCurrent().resCache.get(Scene);
	}

	public function listMatLibraries(path : String) {
		return ide.listMatLibraries(path);
	}

	public function findMat(materials : Array<Dynamic>, key:String) : { path : String, mat : h3d.mat.Material } {
		var p = key.split("/");
		var name = p.pop();
		var path = p.join("/");
		for ( m in materials ) {
			if ( m.path == path && m.mat.name == name )
				return m;
		}

		return null;
	}

	public function listMaterialFromLibrary( path : String, library : String ) {
		var libraries = listMatLibraries(path);
		var lPath = "";
		for (l in libraries) {
			if (l.name == library) {
				lPath = l.path;
				break;
			}
		}

		if (lPath == "")
			return [];

		var materials = [];
		function pathRec(p : String) {
			try {
				var prefab = hxd.res.Loader.currentInstance.load(p).toPrefab().load();
				var mats = prefab.findAll(hrt.prefab.Material);
				for ( m in mats )
					materials.push({ path : p, mat : m});
			} catch ( e : hxd.res.NotFound ) {
				ide.error('Material library ${p} not found, please update props.json');
			}
		}

		pathRec(lPath);

		materials.sort((m1, m2) -> { return (m1.mat.name > m2.mat.name ? 1 : -1); });
		return materials;
	}
}

class PreviewCamController extends h3d.scene.Object {
	var target : h3d.Vector = new h3d.Vector();
	var targetInterp : h3d.Vector = new h3d.Vector();
	var pos : h3d.Vector = new h3d.Vector();

	var phi : Float = 0.4;
	var theta : Float = 0.4;
	var r : Float = 4.0;

	var phiInterp : Float = 0.4;
	var thetaInterp : Float = 0.4;
	var rInterp : Float = 4.0;

	function computePos() {
		pos.x = rInterp * hxd.Math.sin(thetaInterp) * hxd.Math.cos(phiInterp);
		pos.y = rInterp * hxd.Math.sin(thetaInterp) * hxd.Math.sin(phiInterp);
		pos.z = rInterp * hxd.Math.cos(thetaInterp);
		pos += targetInterp;
	}

	public function set(r: Float, phi: Float, theta: Float, target: h3d.Vector) {
		this.r = r;
		this.phi = phi;
		this.theta = theta;
		this.target.load(target);
	}

	var pushing : Int = -1;
	var ignoreNext : Bool = false;
	function onEvent(e : hxd.Event) {
		if (getScene()?.children.length <= 1)
			return;
		switch (e.kind) {
			case EPush: {
				if (pushing != -1)
					return;
				pushing = e.button;
				var win = hxd.Window.getInstance();
				ignoreNext = true;
				win.mouseMode = Relative(onCapture, true);
			}
			case EWheel: {
				r *= hxd.Math.pow(2, e.wheelDelta * 0.5);
			}
			case ERelease, EReleaseOutside:
				if (pushing != e.button) {
					return;
				}
				var win = hxd.Window.getInstance();
				win.mouseMode = Absolute;
				pushing = -1;
			default:
		}
	}

	function pan(dx, dy, dz = 0.) {
		var v = new h3d.Vector(dx, dy, dz);
		var cam = getScene().camera;
		cam.update();
		v.transform3x3(cam.getInverseView());
		target = target.add(v);
	}

	override function sync(ctx: h3d.scene.RenderContext) {
		var cam = getScene().camera;
		if (cam == null)
			return;


		var dt = hxd.Math.min(1, 1 - Math.pow(0.6, ctx.elapsedTime * 60));
		var dt2 = hxd.Math.min(1, 1 - Math.pow(0.4, ctx.elapsedTime * 60));

		thetaInterp = hxd.Math.lerp(thetaInterp, theta, dt2);
		phiInterp = hxd.Math.lerp(phiInterp, phi, dt2);
		rInterp = hxd.Math.lerp(rInterp, r, dt);
		targetInterp.lerp(targetInterp, target, dt);

		computePos();

		cam.target.load(targetInterp);
		cam.pos.load(pos);
	}

	override function onAdd() {
		getScene().addEventListener(onEvent);
	}

	override function onRemove() {
		getScene().removeEventListener(onEvent);
	}

	function onCapture(e: hxd.Event) {
		// For some reason sometimes the first
		// input from a capture has extreme values.
		// We just filter out all first events from a capture to mitigate this
		if (ignoreNext) {
			ignoreNext = false;
			return;
		}

		switch (e.kind) {
			case EMove:
				switch (pushing) {
					case 1:
						pan(-e.relX * 0.01, e.relY * 0.01);
					case 2:
						var dx = e.relX;
						var dy = e.relY;
						phi += dx * 0.01;
						theta -= dy * 0.01;
						theta = hxd.Math.clamp(theta, 0, hxd.Math.PI);
				}
			default:
		}

	}

	function onCleanup() {
		pushing = -1;
	}
}

class Preview2DCamController extends h2d.Object {
	var pushing : Int;
	var zoom: Float = 1.0;
	var ignoreNext: Bool;

	function onEvent(e : hxd.Event) {
		if (getScene().children.length <= 1)
			return;
		switch (e.kind) {
			case EPush: {
				if (pushing != -1)
					return;
				pushing = e.button;
				var win = hxd.Window.getInstance();
				ignoreNext = true;
				win.mouseMode = Relative(onCapture, true);
			}
			case EWheel: {
				zoom *= hxd.Math.pow(2, -e.wheelDelta * 0.5);
			}
			case ERelease, EReleaseOutside:
				if (pushing != e.button) {
					return;
				}
				var win = hxd.Window.getInstance();
				win.mouseMode = Absolute;
				pushing = -1;
			default:
		}
	}

	function onCapture(e: hxd.Event) {
		// For some reason sometimes the first
		// input from a capture has extreme values.
		// We just filter out all first events from a capture to mitigate this
		if (ignoreNext) {
			ignoreNext = false;
			return;
		}

	}

	override function onAdd() {
		getScene().addEventListener(onEvent);
	}

	override function onRemove() {
		getScene().removeEventListener(onEvent);
	}

	override function sync(ctx: h2d.RenderContext) {
		var cam = getScene().camera;
		if (cam == null)
			return;

		cam.setScale(zoom, zoom);
	}
}

private class ThrowingSyncObject extends h3d.scene.Object {
	override function sync(ctx: h3d.scene.RenderContext) {
		throw "Debug sync error";
	}
}