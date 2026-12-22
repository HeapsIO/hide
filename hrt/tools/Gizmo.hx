package hrt.tools;
import hxd.Math;
import hxd.Key as K;

enum EditMode {
	Full;
	Selection;
	Translation;
	Rotation;
	Scale;
}

enum Handle {
	XArrow;
	YArrow;
	ZArrow;
	XRing;
	YRing;
	ZRing;
	XYPlane;
	XZPlane;
	YZPlane;
	Center;
}

class RotateAxisShader extends hxsl.Shader {
	static var SRC = {
		@global var camera : {
			@var var dir : Vec3;
		};
		@global var global : {
			@perObject var modelView : Mat4;
		};

		var transformedPosition : Vec3;
		var modelView : Mat4;
		var pixelColor : Vec4;

		function fragment() {
			var center = vec3(global.modelView[0].w, global.modelView[1].w, global.modelView[2].w);
			var camDir = camera.dir * -1;
			var dot = dot(camDir, (center - transformedPosition).normalize());
			pixelColor.a = ceil(clamp(dot, -0.15, 1) + 0.15);
		}
	}
}

class RotateSphereShader extends hxsl.Shader {
	static var SRC = {
		@global var camera : {
			@var var dir : Vec3;
		};
		@global var global : {
			@perObject var modelView : Mat4;
		};

		var transformedPosition : Vec3;
		var modelView : Mat4;
		var pixelColor : Vec4;

		function fragment() {
			var center = vec3(global.modelView[0].w, global.modelView[1].w, global.modelView[2].w);
			var camDir = camera.dir * -1;
			var dot = dot(camDir, (center - transformedPosition).normalize());
			pixelColor.a = dot < 0.2 && dot > -0.2 ? 1 : 0;
		}
	}
}

class Gizmo extends h3d.scene.Object {
	public static final X_COLOR = 0xfff44336;
	public static final Y_COLOR = 0xff4dae51;
	public static final Z_COLOR = 0xff2196f3;
	public static final DEFAULT_COLOR = 0xFFAAAAAA;

	#if hui
	static public var gizmoSwitchModeCommand = new hrt.ui.HuiCommands.HuiCommand("Gizmo Switch Mode", {key: hxd.Key.SPACE});
	static public var gizmoSelectCommand = new hrt.ui.HuiCommands.HuiCommand("Gizmo Select", {key: hxd.Key.V});
	static public var gizmoTranslateCommand = new hrt.ui.HuiCommands.HuiCommand("Gizmo Translate", {key: hxd.Key.W});
	static public var gizmoRotateCommand = new hrt.ui.HuiCommands.HuiCommand("Gizmo Rotate", {key: hxd.Key.E});
	static public var gizmoScaleCommand = new hrt.ui.HuiCommands.HuiCommand("Gizmo Scale", {key: hxd.Key.R});
	#end

	public var mode : EditMode = Translation;

	#if editor
	/** Stores `isLocalTransform` when set **/
	public var state : hide.tools.EditorState;
	#end

	@:isVar public var isLocalTransform(get, set) : Bool = false;
	function get_isLocalTransform() {
		#if editor
		if (state != null)
			return state.get("localTransform", false);
		#end
		return isLocalTransform;
	}

	function set_isLocalTransform(v) {
		var changed = v != get_isLocalTransform();
		isLocalTransform = v;

		#if editor
		if (state != null) {
			if (v)
				state.set("localTransform", v);
			else
				state.remove("localTransform");
		}
		#end

		if (changed)
			onChangeTransformSpace(v);
		return v;
	}

	public var isDragged(default, null) : Bool = false;
	public var onStartMove : Handle -> Void;
	// offsetPosition & offsetRotation are in absolute coordinates
	// offsetScale is in local coordinate
	public var onMove : (offsetPosition: h3d.Vector, offsetRotation: h3d.Quat, offsetScale: h3d.Vector) -> Void;
	public var onFinishMove : Void -> Void;
	public var onCancelMove : Void -> Void;

	var window(get, never) : hxd.Window;
	function get_window() return @:privateAccess getScene().window;
	var mouseX(get,never) : Float;
	function get_mouseX() return @:privateAccess getScene().events.mouseX;
	var mouseY(get,never) : Float;
	function get_mouseY() return @:privateAccess getScene().events.mouseY;
	var mouseLock(get, set) : Bool;
	function get_mouseLock() return @:privateAccess window.mouseMode != Absolute;
	function set_mouseLock(v : Bool) {
		@:privateAccess window.mouseMode = v ? AbsoluteUnbound(true) : Absolute;
		return v;
	}

