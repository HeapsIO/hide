package hide.view;
import hrt.prefab.l3d.Instance;
import hide.tools.CameraController.CamController;
using Lambda;

import hxd.Math;
import hxd.Key as K;

import hrt.prefab.Prefab as PrefabElement;
import hrt.prefab.Object3D;
import hide.comp.cdb.DataFiles;



class FiltersPopup extends hide.comp.Popup {
	var editor:Prefab;
	public function new(?parent:Element, editor:Prefab, filters:Map<String, Bool>, type:String) {
		super(parent);
		this.editor = editor;
		element.addClass("settings-popup");
		element.css("max-width", "300px");

		var form_div = new Element("<div>").addClass("form-grid").appendTo(element);

		{
			for (typeid in filters.keys()) {
				var on = filters[typeid];
				var input = new Element('<input type="checkbox" id="$typeid" value="$typeid"/>');
				if (on)
					input.get(0).toggleAttribute("checked", true);

				input.change((e) -> {
					@:privateAccess editor.sceneFiltersChanged();
					var on = !filters[typeid];
					filters.set(typeid, on);

					switch (type) {
						case "Graphics":
							@:privateAccess editor.applyGraphicsFilter(typeid, on);
						case "Scene":
							@:privateAccess editor.applySceneFilter(typeid, on);
					}
				});
				form_div.append(input);
				var nameCap = typeid.substr(0, 1).toUpperCase() + typeid.substr(1);
				form_div.append(new Element('<label for="$typeid" class="left">$nameCap</label>'));
			}
		}
	}
}
@:access(hide.view.Prefab)
class PrefabSceneEditor extends hide.comp.SceneEditor {
	var parent : Prefab;

	public function new(view) {
		super(view);
		parent = cast view;
		this.localTransform = false; // TODO: Expose option
	}

	override function update(dt) {
		super.update(dt);
		parent.onUpdate(dt);
	}


	override function applySceneStyle(p:PrefabElement) {
		parent.applySceneStyle(p);
	}

	override function onPrefabChange(p: PrefabElement, ?pname: String) {
		super.onPrefabChange(p, pname);
		parent.onPrefabChange(p, pname);
	}

	override function getNewContextMenu(current: PrefabElement, ?onMake: PrefabElement->Void=null, ?groupByType = true ) {
		var newItems = super.getNewContextMenu(current, onMake, groupByType);
		var recents = getNewRecentContextMenu(current, onMake);

		function setup(p : PrefabElement) {
			autoName(p);
			haxe.Timer.delay(() -> addElements([p]), 0);
		}

		function addNewInstances() {
			var items = new Array<hrt.ui.HuiMenu.MenuItem>();
			for(type in DataFiles.getAvailableTypes() ) {
				var typeId = DataFiles.getTypeName(type);
				var label = typeId.charAt(0).toUpperCase() + typeId.substr(1);

				var refCols = Instance.findRefColumns(type);
				var refSheet = refCols == null ? null : type.base.getSheet(refCols.sheet);
				var idCol = refCols == null ? null : Instance.findIDColumn(refSheet);

				function make(name) {
					var p = new Instance(current == null ? sceneData : current, null);
					p.name = name;
					p.props = hrt.prefab.Prefab.makeCdbProps(p, view.state.path, type);
					setup(p);
					if(onMake != null)
						onMake(p);
					return p;
				}

				if(idCol != null && refSheet.props.dataFiles == null ) {
					var kindItems = new Array<hrt.ui.HuiMenu.MenuItem>();
					for(line in refSheet.lines) {
						var kind : String = Reflect.getProperty(line, idCol.name);
						kindItems.push({
							label : kind,
							click : function() {
								var p = make(kind.charAt(0).toLowerCase() + kind.substr(1));
								var obj : Dynamic = p.props;
								for( c in refCols.cols ) {
									if( c == refCols.cols[refCols.cols.length-1] )
										Reflect.setField(obj, c.name, kind);
									else {
										var s = Reflect.field(obj,c.name);
										if( s == null ) {
											s = {};
											Reflect.setField(obj, c.name, s);
										}
										obj = s;
									}
								}
							}
						});
					}
					items.unshift({
						label : label,
						menu: kindItems
					});
				}
				else {
					items.push({
						label : label,
						click : make.bind(typeId)
					});
				}
			}
			newItems.unshift({
				label : "Instance",
				menu: items
			});
		};
		addNewInstances();
		newItems.unshift({
			label : "Recents",
			menu : recents,
		});


		var shaders = newItems.find(i -> i.label == "Shader");
		if (shaders != null) {
			//newItems.push({label: null, isSeparator: true});
			//newItems.remove(shaders);
			//splitMenu(newItems, "Shader", shaders.menu);
		}

		return newItems;
	}

