package hrt.prefab.l3d;
import hrt.prefab.rfx.RendererFX;
import h3d.scene.Object;

// NOTE(ces) : Not Tested

class CameraSyncObject extends h3d.scene.Object {

	public var enable : Bool;
	public var fovY : Float;
	public var zFar : Float;
	public var zNear : Float;

	override function sync( ctx ) {
		if( enable ) {
			var c = getScene().camera;
			if( c != null ) {
				c.fovY = fovY;
				c.zFar = zFar;
				c.zNear = zNear;
			}
		}
	}
}

@:prefabIcon(HuiRes.ui.icons.prefab.camera)
class Camera extends Object3D {

	@:s var fovY : Float = 45;
	@:s var zFar : Float = 200;
	@:s var zNear : Float = 0.02;
	@:s var showFrustum = false;

	@:s var ortho : Bool = false;
	@:s var orthoWidth : Float;

	var preview = false;
	var obj : h3d.scene.Object = null;
	var editContext2 : hrt.prefab.EditContext2;
	var beforePreviewCam : h3d.Camera;
	#if editor
	var editContext : hide.prefab.EditContext;
	#end

	public function new(parent, shared: ContextShared) {
		super(parent, shared);
	}

	var g : h3d.scene.Graphics;
	function drawFrustum() {

		if( !showFrustum ) {
			if( g != null ) {
				g.remove();
				g = null;
			}
			return;
		}

		if( g == null ) {
			g = new h3d.scene.Graphics(local3d);
			g.name = "frustumDebug";
			g.material.mainPass.setPassName("debuggeom");
			g.ignoreBounds = true;
		}

		g.removeChildren();
		g.clear();

		if ( ortho ) {
			var orthoBounds = new h3d.scene.Box(0xFFFFFF, getOrthoBounds(1.0));
			orthoBounds.setRotation(0.0, Math.PI * 0.5, 0.0);
			g.addChild(orthoBounds);
			return;
		}

		var c = new h3d.Camera();
		c.pos.set(0,0,0);
		c.target.set(1,0,0);
		c.fovY = fovY;
		c.zFar = zFar;
		c.zNear = zNear;
		c.update();

		var nearPlaneCorner = [c.unproject(-1, 1, 0), c.unproject(1, 1, 0), c.unproject(1, -1, 0), c.unproject(-1, -1, 0)];
		var farPlaneCorner = [c.unproject(-1, 1, 1), c.unproject(1, 1, 1), c.unproject(1, -1, 1), c.unproject(-1, -1, 1)];

		g.lineStyle(1, 0xffffff);

		// Near Plane
		var last = nearPlaneCorner[nearPlaneCorner.length - 1];
		g.moveTo(last.x,last.y,last.z);
		for( fc in nearPlaneCorner ) {
			g.lineTo(fc.x, fc.y, fc.z);
		}

		// Far Plane
		var last = farPlaneCorner[farPlaneCorner.length - 1];
		g.moveTo(last.x,last.y,last.z);
		for( fc in farPlaneCorner ) {
			g.lineTo(fc.x, fc.y, fc.z);
		}

		// Connections
		for( i in 0 ... 4 ) {
			var np = nearPlaneCorner[i];
			var fp = farPlaneCorner[i];
			g.moveTo(np.x, np.y, np.z);
			g.lineTo(fp.x, fp.y, fp.z);
		}

		// Connections to camera pos
		g.lineStyle(1, 0xff0000);
		for( i in 0 ... 4 ) {
			var np = nearPlaneCorner[i];
			g.moveTo(np.x, np.y, np.z);
			g.lineTo(0, 0, 0);
		}
	}

	override function makeObject(parent3d:Object):Object {
		var cam = new CameraSyncObject(parent3d);
		obj = cam;
		return obj;
	}

	function getOrthoBounds(screenRatio : Float) {
		var orthoBounds = new h3d.col.Bounds();
		var X = orthoWidth * 0.5;
		var Y = X / screenRatio;
		var Z = zFar * 0.5;
		orthoBounds.xMax = X;
		orthoBounds.yMax = Y;
		orthoBounds.xMin = -X;
		orthoBounds.yMin = -Y;
		orthoBounds.zMax = Z;
		orthoBounds.zMin = -Z;
		return orthoBounds;
	}

