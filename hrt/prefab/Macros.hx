package hrt.prefab;

import haxe.macro.Context;
import haxe.macro.Expr;
import haxe.macro.Type;
import haxe.macro.ExprTools;

using Lambda;

enum PrefabFieldType {
	PInt;
	PFloat;
	PBool;
	PString;
	PEnum( name : String );
	PArray( k : PrefabFieldType );
	PUnknown;
	PDynamic;
}

class Macros {

	public static macro function getSerializableProps() : Expr {

		var serializableProps = [];
		var clRef = Context.getLocalClass();
		if (clRef == null)
			throw 'no class';
		var cl : ClassType = clRef.get();

		while (cl != null) {
			var fields = cl.fields.get();
			for (f in fields) {
				if (f.meta.has(":s")) {
					serializableProps.push(f);
				}
			}
			if (cl.superClass != null) {
				cl = cl.superClass.t.get();
			} else {
				break;
			}
		}

		var serArrayExprs = [
			for (f in serializableProps) {
				var props : Array<ObjectField> = [];
				props.push({
					field: "name",
					expr: macro $v{f.name},
				});

				var meta : Array<ObjectField> = [];

				if (f.doc != null) {
					meta.push({
						field: "doc",
						expr: macro $v{f.doc},
					});
				}

				var ranges = f.meta.extract(":range");
				if (ranges.length > 0) {
					var range = ranges[0];
					if (range.params.length > 0) {
						meta.push({
							field: "range_min",
							expr: range.params[0],
						});
					}
					if (range.params.length > 1 ) {
						meta.push({
							field: "range_max",
							expr: range.params[1],
						});
					}
					if (range.params.length > 2 ) {
						meta.push({
							field: "range_step",
							expr: range.params[2],
						});
					}
				}

				props.push({
					field: "meta",
					expr: {
						expr: EObjectDecl(meta),
						pos: Context.currentPos(),
					}
				});


				var hasSetter = false;
				switch(f.kind) {
					case FVar(_, AccCall):
						hasSetter = true;
					default:
				};

				props.push({
					field: "hasSetter",
					expr: macro $v{hasSetter},
				});

				var type = getPrefabFieldType(f.type);
				props.push({
					field: "type",
					expr: macro $v{type},
				});

				var e : Expr = macro @:pos(f.pos) null;
				if (f.expr() != null) {
					e = Context.getTypedExpr(f.expr());
				}
				var defVal = e.expr.match(EConst(_) | EBinop(_) | EUnop(_)) ? e : macro @:pos(f.pos) null;

				props.push({
					field: "defaultValue",
					expr: macro ($defVal:Dynamic),
				});

				{
					expr: EObjectDecl(props),
					pos: Context.currentPos(),
				}
			}
		];

		return macro $a{serArrayExprs};
	}

	public static macro function Cast(e : Expr, typeToCast : String) : Expr {
		return macro Std.downcast(${e}, $i{typeToCast});
	}

	public static function enumOrNullByName<T>(e:Enum<T>, constr:String, ?params:Array<Dynamic>, ?defValue:T):T {
		var value = if (constr == null) null else try {
			haxe.EnumTools.createByName(e, constr, params);
		} catch (_) {
			null;
		};

		if (value == null) {
			if (defValue != null)
				value = defValue;
			else {
				var defaultConstructors = std.Type.allEnums(e);
				if (defaultConstructors.length > 0) value = defaultConstructors[0];
			}
		}

		return value;
	}

	static function tryCopyInst(cl : Ref<ClassType>, params : Array<Type>, funcName : String, source : Expr) : Null<Expr> {
		switch(cl.toString()){
			case "Array" | "String":
				return null;
			default:
				var name = cl.get().module.split(".");
				if (name[name.length - 1] != cl.get().name)
					name.push(cl.get().name);
				return macro {
					if ($e{source} != null) {
						var tmp = std.Type.createEmptyInstance($p{name});
						@:privateAccess tmp.$funcName($e{source});
						tmp;
					}
					else {
						null;
					}
				}
		}
	}

