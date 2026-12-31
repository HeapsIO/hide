package hide.view;

typedef LodEntry = { decimation : Float, lockBorder : Bool, outdated : Bool, ?result : LodResult };
typedef LodResult = { prim : LodPreview, error : Float };
typedef ComputedLod = { result : LodResult, text : String };
typedef LodView = { mesh : h3d.scene.Mesh, wireframe : h3d.scene.MultiMaterial, sphere : h3d.scene.Sphere, original : h3d.prim.HMDModel };
typedef LodSearch = { vbuf : hxd.FloatBuffer, format : hxd.BufferFormat, ibufs : Array<Array<Int>>, bounds : h3d.col.Bounds, isNamedLod0 : Bool };

@:access(hide.view.Model)
class GenerateLodPopup extends hide.comp.Popup {

	static inline var TITLE = "Generate LODs";
	static inline var BY_SCREEN_SIZE = -1;
	static inline var PIXEL_ERROR = 8.;
	static inline var SCREEN_HEIGHT = 1080;
	static inline var PROJECTION = 16 / 9;

	var model : Model;
	var path : String;
	var directory : String;
	var fileName : String;
	var meshName : String;
	var lods : Array<LodEntry> = [];
	var savedLods : String;
	var ruleParams : Dynamic;
	var legacy : Bool;
	var list : hide.comp.FancyArray<LodEntry>;
	var lod0Element : js.html.Element;
	var defaultButton : js.html.Element;
	var previewLabel : js.html.Element;
	var screenLabel : js.html.Element;
	var wireframeToggle : js.html.InputElement;
	var sphereToggle : js.html.InputElement;
	var resultLabels = new Map<LodEntry, js.html.Element>();
	var previewIndex = 0;
	var computedLods : Array<ComputedLod> = [];
	var lodConfig : Array<Float> = [];
	var previewQueued = false;
	var previewScene : hide.comp.Scene;
	var previewCamera : hide.comp.Scene.PreviewCamController;
	var view : LodView;
	var search : LodSearch;

	public static function canGenerate( path : String, mesh : h3d.scene.Mesh ) {
		if (Std.downcast(mesh, h3d.scene.Skin) != null)
			return false;
		var fs = getFileSystem();
		var rule = fs == null ? null : @:privateAccess fs.convert.getConvertRule(path);
		return rule != null && rule.cmd.conv != null && rule.cmd.then == null && Std.isOfType(rule.cmd.conv[0], hxd.fs.Convert.ConvertFBX2HMD);
	}

	public static function hasOwnLods( path : String, hmd : h3d.prim.HMDModel ) {
		var name = @:privateAccess hmd.model.name;
		var index = name == null ? -1 : name.lastIndexOf("LOD0");
		if (index < 0)
			return false;
		// the conversion replaces the dots of the names
		function toRegex( s : String ) return EReg.escape(js.node.Buffer.from(s).toString("latin1")).split("_").join("[._]");
		var reg = new EReg("[\\x00:]" + toRegex(name.substr(0, index)) + "LOD[1-9]" + toRegex(name.substr(index + 4)) + "[\\x00\"]", "");
		return reg.match(js.node.Fs.readFileSync(hide.Ide.inst.getPath(path), "latin1"));
	}

	static function getFileSystem() {
		return Std.downcast(hxd.res.Loader.currentInstance.fs, hxd.fs.LocalFileSystem);
	}

