package hide.comp;

enum abstract DynamicBonesScope(String) from String to String {
	var File = "file";
	var Folder = "folder";
}

class DynamicBonesEditor {
	public var element(default, null) : js.html.Element;

	var ide : hide.Ide;
	var model : hide.view.Model;
	var isSynced : Bool;

	var skin : h3d.scene.Skin;
	var joints : Array<h3d.scene.Skin.Joint>;

	var scope : js.html.SelectElement;
	var folderRow : js.html.Element;
	var folderSelect : FileSelect;
	var globalParams : js.html.Element;
	var localParams : js.html.Element;
	var isDynamic : js.html.InputElement;
	var additive : js.html.InputElement;
	var floatInputs : Map<String, js.html.InputElement>;
	var lockAxis : Array<js.html.InputElement>;
	var force : Array<js.html.InputElement>;

	public function new(model : hide.view.Model, joints : Array<h3d.scene.Skin.Joint>) {
		ide = hide.Ide.inst;
		this.model = model;
		this.joints = joints;
		skin = joints[0].skin;

		// Sync is used to propagate parent changes on children dynamic bones if checked
		isSynced = model.globalState.get("dynamic-bones-sync", false);

		element = js.Browser.document.createDivElement();
		hide.html.Html.build(element, <parent class="group" name="Dynamic bone">
			<dt>Scope</dt>
			<dd>
				<select id="scope">
					<option value="folder">Folder</option>
					<option value="file">Model</option>
				</select>
			</dd>
			<div id="folder-row"><dt>Folder</dt><dd id="folder"></dd></div>
			<dt>Apply changes on children</dt><dd><input id="sync-changes" type="checkbox" checked={isSynced}/></dd>
			<div id="global-params" class="group" name="Global parameters">
				<dt>Force</dt><dd class="vector"><input id="force-x" type="number"/><input id="force-y" type="number"/><input id="force-z" type="number"/></dd>
			</div>
			<div class="group" name="Local parameters">
				<dt>Is Dynamic</dt><dd><input id="is-dynamic" type="checkbox"/></dd>
				<div id="local-params">
					<dt title="Should dynamic movement be applied on existing animation movement or not">Additive</dt><dd><input type="checkbox" id="additive"/></dd>
					<dt title="Lock axis">Lock axis</dt><dd class="checkboxs"><label>X</label><input type="checkbox" id="lockAxisX"/><label>Y</label><input type="checkbox" id="lockAxisY"/><label>Z</label><input type="checkbox" id="lockAxisZ"/></dd>
					<dt title="Reduction of the amplitude of the oscillation movement">Damping</dt><dd><input id="damping" type="number" step="0.1" min="0" max="1"/></dd>
					<dt title="Reduction factor applied on globale force">Resistance</dt><dd><input id="resistance" type="number" step="0.1" min="0" max="1"/></dd>
					<dt title="Rigidity of the bone">Stiffness</dt><dd><input id="stiffness" type="number" step="0.1" min="0" max="1"/></dd>
					<dt title="Elasticity of the bone">Slackness</dt><dd><input id="slackness" type="number" step="0.1" min="0" max="1"/></dd>
				</div>
			</div>
		</parent>);

		this.scope = scope;
		this.folderRow = folderRow;
		this.globalParams = globalParams;
		this.localParams = localParams;
		this.isDynamic = isDynamic;
		this.additive = additive;
		floatInputs = ["damping" => damping, "resistance" => resistance, "stiffness" => stiffness, "slackness" => slackness];
		lockAxis = [lockAxisX, lockAxisY, lockAxisZ];
		force = [forceX, forceY, forceZ];

		folderSelect = new FileSelect(null, null, null);
		folderSelect.directory = true;
		folder.append(folderSelect.element.get(0));

		scope.onchange = onScopeChanged;
		folderSelect.onChange = onFolderChanged;
		syncChanges.onchange = onSyncChanged;
		isDynamic.onchange = onDynamicChanged;
		additive.onchange = () -> setParam("additive", additive.checked);
		for (param => input in floatInputs) {
			input.placeholder = "-";
			input.onchange = () -> setParam(param, input.valueAsNumber);
		}
		for (input in lockAxis)
			input.onchange = onLockAxisChanged;
		for (input in force)
			input.onchange = onForceChanged;

		// Initialize scope
		if (model.dynamicJointsScope == null) {
			model.dynamicJointsScope = DynamicBonesScope.File;
			var defaultConf = h3d.prim.ModelDatabase.current.getDefaultDynamicBonesConfig(ide.getDirPath(model.state.path));
			var conf = @:privateAccess h3d.prim.ModelDatabase.current.getModelData(ide.getDirPath(model.state.path), model.state.path.substr(model.state.path.lastIndexOf("/") + 1), joints[0].skin.name);
			if (defaultConf != null && conf?.dynamicBones == null)
				model.dynamicJointsScope = DynamicBonesScope.Folder;
		}

		refreshScope();
		refreshEdition();
	}