	static macro public function deepCopyFromDynamic(target: Expr, sourceExpr: Expr, defaultValue: Expr) : Expr {
		var type = Context.typeof(target);

		function custommFilter(type:Type, source:Expr, sourceType:Type, defaultValue: Expr) : Expr {
			switch (type) {
				// Fixup string to enum
				case TEnum(t, _):
					// the enum can be declared in the module of another type
					var path = t.get().module.split(".");
					if (path[path.length - 1] != t.get().name)
						path.push(t.get().name);
					if (defaultValue == null)
						defaultValue = macro @:pos(source.pos) null;
					return macro @:pos(source.pos) {
						if (Std.isOfType($e{source}, String) || $e{source} == null) {
							hrt.prefab.Macros.enumOrNullByName($p{path}, $e{source}, null, $e{defaultValue});
						} else {
							$e{source};
						}
					}
				case TInst(cl, params):
					return tryCopyInst(cl, params, "copyFromDynamic", source);
				default:
					return null;
			}
		}

		var e : Expr = deepCopyRec(type, sourceExpr, Context.typeof(sourceExpr), defaultValue, custommFilter);

		var pos = Context.currentPos();

		return macro @:pos(pos) $e{target} = ${e};
	};

	static macro public function deepCopyFromOther(target: Expr, sourceExpr: Expr, defaultValue: Expr) : Expr {
		var type = Context.typeof(target);

		function custommFilter(type:Type, source:Expr, sourceType:Type, defaultValue: Expr) : Expr {
			switch (type) {
				case TInst(cl, params):
					return tryCopyInst(cl, params, "copyFromOther", source);
				default:
					return null;
			}
		}

		var e : Expr = deepCopyRec(type, sourceExpr, Context.typeof(sourceExpr), defaultValue, custommFilter);

		var pos = Context.currentPos();

		return macro @:pos(pos) $e{target} = ${e};
	};

	static macro public function deepCopyToDynamic(target: Expr, sourceExpr: Expr, defaultValue: Expr) : Expr {
		var type = Context.typeof(sourceExpr);

		// Transform enum -> strings for json
		function custommFilter(type:Type, source:Expr, sourceType:Type, defaultValue: Expr) : Expr {
			switch (sourceType) {
				case TEnum(t, _):
					return macro haxe.EnumTools.EnumValueTools.getName($e{source});
				case TInst(cl, params):
					switch(cl.toString()){
						case "Array" | "String":
							return null;
						default:
							var name = cl.get().pack.copy();
							name.push(cl.get().name);
							return macro {
								if ($e{source} != null) {
									@:privateAccess $e{source}.copyToDynamic({});
								}
								else {
									null;
								}
							}
					}
				default:
					return null;
			}
		}

		var e : Expr = deepCopyRec(type, sourceExpr, Context.typeof(sourceExpr), null, custommFilter);
		var pos = Context.currentPos();
		return macro @:pos(pos) if ($e{shouldSerializeValule(Context.typeof(sourceExpr), sourceExpr, defaultValue)}) $e{target} = ${e};
	}

	/** The value of an uninitialized variable of the type of `e` **/
	static macro public function defaultValueOf(e : Expr) : Expr {
		return switch(Context.followWithAbstracts(Context.typeof(e))) {
			case TAbstract(_.get() => a, _) if (a.name == "Bool"):
				macro false;
			case TAbstract(_.get() => a, _) if (a.name != "Null" && a.meta.has(":coreType")):
				macro cast 0;
			default:
				macro null;
		}
	}

