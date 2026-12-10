package hrt.prefab;

@:prefabClean
class DynamicShader extends Shader {

	@:persist var shaderDef : {> hrt.prefab.Cache.ShaderDef, ?sclass : Class<hxsl.Shader>, ?isShaderGraph : Bool } = { shader : null, inits : null };
	@:persist var template : DynamicShader;
	@:persist var templateShader : hxsl.Shader; // model cloned by the copies of this template, never rendered

	public function new(parent,  shared: ContextShared) {
		super(parent, shared);
	}

	override function setShaderParam(shader:hxsl.Shader, v:hxsl.Ast.TVar, value:Dynamic) {
		if( shaderDef.sclass != null ) {
			super.setShaderParam(shader,v,value);
			return;
		}
		cast(shader,hxsl.DynamicShader).setParamValue(v, value);
	}

	override function getShaderDefinition():hxsl.SharedShader {
		if( shaderDef.shader == null)
			loadShaderDef();
		return shaderDef.shader;
	}

	override function copy(data: Prefab) : Void {
		super.copy(data);
		// copies of a copy (sub-emitters...) clone the shader of the loaded prefab
		var from : DynamicShader = cast data;
		template = from.template ?? from;

		// shared : the definition is loaded once for the source and its copies
		shaderDef = from.shaderDef;
	}

	override function makeShader() {
		if( getShaderDefinition() == null )
			return null;
		var concrete = shaderDef.sclass != null;
		if( concrete )
			shader = Type.createInstance(shaderDef.sclass,[]);
		else {
			var dshader = new hxsl.DynamicShader(shaderDef.shader, name);
			for( v in shaderDef.inits ) {
				dshader.hscriptSet(v.variable.name, v.value);
			}
			shader = dshader;
		}
		syncShaderVars(shader, shaderDef.shader);
		return shader;
	}

	override function makeShaderInstance() {
		#if !editor
		// Optim: when the context allows it (eg, FX), the copies of a template clone its
		// shader (fast macro copies), which already has the params of their props: no update of the params
		// Saves lots of allocations in syncShaderVars
		var template = template ?? this;
		if( shared.cloneShaders && getShaderDefinition() != null && shaderDef.sclass != null ) {
			if( template.templateShader == null ) {
				// makeShader() also sets the live shader of the template : keep it unchanged
				var live = template.shader;
				template.templateShader = template.makeShader();
				template.shader = live;
			}
			return shader = template.templateShader.clone();
		}
		#end
		return super.makeShaderInstance();
	}

	override function save() : Dynamic {
		var obj = super.save();

		// Cleanup props from removed variables
		// only for shaderGraph for the moment
		// only in editor because hl has some quircks with dynamic vars
		#if editor
		if (shaderDef != null && shaderDef.shader != null && shaderDef.isShaderGraph) {
			var newProps = {};
			for (v in shaderDef.shader.data.vars) {
				if (Reflect.hasField(obj.props, v.name)) {
					Reflect.setField(newProps, v.name, Reflect.field(obj.props, v.name));
				}
			}
			if (Reflect.fields(newProps).length > 0) {
				obj.props = newProps;
			} else {
				Reflect.deleteField(obj, props);
			}
		}
		#end
		return obj;
	}

	function fixSourcePath() {
		#if editor
		// shader source is loaded with ../src/path/to/Shader.hx
		// but we want the path relative to source path path/to/Shader.hx only
		var ide = hide.Ide.inst;
		var shadersPath = ide.projectDir + "/src";  // TODO: serach in haxe.classPath?

		var path = ide.getPath(source);
		var fpath = sys.FileSystem.fullPath(path);
		if( fpath != null ) path = fpath;
		path = path.split("\\").join("/");
		if( StringTools.startsWith(path.toLowerCase(), shadersPath.toLowerCase()+"/") ) {
			path = path.substr(shadersPath.length + 1);
			source = path;
		}
		#end
	}

