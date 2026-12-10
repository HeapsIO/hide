package hrt.prefab;

typedef PrefabField = {
	var name : String;
	var hasSetter : Bool;
	var meta : PrefabMeta;
	var defaultValue : Dynamic;
	var type : Macros.PrefabFieldType;
}

typedef PrefabMeta = {
	var ?doc : String;
	var ?range_min : Float;
	var ?range_max : Float;
	var ?range_step : Float;
}

typedef PrefabInfo = {
	var prefabClass : Class<Prefab>;
	var ?extension: String;
	#if editor
	var inf : hide.prefab.HideProps;
	#end
	#if editor_hl
	// note : initialized by hide_hl.Ide.setProject
	var ?editorProps : hrt.prefab.editor.Props;
	#end
};

@:access(Prefab)
abstract ContextMake(ContextShared) from ContextShared to ContextShared {

	@:from static function fromObject3D( parent : h3d.scene.Object ) : ContextMake {
		return new ContextShared(parent, true);
	}

	@:from static function fromObject2D( parent : h2d.Object ) : ContextMake {
		return new ContextShared(parent, true);
	}
}

@:structInit
class InstantiateContext {
	public var root2d : h2d.Object = null;
	public var root3d : h3d.scene.Object = null;
}

#if (editor || editor_hl)
enum TreeChangedResult {
	Skip; /**Don't rebuild this prefab**/
	Rebuild; /** Force rebuild this prefab **/
	Notify(callback: Void -> Void); /**Call the callback once all the prefab that wanted rebuild have been rebuild. Call order betwteen multiple Notify are not guaranteed. Only one callback will be called by prefab in the tree**/
}
#end

@:allow(hide)
@:keepSub
@:autoBuild(hrt.prefab.Macros.buildPrefab())
@:build(hrt.prefab.Macros.buildPrefab())
@:prefabName("Prefab")
@:prefabIcon(hrt.ui.HuiRes.ui.icons.question_mark)
@:prefabHideInAddMenu
class Prefab {

	/**
		The registered type name for this prefab, used to identify a prefab when serializing
	**/
	public var type(get, never) : String;

	/**
		The name of the prefab in the tree view
	**/
	@:s public var name : String = "";
	public static var emptyNameReplacement = "$no_name";

	#if editor_hl
	/**
		The interactive created by the editor for this prefab, removed in editorRemoveObjects
	**/
	public var editorInteractive : h3d.scene.Interactive;
	#end

	/**
		The associated source file (an image, a 3D model, etc.) if the prefab type needs it.
	**/
	@:s public var source(default, set) : String;

	public function set_source(newSource: String) {
		return source = newSource;
	}

	/**
		The parent of the prefab in the tree view
	**/
	public var children(get, never) : haxe.ds.ReadOnlyArray<Prefab>;
	var _children : Array<Prefab> = null;

	/**
		Tells if the prefab will create an instance when calling make() or be ignored. Also apply to this prefab children.
	**/
	@:s public var enabled : Bool = true;

	/**
		Tells if the prefab will create an instance when used in an other prefab or in game. Also apply to this prefab children.
	**/
	@:s public var editorOnly : Bool = false;
	public static var ignoreEditorOnly = false;

	/**
		Tells if the prefab will create an instance when used in editor. Also apply to this prefab children.
	**/
	@:s public var inGameOnly : Bool = false;

	/**
		Prevent the prefab from being selected in Hide. Also apply to this prefab children.
	**/
	@:s public var locked : Bool = false;

	/**
		A storage for some extra properties
	**/
	@:s public var props : Any = null;

	/**
		The parent of the prefab in the tree view
	**/
	public var parent(get, never) : Prefab;
	var _parent : Prefab; // Catch invalid usages of parent in old prefabs

	/**
		Infos shared by all the prefabs in a given prefab hierarchy (but not by references)
	**/
	public var shared(default, null) : ContextShared;

	// Public API

	public function new(parent:Prefab, contextShared: ContextShared) {
		initParentShared(parent, contextShared);
	}

	function initParentShared(parent:Prefab, contextShared: ContextShared) {
		if (parent == null) {
			shared = contextShared;
			if (shared == null) {
				shared = new ContextShared(false);
			}
		}
		else
			parent.addChild(this);
	}

	function get_type() {
		var thisClass = Type.getClass(this);
		return getClassTypeName(thisClass);
	}

