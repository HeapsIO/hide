package hide.comp;

enum DropFlag {
	Reorder;
	Reparent;
}

typedef DropFlags = haxe.EnumFlags<DropFlag>;

enum RefreshFlag {
	Flat;
	Search;
	FocusCurrent;
	RegenHeader;
	SaveOpen;
}

typedef RefreshFlags = haxe.EnumFlags<RefreshFlag>;

enum FilterFlag {
	Visible;
	MatchSearch;
	Open;
}

typedef FilterFlags = haxe.EnumFlags<FilterFlag>;

typedef TreeItemData<TreeItem> = {
	element: js.html.Element,
	?searchRanges: hide.Search.SearchRanges,
	item: TreeItem,
	name: String,
	nameCache: String,
	uniqueName: String,
	?iconCache: String,
	filterState: FilterFlags,
	children: Array<TreeItemData<TreeItem>>,
	parent: TreeItemData<TreeItem>,
	depth: Int,
	open: Bool,
	?buttons: Array<{
		element: js.html.Element,
		button: TreeButton<TreeItem>,
		iconCache: String,
	}>,
};

enum DropOperation {
	Before;
	After;
	Inside;
}

typedef TreeButton<TreeItem> = {
	click : (TreeItem) -> Void,

	/**
		Return a html string of the icon content to display in the button.
		Called each time the tree is refreshed.
	**/
	getIcon : (TreeItem) -> String,

	/**
		If set, the function is called to determine if the button should be visible
		event when the item is not hovered
	**/
	?forceVisiblity : (TreeItem) -> Bool,
}

typedef Params =  {
	?quickGoto : Bool,
	?search : Bool,
	?customScroll : js.html.Element
}

class FancyTree<TreeItem> extends hide.comp.Component {
	public var openState : hide.tools.EditorState;
	var rootData : Array<TreeItemData<TreeItem>> = [];
	var itemMap : Map<{}, TreeItemData<TreeItem>> = [];
	var selection : Map<{}, Bool> = [];
	var currentItem(default, set) : TreeItemData<TreeItem>;
	var currentVisible(default, set) : Bool = false;

	var gotoFileLastTime : Float = 0.0;
	var gotoFileCurrentMatch = "";

	var quickGoto : Bool = true;
	var allowSearch : Bool = true;
	var useCustomScroll : Bool = false;

	static final gotoFileKeyMaxDelay = 0.5;
	static final overDragOpenDelaySec = 0.5;

	function set_currentVisible(v) {
		currentVisible = v;
		if (currentVisible)
			queueRefresh(FocusCurrent);
		else
			queueRefresh();
		return currentVisible;
	}

	function set_currentItem(v) {
		currentItem = v;
		queueRefresh(FocusCurrent);
		return currentItem;
	}

	var searchBarClosable: hide.comp.FancyClosable = null;
	var searchBar : hide.html.comp.Search = null;

	var flatData : Array<TreeItemData<TreeItem>>;

	var itemContainer : js.html.Element;
	var scroll : js.html.Element;
	var currentSearch : String = "";

	var moveLastDragOver: TreeItemData<TreeItem>;
	var moveLastDragOverStart: Float = 0;

	var preview : FancyTooltip;
	var previewData : TreeItemData<TreeItem>;
	var hoveredData : TreeItemData<TreeItem>;
	var previewAlt = false;
	var mouseX = 0;
	var mouseY = 0;
	static final previewMargin = 32;