	override function updateInstance( ?p ) {
		applyRFX();
		super.updateInstance(p);
		#if editor
		drawFrustum();
		#end
		var cso = Std.downcast(local3d, CameraSyncObject);
		if( cso != null ) {
			cso.fovY = fovY;
			cso.zFar = zFar;
			cso.zNear = zNear;
			cso.enable = preview;
		}

		if (preview && editContext2 != null) {
			applyTo(editContext2.getScene3d().camera);
			editContext2.getCameraController3d().lockZPlanes = true;
			editContext2.getCameraController3d().loadFromCamera();
		}
		#if editor
		if ( preview && editContext != null) {
			applyTo(editContext.scene.s3d.camera);
			editContext.scene.editor.cameraController.lockZPlanes = true;
			editContext.scene.editor.cameraController.loadFromCamera();
		}
		#end
	}

	public function lerp( to : Camera, k : Float ) {
		var start = getAbsPos();
		var target = to.getAbsPos();
		var qStart = new h3d.Quat();
		qStart.initRotateMatrix(start);
		var qEnd = new h3d.Quat();
		qEnd.initRotateMatrix(target);
		var q = new h3d.Quat();
		q.slerp(qStart,qEnd,k);
		var m = q.toMatrix();
		m.tx = hxd.Math.lerp(start.tx, target.tx, k);
		m.ty = hxd.Math.lerp(start.ty, target.ty, k);
		m.tz = hxd.Math.lerp(start.tz, target.tz, k);
		return m;
	}

	public function applyTo(c: h3d.Camera) {
		c.orthoBounds = null;

		var transform = null;
		if ( obj != null )
			transform = obj.getAbsPos();
		else
			transform = getAbsPos();
		c.setTransform(transform);
		var front = transform.front();
		var ray = h3d.col.Ray.fromValues(transform.getPosition().x, transform.getPosition().y, transform.getPosition().z, front.x, front.y, front.z);

		if (ray.lz < 0) {
			// get ray distance from Z plane
			var d = (-ray.pz / ray.lz);
			if (d > 1 && d < 10000.0) {
				c.target.load(ray.getPoint(d));
			}
		}

		c.fovY = fovY;
		c.zFar = zFar;
		c.zNear = zNear;

		if ( ortho )
			c.orthoBounds = getOrthoBounds(c.screenRatio);
	}

	function applyRFX() {
		if (local3d == null || local3d.getScene() == null) return;
		var renderer = local3d.getScene().renderer;
		if (renderer == null) return;
		if (preview) {
			for ( effect in findAll(hrt.prefab.rfx.RendererFX) ) {
				renderer.effects.remove(effect);
				renderer.effects.push( effect );
			}
		}
		else {
			for ( effect in findAll(hrt.prefab.rfx.RendererFX) ) {
				renderer.effects.remove( effect );
			}
		}
	}