	inline function get_parent() : Prefab return _parent;
	inline function get_children() : Array<Prefab> return _children ?? NULL_CHILDREN;

	/**
		Instanciate this prefab. If `newContextShared` is given or if `this.shared.isInstance` is false,
		this prefab is cloned and then the clone is instanciated and returned.
		If `this.shared.isInstance` is true, this prefab is instanciated instead.
	**/
	public function make( ?sh:ContextMake ) : Prefab {
		// -- There is generated code here to properly clone the prefab if sh is set. See hrt.prefab.Macros
		if (!shouldBeInstanciated())
			return this;

		if (this.parent == null)
			shared.findCache = [];

		makeInstance();
		for (c in children)
			makeChild(c);
		postMakeInstance();

		if (this.parent == null)
			shared.findCache = null;

		return this;
	}

	function makeClone(?sh:ContextShared) : Prefab {
		if( sh == null ) {
			sh = new ContextShared(shared.currentPath);
		}
		if( !sh.isInstance ) throw "assert";
		if( sh.currentPath == null ) sh.currentPath = shared.currentPath;
		#if editor
		sh.editor ??= this.shared.editor;
		sh.scene ??= this.shared.scene;
		#end
		return this.clone(sh).make(sh);
	}

	/**
		Makes this prefab under `ctx.root2d` / `ctx.root3d` (created if null), leaving this prefab untouched.
		Allows to make() the same prefab many times without side effects, and is faster than clone().make() if the whole prefab tree support clean(), otherwise it
		falls back to doing a clone and make.
	**/
	public function instantiate( ?ctx : InstantiateContext ) : InstantiateContext {
		if (parent != null)
			throw "instantiate() must be called on a root prefab";

		ctx ??= {};
		ctx.root2d ??= new h2d.Object();
		ctx.root3d ??= new h3d.scene.Object();

		if (shared.canClean) {
			var wasInstance = shared.isInstance;
			shared.isInstance = true;
			shared.root2d = shared.current2d = ctx.root2d;
			shared.root3d = shared.current3d = ctx.root3d;

			make();
			clean();

			shared.isInstance = wasInstance;
		} else {
			make(new ContextShared(shared.currentPath, ctx.root2d, ctx.root3d));
		}

		return ctx;
	}

	/**
		Create a copy of the data this prefab and all of its children (unless `withChildren` is `false`), without calling `make()` on them.
		If `parent` is given, then `sh` will be set to `parent.shared`. If `parent` and `sh` is null, `sh` will be set to a new context shared will be created.
		The `parent` and `sh` are then given to the clone constructor.
	**/
	public function clone(?parent:Prefab = null, ?sh: ContextShared = null, withChildren : Bool = true) : Prefab {
		if (parent != null && sh != null && parent.shared != sh)
			throw "Both parent and sh are set but shared don't match";

		if (sh == null) {
			if (parent != null) {
				sh = parent.shared;
			} else {
				sh = new hrt.prefab.ContextShared(this.shared.currentPath, true);
				#if editor
				sh.editor = shared.editor;
				sh.scene = shared.scene;
				#end
			}
		}
		sh.canClean = sh.canClean && shared.canClean;

		var thisClass = Type.getClass(this);

		// We bypass the normal new function to avoid initializing the
		// serializable fields, because they will be initialized by the copy function
		var inst = Type.createEmptyInstance(thisClass);
		inst.resetInstanceVars(true);		// Macro function that init all the non serializable fields of a prefab
		inst.__newInit(parent, sh);// Macro function that contains the code of the new function

		inst.copy(this);
		if (withChildren && children.length > 0) {
			for (idx => child in children) {
				var cloneChild = child.clone(null, sh);

				inst.addChildAt(cloneChild, idx);
			}
		}

		return inst;
	}

	// Make related functions

	/**
		Create a child from this prefab. Override to filter which child should
		be created
	**/
	function makeChild(c:Prefab) : Void {
		if (shared.customMake == null) {
			c.make(shared);
		}
		else if (c.shouldBeInstanciated()) {
			shared.customMake(c);
		}
	}

	/**
		Override this function to create runtime objects from this prefab
	**/
	function makeInstance() : Void {
	}

	/**
		Called after makeInstance (and by extension postMakeInstance) has been called on all the children
	**/
	function postMakeInstance() : Void {
	}

