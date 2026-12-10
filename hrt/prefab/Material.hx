package hrt.prefab;

import h3d.scene.Mesh;
import h3d.scene.Object;
import h3d.mat.PbrMaterial;

#if editor
import hide.prefab.HideProps;
#end
typedef OverrideProperty = {
	var pname : String;
	var value : Dynamic;
};
@:prefabIcon(HuiRes.ui.icons.prefab.material)
@:prefabClean
class Material extends Prefab {

	@:s public var wrapRepeat = false;
	@:s public var diffuseMap : String;
	@:s public var normalMap : String;
	@:s public var specularMap : String;
	@:s public var materialName : String;
	@:c public var color : Array<Float> = [1,1,1,1];
	@:s public var mainPassName : String;
	@:s public var refMatLib : String;
	@:s public var overrides : Array<OverrideProperty> = [];

	var previewSphere : h3d.scene.Object;

	#if (editor || editor_hl)
	var gradientFollower : GradientFollower;
	#end

	public function new(parent, shared: ContextShared) {
		super(parent, shared);
		props = {};
	}

	override function load(obj:Dynamic) : Void {
		super.load(obj);
		color = obj.color != null ? obj.color : [1,1,1,1];
	}

	override function copy(o:Prefab) : Void {
		super.copy(o);
		var p = Std.downcast(o, Material);
		this.color = p.color;
	}

	override function save() : Dynamic {
		var obj = super.save();
		if(color != null && h3d.Vector.fromArray(color).toColor() != 0xffffffff) obj.color = color;
		if(mainPassName == "" || mainPassName == null ) Reflect.deleteField(obj, "mainPassName");
		if( props != null ) {
			var saved : Dynamic = {};
			for( f in Reflect.fields(props) ) {
				var v : Dynamic = Reflect.field(props, f);
				var pbr = Std.downcast(v, PbrProps);
				Reflect.setField(saved, f, pbr == null ? v : pbr.save());
			}
			obj.props = saved;
		}
		return obj;
	}

	public dynamic function filter(m : h3d.mat.Material) return true;

	function renderProps() {
		var cur = h3d.mat.MaterialSetup.current;
		var setupName = cur.name;

		var r = Reflect.field(props, setupName);
		r = r == null ? cur.getDefaults() : cur.loadProps(r);
		Reflect.setField(props, setupName, r);

		return r;
	}

	public function getMaterials(local3d: h3d.scene.Object = null, includePreviewMats : Bool = false, filterObj : (obj : h3d.scene.Object) -> Bool = null) {
		if (local3d == null)
			local3d = findFirstLocal3d();
		var mats : Array<h3d.mat.Material>;
		if ( filterObj == null )
			mats = local3d.getMaterials();
		else {
			mats = [];
			function recObj(o : h3d.scene.Object) {
				o.getMaterials(mats, false);
				for ( c in @:privateAccess o.children ) {
					if ( !filterObj(c) )
						continue;
					recObj(c);
				}
			}
			recObj(local3d);
		}

		#if (editor || editor_hl)
		if (this.previewSphere != null)
			mats = previewSphere.getMaterials();

		if (!includePreviewMats && mats != null) {
			var idx = mats.length - 1;
			while (idx >= 0) {
				if (mats[idx].name == "previewMat")
					mats.remove(mats[idx]);

				idx--;
			}
		}
		#end

		for (m in mats) {
			#if (editor || editor_hl)
			if (m.name != null && m.name == "previewMat")
				continue;
			#end
			if (m.name == this.name || (m.name != null && m.name == materialName)) {
				mats[0] = m;
				mats.resize(1);
				break;
			}
		}
		return mats;
	}

	function update(mat : h3d.mat.Material, propsToApply: Dynamic, loadTexture : String -> h3d.mat.Texture) {
		if(color != null)
			mat.color.setColor(h3d.Vector.fromArray(color).toColor());

		inline function getTex(pname: String) {
			var p : String = Reflect.field(this, pname);
			var tex : h3d.mat.Texture = null;
			if(p != null) {
				tex = loadTexture(p);
				if(tex != null)
					tex.wrap = wrapRepeat ? Repeat : Clamp;
			}
			return tex;
		}

		var diffuse = getTex("diffuseMap");
		var normal = getTex("normalMap");
		var specular = getTex("specularMap");
		if( diffuse != null )
			mat.texture = diffuse;
		if( normal != null )
			mat.normalMap = normal;
		if( specular != null )
			mat.specularTexture = specular;
		mat.props = propsToApply;

		if(mainPassName != null && mainPassName.length > 0 )
			mat.mainPass.setPassName(mainPassName);
	}