	override function getAvailableTags() {
		return cast ide.currentConfig.get("sceneeditor.tags");
	}
}

@:keep
@:build(hide.tools.EditorState.build())
class Prefab extends hide.view.FileView {

	public var sceneEditor : PrefabSceneEditor;
	var data : hrt.prefab.Prefab;

	var toggles : Array<hide.html.comp.Button> = [];

	var layerToolbar : hide.comp.Toolbar;
	var layerButtons : Map<PrefabElement, hide.comp.Toolbar.ToolToggle>;

	var partition : js.html.Element;
	var treeColumn : js.html.Element;
	var propsSplit : js.html.Element;

	// autoSync
	var autoSync : Bool;
	var currentVersion : Int = 0;
	var lastSyncChange : Float = 0.;
	var sceneFilters : Map<String, Bool>;
	var graphicsFilters : Map<String, Bool>;
	var viewModes : Map<String, Bool>;
	var posToolTip : h2d.Text;
	var matLibPath : String;
	var renameMatsHistory : Array<Dynamic>;

	@:state(projectState) var localTransform : Bool = false;
	@:state(projectState) var selfOnlyTransform : Bool = false;
	var localTransformToggle: hide.html.comp.Button;

	var scene(get, null):  hide.comp.Scene;
	function get_scene() return sceneEditor.scene;
	public var properties(get, null):  hide.comp.PropsEditor;
	function get_properties() return sceneEditor.properties;

	var remoteEditMode = false;

	var timeline : Timeline;


	override function new(state) {
		super(state);

		if (state.path != null) {
			var config = hide.Config.loadForFile(ide, ide.getPath(state.path));
			var matLibs : Array<Dynamic> = config.get("materialLibraries");
			if (matLibs != null) {
				for (lib in matLibs) {
					if (state.path == lib.path) {
						matLibPath = lib.path;
						renameMatsHistory = [];
						break;
					}
				}
			}
		}

		if ((state:Dynamic).remoteId != null) {
			remoteEditMode = true;
		}
	}

	function createData() {
		data = new hrt.prefab.Prefab(null, null);
	}

	var sceneReadyDelayed : Array<() -> Void> = [];

	/**
		Call a function when the sceneEditor is properly initialized
	**/
	public function delaySceneEditor(callback : () -> Void) {
		if (sceneEditor != null) {
			sceneEditor.delayReady(callback);
		}
		else {
			sceneReadyDelayed.push(callback);
		}
	}

	function createEditor() {
		sceneEditor = new PrefabSceneEditor(this);
		sceneEditor.onSceneReady = onSceneReady;
		sceneEditor.scene.onSceneGoto = (contextObject) -> {
			var obj = Std.downcast((contextObject : Dynamic), h3d.scene.Object);
			while (obj != null) {
				var p = data.find(hrt.prefab.Object3D, (p) -> p.local3d == obj);
				if (p != null)
					return () -> sceneEditor.selectElements([p]);
				obj = obj.parent;
			}
			return null;
		};
		for (callback in sceneReadyDelayed) {
			sceneEditor.delayReady(callback);
		}
		sceneReadyDelayed.empty();
	}

	override function onHide() {
		super.onHide();
		getTimeline()?.clear();
	}

	public function bindTimeline(t : Timeline) {
		t.clear();
		t.owner = this;
		t.isSeekable = false;
		t.setUnit(Timeline.Unit.Second);
		timeline = t;

		t.getTime = () -> @:privateAccess scene.s3d.ctx.time;
		t.isPaused = () -> scene.isPaused;
		t.setPaused = (v : Bool) -> scene.isPaused = v;
		t.getSpeed = () -> scene.speed;
		t.setSpeed = (v : Float) -> scene.speed = v;
		t.onSave = () -> save();
		t.onUndo = () -> undo.undo();
		t.onRedo = () -> undo.redo();
	}

	override function destroy() {
		getTimeline()?.clear();
		super.destroy();
	}