	var gizmo : h3d.scene.Object;
	var rotateAxisShader : RotateAxisShader = new RotateAxisShader();
	var objects : Array<h3d.scene.Object> = [];
	var initialAbsPos : h3d.Matrix;
	var initialRay : h3d.col.Ray;
	var initialMousePos : h2d.col.Point;
	var initialGizmoScale : Float;
	var interactives : Array<h3d.scene.Interactive> = [];

	public function new(parent: h3d.scene.Object) {
		super(parent);
		gizmo = loadGizmoModel();
		addChild(gizmo);
		translationMode();
	}

	public function update(dt : Float) {
		var cam = this.getScene().camera;
		var abs = gizmo.getAbsPos();
		var gpos = abs.getPosition();

		// get distance from the camera plane
		var toCam = cam.pos.sub(gpos);
		var camForward = cam.getForward();
		var proj = camForward.scaled(camForward.dot(toCam));

		var distToCam = proj.length();
		if (hxd.Math.isNaN(distToCam))
			distToCam = 1000000000.0;
		var engine = h3d.Engine.getCurrent();
		var ratio = 250 / engine.height;
		var scale = ratio * distToCam * Math.tan(cam.fovY * 0.5 * Math.PI / 180.0);
		if (cam.orthoBounds != null) {
			scale = ratio * (cam.orthoBounds.xSize) * 0.5;
		}

		gizmo.setScale(scale);

		var interactable = distToCam > cam.zNear;
		for (i in interactives)
			i.visible = interactable;
	}


	public function moveToObjects(objs : Array<h3d.scene.Object>) {
		objects = objs;
		updateTransformSpace();

		// Find centroid of objects
		var centroid = new h3d.col.Point(0, 0, 0);
		for (o in objects) {
			var p = o.getAbsPos().getPosition();
			centroid.x += p.x;
			centroid.y += p.y;
			centroid.z += p.z;
		}
		centroid.x /= objects.length;
		centroid.y /= objects.length;
		centroid.z /= objects.length;

		setPosition(centroid.x, centroid.y, centroid.z);
	}

	public function isGizmo(obj : h3d.scene.Object) {
		return gizmo.findAll((f) -> f).contains(obj);
	}

	public function setVisible(visible : Bool) {
		this.gizmo.visible = visible;
	}

	public function isVisible() {
		return this.gizmo.visible;
	}


	public function switchMode() {
		switch (mode) {
 			case Translation:
 				rotationMode();
			case Rotation:
				scalingMode();
			case Scale:
				selectionMode();
			case Selection:
				translationMode();
			case Full:
		}
	}

	public function selectionMode() {
		for (o in gizmo.getMeshes()) {
			o.visible = false;
		}

		mode = Selection;
		updateTransformSpace();
		onChangeMode(mode);
	}

	public function translationMode() {
		for (o in gizmo.getMeshes()) {
			if (o.name == null) continue;
			var visible = o.name.indexOf("_Translate") >= 0
			|| o.name.indexOf("_Branch") >= 0
			|| o.name.indexOf("_Plane") >= 0;
			o.visible = visible;
		}

		mode = Translation;
		updateTransformSpace();
		onChangeMode(mode);
	}

	public function rotationMode() {
		for (o in gizmo.getMeshes()) {
			if (o.name == null) continue;
			var visible = o.name.indexOf("_Rotate") >= 0;
			o.visible = visible;
		}

		mode = Rotation;
		updateTransformSpace();
		onChangeMode(mode);
	}

	public function scalingMode() {
		for (o in gizmo.getMeshes()) {
			var visible = o.name.indexOf("_Scale") >= 0
			|| o.name.indexOf("_Branch") >= 0
			|| o.name.indexOf("_Plane") >= 0;
			o.visible = visible;
		}
		mode = Scale;
		updateTransformSpace();
		onChangeMode(mode);
	}

	#if editor
	public function bindHideKeys(keys : hide.ui.Keys) {
		keys.register("sceneeditor.selectionMode", selectionMode);
		keys.register("sceneeditor.translationMode", translationMode);
		keys.register("sceneeditor.rotationMode", rotationMode);
		keys.register("sceneeditor.scalingMode", scalingMode);
		keys.register("sceneeditor.switchMode", switchMode);
		keys.register("sceneeditor.localTransformsToggle", () -> isLocalTransform = !isLocalTransform);
	}
	#end