	public function new( parent : Element, model : Model, meshName : String ) {
		super(parent);
		this.model = model;
		this.path = model.state.path;
		this.meshName = meshName;
		directory = haxe.io.Path.directory(path);
		fileName = haxe.io.Path.withoutDirectory(path);
		ruleParams = @:privateAccess getFileSystem().convert.getConvertRule(path).cmd.params;
		legacy = ruleParams?.lodsLegacy == true;
		element.addClass("settings-popup generate-lod-popup");

		hide.html.Html.build(element[0],
			<parent>
				<div class="lod-preview">
					<div id="previewContainer" class="lod-preview-scene"/>
					<div class="lod-preview-bar">
						<span id="previewTitle">LOD 0</span>
						<span id="screenTitle" title="Size of the mesh on screen, compared with the LOD thresholds"/>
						<span class="lod-preview-toggles">
							<label title="The sphere the LOD thresholds and the % of screen are measured on"><input id="boundingSphere" type="checkbox"/> Bounding sphere</label>
							<label><input id="wireframe" type="checkbox"/> Wireframe</label>
						</span>
					</div>
				</div>
				<div id="lodsList" class="lods-list"/>
				<div id="legacyNote">The rule of this folder uses the legacy generator (lodsLegacy).</div>
				<div class="buttons">
					<hide-button label="Add LOD" onclick={() -> addLod()}/>
					<hide-button id="defaultRule" label="Use default rule" onclick={() -> useDefaultRule()}/>
					<hide-button label="Save" onclick={() -> save()}/>
				</div>
			</parent>
		);
		defaultButton = defaultRule;
		legacyNote.hidden = !legacy;
		previewLabel = previewTitle;
		screenLabel = screenTitle;
		wireframeToggle = wireframe;
		sphereToggle = boundingSphere;
		wireframe.onchange = () -> if (view != null) view.wireframe.visible = wireframe.checked;
		boundingSphere.onchange = () -> if (view != null) view.sphere.visible = boundingSphere.checked;

		createList(lodsList);
		detach(false, TITLE);
		subWindow.window.addEventListener("keydown", onKeyDown);
		var modelElement = model.element[0];
		subWindow.onBeforeClose = () -> !modelElement.isConnected || confirmClose();
		previewScene = createPreviewScene(previewContainer);
		previewContainer.onclick = (e : js.html.MouseEvent) -> {
			// under pointer lock, releasing any button sends a click
			if (e.button == 0)
				preview(BY_SCREEN_SIZE);
		};
		anchor = { object : hide.comp.Popup.AnchorObject.Element(modelElement), directionX : StartInside, directionY : StartInside };
		onClose = disposeAll;
		refresh();
	}

	function createList( container : js.html.Element ) {
		list = new hide.comp.FancyArray<LodEntry>(new Element(container), null, "generatedLods", model.fileState);
		var lod0Header = js.Browser.document.createElement("fancy-items");
		lod0Header.className = "lod0-header";
		hide.html.Html.build(lod0Header,
			<parent>
				<fancy-item>
					<fancy-item-header class="fancy-small">
						<fancy-button class="quieter"><div class="ico ico-chevron-right"/></fancy-button>
						<input type="text" value="LOD 0" class="fill title-text" disabled={true}/>
						<span id="lod0Label" class="lod-result"/>
						<fancy-button class="quieter"><div class="ico ico-close"/></fancy-button>
					</fancy-item-header>
				</fancy-item>
			</parent>
		);
		list.element[0].prepend(lod0Header);
		lod0Element = lod0Label;
		lod0Header.onclick = () -> toggleSelection(0);
		list.getItems = () -> lods;
		list.getItemName = item -> "LOD " + (lods.indexOf(item) + 1);
		list.customizeHeader = function(item, header) {
			hide.html.Html.build(header[0],
				<parent>
					<span id="label" class="lod-result"/>
					<fancy-button class="quieter" title="Delete" onclick={() -> removeLod(item)}><div class="ico ico-close"/></fancy-button>
				</parent>
			);
			header[0].addEventListener("click", (e : js.html.MouseEvent) -> {
				if ((cast e.target : js.html.Element).closest("fancy-button") == null)
					toggleSelection(lods.indexOf(item) + 1);
			});
			resultLabels.set(item, label);
		};
		list.getItemContent = function(item) {
			var content = js.Browser.document.createDivElement();
			content.className = "form-grid";
			hide.html.Html.build(content,
				<parent>
					<label>Triangles</label>
					<hide-slider id="percent" unit="%" min={0.1} max={99.9} value={(1 - item.decimation) * 100} showRange={true}/>
					<label id="lockLabel" title="Keeps open edges in place, so small separate pieces don't vanish. Can tear the mesh when it can't reach the triangle count otherwise.">Lock borders</label>
					<input id="lockBorder" type="checkbox" checked={item.lockBorder}/>
				</parent>
			);
			if (legacy) {
				lockLabel.remove();
				lockBorder.remove();
			}
			lockBorder.onchange = function() {
				item.lockBorder = lockBorder.checked;
				requestPreview(item);
			};
			percent.onValueChange = function(v, _, doSnap) {
				if (doSnap)
					v = Math.round(v * 10) / 10;
				percent.value = hxd.Math.clamp(v, percent.min, percent.max);
				item.decimation = roundDecimation(1 - percent.value / 100);
				requestPreview(item);
			};
			return new Element(content);
		};
	}

