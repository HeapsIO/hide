package hide.comp;

import hide.tools.CameraController;

class CameraControllerEditor extends Popup {

	static public var controllersClasses : Array<{name: String, cl : Class<CameraControllerBase>}> = [
		{name: "Classic", cl: CamController},
		{name: "Orthographic", cl: OrthoController},
		{name: "FPS", cl: FPSController},
		{name: "Fly/6DOF", cl: FlightController},
	];

	public function new(editor: SceneEditor, ?parent : Element) {
		super(parent);
		element[0].classList.add("camera-settings-popup");

		hide.html.Html.build(element[0],
			<hide-form>
				<h1>Camera settings</h1>
				<label>Global camera settings<input id="globalSettings" type="checkbox"/></label>
				<label title={"Choose how the camera is controlled :\n- Classic : Middle mouse orbits, Right mouse pans.\n- FPS : Middle mouse pans, Right mouse looks around. Use the arrows/ZQSD keys while holding right mouse to fly around."}>Cam Controls<hide-select id="controlMode"/></label>
				<label>Snap To Ground<input id="snapToGround" type="checkbox"/></label>
				<label>FOV<hide-slider id="fov" unit="°" min={30} max={120} showRange={true}/></label>
				<label id="minZoomRow">Min Zoom Distance<hide-slider id="minZoom" min={0} max={10} showRange={true}/></label>
				<label id="speedRow">Fly Speed<hide-slider id="speed" int={true} min={1} max={8} showRange={true}/></label>
				<label id="zNearRow">zNear<hide-slider id="zNear" expScale={1.2} min={0.01} max={10000} showRange={true}/></label>
				<label id="zFarRow">zFar<hide-slider id="zFar" expScale={1.2} min={0.01} max={10000} showRange={true}/></label>
				<label id="zBoundsRow">zBounds<hide-slider id="zBounds" min={0.01} max={10} showRange={true}/></label>
			</hide-form>
		);

		var speedScale = 4.0;
		var speedOffset = 4;

		function refresh() {
			var controller = editor.cameraController;
			var ortho = Std.downcast(controller, OrthoController);
			var isFly = controller is FPSController || controller is FlightController;

			controlMode.value = Type.getClass(controller);
			snapToGround.checked = controller.snapToGround;
			fov.value = controller.wantedFOV;
			minZoom.value = controller.minDistance;
			speed.value = Math.round(Math.log(controller.camSpeed) / Math.log(speedScale)) + speedOffset;
			zNear.value = controller.zNear;
			zFar.value = controller.zFar;
			if (ortho != null)
				zBounds.value = ortho.orthoZBounds;

			minZoomRow.hidden = !(controller is CamController);
			speedRow.hidden = !isFly;
			zNearRow.hidden = !isFly;
			zFarRow.hidden = !isFly;
			zBoundsRow.hidden = ortho == null;
		}

		function bind(slider : hide.html.comp.Slider, set : Float -> Void) {
			slider.onValueChange = (v, _, doSnap) -> {
				if (slider.int)
					v = Math.round(v);
				else if (doSnap)
					v = hxd.Math.fmt(v);
				// Typed values can be outside of the slider range
				if (v <= 0)
					v = slider.min;

				slider.value = v;
				set(v);
			};
		}

		bind(fov, v -> editor.cameraController.wantedFOV = v);
		bind(minZoom, v -> editor.cameraController.minDistance = v);
		bind(speed, v -> editor.cameraController.camSpeed = Math.pow(speedScale, v - speedOffset));
		bind(zNear, v -> editor.cameraController.zNear = v);
		bind(zFar, v -> editor.cameraController.zFar = v);
		bind(zBounds, v -> cast(editor.cameraController, OrthoController).orthoZBounds = v);

		globalSettings.checked = ide.currentConfig.get("sceneeditor.camera.isglobalsettings", false);
		globalSettings.onchange = () -> ide.projectUserConfig.set("sceneeditor.camera.isglobalsettings", globalSettings.checked);

		snapToGround.onchange = () -> editor.cameraController.snapToGround = snapToGround.checked;

		controlMode.items = [for (c in controllersClasses) {label: c.name, value: c.cl}];
		controlMode.onValueChanged = () -> {
			if (Type.getClass(editor.cameraController) == controlMode.value)
				return;
			editor.switchCamController(controlMode.value);
			editor.saveCam3D();
			refresh();
		};

		refresh();
	}
}