	/**
		Allows to customize how an instance gets updated when a property name changes.
		You can also call updateInstance() in order to force whole instance synchronization against current prefab data.
	**/
	function updateInstance(?propName : String) {
	}

	/**
		Resets this prefab and its children to their state before make(), so that make() can be called again.
		Fields not marked @:s, @:c or @:persist are reset to their default value. Objects created by make() are not disposed, instead all the prefabs in this prefab tree looses all references to them.
		Object created by the prefabs can keep a reference to the prefab that created them, but they must only use that ref to read fields marked @:s, @:c and @:persist (or if they must modify their prefab, they
		must check that the prefab still reference them, for example by doing `prefab.local3d == this`).
		For that reason, it's important that these fields stay the same after a make(); clean(); make(); cycle. This can be tested with the MakeCleanTest class.
		make prefabs that properly support clean with @:prefabClean (@:prefabClean is not inherited automatically)
	**/
	public final function clean() : Void {
		resetInstanceVars(false);
		cleanChildren();

		if (parent == null) {
			shared.root2d = null;
			shared.root3d = null;
			shared.current2d = null;
			shared.current3d = null;
			shared.findCache = null;
		}
	}

	/**
		Cleans the prefabs made by this one : its children, and the prefabs it holds outside of them.
	**/
	function cleanChildren() : Void {
		for (c in children)
			c.clean();
	}

	// End of make related functions

	/**
		Updates in-place the whole prefab data and its children.
	**/
	public function reload( p : Dynamic ) {
		var prevProps = props;
		load(p);

		if( props != null && prevProps != null ) {
			// update prev props object instead of rebinding it : allow to propagate cdb changes
			var old = Reflect.fields(prevProps);
			for( k in Reflect.fields(props) ) {
				if( haxe.Json.stringify(Reflect.field(props,k)) == haxe.Json.stringify(Reflect.field(prevProps,k)) ) {
					old.remove(k);
					continue;
				}
				Reflect.setField(prevProps, k, Reflect.field(props,k));
				old.remove(k);
			}
			for( k in old )
				Reflect.deleteField(prevProps, k);
			props = prevProps;
		}

		var childData : Array<Dynamic> = p.children;
		if( childData == null || childData.length <= 0 ) {
			this._children = null;
			return;
		}
		var curChild = new Map();
		for( c in children ) {
			var cl = curChild.get(c.name);
			if( cl == null ) {
				cl = [];
				curChild.set(c.name, cl);
			}
			cl.push(c);
		}
		var newchild = [];
		for( v in childData ) {
			var name : String = v.name;
			var cl = curChild.get(name);
			var prev = null;
			if( cl != null ) {
				for( c in cl )
					if( c.type == v.type ) {
						prev = c;
						cl.remove(prev);
						break;
					}
			}
			if( prev != null ) {
				prev.reload(v);
				newchild.push(prev);
			} else {
				newchild.push(createFromDynamic(v,this));
			}
		}
		_children = newchild;
	}

	/**
		Cleanup prefab specific ressources, and call dispose on its children.
	**/
	public function dispose() {
		for (child in children) {
			child.dispose();
		}
	}

	#if !release
	/**
		The prefab data has been loaded again from its file : clears the static caches built from its previous version.
	**/
	public function clearCaches() {
	}
	#end

	public function addChild(child: Prefab) : Void {
		inline addChildAt(child, children.length);
	}

	public function addChildAt(child: Prefab, index: Int) : Void {
		handleParenting(child, child.parent, this, index);
	}

	public function removeChild(child: Prefab) : Void {
		handleParenting(child, this, null, 0);
	}

	public function remove() : Void {
		if (parent != null) {
			parent.removeChild(this);
		}
	}

	/**
		Find the first h2d.Object in this hierarchy, in either this or its parents
	**/
	public function findFirstLocal2d(followRefs: Bool = false) : h2d.Object {
		var o2d = findParent(Object2D, (p) -> p.local2d != null, true, followRefs);
		return o2d != null ? o2d.local2d : shared.root2d;
	}

	/**
		Find the first h3d.scene.Object in this hierarchy, in either this or its parents
	**/
	public function findFirstLocal3d(followRefs: Bool = false) : h3d.scene.Object {
		var current = this;
		while(current != null) {
			var o3d = Std.downcast(current, Object3D);
			if(o3d != null && o3d.local3d != null)
				return o3d.local3d;
			var next = current.parent;
			if(next == null && followRefs)
				next = current.shared.parentPrefab;
			current = next;
		}
		return shared.root3d;
	}