	function onKeyDown( e : js.html.KeyboardEvent ) {
		if (hide.ui.Keys.matchJsEvent("sceneeditor.focus", e, ide.currentConfig) && !e.ctrlKey) {
			e.preventDefault();
			if (view != null)
				focusCamera(@:privateAccess previewCamera.phi, @:privateAccess previewCamera.theta);
			return;
		}
		if (!hide.ui.Keys.matchJsEvent("save", e, ide.currentConfig))
			return;
		e.preventDefault();
		var active = element[0].ownerDocument.activeElement;
		while (active?.shadowRoot?.activeElement != null)
			active = active.shadowRoot.activeElement;
		active?.blur();
		save();
	}

	function getModelHmd() {
		var mesh = Std.downcast(model.obj.getObjectByName(meshName), h3d.scene.Mesh);
		return mesh == null ? null : Std.downcast(mesh.primitive, h3d.prim.HMDModel);
	}

	function getModelLods() : Array<hxd.fmt.fbx.HMDOut.GeneratedLod> {
		var props = @:privateAccess h3d.prim.ModelDatabase.current.getModelData(directory, fileName, meshName);
		return props == null ? null : Reflect.field(props, h3d.prim.ModelDatabase.GENERATED_LODS);
	}

	function readLods() : Array<LodEntry> {
		var modelLods = getModelLods();
		if (modelLods != null)
			return [for (l in modelLods) { decimation : l.decimation, lockBorder : l.lockBorder ?? true, outdated : true }];
		// the conversion ignores the rule for the meshes already named LOD0
		if (getSearch()?.isNamedLod0 == true)
			return [];
		var decimation : Array<Float> = ruleParams?.lodsDecimation;
		return [for (d in decimation ?? []) { decimation : d, lockBorder : true, outdated : true }];
	}

	function refresh() {
		if (getModelHmd() == null)
			return;
		disposeResults();
		lods = readLods();
		savedLods = haxe.Json.stringify(toModelLods());
		updateLod0Label();
		defaultButton.toggleAttribute("disabled", getModelLods() == null);
		refreshList();
		preview(previewIndex == BY_SCREEN_SIZE ? BY_SCREEN_SIZE : 0);
	}

	function updateLod0Label() {
		lod0Element.textContent = '${getModelHmd()?.triCount() ?? 0} triangles';
	}

	function createPreviewScene( container : js.html.Element ) {
		var scene = new hide.comp.Scene(ide.currentConfig, new Element(container), null);
		scene.onReady = function() {
			var renderer = scene.s3d.renderer;
			@:privateAccess renderer.props = renderer.getDefaultProps();
			var pbr = Std.downcast(renderer, h3d.scene.pbr.Renderer);
			if (pbr != null)
				pbr.env = h3d.scene.pbr.Environment.getDefault();
			renderer.refreshProps();
			if (previewScene == scene)
				initPreview();
		};
		return scene;
	}

