package hide.prefab;

#if !macro
import hrt.prefab.Prefab;
#end

class EditContext {
	#if !macro

	#if editor

	public var rootPrefab : hrt.prefab.Prefab;

	var undo : hide.ui.UndoHistory;

	public function new(undo: hide.ui.UndoHistory) {
		this.undo = undo;
	}

	/**
		list of functions to call in the sceneEditor `update()`
	**/
	var updates : Array<Float->Void> = [];

	public var ide(get,never) : hide.Ide;
	public var scene : hide.comp.Scene;
	public var properties : hide.comp.PropsEditor;
	public var cleanups : Array<Void->Void>;

	function get_ide() return hide.Ide.inst;

	public function onChange(p : Prefab, propName : String) {
		p.updateInstance(propName);

		var parent = p.parent;
		while( parent != null ) {
			var pr = parent.getHideProps();
			if( pr.onChildUpdate != null ) pr.onChildUpdate(p);
			parent = parent.parent;
		}
	}

	public function getCurrentProps( p : Prefab ) : Element {
		throw "Not implemented";
		return null;
	}

	public function addUpdate( f : (dt:Float) -> Void ) {
		updates.push(f);
	}

	public function removeUpdate( f : (dt:Float) -> Void ) {
		for( f2 in updates )
			if( Reflect.compareMethods(f,f2) ) {
				updates.remove(f2);
				break;
			}
	}

	public function makeChanges( p : Prefab, f : Void -> Void ) @:privateAccess {
		var current = p.save();

		properties.undo.change(Custom(function(b) {
			var old = p.save();
			p.load(current);
			current = old;
			rebuildProperties();
			onChange(p, null);
		}));
		f();
		rebuildProperties();
		onChange(p, null);
	}

	#end



	/*public function getContext( p : Prefab ) {
		return rootContext.shared.contexts.get(p);
	}*/

	/**
		Converts screen mouse coordinates into projection into ground.
		If "forPrefab" is used, only this prefab is taken into account for ground consideration (self painting)
	**/
	public function screenToGround( x : Float, y : Float, ?forPrefab : Prefab ) : h3d.col.Point {
		throw "Not implemented";
		return null;
	}

	/**
		Similar to screenToGround but based on 3D coordinates instead of screen ones
	**/
	public function positionToGroundZ( x : Float, y : Float, ?forPrefab : Prefab ) : Float {
		throw "Not implemented";
	}

	/**
		Multi edit context this context is a child of. Rebuild requests are forwarded to it
		and queued until `flushChildRequests` is called
	**/
	public var parentContext : EditContext;
	var queuedRebuilds : Array<{ p : Prefab, sceneOnly : Bool }> = [];
	var queuedProperties = false;
	var queuedTree = false;

	/**
		Process the queued child requests. Returns a function to call after an undo/redo of
		the edit, that rebuilds the same prefabs again and processes what the undo/redo queued
	**/
	public function flushChildRequests() : Void -> Void {
		var rebuilds = queuedRebuilds;
		queuedRebuilds = [];
		for( r in rebuilds )
			rebuildPrefabImpl(r.p, r.sceneOnly);
		if( queuedTree ) {
			queuedTree = false;
			refreshTreeImpl();
		}
		if( queuedProperties ) {
			queuedProperties = false;
			rebuildPropertiesImpl();
		}
		return () -> {
			for( r in rebuilds )
				queuedRebuilds.push(r);
			flushChildRequests();
		};
	}

	/**
		Rebuild the edit window
	**/
	public function rebuildProperties() {
		if( parentContext != null ) {
			parentContext.queuedProperties = true;
			return;
		}
		rebuildPropertiesImpl();
	}

	/**
		Force rebuilding makeInstance for the given hierarchy
	**/
	public function rebuildPrefab( p : Prefab, ?sceneOnly=false) {
		if( parentContext != null ) {
			parentContext.queuedRebuilds.push({ p : p, sceneOnly : sceneOnly });
			return;
		}
		rebuildPrefabImpl(p, sceneOnly);
	}

	/**
		Refresh the scene tree
	**/
	public function refreshTree() {
		if( parentContext != null ) {
			parentContext.queuedTree = true;
			return;
		}
		refreshTreeImpl();
	}

	function rebuildPropertiesImpl() {
	}

	function rebuildPrefabImpl( p : Prefab, sceneOnly : Bool ) {
	}

	function refreshTreeImpl() {
	}

	public function getNamedObjects( ?exclude : h3d.scene.Object ) {
		var out = [];

		function getJoint(path:Array<String>,j:h3d.anim.Skin.Joint) {
			path.push(j.name);
			out.push(path.join("."));
			for( j in j.subs )
				getJoint(path, j);
			path.pop();
		}

		function getRec(path:Array<String>, o:h3d.scene.Object) {
			if( o == exclude || o.name == null ) return;
			path.push(o.name);
			out.push(path.join("."));
			for( c in o )
				getRec(path, c);
			var sk = Std.downcast(o, h3d.scene.Skin);
			if( sk != null ) {
				var j = sk.getSkinData();
				for( j in j.rootJoints )
					getJoint(path, j);
			}
			path.pop();
		}

		for( o in rootPrefab.shared.root3d)
			getRec([], o);

		return out;
	}
	#end
}