	override function makeInstance() {
		#if (editor || editor_hl)
		if (previewSphere != null) {
			previewSphere.remove();
			previewSphere = null;
		}

		if (MaterialLibrary.isMaterialLibrary(this.getRoot())) {
			var root = shared.root3d;

			var sphere = new h3d.prim.Sphere(1., 64, 48);
			sphere.addUVs();
			sphere.addNormals();
			sphere.addTangents();
			sphere.colors = sphere.points;

			var m = new h3d.scene.Mesh(sphere);
			m.name = "previewSphereObjName";
			@:privateAccess m.material.name = "previewMat";
			previewSphere = m;
			root.addChild(previewSphere);
			var flat = getRoot(false).flatten(Material);
			@:privateAccess var pos = flat.indexOf(this);
			previewSphere.x = ( pos - 1) * 5.0;

			for (idx in (pos+1)...(flat.length))
				if (flat[idx].previewSphere != null)
					flat[idx].previewSphere.x = ( idx - 1) * 5.0;
		}
		#end

		updateInstance();
	}

	function applyTo(local3d: h3d.scene.Object, propsToApply : Dynamic, shared: hrt.prefab.ContextShared) {
		var mats = getMaterials(local3d, true);

		function loadTextureCb( path : String ) : h3d.mat.Texture {
			return shared.loadTexture(path, false);
		}
		for( m in mats )
			update(m, propsToApply, loadTextureCb);
	}

	override function updateInstance(?propName ) {
		var local3d = findFirstLocal3d();
		if( local3d == null )
			return;

		var currMat = this;

		if (this.refMatLib != null && this.refMatLib != "") {
			// We want to save some infos to reapply them after loading datas from the choosen mat

			var refMatLibPath = this.refMatLib.substring(0, this.refMatLib.lastIndexOf("/"));
			var refMatName = this.refMatLib.substring(this.refMatLib.lastIndexOf("/") + 1);

			var prefabLib = hxd.res.Loader.currentInstance.load(refMatLibPath).toPrefab().load();

			var mats = prefabLib.flatten(Material);
			for(mat in mats) {
				if (mat.name != refMatName)
					continue;
				currMat = mat;
				break;
			}
		}

		var propsToApply = currMat.renderProps();
		propsToApply = applyOverrides(propsToApply);
		var oldName = currMat.materialName;
		currMat.materialName = materialName;

		currMat.applyTo(local3d, propsToApply, shared);
		currMat.materialName = oldName;
	}

	function applyOverrides(targetProps: Dynamic) {
		if (this.overrides == null || this.overrides.length == 0)
			return targetProps;

		// We want to break the reference between props of the current material and props of the material we loaded
		var newProps = {};

		for (f in Reflect.fields(targetProps)) {
			Reflect.setField(newProps, f, Reflect.field(targetProps, f));
		}

		for (o in overrides) {
			if (!Reflect.hasField(o, "pname"))
				throw "Overriden property should have a name";

			var pname : String = o.pname;
			if (pname.indexOf("/") > 0) {

				pname = pname.substring(pname.indexOf("/") + 1);
				var v : Dynamic = o.value;

				if (v == "__toremove") {
					Reflect.deleteField(newProps, pname);
				}
				else {
					Reflect.setProperty(newProps, pname, o.value);
				}
			}
			else {
				Reflect.setProperty(newProps, pname, o.value);
			}
		}

		return h3d.mat.MaterialSetup.current.loadProps(newProps);
	}

