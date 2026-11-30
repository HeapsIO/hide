package hide.ui;


typedef EntryDoc = {name: String, category: String};
typedef Entry = {doc: EntryDoc, cb: Void->Void};

class Keys {

	var keys = new Map<String,Entry>();
	var parent : Element.HTMLElement;
	var listeners = new Array<Element.Event -> Bool>();
	var disabledStack : Int = 0;

	public function pushDisable() {
		disabledStack ++;
	}

	public function popDisable() {
		disabledStack--;
		if (disabledStack < 0)
			disabledStack = 0;
	}

	public function new( parent : Element ) {
		if( parent != null ) {
			this.parent = parent.get(0);
			parent.attr("haskeys","true");
			if( this.parent != null ) Reflect.setField(this.parent,"__keys",this);
		}
	}

	public function remove() {
		if( parent != null ) {
			Reflect.deleteField(parent,"__keys");
			parent.removeAttribute("haskeys");
		}
	}

	public function clear() {
		listeners = [];
		keys = [];
	}

	public function addListener( l ) {
		listeners.push(l);
	}

	public function processEvent( e : Element.Event, config : Config.ReadOnlyConfig ) {
		if (disabledStack > 0)
			return false;
		if( triggerKey(e, getEventKey(cast e), config) ) {
			e.stopPropagation();
			e.preventDefault();
			return true;
		}

		return false;
	}

	static var warnedKeys = new Map<String, Bool>();
	static final MODIFIERS = ["Alt", "Ctrl", "Command", "Shift"];
	static public function normalizeKey( key : String ) : String {
		var parts = key.split("-");
		var modifiers = [for( m in MODIFIERS ) if( parts.contains(m) ) m];
		var others = [for( p in parts ) if( !MODIFIERS.contains(p) ) p];
		return modifiers.concat(others).join("-");
	}

	static public function getEventKey( e : js.html.KeyboardEvent ) : String {
		var parts = [];
		if( e.altKey )
			parts.push("Alt");
		if( e.ctrlKey )
			parts.push("Ctrl");
		if( e.metaKey )
			parts.push("Command");
		if( e.shiftKey )
			parts.push("Shift");
		if( e.keyCode == hxd.Key.ALT || e.keyCode == hxd.Key.SHIFT || e.keyCode == hxd.Key.CTRL ) {
			//
		} else {
			var name = hxd.Key.getKeyName(e.keyCode);
			if( name != null )
				parts.push(name);
			else if( e.key != "" )
				parts.push(e.key);
			else
				parts.push(""+e.keyCode);
		}
		return parts.join("-");
	}

	static public function matchJsEvent(shortcutName : String, event: js.html.KeyboardEvent, config : Config.ReadOnlyConfig) {
		var keyCode : String = config.get("key."+shortcutName);
		if( keyCode == null ) {
			if( !warnedKeys.exists(shortcutName) ) {
				warnedKeys.set(shortcutName, true);
				js.Browser.console.warn("Key not defined key." + shortcutName);
			}
			return false;
		}

		var split = keyCode.split("-");
		for (part in split) {
			switch (part) {
				case "Shift":
					if(!event.shiftKey) return false;
				case "Ctrl":
					if(!event.ctrlKey) return false;
				case "Alt":
					if(!event.altKey) return false;
				default:
					if(hxd.Key.getKeyName(event.keyCode) != part) return false;
			}
		}
		return true;
	}

	public function triggerKey( e : Element.Event, key : String, config : Config.ReadOnlyConfig ) {
		for( l in listeners )
			if( l(e) )
				return true;
		for( k in keys.keys() ) {
			var keyCode = config.get("key."+k);
			if( keyCode == null ) {
				trace("Key not defined " + k);
				continue;
			}
			if( keyCode == key ) {
				keys.get(k).cb();
				return true;
			}
		}
		return false;
	}

	public function register( name : String, ?doc : EntryDoc, callb : Void -> Void ) {
		keys.set(name, {doc: doc, cb:callb});
	}

	public static function get( e : Element ) : Keys {
		return Reflect.field(e.get(0), "__keys");
	}

	public function sortDocCategories(config: Config.ReadOnlyConfig) : Map<String, Array<{name: String, shortcut: String}>> {
		var ret = new Map();
		for (k => v in keys) {
			var shortcut = config.get("key."+k);
			if (shortcut != null) {
				var name = null;
				var category = "none";
				if (v.doc != null) {
					name = v.doc.name;
					category = v.doc.category;
				}
				if (name == null) {
					name = k;
					var parts = name.split(".");
					name = parts[parts.length-1];
					name = name.charAt(0).toUpperCase() + name.substr(1);
				}
				if (!ret.exists(category)) {
					ret.set(category, new Array<{name: String, shortcut: String}>());
				}
				var arr = ret.get(category);
				arr.push({name: name, shortcut: shortcut});
			}
		}

		return ret;
	}

}
