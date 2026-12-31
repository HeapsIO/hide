package hide.html.comp;

import hide.html.WebComponent;
import js.Browser.document;
import js.html.*;
import hrt.ui.HuiMenu.MenuItem;

/**
	Shows a tab bar with one tab per child (text from its `label` attribute, icon from `icon` (path from `res`), tooltip from `tab-title`) and only displays the child of the selected tab.
	Tabs from the first one that doesn't fit in the bar are hidden and listed in a dropdown. A hidden tab is moved to the front when selected.
	Children with the `hidden` attribute have no tab. When the selected one gets hidden, the first visible one is selected.
	With `auto-hide-empty`, it is hidden while it has no visible child, except during a tab drag it accepts.
	Tabs can't be dragged unless a subclass overrides `canDragPane` and `canDropPane`.
	With `fixed`, tabs can't be dragged, dropped nor closed.
**/
@:keep
class TabContainer extends WebComponent {
	static var dragged : Element;
	static var dragSource : TabContainer;
	static inline var DRAG_TYPE = "application/x-hide-tab";

	var tabs : DivElement;
	var more : DivElement;
	var view : SlotElement;
	var selected : Element;
	var observer : MutationObserver;

	@:attr public var fixed : Bool;

	function set_fixed(old : Bool, v : Bool) {
		// Tabs are created by the first build, on connection
		if (old != v && isConnected)
			build();
	}

	public function new() {
		super();
		var root = attachShadow(cast {mode: "open", slotAssignment: "manual"});
		adoptStyleSheets([styleSheet]);

		tabs = document.createDivElement();
		tabs.className = "tabs";
		tabs.setAttribute("part", "tabs");
		ondragover = (e : DragEvent) -> {
			if (!canDrop(e))
				return;
			e.preventDefault();
			e.dataTransfer.dropEffect = "move";
			classList.add("drop");
		};
		// dragenter must accept too, or entering a child resets the drop effect until the next dragover.
		// Listened on the root : between two shadow elements, the host gets no dragenter (target and relatedTarget both retarget to it)
		root.addEventListener("dragenter", ondragover);
		ondragleave = (e : DragEvent) -> if (!contains(cast e.relatedTarget)) classList.remove("drop");
		ondrop = (e : DragEvent) -> drop(e);
		new hide.comp.ResizeObserver((_, _) -> updateOverflow()).observe(tabs);

		more = document.createDivElement();
		more.className = "more";
		more.setAttribute("part", "more");
		more.textContent = "▾";
		more.hidden = true;
		more.onclick = () -> {
			var items : Array<MenuItem> = [];
			for (i in 0...tabs.children.length) {
				if (!tabs.children[i].hidden || children[i].hidden)
					continue;
				var pane = children[i];
				items.push({label: getLabel(i), click: () -> select(pane)});
			}
			hide.comp.ContextMenu.createDropdown(more, items);
		};

		var header = document.createDivElement();
		header.className = "header";
		header.append(tabs, more);
		view = document.createSlotElement();
		root.append(header, view);

		observer = new MutationObserver((_, _) -> build());
	}

	override public function connectedCallback() {
		build();
	}

	function build() {
		// Only direct children matter: a subtree observer would get the records of every view below
		observer.disconnect();
		observer.observe(this, {childList: true});
		for (i in 0...children.length)
			observer.observe(children[i], {attributes: true, attributeFilter: ["label", "icon", "tab-title", "hidden"]});

		var panes = [for (i in 0...children.length) children[i]];
		// Removed without close() : it may be destroyed, or shown by another container
		if (panes.indexOf(selected) < 0)
			selected = null;
		if (selected == null || selected.hidden)
			select(getFirstVisiblePane());

		// dragend never reaches a removed tab, so its drag is cancelled
		if (dragSource == this && dragged != null)
			endDrag();

		refreshAutoHide();

		tabs.innerHTML = "";
		for (i => pane in panes) {
			var tab = document.createDivElement();
			tab.className = pane == selected ? "tab selected" : "tab";
			tab.setAttribute("part", "tab");
			tab.textContent = getLabel(i);
			var iconPath = pane.getAttribute("icon");
			if (iconPath != null) {
				var icon = Icon.create();
				icon.setAttribute("icon", iconPath);
				tab.prepend(icon);
			}
			tab.title = pane.getAttribute("tab-title") ?? "";

			tab.onclick = () -> select(pane);
			tab.onmousedown = (e : MouseEvent) -> if (e.button == 1) e.preventDefault();
			tab.onauxclick = (e : MouseEvent) -> if (e.button == 1) close(pane);
			tab.oncontextmenu = (e : MouseEvent) -> {
				e.preventDefault();
				var items = fixed ? [] : buildPaneMenu(pane);
				if (items.length > 0)
					hide.comp.ContextMenu.createFromEvent(e, items);
			};

			var closeButton = document.createSpanElement();
			closeButton.className = "close";
			closeButton.setAttribute("part", "close");
			closeButton.textContent = "×";
			closeButton.onclick = (e : MouseEvent) -> {
				e.stopPropagation();
				close(pane);
			};
			tab.append(closeButton);

			tab.draggable = !fixed && canDragPane(pane);
			tab.ondragstart = (e : DragEvent) -> {
				e.dataTransfer.effectAllowed = "move";
				e.dataTransfer.setData(DRAG_TYPE, "");
				dragged = pane;
				dragSource = this;
				// Changing the layout in dragstart can cancel the drag
				haxe.Timer.delay(() -> if (dragged == pane) refreshAllAutoHide(), 0);
			};
			tab.ondragend = () -> endDrag();

			tabs.append(tab);
		}

		updateOverflow();
		revealSelected();
	}

