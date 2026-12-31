package hrt.prefab;

@:access(hrt.prefab.Prefab)
class Resource extends hxd.res.Resource {

	var prefab : Prefab;
	var cacheVersion : Int;

	/**Increase each time this resource get reloaded, can be used for cache invalidation**/
	public var reloadedVersion(default, null) : Int = 0;
	var isWatched : Bool;

	override function watch( onChanged: Null<Void -> Void> ) {
		if( entry == null )
			return;
		if( onChanged == null ) {
			super.watch(null);
			isWatched = false;
			return;
		}
		isWatched = true;
		super.watch(function() {
			if( prefab != null ) {
				var data = try loadData() catch( e : Dynamic ) return; // parsing error (conflict ?)
				prefab.reload(data);
				#if !release
				prefab.clearCaches();
				#end
				reloadedVersion ++;
				onPrefabLoaded(prefab);
			}
			onChanged();
		});
	}

	/** The data of the file: prefabs are only loaded from current data **/
	function loadData() {
		var data = readData();
		#if fx_migration
		upgradeData(data, entry.path);
		#end
		return data;
	}

	#if fx_migration
	/**
		Upgrades in place `data`, the data of the prefab file `path` as it is stored, to the current version of the prefab data.
		For the files read without a Resource too.
		Temporary, with `-D fx-migration`: removed once the projects are migrated, their data must then be current.
	**/
	public static function upgradeData( data : Dynamic, path : String ) {
		hrt.prefab.fx.FX.upgradeFile(data, path, readRaw);
	}

	/** The data of the prefab file `path` as it is stored, null if there is none **/
	static function readRaw( path : String ) : Dynamic {
		var loader = hxd.res.Loader.currentInstance;
		if( loader == null || !loader.exists(path) )
			return null;
		return try @:privateAccess loader.load(path).toPrefab().readData() catch( e : Dynamic ) null;
	}
	#end

	/** The data of the file as it is stored **/
	function readData() : Dynamic {
		#if (editor || editor_hl)
		// Force loading the original prefab data from disc to avoid sync errors between
		// original data and bson
		var localEntry = Std.downcast(entry, hxd.fs.LocalFileSystem.LocalEntry);
		@:privateAccess var path = localEntry.originalFile ?? localEntry.file;
		return  haxe.Json.parse(sys.io.File.getContent(path));
		#else
		var bytes = entry.getBytes();
		var isBSON = bytes.length > 0 && bytes.get(0) == 'H'.code;
		return isBSON ? new hxd.fmt.hbson.Reader(bytes,false).read() : haxe.Json.parse(bytes.toString());
		#end
	}

	public function loadBypassCache() : Prefab {
		var data = loadData();
		var prefab = Prefab.createFromDynamic(data, new ContextShared(entry.path, false));
		return cast prefab;
	}

	public function load() : Prefab {
		if(prefab != null && cacheVersion == CACHE_VERSION )
			return prefab;
		var reloaded = prefab != null;
		prefab = loadBypassCache();
		cacheVersion = CACHE_VERSION;
		#if !release
		// not on the first load : the caches are still valid if the file didn't change
		if( reloaded )
			prefab.clearCaches();
		#end
		onPrefabLoaded(prefab);
		if( !isWatched ) watch(function() {}); // auto lib reload
		return cast prefab;
	}

	public static function make( p : Object3D ) {
		if( p == null ) throw "assert";
		var r = new Resource(null);
		r.prefab = p;
		return r;
	}

	public static var CACHE_VERSION = 0;
	public static dynamic function onPrefabLoaded(p:Prefab) {
	}

}