	public function new(parent: Element, ?params: Params) {
		quickGoto = params?.quickGoto != null ? params.quickGoto : true;
		allowSearch = params?.search;
		useCustomScroll = params?.customScroll != null;

		var el = new Element('
			<fancy-tree tabindex="-1">
				<fancy-closable><hide-search></hide-search></fancy-closable>
				<fancy-scroll>
				<fancy-item-container>
				</fancy-item-container>
				</fancy-scroll>
			</fancy-tree>'
		);
		super(parent, el);
		openState = new hide.tools.EditorState(displayState, "openState");

		searchBarClosable = new FancyClosable(null, element.find("fancy-closable"));

		searchBar = cast element.get(0).querySelector("hide-search");
		searchBar.onSearch = (search, _) -> {
			currentSearch = search.toLowerCase();
			queueRefresh(Search);
		}
		searchBar.onClear = () -> element.get(0).focus();

		searchBarClosable.onClose = () -> {
			onSearchClose();
		}

		scroll = params?.customScroll == null ? el.find("fancy-scroll").get(0) : params.customScroll;
		itemContainer = el.find("fancy-item-container").get(0);
		lastHeight = null;

		var fancyTree = el.get(0);
		fancyTree.onkeydown = inputHandler;
		fancyTree.oncontextmenu = contextMenuHandler.bind(null);

		scroll.onscroll = (e) -> queueRefresh();

		fancyTree.addEventListener("focusout", (e: js.html.FocusEvent) -> {
			if (!fancyTree.contains(cast e.relatedTarget) || searchBar?.contains(cast e.relatedTarget)) {
				currentVisible = false;
				currentItem = null;
			}
		});

		fancyTree.onclick = (e) -> {
			currentVisible = false;
			if (!fancyTree.contains(js.Browser.document.activeElement))
				fancyTree.focus();
		}

		var resizeObserver = new hide.comp.ResizeObserver((_, _) -> {
			queueRefresh();
		});
		resizeObserver.observe(element.get(0));

		// Alt key is listened on the document only while hovered, as the tree may not have the focus
		function onPreviewKey(e: js.html.KeyboardEvent) {
			if (e.key == "Alt") {
				previewAlt = e.altKey;
				updatePreview();
			}
		}

		fancyTree.onmouseenter = (e) -> {
			js.Browser.document.addEventListener("keydown", onPreviewKey);
			js.Browser.document.addEventListener("keyup", onPreviewKey);
		}

		fancyTree.onmouseleave = (e) -> {
			js.Browser.document.removeEventListener("keydown", onPreviewKey);
			js.Browser.document.removeEventListener("keyup", onPreviewKey);
			hoveredData = null;
			updatePreview();
		}

		fancyTree.onmousemove = (e: js.html.MouseEvent) -> {
			previewAlt = e.altKey;
			mouseX = e.clientX;
			mouseY = e.clientY;
			updatePreview();
		}

		hide.tools.DragAndDrop.makeDropTarget(element.get(0), (event: hide.tools.DragAndDrop.DropEvent, dragData: hide.tools.DragAndDrop.DragData) -> {
			switch (event) {
				case Enter:
				case Leave:
				case Move:
					dragData.dropTargetValidity = AllowDrop;
				case Drop:
					dragAndDropInterface.onDrop(null, DropOperation.Inside, dragData);
			}
		});
 	}

	/**
		To customise the icon of an element
	**/
	public dynamic function getIcon(item: TreeItem) : String {return null;}

	/**
		Html shown in a tooltip when the item is hovered while holding Alt. null for no preview
	**/
	public dynamic function getPreview(item: TreeItem) : String {return null;}

	/**
		Regenerates the preview of the hovered item
	**/
	public function refreshPreview() {
		previewData = null;
		updatePreview();
	}

	function updatePreview() {
		var data = previewAlt ? hoveredData : null;
		if (data != previewData) {
			previewData = data;
			var html = data != null ? getPreview(data.item) : null;
			if (html == null) {
				preview?.hide();
				return;
			}

			// child of the tree to be removed with it, the popover is displayed in the top layer anyway
			preview ??= new FancyTooltip(element);
			preview.element.get(0).innerHTML = html;
			preview.show();
		}

		if (previewData == null || preview == null)
			return;

		var el = preview.element.get(0);
		var win = js.Browser.window;
		preview.x = hxd.Math.iclamp(mouseX + previewMargin, previewMargin, Std.int(win.innerWidth) - el.offsetWidth - previewMargin);
		preview.y = hxd.Math.iclamp(mouseY - Std.int(el.offsetHeight / 2), previewMargin, Std.int(win.innerHeight) - el.offsetHeight - previewMargin);
	}

	/**
		The display name of an item
	**/
	public dynamic function getName(item: TreeItem) : String {return "undefined";}

	/**
		If items in the tree can have the same name, this function should return a unique name for each of them.
		Used to save the state of the open folders in the tree
	**/
	public dynamic function getUniqueName(item: TreeItem) : String {return getName(item);}

	/**
		If set, allows the tree to retrive an item by its uniqueName, to cull saved keys in openState
	**/
	public var getItemByUniqueName : String -> TreeItem = null;

	/**
		Called when the selected items in the tree changed
	**/
	public dynamic function onSelectionChanged(enterKey:Bool) {
	}

	/**
		Used to change style of an element in the tree
	**/
	public dynamic function applyStyle(item: TreeItem, el: js.html.Element) {
	}