	function refreshScope() {
		scope.value = model.dynamicJointsScope;
		var isFolder = model.dynamicJointsScope == DynamicBonesScope.Folder;
		folderRow.style.display = isFolder ? "" : "none";
		if (isFolder) {
			model.dynamicJointsConfFolder ??= findConfigFolder();
			folderSelect.path = model.dynamicJointsConfFolder == "" ? ide.resourceDir : model.dynamicJointsConfFolder;
		}
	}

	function refreshEdition() {
		// Find params that are common to the joints that are selected
		var jointsData = getJointsData();
		var dynJoints = [for (j in jointsData) Std.downcast(j.subs[0], h3d.anim.Skin.DynamicJoint)];
		var dynJoin = dynJoints[0];
		function hasCommonValue(param : String) {
			return Lambda.foreach(dynJoints, (j) -> Reflect.field(j, param) == Reflect.field(dynJoin, param));
		}

		var isMixedSelection = Lambda.exists(dynJoints, (j) -> (j != null) != (dynJoin != null));
		isDynamic.classList.toggle("indeterminate", isMixedSelection);
		if (!isMixedSelection)
			isDynamic.checked = dynJoin != null;

		// Hide dynamic edition in certain cases
		var hasLeaf = Lambda.exists(jointsData, (j) -> j.subs[0] == null);
		element.style.display = hasLeaf ? "none" : "";
		var isEditable = !isMixedSelection && dynJoin != null;
		globalParams.style.display = isEditable ? "" : "none";
		localParams.style.display = isEditable ? "" : "none";

		if (dynJoin == null)
			return;

		for (param => input in floatInputs)
			input.value = hasCommonValue(param) ? Reflect.field(dynJoin, param) : "";

		var isAdditiveCommon = hasCommonValue("additive");
		additive.classList.toggle("indeterminate", !isAdditiveCommon);
		if (isAdditiveCommon)
			additive.checked = dynJoin.additive;

		var isLockAxisCommon = hasCommonValue("lockAxis");
		for (input in lockAxis)
			input.classList.toggle("indeterminate", !isLockAxisCommon);
		if (isLockAxisCommon) {
			lockAxis[0].checked = dynJoin.lockAxis.x == 1;
			lockAxis[1].checked = dynJoin.lockAxis.y == 1;
			lockAxis[2].checked = dynJoin.lockAxis.z == 1;
		}

		refreshForce(dynJoin.globalForce);
	}

	function refreshForce(value : h3d.Vector) {
		force[0].valueAsNumber = value.x;
		force[1].valueAsNumber = value.y;
		force[2].valueAsNumber = value.z;
	}

	function onScopeChanged() {
		var prev = model.dynamicJointsScope;
		var newScope : DynamicBonesScope = scope.value;
		model.dynamicJointsScope = newScope;
		refreshScope();
		model.undo.change(Custom((undo) -> {
			model.dynamicJointsScope = undo ? prev : newScope;
			refreshScope();
		}));
	}

	function onFolderChanged() {
		var prevP = model.dynamicJointsConfFolder;
		model.dynamicJointsConfFolder = folderSelect.path;
		var newP = model.dynamicJointsConfFolder;
		model.undo.change(Custom((undo) -> {
			model.dynamicJointsConfFolder = undo ? prevP : newP;
			refreshScope();
		}));
	}

	function onSyncChanged() {
		isSynced = !isSynced;
		model.globalState.set("dynamic-bones-sync", isSynced);
	}

	function onDynamicChanged() {
		var v = isDynamic.checked;
		var oldValues = cloneSkinData();
		for (j in getJointsData())
			for (s in j.subs)
				if (!(Std.isOfType(s, h3d.anim.Skin.DynamicJoint) && v))
					toggleDynamicJoint(s, v);
		skin.setSkinData(skin.getSkinData());
		recordUndo(oldValues);
		refreshEdition();
	}

	function onLockAxisChanged() {
		var value = new h3d.Vector(lockAxis[0].checked ? 1 : 0, lockAxis[1].checked ? 1 : 0, lockAxis[2].checked ? 1 : 0);
		setParam("lockAxis", value);
	}

	function onForceChanged() {
		var skinData = skin.getSkinData();
		var newGlobalForce = new h3d.Vector(force[0].valueAsNumber, force[1].valueAsNumber, force[2].valueAsNumber);
		var oldGlobalForce = new h3d.Vector(0, 0, 0);
		for (s in skinData.allJoints) {
			var d = Std.downcast(s, h3d.anim.Skin.DynamicJoint);
			if (d == null)
				continue;

			oldGlobalForce.load(d.globalForce);
			break;
		}

		function exec(undo) {
			var value = undo ? oldGlobalForce : newGlobalForce;
			for (s in skinData.allJoints) {
				var d = Std.downcast(s, h3d.anim.Skin.DynamicJoint);
				if (d != null)
					d.globalForce.load(value);
			}

			refreshForce(value);
		}
		exec(false);
		model.undo.change(Custom(exec));
	}