	function initPreview() {
		var scene = previewScene;
		view = null;
		scene.setCurrent();
		var root = scene.loadModel(path);
		if (root == null)
			return;
		scene.s3d.addChild(root);
		var mesh = null;
		for (m in root.getMeshes()) {
			if (m.name == meshName)
				mesh = m;
			else
				m.visible = false;
		}
		var hmd = mesh == null ? null : Std.downcast(mesh.primitive, h3d.prim.HMDModel);
		if (hmd == null)
			return;
		mesh.forcedLod = 0;
		var wireframe = new h3d.scene.MultiMaterial(hmd, [for (_ in mesh.getMaterials(false)) {
			var m = h3d.mat.Material.create();
			m.mainPass.wireframe = true;
			m.mainPass.setPassName("afterTonemapping");
			m.castShadows = false;
			m.color.setColor(0xFFFFFFFF);
			m;
		}], mesh);
		wireframe.forcedLod = 0;
		wireframe.visible = wireframeToggle.checked;

		var absPos = mesh.getAbsPos();
		var bounds = hmd.getBounds();
		var center = bounds.getCenter();
		center.transform(absPos);
		var scale = absPos.getScale();
		var radius = bounds.getBoundingSphereRadius() * Math.max(Math.abs(scale.x), Math.max(Math.abs(scale.y), Math.abs(scale.z)));
		var sphere = new h3d.scene.Sphere(0xFFFFCC00, radius, scene.s3d);
		sphere.setPosition(center.x, center.y, center.z);
		sphere.material.mainPass.setPassName("afterTonemapping");
		sphere.material.castShadows = false;
		sphere.visible = sphereToggle.checked;

		// the primitives read their HMD again when reallocated, which is another file after a save
		hmd.incref();
		view = { mesh : mesh, wireframe : wireframe, sphere : sphere, original : hmd };
		previewCamera = new hide.comp.Scene.PreviewCamController(scene.s3d);
		focusCamera(0.8, 1.2);
		scene.onUpdate = _ -> if (view != null) updateScreenRatio();
		preview(previewIndex);
	}

	function focusCamera( phi : Float, theta : Float ) {
		var sphere = view.sphere;
		var distance = sphere.radius / Math.sin(previewScene.s3d.camera.fovY * Math.PI / 360) * 0.8;
		previewCamera.set(distance, phi, theta, new h3d.Vector(sphere.x, sphere.y, sphere.z));
	}

	function updateScreenRatio() {
		var cam = previewScene.s3d.camera;
		var distance = cam.pos.distance(cam.target);
		cam.zNear = Math.max(view.sphere.radius, distance) * 0.01;
		cam.zFar = distance + view.sphere.radius * 4;
		var ratio = h3d.scene.Mesh.screenRatio(view.mesh.getAbsPos(), view.original.getBounds(), cam);
		var text = '${hrt.tools.MathUtils.roundToSignificantFigures(ratio * 100, 3)}% of screen';
		if (screenLabel.textContent != text)
			screenLabel.textContent = text;
		if (previewIndex == BY_SCREEN_SIZE)
			showLod(getLodFromScreenRatio(ratio));
	}

	function getLodFromScreenRatio( ratio : Float ) {
		var index = 0;
		var level = 0;
		for (i => c in computedLods) {
			if (c.result == null)
				continue;
			if (level >= lodConfig.length || lodConfig[level] <= ratio)
				break;
			index = i + 1;
			level++;
		}
		return index;
	}

	function showLod( index : Int ) {
		var text = 'LOD $index';
		if (previewLabel.textContent != text)
			previewLabel.textContent = text;
		var prim : h3d.prim.Primitive = computedLods[index - 1]?.result?.prim;
		setPreviewPrimitive(prim ?? view.original);
	}

	function setPreviewPrimitive( prim : h3d.prim.Primitive ) {
		view.mesh.primitive = prim;
		view.wireframe.primitive = prim;
	}

	public function onModelChanged() {
		disposeSearch();
		updateLod0Label();
		reloadPreview();
	}

	function reloadPreview() {
		if (view == null)
			return;
		forgetModelCache(previewScene);
		view.original.decref();
		previewScene.s3d.removeChildren();
		initPreview();
	}

	function disposeSearch() {
		if (view != null)
			setPreviewPrimitive(view.original);
		disposeResults();
		search = null;
	}