	/**
		Called when the user double click on an item
	**/
	public dynamic function onDoubleClick(item: TreeItem) {

	}

	public dynamic function getButtons(item: TreeItem) : Array<TreeButton<TreeItem>> {
		return [];
	}

	public dynamic function onSearch() {
	}

	public dynamic function onSearchEnd() {
	}

	public dynamic function onSelectionCleared() {}

	/**
		Drag and drop interface.
		Set this struct with all of it's function callback to handle drag and drop inside your tree.
	**/
	public var dragAndDropInterface :
	{
		/**
			Called when the user starts a drag and drop operation on `item`.
			Fill event.dataTransfer with the information you want to transfer, you can use getSelectedItems to handle dragging more than
			one item at a time.
			Return `true` if the drag operation is allowed, and `false` to cancel it
		**/
		onDragStart: (item: TreeItem, event : hide.tools.DragAndDrop.DragData) -> Bool,

		/**
			Called when the user hovers on `target` with a drag and drop operation. You need to return what drop orperation is allowed
			on the given object
		**/
		getItemDropFlags: (target: TreeItem, event : hide.tools.DragAndDrop.DragData) -> DropFlags,

		/**
			Called when the user drops an item on `target` and getItemDropFlags returned at least one valid flag.
			`where` tells you where the item was dropped, and you can use `event.dataTransfer` to know what was dropped
		**/
		onDrop: (target: TreeItem, where: DropOperation, event : hide.tools.DragAndDrop.DragData) -> Void
	} = null;

	/**
		Called when the user right click an item (or the background) of the tree.
		`item` will be null if the background was clicked (root item context menu). Default is do nothing
	**/
	public dynamic function onContextMenu(item: TreeItem, event : js.html.MouseEvent) {
	}

	// Separate definition to onContextMenu to allow .bind()
	function contextMenuHandler(data: TreeItemData<TreeItem>, event : js.html.MouseEvent) {
		event.stopPropagation();
		event.preventDefault();

		if ((data == null || !selection.exists(cast data)) && !event.shiftKey) {
			clearSelection();
			if (data != null)
				setSelection(data, true);
		}
		onContextMenu(data?.item, event);
	}

	/**
		Called when the user renamed the item via F2 / Context menu
	**/
	public var onNameChange : (item: TreeItem, newName: String) -> Void;

	/**
		Called for each of your items in the tree. for the root elements, get called with null as a parameter
	**/
	public dynamic function getChildren(item: TreeItem) : Array<TreeItem> {return null;}

	/**
		Called to know if an item in the tree can be opened or has children. Default to calling getChildren and seeing if it returns false.
		Set this function to optimise the initial loading of the tree if getChildren is expensive
	**/
	public dynamic function hasChildren(item : TreeItem) : Bool {
		var children = getChildren(item);
		if (children == null)
			return false;
		return children.length > 0;
	}

	public function getSelectedItems() : Array<TreeItem> {
		return [for (item => _ in selection) (cast item:TreeItemData<TreeItem>).item];
	}

	public function refreshItem(item: TreeItem) {
		var data = itemMap.get(cast item);
		if (data != null) {
			updateData(data);
			generateChildren(data);
			applyStyle(item, data.element);
			queueRefresh(Search);
			queueRefresh(RegenHeader);
		}
	}

	function updateData(data : TreeItemData<TreeItem>) {
		data.children = null; // invalidate children if we are regenerating the tree
		data.name = StringTools.htmlEscape(getName(data.item));
		var uniqueName = getUniqueName(data.item);
		if (data.uniqueName == null && uniqueName != null) {
			// first load, get open state from the saved data on disk
			data.open = openState.get(uniqueName) ?? false;
		}
		data.uniqueName = uniqueName;
	}

	function generateChildren(parentData: TreeItemData<TreeItem>) : Array<TreeItemData<TreeItem>> {
		var childrenTreeItem = getChildren(parentData?.item);

		var childrenData : Array<TreeItemData<TreeItem>> = [];
		if (childrenTreeItem != null) {
			for (childItem in childrenTreeItem) {
				var childData : TreeItemData<TreeItem> = hrt.tools.MapUtils.getOrPut(itemMap, cast childItem, {
					item: childItem,
					parent: null,
					uniqueName: null,
					filterState: Visible,
					children: null,
					depth: 0,
					element: null,
					name: null,
					nameCache: null,
					open: false,
				});
				childData.parent = parentData;
				childData.depth = parentData?.depth + 1 ?? 0;
				updateData(childData);
				childrenData.push(childData);
			}
		}
		if (parentData != null) {
			parentData.children = childrenData;
		}
		return childrenData;
	}