	// Work in progress
	override function edit2(ctx:EditContext2) {

		ctx.build(
			<root>
				<matlib(this.getAbsPath()) label="Mat Lib" field={refMatLib}/>
				<category("Material") id="materialCategory">
				</category>
			</root>
		);

		var mat = h3d.mat.Material.create();
		mat.props = renderProps();


		var editor = hide.prefab.propsEditor.AnyPropsEditor.makeEditor(mat);
		editor.edit2(ctx, materialCategory, null);

		function rec(elements: Array<hide.kit.Element>) {
			for (element in elements) {
				var widget = Std.downcast(element, hide.kit.Widget);
				if (widget != null) {
					@:privateAccess var old = widget.onFieldChange;
					@:privateAccess widget.onFieldChange = (temp) -> {
						old(temp);
						if (this.refMatLib != null && this.refMatLib != "") {
							addOverrideProperty2(widget.id, true);
							if (!temp) {
								ctx.rebuildInspector();
							}
						}
					}

					var over = overrides.filter((f) -> f.pname.split("/").pop() == widget.id);
					if (over.length > 0) {
						var line = widget.getOrMakeLine();

						var clearBtn = new hide.kit.Button(null, "reset-" + widget.id, "");
						clearBtn.image = "icons/override.png";
						clearBtn.quiet = true;
						clearBtn.onClick = () -> {
							for (o in over) {
								overrides.remove(o);
							}
							ctx.rebuildInspector();
						}
						clearBtn.tooltip = "This material property is currently overridden";
						line.addDecorationLeft(clearBtn);
					}
				} else {
					rec(@:privateAccess element.children);
				}
			}
		}

		rec(@:privateAccess materialCategory.children);

		var isPbr = Std.isOfType(ctx.s3d.renderer, h3d.scene.pbr.Renderer);

		if (isPbr) {
			var pbrProps : h3d.mat.PbrMaterial.PbrProps = mat.props;
			ctx.build(
				<category("Color Mask")>
					<line label="Channels">
						<bitflag(0) field={colorMask} label="R"/>
						<bitflag(1) field={colorMask} label="G"/>
						<bitflag(2) field={colorMask} label="B"/>
						<bitflag(3) field={colorMask} label="A"/>
					</line>
				</category>,pbrProps
			);

			ctx.build(
				<category("Stencil") field={enableStencil}>
					<select field={stencilCompare} label="Compare"/>
					<select field={stencilFailOp} label="Stencil Fail"/>
					<select field={depthFailOp} label="Depth Fail"/>
					<select field={stencilPassOp} label="Stencil Pass"/>

					<line label="Read Mask">
						<bitflag(7) field={stencilReadMask} label=""/>
						<bitflag(6) field={stencilReadMask} label=""/>
						<bitflag(5) field={stencilReadMask} label=""/>
						<bitflag(4) field={stencilReadMask} label=""/>
						<bitflag(3) field={stencilReadMask} label=""/>
						<bitflag(2) field={stencilReadMask} label=""/>
						<bitflag(1) field={stencilReadMask} label=""/>
						<bitflag(0) field={stencilReadMask} label=""/>
					</line>

					<line label="Write Mask">
						<bitflag(7) field={stencilWriteMask} label=""/>
						<bitflag(6) field={stencilWriteMask} label=""/>
						<bitflag(5) field={stencilWriteMask} label=""/>
						<bitflag(4) field={stencilWriteMask} label=""/>
						<bitflag(3) field={stencilWriteMask} label=""/>
						<bitflag(2) field={stencilWriteMask} label=""/>
						<bitflag(1) field={stencilWriteMask} label=""/>
						<bitflag(0) field={stencilWriteMask} label=""/>
					</line>

					<line label="Value">
						<bitflag(7) field={stencilValue} label=""/>
						<bitflag(6) field={stencilValue} label=""/>
						<bitflag(5) field={stencilValue} label=""/>
						<bitflag(4) field={stencilValue} label=""/>
						<bitflag(3) field={stencilValue} label=""/>
						<bitflag(2) field={stencilValue} label=""/>
						<bitflag(1) field={stencilValue} label=""/>
						<bitflag(0) field={stencilValue} label=""/>
					</line>
				</category>
			,pbrProps);
		}

		var materialList = findFirstLocal3d()?.getMaterials();
		var list = [for (material in materialList) if(material.name != null && material.name != "") {label: material.name, value: material.name}];
		list.unshift({label: "Any", value: null});

		ctx.build(
			<category("Overrides")>
				<file type="texture" field={diffuseMap} label={isPbr ? "Albedo" : "Diffuse"}/>
				<file type="texture" field={normalMap} label="Normal"/>
				<file type="texture" field={specularMap} label="Specular"/>
				<checkbox field={wrapRepeat} label="Wrap"/>
				<color field={color} arr/>
				<input field={mainPassName} label="Pass Name"/>
				<select(list) field={materialName} onValueChange={(tmp) -> if (!tmp) {
					ctx.rebuildInspector();
					ctx.rebuildPrefab(this);
				}}/>
			</category>,
			this,
			function(_) {
			// if (this.refMatLib != null && this.refMatLib != "")
			// 	addOverrideProperty2(pname, false);
			var fx = findParent(hrt.prefab.fx.FX);
			if(fx != null)
				ctx.rebuildPrefab(fx);
		});
	}


	override function makeInteractive() : hxd.SceneEvents.Interactive {
		if (previewSphere != null) {
			var col = new h3d.col.Sphere(0,0,0,1.);
			var int = new h3d.scene.Interactive(col, previewSphere);
			int.propagateEvents = true;
			int.enableRightButton = true;
			return int;
		}
		return null;
	}

	#if (editor || editor_hl)
	override function makeChild(c:Prefab) : Void {
		if (shared.customMake == null) {
			if (previewSphere != null && Std.downcast(c, hrt.prefab.l2d.Gradient) != null) {
				if (gradientFollower == null) {
					gradientFollower = new GradientFollower(previewSphere, shared.current2d);
					gradientFollower.depthMask = true;
					gradientFollower.offsetZ -= 1.5;
					gradientFollower.perspectiveScale = 4.0;
				}
				var old2d = shared.current2d;

				var numGrads = 0;
				for (child in children) {
					if (child == c)
						break;
					if (Std.downcast(child, hrt.prefab.l2d.Gradient) != null)
						numGrads ++;
				}
				shared.current2d = new h2d.Object(gradientFollower);
				shared.current2d.y += numGrads * 66;
				c.make(shared);
				shared.current2d = old2d;
				return;
			}

			c.make(shared);
		}
		else if (c.shouldBeInstanciated()) {
			shared.customMake(c);
		}
	}