	public function updateTransformSpace() {
		var localEuler = getGizmoLocalRotation();
		if (isLocalTransform || mode.match(Scale))
			setRotation(localEuler.x, localEuler.y, localEuler.z);
		else
			setRotation(0, 0, 0);
	}


	function startMove(handle: Handle) {
		initialAbsPos = this.getAbsPos().clone();
		initialGizmoScale = gizmo.scaleX;
		if (onStartMove != null)
			onStartMove(handle);

		if (mode == Scale)
			mouseLock = true;

		initialMousePos = new h2d.col.Point(mouseX, mouseY);
		var scene = getScene();
		initialRay = scene.camera.rayFromScreen(mouseX, mouseY, scene.scenePosition?.width ?? -1, scene.scenePosition?.height ?? -1);
		isDragged = true;
	}

	function move(handle: Handle) {
		if (onMove != null) {
			var initialPosition = initialAbsPos.getPosition();
			var initialRotation = new h3d.Quat();
			initialRotation.initRotateMatrix(initialAbsPos);
			var scene = getScene();
			var ray = scene.camera.rayFromScreen(mouseX, mouseY, scene.scenePosition?.width ?? -1, scene.scenePosition?.height ?? -1);
			var forward = scene.camera.getForward() * -1;
			if (isLocalTransform || mode == Scale)
				forward.transform3x3(initialRotation.toMatrix());
			var planeNormal = switch(handle) {
				case XYPlane: initialAbsPos.up();
				case XZPlane: initialAbsPos.right();
				case YZPlane: initialAbsPos.front();
				case XArrow:
					forward.x = 0;
					if (isLocalTransform || mode == Scale)
						forward.transform3x3(initialRotation.toMatrix().getInverse());
					forward.normalized();
				case YArrow:
					forward.y = 0;
					if (isLocalTransform || mode == Scale)
						forward.transform3x3(initialRotation.toMatrix().getInverse());
					forward.normalized();
				case ZArrow:
					forward.z = 0;
					if (isLocalTransform || mode == Scale)
						forward.transform3x3(initialRotation.toMatrix().getInverse());
					forward.normalized();
				default: initialRay.getDir();
			}

			var dragPlane = h3d.col.Plane.fromNormalPoint(planeNormal, initialPosition);
			var deltaPosition : h3d.col.Point = null;
			var deltaRotation : h3d.Quat = null;
			var deltaScale : h3d.Vector = null;

			var delta = ray.intersect(dragPlane) - initialRay.intersect(dragPlane);
			var axis = switch (handle) {
				case XArrow, XRing:
					initialAbsPos.front();
				case YArrow, YRing:
					initialAbsPos.right();
				case ZArrow, ZRing:
					initialAbsPos.up();
				default:
					null;
			}

			var speedFactor = hxd.Key.isDown(K.SHIFT) ? 0.08 : 1.0;
			switch (mode) {
				case Full, Selection:
				case Translation:
					if (axis != null)
						delta = delta.dot(axis) * axis;
					deltaPosition = new h3d.Vector(snap(delta.x, mode), snap(delta.y, mode), snap(delta.z, mode));
					deltaPosition *= speedFactor;
					setPosition(initialPosition.x + deltaPosition.x, initialPosition.y + deltaPosition.y, initialPosition.z + deltaPosition.z);
				case Rotation:
					var v1 = initialPosition.sub(initialRay.intersect(dragPlane)).normalized();
					var v2 = initialPosition.sub(ray.intersect(dragPlane)).normalized();
					var angle = snap(Math.atan2(v1.cross(v2).dot(axis), v1.dot(v2)), Rotation);
					angle *= speedFactor;
					deltaRotation = new h3d.Quat();
					deltaRotation.initRotateAxis(axis.x, axis.y, axis.z, angle);
					var localQuat = new h3d.Quat();
					localQuat.multiply(deltaRotation, initialRotation);
					setRotationQuat(localQuat);
				case Scale:
					delta *= 1.0 / initialGizmoScale;
					if (handle == Center) {
						var v = new h2d.col.Point(mouseX, mouseY) - initialMousePos;
						v.y *= -1;
						v.normalize();
						var d = new h2d.col.Point(1, 1);
						d.normalize();

						var f = d.dot(v);
						var margin = 0.4;
						f = f < margin && f > -margin ? f / margin : f < 0 ? -1 : 1;

						var s = snap((delta.length() * f * speedFactor * 0.5) + 1, mode);
						deltaScale = new h3d.Vector(s, s, s);
					}
					else {
						if (axis != null)
							delta = delta.dot(axis) * axis;
						delta = delta.transformed3x3(initialRotation.toMatrix().getInverse());
						if (handle == XYPlane) {
							var max = Math.abs(delta.x) > Math.abs(delta.y) ? delta.x : delta.y;
							delta.x = delta.y = max;
						}
						if (handle == XZPlane) {
							var max = Math.abs(delta.x) > Math.abs(delta.z) ? delta.x : delta.z;
							delta.x = delta.z = max;
						}
						if (handle == YZPlane) {
							var max = Math.abs(delta.y) > Math.abs(delta.z) ? delta.y : delta.z;
							delta.y = delta.z = max;
						}
						delta *= speedFactor;
						deltaScale = new h3d.Vector(snap((delta.x * 0.5) + 1, mode), snap((delta.y * 0.5) + 1, mode), snap((delta.z * 0.5) + 1, mode));
					}
			}

			onMove(deltaPosition, deltaRotation, deltaScale);
		}
	}