	public function rebuildTree() {
		// itemMap holds the open state not saved yet
		if (currentRefreshFlags.has(SaveOpen))
			saveOpenState();

		itemMap.clear();
		rootData = generateChildren(null);
		recLoadChildren(rootData);

		queueRefresh(Search);
	}

	function recLoadChildren(items: Array<TreeItemData<TreeItem>>) {
		for (item in items) {
			if (item.children == null) {
				generateChildren(item);
				recLoadChildren(item.children);
			}
		}
	}

	function regenerateFlatData() {
		flatData = [];
		flattenRec(rootData, flatData);
	}

	public function selectItem(item: TreeItem, openSelf: Bool = false, clearPrevSelection : Bool = true) {
		if (clearPrevSelection)
			clearSelection();
		var data = itemMap.get(cast item);
		if (data == null) {
			return;
		}
		setSelection(data, true);
		currentItem = data;
		var cur = openSelf ? data : data.parent;
		while (cur != null) {
			toggleDataOpen(cur, true);
			cur = cur.parent;
		}
	}

	public function rename(item: TreeItem) : Void {
		if (onNameChange == null)
			return;
		var data = itemMap.get(cast item);
		if (data == null)
			return;

		var name = data.element.querySelector("fancy-tree-name");
		//name.innerText = data.name;
		name.contentEditable = "plaintext-only";
		var edit = new ContentEditable(null, new Element(name));

		edit.onChange = (newValue) -> {
			onNameChange(item, name.textContent);
			queueRefresh(RegenHeader);
			element.focus();
		}

		edit.onCancel = () -> {
			queueRefresh(RegenHeader);
			element.focus();
		}

		edit.element.focus();
	}

	/**
		Filter the tree with a search bar owned by the caller
	**/
	public function setSearch(search: String) {
		currentSearch = search.toLowerCase();
		queueRefresh(Search);
	}

	function onSearchClose() {
		element.get(0).focus();
		currentSearch = "";

		if (currentItem != null) {
			var cur = currentItem.parent;
			while(cur != null) {
				toggleDataOpen(cur, true);
				cur = cur.parent;
			}
		}
		queueRefresh(Search);
		queueRefresh(FocusCurrent);
	}

	function inputHandler(e: js.html.KeyboardEvent) {
		if (!allowSearch)
			return;

		if (hide.ui.Keys.matchJsEvent("search", e, ide.currentConfig)) {
			e.stopPropagation();
			e.preventDefault();

			onSearch();
			searchBarClosable.toggleOpen(true);
			searchBar.select();
			currentSearch = searchBar.value.toLowerCase();
			queueRefresh(Search);
			return;
		}

		if (hide.ui.Keys.matchJsEvent("rename", e, ide.currentConfig) && selection.iterator().hasNext()) {
			e.stopPropagation();
			e.preventDefault();

			if (currentItem != null)
				rename(currentItem.item);
			return;
		}

		if (e.key == "Escape") {
			if (searchBarClosable.isOpen()) {
				e.stopPropagation();
				e.preventDefault();

				onSearchEnd();
				searchBarClosable.toggleOpen(false);
				searchBar.blur();

				onSearchClose();
			}
			return;
		}

		if (e.key.length == 1 && quickGoto && !e.ctrlKey && !e.altKey && !e.metaKey) {
			if (searchBar.hasFocus())
				return;
			e.stopPropagation();
			e.preventDefault();

			var time = haxe.Timer.stamp();
			if (time - gotoFileLastTime > gotoFileKeyMaxDelay) {
				gotoFileCurrentMatch = "";
			}

			gotoFileLastTime = time;

			var lower = e.key.toLowerCase();
			if (lower != gotoFileCurrentMatch) {
				gotoFileCurrentMatch += lower;
			}

			var start = currentItem != null ? flatData.indexOf(currentItem) : 0;
			if (start < 0)
				start = 0;
			for (i in 0 ... flatData.length) {
				var item = flatData[(start + i + 1) % flatData.length];
				if (StringTools.startsWith(item.name.toLowerCase(), gotoFileCurrentMatch)) {
					selectItem(item.item);
					break;
				}
			}
			return;
		}

		var delta = 0;
		switch (e.key) {
			case "ArrowUp":
				delta -= 1;
			case "ArrowDown":
				delta += 1;
			case "PageUp":
				delta -= 10;
			case "PageDown":
				delta += 10;
		}

		if (delta != 0) {
			e.stopPropagation();
			e.preventDefault();
			moveCurrent(delta);
			return;
		}

		if (currentItem == null || searchBar?.hasFocus())
			return;

		if (e.key == "ArrowRight" && hasChildren(currentItem.item)) {
			e.stopPropagation();
			e.preventDefault();

			if (currentItem == null || isOpen(currentItem)) {
				moveCurrent(1);
			}
			else if (currentItem != null && !isOpen(currentItem)) {
				toggleDataOpen(currentItem, true);
			}
			return;
		}
		if (e.key == "ArrowLeft") {
			e.stopPropagation();
			e.preventDefault();

			var anyChildren = hasChildren(currentItem.item);
			var goToParent = !anyChildren && currentItem.parent != null;
			goToParent = goToParent || anyChildren && !isOpen(currentItem);

			if (goToParent && currentItem.parent != null) {
				currentItem = currentItem.parent;
			} else if(anyChildren && currentItem != null) {
				toggleDataOpen(currentItem, false);
			}
			return;
		}

		if (e.key == "Enter") {
			e.stopPropagation();
			e.preventDefault();

			clearSelection();
			if (currentItem != null) {
				setSelection(currentItem, true);
			}
			onSelectionChanged(true);
			return;
		}
	}