	override function findFirstLocal3d(followRefs: Bool = false) {
		return previewSphere ?? super.findFirstLocal3d(followRefs);
	}

	override function editorRemoveInstanceObjects() : Void {
		if (gradientFollower != null) {
			gradientFollower.remove();
			gradientFollower = null;
		}

		if (previewSphere != null) {
			previewSphere.remove();
			previewSphere = null;
		}
		else {
			#if editor
			// temporary untill we find a proper way to remove a material
			shared.editor?.queueRebuild(parent);
			#end
		}
		super.editorRemoveInstanceObjects();
	}

	override public function setSelected(b : Bool ) : Bool {
		if (previewSphere == null)
			return true;

		hrt.prefab.rfx.Outline.setHighlight(previewSphere, b);
		return true;
	}

	#end

	#if (editor || editor_hl)
	override function onEditorTreeChanged(prefab: hrt.prefab.Prefab) : hrt.prefab.Prefab.TreeChangedResult {
		if (previewSphere != null) {
			return Rebuild;
		}
		return Skip;
	}
	#end


	#if editor
	public static function findMaterialLibraryRefs(libPath : String, matName : String) : Array<hide.view.RefViewer.Reference> {
		// Find every material.props file with ref of the material library that we're searching
		var materialPropsFiles : Array<{ path: String, bindMatName : String, ?model : String }> = [];
		hide.Ide.inst.filterProps(function(data, path) {
			var indexOf = path.indexOf("materials.props");
			if (indexOf < 0)
				return false;

			var mats = Reflect.field(data, "materials");
			var pbr : Array<Dynamic> = Reflect.field(mats, "PBR");
			for (f in Reflect.fields(pbr)) {
				var el = Reflect.field(pbr, f);
				if (!Reflect.hasField(el, "__ref"))
					continue;

				var ref = Reflect.field(el, "__ref");
				var mName = Reflect.field(el, "name");
				if (ref != libPath || mName != matName)
					continue;

				var contains = false;
				for (m in materialPropsFiles) {
					if (m.path == path)
						contains = true;
				}

				if (contains)
					continue;

				var indexOf = f.indexOf("/");
				var modelSpec = Reflect.hasField(el, "__refMode") && Reflect.field(el, "__refMode") == "modelSpec";
				materialPropsFiles.push({ path: path, bindMatName: f.substr(0, indexOf < 0 ? null : indexOf), model: modelSpec ? f.substr(f.lastIndexOf("/") + 1) : null });
			}

			return false;
		});

		function findRefInModels(folder : String, bindedMat : String, model : String, libPath : String, matName : String) : Array<hide.view.RefViewer.Result> {
			var results = [];

			var files = sys.FileSystem.readDirectory(hide.Ide.inst.getPath(folder));
			for (f in files) {
				var path = folder + "/" + f;

				if (sys.FileSystem.isDirectory(path) && model != null) {
					findRefInModels(path, bindedMat, model, libPath, matName);
					continue;
				}

				if (path.indexOf(".fbx") < 0)
					continue;

				var obj = try {
				hxd.res.Loader.currentInstance.load(hide.Ide.inst.makeRelative(path)).toModel().toHmd().makeObject();
				} catch(e : Dynamic) null;
				if (obj != null) {
					var mat = obj.getMaterialByName(bindedMat);
					if (mat != null && (model == null || path.substr(path.lastIndexOf("/") + 1) == model))
						results.push({ text: path, goto: () -> hide.Ide.inst.openFile(hide.Ide.inst.makeRelative(path)) });
				}
			}

			return results;
		}

		function findRefInPrefabs(folder : String, libPath : String, matName : String) : Array<hide.view.RefViewer.Result> {
			var results = [];

			var visited = new Map<String, Bool>();
			hide.Ide.inst.filterPrefabs((p : Prefab, path : String) -> {
				if (visited.get(path) != null)
					return false;
				visited.set(path, true);
				var mats = p.findAll(Material);
				for (m in mats) {
					if (m.refMatLib != libPath + "/" + matName)
						continue;
					results.push({ text: path, goto: () -> hide.Ide.inst.openFile(hide.Ide.inst.makeRelative(path), null, (v) -> {
							var prefabView = Std.downcast(v, hide.view.Prefab);
							if (prefabView != null)
								prefabView.delaySceneEditor(() -> prefabView.sceneEditor.selectElementsIndirect([m]));

							var fxView = Std.downcast(v, hide.view.FXEditor);
							if (fxView != null)
								fxView.delaySceneEditor(() -> @:privateAccess fxView.sceneEditor.selectElementsIndirect([m]));
						})
					});
				}
				return false;
			});

			return results;
		}

		var refs : Array<hide.view.RefViewer.Reference> = [];
		for (f in materialPropsFiles) {
			var folderP = f.path.substr(0, f.path.lastIndexOf("/"));
			var results = findRefInModels(folderP, f.bindMatName, f.model, libPath, matName);
			results = results.concat(findRefInPrefabs(folderP, libPath, matName));
			if (results.length > 0)
				refs.push({ file: folderP, path: f.path, results: results });
		}

		return refs;
	}