	function disposeResults() {
		for (lod in lods) {
			lod.result?.prim.dispose();
			lod.result = null;
			lod.outdated = true;
		}
	}

	function disposeAll() {
		if (model.generateLodPopup == this)
			model.generateLodPopup = null;
		disposeSearch();
		view?.original.decref();
		view = null;
		previewScene?.dispose();
		previewScene = null;
	}

	function getSearch() {
		if (search != null)
			return search;
		var hmd = getModelHmd();
		if (hmd == null)
			return null;
		var converter = new hxd.fs.Convert.ConvertFBX2HMD();
		converter.params = ruleParams;
		var out = new hxd.fmt.fbx.HMDOut(ide.getPath(path));
		converter.configureHMDOut(out);
		out.lowPrecConfig = null;
		out.optimizeMesh = false;
		out.lodsDecimation = null;
		out.noCollision = true;
		out.load(hxd.fmt.fbx.Parser.parse(sys.io.File.getBytes(ide.getPath(path))));
		var data = out.toHMD(null, true);
		var lod0 = null;
		for (m in data.models)
			if (m.geometry >= 0 && m.getObjectName() == meshName) {
				lod0 = m;
				break;
			}
		if (lod0 == null)
			return null;
		var geom = data.geometries[lod0.geometry];
		var vbuf = new hxd.FloatBuffer();
		vbuf.resize(geom.vertexCount * geom.vertexFormat.stride);
		for (i in 0...vbuf.length)
			vbuf[i] = data.data.getFloat(geom.vertexPosition + (i << 2));
		var pos = geom.indexPosition;
		var is32 = geom.vertexCount > 0x10000;
		var ibufs = [for (count in geom.indexCounts) [for (_ in 0...count) {
			var index = is32 ? data.data.getInt32(pos) : data.data.getUInt16(pos);
			pos += is32 ? 4 : 2;
			index;
		}]];
		search = { vbuf : vbuf, format : geom.vertexFormat, ibufs : ibufs, bounds : hmd.getBounds(), isNamedLod0 : lod0.lods != null };
		return search;
	}

	function simplify( lod : LodEntry ) {
		var input = getSearch();
		if (input == null)
			return;
		var ibufs = [for (l in input.ibufs) l.copy()];
		var out = new hxd.fmt.fbx.HMDOut(path);
		var vbuf = null, error = 0.;
		if (legacy)
			vbuf = optimizeLegacy(out, input, ibufs, lod.decimation);
		else {
			var r = @:privateAccess out.simplifyLod(input.vbuf, input.format, ibufs, lod.decimation, lod.lockBorder);
			if (r != null) {
				vbuf = r.vbuf;
				error = r.error;
			}
		}
		lod.result?.prim.dispose();
		lod.result = vbuf == null ? null : { prim : new LodPreview(vbuf, input.format, ibufs, input.bounds), error : error };
		lod.outdated = false;
	}

	static function optimizeLegacy( out : hxd.fmt.fbx.HMDOut, input : LodSearch, ibufs : Array<Array<Int>>, decimation : Float ) {
		var vbuf = new hxd.FloatBuffer();
		for (ibuf in ibufs) {
			var start = vbuf.length;
			var buf = @:privateAccess out.optimize(input.vbuf, input.format, ibuf, Std.int(start / input.format.stride), decimation);
			vbuf.resize(start + buf.length);
			for (i in 0...buf.length)
				vbuf[start + i] = buf[i];
		}
		return vbuf.length == 0 ? null : vbuf;
	}

	static function getScreenRatio( error : Float ) {
		var viewDistance = error * PROJECTION * SCREEN_HEIGHT * 0.5 / PIXEL_ERROR;
		return PROJECTION / (viewDistance + 1);
	}