	public function moveCurrent(delta: Int) {
		if (delta == 0)
			return;
		if (flatData.length <= 0)
			return;

		if (searchBarClosable.isOpen() && searchBar.hasFocus()) {
			searchBar.blur();
			element.focus();
		}

		currentVisible = true;

		var currentIndex = flatData.indexOf(currentItem);
		if (currentIndex < 0) {
			currentItem = flatData[0];
			return;
		}

		var nextIndex = currentIndex + delta;
		if (nextIndex < 0) {
			if (searchBarClosable.isOpen()) {
				searchBar.select();
				currentItem = null;
				currentVisible = false;
				return;
			}
			else {
				nextIndex = 0;
			}
		}

		if (nextIndex > flatData.length-1)
			nextIndex = flatData.length-1;

		if (nextIndex != currentIndex) {
			currentItem = flatData[nextIndex];
		}
	}

	var lastHeight : Null<Int> = null;

	function saveOpenState() {
		var openState = {};
		for (item in itemMap) {
			if (item.open) {
				Reflect.setField(openState, item.uniqueName, true);
			}
		}
		displayState.set("openState", openState);
		currentRefreshFlags.unset(SaveOpen);
	}

	// Never call this function directly, instead call queueRefresh();
	function onRefreshInternal() {
		if (currentRefreshFlags.has(SaveOpen))
			saveOpenState();

		if (currentRefreshFlags.has(Search)) {
			filterRec(rootData);
			currentRefreshFlags.set(Flat);
		}

		if (currentRefreshFlags.has(Flat) || flatData == null) {
			regenerateFlatData();
		}

		var scrollHeight = scroll.getBoundingClientRect().height;
		var offsetTop = useCustomScroll ? scroll.getElementsByClassName("top")[0].getBoundingClientRect().height : 0;
		var oldChildren = [for (node in itemContainer.childNodes) node];

		var itemHeightPx = 20;

		var height = itemHeightPx * flatData.length;
		if (height != lastHeight) {
			itemContainer.style.height = '${height}px';
			lastHeight = height;
		}

		if (currentRefreshFlags.has(FocusCurrent)) {
			var currentIndex = flatData.indexOf(currentItem);

			if (currentIndex >= 0) {
				var currentHeight = currentIndex * itemHeightPx + offsetTop;
				if (currentHeight < scroll.scrollTop) {
					scroll.scrollTo(scroll.scrollLeft, currentHeight);
				}

				if (currentHeight + itemHeightPx - scrollHeight > scroll.scrollTop) {
					scroll.scrollTo(scroll.scrollLeft, currentHeight + itemHeightPx - scrollHeight);
				}
			}
		}

		var clipStart = scroll.scrollTop - offsetTop;
		var clipEnd = scrollHeight + clipStart;
		var itemStart = hxd.Math.floor(clipStart / itemHeightPx);
		var itemEnd = hxd.Math.ceil(clipEnd / itemHeightPx);

		for (index in hxd.Math.imax(itemStart, 0) ... hxd.Math.imin(flatData.length, itemEnd + 1)) {
			var data = flatData[index];
			var element = genElement(data);
			element.style.transform = 'translate(0, ${index * itemHeightPx}px)';
			if (!oldChildren.remove(element))
				itemContainer.appendChild(element);
		}

		for (oldChild in oldChildren) {
			if (itemContainer.contains(oldChild))
				itemContainer.removeChild(oldChild);
		}

		currentRefreshFlags = RefreshFlags.ofInt(0);
		refreshQueued = false;
	}

