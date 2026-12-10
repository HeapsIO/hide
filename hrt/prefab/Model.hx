package hrt.prefab;

@:prefabIcon(HuiRes.ui.icons.prefab.model)
@:prefabHideInAddMenu
@:prefabClean
class Model extends Object3D {

	@:s public var animation : Null<String>;
	@:s var lockAnimation : Bool = false;
	@:s var retargetAnim : Bool = false;
	@:s var randomStart : Bool = false;
	@:s var retargetIgnore : String;

	public function new(parent, shared: ContextShared) {
		super(parent, shared);
		#if editor
		useAutoCollide = true;
		#end
	}

	override function getPreloadFiles() {
		var files = super.getPreloadFiles();
		if( animation != null && animation != source ) files.push(animation);
		return files;
	}

	override function save() : Dynamic {
		if( retargetIgnore == "" ) retargetIgnore = null;
		return super.save();
	}

	override function makeObject(parent3d:h3d.scene.Object):h3d.scene.Object {
		if( source == null)
			return super.makeObject(parent3d);

		#if editor
		try {
		#end
			var obj : h3d.scene.Object;
			try {
				obj = shared.loadModel(source);
			} catch(e : hxd.res.NotFound) {
				throw 'Could not load model $source needed in ${shared.currentPath} \n\n ${e}';
			}

			if (obj.defaultTransform != null && children.length > 0) {
				obj.name = "root";
				var root = new h3d.scene.Object();
				root.name = name;
				root.addChild(obj);
				obj = root;
			}
			#if (editor || editor_hl)
			for(m in obj.getMeshes())
				if( !Std.isOfType(m,h3d.scene.Skin) )
					m.cullingCollider = new h3d.col.ObjectCollider(m, m.primitive.getBounds().toSphere());
			#end
			if( retargetAnim ) applyRetarget(obj);

			parent3d.addChild(obj);

			if( animation != null ) {
				var a = shared.loadAnimation(animation);
				if( a == null )
					throw('Missing animation file $animation');
				obj.playAnimation(a);
				if (randomStart)
					obj.currentAnimation.setFrame(hxd.Math.random(obj.currentAnimation.frameCount));
			}

			if (obj.currentAnimation != null) {
				for (o in obj.currentAnimation.getObjects()) {
					if (o?.targetObject == obj)
						o.objectName = name;
				}
			}

			obj.name = name;

			return obj;
		#if editor
		} catch( e : Dynamic ) {
			hide.Ide.inst.quickError("Could not load model " + source + ": " + e.message);
		}
		#end
		return new h3d.scene.Object(parent3d);
	}

	function applyRetarget( obj : h3d.scene.Object ) {
		if( !retargetAnim )
			return;
		var ignorePrefix = [], ignoreNames = new Map();
		if( retargetIgnore != null ) {
			for( i in retargetIgnore.split(",") ) {
				if( i.charCodeAt(i.length-1) == "*".code )
					ignorePrefix.push(i.substr(0,-1));
				else
					ignoreNames.set(i, true);
			}
		}
		for( o in obj.getMeshes() ) {
			var sk = Std.downcast(o, h3d.scene.Skin);
			if( sk == null ) continue;
			for( j in sk.getSkinData().allJoints ) {
				var ignored = ignoreNames.get(j.name);
				if( ignored ) continue;
				for( i in ignorePrefix )
					if( StringTools.startsWith(j.name,i) ) {
						ignored = true;
						break;
					}
				if( !ignored )
					j.retargetAnim = true;
			}
		}
	}

	/** True if name is empty or was generated from `src` by the editor (see getDefaultEditorName) **/
	function isAutoName(src : String) {
		if( name == "" ) return true;
		if( src == null ) return false;

		var file = new haxe.io.Path(src).file;
		var prefix = ~/_+[0-9]+$/.replace(name, "");
		return name == file || prefix == file.split(" ")[0].split("-")[0];
	}