	override function edit( ctx : hide.prefab.EditContext ) {
		super.edit(ctx);

		var isPbr = Std.isOfType(ctx.scene.s3d.renderer, h3d.scene.pbr.Renderer);
		var mat = h3d.mat.Material.create();
		mat.props = renderProps();

		var matLibs = ctx.scene.listMatLibraries(this.getAbsPath());
		var selectedLib = this.refMatLib == null ? null : this.refMatLib.substring(0, this.refMatLib.lastIndexOf("/"));
		var selectedMat = this.refMatLib == null ? null : this.refMatLib.substring(this.refMatLib.lastIndexOf("/") + 1);
		var materials = [];

		var materialLibrary = new hide.Element('<div class="group" name="Material Library">
		<dl>
			<dt>Library</dt>
			<dd>
				<select class="lib">
					<option value="">None</option>
					${[for( i in 0...matLibs.length ) '<option value="${matLibs[i].name}" ${(selectedLib == matLibs[i].path) ? 'selected' : ''}>${matLibs[i].name}</option>'].join("")}
				</select>
			</dd>
			<dt>Material</dt>
			<dd>
				<select class="mat">
					<option value="">None</option>
				</select>
			</dd>
			<dt>Mode</dt>
			<dd>
				<select class="mode">
					<option value="folder">Shared by folder</option>
					<option value="modelSpec">Model specific</option>
				</select>
			</dd>
			<dt></dt><dd><input type="button" value="Go to library" class="goTo"/></dd>
			<dt></dt><dd><input type="button" value="Clear overrides" class="clearOverrides"/></dd>
		</dl></div>');

		var libSelect = materialLibrary.find(".lib");
		var matSelect = materialLibrary.find(".mat");

		function updateLibSelect() {
			libSelect.empty();
			new hide.Element('<option value="">None</option>').appendTo(libSelect);

			for (idx in 0...matLibs.length) {
				new hide.Element('<option value="${matLibs[idx].name}" ${(selectedLib == matLibs[idx].path) ? 'selected' : ''}>${matLibs[idx].name}</option>');
			}
		}

		function updateMatSelect() {
			matSelect.empty();
			new hide.Element('<option value="">None</option>').appendTo(matSelect);

			materials = ctx.scene.listMaterialFromLibrary(this.getAbsPath(), libSelect.val());

			for (idx in 0...materials.length) {
				new hide.Element('<option value="${materials[idx].path + "/" + materials[idx].mat.name}" ${(selectedMat == materials[idx].mat.name) ? 'selected' : ''}>${materials[idx].mat.name}</option>').appendTo(matSelect);
			}
		}

		function updateMat() {
			var previousMatLib = refMatLib;
			var mat = ctx.scene.findMat(materials, matSelect.val());
			if ( mat != null ) {
				this.refMatLib = Reflect.field(mat, "path") + "/" + Reflect.field(mat, "mat").name;
				updateInstance();
				ctx.rebuildProperties();
			} else {
				this.refMatLib = "";
			}

			ctx.properties.undo.change(Field(this, "refMatLib", previousMatLib), function() {
				ctx.rebuildProperties();
				updateInstance();
			});
		}

		updateMatSelect();

		libSelect.change(function(_) {
			var previousMatSelect = matSelect.val();
			updateMatSelect();

			if (libSelect.val() == "" || previousMatSelect != "")
				updateMat();
		});

		matSelect.change(function(_) {
			updateMat();
		});

		materialLibrary.find(".goTo").click(function(_) {
			var mat = ctx.scene.findMat(materials, matSelect.val());
			if ( mat != null ) {
				var matName = mat.mat.name;
				hide.Ide.inst.openFile(Reflect.field(mat, "path"), null, (view) -> {
					var prefabView : hide.view.Prefab.Prefab = cast view;
					prefabView.delaySceneEditor(() -> {
						for (p in @:privateAccess prefabView.data.flatten(Prefab)) {
							if (p.name == matName) {
								prefabView.sceneEditor.selectElements([p]);
								@:privateAccess prefabView.sceneEditor.focusObjects([Std.downcast(p, hrt.prefab.Material).previewSphere]);
							}
						}
					});
				});
			}
			else if (libSelect != null) {
				var libraries = ctx.scene.listMatLibraries(this.getAbsPath());
				var lPath = "";
				for (l in libraries) {
					if (l.name == libSelect.val()) {
						lPath = l.path;
						break;
					}
				}

				if (lPath == "")
					return;

				hide.Ide.inst.openFile(lPath);
			}
		});

		materialLibrary.find(".clearOverrides").click(function(_) {
			this.overrides = [];
			updateMatSelect();
			updateMat();
		});

		ctx.properties.add(materialLibrary, this);

		var group = ctx.properties.add(new hide.Element('<div class="group" name="Material"></div>'));
		ctx.properties.addMaterial(mat, group.find('.group > .content'), function(pname) {
			Reflect.setField(props, h3d.mat.MaterialSetup.current.name, mat.props);

			if (this.refMatLib != null && this.refMatLib != "")
				addOverrideProperty(ctx, pname, true);

			ctx.onChange(this, "props");

			var fx = findParent(hrt.prefab.fx.FX);
			if(fx != null)
				ctx.rebuildPrefab(fx, true);
		});

		group.find('.content').append(new hide.Element('<dt></dt>
			<dd>
				<input title="View references to this material used as a material library" type="button" value="View references" class="view-refs"/>
			</dd>'));
		group.find(".view-refs").click(function(_) {
			var refs = findMaterialLibraryRefs(shared.currentPath, this.name);
			hide.Ide.inst.open("hide.view.RefViewer", null, null, function(view) {
				var refViewer : hide.view.RefViewer = cast view;
				refViewer.showRefs(refs, this.name, () -> {
					hide.Ide.inst.openFile(shared.currentPath, null, (v) -> {
						var prefabView = Std.downcast(v, hide.view.Prefab);
						prefabView.delaySceneEditor(() -> {
							prefabView.sceneEditor.selectElementsIndirect([this]);
						});
					});
				}, true);
			});
		});

		if( isPbr ) {
			var pbrProps : h3d.mat.PbrMaterial.PbrProps = mat.props;

			var colorMask = new hide.Element('
			<div class="group" name="Color Mask">
				<dt>Channels</dt>
					<dd>
						R <input type="checkbox" class="colorMaskR"/>
						G <input type="checkbox" class="colorMaskG"/>
						B <input type="checkbox" class="colorMaskB"/>
						A <input type="checkbox" class="colorMaskA"/>
					</dd>
			</div>');
			ctx.properties.add(colorMask, this, function(pname) {
				ctx.onChange(this, pname);
				var fx = findParent(hrt.prefab.fx.FX);
				if(fx != null)
					ctx.rebuildPrefab(fx, true);
			});

			function setBit( e : hide.Element, field : String, className : String, bitIndex : Int ) {
				var mask = e.find(className);
				var val : Int = cast Reflect.field(pbrProps, field);
				mask.prop("checked", val & (1<<bitIndex) > 0 ? true : false);
				mask.on("change", function(_) {
					var val : Int = cast Reflect.field(pbrProps, field);
					var checked : Bool = mask.prop("checked");
					Reflect.setField(pbrProps, field, checked ? val | (1 << bitIndex) : val & ~(1 << bitIndex));
					ctx.onChange(this, "props");

					ctx.properties.undo.change(Custom(function(undo) {
						if( undo )
							Reflect.setField(pbrProps, field, checked ? val & ~(1 << bitIndex) : val | (1 << bitIndex));
						else
							Reflect.setField(pbrProps, field, checked ? val | (1 << bitIndex) : val & ~(1 << bitIndex));
						mask.prop("checked", val & (1<<bitIndex) > 0 ? true : false);
					}));

					var fx = findParent(hrt.prefab.fx.FX);
					if(fx != null)
						ctx.rebuildPrefab(fx, true);
				});
			}

			setBit(colorMask, "colorMask", ".colorMaskR", 0);
			setBit(colorMask, "colorMask", ".colorMaskG", 1);
			setBit(colorMask, "colorMask", ".colorMaskB", 2);
			setBit(colorMask, "colorMask", ".colorMaskA", 3);

			var stencilParams = '
			<dt>Compare</dt>
				<dd>
					<select field="stencilCompare">
						<option value="Always">Always</option>
						<option value="Never">Never</option>
						<option value="Equal">Equal</option>
						<option value="NotEqual">NotEqual</option>
						<option value="Greater">Greater</option>
						<option value="GreaterEqual">GreaterEqual</option>
						<option value="Less">Less</option>
						<option value="LessEqual">LessEqual</option>
					</select>
				</dd>
				<dt>Stencil Fail</dt>
				<dd>
					<select field="stencilFailOp">
						<option value="Keep">Keep</option>
						<option value="Zero">Zero</option>
						<option value="Replace">Replace</option>
						<option value="Increment">Increment</option>
						<option value="IncrementWrap">IncrementWrap</option>
						<option value="Decrement">Decrement</option>
						<option value="DecrementWrap">DecrementWrap</option>
						<option value="Invert">Invert</option>
					</select>
				</dd>
				<dt>Depth Fail</dt>
				<dd>
					<select field="depthFailOp">
						<option value="Keep">Keep</option>
						<option value="Zero">Zero</option>
						<option value="Replace">Replace</option>
						<option value="Increment">Increment</option>
						<option value="IncrementWrap">IncrementWrap</option>
						<option value="Decrement">Decrement</option>
						<option value="DecrementWrap">DecrementWrap</option>
						<option value="Invert">Invert</option>
					</select>
				</dd>
				<dt>Stencil Pass</dt>
				<dd>
					<select field="stencilPassOp">
						<option value="Keep">Keep</option>
						<option value="Zero">Zero</option>
						<option value="Replace">Replace</option>
						<option value="Increment">Increment</option>
						<option value="IncrementWrap">IncrementWrap</option>
						<option value="Decrement">Decrement</option>
						<option value="DecrementWrap">DecrementWrap</option>
						<option value="Invert">Invert</option>
					</select>
				</dd>
				<dt>Read Mask</dt>
					<dd>
						<input type="checkbox" class="read7"/>
						<input type="checkbox" class="read6"/>
						<input type="checkbox" class="read5"/>
						<input type="checkbox" class="read4"/>
						<input type="checkbox" class="read3"/>
						<input type="checkbox" class="read2"/>
						<input type="checkbox" class="read1"/>
						<input type="checkbox" class="read0"/>
					</dd>
				<dt>Write Mask</dt>
					<dd>
						<input type="checkbox" class="write7"/>
						<input type="checkbox" class="write6"/>
						<input type="checkbox" class="write5"/>
						<input type="checkbox" class="write4"/>
						<input type="checkbox" class="write3"/>
						<input type="checkbox" class="write2"/>
						<input type="checkbox" class="write1"/>
						<input type="checkbox" class="write0"/>
					</dd>
				<dt>Value</dt>
					<dd>
						<input type="checkbox" class="value7"/>
						<input type="checkbox" class="value6"/>
						<input type="checkbox" class="value5"/>
						<input type="checkbox" class="value4"/>
						<input type="checkbox" class="value3"/>
						<input type="checkbox" class="value2"/>
						<input type="checkbox" class="value1"/>
						<input type="checkbox" class="value0"/>
					</dd>';
			var stencil = new hide.Element('
			<div class="group" name="Stencil">
				<dt>Enable</dt><dd><input type="checkbox" field="enableStencil"/></dd>'
				+ (pbrProps.enableStencil ? stencilParams : "") +'
			</div>');

			ctx.properties.add(stencil, pbrProps, function(pname) {
				ctx.onChange(this, "props");
				if( pname == "enableStencil" )
					ctx.rebuildProperties();
			});

			for( i in 0 ... 8 ) {
				setBit(stencil, "stencilWriteMask", ".write"+i, i);
				setBit(stencil, "stencilReadMask", ".read"+i, i);
				setBit(stencil, "stencilValue", ".value"+i, i);
			}
		}

		var dropDownMaterials = new hide.Element('
				<dl>
					<dt>Target material</dt><dd><select><option value="any">Any</option></select>
				</dl> ');
		var select = dropDownMaterials.find("select");
		var materialList = findFirstLocal3d()?.getMaterials();
		if (materialList != null) {
			for( m in materialList )
				if( m.name != null && m.name != "" )
					new hide.Element('<option>').attr("value", m.name).text(m.name).appendTo(select);
		}


		select.change(function(_) {
			var previous = materialName;
			materialName = select.val();
			var actual = materialName;
			ctx.properties.undo.change(Custom(function(undo) {
				materialName = undo ? previous : actual;
				ctx.onChange(this, null);
				ctx.rebuildProperties();
				ctx.scene.editor.queueRebuild(this);
			}));
			ctx.onChange(this, null);
			ctx.rebuildProperties();
			ctx.scene.editor.queueRebuild(this.parent);

			var fx = findParent(hrt.prefab.fx.FX);
			if(fx != null)
				ctx.rebuildPrefab(fx, true);
		});
		select.val(materialName == null ? "any" : materialName);

		var matProps = new hide.Element('<div class="group" name="Overrides">
		<dl>
			<dt>${isPbr ? "Albedo" : "Diffuse"}</dt><dd><input type="texturepath" field="diffuseMap" style="width:165px"/></dd>
			<dt>Normal</dt><dd><input type="texturepath" field="normalMap" style="width:165px"/></dd>
			<dt>Specular</dt><dd><input type="texturepath" field="specularMap" style="width:165px"/></dd>
			<dt>Wrap</dt><dd><input type="checkbox" field="wrapRepeat"/></dd>
			<dt>Color</dt><dd><input type="color" field="color"/></dd>
			<dt>Pass Name</dt><dd><input type="text" field="mainPassName"/></dd>
		</dl></div>');

		dropDownMaterials.appendTo(matProps);
		ctx.properties.add(matProps, this, function(pname) {
			ctx.onChange(this, pname);

			if (this.refMatLib != null && this.refMatLib != "")
				addOverrideProperty(ctx, pname, false);

			var fx = findParent(hrt.prefab.fx.FX);
			if(fx != null)
				ctx.rebuildPrefab(fx, true);
		});

		updateHighlightOverrides(ctx);
	}

	public function addOverrideProperty(ctx : hide.prefab.EditContext, pname : String, isMatSetupProp : Bool) {
		addOverrideProperty2(pname, isMatSetupProp);

		updateHighlightOverrides(ctx);
	}

	public function updateHighlightOverrides(ctx : hide.prefab.EditContext) {
		ctx.properties.element.find(".override").removeClass("override");
		ctx.properties.element.find(".remove-override-btn").remove();

		// Highlight field that are overrides
		for (o in overrides) {
			var idxStart = o.pname.indexOf("/");
			var fieldName = o.pname.substring(idxStart + 1);
			var el = ctx.properties.element.find('[field=${fieldName}]');
			if (el.length != 1)
				continue;

			var parentDiv = el.parent();
			while (!parentDiv.parent().is("dl") && parentDiv != null)
				parentDiv = parentDiv.parent();

			parentDiv.addClass("override");

			var label = parentDiv.children().first();
			var removeOverrideBtn = new hide.Element('<i title="Remove override" class="remove-override-btn icon ico ico-remove"></i>').insertBefore(label);
			removeOverrideBtn.css({ "cursor":"pointer" });
			removeOverrideBtn.on("click", function(_){
				overrides.remove(o);
				updateInstance();
				ctx.rebuildProperties();
			});
		}
	}

	override function getHideProps() : HideProps {
		return {
			icon : "cog",
			name : "Material",
			onResourceRenamed : function(f) {
				diffuseMap = f(diffuseMap);
				normalMap = f(normalMap);
				specularMap = f(specularMap);

				if (refMatLib != null) {
					// handle just the source file of the mat lib being renamed
					var refPath = refMatLib.substr(0,refMatLib.lastIndexOf("/"));
					var newPath = f(refPath);
					if (newPath != refPath) {
						refMatLib = newPath + refMatLib.substr(refMatLib.lastIndexOf("/"));
					} else {
						// handle the whole path being renamed (by sceneEditor.migrateMaterialLibrary)
						var old = refMatLib;
						refMatLib = f(refMatLib);
					}
				}
			},
			allowChildren: function(t) return !Prefab.isOfType(t, Material),
			// Applied to the target in game even when its parent (the target preview) is editor only
			applyTreeStyle: (p : hrt.prefab.Prefab, element : js.html.Element) -> {
				if (!this.editorOnly && findParent(hrt.prefab.fx.ShaderTarget) != null)
					element.classList.remove("editorOnly");
			}
		};
	}

	override function needUniqueName() {
		var editor = shared.editor;
		return editor != null && @:privateAccess editor.isMatLib() && parent == @:privateAccess editor.sceneData.getRoot();
	}
	#end

	override function editorAllowChild(cl) {
		return !Prefab.isOfType(cl, Material);
	}

	public function addOverrideProperty2(pname : String, isMatSetupProp : Bool) {
		// Remove previous value of this props name in overrides
		var idx = 0;
		while (idx < overrides.length) {
			if (overrides[idx].pname == (isMatSetupProp ? h3d.mat.MaterialSetup.current.name+"/"+pname : pname)) {
				overrides.remove(overrides[idx]);
				continue;
			}

			idx++;
		}

		if (isMatSetupProp) {
			var materialSetupObj = Reflect.getProperty(this.props, h3d.mat.MaterialSetup.current.name);
			var v = Reflect.getProperty(materialSetupObj, pname);
			overrides.push( { pname:h3d.mat.MaterialSetup.current.name+"/"+pname, value:v == null ? "__toremove" : v } );
		}
		else {
			overrides.push( { pname:pname, value:Reflect.field(this, pname) } );
		}
	}

	public static function hasOverride(p: Prefab) {
		if(Lambda.exists(p.children, c -> Std.isOfType(c, Material) && c.enabled))
			return true;
		if(Type.getClass(p.parent) == Object3D)
			return Lambda.exists(p.parent.children, c -> Std.isOfType(c, Material) && c.enabled);
		return false;
	}

	static var _ = Prefab.register("material", Material);
}

#if (editor || editor_hl)
class GradientFollower extends h2d.ObjectFollower {
	public var perspectiveScale : Float = 1.0;

	override function followObject() {
		super.followObject();

		if (follow == null)
			return;

		var absPos = follow.getAbsPos();
		var pos = new h3d.Vector();
		pos.set(absPos._41 + offsetX, absPos._42 + offsetY, absPos._43 + offsetZ);

		var scene = @:privateAccess follow.getScene();
		if (scene == null)
			return;

		var dToCam = scene.camera.pos.distance(pos);
		var scale = 1.0/perspectiveScale * dToCam * Math.tan(scene.camera.fovY * 0.5 * Math.PI / 180.0);
		setScale(1.0/scale);
	}
}
#end