	function endMove() {
		mouseLock = false;
		isDragged = false;
		@:privateAccess getScene()?.events?.stopCapture();
	}

	function finishMove() {
		endMove();
		if (onFinishMove != null)
			onFinishMove();
	}

	function cancelMove() {
		endMove();
		setTransform(initialAbsPos);
		if (onCancelMove != null)
			onCancelMove();
	}


	function loadGizmoModel() : h3d.scene.Object {
		var engine = h3d.Engine.getCurrent();
		@:privateAccess var model : hxd.fmt.hmd.Library = engine.resCache.get(Gizmo);
		if (model == null) {
			model = hxd.res.Embed.getResource("hrt/tools/res/gizmo.hmd").toModel().toHmd();
			@:privateAccess engine.resCache.set(Gizmo, model);
		}

		gizmo = model.makeObject();

		for (o in gizmo.getMeshes()) {
			var axis = getAxis(o.name);
			var isPlane = o.name.indexOf("Plane") >= 0;

			var mat = o.getMaterials()[0];
			mat.props = h3d.mat.MaterialSetup.current.getDefaults("ui");
			mat.mainPass.blend(SrcAlpha, OneMinusSrcAlpha);
			mat.mainPass.culling = None;
			mat.mainPass.depth(true, Always);
			mat.mainPass.setPassName("ui");
			if (o.name.indexOf("Rotate") >= 0)
				mat.mainPass.addShader(rotateAxisShader);
			var color = (switch (axis) {
				case 0: X_COLOR;
				case 1: Y_COLOR;
				case 2: Z_COLOR;
				case _: DEFAULT_COLOR;
			});
			mat.color.setColor(color);
			var interactive = new h3d.scene.Interactive(getHandleCollider(o, axis), o);
			interactives.push(interactive);
			interactive.priority = o.name.indexOf("Full_Scale") >= 0 ? 101 : 100;
			interactive.onOver = function(e : hxd.Event) {
				e.propagate = false;
				updateHighlight();
			}
			interactive.onOut = function(e : hxd.Event) {
				e.propagate = false;
				updateHighlight();
			}
			interactive.onPush = function(e) {
				if (e.button != hxd.Key.MOUSE_LEFT || isDragged)
					return;

				var handle : Handle = null;
				if (axis == 0)
					handle = mode == Rotation ? XRing : isPlane ? YZPlane : XArrow;
				else if (axis == 1)
					handle = mode == Rotation ? YRing : isPlane ? XZPlane : YArrow;
				else if (axis == 2)
					handle = mode == Rotation ? ZRing : isPlane ? XYPlane : ZArrow;
				else
					handle = Center;

				startMove(handle);
				@:privateAccess getScene().events.startCapture((e) -> {
					if (e.kind == EMove)
						move(handle);
					if (e.kind == ERelease && e.button == K.MOUSE_LEFT)
						finishMove();
					if (e.kind == EKeyDown && e.keyCode == K.ESCAPE)
						cancelMove();
					e.propagate = false;
				}, () -> {
					if (!isDragged)
						return;
					cancelMove();
				});
			}
		}

		var p = new h3d.prim.Sphere(0.8, 25, 25);
		p.addNormals();

		var m = new h3d.scene.Mesh(p, null, gizmo);
		m.name = "Sphere_Rotate";
		for (mat in m.getMaterials()) {
			mat.props = h3d.mat.MaterialSetup.current.getDefaults("ui");
			mat.mainPass.culling = None;
			mat.mainPass.depth(true, Always);
			mat.mainPass.addShader(new RotateSphereShader());
			mat.mainPass.setPassName("ui");
			mat.color = new h3d.Vector4(1, 1, 1, 1);
			mat.blendMode = Alpha;
		}

		return gizmo;
	}