	override function edit2(ctx:hrt.prefab.EditContext2) : Void {
		super.edit2(ctx);
		editContext2 = ctx;

		ctx.build(
			<root>
				<category("Camera")>
					<range(0,180) field={fovY}/>
					<range(0,1000) field={zFar}/>
					<range(0,10) field={zNear}/>
					<line>
						<button("Copy") id="copy"/>
						<button("Apply") id="apply" single-edit/>
						<button("Reset") id="reset"/>
					</line>
				</category>
				<category("Ortho") field={ortho}>
					<slider label="X width" field={orthoWidth}/>
				</category>
				<category("Debug")>
					<checkbox field={showFrustum}/>
					<button("Preview Mode") highlight={preview} id="btnPreviewMode" single-edit/>
				</category>
				// <category("Deprecation")>
				// 	<button("Upgrade") id="upgrade"/>
				// </category>
			</root>
		);

		copy.onClick = () -> {
			copyCam(ctx.getScene3d().camera);
			ctx.rebuildInspector();
		}

		apply.onClick = () -> {
			applyTo(ctx.getScene3d().camera);
			var camController = ctx.getCameraController3d();
			camController.lockZPlanes = true;
			camController.loadFOVFromCamera();
			camController.loadFromCamera(true);
		}

		btnPreviewMode.onClick = () -> {
			preview = !preview;
			ctx.rebuildInspector();
			var s3d = ctx.getScene3d();
			var cam = s3d.camera;
			var camController = ctx.getCameraController3d();

			var renderer = @:privateAccess s3d.renderer;
			if (preview) {
				beforePreviewCam = s3d.camera.clone();
				updateInstance();
				applyTo(cam);
				for ( effect in findAll(hrt.prefab.rfx.RendererFX) ) {
					renderer.effects.remove(effect);
					renderer.effects.push( effect );
				}
				camController.lockZPlanes = true;
				camController.loadFromCamera();
				var border : hrt.prefab.rfx.Border = cast @:privateAccess new hrt.prefab.rfx.Border(null, null).make().instance;
				border.setParams(0.02, 0x0000ff, 0.5);
				renderer.effects.push(border);
			}
			else {
				for ( effect in findAll(hrt.prefab.rfx.RendererFX) ) {
					renderer.effects.remove( effect );
				}
				for ( effect in renderer.effects ) {
					if ( Std.isOfType(effect, hrt.prefab.rfx.Border) ) {
						renderer.effects.remove(effect);
						break;
					}
				}
				copyCam(cam);

				// Rollback to previous preview value for scene camera
				cam.load(beforePreviewCam);
				camController.loadFromCamera();

				function floatToStringPrecision(number:Float, ?precision=4) {
					number *= Math.pow(10, precision);
					return Math.round(number) / Math.pow(10, precision);
				}

				// Round values to remove floating point error
				this.x = floatToStringPrecision(floatToStringPrecision(this.x));
				this.y = floatToStringPrecision(floatToStringPrecision(this.y));
				this.z = floatToStringPrecision(floatToStringPrecision(this.z));
				this.scaleX = floatToStringPrecision(floatToStringPrecision(this.scaleX));
				this.scaleY = floatToStringPrecision(floatToStringPrecision(this.scaleY));
				this.scaleZ = floatToStringPrecision(floatToStringPrecision(this.scaleZ));
				this.rotationX = floatToStringPrecision(floatToStringPrecision(this.rotationX));
				this.rotationY = floatToStringPrecision(floatToStringPrecision(this.rotationY));
				this.rotationZ = floatToStringPrecision(floatToStringPrecision(this.rotationZ));
			}
		}



	}

	#if editor

	dynamic function setEditModeButton() {

	}

	function upgrade() {
		var parent = obj.parent;
		var transform = getTransform();
		if ( parent != null ) {
			var invPos = new h3d.Matrix();
			invPos._44 = 0;
			invPos.inverse3x4(parent.getAbsPos());
			transform.multiply(transform, invPos);
			setTransform(transform);
		}
	}

	override function setSelected(b : Bool ) {
		setEditModeButton();
		return false;
	}