	function loadShaderClass(opt=false) : Class<hxsl.Shader> {
		var path = source ?? "";
		if(StringTools.endsWith(path, ".hx")) path = path.substr(0, -3);
		var cpath = path.split("/").join(".");
		var cl = cast Type.resolveClass(cpath);
		if( cl == null && !opt ) throw "Missing shader class "+cpath;
		return cl;
	}

	static function getClassShader( cl : Class<hxsl.Shader> ) : hxsl.SharedShader {
		var shared : hxsl.SharedShader = (cl:Dynamic)._SHADER;
		if( shared == null ) {
			@:privateAccess Type.createEmptyInstance(cl).initialize();
			shared = (cl:Dynamic)._SHADER;
		}
		return shared;
	}

	// default values declared in a compiled shader, in the same format as the ones parsed from source
	static function getClassInits( cl : Class<hxsl.Shader>, shader : hxsl.SharedShader ) {
		var inst = Type.createInstance(cl, []);
		var inits = [];
		for( v in shader.data.vars ) {
			if( v.kind != Param )
				continue;
			var value : Dynamic = Reflect.getProperty(inst, v.name);
			value = switch( v.type ) {
			case TInt if( hxsl.Ast.Tools.getEnum(v) != null ): Type.enumConstructor(value);
			case TBool, TInt, TFloat: value;
			case TVec(n, VFloat) if( value != null ): ([value.x, value.y, value.z, value.w] : Array<Float>).slice(0, n);
			default: null;
			}
			if( value != null )
				inits.push({ variable : v, value : value });
		}
		return inits;
	}

	/**
		Use the compiled shader class when it exists : faster, typed getShader() from code, and needed for enum params.
		Otherwise the shader is loaded from source as a hxsl.DynamicShader. Override to keep some shaders dynamic.
	**/
	function isInstance() : Bool {
		return loadShaderClass(true) != null;
	}

	public function loadShaderDef() {
		if(shaderDef.shader == null && source != null) {
			fixSourcePath();
			if (StringTools.endsWith(source, ".shgraph")) {
				shaderDef.isShaderGraph = true;
				var res = hxd.res.Loader.currentInstance.load(source);
				var shgraph = Std.downcast(res.toPrefab().load(), hrt.shgraph.ShaderGraph);
				if (shgraph == null)
					return;
				var sh = shgraph.compile({});
				shaderDef.shader = sh.shader;
				shaderDef.inits = sh.inits;
				#if !editor
				res.watch( function() {
					@:privateAccess hxd.res.Loader.currentInstance.cache.remove(source);
				});
				#end
			}
			else if( isInstance() ) {
				shaderDef.sclass = loadShaderClass();
				shaderDef.shader = getClassShader(shaderDef.sclass);
				shaderDef.inits = getClassInits(shaderDef.sclass, shaderDef.shader);
			} else {
				var path = source;
				if(StringTools.endsWith(path, ".hx")) path = path.substr(0, -3);
				var sh = shared.loadShader(path);
				shaderDef.shader = sh.shader;
				shaderDef.inits = sh.inits;
			}
		}
		if(shaderDef.shader == null)
			return;

		var forceInit = #if (editor || editor_hl) true #else false #end;
		if (forceInit || shaderDef.isShaderGraph) {
			// TODO: Where to init prefab default values?
			for( v in shaderDef.inits ) {
				if(!Reflect.hasField(props, v.variable.name)) {
					var value = v.value;
					#if (editor || editor_hl)
					// deep copy gradients
					value = haxe.Json.parse(hide.Ide.inst.toJSON(value));
					#end
					Reflect.setField(props, v.variable.name, value);
				}
			}
			for(v in shaderDef.shader.data.vars) {
				if(v.kind != Param)
					continue;
				if(!Reflect.hasField(props, v.name)) {
					Reflect.setField(props, v.name, getDefault(v.type));
				}
			}
		}
	}