	/**
		Search the prefab tree for the prefab matching the given prefab class (and name, if specified).
		Throw an exception if not found. Uses getOpt() to return null instead.
	**/
	public function get<T:Prefab>( ?cl : Class<T>, ?name : String ) : T {
		var v = getOpt(cl, name);
		if( v == null )
			throw "Missing prefab " + (name == null ? Type.getClassName(cl) : (cl == null ? name : name+"(" + Type.getClassName(cl) + ")"));
		return v;
	}

	/**
		Simlar to get() but returns null if not found.
	**/
	public function getOpt<T:Prefab>( ?cl : Class<T>, ?name : String, ?followRefs : Bool ) : Null<T> {
		if( name == null || this.name == name ) {
			if (cl != null) {
				var cval = to(cl);
				if( cval != null ) return cval;
			}
			else {
				return cast this;
			}
		}
		for( c in children ) {
			var p = c.getOpt(cl, name, followRefs);
			if( p != null )
				return p;
		}
		return null;
	}

	/**
		Returns the root prefab, i.e. the first prefab that doesn't have any parent.
	**/
	public function getRoot( followRefs : Bool = false ) : Prefab {
		var root = this;

		while( root.parent != null || (followRefs && root.shared.parentPrefab != null) ) {
			if( root.parent != null )
				root = root.parent;
			else if( followRefs )
				root = root.shared.parentPrefab;
		}
		return root;
	}

	/**
		Returns all prefabs in the tree matching the specified class.
	**/
	public function flatten<T:Prefab>( ?cl : Class<T>, ?arr: Array<T> ) : Array<T> {
		if(arr == null)
			arr = [];
		if( cl == null )
			arr.push(cast this);
		else {
			var i = to(cl);
			if(i != null)
				arr.push(i);
		}
		for(c in children)
			c.flatten(cl, arr);
		return arr;
	}

	/**
		Returns all the prefab in the tree
	**/
	public function all(?arr: Array<Prefab>) : Array<Prefab> {
		return flatten(Prefab, arr != null ? arr : []);
	}

	/**
		Converts the prefab to another prefab class.
		Returns null if not of this type.
	**/
	public function to<T:Prefab>( c : Class<T> ) : Null<T> {
		return Std.downcast(this, c);
	}

	/**
		Find a the first prefab in the tree with the given class that matches the optional `filter`.
		Returns null if no matching prefab was found
	**/
	public function find<T:Prefab>(?cl: Class<T>, ?filter : T -> Bool, followRefs : Bool = false, includeDisabled: Bool = true) : Null<T> {
		if (shared.findCache != null && filter == null && followRefs && includeDisabled) {
			var prev : hrt.prefab.Prefab = shared.findCache.get(cast cl);
			if (prev != null)
				return cast prev;
			prev = findRec(cl, filter, followRefs, includeDisabled);
			shared.findCache.set(cast cl, prev);
		}
		return findRec(cl, filter, followRefs, includeDisabled);
	}

	function findRec<T:Prefab>(?cl: Class<T>, ?filter : T -> Bool, followRefs : Bool = false, includeDisabled: Bool = true) : Null<T> {
		if (!includeDisabled && !enabled)
			return null;
		var asCl = cl != null ? Std.downcast(this, cl) : cast this;
		if (asCl != null)
			if (filter == null || filter(asCl))
				return asCl;
		for( p in children ) {
			var v = p.findRec(cl, filter, followRefs);
			if( v != null ) return v;
		}
		return null;
	}

	/**
		Find all the prefabs of the given class `cl` in the tree, that matches `filter` if it is is defined.
		The result is stored in the given array `arr` if it's defined, otherwise an array is created. The final array
		is then returned.
	**/
	public function findAll<T:Prefab>(?cl: Class<T>, ?filter : T -> Bool, followRefs : Bool = false, ?arr : Array<T> ) : Array<T> {
		if( arr == null ) arr = [];
		var asCl = cl != null ? Std.downcast(this, cl) : cast this;
		if (asCl != null) {
			if (filter == null || filter(asCl))
				arr.push(asCl);
		}
		if (followRefs && this.shouldBeInstanciated()) {
			var ref = to(Reference);
			if (ref != null && ref.refInstance != null) {
				ref.refInstance.findAll(cl, filter, followRefs, arr);
			}
		}
		for( o in children )
			o.findAll(cl, filter,followRefs,arr);
		return arr;
	}

