package hrt.tools;

enum PathPart {
	Id(idCol:String, name:String, ?targetCol: String);
	Prop(name: String);
	Line(lineNo:Int, ?targetCol: String);
	Script(lineNo:Int);
}

typedef Path = Array<PathPart>;

class CdbUtils {
	/**
		Parses a line path built from `cdb.Sheet.getPath() + ":" + lineIndex` (e.g. `levels@waves:3:1`).
		Returns null if `str` is not a path (e.g. a line id).
	**/
	public static function parseLinePath( str : String ) : { sheet : String, path : Path } {
		if( str == null || str.indexOf(":") < 0 )
			return null;

		var path : Path = [];
		var segs = str.split("@");
		var root = segs.shift().split(":");
		if( root.length > 1 )
			path.push(Line(Std.parseInt(root[1])));

		for( s in segs ) {
			var parts = s.split(":");
			path.push(Line(Std.parseInt(parts[1]), parts[0]));
			if( parts.length > 2 )
				path.push(Line(Std.parseInt(parts[2])));
		}
		return { sheet : root[0], path : path };
	}

	public static function splitPath(rs: cdb.Sheet.Reference) {
		var path = [];
		var coords = [];
		for( i in 0...rs.s.length ) {
			var s = rs.s[i];
			var oid = Reflect.field(rs.o.path[i], s.id);
			var idx = rs.o.indexes[i];
			if( oid == null || oid == "" ) {
				var col = i > 0 ? rs.s[i - 1].c : s.c;
				path.push(col + (idx < 0 ? "" : "[" + idx +"]"));
			}
			else {
				path.push(oid);
			}
			if (i == rs.s.length - 1 && s.c != "" && s.c != null) {
				path.push(s.c);
			}
		}
		var coords = [];
		var curIdx = 0;
		while(curIdx < rs.o.indexes.length) {
			var sheet = rs.s[curIdx];
			var isSheet = !sheet.s.props.isProps;
			if (isSheet) {
				var oid = Reflect.field(rs.o.path[curIdx], sheet.id);
				var next = sheet.c;
				if (oid != null) {
					coords.push(Id(sheet.id, oid, next));
				}
				else {
					coords.push(Line(rs.o.indexes[curIdx], next));
				}
			}
			else {
				coords.push(Prop(rs.s[curIdx].c));
			}

			curIdx += 1;
		}

		return {pathNames: path, pathParts: coords};
	}
}