	override function edit2(ctx:hrt.prefab.EditContext2) {
		var isCorrupted = false;
		var source = source ?? "";
		if (StringTools.endsWith(source, ".shgraph")) {
			var res = hxd.res.Loader.currentInstance.load(source);
			var shgraph = Std.downcast(res.toPrefab().load(), hrt.shgraph.ShaderGraph);
			isCorrupted = shgraph == null;

			ctx.build(
				<category("Source") >
					<file type="shgraph" field={source} id="path"/>
					<text("The given shadergraph is corrupted") if (isCorrupted)/>
				</category>
			);

			path.onValueChange = (isTempChange) -> {
				shaderDef = null;
				if (!isTempChange)
					ctx.rebuildPrefab(this);
			}

			path.onView = () -> {
				#if editor
				var p = hide.Ide.inst.getPath(source);
				p = sys.FileSystem.exists(p) ? p : null;
				hide.Ide.inst.openFile(p, null, (v) -> {
					var sheditor : hide.view.shadereditor.ShaderEditor = cast v;
					var renderProps = shared.editor.renderPropsRoot?.source;
					sheditor.setPrefabAndRenderDelayed(shared.currentPath,renderProps);
				});
				#end
			}
		}

		super.edit2(ctx);
	}

	#if editor
	override function edit( ectx : hide.prefab.EditContext ) {

		if (StringTools.endsWith(source, ".shgraph")) {
			var element = new hide.Element('
			<div class="group" name="Source">
			<dl>
				<dt>Path</dt><dd><input type="fileselect" extensions="shgraph" field="source"/></dd>
			</dl>
			</div>');

			ectx.properties.add(element, this, function(pname) {
				ectx.onChange(this, pname);
				if (pname == "source") {
					shaderDef = null;
					if(!ectx.properties.isTempChange)
						ectx.rebuildPrefab(this);
				}
			});

			if (StringTools.endsWith(source, ".shgraph")) {
				var res = hxd.res.Loader.currentInstance.load(source);
				var shgraph = Std.downcast(res.toPrefab().load(), hrt.shgraph.ShaderGraph);
				if (shgraph == null) {
					element.append(new hide.Element('<p>The given shadergraph is corrupted</p>'));
				}

				var field : hide.comp.PropsEditor.PropsField = cast (element.find("[field=source]")[0]:Dynamic).propsField;
				@:privateAccess field.fselect.onView = () -> {
					var path = field.fselect.getFullPath();
					hide.Ide.inst.openFile(path, null, (v) -> {
						var sheditor : hide.view.shadereditor.ShaderEditor = cast v;
						var renderProps = shared.editor.renderPropsRoot?.source;
						sheditor.setPrefabAndRenderDelayed(shared.currentPath,renderProps);
					});
				}
			}
		}

		super.edit(ectx);
	}
	#end

	public static function evalConst( e : hxsl.Ast.TExpr ) : Dynamic {
		return switch( e.e ) {
		case TConst(c):
			switch( c ) {
			case CNull: null;
			case CBool(b): b;
			case CInt(i): i;
			case CFloat(f): f;
			case CString(s): s;
			}
		case TCall({ e : TGlobal(Vec2 | Vec3 | Vec4) }, args):
			var vals = [for( a in args ) evalConst(a)];
			if( vals.length == 1 )
				switch( e.t ) {
				case TVec(n, _):
					for( i in 0...n - 1 ) vals.push(vals[0]);
					return vals;
				default:
					throw "assert";
				}
			return vals;
		default:
			throw "Unhandled constant init " + hxsl.Printer.toString(e);
		}
	}

	public static function getDefault(type: hxsl.Ast.Type): Dynamic {
		switch(type) {
			case TBool:
				return false;
			case TInt:
				return 0;
			case TFloat:
				return 0.0;
			case TVec( size, VFloat ):
				return [for(i in 0...size) 0];
			default:
				return null;
		}
		return null;
	}

	static var _ = Prefab.register("shader", DynamicShader);
}