	function computeLods() : Array<ComputedLod> {
		var maxTriangles = getModelHmd()?.triCount() ?? 0;
		var minError = -1.;
		return [for (lod in lods) {
			if (lod.outdated)
				simplify(lod);
			var r = lod.result;
			if (r == null)
				{ result : null, text : "Removed: no triangles left" };
			else if (legacy)
				{ result : r, text : '${r.prim.triangles} triangles' };
			else if (r.prim.triangles >= maxTriangles)
				{ result : null, text : "Removed: not lighter than the previous LOD" };
			else if (r.error <= minError)
				{ result : null, text : "Removed: not smaller on screen than the previous LOD" };
			else {
				maxTriangles = r.prim.triangles;
				minError = r.error;
				{ result : r, text : '${r.prim.triangles} triangles · below ${hrt.tools.MathUtils.roundToSignificantFigures(Math.min(getScreenRatio(r.error), 1) * 100, 3)}% of screen' };
			}
		}];
	}

	function getLodConfig() : Array<Float> {
		if (legacy)
			return h3d.prim.ModelDatabase.current.getDefaultLodConfig(directory);
		return [for (c in computedLods) if (c.result != null) getScreenRatio(c.result.error)];
	}

	function toggleSelection( index : Int ) {
		preview(index == previewIndex ? BY_SCREEN_SIZE : index);
	}

	function preview( index : Int ) {
		previewIndex = index;
		computedLods = computeLods();
		lodConfig = getLodConfig();
		lod0Element.closest("fancy-item").classList.toggle("selected", index == 0);
		for (i => c in computedLods) {
			var label = resultLabels.get(lods[i]);
			label.textContent = c.text;
			label.closest("fancy-item").classList.toggle("selected", index == i + 1);
		}
		updateTitle();
		if (view == null)
			return;
		previewScene.setCurrent();
		if (index == BY_SCREEN_SIZE)
			updateScreenRatio();
		else
			showLod(index);
	}

	function requestPreview( item : LodEntry ) {
		item.outdated = true;
		previewIndex = lods.indexOf(item) + 1;
		if (previewQueued)
			return;
		previewQueued = true;
		js.Browser.window.requestAnimationFrame(_ -> {
			previewQueued = false;
			if (previewScene != null)
				preview(previewIndex);
		});
	}

	function isModified() {
		return haxe.Json.stringify(toModelLods()) != savedLods;
	}

	function updateTitle() {
		subWindow.title = isModified() ? TITLE + " *" : TITLE;
	}

	public function confirmClose() {
		return !isModified() || subWindow.window.confirm("LODs have been modified, close without saving?");
	}

	public function tryClose() {
		if (!confirmClose())
			return false;
		subWindow.forceClose();
		return true;
	}

	function toModelLods() : Array<hxd.fmt.fbx.HMDOut.GeneratedLod> {
		return [for (l in lods) l.lockBorder ? { decimation : l.decimation } : { decimation : l.decimation, lockBorder : false }];
	}

	function save() {
		preview(previewIndex);
		var modelLods = toModelLods();
		saveLods(modelLods);
		reloadModel();
		savedLods = haxe.Json.stringify(modelLods);
		defaultButton.removeAttribute("disabled");
		updateTitle();
	}

	function useDefaultRule() {
		saveLods(null);
		refresh();
		reloadModel();
	}

	function saveLods( lods : Array<hxd.fmt.fbx.HMDOut.GeneratedLod> ) @:privateAccess {
		var db = h3d.prim.ModelDatabase.current;
		var data : Dynamic = db.getModelData(directory, fileName, meshName);
		if (data == null)
			data = {};
		if (lods == null)
			Reflect.deleteField(data, h3d.prim.ModelDatabase.GENERATED_LODS);
		else
			Reflect.setField(data, h3d.prim.ModelDatabase.GENERATED_LODS, lods);
		if (lods == null || lods.length == 0)
			Reflect.deleteField(data, h3d.prim.ModelDatabase.LOD_CONFIG);
		db.saveModelData(directory, fileName, meshName, data);
	}

	function reloadModel() {
		getFileSystem().removePathFromCache(path);
		forgetModelCache(model.scene);
		model.reloadConvertedModel(meshName, lodConfig);
	}