	function getHandleCollider(obj: h3d.scene.Mesh, axis : Int) : h3d.col.Collider {
		if (obj.name.indexOf("_Plane") >= 0 || obj.name.indexOf("_Translate") >= 0 || obj.name.indexOf("_Scale") >= 0) {
			var bounds = obj.primitive.getBounds();
			var pos = bounds.getCenter();
			var sphere = new h3d.col.Sphere(pos.x, pos.y, pos.z, (bounds.getSize().length() / 2) * 1.2);
			return sphere;
		}

		if (obj.name.indexOf("_Branch") >= 0) {
			var bounds = obj.primitive.getBounds().clone();
			var scale = #if editor_hl 2 #elseif editor 4 #else 1 #end;
			switch (axis) {
				case 0:
					bounds.zMin *= scale;
					bounds.zMax *= scale;
					bounds.yMin *= scale;
					bounds.yMax *= scale;
				case 1:
					bounds.xMin *= scale;
					bounds.xMax *= scale;
					bounds.zMin *= scale;
					bounds.zMax *= scale;
				case 2:
					bounds.xMin *= scale;
					bounds.xMax *= scale;
					bounds.yMin *= scale;
					bounds.yMax *= scale;
				default:
			}

			return bounds;
		}

		return obj.primitive.getCollider();
	}

	function setHighlight(name : String, axis : Int, isHighlighted: Bool) {
		var axisString = switch (axis) {
			case 0: "_X_";
			case 1: "_Y_";
			case 2: "_Z_";
			default: "NULL";
		};

		var color = (switch (axis) {
			case 0: X_COLOR;
			case 1: Y_COLOR;
			case 2: Z_COLOR;
			case _: DEFAULT_COLOR;
		});
		var highlight = hxd.Math.colorLerp(color, 0xffffff, 0.3);

		function isSame(name : String) {
			return name.indexOf("_Branch") >= 0 || name.indexOf("_Scale") >= 0 || name.indexOf("_Translate") >= 0;
		}

		for (o in gizmo.getMeshes()) {
			if (o.name == null || o.name != name && (o.name.indexOf(axisString) < 0 || !isSame(o.name) || !isSame(name)))
				continue;

			var mat = o.getMaterials()[0];
			mat.color.setColor(isHighlighted ? highlight : color);
			mat.color.w = 1.0;
		}
	}

	function updateHighlight() {
		// Need to disable highlight before enabling it otherwise it creates a flicker
		for (int in interactives) {
			var name = int.parent.name;
			if (!int.isOver())
				setHighlight(name, getAxis(name), false);
		}
		for (int in interactives) {
			var name = int.parent.name;
			if (int.isOver())
				setHighlight(name, getAxis(name), true);
		}
	}

	function getGizmoLocalRotation() {
		var euler = new h3d.Vector(0, 0, 0);
		if (objects == null || objects.length <= 0)
			return euler;
		var invDefMat = new h3d.Matrix();
		invDefMat.identity();
		if (objects[objects.length - 1].defaultTransform != null)
			invDefMat = objects[objects.length - 1].defaultTransform?.getInverse();
		euler = invDefMat.multiplied(objects[objects.length - 1].getAbsPos()).getEulerAngles();
		return euler;
	}

	function getAxis(name: String) {
		if (name.indexOf("_X_") >= 0) return 0;
		if (name.indexOf("_Y_") >= 0) return 1;
		if (name.indexOf("_Z_") >= 0) return 2;
		return -1;
	}

	public dynamic function snap(v: Float, mode: EditMode) : Float { return v; }
	public dynamic function shouldSnap() : Bool { return false; }
	public dynamic function onChangeMode(mode : EditMode) {}
	public dynamic function onChangeTransformSpace(isLocalTransform : Bool) {}
}