	override function onDisplay() {
		if( sceneEditor != null ) sceneEditor.dispose();
		createData();
		if (!remoteEditMode) {
			var content = sys.io.File.getContent(getPath());
			currentSign = ide.makeSignature(content);
		}

		element.html('
			<div class="flex vertical">
				<div id="prefab-toolbar"></div>

				<hide-split-container class="scene-partition" style="flex: 1; min-height: 0;">
					<div class="heaps-scene">
						<div
							class="button show-cols-btn close-btn"
							title="Show Tree & Props (${config.get("key.sceneeditor.toggleLayout")})"
						>
							<div class="icon ico ico-chevron-left"></div>
						</div>
					</div>
					<div class="tree-column" anchor="next" size="${ide.globalState.get("sceneEditor.treeWidth", 300)}">
						<div class="flex vertical">
							<div class="hide-toolbar">
								<div class="toolbar-label">
									<div class="icon ico ico-sitemap"></div>
									Scene
								</div>
								<div class="button collapse-btn" title="Collapse all">
									<div class="icon ico ico-reply-all"></div>
								</div>

								<div class="button combine-btn layout-btn" title="Toggle columns layout">
									<div class="icon ico ico-compress"></div>
								</div>
								<div class="button separate-btn layout-btn" title="Toggle columns layout">
									<div class="icon ico ico-expand"></div>
								</div>

								<div
									class="button hide-cols-btn close-btn"
									title="Hide Tree & Props (${config.get("key.sceneeditor.toggleLayout")})"
								>
									<div class="icon ico ico-chevron-right"></div>
								</div>
							</div>
							<div class="hide-scenetree"></div>

							<div class="render-props-edition">
								<div class="hide-toolbar">
									<div class="toolbar-label">
										<div class="icon ico ico-sun-o"></div>
										Render props
									</div>
								</div>
								<div class="hide-scenetree"></div>
							</div>
						</div>
					</div>

					<hide-split-container
						class="props-split"
						direction="vertical"
						anchor="next"
						size="${ide.globalState.get("sceneEditor.propsWidth", 320)}"
						style="--min-panel-size: 320px"
					>
						<div class="props-column">
							<div class="hide-toolbar">
								<div class="toolbar-label">
									<div class="icon ico ico-sitemap"></div>
									Properties
								</div>
							</div>
								<div class="hide-scroll"></div>
						</div>
					</hide-split-container>
				</hide-split-container>
			</div>
		');

		layerToolbar = new hide.comp.Toolbar(null,element.find(".layer-buttons"));
		currentVersion = undo.currentID;

		createEditor();
		element.find(".hide-scenetree").first().append(sceneEditor.sceneTree.element);
		element.find(".render-props-edition").find('.hide-scenetree').append(sceneEditor.renderPropsTree.element);
		element.find(".hide-scroll").first().append(properties.element);
		element.find(".heaps-scene").first().prepend(scene.element);

		var root = element.get(0);
		partition = root.querySelector(".scene-partition");
		treeColumn = root.querySelector(".tree-column");
		propsSplit = root.querySelector(".props-split");

		partition.addEventListener("split-resize", (_) -> {
			if( treeColumn.parentElement == partition )
				ide.globalState.set("sceneEditor.treeWidth", treeColumn.offsetWidth);
			ide.globalState.set("sceneEditor.propsWidth", propsSplit.offsetWidth);
		});
		propsSplit.addEventListener("split-resize", (_) -> ide.globalState.set("sceneEditor.treeHeight", treeColumn.offsetHeight));

		sceneEditor.sceneTree.element.addClass("small");
		sceneEditor.renderPropsTree.element.addClass("small");

		refreshColLayout();
		element.find(".combine-btn").first().click((_) -> setCombine(true));
		element.find(".separate-btn").first().click((_) -> setCombine(false));

		element.find(".show-cols-btn").first().click(showColumns);
		element.find(".hide-cols-btn").first().click(hideColumns);

		element.find(".collapse-btn").click(function(e) {
			sceneEditor.collapseTree();
		});

		var rpEditionvisible = Ide.inst.currentConfig.get("sceneeditor.renderprops.edit", false);
		setRenderPropsEditionVisibility(rpEditionvisible);

		keys.register("sceneeditor.toggleLayout", () -> {
			if( propsSplit.hidden )
				showColumns();
			else
				hideColumns();
		});

		refreshSceneFilters();
		refreshGraphicsFilters();
		refreshViewModes();
	}

	override function onBeforeClose() {
		if(Ide.inst.currentConfig.get("hide.autoSavePrefab"))
			this.save();

		return super.onBeforeClose();
	}

	function refreshColLayout() {
		setCombine(ide.globalState.get("sceneEditor.colsCombined", false));

		if( ide.globalState.get("sceneEditor.colsVisible", true) )
			showColumns();
		else
			hideColumns();
	}

	override function onActivate() {
		super.onActivate();
		if( element == null )
			return;
		if( sceneEditor != null )
			refreshColLayout();
		refreshToggles();

		setRenderPropsEditionVisibility(Ide.inst.currentConfig.get("sceneeditor.renderprops.edit", false));

		for (t in ide.getViews(Timeline))
			bindTimeline(t);
	}

	function getTimeline() {
		return timeline?.owner == this ? timeline : null;
	}

	/**
		Syncs the toggles with their saved value, `force` calls their callback even when unchanged.
	**/
	function refreshToggles(force = false) {
		for (b in toggles) {
			var v : Bool = ide.currentConfig.get("sceneeditor." + b.id, false);
			if (force || b.hasAttribute("checked") != v) {
				b.toggleAttribute("checked", v);
				b.oncheck(null, v);
			}
		}
	}

	public function hideColumns(?_ : Dynamic) {
		setColumnsVisible(false);
	}

	public function showColumns(?_ : Dynamic) {
		setColumnsVisible(true);
	}

	function setColumnsVisible(visible : Bool) {
		treeColumn.hidden = !visible;
		propsSplit.hidden = !visible;
		element.get(0).querySelector(".show-cols-btn").style.display = visible ? "none" : "";
		ide.globalState.set("sceneEditor.colsVisible", visible);
		@:privateAccess if( scene.window != null) scene.window.checkResize();
	}

	/**
		Moves the tree above the properties (`val`) or back to its own column. The properties column keeps its width.
	**/
	function setCombine(val) {
		var root = element.get(0);
		if( val ) {
			treeColumn.setAttribute("anchor", "previous");
			treeColumn.setAttribute("size", "" + ide.globalState.get("sceneEditor.treeHeight", 300));
			propsSplit.moveBefore(treeColumn, propsSplit.firstElementChild);
		} else {
			treeColumn.setAttribute("anchor", "next");
			treeColumn.setAttribute("size", "" + ide.globalState.get("sceneEditor.treeWidth", 300));
			partition.moveBefore(treeColumn, propsSplit);
		}
		root.querySelector(".combine-btn").style.display = val ? "none" : "";
		root.querySelector(".separate-btn").style.display = val ? "" : "none";
		ide.globalState.set("sceneEditor.colsCombined", val);
		@:privateAccess if( scene.window != null) scene.window.checkResize();
	}

	public function onSceneReady() {
		if (state.path != null) {
			data = hxd.res.Loader.currentInstance.load(state.path).toPrefab().loadBypassCache();
		}
		sceneEditor.setPrefab(cast data);

		refreshSceneFilters();
		refreshGraphicsFilters();
		refreshViewModes();
		var gizmo = @:privateAccess sceneEditor.gizmo;

		function popup(open : hide.Element -> hide.comp.Popup) {
			var p : hide.comp.Popup = null;
			return (e : js.html.Event) -> {
				// Clicks inside the popup bubble to the button
				if (p != null)
					return;
				p = open(new hide.Element(cast e.currentTarget));
				p.onClose = () -> p = null;
			};
		}

		var renderer = Std.downcast(@:privateAccess scene.s3d.renderer, h3d.scene.pbr.Renderer);
		hide.html.Html.build(element.find("#prefab-toolbar").get(0),
			<hide-toolbar>
				<hide-group>
					<hide-button id="selectionMode" title="Gizmo selection Mode" onclick={gizmo.selectionMode} icon={HideRes.icon.selection}/>
					<hide-button id="translationMode" title="Gizmo translation Mode" onclick={gizmo.translationMode} icon={HideRes.icon.translation}/>
					<hide-button id="rotationMode" title="Gizmo rotation Mode" onclick={gizmo.rotationMode} icon={HideRes.icon.rotation}/>
					<hide-button id="scalingMode" title="Gizmo scaling Mode" onclick={gizmo.scalingMode} icon={HideRes.icon.scale}/>
				</hide-group>

				<hide-group>
					<hide-button title="Perspective camera" onclick={() -> resetCamera(false)} icon={HideRes.icon.camera}/>
					<hide-button title="Camera Settings" onmenu={popup((e) -> new hide.comp.CameraControllerEditor(sceneEditor, e))} icon={HideRes.icon.settings}/>
					<hide-button title="Top camera" onclick={() -> resetCamera(true)}><hide-icon icon={HideRes.icon.camera} style="transform: rotateZ(90deg)"/></hide-button>
				</hide-group>

				<hide-button id="snapToGroundToggle" title="Snap to ground" oncheck={(_, v) -> sceneEditor.snapToGround = v} icon={HideRes.icon.snap_to_ground}></hide-button>


				<hide-group>
					<hide-button id="toggleSnap" title="Snap Toggle" oncheck={(_, v) -> { sceneEditor.snapToggle = v; sceneEditor.updateGrid(); }} icon={HideRes.icon.grid_snap}/>
					<hide-button class="small-dropdown" onmenu={popup((e) -> new hide.comp.SceneEditor.SnapSettingsPopup(e, sceneEditor))}></hide-button>
				</hide-group>

				<hide-group>
					<hide-button id="localTransformsToggle" title="Local transforms" oncheck={(_, v) -> localTransform = v}></hide-button>
					<hide-button class="small-dropdown" onmenu={(e) -> transformMenu(cast e.currentTarget)}></hide-button>
				</hide-group>

				<hide-button id="ruler" title="Ruler mode" oncheck={(_, v) -> sceneEditor.toggleRuler(v)} icon={HideRes.icon.ruler}/>

				<hide-group>
					<hide-button id="showViewportOverlays" title="Viewport Overlays" oncheck={(_, _) -> sceneEditor.updateViewportOverlays()} icon={HideRes.icon.visibility}/>
					<hide-button class="small-dropdown" onmenu={popup((e) -> new hide.comp.SceneEditor.ViewportOverlaysPopup(e, sceneEditor))}></hide-button>
				</hide-group>



				<hide-group>
					<hide-button class="dropdown" onmenu={popup((e) -> new hide.comp.SceneEditor.ViewModePopup(e, renderer, sceneEditor))} label="View Modes"/>
					<hide-button class="dropdown" onmenu={popup((e) -> new FiltersPopup(e, this, graphicsFilters, "Graphics"))} label="Graphics filters"/>
					<hide-button class="dropdown" onmenu={popup((e) -> new FiltersPopup(e, this, sceneFilters, "Scene"))} label="Scene filters"/>
					<hide-button class="dropdown" onmenu={popup((e) -> new hide.comp.SceneEditor.RenderPropsPopup(e, this, sceneEditor, true))} label="Render props"/>
				</hide-group>
				<hide-button title="Help" onmenu={popup((e) -> new hide.comp.SceneEditor.HelpPopup(e, sceneEditor))} icon={HideRes.icon.question_mark}/>
			</hide-toolbar>
		);

		localTransformToggle = localTransformsToggle;

		toggles = [snapToGroundToggle, toggleSnap, showViewportOverlays];
		for (b in toggles) {
			var onCheck = b.oncheck;
			b.oncheck = (e, v) -> {
				ide.projectUserConfig.set("sceneeditor." + b.id, v);
				onCheck(e, v);
			};
		}
		refreshToggles(true);

		for (b in [selectionMode, translationMode, rotationMode, scalingMode, toggleSnap, localTransformsToggle, ruler]) {
			var key = config.get("key.sceneeditor." + b.id);
			if (key == null)
				continue;
			b.title += ' ($key)';
			if (b.oncheck != null)
				keys.register("sceneeditor." + b.id, () -> b.click());
		}

		posToolTip = new h2d.Text(hxd.res.DefaultFont.get(), scene.s2d);
		posToolTip.dropShadow = { dx : 1, dy : 1, color : 0, alpha : 0.5 };


		var onSetGizmoMode = function(mode: hrt.tools.Gizmo.EditMode) {
			selectionMode.toggleAttribute("checked", mode == Selection);
			translationMode.toggleAttribute("checked", mode == Translation);
			rotationMode.toggleAttribute("checked", mode == Rotation);
			scalingMode.toggleAttribute("checked", mode == Scale);
		};

		gizmo.onChangeMode = onSetGizmoMode;
		onSetGizmoMode(gizmo.mode);

		initGraphicsFilters();

		initSceneFilters();
		sceneEditor.onRefresh = () -> {
			initGraphicsFilters();
			initSceneFilters();
		}

	}

	function transformMenu(e: js.html.Element) {
		hide.comp.ContextMenu.createDropdown(
			e, [
				{checked: selfOnlyTransform, click: () -> selfOnlyTransform = !selfOnlyTransform, label:"Keep Child Transforms", tooltip: "Transforming an object via the gizmo will keep its children in place. Doesn't work for objects that have", stayOpen: true}
			]
		);
	}

	function resetCamera( top : Bool ) {
		var targetPt = new h3d.col.Point(0, 0, 0);
		if(sceneEditor.selectedPrefabs.length > 0) {
			targetPt = sceneEditor.selectedPrefabs[0].findFirstLocal3d().getAbsPos().getPosition().toPoint();
		}
		if(top)
			sceneEditor.cameraController.set(200, Math.PI/2, 0.001, targetPt);
		else
			sceneEditor.cameraController.set(200, -4.7, 0.8, targetPt);
		sceneEditor.cameraController.toTarget();
	}

	override function getDefaultContent() {
		@:privateAccess return haxe.io.Bytes.ofString(ide.toJSON(new hrt.prefab.Prefab(null, null).serialize()));
	}

	override function canSave() {
		return data != null;
	}

	public static function cleanupPrefabCdb(prefab: hrt.prefab.Prefab, optionalBackup: hide.comp.cdb.Editor.OptionalBackup) {
		var cdbType = prefab.getCdbType();

		if (cdbType != null) {
			var db = hide.Ide.inst.database;
			var sheet = db.getSheet(cdbType);
			hide.comp.cdb.Editor.cleanupOptionalLines([prefab.props], sheet, optionalBackup);
		}

		for (child in prefab.children) {
			cleanupPrefabCdb(child, optionalBackup);
		}
	}

	override function save() {
		if( !canSave() )
			return;

		var scene = sceneEditor?.scene;
		if (scene != null && @:privateAccess scene.errorThisFrame) {
			var error = @:privateAccess scene.currentError.title;
			if (!ide.confirm('The scene has rendering errors :\n$error\n\nThe prefab might not load in game. Save anyway?'))
				return;
		}

		if (remoteEditMode) {
			currentSign = Std.string(Std.parseInt(currentSign) + 1);
			var localVersion = currentSign;
			if (data.children.length > 1) {
				ide.quickError('Remote save failed : prefab should only have one root element (you have ${data.children.length})');
				return;
			}


			var data = data.children[0].editorDiscSerialize();


			@:privateAccess hide.view.RemoteConsoleView.rcmd?.sendCommand("remotePrefab", {kind: hrt.impl.RemoteConsole.RemotePrefabActionKind.Update, data: data, id: (state:Dynamic).remoteId}, (result: {data: String}) -> {
				if (result?.data == "ok") {
					if (localVersion == currentSign) {
						modified = false;
					}
				}
			});

			return;
		}

		// Save render props
		sceneEditor.saveRenderProps();

		var backup = [];
		cleanupPrefabCdb(data, backup);

		@:privateAccess var content = ide.toJSON(data.editorDiscSerialize());

		hide.comp.cdb.Editor.restoreOptionals(backup);

		var newSign = ide.makeSignature(content);
		if(newSign != currentSign)
			haxe.Timer.delay(saveBackup.bind(content), 0);
		currentSign = newSign;
		sys.io.File.saveContent(getPath(), content);
		super.save();

		// if (renameMatsHistory != null) {
		// 	for (entry in renameMatsHistory)
		// 		saveMatLibsRenames(entry.previousName, entry.newName, entry.prefab);

		// 	renameMatsHistory = [];
		// }
	}
	function saveMatLibsRenames(oldName : String, newName : String, prefab : hrt.prefab.Prefab) {
		function renameContent(content:Dynamic) {
			var visited = new Array<Dynamic>();

			function renamePath(p: String) {
				if( p == null )
					return null;

				var pos = p.indexOf(oldName);
				if (pos < 0)
					return p;

				if( p == newName )
					return p;

				if ((pos == 0 || p.charAt(pos -1) == '/') && (pos + oldName.length >= p.length || p.charAt(pos + oldName.length) == '/'))
					p = StringTools.replace(p, oldName, newName);

				return p;
			}

			function renameObj(obj:Dynamic) : Dynamic {
				switch( Type.typeof(obj) ) {
					case TObject:
						if( visited.indexOf(obj) >= 0 ) return null;
						visited.push(obj);
						if (Reflect.hasField(obj, "__ref") && Reflect.getProperty(obj, "__ref") != matLibPath)
							return null;
						for( f in Reflect.fields(obj) ) {
							var v : Dynamic = Reflect.field(obj, f);
							v = renameObj(v);
							if( v != null ) Reflect.setField(obj, f, v);
						}
					case TClass(Array):
						if( visited.indexOf(obj) >= 0 ) return null;
						visited.push(obj);
						var arr : Array<Dynamic> = obj;
						for( i in 0...arr.length ) {
							var v : Dynamic = arr[i];
							v = renameObj(v);
							if( v != null ) arr[i] = v;
						}
					case TClass(String):
						return renamePath(obj);

					default:
				}

				return null;
			}

			for( f in Reflect.fields(content) ) {
				var v = renameObj(Reflect.field(content,f));
				if( v != null ) Reflect.setField(content,f,v);
			}
		}

		ide.filterProps(function(content:Dynamic, path: String) {
			renameContent(content);
			return true;
		});
	}

	function onUpdate(dt:Float) {
		getTimeline()?.update();

		if(K.isDown(K.ALT)) {
			posToolTip.visible = true;
			var proj = sceneEditor.screenToGround(scene.s2d.mouseX, scene.s2d.mouseY);
			posToolTip.text = proj != null ? '${Math.fmt(proj.x)}, ${Math.fmt(proj.y)}, ${Math.fmt(proj.z)}' : '???';
			posToolTip.setPosition(scene.s2d.mouseX, scene.s2d.mouseY - 12);
		}
		else {
			posToolTip.visible = false;
		}

		{
			sceneEditor.localTransform = localTransform;
			localTransformToggle.icon = localTransform ? HideRes.icon.cube.entry.path : HideRes.icon.prefab.object3d.entry.path;

			sceneEditor.selfOnlyTransform = selfOnlyTransform;
		}

		// if( autoSync && (currentVersion != undo.currentID || lastSyncChange != properties.lastChange) ) {
		// 	save();
		// 	lastSyncChange = properties.lastChange;
		// 	currentVersion = undo.currentID;
		// }

	}

	function onRefresh() {
	}

	function applyGraphicsFilter(typeid: String, enable: Bool) {
		fileState.set("graphicsFilters/" + typeid, enable);

		var r : h3d.scene.Renderer = scene.s3d.renderer;
		var all = data.findAll(hrt.prefab.Object3D, true);
		for (obj in all) {
			if (obj.getDisplayFilters().contains(typeid)) {
				obj.updateInstance();
			}
		}

		switch (typeid)
		{
		case "shadows":
			r.shadows = enable;
		default:
		}
	}

	function applySceneFilter(typeid: String, visible: Bool) {
		fileState.set("sceneFilters/" + typeid, visible);
		if (data == null)
			return;
		var all = [];
		if (typeid != 'light')
			all = data.findAll(hrt.prefab.Prefab, true);
		else
			all = data.flatten(hrt.prefab.Prefab);

		var tag = StringTools.replace(typeid, "tag:", "");
		tag = tag != typeid ? tag : null;
		for(p in all) {
			if(p.type == typeid || p.getCdbType() == typeid || (tag != null && (p.props:Dynamic)?.tag == tag)) {
				sceneEditor.applySceneStyle(p);
				sceneEditor.refreshTreeStyle(p, All);
			}
		}
	}

	function refreshSceneFilters() {
		var filters : Array<String> = ide.currentConfig.get("sceneeditor.filterTypes");
		filters = filters.copy();
		for(sheet in DataFiles.getAvailableTypes()) {
			filters.push(DataFiles.getTypeName(sheet));
		}
		sceneFilters = new Map();
		for(f in filters) {
			sceneFilters.set(f, fileState.get("sceneFilters/" + f) != false);
		}
	}

	override function getPath() {
		if (state.path == null)
			return null;
		return ide.getPath(state.path);
	}

	override function getTitle() {
		var name = "Prefab Editor";
		if (state.path != null) {
			var parts = state.path.split("/");
			if( parts[parts.length - 1] == "" ) parts.pop(); // directory
			while( parts.length > 2 ) parts.shift();
			name = parts.join(" / ");
		}
		else if (remoteEditMode) {
			name = "Remote Prefab Editor";
		}
		return name+(modified?" *":"");
	}

	function initGraphicsFilters() {
		for (typeid in graphicsFilters.keys())
		{
			applyGraphicsFilter(typeid, graphicsFilters.get(typeid));
		}
	}

	public static function getRemoteView(remoteId: String) : hide.view.Prefab {
		var ide = hide.Ide.inst;
		return ide.getViews(hide.view.Prefab).find((v) -> (v.state:Dynamic).remoteId == remoteId);
	}

	function initSceneFilters() {
		for (typeid in sceneFilters.keys())
		{
			applySceneFilter(typeid, sceneFilters.get(typeid));
		}
	}

	function refreshGraphicsFilters() {
		var filters : Array<String> = ["shadows"];
		var all = data.findAll(hrt.prefab.Object3D, true);
		for (obj in all) {
			var objFilters = obj.getDisplayFilters();
			for (f in filters) {
				objFilters.remove(f);
			}
			filters = filters.concat(objFilters);
		}
		filters = filters.copy();
		graphicsFilters = new Map();
		for(f in filters) {
			graphicsFilters.set(f, fileState.get("graphicsFilters/" + f) != false);
		}
	}

	function refreshViewModes() {
		var filters : Array<String> = ["LIT", "Full", "Albedo", "Normal", "Roughness", "Metalness", "Emissive", "AO", "Shadows", "Performance", "Velocity"];
		viewModes = new Map();
		for(f in filters) {
			viewModes.set(f, false);
		}
	}

	function filtersToMenuItem(filters : Map<String, Bool>, type : String) : Array<hrt.ui.HuiMenu.MenuItem> {
		var content : Array<hrt.ui.HuiMenu.MenuItem> = [];
		var initDone = false;
		for(typeid in filters.keys()) {
			if ( type == "View" ) {
				content.push({label : typeid, click : function() {
					var r = Std.downcast(scene.s3d.renderer, h3d.scene.pbr.Renderer);
					if ( r == null )
						return;
					var slides = @:privateAccess r.slides;
					if ( slides == null )
						return;
					switch(typeid) {
						case "LIT":
							r.displayMode = Pbr;
						case "Full":
							r.displayMode = Debug;
							slides.shader.mode = Full;
						case "Albedo":
							r.displayMode = Debug;
							slides.shader.mode = Albedo;
						case "Normal":
							r.displayMode = Debug;
							slides.shader.mode = Normal;
						case "Roughness":
							r.displayMode = Debug;
							slides.shader.mode = Roughness;
						case "Metalness":
							r.displayMode = Debug;
							slides.shader.mode = Metalness;
						case "Emissive":
							r.displayMode = Debug;
							slides.shader.mode = Emissive;
						case "AO":
							r.displayMode = Debug;
							slides.shader.mode = AO;
						case "Shadows":
							r.displayMode = Debug;
							slides.shader.mode = Shadow;
						case "Performance":
							r.displayMode = Performance;
						case "Velocity":
							r.displayMode = Performance;
						default:
					}
				}
				});
			} else {
				content.push({label : typeid, checked : filters[typeid], click : function() {
					var on = !filters[typeid];
					filters.set(typeid, on);
				if(initDone)
					switch (type){
						case "Graphics":
							applyGraphicsFilter(typeid, on);
						case "Scene":
							applySceneFilter(typeid, on);
					}

				content.find(function(item) return item.label == typeid).checked = on;
				}});
			}
		}
		initDone = true;
		return content;
	}

	function onPrefabChange(p: PrefabElement, ?pname: String) {

	}

	function applySceneStyle(p: PrefabElement) {
		if( p != null && p.parent == null && p.shared.parentPrefab == null) {
			sceneEditor.updateGrid();
			return;
		}

		var color = getDisplayColor(p);
		if(color != null){
			color = (color & 0xffffff) | 0xa0000000;
			var box = p.to(hrt.prefab.l3d.Box);
			if(box != null) {
				box.setColor(color);
			}
			var poly = p.to(hrt.prefab.l3d.Polygon);
			if(poly != null) {
				poly.setColor(color);
			}
		}

		var obj3d = p.to(Object3D);
		if(obj3d != null && obj3d.local3d != null) {
			// Apply scene filters visibility first
			var ref = Std.downcast(p, hrt.prefab.Reference);
			if (!obj3d.visible || (sceneFilters.get(p.type) == false || (ref?.refInstance != null && sceneFilters.get(ref.refInstance.type) == false))) {
				obj3d.local3d.visible = false;
				return;
			}

			// Apply
			if (sceneEditor.isHidden(obj3d)) {
				obj3d.local3d.visible = false;
				return;
			}

			var cdbType = p.getCdbType();
			if(cdbType != null && sceneFilters.get(cdbType) == false) {
				obj3d.local3d.visible = false;
				return;
			}

			if ((p.props:Dynamic)?.tag != null) {
				obj3d.local3d.visible = sceneFilters.get('tag:${(p.props:Dynamic).tag}') != false;
				return;
			}

			obj3d.local3d.visible = true;
		}
	}

	public function setRenderPropsEditionVisibility(visible : Bool) {
		var renderPropsEditionEl = this.element.find('.render-props-edition');

		if (!visible) {
			renderPropsEditionEl.css({ display : 'none' });
			return;
		}

		renderPropsEditionEl.css({ display : 'block' });
	}

	function getDisplayColor(p: PrefabElement) : Null<Int> {
		var typeId = p.getCdbType();
		if(typeId != null) {
			var colors = ide.currentConfig.get("sceneeditor.colors");
			var color = Reflect.field(colors, typeId);
			if(color != null) {
				return Std.parseInt("0x"+color.substr(1)) | 0xff000000;
			}
		}
		return null;
	}

	function sceneFiltersChanged() {}

	static var _ = Extension.registerExtension(Prefab, ["prefab"], { icon : "sitemap", createNew : "Prefab", name: "Prefab" });
	static var _1 = Extension.registerExtension(Prefab, ["l3d"], { icon : "sitemap", name: "Prefab" });
	static var _2 = Extension.registerExtension(Prefab, ["matlib"], { icon : "sitemap", createNew: "Material Library", name: "Material Library" });
	static var _3 = Extension.registerExtension(Prefab, ["rp"], { icon : "sitemap", createNew: "Render Profile", name: "Render Profile" });

}