	public function invalidateChildren(item: TreeItem) {
		var data = itemMap.get(cast item);
		if (data == null)
			return;
		data.children = null;
		queueRefresh(Search);
	}

	public function filterRec(children: Array<TreeItemData<TreeItem>>, parentMatch: Bool = false) : Bool {
		var anyVisible = false;
		var searchQuery = hide.Search.createSearchQuery(currentSearch);
		for (child in children) {
			child.filterState = FilterFlags.ofInt(0);
			child.searchRanges = null;

			if (child.children == null) {
				generateChildren(child);
			}

			if (parentMatch) {
				child.filterState |= Visible;
			}

			if (currentSearch.length == 0) {
				child.filterState |= Visible;
			} else {
				child.searchRanges = hide.Search.computeSearchRanges(child.name, searchQuery);
				if (child.searchRanges != null) {
					child.filterState |= MatchSearch;
					child.filterState |= Visible;
					child.filterState |= Open;
				}
			}

			if(filterRec(child.children, child.filterState.has(MatchSearch)) && currentSearch.length > 0) {
				child.filterState |= Visible;
				child.filterState |= Open;
			}

			anyVisible = anyVisible || child.filterState.has(Visible);
		}

		return anyVisible;
	}

	function genElement(data: TreeItemData<TreeItem>) : js.html.Element {
		var element : js.html.Element = data.element;

		if (currentRefreshFlags.has(RegenHeader) && data.element != null) {
			data.element.remove();
			data.element = null;
			data.buttons = null;
		}

		if (data.element == null) {
			element = js.Browser.document.createElement("fancy-tree-item");
			element.style.setProperty("--depth", Std.string(data.depth));
			data.iconCache = null;
			data.nameCache = null;

			element.innerHTML =
			'
				<fancy-tree-icon class="caret"></fancy-tree-icon>
				<fancy-tree-icon class="header-icon"></fancy-tree-icon>
				<fancy-tree-name></fancy-tree-name>
				<fancy-flex-fill></fancy-flex-fill>
			';

			var fold = element.querySelector(".caret");
			fold.addEventListener("click", (e) -> {
				toggleDataOpen(data);
				e.stopPropagation();
			});

			element.onclick = dataClickHandler.bind(data);
			element.oncontextmenu = contextMenuHandler.bind(data);
			element.ondblclick = doubleClickHander.bind(data);
			element.onmouseenter = (e) -> {
				hoveredData = data;
				updatePreview();
			}

			data.element = element;

			var buttons = getButtons(data.item);
			data.buttons = [];
			for (buttonData in buttons) {
				var button = {
					element: js.Browser.document.createElement("fancy-button"),
					button: buttonData,
					iconCache: null,
				};
				data.buttons.push(button);

				button.element.classList.add("quieter");

				button.element.onclick = (e: js.html.MouseEvent) -> {
					e.stopPropagation();
					button.button.click(data.item);
					queueRefresh();
				};

				button.element.ondblclick = (e: js.html.MouseEvent) -> {
					e.stopPropagation();
				};

				element.appendChild(button.element);
			}

			setupDragAndDrop(data);
			applyStyle(data.item, element);
		}

		var fold = element.querySelector(".caret");
		fold.classList.toggle("hidden", !hasChildren(data.item));
		element.classList.toggle("open", isOpen(data));
		element.classList.toggle("selected", selection.exists(cast data));
		element.classList.toggle("current", currentVisible && currentItem == data);

		var icon = element.querySelector(".header-icon");
		var iconContent = getIcon(data.item);
		icon.classList.toggle("button-hidden", iconContent == null);
		if (iconContent != null && iconContent != data.iconCache) {
			icon.innerHTML = iconContent;
			data.iconCache = iconContent;
		}

		var nameElement = element.querySelector("fancy-tree-name");
		element.title = data.name;

		if (data.name != data.nameCache) {
			data.nameCache = data.name;
			nameElement.innerHTML = data.name;
		}

		if (data.searchRanges != null) {
			hide.Search.cssHighlight(nameElement, data.searchRanges);
		} else {
			hide.Search.clearCssHighlight(nameElement);
		}

		for (button in data.buttons) {
			var icon = button.button.getIcon(data.item);
			if (icon != button.iconCache && icon != null) {
				button.element.innerHTML = icon;
				button.iconCache = icon;
			}
			button.element.classList.toggle("hidden", button.button.forceVisiblity == null || !button.button.forceVisiblity(data.item));
		}

		return data.element;
	}