	override function edit2(ctx: hrt.prefab.EditContext2) {
		super.edit2(ctx);

		var anims : Array<hide.kit.Select.SelectEntry> = [
			for (anim in ctx.listModelAnimations(source)) {value: anim, label: ctx.animName(anim)}
		];

		var txt = "For model -> prefab conversion and Change all, switch back to the old inspector. These feature will be reworked in hide hl";
		ctx.build(
			<category("Animation")>
				<text(txt)/>
				<file label="Model" type={"model"} field={source} id="fileSource" />
				<select(anims) field={animation} onValueChange={(_) -> ctx.rebuildPrefab(this);} disabled={anims.length == 0}/>
			</category>
		);

		var oldSource = source;
		fileSource.onValueChange = (_) -> {
			if( isAutoName(oldSource) ) {
				this.name = new haxe.io.Path(source).file;
				ctx.rebuildTree(this);
			}
			oldSource = source;

			animation = null;
			ctx.rebuildPrefab(this);
			ctx.rebuildInspector();
		}
	}

	#if (editor || editor_hl)

	override function onEditorTreeChanged(child:Prefab):hrt.prefab.Prefab.TreeChangedResult {

		// Correctly handle changes in hierachy in case the model has a default transform
		if (Std.downcast(child, Object3D) != null) {
			return Rebuild;
		}
		return super.onEditorTreeChanged(child);
	}

	#end

	#if editor