#if domkit

@:access(hide.prefab.EditContext)
class HideJsEditContext2 extends hrt.prefab.EditContext2 {
	var ctx : EditContext;
	var saveKey: String;

	public function new(parent: hrt.prefab.EditContext2, ctx: EditContext) {
		super(parent);
		this.ctx = ctx;
	}

	function recordUndoImpl(cb: (isUndo:Bool) -> Void, prefabs: Null<Array<hrt.prefab.Prefab>>) {
		if (parent != null)
			throw "Side effect in a multi edit context";

		// Notify the scene editor like the old inspector does, so it can sync the references to the modified prefabs
		function notify() {
			if (prefabs != null)
				for (p in prefabs)
					ctx.scene.editor.onPrefabChange(p);
		}
		ctx.undo.change(Custom((isUndo) -> {
			cb(isUndo);
			notify();
		}));
		notify();
	}

	public function rebuildInspector() : Void {
		if (parent != null)
			return;
		js.Browser.window.requestAnimationFrame((_) -> ctx.rebuildProperties());
	}

	public function saveSetting(category: hrt.prefab.EditContext2.SettingCategory, key: String, value: Dynamic) : Void {
		if (parent != null)
			return;

		if (value == null) {
			getSettingState(category).remove(getSaveKey(category, key));
			return;
		}
		getSettingState(category).set(getSaveKey(category, key), value);
	};

	public function getSetting(category: hrt.prefab.EditContext2.SettingCategory, key: String) : Null<Dynamic> {
		return getSettingState(category).get(getSaveKey(category, key));
	};

	function getSettingState(category: hrt.prefab.EditContext2.SettingCategory) : hide.tools.EditorState {
		return switch(category) {
			case Global: ctx.ide.globalState;
			case SameKind: ctx.ide.projectState;
		};
	}

	function getSaveKey(category: hrt.prefab.EditContext2.SettingCategory, key: String) {
		var mid = switch(category) {
			case Global:
				"global";
			case SameKind:
				saveKey;
		};

		return 'inspector/$mid/$key';
	}

	public function getScene3d() : h3d.scene.Scene {
		return ctx.scene.s3d;
	}

	public function getScene2d() : h2d.Scene {
		return ctx.scene.s2d;
	}

	public function getCameraController3d():hide.tools.CameraController.CameraControllerBase {
		return ctx.scene.editor.cameraController;
	}

	public function getRootObjects3d() : Array<h3d.scene.Object> {
		return @:privateAccess ctx.rootPrefab.shared.root3d.children;
	}

	public function openFile(path:String) : Void {
		if (parent != null)
			return;
		ctx.ide.openFile(path);
	}

	public function rebuildRenderProps() {
		ctx.scene.editor.queueRefreshRenderProps();
	}

	public function rebuildPrefabImpl(prefab:Prefab) {
		ctx.scene.editor.queueRebuild(prefab);
	}

	public function rebuildPrefabInteractive(prefab: Prefab) {
		ctx.scene.editor.queueRebuild(prefab);
	}

	public function chooseFileSave(path: String, callback:(absPath: String) -> Void, allowNull: Bool = false) : Void {
		hide.Ide.inst.chooseFileSave(path, (relPath) -> {
			callback(hide.Ide.inst.getPath(relPath));
		}, allowNull);
	}

	public function rebuildTreeImpl() {
		@:privateAccess ctx.scene.editor.refreshTree(SceneTree);
	}

	public function listMaterialLibraries(path: String) : Array<{path: String, name: String}> {
		return cast ctx.scene.listMatLibraries(path);
	}

	public function listModelAnimations(path: String) : Array<String> {
		return [for( p in try ctx.scene.listAnims(path) catch(e: Dynamic) []) hide.Ide.inst.makeRelative(p)];
	}

	public function openPrefab(path: String, ?afterOpen : (api: hrt.prefab.SceneEditorAPI) -> Void) : Void {
		hide.Ide.inst.openFile(path, null, (view) -> {
			if (afterOpen != null) {
				var prefabView : hide.view.Prefab.Prefab = cast view;
				prefabView.delaySceneEditor(() -> {
					haxe.Timer.delay(() -> afterOpen(new hide.comp.SceneEditor.HideSceneEditorAPI(prefabView.sceneEditor)), 100);
				});
			}
		});
	};

	public function quickError(message: String) {
		Ide.inst.quickError(message);
	}

	public function screenToGround(sx: Float, sy: Float, ?paintOn : hrt.prefab.Prefab, ignoreTerrain: Bool = false) : h3d.Vector {
		return ctx.scene.editor.screenToGround(sx, sy, paintOn, ignoreTerrain);
	}
}

#end