	/**
		Find the first prefab in this prefab parent chain that matches the given class `cl`, and optionally the given `filter`.
		If `includeSelf` is true, then this prefab is checked as well.
	**/
	public function findParent<T:Prefab>(?cl:Class<T> ,?filter : (p:T) -> Bool, includeSelf:Bool = false, followRefs:Bool = false) : Null<T> {
		var current = includeSelf ? this : this.parent;
		if (current == null && followRefs)
			current = this.shared.parentPrefab;

		while(current != null) {
			var asCl = cl != null ? Std.downcast(current, cl) : cast current;
			if (asCl != null) {
				if (filter == null || filter(asCl))
					return asCl;
			}
			var next = current.parent;
			if (next == null && followRefs) {
				next = current.shared.parentPrefab;
			}
			current = next;
		}
		return null;
	}

	public inline function getTag() : Null<String> {
		return (props:Dynamic)?.tag;
	}

	/**
		Iterate over this children prefab
	**/
	public inline function iterator() : Iterator<Prefab> {
		if (children != null)
			return children.iterator();
		return [].iterator();
	}


	/**
		Returns a name that will allow to disambiguate this
		prefabs from siblings with the same name
		Prefab with more than one sibling with the same name
		will have their name formated as `name-<index>` unless their index is 0.
	**/
	public function getUniqueName() {
		if (parent == null) {
			return "";
		}

		var path = name;
		var suffix = 0;
		for(i => c in parent.children) {
			if(c == this)
				break;
			else {
				var cname = c.name ?? "";
				if(cname == path)
					++suffix;
			}
		}
		if(suffix > 0)
			path += "-" + suffix;
		return path;
	}

	/**
		Returns the absolute name path for this prefab
	**/
	public function getAbsPath(unique=false, followRef : Bool = false) {
		var origParent = parent;
		var parent = parent;
		if (parent != null && followRef) {
			var ref = Std.downcast(parent.shared.parentPrefab, Reference);
			if (ref != null && ref.refInstance == parent)
				parent = ref;
		}
		if(parent == null)
			return "";
		var path = name ?? "";
		if (path == "")
			path = hrt.prefab.Prefab.emptyNameReplacement;
		if(unique) {
			path = getUniqueName();
		}
		if(parent.parent != null)
			path = parent.getAbsPath(unique) + "." + path;
		return path;
	}


	/**
		If the prefab `props` represent CDB data, returns the sheet name of it, or null.
	 **/
	 public function getCdbType() : String {
		if( props == null )
			return null;
		return Reflect.field(props, "$cdbtype");
	}

	#if castle
	public static function makeCdbProps( e : hrt.prefab.Prefab, prefabFilePath: String, type : cdb.Sheet ) {
		var props = type.getDefaults();
		Reflect.setField(props, "$cdbtype", hide.comp.cdb.DataFiles.getTypeName(type));
		if( type.idCol != null && !type.idCol.opt ) {
			if (prefabFilePath != null) {
				var id = new haxe.io.Path(prefabFilePath).file;
				id = id.charAt(0).toUpperCase() + id.substr(1);
				id += "_"+e.name;
				Reflect.setField(props, type.idCol.name, id);
			}
		}
		return props;
	}
	#end

	public function toString() : String{
		var str = type;
		if ( name != "" ) str += '($name)';
		return str;
	}

	/**
		Check if `original` prefab class is or inherits for the class `parent`.
	**/
	public static function isOfType( original : Class<Prefab>, parent : Class<Prefab> ) {
		var c : Class<Dynamic> = original;
		while( c != null ) {
			if( c == parent ) return true;
			c = Type.getSuperClass(c);
		}
		return false;
	}

	public function isLocked() {
		var p = this;
		while( p != null ) {
			if( p.locked ) return true;
			p = p.parent;
		}
		return false;
	}

	/**
		Returns the default display name for this prefab
		Required outside of -D editor for the usage of hide as library
	**/
	public function getDefaultEditorName() : String {
		if(source != null) {
			var f = new haxe.io.Path(source).file;
			f = f.split(" ")[0].split("-")[0];
			return f;
		}
		return type.split(".").pop();
	}

	// Editor API