	override function edit( ctx : hide.prefab.EditContext ) {
		super.edit(ctx);
		var props = ctx.properties.add(new hide.Element('
			<div class="group" name="Animation">
				<dl>
					<dt>Model</dt><dd id="source-select"></dd>
					<dt/><dd><input type="button" value="Change All" id="changeAll"/></dd>
					<dt>Animation</dt><dd><input id="anim" value="--- Choose ---"></dd>
					<dt title="Don\'t save animation changes">Lock</dt><dd><input type="checkbox" field="lockAnimation"></dd>
					<dt title="Randomize the start time of the animation">Random Start</dt><dd><input type="checkbox" field="randomStart"></dd>
					<dt>Retarget</dt><dd><input type="checkbox" field="retargetAnim"></dd>
					<dt>Retarget Ignore</dt><dd><input type="text" field="retargetIgnore"></dd>
				</dl>
			</div>
		'),this, function(pname) {
			if( pname == "retargetIgnore" && ctx.properties.isTempChange ) return;
			if (pname == "randomStart") @:privateAccess ctx.scene.editor.rebuild(this);

			ctx.onChange(this, pname);
		});

		function change(toRemove : hrt.prefab.Object3D, toAddPath : String, undo : Bool) {
			var targetClass : Class<Prefab> = (undo ? Model : Reference);
			toRemove.editorRemoveObjects();

			var toAdd = toRemove.editorConvert(targetClass);
			toAdd.source = toAddPath;

			ctx.scene.editor.queueRebuild(toAdd);
		}

		function changeToReference(source : hrt.prefab.Object3D, path : String) {
			var oldPath = source.source;
			var parent = source.parent;
			var idxToRemove = source.parent.children.indexOf(source);

			function exec(undo : Bool) {
				var toRemovePath = undo ? path : oldPath;
				var toAddPath = undo ? oldPath : path;
				var toRemove = undo ? Std.downcast(parent.children[idxToRemove], hrt.prefab.Reference) : Std.downcast(parent.children[idxToRemove], hrt.prefab.Object3D);
				if (toRemove != null && toRemove.source == toRemovePath)
					change(toRemove, toAddPath, undo);

				@:privateAccess ctx.scene.editor.refreshTree(SceneTree);
				ctx.scene.editor.selectElements([parent.children[idxToRemove]], NoHistory);
			}

			exec(false);
			@:privateAccess ctx.scene.editor.undo.change(Custom(exec));
		}

		function changeAllToReferences(source : hrt.prefab.Object3D, path : String) {
			var oldPath = source.source;

			function exec(undo : Bool) {
				@:privateAccess var all = ctx.scene.editor.sceneData.all();
				for (child in all) {
					var toRemovePath = undo ? path : oldPath;
					var toAddPath = undo ? oldPath : path;
					var toRemove = undo ? Std.downcast(child, hrt.prefab.Reference) : Std.downcast(child, hrt.prefab.Object3D);
					if (toRemove != null && toRemove.source == toRemovePath)
						change(toRemove, toAddPath, undo);
				}

				@:privateAccess ctx.scene.editor.refreshTree(SceneTree);
				ctx.scene.editor.selectElements([], NoHistory);
			}

			exec(false);
			@:privateAccess ctx.scene.editor.undo.change(Custom(exec));
		}

		function changeAllModels(source : hrt.prefab.Object3D, path : String) {
			var root = getRoot(true);
			var oldPath = source.source;
			var sameModels = root.findAll(Model, (model: Model) -> model.source == oldPath);

			var exec = function(isUndo: Bool) {
				for (model in sameModels) {
					model.source = isUndo ? oldPath : path;
					model.name = "";
					@:privateAccess ctx.scene.editor.autoName(model);
					model.editorRemoveObjects();
					model.make();
				}
			};

			exec(false);
			@:privateAccess ctx.scene.editor.undo.change(Custom(exec));
		}

		var sourceSelect = new hide.comp.FileSelect(["hmd", "fbx", "l3d", "prefab"], null, null);
		sourceSelect.element.appendTo(ctx.properties.element.find('#source-select'));
		sourceSelect.path = this.source;
		sourceSelect.onChange = function() {
			if (sourceSelect.path.lastIndexOf('.prefab') >= 0) {
				changeToReference(this, sourceSelect.path);
			}
			else {
				var oldS = this.source;
				var newS = sourceSelect.path;
				var oldName = this.name;
				var newName = isAutoName(oldS) ? new haxe.io.Path(newS).file : oldName;
				function exec(undo : Bool) {
					var s = undo ? oldS : newS;
					this.source = s;
					sourceSelect.path = s;
					if( oldName != newName ) {
						this.name = undo ? oldName : newName;
						@:privateAccess ctx.scene.editor.refreshTree(SceneTree);
					}
					ctx.scene.editor.queueRebuild(this);
				}
				exec(false);
				ctx.properties.undo.change(Custom(exec));
			}
		};

		var changeAllbtn = props.find("#changeAll");
		changeAllbtn.on("click",function() hide.Ide.inst.chooseFile(["fbx", "l3d", "prefab"] , function (path) {
			if (path.lastIndexOf('.prefab') >= 0)
				changeAllToReferences(this, path);
			else
				changeAllModels(this, path);
		}));


		var anims = try ctx.scene.listAnims(source) catch(e: Dynamic) [];
		var elts: Array<hide.comp.Dropdown.Choice> = [];
		for( a in anims )
			elts.push({id : ctx.ide.makeRelative(a), ico : null, text : ctx.scene.animationName(a), classes : ["compact"]});


		var select = new hide.comp.Select(null, props.find("#anim"), elts);
		select.value = animation;
		select.onChange = function(newAnim : String) {
			var models : Array<Model> = [];
			for (p in ctx.scene.editor.getSelection())
				if (Std.isOfType(p, Model))
					models.push(cast p);

			var prevAnims = [];
			for (idx => m in models) {
				var v = newAnim;
				prevAnims[idx] = m.animation;
				var obj = m.local3d;
				ctx.scene.setCurrent();
				if( v == "" ) {
					m.animation = null;
					obj.stopAnimation();
				} else {
					obj.playAnimation(m.shared.loadAnimation(v)).loop = true;
					if( lockAnimation ) return;
					m.animation = v;
				}
			}

			ctx.properties.undo.change(Custom(function(undo) {
				for (idx => m in models) {
					var obj = m.local3d;
					m.animation = undo ? prevAnims[idx] : newAnim;
					if( m.animation == null ) {
						obj.stopAnimation();
					} else {
						obj.playAnimation(m.shared.loadAnimation(m.animation)).loop = true;
					}
					select.value = m.animation;
				}
			}));
		};
	}

	override function getHideProps() : hide.prefab.HideProps {
		return {
			icon : "cube", name : "Model", fileSource : ["fbx","hmd"],
			allowChildren : function(t) return Prefab.isOfType(t,Object3D) ||
				Prefab.isOfType(t,Material) ||
				Prefab.isOfType(t,MaterialSelector) ||
				Prefab.isOfType(t,Shader) ||
				Prefab.isOfType(t, hrt.prefab.fx.AnimEvent),
			onResourceRenamed : function(f) animation = f(animation),
		};
	}
	#end

	override function editorAllowChild(cl) {
		return Prefab.isOfType(cl,Object3D) ||
				Prefab.isOfType(cl,Material) ||
				Prefab.isOfType(cl,MaterialSelector) ||
				Prefab.isOfType(cl,Shader) ||
				Prefab.isOfType(cl, hrt.prefab.fx.AnimEvent);
	}

	static var _ = Prefab.register("model", Model);

}