	function forgetModelCache( scene : hide.comp.Scene ) {
		var loader = Std.downcast(hxd.res.Loader.currentInstance, hide.Ide.CustomLoader);
		if (loader != null) {
			var key = @:privateAccess loader.getKey(path);
			var res = Std.downcast(@:privateAccess scene.engine.resCache.get(key), hxd.res.Resource);
			if (res != null) {
				res.entry.unwatch(scene.engine.id);
				@:privateAccess scene.engine.resCache.remove(key);
			}
		}
		@:privateAccess scene.hmdCache.remove(ide.getPath(path));
	}

	static function roundDecimation( d : Float ) {
		return Math.round(d * 10000) / 10000;
	}

	function addLod() {
		var last = lods[lods.length - 1]?.decimation ?? 0.;
		var lod = { decimation : roundDecimation((1 + last) / 2), lockBorder : false, outdated : true };
		lods.push(lod);
		refreshList();
		requestPreview(lod);
	}

	function removeLod( lod : LodEntry ) {
		var previewed = lods[previewIndex - 1];
		lods.remove(lod);
		lod.result?.prim.dispose();
		refreshList();
		preview(previewIndex == BY_SCREEN_SIZE ? BY_SCREEN_SIZE : lods.indexOf(previewed) + 1);
	}

	function refreshList() {
		resultLabels.clear();
		list.refresh();
		for (i in 0...lods.length)
			list.toggleItem(i, true);
	}
}

class LodPreview extends h3d.prim.MeshPrimitive {

	public var triangles(default, null) = 0;
	var vertices : hxd.FloatBuffer;
	var vertexFormat : hxd.BufferFormat;
	var materialIndexes : Array<Array<Int>>;
	var starts : Array<Int> = [];
	var bounds : h3d.col.Bounds;
	var curMaterial = -1;

	public function new( vertices : hxd.FloatBuffer, format : hxd.BufferFormat, materialIndexes : Array<Array<Int>>, bounds : h3d.col.Bounds ) {
		this.vertices = vertices;
		this.vertexFormat = format;
		this.materialIndexes = materialIndexes;
		this.bounds = bounds;
		var pos = 0;
		for (l in materialIndexes) {
			starts.push(pos);
			pos += l.length;
		}
		triangles = Std.int(pos / 3);
	}

	override function triCount() {
		return triangles;
	}

	override function vertexCount() {
		return Std.int(vertices.length / vertexFormat.stride);
	}

	override function getBounds() {
		return bounds;
	}

	override function alloc( engine : h3d.Engine ) {
		dispose();
		buffer = h3d.Buffer.ofFloats(vertices, vertexFormat);
		var count = triangles * 3;
		var is32 = vertexCount() > 0x10000;
		indexes = new h3d.Indexes(count, is32);
		var bytes = haxe.io.Bytes.alloc(count * (is32 ? 4 : 2));
		var w = 0;
		for (l in materialIndexes)
			for (i in l) {
				if (is32)
					bytes.setInt32(w++ << 2, i);
				else
					bytes.setUInt16(w++ << 1, i);
			}
		if (count > 0)
			engine.driver.uploadBufferBytes(indexes, 0, count, bytes, 0);
	}

	override function selectMaterial( material : Int, lod : Int ) {
		curMaterial = material;
	}

	override function getMaterialIndexStart( material : Int, lod : Int = 0 ) : Int {
		return starts[material];
	}

	override function getMaterialIndexCount( material : Int, lod : Int = 0 ) : Int {
		return materialIndexes[material].length;
	}

	override function render( engine : h3d.Engine ) {
		if (indexes == null || indexes.isDisposed())
			alloc(engine);
		var material = curMaterial;
		curMaterial = -1;
		if (material < 0) {
			engine.renderIndexed(buffer, indexes);
			return;
		}
		var count = getMaterialIndexCount(material);
		if (count > 0)
			engine.renderIndexed(buffer, indexes, Std.int(starts[material] / 3), Std.int(count / 3));
	}
}