	/**
		Called by the editor to remove the object created by this prefab tree
	**/
	function editorRemoveObjects() : Void {
		for (child in children) {
			child.editorRemoveObjects();
		}
		#if editor_hl
		editorInteractive?.remove();
		editorInteractive = null;
		#end
		editorRemoveInstanceObjects();
		dispose();
	}

	/**
		Called by the editor to remove the objects created by this prefab but not its children.
	**/
	function editorRemoveInstanceObjects() : Void {
	}

	/**
		Called by the editor on all the prefabs after any prefab has been rebuilt.
	**/
	function onEditorAnyRebuild() : Void {
	}


	/**
		Return a list of files required by this prefab to be eventually loaded. Not recursive.
	**/
	function getPreloadFiles() : Array<String> {
		return source == null ? [] : [source];
	}

	/**
		New hideKit based edit function. Return false if the edit function was not yet ported to the new system
	**/
	public function edit2(ctx: hrt.prefab.EditContext2) : Void {
	}

	/**
		Create an interactive object to the scene objects of this prefab
	**/
	public function makeInteractive() : hxd.SceneEvents.Interactive {
		return null;
	}

	/**
		Return true if an instance of this class prefab can be created as a child of the cl class prefab
	**/
	public function editorAllowParent(cl: Class<Prefab>) : Bool {
		return true;
	}

	/**
		Return true if an instance of cl can be created as a child of this prefab
	**/
	public function editorAllowChild(cl: Class<Prefab>) : Bool {
		return true;
	}

	#if (editor || editor_hl)
	/**
		Allows to customize how the prefab instance changes when selected/unselected within Hide.
		Selection of descendants is skipped if false is returned.
	**/
	public function setSelected(b : Bool ) : Bool {
		return true;
	}

	#end

	#if (editor || editor_hl)
	/**
		Called by the editor when a child of this object gets added, rebuild or removed.
	**/
	public function onEditorTreeChanged(child: Prefab) : TreeChangedResult {
		return Skip;
	}
	#end

	#if editor
	/**
		Allows to customize how the prefab object is displayed / handled within Hide
	**/
	public function getHideProps() : Null<hide.prefab.HideProps> {
		return { icon : "question-circle", name : Type.getClassName(Type.getClass(this)), hideInAddMenu: true };
	}

	/**
		If true, the editor will give this prefab a unique name when it's created or duplicated
	**/
	public function needUniqueName() : Bool {
		return false;
	}

	/**
		Called when the hide editor wants to edit this Prefab.
		Used to create the various editor interfaces
	**/
	public function edit(editContext : hide.prefab.EditContext) {
	}



	public function setEditor(sceneEditor: hide.comp.SceneEditor, scene: hide.comp.Scene) {
		shared.editor = sceneEditor;
		shared.scene = scene;

		setEditorChildren(sceneEditor, scene);
	}

	function setEditorChildren(sceneEditor: hide.comp.SceneEditor, scene: hide.comp.Scene) {
		for (c in children) {
			c.setEditorChildren(sceneEditor, scene);
		}
	}

	/**
		Returns a list of all the serializable fieds of the prefab.
	**/
	public final function getSerializableProps() : Array<PrefabField> {
		return getSerializablePropsForClass(Type.getClass(this));
	}

	#end

	// Internal

	function setSharedRec(newShared : ContextShared) {
		#if editor
		// ensure we always have a valid editor pointer even if our shared is reset
		newShared.editor = newShared.editor ?? shared?.editor;
		#end
		this.shared = newShared;
		for (c in children)
			c.setSharedRec(newShared);
	}

	/**
		Recursively copy this prefab and its children into a dynamic object, containing
		all the serializable properties and the type of the object
	**/
	function serialize() : Dynamic {
		var ser = save();

		if (children.length > 0) {
			var serChildren = [];
			for (child in children) {
				serChildren.push(child.serialize());
			}
			ser.children = serChildren;
		}

		return ser;
	}

	function locateObject( path : String ) {
		if( path == null )
			return null;
		var parts = path.split(".");
		var root = shared.root3d;
		if (root == null)
			return null;
		while( parts.length > 0 ) {
			var v = null;
			var pname = parts.shift();
			for( o in root )
				if( o.name == pname ) {
					v = o;
					break;
				}
			if( v == null ) {
				v = root.getObjectByName(pname);
				//if( v != null && v.parent != root ) v = null; ??
			}
			if( v == null ) {
				var parts2 = path.split(".");
				for( i in 0...parts.length ) parts2.pop();
				return null;
			}
			root = v;
		}
		return root;
	}