	function setupDragAndDrop(data: TreeItemData<TreeItem>) {
		if (dragAndDropInterface != null) {

			function dragStart(e: hide.tools.DragAndDrop.DragEvent, dragData: hide.tools.DragAndDrop.DragData) : Void {
				if (!selection.get(cast data)) {
					clearSelection();
					setSelection(data, true);
				}

				moveLastDragOver = null;

				if (dragAndDropInterface.onDragStart(data.item, dragData)) {
					dragData.setThumbnail(data.element);
				} else {
					dragData.cancel();
				}
			};

			hide.tools.DragAndDrop.makeDraggable(data.element, dragStart);

			function onDropEvent(event: hide.tools.DragAndDrop.DropEvent, dragData: hide.tools.DragAndDrop.DragData) : Void {
				switch(event) {
					case Move:
						var operation = getDragOperation(data,dragData);
						if (operation == null) {
							dragData.dropTargetValidity = ForbidDrop;
							return;
						}

						// Auto open item if the user hover for enough time
						if (operation == Inside) {
							var time = haxe.Timer.stamp();

							if (moveLastDragOver != data) {
								moveLastDragOver = data;
								moveLastDragOverStart = haxe.Timer.stamp();
							}

							if (time - moveLastDragOverStart > overDragOpenDelaySec && !isOpen(data)) {
								toggleDataOpen(data, true);
							}
						}
						setDragStyle(data.element, operation);
						dragData.dropTargetValidity = AllowDrop;
						return;
				case Leave:
					setDragStyle(data.element, null);
				case Enter:
					var operation = getDragOperation(data, dragData);
					if (operation != null) {
						setDragStyle(data.element, operation);
					}
				case Drop:
					var operation = getDragOperation(data,dragData);
					if (operation != null) {
						dragAndDropInterface.onDrop(data.item, operation, dragData);
					}
				};
			};

			hide.tools.DragAndDrop.makeDropTarget(data.element, onDropEvent);
		}
	}

	function setDragStyle(element: js.html.Element, target: Null<DropOperation>) {
		element.classList.toggle("feedback-drop-top", target == Before);
		element.classList.toggle("feedback-drop-bot", target == After);
		element.classList.toggle("feedback-drop-in", target == Inside);
	}

	function getDragOperation(data: TreeItemData<TreeItem>, dragData: hide.tools.DragAndDrop.DragData) : DropOperation {
		var element = data.element;
		var flags = dragAndDropInterface.getItemDropFlags(data.item, dragData);
		if (flags == DropFlags.ofInt(0)) {
			return null;
		}

		if (!flags.has(Reorder)) {
			return Inside;
		}

		var rect = element.getBoundingClientRect();
		var nameRect = element.getBoundingClientRect();

		if (!flags.has(Reparent)) {
			if (dragData.mouseY > rect.top + rect.height / 2.0) {
				return After;
			}
			return Before;
		}
		else {
			final split = 1.0 / 3.0;
			if (dragData.mouseY < rect.top + rect.height * split) {
				return Before;
			}
			if (dragData.mouseY > rect.top + rect.height * (1.0-split)) {
				return After;
			}
			return Inside;
		}
	}

	public function clearSelection() {
		selection.clear();
		queueRefresh();
		onSelectionCleared();
	}



	function setSelection(data: TreeItemData<TreeItem>, select: Bool) {
		if (data == null)
			return;

		if (select) {
			selection.set(cast data, true);
		} else {
			selection.remove(cast data);
		}
	}

	function doubleClickHander(data: TreeItemData<TreeItem>, event: js.html.MouseEvent) : Void {
		onDoubleClick(data.item);
	}

