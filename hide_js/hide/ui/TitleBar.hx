package hide.ui;

/**
	Title bar of a window created with `customTitleBar` : menu bar and title, the native buttons are drawn on its right.
**/
class TitleBar {

	public var launcher(default, null) : js.html.Element;

	var menuBar : js.html.Element;
	var title : js.html.Element;
	var titleText : js.html.Element;
	var pathText : js.html.Element;
	var centerPill : js.html.Element;
	var paletteMenu : electron.Menu = new electron.Menu();
	var current : hide.comp.ContextMenu;
	var currentButton : js.html.Element;

	public function new( window : electron.Window ) {
		var doc = js.Browser.document;
		var element = doc.createDivElement();
		element.classList.add("title-bar");

		var left = doc.createDivElement();
		left.classList.add("left");
		element.appendChild(left);

		var icon = doc.createImageElement();
		icon.classList.add("icon");
		icon.src = "res/" + (hide.Ide.inst.isCDB ? "cdb" : "hide") + ".png";
		left.appendChild(icon);

		menuBar = doc.createDivElement();
		menuBar.classList.add("menu-bar");
		left.appendChild(menuBar);

		hide.html.Html.build(element,
			<div id="pill" class="center">
				<div id="launcherSlot" class="launcher"></div>
				<div id="titleButton" class="title" onclick={() -> openCommandPalette("")}>
					<div class="ico ico-search"></div>
					<span id="titleSpan"></span>
					<span id="pathSpan" class="path"></span>
				</div>
			</div>
		);
		centerPill = pill;
		launcher = launcherSlot;
		title = titleButton;
		titleText = titleSpan;
		pathText = pathSpan;

		doc.body.prepend(element);

		js.Browser.window.addEventListener("keydown", onKeyDown);

		// the native buttons only take #rrggbb colors
		function toHex( color : String ) {
			var ctx = doc.createCanvasElement().getContext2d();
			ctx.fillStyle = color;
			ctx.fillRect(0, 0, 1, 1);
			var d = ctx.getImageData(0, 0, 1, 1).data;
			return "#" + StringTools.hex(d[0], 2) + StringTools.hex(d[1], 2) + StringTools.hex(d[2], 2);
		}
		var style = js.Browser.window.getComputedStyle(element);
		window.setTitleBarOverlay(toHex(style.backgroundColor), toHex(style.color));
	}

	public function setTitle( text : String, isProgress : Bool ) {
		var ide = hide.Ide.inst;
		var config = ide.currentConfig;
		titleText.textContent = text;
		pathText.textContent = ide.projectDir;
		title.classList.toggle("progress", isProgress);
		title.title = "Search sheets and files (" + config.get("key.commandPalette.open") + ")"
			+ "\nRun commands (" + config.get("key.commandPalette.commands") + ")"
			+ "\nGo to database sheet (" + config.get("key.commandPalette.sheets") + ")"
			+ "\nGo to database id (" + config.get("key.cdb.globalSeekIds") + ")"
			+ "\nSwitch project (" + config.get("key.commandPalette.projects") + ")";
	}

	public function openCommandPalette( query : String ) {
		current?.close();
		new CommandPalette(centerPill, paletteMenu, query);
	}

	public function setMenu( menu : electron.Menu ) {
		paletteMenu = menu;
		current?.close();
		menuBar.innerHTML = "";

		for( item in menu.items ) {
			var button = js.Browser.document.createDivElement();
			button.classList.add("menu");
			button.textContent = item.label;
			menuBar.appendChild(button);

			// the dropdown is closed by the pointer down outside of it, before the click
			var wasOpen = false;
			button.addEventListener("pointerdown", (_) -> wasOpen = currentButton == button);
			button.addEventListener("click", (_) -> if( !wasOpen ) open(button, item));
			button.addEventListener("popuppointerover", (_) -> if( current != null && currentButton != button ) open(button, item));
		}
	}

	function onKeyDown( e : js.html.KeyboardEvent ) {
		if( e.defaultPrevented )
			return;
		var config = hide.Ide.inst.currentConfig;
		var query = switch( Keys.getEventKey(e) ) {
			case k if( k == Keys.normalizeKey(config.get("key.commandPalette.open")) ): "";
			case k if( k == Keys.normalizeKey(config.get("key.commandPalette.commands")) ): CommandPalette.COMMAND_PREFIX;
			case k if( k == Keys.normalizeKey(config.get("key.commandPalette.sheets")) ): CommandPalette.SHEET_PREFIX;
			case k if( k == Keys.normalizeKey(config.get("key.commandPalette.projects")) ): CommandPalette.PROJECT_PREFIX;
			case k if( k == Keys.normalizeKey(config.get("key.cdb.globalSeekIds")) || k == Keys.normalizeKey(config.get("key.cdb.sheetSeekIds")) ): CommandPalette.ID_PREFIX;
			default: null;
		}
		if( query == null )
			return;
		e.preventDefault();
		e.stopPropagation();
		openCommandPalette(query);
	}

	function open( button : js.html.Element, item : electron.MenuItem ) {
		current?.close();
		if( item.submenu == null ) {
			item.click();
			return;
		}

		function convert( menu : electron.Menu ) : Array<hrt.ui.HuiMenu.MenuItem> {
			var items : Array<hrt.ui.HuiMenu.MenuItem> = [];
			for( i in menu.items ) {
				if( i.type == Separator) {
					if (items.length > 0) {
						items.push({ isSeparator : true });
					}
					continue;
				}
				items.push({
					label : i.label,
					enabled : i.enabled,
					checked : i.type == Checkbox ? i.checked : null,
					keys : @:privateAccess i.accelerator,
					menu : i.submenu == null ? null : convert(i.submenu),
					click : i.submenu == null ? () -> i.click() : null,
				});
			}
			return items;
		}

		var menu = hide.comp.ContextMenu.createDropdown(button, convert(item.submenu));
		menu.onClose = function() {
			if( current != menu )
				return;
			button.classList.remove("open");
			current = null;
			currentButton = null;
		};
		button.classList.add("open");
		current = menu;
		currentButton = button;
	}

}
