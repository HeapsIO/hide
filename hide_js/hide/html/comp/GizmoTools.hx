package hide.html.comp;

import hide.html.WebComponent;
import hrt.tools.Gizmo;
import hrt.ui.HuiMenu.MenuItem;

/**
	Edit mode and transform space buttons of `gizmo`, laid out by its parent (`display: contents`).
	`onTransformMenu(items)` fills the dropdown next to the transform space toggle, hidden while it is not set.
**/
@:keep
class GizmoTools extends WebComponent {
	public var gizmo(default, set) : Gizmo;
	public var onTransformMenu(default, set) : (items : Array<MenuItem>) -> Void;

	var modeButtons : Array<{mode : EditMode, button : Button}>;
	var localToggle : Button;
	var transformDropdown : Button;
	var pollTimer : haxe.Timer;

	public function new() {
		super();
		var root = attachShadow({mode: OPEN});
		adoptStyleSheets([styleSheet]);
		root.append(js.Browser.document.createSlotElement());
	}

	override public function connectedCallback() {
		pollTimer = new haxe.Timer(100);
		pollTimer.run = pollTransformSpace;

		// The constructor of an element created by the DOM can't add children
		if (localToggle != null)
			return;

		hide.html.Html.build(this,
			<parent>
				<hide-group>
					<hide-button id="selectionMode" title="Gizmo selection Mode" onclick={(_) -> gizmo?.selectionMode()} icon={HideRes.icon.selection}/>
					<hide-button id="translationMode" title="Gizmo translation Mode" onclick={(_) -> gizmo?.translationMode()} icon={HideRes.icon.translation}/>
					<hide-button id="rotationMode" title="Gizmo rotation Mode" onclick={(_) -> gizmo?.rotationMode()} icon={HideRes.icon.rotation}/>
					<hide-button id="scalingMode" title="Gizmo scaling Mode" onclick={(_) -> gizmo?.scalingMode()} icon={HideRes.icon.scale}/>
				</hide-group>

				<hide-group>
					<hide-button id="localTransformsToggle" title="Local transforms" onclick={(_) -> if (gizmo != null) gizmo.isLocalTransform = !gizmo.isLocalTransform}></hide-button>
					<hide-button id="transformMenu" class="small-dropdown" onmenu={(e) -> openTransformMenu(cast e.currentTarget)}></hide-button>
				</hide-group>
			</parent>
		);

		modeButtons = [
			{mode: Selection, button: selectionMode},
			{mode: Translation, button: translationMode},
			{mode: Rotation, button: rotationMode},
			{mode: Scale, button: scalingMode},
		];
		localToggle = localTransformsToggle;
		transformDropdown = transformMenu;

		var config = hide.Ide.inst.currentConfig;
		for (b in [selectionMode, translationMode, rotationMode, scalingMode, localTransformsToggle]) {
			var key = config.get("key.sceneeditor." + b.id);
			if (key != null)
				b.title += ' ($key)';
		}

		refresh();
	}

	override public function disconnectedCallback() {
		pollTimer?.stop();
		pollTimer = null;
	}

	/** `isLocalTransform` can be stored in a state shared with other gizmos, which change it without notifying this one **/
	function pollTransformSpace() {
		if (gizmo != null && gizmo.isLocalTransform != localToggle.hasAttribute("checked"))
			refresh();
	}

	function set_gizmo(v : Gizmo) {
		gizmo = v;
		if (v != null) {
			v.onChangeMode = (_) -> refresh();
			v.onChangeTransformSpace = (_) -> refresh();
		}
		refresh();
		return v;
	}

	function set_onTransformMenu(v) {
		onTransformMenu = v;
		refresh();
		return v;
	}

	function refresh() {
		if (localToggle == null)
			return;

		var mode = gizmo?.mode;
		for (m in modeButtons)
			m.button.toggleAttribute("checked", m.mode == mode);

		var isLocal = gizmo?.isLocalTransform ?? false;
		localToggle.toggleAttribute("checked", isLocal);
		localToggle.icon = isLocal ? HideRes.icon.cube.entry.path : HideRes.icon.prefab.object3d.entry.path;

		transformDropdown.hidden = onTransformMenu == null;
	}

	function openTransformMenu(e : js.html.Element) {
		var items : Array<MenuItem> = [];
		onTransformMenu(items);
		hide.comp.ContextMenu.createDropdown(e, items);
	}

	static var _ = register(GizmoTools, "hide-gizmo-tools");
}
