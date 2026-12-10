package hrt.prefab.l3d;

@:prefabIcon(HuiRes.ui.icons.prefab.constraint)
@:prefabCategory("3D")
@:prefabClean
class Constraint extends Prefab {

	@:s public var object(default,null) : String;
	@:s public var target(default,null) : String;
	@:s public var positionOnly(default,null) : Bool;

	var isMade = false;
	var followObject : h3d.scene.Object;

	public function apply(root : h3d.scene.Object = null) : Bool {
		if (followObject != null)
			followObject.follow = null;
		followObject = null;

		var binds = getBindedObjects(root);
		if( binds.object != null && binds.target != null ){
			#if editor
			var p = binds.target;
			while(p != null) {
				if (p == binds.object) {
					target = null;
					return false;
				}
				p = p.follow ?? p.parent;
			}
			#end
			binds.object.follow = binds.target;
			binds.object.followPositionOnly = positionOnly;
			followObject = binds.object;
		}
		return true;
	}

	function getBindedObjects(root : h3d.scene.Object) : { object : h3d.scene.Object, target : h3d.scene.Object } {
		var res = { object : null, target : null };
		if (object != null && object.length > 0)
			res.object = root != null ? root.getObjectByName(object.split(".").pop()) : locateObject(object);
		if (target != null && target.length > 0)
				res.target = root != null ? root.getObjectByName(target.split(".").pop()) : locateObject(target);
		return res;
	}

	override function makeInstance() {
		isMade = true;
		apply();
	}

	override function editorRemoveInstanceObjects() : Void {
		if (followObject != null)
			followObject.follow = null;
		followObject = null;
		isMade = false;
		super.editorRemoveInstanceObjects();
	}

	override function onEditorAnyRebuild() : Void {
		if (isMade)
			apply();
	}

	override function updateInstance(?propName : String) {
		super.updateInstance(propName);
		if (isMade)
			apply();
	}

	override function edit2(ctx: hrt.prefab.EditContext2) {
		function checkLoop(_:Bool) {
			if (!apply()) {
				ctx.quickError("Loop detected in constraints");
				ctx.rebuildInspector();
			}

			ctx.rebuildTree(this);
		}

		ctx.build(
			<category("Constraint")>
				<object-3d-ref field={object} onValueChange={checkLoop}/>
				<object-3d-ref field={target} onValueChange={checkLoop}/>
				<checkbox field={positionOnly} onValueChange={checkLoop}/>
			</category>
		);
	}

	#if editor
	override function getHideProps() : hide.prefab.HideProps {
		return {
			icon : "lock",
			name : "Constraint",
			applyTreeStyle: (p : hrt.prefab.Prefab, element : js.html.Element) -> {
				var binds = getBindedObjects(null);
				if (binds.object != null && binds.target != null) {
					element.classList.remove("warning");
					element.title = this.name;
					return;
				}
				element.classList.add("warning");
				element.title = "Constraint should have 2 objects binded to work!";
			}
		};
	}

	override function edit(ctx:hide.prefab.EditContext) {
		var curObj = getRoot().locateObject(object);
		var props = ctx.properties.add(new hide.Element('
			<dl>
				<dt title="Object to constraint">Object</dt><dd><select field="object"><option value="">-- Choose --</option></select>
				<dt title="Destination object or joint to constraint to">Target</dt><dd><select field="target"><option value="">-- Choose --</option></select>
				<dt>Position Only</dt><dd><input type="checkbox" field="positionOnly"/></dd>
			</dl>
		'),this, function(_) {
			if( curObj != null ) curObj.follow = null;
			if (!apply()) {
				hide.Ide.inst.quickError("Loop detected in constraints");
				ctx.rebuildProperties();
			}
			curObj = getRoot().locateObject(object);

			var itemData = @:privateAccess ctx.scene.editor.sceneTree.getTreeItemData(this);
			if (itemData != null)
				@:privateAccess ctx.scene.editor.sceneTree.applyStyle(this, itemData.element);
		});

		for( select in [props.find("[field=object]"), props.find("[field=target]")] ) {
			for( path in ctx.getNamedObjects() ) {
				var parts = path.split(".");
				var opt = new hide.Element("<option>").attr("value", path).html([for( p in 1...parts.length ) "&nbsp; "].join("") + parts.pop());
				select.append(opt);
			}
			select.val(Reflect.field(this, select.attr("field")));
		}
	}
	#end

	static var _ = Prefab.register("constraint", Constraint);

}