	/** Fails the compilation if `e` can hold a scene object : objects created by make() must not outlive clean() **/
	static macro public function checkNotSceneObject(e : Expr) : Expr {
		var t = Context.follow(Context.typeof(e));
		switch(t) {
			case TDynamic(_), TMono(_):
			case TAbstract(_.get() => a, _) if (a.name == "Any" && a.pack.length == 0):
			default:
				for (path in ["h3d.scene.Object", "h2d.Object"])
					if (Context.unify(t, Context.getType(path)))
						Context.error("@:c and @:persist fields can't hold a " + path, e.pos);
		}
		return macro {};
	}

	/**
		Body of resetInstanceVars(). Expanded when the class is typed, after all its build macros :
		it sees the fields (and their metadata) added by the build macros that run after buildPrefab.
	**/
	static macro public function resetInstanceVarsBody() : Expr {
		var cl = Context.getLocalClass().get();
		var isRoot = cl.superClass == null;
		var exprs = isRoot ? [] : [macro super.resetInstanceVars(initKept)];

		function assign(f : ClassField, value : Expr) : Expr {
			var name = f.name;
			return switch (f.kind) {
				case FVar(_, AccNormal | AccNo):
					macro @:pos(f.pos) this.$name = $value;
				case FVar(_, AccCall):
					macro @:pos(f.pos) @:bypassAccessor this.$name = $value;
				default: // final, never
					macro @:pos(f.pos) (this:Dynamic).$name = $value;
			}
		}

		for (f in cl.fields.get()) {
			var name = f.name;
			var value = f.meta.extract(":value")[0]?.params[0];
			switch (getCleanKind(f)) {
				case "kept":
					// Clones are created without their constructor : their @:persist fields get their initial value here (@:c ones are copied)
					if (value != null && !isRoot && f.meta.has(":persist"))
						exprs.push(macro if (initKept) $e{assign(f, value)});
					exprs.push(macro @:pos(f.pos) hrt.prefab.Macros.checkNotSceneObject(this.$name));
				case "reset" if (!isRoot):
					exprs.push(assign(f, value ?? macro hrt.prefab.Macros.defaultValueOf(this.$name)));
				default:
			}
		}

		return macro $b{exprs};
	}

	/** Names of the fields of the class reset by clean() **/
	static macro public function resetFieldNames() : Expr {
		var cl = Context.getLocalClass().get();
		if (cl.superClass == null)
			return macro [];
		var names = [for (f in cl.fields.get()) if (getCleanKind(f) == "reset") macro $v{f.name}];
		return macro $a{names};
	}

	#if macro

	// How clean() handles a field : "reset", "kept" (@:c, @:persist), "serialized", or null without storage
	static function getCleanKind(f : ClassField) : Null<String> {
		switch (f.kind) {
			case FVar(read, write):
				if (!read.match(AccNormal | AccNo) && !write.match(AccNormal | AccNo | AccCtor) && !f.meta.has(":isVar"))
					return null;
			default:
				return null;
		}

		var m = f.meta;
		if (m.has(":c") || m.has(":persist"))
			return "kept";
		if (m.has(":s") || m.has(":deepCopy"))
			return "serialized";
		return "reset";
	}

	static function shouldSerializeValule(type: Type, a: Expr, b: Expr) : Expr {
		switch (type) {
			case TInst(cl, params):
				switch(cl.toString()){
					case "Array":
						return macro @:pos(a.pos) $a.length > 0;
					}
			case TType(subtype, _):
				return shouldSerializeValule(subtype.get().type, a, b);
			default:
		}
		return macro @:pos(a.pos) ${a} != ${b};
	}

	static public function getDefValueForType(t : Type) {
		return switch(Context.followWithAbstracts(t)) {
			case TAbstract(t, c):
				var n = t.get().name;
				switch(n) {
					case "Int"|"Float": macro cast 0;
					case "Bool": macro cast false;
					default: macro null;

				}
			default:
				macro null;
		}
	}