	override function edit( ctx : hide.prefab.EditContext ) {
		super.edit(ctx);
		editContext = ctx;

		var props : hide.Element = ctx.properties.add(new hide.Element('
			<div class="group" name="Camera">
				<dl>
					<dt>Fov Y</dt><dd><input type="range" min="0" max="180" field="fovY"/></dd>
					<dt>Z Far</dt><dd><input type="range" min="0" max="1000" field="zFar"/></dd>
					<dt>Z Near</dt><dd><input type="range" min="0" max="10" field="zNear"/></dd>
					<dt></dt><dd><input class="copy" type="button" value="Copy Current"/></dd>
					<dt></dt><dd><input class="apply" type="button" value="Apply" /></dd>
					<dt></dt><dd><input class="reset" type="button" value="Reset" /></dd>
				</dl>
			</div>
			<div class="group" name="Ortho">
				<dl>
					<dt>Ortho</dt><dd><input type="checkbox" field="ortho"/></dd>
					<dt>X width</dt><dd><input type="range" field="orthoWidth"/></dd>
				</dl>
			</div>
			<div class="group" name="Debug">
				<dl>
					<dt>Show Frustum</dt><dd><input type="checkbox" field="showFrustum"/></dd>
					<div align="center">
						<input type="button" value="Preview Mode : Disabled" class="editModeButton" />
					</div>
				</dl>
			</div>
			<div class="group" name="Deprecation">
				<dl>
					<div align="center">
						<input type="button" value="Upgrade" class="upgrade" />
					</div>
				</dl>
			</div>
		'),this, function(pname) {
			ctx.onChange(this, pname);
		});

		var editModeButton = props.find(".editModeButton");
		setEditModeButton = function () {
			editModeButton.val(preview ? "Preview Mode : Enabled" : "Preview Mode : Disabled");
			editModeButton.toggleClass("editModeEnabled", preview);
		};

		function onclick(e: js.jquery.Event) : Void {
			preview = !preview;
			setEditModeButton();
			var cam = ctx.scene.s3d.camera;
			var renderer = @:privateAccess ctx.scene.s3d.renderer;
			if (preview) {
				beforePreviewCam = ctx.scene.s3d.camera.clone();
				updateInstance();
				applyTo(cam);
				for ( effect in findAll(hrt.prefab.rfx.RendererFX) ) {
					renderer.effects.remove(effect);
					renderer.effects.push( effect );
				}
				ctx.scene.editor.cameraController.lockZPlanes = true;
				ctx.scene.editor.cameraController.loadFromCamera();
				var border : hrt.prefab.rfx.Border = cast @:privateAccess new hrt.prefab.rfx.Border(null, null).make().instance;
				border.setParams(0.02, 0x0000ff, 0.5);
				renderer.effects.push(border);
			}
			else {
				for ( effect in findAll(hrt.prefab.rfx.RendererFX) ) {
					renderer.effects.remove( effect );
				}
				for ( effect in renderer.effects ) {
					if ( Std.isOfType(effect, hrt.prefab.rfx.Border) ) {
						renderer.effects.remove(effect);
						break;
					}
				}
				ctx.makeChanges(this, function() {
					copyCam(cam);

					// Rollback to previous preview value for scene camera
					cam.load(beforePreviewCam);
					ctx.scene.editor.cameraController.loadFromCamera();

					function floatToStringPrecision(number:Float, ?precision=4) {
						number *= Math.pow(10, precision);
						return Math.round(number) / Math.pow(10, precision);
					}

					// Round values to remove floating point error
					this.x = floatToStringPrecision(floatToStringPrecision(this.x));
					this.y = floatToStringPrecision(floatToStringPrecision(this.y));
					this.z = floatToStringPrecision(floatToStringPrecision(this.z));
					this.scaleX = floatToStringPrecision(floatToStringPrecision(this.scaleX));
					this.scaleY = floatToStringPrecision(floatToStringPrecision(this.scaleY));
					this.scaleZ = floatToStringPrecision(floatToStringPrecision(this.scaleZ));
					this.rotationX = floatToStringPrecision(floatToStringPrecision(this.rotationX));
					this.rotationY = floatToStringPrecision(floatToStringPrecision(this.rotationY));
					this.rotationZ = floatToStringPrecision(floatToStringPrecision(this.rotationZ));
				});
			}
		};
		editModeButton.click(onclick);

		var deprecationButton = props.find(".upgrade");
		deprecationButton.click(function(_) {
			ctx.makeChanges(this, function() {
				upgrade();
			});
		});

		props.find(".copy").click(function(e) {
			var cam = ctx.scene.s3d.camera;
			ctx.makeChanges(this, function() {
				copyCam(cam);
			});
		});


		props.find(".apply").click(function(e) {
			applyTo(ctx.scene.s3d.camera);
			ctx.scene.editor.cameraController.lockZPlanes = true;
			ctx.scene.editor.cameraController.loadFOVFromCamera();
			ctx.scene.editor.cameraController.loadFromCamera(true);
		});

		props.find(".reset").click(function(e) {
			ctx.scene.editor.resetCamera();
		});
	}

	override function getHideProps() : hide.prefab.HideProps {
		return { icon : "video-camera", name : "Camera" };
	}
	#end

	function copyCam(cam: h3d.Camera) {
		var transform = new h3d.Matrix();
		h3d.Matrix.lookAtX(cam.target.sub(cam.pos), cam.up, transform);
		transform.tx = cam.pos.x;
		transform.ty = cam.pos.y;
		transform.tz = cam.pos.z;

		var parent = findParent(hrt.prefab.Object3D, false, true);
		if ( parent != null ) {
			var invPos = new h3d.Matrix();
			invPos._44 = 0;
			invPos.inverse3x4(parent.getAbsPos(true));
			transform.multiply(transform, invPos);
		}
		setTransform(transform);
		this.zFar = cam.zFar;
		this.zNear = cam.zNear;
		this.fovY = cam.fovY;

		ortho = cam.orthoBounds != null;
		if ( cam.orthoBounds != null ) {
			orthoWidth = cam.orthoBounds.xSize;
			this.zFar = cam.orthoBounds.zSize;
		}
	}

	static var _ = Prefab.register("camera", Camera);

}