	function dataClickHandler(data: TreeItemData<TreeItem>, event: js.html.MouseEvent) : Void {
		if (!event.ctrlKey) {
			clearSelection();
		}

		var currentIndex = flatData.indexOf(currentItem);
		if (event.shiftKey && currentIndex >= 0) {
			var newIndex = flatData.indexOf(data);

			var min = hxd.Math.imin(currentIndex, newIndex);
			var max = hxd.Math.imax(currentIndex, newIndex);

			for (i in min...max + 1) {
				setSelection(flatData[i], true);
			}
		} else {
			setSelection(data, !selection.exists(cast data));
		}

		if (!(event.shiftKey && !event.ctrlKey) || currentItem == null)
			currentItem = data;
		onSelectionChanged(false);

		queueRefresh();
	}

	public function openItem(item: TreeItem, ?force: Bool) {
		var data = itemMap.get(cast item);
		if (data != null) {
			toggleDataOpen(data, force);
		}
	}

	public function collapseItem(item: TreeItem) {
		var data = itemMap.get(cast item);
		if (data == null)
			return;

		function collapseData(data: TreeItemData<TreeItem>) {
			toggleDataOpen(data, false);
			for (child in data.children) {
				collapseData(child);
			}
		}

		collapseData(data);
	}

	public function expandAll() {
		for (data in itemMap) {
			if (data.children.length > 0)
				toggleDataOpen(data, true);
		}
	}

	function childOf(child: TreeItemData<TreeItem>, parent: TreeItemData<TreeItem>) {
		var current = child;
		while (current != null) {
			if (current == parent) {
				return true;
			}
		}
		return false;
	}

	function toggleDataOpen(data: TreeItemData<TreeItem>, ?force: Bool) {
		var want = force ?? !isOpen(data);
		if (currentSearch.length > 0) {
			data.filterState.setTo(Open, want);
		}

		if (data.open != want) {
			data.open = want;
			queueRefresh(Flat);
			queueRefresh(SaveOpen);
		}
	}

	var refreshQueued : Bool = false;
	var currentRefreshFlags : RefreshFlags = RefreshFlags.ofInt(0);


	// TODO(ces) : The main release of haxe doesn't support type inference with `|` which make using
	// queueRefresh with an EnumFlag as an argument cumbersome. Untill then, make multiple queueRefresh calls
	// with each of the flags you want to set
	public function queueRefresh(?flag: RefreshFlag = null) {
		if (flag != null) {
			currentRefreshFlags.set(flag);
		}
		if (!refreshQueued) {
			refreshQueued = true;
			js.Browser.window.requestAnimationFrame((_) -> onRefreshInternal());
		}
	}

	public static function animateReveal(element: js.html.Element, reveal: Bool, durationMs: Int = 75) {
		function finish() {
			if (reveal) {
				element.style.height = "auto";
			} else {
				element.style.height = null;
			}
		};
		for (anim in element.getAnimations()) {
			anim.cancel();
		}

		if (durationMs > 0) {
			var anim = element.animate([
				{height: "0px"},
				{height: '${element.scrollHeight}px'},
			], {
				duration: durationMs,
				iterations: 1,
				direction: reveal ? js.html.PlaybackDirection.NORMAL : js.html.PlaybackDirection.REVERSE,
				easing: "ease-in",
			});

			anim.onfinish = (e) -> finish();
		}
		else {
			finish();
		}
	}
	function flattenRec(currentArray: Array<TreeItemData<TreeItem>>, targetArray: Array<TreeItemData<TreeItem>>) {
		for (child in currentArray) {
			if (!child.filterState.has(Visible)) continue;
			targetArray.push(child);
			if (isOpen(child)) {
				if (child.children == null)
					generateChildren(child);
				flattenRec(child.children, targetArray);
			}
		}
	}

	function isOpen(data: TreeItemData<TreeItem>) {
		// // Always open folders that have selected children
		// for (selected => _ in selection) {
		// 	var cur = (cast selected:TreeItemData<TreeItem>).parent;
		// 	while (cur != null) {
		// 		if (data == cur)
		// 			return true;
		// 		cur = cur.parent;
		// 	}
		// }

		return (data.open) || data.filterState.has(Open);
	}

	function getTreeItemData(item: TreeItem) : TreeItemData<TreeItem> {
		for (i in itemMap.keys())
			if (itemMap.get(i).item == item)
				return itemMap.get(i);
		return null;
	}

}