	static public function buildPrefab() {
		var buildFields = Context.getBuildFields();

		if( !Context.defined("editor") && !Context.defined("editor_hl") ) {
			for( f in buildFields )
				if( f.name == "edit2" ) {
					buildFields.remove(f);
					break;
				}
		}

		var typeName = Context.getLocalClass().get().name;


		var loadField = null;
		var copyField = null;
		var getEditorProps = null;
		for (f in buildFields) {
			if (f.name == "copy") {
				copyField = f;
			}
			if (f.name == "load") {
				loadField = f;
			}


			if (f.name == "getEditorProps") {
				getEditorProps = f;
			}
		}


		#if editor_hl

		var metadatas = Context.getLocalClass().get().meta.get();
		var prefabNameSimple = typeName.split(".").pop();

		var prefabIcon = macro hrt.ui.HuiRes.ui.icons.question_mark;
		var superExpr = macro {};
		var prefabName = macro $v{prefabNameSimple};
		var prefabHideInAddMenu = macro false;
		var prefabCategory = macro "Misc";
		if (typeName != "Prefab") {
			superExpr = macro var _super = super.getEditorProps();
			prefabCategory = macro _super.category;
			prefabIcon = macro _super.icon;
		}

		for (meta in metadatas) {
			if (meta.name == ":prefabIcon") {
				if (meta.params.length != 1) {
					Context.error(":prefabIcon need one argument expression that must resolve to a hxd.res.Image", meta.pos);
				}
				prefabIcon = meta.params[0];
			}
			if (meta.name == ":prefabName") {
				if (meta.params.length != 1) {
					Context.error(":prefabName need one String argument", meta.pos);
				}
				prefabName = meta.params[0];
			}
			if (meta.name == ":prefabHideInAddMenu") {
				prefabHideInAddMenu = macro true;
			}
			if (meta.name == ":prefabCategory") {
				if (meta.params.length != 1) {
					Context.error(":prefabName need one String argument", meta.pos);
				}
				prefabCategory = meta.params[0];
			}
		}

		var getEditorProps : Function = {
			args: [],
			expr: macro {
				$e{superExpr};
				return ({
					icon: $e{prefabIcon},
					name: $e{prefabName},
					hideInAddMenu: $e{prefabHideInAddMenu},
					category: $e{prefabCategory},
				}:hrt.prefab.editor.Props);
			}
		};

		var access = [APublic];
		if (typeName != "Prefab")
			access.push(AOverride);

		buildFields.push({
			name: "getEditorProps",
			access: access,
			kind: FFun(getEditorProps),
			pos: Context.currentPos(),
		});
		#end


		if (loadField != null && copyField == null) {
			Context.error("Prefab \"" + typeName + "\" overrides load without overriding copy (data will be not properly initialized when cloning the prefab)", loadField.pos);
		}


		var getSerFunc : Function = {
			args: [],
			expr: macro {
				if (serializablePropsFields == null)
					serializablePropsFields = hrt.prefab.Macros.getSerializableProps();
				return serializablePropsFields;
			},
		};

		buildFields.push({
			name: "serializablePropsFields",
			access: [AStatic],
			kind: FVar(macro : Array<hrt.prefab.Prefab.PrefabField>, macro null),
			pos: Context.currentPos(),
		});

		var serFieldField : Field = {
			name: "getSerializablePropsStatic",
			doc: "Returns the list of props that have the @:s meta tag associated to them in this prefab type",
			access: [AStatic, APublic],
			kind: FFun(getSerFunc),
			pos: Context.currentPos(),
		}

		buildFields.push(serFieldField);

		var hasPrefabClean = Context.getLocalClass().get().meta.has(":prefabClean");
		buildFields.push({
			name: "supportsClean",
			doc: "True if this prefab class has the @:prefabClean meta : it supports the clean() api",
			access: typeName != "Prefab" ? [AOverride] : [],
			kind: FFun({args: [], ret: macro : Bool, expr: macro return $v{hasPrefabClean}}),
			pos: Context.currentPos(),
		});



		for (f in buildFields) {
			if (f.name == "make") {
				f.name = "__makeInternal";
				f.meta.push({name: ":noCompletion", pos:Context.currentPos()});
			}
		}

		function classExtends(t: haxe.macro.Type.ClassType, name: String) {
			if (t == null)
				return false;
			if (t.name == name) {
				return true;
			}
			return classExtends(t.superClass?.t.get(), name);
		}

		var localClass = Context.getLocalClass().get();

		var sharedRootInit = macro {};
		if (classExtends(localClass, "Object3D")) {
			sharedRootInit = macro if (shared.root3d == null) @:privateAccess shared.root3d = shared.current3d = new h3d.scene.Object();
		}
		else if (classExtends(localClass, "Object2D")) {
			sharedRootInit = macro if (shared.root2d == null) @:privateAccess shared.root2d = shared.current2d = new h2d.Object();
		}

		var expr = macro {
			if (shared == sh) sh = null;
			if (sh != null || !this.shared.isInstance) return cast makeClone(sh);
			if (!this.shouldBeInstanciated())
				return this;
			$e{sharedRootInit};
			return cast __makeInternal();
		}

		var make : Function = {
			args: [
				{ name : "sh", type : macro : hrt.prefab.Prefab.ContextMake, opt: true}
			],
			expr: expr,
			ret: haxe.macro.TypeTools.toComplexType(Context.getLocalType()),
		}

		var access = [APublic];
		if (typeName != "Prefab")
			access.push(AOverride);

		buildFields.push({
			name: "make",
			access : access,
			pos : Context.currentPos(),
			kind: FFun(make)
		});



		var buildFields2 = buildSerializableInternal(buildFields);
		for (f in buildFields2) {
			buildFields.push(f);
		}

		replaceNew(buildFields);

		#if !domkit
		stubEdit2(buildFields);
		#end

		return buildFields;
	}