	function getLabel(index : Int) {
		return children[index].getAttribute("label") ?? 'Tab ${index + 1}';
	}

	/** Moves the selected pane to the front if its tab overflows **/
	function revealSelected() {
		// Building would select a pane again, e.g. the one being closed
		if (selected == null)
			return;

		// Tabs are stale while child changes are pending
		if (observer.takeRecords().length > 0) {
			build();
			return;
		}

		var tab = tabs.children[[for (i in 0...children.length) children[i]].indexOf(selected)];
		if (tab != null && tab.hidden && selected != firstElementChild)
			insertPane(selected, firstElementChild);
	}

	function getFirstVisiblePane() {
		for (i in 0...children.length)
			if (!children[i].hidden)
				return children[i];
		return null;
	}

	function updateOverflow() {
		for (i in 0...tabs.children.length)
			tabs.children[i].hidden = children[i].hidden;

		more.hidden = tabs.scrollWidth <= tabs.clientWidth;
		if (more.hidden)
			return;

		var right = tabs.getBoundingClientRect().right;
		var overflow = false;
		for (i in 0...tabs.children.length) {
			if (children[i].hidden)
				continue;
			var tab = tabs.children[i];
			overflow = overflow || tab.getBoundingClientRect().right > right;
			tab.hidden = overflow;
		}
	}

	function canDragPane(pane : Element) {
		return false;
	}

	function canDropPane(pane : Element, from : TabContainer) {
		return false;
	}

	/** Return false to cancel the close **/
	function canClosePane(pane : Element) {
		return true;
	}

	function buildPaneMenu(pane : Element) : Array<MenuItem> {
		return [
			{label: "Close", click: () -> close(pane)},
			{label: "Close Others", click: () -> closeOthers(pane)},
			{label: "Close All", click: closeAll},
		];
	}

	function onPaneVisibilityChanged(pane : Element, visible : Bool) {
	}

	function acceptsPane(pane : Element, from : TabContainer) {
		return !fixed && canDropPane(pane, from);
	}

	function insertPane(pane : Element, before : Element) {
		insertBefore(pane, before);
	}

	function canDrop(e : DragEvent) {
		return dragged != null && e.dataTransfer.types.indexOf(DRAG_TYPE) >= 0 && acceptsPane(dragged, dragSource);
	}

	/**
		Non empty containers are left to the owner, which may hide them.
	**/
	function refreshAutoHide() {
		if (!hasAttribute("auto-hide-empty"))
			return;
		var empty = !hasVisiblePanes();
		var transient = empty && dragged != null && acceptsPane(dragged, dragSource);
		classList.toggle("transientDrop", transient);
		if (empty && hidden == transient)
			hidden = !transient;
	}

	static function refreshAllAutoHide() {
		var list = document.querySelectorAll("[auto-hide-empty]");
		for (i in 0...list.length) {
			var tc = Std.downcast(list[i], TabContainer);
			if (tc != null)
				tc.refreshAutoHide();
		}
	}

	static function endDrag() {
		dragged = null;
		refreshAllAutoHide();
	}

	function drop(e : DragEvent) {
		e.preventDefault();
		classList.remove("drop");
		if (!canDrop(e))
			return;

		var pane = dragged;
		// The move rebuilds the tabs, so dragend may not reach the removed source tab
		dragged = null;

		var from : TabContainer = cast pane.parentElement;
		// Hand the source selection over before moving, so the pane isn't hidden after being shown here
		if (from != this && from.selected == pane)
			from.select(pane.nextElementSibling ?? pane.previousElementSibling);

		var next = null;
		// Dropped outside the tab bar : added last
		var onTabs = e.composedPath().indexOf(tabs) >= 0;
		for (i in 0...tabs.children.length) {
			var r = tabs.children[i].getBoundingClientRect();
			if (onTabs && e.clientX < r.left + r.width / 2) {
				next = children[i];
				break;
			}
		}

		insertPane(pane, next);
		select(pane);
		refreshAllAutoHide();
	}

	/**
		Removes `pane` unless fixed or `canClosePane` returns false. Returns true if it was removed.
	**/
	public function close(pane : Element) {
		if (fixed || !canClosePane(pane))
			return false;

		if (pane == selected)
			select(pane.nextElementSibling ?? pane.previousElementSibling);
		closeInternal(pane);
		return true;
	}

	/**
		Removes `pane`, without checking `canClosePane` nor changing the selection.
	**/
	function closeInternal(pane : Element) {
		pane.remove();
	}

	public function closeOthers(pane : Element) {
		select(pane);
		for (p in [for (i in 0...children.length) children[i]])
			if (p != pane && canClosePane(p))
				closeInternal(p);
	}

	public function closeAll() {
		select(null);
		for (p in [for (i in 0...children.length) children[i]])
			if (canClosePane(p))
				closeInternal(p);

		// Panes kept by canClosePane
		select(getFirstVisiblePane());
	}

	public function hasVisiblePanes() {
		return getFirstVisiblePane() != null;
	}

	public function select(pane : Element) {
		if (pane == selected)
			return;

		function notify(pane : Element, visible : Bool)
			if (pane != null)
				onPaneVisibilityChanged(pane, visible);

		notify(selected, false);
		selected = pane;

		if (pane == null)
			view.assign();
		else
			view.assign(pane);

		for (i in 0...tabs.children.length)
			tabs.children[i].classList.toggle("selected", children[i] == pane);

		notify(pane, true);
		revealSelected();
	}

	static var _ = register(TabContainer, "hide-tab-container");
}
