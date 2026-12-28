package hide.comp;

enum abstract DynamicBonesScope(String) from String to String {
	var File = "file";
	var Folder = "folder";
}

class DynamicBonesEditor {
	public var element(default, null) : js.html.Element;

	var ide : hide.Ide;
	var model : hide.view.Model;
	var skin : h3d.scene.Skin;
	var isSynced : Bool;

	public function new(model : hide.view.Model, joints : Array<h3d.scene.Skin.Joint>) {
		ide = hide.Ide.inst;
		this.model = model;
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

		var folderSelect = new FileSelect(null, null, null);
		folderSelect.directory = true;
		folder.append(folderSelect.element.get(0));

		function refreshScope() {
			scope.value = model.dynamicJointsScope;
			var isFolder = model.dynamicJointsScope == DynamicBonesScope.Folder;
			folderRow.style.display = isFolder ? "" : "none";
			if (isFolder) {
				model.dynamicJointsConfFolder ??= findConfigFolder();
				folderSelect.path = model.dynamicJointsConfFolder == "" ? ide.resourceDir : model.dynamicJointsConfFolder;
			}
		}

		folderSelect.onChange = () -> {
			var prevP = model.dynamicJointsConfFolder;
			model.dynamicJointsConfFolder = folderSelect.path;
			var newP = model.dynamicJointsConfFolder;
			model.undo.change(Custom((undo) -> {
				model.dynamicJointsConfFolder = undo ? prevP : newP;
				refreshScope();
			}));
		}

		// Initialize scope
		if (model.dynamicJointsScope == null) {
			model.dynamicJointsScope = DynamicBonesScope.File;
			var defaultConf = h3d.prim.ModelDatabase.current.getDefaultDynamicBonesConfig(ide.getDirPath(model.state.path));
			var conf = @:privateAccess h3d.prim.ModelDatabase.current.getModelData(ide.getDirPath(model.state.path), model.state.path.substr(model.state.path.lastIndexOf("/") + 1), joints[0].skin.name);
			if (defaultConf != null && conf?.dynamicBones == null)
				model.dynamicJointsScope = DynamicBonesScope.Folder;
		}
		refreshScope();

		scope.onchange = () -> {
			var prev = model.dynamicJointsScope;
			var newScope : DynamicBonesScope = scope.value;
			model.dynamicJointsScope = newScope;
			refreshScope();
			model.undo.change(Custom((undo) -> {
				model.dynamicJointsScope = undo ? prev : newScope;
				refreshScope();
			}));
		}

		syncChanges.onchange = () -> {
			isSynced = !isSynced;
			model.globalState.set("dynamic-bones-sync", isSynced);
		}

		function refreshEdition() {
			var skinData = skin.getSkinData();
			var jointsData = [];
			for (j in joints) {
				for (j2 in skinData.allJoints) {
					if (j.name == j2.name)
						jointsData.push(j2);
				}
			}

			function recordUndo(oldValues : Array<h3d.anim.Skin.Joint>) {
				var newValues = cloneSkinData();
				model.undo.change(Custom((isUndo) -> {
					for (idx in 0...skinData.allJoints.length)
						skinData.allJoints[idx] = isUndo ? oldValues[idx] : newValues[idx];
					skin.setSkinData(skinData);
					refreshEdition();
				}));
			}

			// Find params that are common to the joints that are selected
			var dynJoints = [for (j in jointsData) Std.downcast(j.subs[0], h3d.anim.Skin.DynamicJoint)];
			var dynJoin = dynJoints[0];
			function hasCommonValue(param : String) {
				return Lambda.foreach(dynJoints, (j) -> Reflect.field(j, param) == Reflect.field(dynJoin, param));
			}

			var isMixedSelection = Lambda.exists(dynJoints, (j) -> (j != null) != (dynJoin != null));
			isDynamic.classList.toggle("indeterminate", isMixedSelection);
			if (!isMixedSelection)
				isDynamic.checked = dynJoin != null;

			isDynamic.onchange = () -> {
				var v = isDynamic.checked;
				var oldValues = cloneSkinData();
				for (j in jointsData)
					for (s in j.subs)
						if (!(Std.isOfType(s, h3d.anim.Skin.DynamicJoint) && v))
							toggleDynamicJoint(s, v);
				skin.setSkinData(skinData);
				recordUndo(oldValues);
				refreshEdition();
			};

			// Hide dynamic edition in certain cases
			var hasLeaf = Lambda.exists(jointsData, (j) -> j.subs[0] == null);
			element.style.display = hasLeaf ? "none" : "";
			var isEditable = !isMixedSelection && dynJoin != null;
			globalParams.style.display = isEditable ? "" : "none";
			localParams.style.display = isEditable ? "" : "none";

			// Edition of dynamic joints params
			if (dynJoin != null) {
				function setParam(param : String, v : Dynamic) {
					function apply(j : h3d.anim.Skin.Joint) {
						Reflect.setField(j, param, v);
						if (isSynced && j.subs != null) {
							for (s in j.subs)
								apply(s);
						}
					}

					var oldValues = cloneSkinData();
					for (j in jointsData)
						for (s in j.subs)
							apply(s);
					recordUndo(oldValues);
				}

				var floatInputs = ["damping" => damping, "resistance" => resistance, "stiffness" => stiffness, "slackness" => slackness];
				for (param => input in floatInputs) {
					input.placeholder = "-";
					input.value = hasCommonValue(param) ? Reflect.field(dynJoin, param) : "";
					input.onchange = () -> setParam(param, input.valueAsNumber);
				}

				var isAdditiveCommon = hasCommonValue("additive");
				additive.classList.toggle("indeterminate", !isAdditiveCommon);
				if (isAdditiveCommon)
					additive.checked = dynJoin.additive;
				additive.onchange = () -> setParam("additive", additive.checked);

				var isLockAxisCommon = hasCommonValue("lockAxis");
				if (isLockAxisCommon) {
					lockAxisX.checked = dynJoin.lockAxis.x == 1;
					lockAxisY.checked = dynJoin.lockAxis.y == 1;
					lockAxisZ.checked = dynJoin.lockAxis.z == 1;
				}
				for (input in [lockAxisX, lockAxisY, lockAxisZ]) {
					input.classList.toggle("indeterminate", !isLockAxisCommon);
					input.onchange = () -> {
						var lockAxis = new h3d.Vector(lockAxisX.checked ? 1 : 0, lockAxisY.checked ? 1 : 0, lockAxisZ.checked ? 1 : 0);
						setParam("lockAxis", lockAxis);
					}
				}

				function refreshForce(force : h3d.Vector) {
					forceX.valueAsNumber = force.x;
					forceY.valueAsNumber = force.y;
					forceZ.valueAsNumber = force.z;
				}

				refreshForce(dynJoin.globalForce);

				function onForceChanged() {
					var newGlobalForce = new h3d.Vector(forceX.valueAsNumber, forceY.valueAsNumber, forceZ.valueAsNumber);
					var oldGlobalForce = new h3d.Vector(0, 0, 0);
					for (s in skinData.allJoints) {
						var d = Std.downcast(s, h3d.anim.Skin.DynamicJoint);
						if (d == null)
							continue;

						oldGlobalForce.load(d.globalForce);
						break;
					}

					function exec(undo) {
						var force = undo ? oldGlobalForce : newGlobalForce;
						for (s in skinData.allJoints) {
							var d = Std.downcast(s, h3d.anim.Skin.DynamicJoint);
							if (d != null)
								d.globalForce.load(force);
						}

						refreshForce(force);
					}
					exec(false);
					model.undo.change(Custom(exec));
				}

				forceX.onchange = onForceChanged;
				forceY.onchange = onForceChanged;
				forceZ.onchange = onForceChanged;
			}
		}

		refreshEdition();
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