	static public function stubEdit2(fields: Array<Field>) {
		var edit2 = fields.find((field) -> field.name == "edit2");
		if (edit2 != null) {
			switch(edit2.kind) {
				case FFun(f):
					f.expr.expr = EBlock([]);
				default:
					Context.error("Edit 2 should be a function", edit2.pos);
			}
		}
	}

	static public function replaceNew(fields: Array<Field>) {
		final newName = "__newInit";
		var localClass = Context.getLocalClass().get();
		var isRoot = localClass.superClass == null;

		var newReplaced = false;
		for (f in fields) {
			if (f.name == "new") {
				newReplaced = true;
				f.name = newName;
				if (!isRoot) {
					f.access = f.access ?? [];
					if (!f.access.contains(AOverride))
						f.access.push(AOverride);
				}

				f.meta = f.meta ?? [];
				if (f.meta.find((m) -> m.name == ":noCompletion") == null) {
					f.meta.push({name: ":noCompletion", pos:Context.currentPos()});
				}

				switch (f.kind) {
					case FFun(func): {
						function rec(e: Expr){
							switch (e.expr) {
								case ECall(subE = {expr: EConst(CIdent("super"))}, _):
									subE.expr = EField({pos:e.pos, expr: EConst(CIdent("super"))}, newName);
								case _:
									ExprTools.iter(e, rec);
							}
						};
						ExprTools.iter(func.expr, rec);

						//trace(ExprTools.toString(func.expr));
					}
					default:
						throw "new is not a function";
				}
			}
		}

		if (newReplaced) {
			var newExpr = null;
			var access = [APublic];
			if (isRoot) {
				newExpr = macro {
					this.$newName(parent, contextShared);
				};
			}
			else {
				access.push(AOverride);
				newExpr = macro {
					super(parent, contextShared);
				};
			}

			var newDecl : Field = {
				name: "new",
				access: access,
				kind: FFun({args:[
					{name: "parent", type: {macro: hrt.prefab.Prefab;}},
					{name: "contextShared", type: {macro: hrt.prefab.ContextShared;}},
				],expr: newExpr}),
				pos: Context.currentPos(),
			}

			fields.push(newDecl);
		}
	}