	/**
		Finds a prefab by folowing a dot separated path like this one : `parent.child.grandchild`.
		Returns null if the path is invalid or does not match any prefabs in the hierarchy
		If the path contains many prefabs with the same name, they can be disambiguated in the path with `name-index`
	**/
	public function locatePrefab(path: String) : Null<Prefab> {
		if (path == null)
			return null;
		var parts = path.split(".");
		var p = this;
		while (parts.length > 0 && p != null) {
			var name = parts.shift();
			// support name-with-dash-index
			var found = Lambda.find(p.children, o -> o.name == name);
			var dash = name.lastIndexOf("-");
			if (found == null && dash > 0) {
				var chooseNth = Std.parseInt(name.substr(dash + 1)) ?? 0;
				name = name.substr(0, dash);
				for (o in p.children)
					if (o.name == name && chooseNth-- == 0) {
						found = o;
						break;
					}
			}
			p = found;
		}
		return p;
	}

	function shouldBeInstanciated() : Bool {
		if (!enabled) return false;

		#if (editor || editor_hl)
		if (inGameOnly)
			return false;
		#else
		if (!ignoreEditorOnly && editorOnly)
			return false;
		#end

		return true;
	}

	/**
		Copy all the properties in data to this prefab object. This is not recursive. Done when loading the json data of the prefab.
		In the editor, this function is only allowed to have side effects (like loading data from the disk) when shared.isTempLoad() == false
	**/
	function load(data : Dynamic) : Void {
		this.copyFromDynamic(data);
	}

	#if (editor || editor_hl)
	/**
		Call load() for other purposes than loading the prefab file (like undo/redo), see ContextShared.isTempLoad()
	**/
	function editorTempLoad(data : Dynamic) : Void {
		var sh = shared.getTopShared();
		var prev = sh.editorTempLoad;
		sh.editorTempLoad = true;
		try load(data) catch (e) {
			sh.editorTempLoad = prev;
			throw e;
		}
		sh.editorTempLoad = prev;
	}

	/**
		Call serialize() to save the prefab file to disc, see ContextShared.isTempSave()
	**/
	function editorDiscSerialize() : Dynamic {
		var sh = shared.getTopShared();
		var prev = sh.editorTempSave;
		sh.editorTempSave = false;
		var result = try serialize() catch (e) {
			sh.editorTempSave = prev;
			throw e;
		}
		sh.editorTempSave = prev;
		return result;
	}
	#end

	/**
		Copy all the properties in Prefab to this prefab object. Done when cloning an existing prefab.
	**/
	function copy(data: Prefab) : Void {
		this.copyFromOther(data);
	}

	/**
		Save all the properties to the given dynamic object. This is not recursive. Returns the updated dynamic object.
		In the editor, this function is only allowed to have side effects (like saving data to the disk) when shared.isTempSave() == false
	**/
	function save() : Dynamic {
		var obj : Dynamic = {};
		obj.type = type;
		return this.copyToDynamic(obj);
	}


	// Advanced editor utilities

	function editorReplaceChild(who: Prefab, with: Prefab) : Void {
		var indexWho = children.indexOf(who);
		if (indexWho == -1)
			return;
		removeChild(who);
		addChildAt(with, indexWho);
		for (child in who.children.copy()) {
			with.addChild(child);
		}
	}

	/**
		Replace this prefab with `with` in its parent
	**/
	function editorReplace(with: Prefab) : Void {
		parent?.editorReplaceChild(this, with);
	}

	/**
		Create a new prefab with the type newClass and copies all the data that is common between this prefab and newClass,
		then replace this prefab in its parent with the copy. Returns the copy.
	**/
	function editorConvert<T:Prefab>(newClass: Class<T>) : T {
		var copy = editorCopyToNewClass(this, newClass);
		editorReplace(copy);
		return copy;
	}

	/**
		Create a copy of this prefab but with another class, preserving all the data that is common between
		the prefab class and newClass
	**/
	static function editorCopyToNewClass<T:Prefab>(prefab: Prefab, newClass: Class<T>) : T {
		var commonClass = hrt.tools.ClassUtils.getCommonClass([Type.getClass(prefab), cast newClass], Prefab);
		var common : Prefab = Type.createEmptyInstance(commonClass);
		common.copy(prefab);
		var newPrefab : T = Type.createEmptyInstance(newClass);
		newPrefab.load(common.save());
		return newPrefab;
	}

