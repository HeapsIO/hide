package node;

extern class Dirent {
	var name : String;
	function isDirectory() : Bool;
	function isFile() : Bool;
	function isSymbolicLink() : Bool;
}

@:jsRequire("fs")
extern class Fs {
	static function readdirSync( path : String, options : { withFileTypes : Bool } ) : Array<Dirent>;
}