	static public function buildSerializable() {
		var buildFields = Context.getBuildFields();
		var ser = buildSerializableInternal(buildFields);
		for (f in ser) {
			buildFields.push(f);
		}
		return buildFields;
	}
	static public function buildSerializableInternal(fields: Array<Field>) {
		var thisClass = Context.getLocalClass();
		var isRoot = thisClass.get().superClass == null;
		var buildFields = fields;

		var serializableFields = [];
		var copyableFields = [];
		var pos = Context.currentPos();


		for (f in buildFields) {
			if (f.meta == null)
				continue;

			var isSerializable = false;
			var isDeepCopy = false;
			var isCopyable = false;
			var isPersist = false;
			for (m in f.meta) {
				switch(m.name) {
					case ":s":
						isSerializable = true;
					case ":c":
						isCopyable = true;
					case ":persist":
						isPersist = true;
					case ":deepCopy":
						isDeepCopy = true;
				}
			}

			if ((isSerializable ? 1 : 0) + (isCopyable ? 1 : 0) + (isPersist ? 1 : 0) > 1)
				Context.error("A prefab var can only have one metadata between @:s, @:c and @:persist", f.pos);

			if (isSerializable) {
				serializableFields.push({field: f, deepCopy: isDeepCopy});
			}

			if (isCopyable || isSerializable) {
				copyableFields.push({field: f, deepCopy: isDeepCopy});
			}
		}

		var copyFromDynamic : Array<Expr> = [];
		var copyFromOther : Array<Expr> = [];
		var copyToDynamic : Array<Expr> = [];

		var root = thisClass;
		while(root.get().superClass != null) {
			root = root.get().superClass.t;
		}

		var rootPath = root.get().pack.copy();
		rootPath.push(root.get().name);

		if( !isRoot ) {
			copyFromDynamic.push(macro @:pos(pos) super.copyFromDynamic(obj));
			copyFromOther.push(macro @:pos(pos) super.copyFromOther(obj));
			copyToDynamic.push(macro @:pos(pos) obj = super.copyToDynamic(obj));

			{
				copyFromOther.push(macro @:pos() var obj = cast obj);
			}
		}

		function getDefExpr(f:Field, replaceNull: Bool = true) {
			return switch(f.kind) {
				case FProp(_, _, t, e), FVar(t,e):
					if (e == null) {
						if (replaceNull) {
							var typ = haxe.macro.ComplexTypeTools.toType(t);
							getDefValueForType(typ);
						}
						else {
							macro @:pos(pos) null;
						}
					} else {
						e;
					}
				default:
					Context.error("Invalid serializable field " + f.kind, f.pos);
			}
		}

		for (f in serializableFields) {
			var name = f.field.name;
			var defExpr = getDefExpr(f.field);
			var defExprNull = getDefExpr(f.field);

			copyFromDynamic.push(macro hrt.prefab.Macros.deepCopyFromDynamic(this.$name, obj.$name, $e{defExpr}));
			copyToDynamic.push(macro hrt.prefab.Macros.deepCopyToDynamic(obj.$name, this.$name, $e{defExprNull}));
		}

		for (f in copyableFields) {
			var name = f.field.name;
			var defExpr = getDefExpr(f.field);
			if (f.deepCopy) {
				copyFromOther.push(macro hrt.prefab.Macros.deepCopyFromOther(this.$name, obj.$name, null));
			} else {
				copyFromOther.push(macro this.$name = obj.$name);
			}
		}

		function makeFun(name,expr, paramType, returnType) : Field {
			return {
				name : name,
				kind : FFun({
					ret : returnType,
					expr : { expr : expr, pos : pos },
					args : paramType != null ? [{ name : "obj", type : paramType }] : [],
				}),
				meta : [{ name : ":noCompletion", pos : pos }],
				access : isRoot ? [] : [AOverride],
				pos : pos,
			};
		}

		var fields = [];
		fields.push(makeFun("copyFromDynamic", EBlock(copyFromDynamic), macro : Dynamic, null));
		var rootType =
		fields.push(makeFun("copyFromOther", EBlock(copyFromOther), Context.toComplexType(TInst(root, [])), null));

		var expr = macro {
			if (obj == null)
				obj = {};
			$b{copyToDynamic};
			return obj;
		};
		fields.push(makeFun("copyToDynamic", EBlock([expr]), macro : Dynamic, macro : Dynamic));

		fields.push({
			name : "resetInstanceVars",
			kind : FFun({
				ret : null,
				expr : macro hrt.prefab.Macros.resetInstanceVarsBody(),
				args : [{ name : "initKept", type : macro : Bool }],
			}),
			meta : [{ name : ":noCompletion", pos : pos }],
			access : isRoot ? [] : [AOverride],
			pos : pos,
		});

		// Read by hrt.prefab.MakeCleanTest
		if (!Context.defined("release")) {
			fields.push({
				name : "__resetFields",
				kind : FVar(macro : Array<String>, macro hrt.prefab.Macros.resetFieldNames()),
				meta : [{ name : ":keep", pos : pos }, { name : ":noCompletion", pos : pos }],
				access : [AStatic],
				pos : pos,
			});
		}



		return fields;
	}