	/**
		Change hierarchy between prefabs, properly handling parent set
	**/
	static function handleParenting(child : Prefab, oldParent : Null<Prefab>, newParent : Null<Prefab>, indexPos: Int) {
		if (oldParent != null && oldParent._children != null) {
			var oldPos = oldParent._children.indexOf(child);
			if (oldPos != -1) {
				oldParent._children.splice(oldPos, 1);
				if (oldParent == newParent && indexPos > oldPos) {
					indexPos --;
				}
			}
			if (oldParent._children.length == 0) {
				oldParent._children = null;
			}
		}
		child._parent = newParent;
		if (newParent != null) {
			if (newParent._children == null)
				newParent._children = [];
			child.setSharedRec(newParent.shared);
			newParent._children.insert(indexPos, child);
		} else {
			var sh = new ContextShared(false);

			child.setSharedRec(sh);
		}
	}

	/**
		Create a new prefab from the given `data`.
	**/
	static function createFromDynamic(data:Dynamic, parent:Prefab = null, contextShared:ContextShared = null) : Prefab {
		var type : String = data.type;

		var cl : Class<Prefab> = Unknown;

		if (type != null) {
			var classEntry = registry.get(type);
			if (classEntry != null)
				cl = classEntry.prefabClass;
		}

		var prefabInstance = Type.createInstance(cl, [parent, contextShared]);

		prefabInstance.load(data);

		var sh = prefabInstance.shared;
		var dontMake = !prefabInstance.shouldBeInstanciated();
		if (dontMake)
			sh.loadDontMake++;
		else if (sh.loadDontMake == 0 && !prefabInstance.supportsClean())
			sh.canClean = false;

		var children : Array<Dynamic> = Reflect.field(data, "children");
		if (children != null) {
			for (child in children) {
				createFromDynamic(child, prefabInstance);
			}
		}

		if (dontMake)
			sh.loadDontMake--;

		return prefabInstance;
	}

	/**
		Returns the first h3d.scene.Objects found in each of this prefab's children.
		If a children has no h3d.scene.Objects, it then searches in its children and so on.
	**/
	static function getChildrenRoots( base : h3d.scene.Object, p : Prefab, out : Array<h3d.scene.Object> ) {
		for( c in p.children ) {
			var local3d = Object3D.getLocal3d(c);
			if( local3d == base )
				getChildrenRoots(base, c, out);
			else
				out.push(local3d);
		}
		return out;
	}

	inline static function getSerializablePropsForClass(cl : Class<Prefab>) {
		return (cl:Dynamic).getSerializablePropsStatic();
	}

	static function getClassTypeName(cl : Class<Prefab>) : String {
		return reverseRegistry.get(Type.getClassName(cl));
	}

	static function getPrefabInfoByName(name:String) : PrefabInfo {
		return registry[name];
	}

	static function getPrefabType(path: String) {
		var extension = path.split(".").pop().toLowerCase();
		return extensionRegistry.get(extension);
	}

	static var registry : Map<String, PrefabInfo> = new Map();

	// Map prefab class name to the serialized name of the prefab
	static var reverseRegistry : Map<String, String> = new Map();
	static var extensionRegistry : Map<String, String> = new Map();

	static var NULL_CHILDREN : Array<Prefab> = [];

	/**
		Register the given prefab class with the given typeName in the prefab regsitry.
		This is necessary for the serialisation system.
		Call it by placing this in you prefab class :
		```
		public static var _ = Prefab.register("myPrefabName", myPrefabClassName);
		```
	**/
	static function register(typeName : String, prefabClass: Class<hrt.prefab.Prefab>, ?extension: String) {
		#if editor
		var info : hide.prefab.HideProps = cast Type.createEmptyInstance(prefabClass).getHideProps();
		#end

		reverseRegistry.set(Type.getClassName(prefabClass), typeName);
		registry.set(typeName, {prefabClass: prefabClass #if editor, inf : info #end, extension: extension});
		if (extension != null) {
			extensionRegistry.set(extension, typeName);
		}

		return true;
	}

	// Static initialization trick to register this class with the given name
	// in the prefab registry. Call this in your own classes
	static var _ = Prefab.register("prefab", Prefab, "prefab");
}