	function setParam(param : String, v : Dynamic) {
		function apply(j : h3d.anim.Skin.Joint) {
			Reflect.setField(j, param, v);
			if (isSynced && j.subs != null) {
				for (s in j.subs)
					apply(s);
			}
		}

		var oldValues = cloneSkinData();
		for (j in getJointsData())
			for (s in j.subs)
				apply(s);
		recordUndo(oldValues);
	}

	function recordUndo(oldValues : Array<h3d.anim.Skin.Joint>) {
		var skinData = skin.getSkinData();
		var newValues = cloneSkinData();
		model.undo.change(Custom((isUndo) -> {
			for (idx in 0...skinData.allJoints.length)
				skinData.allJoints[idx] = isUndo ? oldValues[idx] : newValues[idx];
			skin.setSkinData(skinData);
			refreshEdition();
		}));
	}

	function getJointsData() : Array<h3d.anim.Skin.Joint> {
		var jointsData = [];
		for (j in joints) {
			for (j2 in skin.getSkinData().allJoints) {
				if (j.name == j2.name)
					jointsData.push(j2);
			}
		}
		return jointsData;
	}

	function findConfigFolder() : String {
		var dir = model.state.path;
		do {
			dir = ide.getDirPath(dir);
			var content = @:privateAccess h3d.prim.ModelDatabase.current.getRootData(dir);
			var defaultConf : h3d.prim.ModelDatabase.ModelProps = Reflect.field(content, h3d.prim.ModelDatabase.DEFAULT_CONFIG_ENTRY);
			if (defaultConf?.dynamicBones != null)
				return dir;
		} while (dir != "");
		return null;
	}

	function cloneSkinData() : Array<h3d.anim.Skin.Joint> {
		var skinData = skin.getSkinData();
		var clone = skinData.allJoints.copy();
		for (idx in 0...skinData.allJoints.length) {
			clone[idx] = Type.createInstance(Type.getClass(clone[idx]), []);
			for (f in Reflect.fields(skinData.allJoints[idx]))
				Reflect.setField(clone[idx], f, Reflect.field(skinData.allJoints[idx], f));
		}

		for (idx in 0...skinData.allJoints.length) {
			clone[idx].parent = clone[skinData.allJoints.indexOf(skinData.allJoints[idx].parent)];
			if (skinData.allJoints[idx].subs == null)
				continue;
			clone[idx].subs = [for (s in skinData.allJoints[idx].subs) clone[skinData.allJoints.indexOf(s)]];
		}

		return clone;
	}

	function toggleDynamicJoint(j : h3d.anim.Skin.Joint, isDynamic : Bool) {
		var newJ = isDynamic ? new h3d.anim.Skin.DynamicJoint() : new h3d.anim.Skin.Joint();
		newJ.index = j.index;
		newJ.name = j.name;
		newJ.bindIndex = j.bindIndex;
		newJ.splitIndex = j.splitIndex;
		newJ.defMat = j.defMat;
		newJ.transPos = j.transPos;
		newJ.parent = j.parent;
		newJ.follow = j.follow;
		newJ.subs = j.subs;
		newJ.offsets = j.offsets;
		newJ.offsetRay = j.offsetRay;
		newJ.retargetAnim = j.retargetAnim;
		skin.getSkinData().allJoints[j.index] = newJ;

		var idx = j.parent?.subs.indexOf(j);
		j.parent?.subs.remove(j);
		j.parent?.subs.insert(idx, newJ);
		if (j.subs != null)
			for (sub in j.subs)
				sub.parent = newJ;

		if (!isDynamic) {
			// Dynamic bone can't exist with a non-dynamic parent. Check
			// whether or not a sibling bone is dynamic too (meaning that
			// we can't set parent to static bone)

			if (j.parent != null) {
				for (idx in 0...j.parent.subs.length) {
					if (Std.isOfType(j.parent.subs[idx], h3d.anim.Skin.DynamicJoint))
						toggleDynamicJoint(j.parent.subs[idx], isDynamic);
				}

				if (Std.isOfType(j.parent, h3d.anim.Skin.DynamicJoint))
					toggleDynamicJoint(j.parent, isDynamic);
			}

			if (isSynced) {
				for (idx in 0...j.subs.length)
					toggleDynamicJoint(j.subs[idx], isDynamic);
			}
		}
		else {
			for (idx in 0...j.subs.length)
				toggleDynamicJoint(j.subs[idx], isDynamic);
		}
	}
}