	static public function getFieldType(type: Type, field: String) : Type {
		switch(type) {
			case TDynamic(_):
				return TDynamic(null);
			case TAnonymous(a):
				return a.get().fields.find((f) -> f.name == field).type;
			case TType(a, _):
				return getFieldType(a.get().type, field);
			default:
				throw "Type does not have fields or is not supported";
		}
		return null;
	}

	static public function canBeNull(type:Type) : Bool {
		return switch (type) {
			case TDynamic(_):
				true;
			case TInst(_, _):
				true;
			case TType(a, _):
				canBeNull(a.get().type);
			case TAbstract(t,c):
				if (t.get().name == "Null")
					true;
				else
					false;
			case TAnonymous(_):
				return true;
			case TEnum(_,_):
				false;
			default:
				throw "Unhandled type " + type;
		}
	}

	// Custom allow overrides over the behavior of this function if it returns not null
	static public function deepCopyRec(type:Type, source: Expr, sourceType: Type, ?defaultValue: Expr, custom:(Type, Expr, Type, Null<Expr>) -> Null<Expr>, parentIsArray: Bool = false) : Expr {
		if (custom != null) {
			var cus = custom(type, source, sourceType, defaultValue);
			if (cus != null)
				return cus;
		}

		var nullCheck = if (canBeNull(sourceType) && !parentIsArray) {
			function(source: Expr, ?defaultValue: Expr) : Expr {
				var defVal = defaultValue != null ? switch(defaultValue.expr) {
					case EConst(CIdent("null")): null;
					default: macro $e{defaultValue};
				} : null;
				if (defVal != null)
					return macro @:pos(source.pos) $e{source} != null ? $e{source} : $e{defaultValue};
				else
					return macro @:pos(source.pos) $e{source};
			}
		} else {
			function(source: Expr, ?defaultValue: Expr) : Expr {
				return macro @:pos(source.pos) $e{source};
			}
		}

		switch (type) {
			case TAnonymous(a):
				var objFields : Array<ObjectField> = [];
				for (f in a.get().fields) {
					var name = f.name;
					var subField = macro @:pos(source.pos) ${source}.$name;
					var defVal = defaultValue != null ? switch(defaultValue.expr) {
						case EConst(CIdent("null")): null;
						default: subField;
					} : null;
					var e : Expr = deepCopyRec(f.type, subField, getFieldType(sourceType, name), defVal, custom);
					objFields.push({field : f.name, expr : e});
				}
				var declExpr : Expr = {expr: EObjectDecl(objFields), pos : source.pos};
				if (defaultValue == null) {
					defaultValue = macro null;
				}
				return macro @:pos(source.pos) {$e{source} != null ? $e{declExpr} : $e{defaultValue}};
			case TType(t, _):
				return deepCopyRec(t.get().type, source, sourceType, defaultValue, custom);
			case TInst(cl, params):
				switch(cl.toString()) {
					case "Array":
						function getArrayType(type: Type) : Type{
							//trace(type + "");
							switch (type) {
								case TDynamic(_):
									return TDynamic(null);
								case TInst(cl, params):
									if (cl.toString() == "Array")
										return params[0];
									else
										return params[0];
								case TType(a, _):
									return getArrayType(a.get().type);
								case TAbstract(a, c):
									if (a.get().name == "Null") {
										return getArrayType(c[0]);
									}
									throw 'Tying to unserialize non array ($type) into array variable ---';
								default:
									throw 'Tying to unserialize non array ($type) into array variable';
							}
						}

						var targetType = getArrayType(sourceType);

						if (defaultValue == null)
							defaultValue = macro @:pos(source.pos) [];
						return macro @:pos(source.pos) {
							if ($e{source} == null) $e{defaultValue}
							else
							{
								var _a : Array<Dynamic> = cast $e{source};
								var target = [];
								target.resize(_a.length);
								for (idx => _elem in _a) {
									target[idx] = $e{hrt.prefab.Macros.deepCopyRec(params[0], macro @:pos(source.pos) _elem, targetType, null, custom, true)};
								}
								target;
							}
						};
					case "String":
						return nullCheck(source, defaultValue); // No need to copy haxe string as they are immutable
					default:
						Context.error("Can't unserialize " + cl.toString(), source.pos);
						throw "error";
				}
			case TEnum(t, _):
				return nullCheck(source, defaultValue);
			case TAbstract(t,c):
				if (t.get().name == "Null") {
					if (defaultValue == null)
						defaultValue = macro null;
					return deepCopyRec(c[0], source, sourceType, defaultValue, custom);
				}
				else {
					var trueType = haxe.macro.TypeTools.followWithAbstracts(t.get().type, false);
					var def = defaultValue != null ? defaultValue : getDefValueForType(t.get().type);
					return nullCheck(source, defaultValue);
				}
			case TDynamic(_):
				return nullCheck(source, defaultValue);
			default:
				throw "error unhandled type " + type;
		}
	}

	static function getPrefabFieldType(t : haxe.macro.Type) {
		var type = switch( t ) {
			case TAbstract(a, pl):
				switch( a.toString() ) {
					case "haxe.Int64", "hl.I64":
						PrefabFieldType.PInt;
					case "Float", "Single":
						PrefabFieldType.PFloat;
					case "Int","UInt":
						PrefabFieldType.PInt;
					case "Bool":
						PrefabFieldType.PBool;
					case name:
						PrefabFieldType.PUnknown;
				}
			case TEnum(e,_):
				var e = e.get();
				var path = getNativePath(e);
				PrefabFieldType.PEnum(path);
			case TDynamic(_):
				PrefabFieldType.PDynamic;
			case TAnonymous(a):
				PrefabFieldType.PUnknown;
			case TInst(c, pl):
				switch( c.toString() ) {
					case "String":
						PrefabFieldType.PString;
					case "Array":
						var at = getPrefabFieldType(pl[0]);
						if( at == null ) return null;
						PrefabFieldType.PArray(at);
					default:
						PrefabFieldType.PUnknown;
				}
			case TLazy(f):
				return getPrefabFieldType(f());
				default:
					return null;
			}

		return type;
	}

	static function getNativePath( e : BaseType ) {
		var name = e.pack.length == 0 ? e.name : e.pack.join(".") + "." + e.name;
		// handle @:native on enum
		for( m in e.meta.get() )
			if( m.name == ":native" && m.params.length == 1 )
				switch( m.params[0].expr ) {
				case EConst(CString(s)): name = s;
				default:
				}
		return name;
	}
	#end
}