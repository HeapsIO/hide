package hide.view;

import hide.tools.FileManager;
import hide.tools.FileManager.FileEntry;

typedef FavoriteEntry = {
	parent : FavoriteEntry,
	children : Array<FavoriteEntry>,
	?ref : FileEntry,
}

typedef FileBrowserState = {
	savedLayout: Layout,
}

enum abstract Layout(String) {
	var SingleTree;
	var SingleMiniature;
	var Vertical;
	var Horizontal;
}

class FileBrowser extends hide.ui.View<FileBrowserState> {
	static var FAVORITES_KEY = "filebrowser_favorites";
	static var DRAG_FILE_TREE_KEY = "drag/filetree";

	var fileTree: Element;
	var fileIcons: Element;

	var root : FileEntry;
	var breadcrumbs : js.html.OListElement;

	var layout(default, set): Layout;

	var history: Array<FileEntry> = [];
	var historyPos: Int;

	function set_layout(newLayout: Layout) : Layout {
		layout = newLayout;
		state.savedLayout = layout;
		saveState();

		browser.setAttribute("layout", cast layout);

		layoutButton.icon = switch (layout) {
			case SingleTree: HideRes.icon.split_tree.entry.path;
			case SingleMiniature: HideRes.icon.split_gallery.entry.path;
			case Horizontal: HideRes.icon.split_horizontal.entry.path;
			case Vertical: HideRes.icon.split_vertical.entry.path;
		}

		panels.setAttribute("direction", layout == Vertical ? "vertical" : "horizontal");

		leftPanel.setAttribute("size", "300"); // reset splitter size
		leftPanel.hidden = layout == SingleMiniature;
		// alone, the tree fills the view
		if (layout == SingleTree)
			leftPanel.removeAttribute("anchor");
		else
			leftPanel.setAttribute("anchor", "previous");
		rightPanel.hidden = layout == SingleTree;

		navContent.hidden = layout == SingleTree;
		galleryToolbar.hidden = layout != Vertical;
		if (layout == Vertical)
			galleryToolbar.moveBefore(navContent, null);
		else
			topToolbar.moveBefore(navContent, topToolbar.firstChild);

		applySearch();
		fullRefresh();

		return newLayout;
	}

	override function new(state) {
		super(state);

		this.favorites = projectState.get(FAVORITES_KEY);
		if (this.favorites == null)
			this.favorites = [];
	}

	override function buildTabMenu():Array<hrt.ui.HuiMenu.MenuItem> {
		var menu = super.buildTabMenu();

		menu.push({isSeparator: true});
		menu.push({
			label: "Display",
			menu: layoutMenu(),
		});

		menu.push({
			label: "Dock",
			menu: [{
				label: "Left",
				click: () -> {
					saveState();
					var newState : FileBrowserState = haxe.Json.parse(haxe.Json.stringify(state));
					newState.savedLayout = Vertical;
					close();
					ide.open("hide.view.FileBrowser", newState, hide.ui.View.DisplayPosition.Left);
				}
			},
			{
				label: "Bottom",
				click: () -> {
					saveState();
					var newState : FileBrowserState = haxe.Json.parse(haxe.Json.stringify(state));
					newState.savedLayout = Horizontal;
					close();
					ide.open("hide.view.FileBrowser", newState, hide.ui.View.DisplayPosition.Bottom);
				}
			},
			]
		});

		return menu;
	}

	function layoutMenu() : Array<hrt.ui.HuiMenu.MenuItem> {
		return [
			{
				label: "File Tree",
				secondaryIcon: HideRes.icon.split_tree,
				radio: () -> layout == SingleTree,
				click: () -> layout = SingleTree,
				stayOpen: true,
			},
			{
				label: "Gallery",
				secondaryIcon: HideRes.icon.split_gallery,
				radio: () -> layout == SingleMiniature,
				click: () -> layout = SingleMiniature,
				stayOpen: true,
			},
			{
				label: "Horizontal",
				secondaryIcon: HideRes.icon.split_horizontal,
				radio: () -> layout == Horizontal,
				click: () -> layout = Horizontal,
				stayOpen: true,
			},
			{
				label: "Vertical",
				secondaryIcon: HideRes.icon.split_vertical,
				radio: () -> layout == Vertical,
				click: () -> layout = Vertical,
				stayOpen: true,
			},
		];
	}


	var currentFolder : FileEntry;
	var currentSearch : Array<FileEntry> = [];
	var currentSearchRanges : Map<FileEntry, hide.Search.SearchRanges> = [];
	var searchString: String = "";
	var fancyGallery : hide.comp.FancyGallery<FileEntry>;
	var fancyTree: hide.comp.FancyTree<FileEntry>;

	var search : hide.html.comp.Search;
	var noResults : js.html.Element;

	var browser : js.html.Element;
	var panels : hide.html.comp.SplitContainer;
	var leftPanel : js.html.Element;
	var rightPanel : js.html.Element;
	var topToolbar : js.html.Element;
	var galleryToolbar : js.html.Element;
	var navContent : js.html.Element;
	var layoutButton : hide.html.comp.Button;
	var buttonBack : hide.html.comp.Button;
	var buttonForward : hide.html.comp.Button;

	var delaySelectGallery: String = null;
	var delaySelectFileTree: String = null;
	var delayedSelectItem : FileEntry = null;
	var stats: js.html.Element;
	var statFileCount: Int = 0;
	var statFileFiltered: Int = 0;

	var favorites : Array<String>;
	var favoritesTree : hide.comp.FancyTree<FavoriteEntry>;

	var galleryRefreshQueued = false;
	function queueGalleryRefresh() {
		if (!galleryRefreshQueued) {
			galleryRefreshQueued = true;
			js.Browser.window.requestAnimationFrame((_) -> onGalleryRefreshInternal());
		}
	}


	function onGalleryRefreshInternal() {
		galleryRefreshQueued = false;
		hide.tools.FileManager.inst.clearRenderQueue();
		currentSearch = [];
		currentSearchRanges = [];
		statFileCount = 0;
		statFileFiltered = 0;

		var validFolder = currentFolder;
		while(validFolder != null && !sys.FileSystem.exists(validFolder.getPath())) {
			validFolder = validFolder.parent;
		}
		if (validFolder == null) {
			validFolder = root;
		}
		if (validFolder != currentFolder) {
			currentFolder = validFolder;
			fancyTree.clearSelection();
			fancyTree.selectItem(currentFolder);
		}

		// In SingleTree layout, the search filters the tree instead
		var gallerySearch = layout == SingleTree ? "" : searchString;
		if (gallerySearch.length == 0) {
			currentSearch = currentFolder.children;
			currentSearch = currentSearch.filter(filterFiles);
			statFileFiltered = currentSearch.length;
		} else {
			var query = hide.Search.createSearchQuery(gallerySearch);

			function rec(files: Array<FileEntry>) {
				for (file in files) {
					if (file.kind == Dir) {
						if (file.children == null) {
							throw "null children";
						}
						rec(file.children);
					}
					else {
						if (!filterFiles(file))
							continue;

						statFileFiltered ++;

						var ranges = hide.Search.computeSearchRanges(file.name, query);
						if (ranges == null) {
							continue;
						}
						currentSearchRanges.set(file, ranges);

						currentSearch.push(file);
					}
				}
			}

			rec(root.children);
		}

		currentSearch.sort(FileEntry.compareFile);

		statFileCount = currentSearch.length;
		statFileFiltered -= statFileCount;
		refreshStats();

		noResults.hidden = currentSearch.length > 0;
		noResults.classList.toggle("for-search", gallerySearch.length > 0);

		for (i => _ in currentSearch) {
			var child = currentSearch[currentSearch.length - i - 1];
			if ((child.iconPath == null || child.iconPath == "loading") && child.kind == File) {
				child.getIcon((_) -> fancyGallery.refreshThumbnail(child));
			}
		}

		fancyGallery.queueRefresh(Items);

		if (delayedSelectItem != null) {
			fancyGallery.selectItem(delayedSelectItem);
			fancyGallery.queueRefresh(FocusCurrent);
			delayedSelectItem = null;
		}
	}

	function refreshStats() {
		stats.innerText = 'Showing ${hide.comp.SceneEditor.splitCentaines(statFileCount)} files (${hide.comp.SceneEditor.splitCentaines(statFileFiltered)} filtered)';
	}

	function onFileChange(file: FileEntry) {
		if (delaySelectFileTree != null) {
			var item = FileManager.inst.getFileEntry(delaySelectFileTree);
			if (item != null) {
				fancyTree.selectItem(item, false);
				delaySelectFileTree = null;
			}
		}

		if (delaySelectGallery != null) {
			var item = FileManager.inst.getFileEntry(delaySelectGallery);
			if (item != null) {
				fancyGallery.selectItem(item);
				delaySelectGallery = null;
			}
		}

		fancyTree.invalidateChildren(file);
		queueGalleryRefresh();
	}

	function fullRefresh() {
		fancyTree.rebuildTree();
		queueGalleryRefresh();
	}

	/**
		The single search bar filters the tree in SingleTree layout, the gallery otherwise
	**/
	function applySearch() {
		var treeSearch = layout == SingleTree ? searchString : "";
		fancyTree.setSearch(treeSearch);
		if (favorites.length > 0)
			favoritesTree.element.parent().toggle(treeSearch.length == 0);
		queueGalleryRefresh();
	}

	function filterFiles(entry: FileEntry) {
		return !entry.ignored;
	}

	public function refreshVCS() {
		fancyTree.queueRefresh();
		fancyGallery.queueRefresh();
	}

	function getIcon(item : FileEntry) : String {
		var vcsClass = switch(item.vcsStatus) {
			case None: "";
			case UpToDate: Ide.inst.currentConfig.get("hide.svnShowVersionedFiles") ? "fancy-status-icon fancy-status-icon-ok" : "";
			case Modified: Ide.inst.currentConfig.get("hide.svnShowModifiedFiles") ? "fancy-status-icon fancy-status-icon-modified" : "";
		};

		if (item.kind == Dir)
			return '<div class="ico ico-folder ${vcsClass}"></div>';
		var ext = Extension.getExtension(item.name);
		if (ext != null) {
			if (ext?.options.icon != null) {
				return '<div class="ico ico-${ext.options.icon} ${vcsClass}" title="${ext.options.name ?? "Unknown"}"></div>';
			}
		}
		return '<div class="ico ico-file ${vcsClass}" title="Unknown"></div>';
	}

	static public function getThumbnail(item : FileEntry) {
			if (item.kind == Dir) {
				return '<fancy-image style="background-image:url(\'res/icons/svg/big_folder.svg\')"></fancy-image>';
			}
			else if (item.iconPath == "loading") {
				return '<fancy-image class="loading" style="background-image:url(\'res/icons/loading.gif\')"></fancy-image>';
			}
			else if (item.iconPath != null) {
				var url = "file://" + item.iconPath;
				return '<fancy-image class="thumb" style="background-image:url(\'${url}\')"></fancy-image>';
			}
			else {
				return '<fancy-image style="background-image:url(\'res/icons/svg/file.svg\')"></fancy-image>';
			}
		};

	override function onDisplay() {
		keys.register("undo", function() undo.undo());
		keys.register("redo", function() undo.redo());

		root = FileManager.inst.fileRoot;

		hide.html.Html.build(element.get(0),
			<file-browser id="browserElement">
				<hide-panel-base>
					<hide-toolbar id="topBar" role="toolbar" aria-label="File browser">
						<hide-contents id="navContentElement" class="nav-content">
							<hide-group>
								<hide-button id="backButton" class="quiet medium-square" title="Back" aria-label="Back" icon={HideRes.icon.back} onclick={previousDir}/>
								<hide-button id="forwardButton" class="quiet medium-square" title="Forward" aria-label="Forward" icon={HideRes.icon.forward} onclick={forwardDir}/>
								<hide-button class="quiet medium-square" title="Go to parent folder" aria-label="Go to parent folder" icon={HideRes.icon.back_one_level} onclick={() -> if (currentFolder.parent != null) openDir(currentFolder.parent, true)}/>
							</hide-group>
							<nav class="breadcrumbs" aria-label="Breadcrumbs">
								<ol id="breadcrumbList"></ol>
							</nav>
						</hide-contents>
						<hide-contents id="searchBar" class="search-content">
							<hide-search id="searchElement"/>
							<hide-button id="layoutMenuButton" class="quiet medium-square dropdown" title="Layout" aria-label="Layout" onclick={() -> hide.comp.ContextMenu.createDropdown(layoutMenuButton, layoutMenu())}/>
						</hide-contents>
					</hide-toolbar>
					<hide-split-container id="panelContainer" class="panels">
						<hide-panel id="left" class="left" anchor="previous" size="300">
							<fancy-scroll id="treeScroll">
								<div id="favoritesContainer" class="top"></div>
								<div id="treeContainer" class="bot"></div>
							</fancy-scroll>
						</hide-panel>
						<hide-panel id="right" class="right" tabindex="-1">
							<hide-toolbar id="galleryBar" role="toolbar" aria-label="Navigation"></hide-toolbar>
							<fancy-gallery id="galleryElement"></fancy-gallery>
							<div id="noResultsElement" class="no-results">
								<span class="search-message">No results found</span>
								<div class="search-message buttons">
									<fancy-button onclick={() -> search.clear()}><span class="label">Clear search</span></fancy-button>
								</div>
								<span class="empty-message">Empty folder</span>
							</div>
							<fancy-toolbar class="footer">
								<fancy-flex-fill></fancy-flex-fill>
								<span id="statsElement" class="stats"></span>
							</fancy-toolbar>
						</hide-panel>
					</hide-split-container>
				</hide-panel-base>
			</file-browser>
		);
		browser = browserElement;
		panels = panelContainer;
		leftPanel = left;
		rightPanel = right;
		topToolbar = topBar;
		galleryToolbar = galleryBar;
		navContent = navContentElement;
		layoutButton = layoutMenuButton;
		buttonBack = backButton;
		buttonForward = forwardButton;
		breadcrumbs = breadcrumbList;
		stats = statsElement;
		noResults = noResultsElement;

		search = searchElement;
		search.onSearch = (string, _) -> {
			searchString = string.toLowerCase();
			applySearch();
		};

		// Favorites tree

		favoritesTree = new hide.comp.FancyTree<FavoriteEntry>(new Element(favoritesContainer), {} );
		favoritesTree.displayState.setParent(projectState, "favoritesTree");
		favoritesTree.getChildren = (file: FavoriteEntry) -> {
			function rec(parent : FavoriteEntry) {
				if (parent.ref.children == null)
					return;
				for (c in parent.ref.children) {
					var f = { parent : parent, children : [], ref: FileManager.inst.getFileEntry(c.path) };
					parent.children.push(f);
					rec(f);
				}
			}

			if (file == null) {
				var fav : FavoriteEntry = {
					parent : null,
					children : [],
					ref : null
				}

				fav.children = [];
				for (f in favorites) {
					// Ref could be null if this f is a favorite of another project
					var ref = FileManager.inst.getFileEntry(f);
					if (ref == null)
						continue;
					var c = { parent: fav, children: [], ref: ref }
					fav.children.push(c);
					rec(c);
				}

				return [fav];
			}

			if (file?.ref?.kind == File)
				return null;
			if (file.children == null)
				throw "null children";

			return file.children;

			// return [for (c in file.children) { parent: file, children: [], ref: FileManager.inst.getFileEntry(c.ref.path) }];
		};
		favoritesTree.getName = (file: FavoriteEntry) -> return file.ref == null ? "Favorites" : file?.ref.name;
		favoritesTree.getUniqueName = (file: FavoriteEntry) -> {
			if (file == null)
				return "";
			if (file.ref == null)
				return "favorites";
			var relPath = file.ref.name;
			var p = file.parent;
			while (p != null) {
				var name = p.ref == null ? "favorites" : p.ref.name;
				relPath = name + "/" + relPath;
				p = p.parent;
			}
			return relPath;
		}
		favoritesTree.getIcon = (file: FavoriteEntry) -> {
			if (file.parent == null)
				return '<div class="ico ico-star"></div>';

			var fav = file.parent.ref == null ? "fancy-status-icon fancy-status-icon-star" : "";
			if (file.ref.kind == Dir)
				return '<div class="ico ico-folder $fav"></div>';
			var ext = Extension.getExtension(file.ref.name);
			if (ext != null) {
				if (ext?.options.icon != null) {
					return '<div class="ico ico-${ext.options.icon} $fav" title="${ext.options.name ?? "Unknown"}"></div>';
				}
			}
			return '<div class="ico ico-file $fav" title="Unknown"></div>';
		};
		favoritesTree.onContextMenu = (item: FavoriteEntry, event: js.html.MouseEvent) -> {
			var options : Array<hrt.ui.HuiMenu.MenuItem> = [];
			options.push({
				label: "Collapse",
				enabled: item != null,
				click: () -> {
					var collapseTarget = item;
					if (item.ref != null && item.ref.kind != Dir)
						collapseTarget = item.parent;
					favoritesTree.collapseItem(collapseTarget);
				}
			});
			options.push({
				label: "Collapse All",
				click: () -> {
					for (child in @:privateAccess favoritesTree.rootData)
						favoritesTree.collapseItem(child.item);
				}
			});
			options.push({
				isSeparator: true
			});

			// Root favorite tree options
			var isFavoriteRoot = item?.parent == null;
			if (isFavoriteRoot) {
				options.push({
					label: "Clear Favorites",
					click: () -> {
						favorites = [];
						projectState.set(FAVORITES_KEY, favorites);
						favoritesTree.rebuildTree();
						this.favoritesTree.element.parent().hide();
					}
				});

				hide.comp.ContextMenu.createFromEvent(event, options);
				return;
			}
			else {
				if (!this.favorites.contains(item.ref.getPath())) {
				options.push({ label: "Mark as Favorite", click : function() {
					var toAdd = [];
					var sel = favoritesTree.getSelectedItems();
					if (sel.length > 0)
						toAdd = sel;
					else
						toAdd = [item];

					for (a in toAdd)
						this.favorites.push(a.ref.getPath());
					projectState.set(FAVORITES_KEY, this.favorites);
					this.favoritesTree.rebuildTree();
					this.favoritesTree.element.parent().show();
				}});
				}
				else {
					options.push({ label: "Remove from Favorite", click : function() {
						var toRemove = [];
						var sel = favoritesTree.getSelectedItems();
						if (sel.length > 0)
							toRemove = sel;
						else
							toRemove = [item];

						for (a in toRemove)
							this.favorites.remove(a.ref.getPath());
						projectState.set(FAVORITES_KEY, this.favorites);
						this.favoritesTree.rebuildTree();
						if (this.favorites.length == 0)
							this.favoritesTree.element.parent().hide();
					}});
				}
			}

			hide.comp.ContextMenu.createFromEvent(event, options);
		};
		favoritesTree.onDoubleClick = (item: FavoriteEntry) -> {
			if (item?.ref?.kind == File)
				ide.openFile(item.ref.getPath());
			else
				favoritesTree.openItem(item);
		}
		favoritesTree.onSelectionChanged = (enterKey) -> {
			fancyTree.clearSelection();

			var selection = favoritesTree.getSelectedItems();

			// Sinc folder view with other filebrowser in SingleMiniature mode
			if (selection.length > 0) {
				if (selection[0].ref == null) return;

				openDir(selection[0].ref, false);
				var views = ide.getViews(hide.view.FileBrowser);
				for (view in views) {
					if (view == this)
						continue;
					if (view.layout == SingleMiniature) {
						view.openDir(selection[0].ref, false);
					}
				}
			}

			if (enterKey) {
				if (selection[0].ref.kind == File) {
					ide.openFile(selection[0].ref.getPath());
				}
			}
		}
		favoritesTree.dragAndDropInterface = {
			onDragStart: function(file: FavoriteEntry, e: hide.tools.DragAndDrop.DragData) : Bool {
				var selection = favoritesTree.getSelectedItems();
				if (selection.length <= 0)
					return false;

				var fileEntries = [];
				for (s in selection) {
					if (s.ref != null)
						fileEntries.push(s.ref);
				}

				e.data.set(DRAG_FILE_TREE_KEY, fileEntries);
				ide.setData(DRAG_FILE_TREE_KEY, cast fileEntries);
				return true;
			},
			getItemDropFlags: function(target: FavoriteEntry, e: hide.tools.DragAndDrop.DragData) : hide.comp.FancyTree.DropFlags {
				if (target == null)
					return Reorder;

				var fileEntries : Array<FileEntry> = cast e.data.get(DRAG_FILE_TREE_KEY) ?? [];
				fileEntries = fileEntries.copy();
				var containsFiles = fileEntries != null && fileEntries.length > 0;

				if (!containsFiles)
					return hide.comp.FancyTree.DropFlags.ofInt(0);

				// Can't drop a file on itself
				fileEntries.remove(target.ref);

				if (fileEntries.length == 0)
					return hide.comp.FancyTree.DropFlags.ofInt(0);

				if (target.ref.kind == Dir)
					return (Reorder:hide.comp.FancyTree.DropFlags) | Reparent;

				return Reorder;
			},
			onDrop: function(target: FavoriteEntry, operation: hide.comp.FancyTree.DropOperation, e: hide.tools.DragAndDrop.DragData) : Bool {
				if (target.ref.kind != Dir)
					target = target.parent;

				var fileEntries : Array<FileEntry> = cast e.data.get(DRAG_FILE_TREE_KEY) ?? [];
				fileEntries = fileEntries.copy();
				fileEntries.remove(target.ref);

				var files = [ for (f in fileEntries) f.path ];
				if (files.length == 0)
					return false;

				if(!ide.confirm('Really move files :\n${files.join("\n")}\nto target folder :\n${target.ref.getRelPath()}\n?\n(This could take a long time)')) {
					return true;
				}

				moveFiles(target.ref.getRelPath(), files);

				return true;
			}
		}

		favoritesTree.rebuildTree();

		if (this.favorites.length == 0)
			this.favoritesTree.element.parent().hide();

		// Ressources tree
		fancyTree = new hide.comp.FancyTree<FileEntry>(new Element(treeContainer), { search: true, customScroll: treeScroll } );
		fancyTree.displayState.setParent(projectState, "tree");
		fancyTree.getChildren = (file: FileEntry) -> {
			if (file == null)
				return [root];
			if (file.kind == File)
				return null;
			if (file.disposed)
				throw "disposed file";
			if (file.children == null)
				throw "null children";

			if (layout == SingleTree) {
				return file.children.filter(filterFiles);
			}
			return file.children.filter((file) -> file.kind == Dir && filterFiles(file));
		};

		fancyTree.getName = (file: FileEntry) -> return file?.name;
		fancyTree.getUniqueName = (file: FileEntry) -> file?.getRelPath();

		fancyTree.getIcon = getIcon;

		fancyTree.getPreview = (file: FileEntry) -> {
			if (file.kind == Dir)
				return null;

			if (file.iconPath == null || file.iconPath == "loading")
				file.getIcon((path) -> if (path != null) fancyTree.refreshPreview());

			// relative position so the tooltip is sized by its content
			return '<fancy-gallery-item style="position:relative;width:512px;height:544px">
				<fancy-thumbnail>${getThumbnail(file)}</fancy-thumbnail>
				<fancy-name>${file.name}</fancy-name>
			</fancy-gallery-item>';
		};

		fancyTree.onNameChange = renameHandler;

		fancyTree.dragAndDropInterface =
		{
			onDragStart: function(file: FileEntry, e: hide.tools.DragAndDrop.DragData) : Bool {
				var selection = fancyTree.getSelectedItems();
				if (selection.length <= 0)
					return false;
				e.data.set(DRAG_FILE_TREE_KEY, selection);
				ide.setData(DRAG_FILE_TREE_KEY, cast selection);
				return true;
			},
			getItemDropFlags: function(target: FileEntry, e: hide.tools.DragAndDrop.DragData) : hide.comp.FancyTree.DropFlags {
				if (target == null)
					return Reorder;

				var fileEntries : Array<FileEntry> = cast e.data.get(DRAG_FILE_TREE_KEY) ?? [];
				fileEntries = fileEntries.copy();
				var containsFiles = fileEntries != null && fileEntries.length > 0;

				if (!containsFiles)
					return hide.comp.FancyTree.DropFlags.ofInt(0);

				// Can't drop a file on itself
				fileEntries.remove(target);

				if (fileEntries.length == 0)
					return hide.comp.FancyTree.DropFlags.ofInt(0);

				if (target.kind == Dir)
					return (Reorder:hide.comp.FancyTree.DropFlags) | Reparent;

				return Reorder;
			},
			onDrop: function(target: FileEntry, operation: hide.comp.FancyTree.DropOperation, e: hide.tools.DragAndDrop.DragData) : Bool {
				target = target ?? root;
				if (target.kind != Dir)
					target = target.parent;

				var fileEntries : Array<FileEntry> = cast e.data.get(DRAG_FILE_TREE_KEY) ?? [];
				fileEntries = fileEntries.copy();
				fileEntries.remove(target);

				var files = [ for (f in fileEntries) f.path ];
				if (files.length == 0)
					return false;

				if(!ide.confirm('Really move files :\n${files.join("\n")}\nto target folder :\n${target.getRelPath()}\n?\n(This could take a long time)')) {
					return true;
				}

				moveFiles(target.getRelPath(), files);

				return true;
			}
		}

		fancyTree.onContextMenu = contextMenu.bind(false);

		fancyTree.rebuildTree();
		fancyTree.openItem(root, true);

		fancyTree.onDoubleClick = (item: FileEntry) -> {
			if (item.kind == File)
				ide.openFile(item.getPath());
			else
				fancyTree.openItem(item);
		}

		var resizeObserver = new hide.comp.ResizeObserver((_, _) -> {
			favoritesTree.queueRefresh();
			fancyTree.queueRefresh();
		});
		resizeObserver.observe(leftPanel);

		function focusContent() {
			var target = rightPanel.hidden ? fancyTree : fancyGallery;
			target.element.get(0).focus();
		}

		// Captured before the trees, which would open their own search bar
		browser.addEventListener("keydown", (e: js.html.KeyboardEvent) -> {
			if (hide.ui.Keys.matchJsEvent("search", e, ide.currentConfig)) {
				e.stopPropagation();
				e.preventDefault();

				search.select();
			}
		}, true);

		browser.addEventListener("keydown", (e: js.html.KeyboardEvent) -> {
			var searchFocused = search.hasFocus();
			if (e.key != "Escape" || e.defaultPrevented || (searchString.length == 0 && !searchFocused))
				return;

			e.stopPropagation();
			e.preventDefault();

			if (searchString.length > 0)
				search.clear();
			if (searchFocused)
				focusContent();
		});

		search.onClear = focusContent;

		// Moves the focus to the tree, which then gets the next keys
		search.addEventListener("keydown", (e: js.html.KeyboardEvent) -> {
			if (e.defaultPrevented || !rightPanel.hidden || (e.key != "ArrowDown" && e.key != "PageDown" && e.key != "PageUp"))
				return;

			e.stopPropagation();
			e.preventDefault();

			var tree = fancyTree.element.get(0);
			tree.focus();
			tree.dispatchEvent(new js.html.KeyboardEvent("keydown", {key: e.key, code: e.code, bubbles: true, cancelable: true}));
		});

		fancyGallery?.remove();
		fancyGallery = new hide.comp.FancyGallery<FileEntry>(null, new Element(galleryElement));
		fancyGallery.getItems = () -> {
			return currentSearch;
		}

		fancyGallery.getName = (item : FileEntry) -> item.name;
		fancyGallery.getTitle = (item : FileEntry) -> item.getRelPath();
		fancyGallery.getItemRanges = (item: FileEntry) -> currentSearchRanges.get(item);

		fancyGallery.getThumbnail = getThumbnail;

		fancyGallery.getIcon = getIcon;

		fancyGallery.onDoubleClick = (item: FileEntry) -> {
			if (item.kind == File) {
				ide.openFile(item.getPath());
			} else {
				openDir(item, true);
			}
		}

		fancyGallery.visibilityChanged = (item: FileEntry, visible: Bool) -> {
			var path = item.getPath();
			hide.tools.FileManager.inst.setPriority(path, visible ? 1 : 0);
		}

		fancyGallery.dragAndDropInterface = {
			onDragStart: (item: FileEntry, dragData: hide.tools.DragAndDrop.DragData) -> {
				var selection = getItemAndSelection(item, true);
				dragData.data.set(DRAG_FILE_TREE_KEY, selection);
				ide.setData(DRAG_FILE_TREE_KEY, cast selection);
				return true;
			}
		}

		fancyGallery.onContextMenu = contextMenu.bind(true);

		if (Ide.inst.currentConfig.get("hide.filebrowserDebugShowMenu")) {
			hide.html.Html.build(searchBar, <hide-button id="debugButton" class="quiet" title="Debug" label="Debug"/>);
			searchBar.prepend(debugButton);
			debugButton.onclick = (e) -> {
				hide.comp.ContextMenu.createDropdown(debugButton, [
					{
						label: "Kill render thread",
						click: () -> {
							@:privateAccess hide.tools.FileManager.inst.cleanupGenerator();
						}
					}
				]);
			};
		}

		openDir(root, false);


		fancyTree.onSelectionChanged = (enterKey) -> {
			favoritesTree.clearSelection();

			var selection = fancyTree.getSelectedItems();

			// Sinc folder view with other filebrowser in SingleMiniature mode
			if (selection.length > 0) {
				openDir(selection[0], false);
				var views = ide.getViews(hide.view.FileBrowser);
				for (view in views) {
					if (view == this)
						continue;
					if (view.layout == SingleMiniature) {
						view.openDir(selection[0], false);
					}
				}
			}

			if (enterKey) {
				if (selection[0].kind == File) {
					ide.openFile(selection[0].getPath());
				}
			}
		}

		// onDisplay runs again on rebuild : don't register twice
		FileManager.inst.onFileChangeHandlers.remove(onFileChange);
		FileManager.inst.onVCSStatusUpdateHandlers.remove(refreshVCS);
		FileManager.inst.onFileChangeHandlers.push(onFileChange);
		FileManager.inst.onVCSStatusUpdateHandlers.push(refreshVCS);

		layout = state.savedLayout ?? Horizontal;
	}

	function renameHandler(item: FileEntry, newName: String) {
		if (item == root)
			return;

		if (newName.indexOf(".") == -1 && item.name.indexOf(".") >= 0) {
			newName += "." + item.name.split(".").pop();
		}

		var newPath = item.getRelPath().split("/");
		newPath.pop();
		newPath.push(newName);
		renameFile(item.getRelPath(), newPath.join("/"));
	}

	/**
		Path is relative to res folder
	**/
	function moveFiles(targetFolder: String, files: Array<String>) {
		var roots = getRoots(files);
		var outerFiles: Array<{from: String, to: String}> = [];
		for (root in roots) {
			var movePath = targetFolder + "/" + root.split("/").pop();
			outerFiles.push({from: ide.makeRelative(root), to: movePath});
		}

		var exec = execMoveFiles.bind(outerFiles);

		undo.change(Custom(exec));
		exec(false);
	}

	static function execMoveFiles(operations: Array<{from: String, to: String}>, isUndo: Bool) : Void {
		if (!isUndo) {
			FileManager.doRename(operations);
		} else {
			var rev = [];
			for (op in operations) {
				rev.push({from: op.to, to: op.from});
			}
			FileManager.doRename(rev);
		}
	}

	function renameFile(oldPath: String, newPath: String) {
		var exec = execMoveFiles.bind([{from: oldPath, to: newPath}]);
		undo.change(Custom(exec));
		exec(false);
	}

	override function destroy() {
		super.destroy();
		FileManager.inst.onFileChangeHandlers.remove(onFileChange);
		FileManager.inst.onVCSStatusUpdateHandlers.remove(refreshVCS);
		fancyGallery?.remove();
	}

	function createNew( directoryFullPath : String, ext : Extension.ExtensionDesc, isGallery: Bool) {

		var file = ide.ask(ext.options.createNew + " name:");
		if( file == null ) return;
		if( file.indexOf(".") < 0 && ext.extensions != null )
			file += "." + ext.extensions[0].split(".").shift();

		var newFilePath = directoryFullPath + "/" + file;

		if( sys.FileSystem.exists(newFilePath) ) {
			ide.error("File '" + file+"' already exists");
			createNew(directoryFullPath, ext, isGallery);
			return;
		}

		// directory
		if( ext.component == null ) {
			sys.FileSystem.createDirectory(newFilePath);
			return;
		}

		var view : hide.view.FileView = Type.createEmptyInstance(Type.resolveClass(ext.component));
		view.ide = ide;
		view.state = { path : ide.getRelPath(newFilePath)};
		sys.io.File.saveBytes(newFilePath, view.getDefaultContent());

		ide.openFile(newFilePath);

		if (isGallery) {
			delaySelectGallery = newFilePath;
		} else {
			delaySelectFileTree = newFilePath;
		}
	}

	function getItemAndSelection(baseItem: FileEntry, isGallery: Bool) : Array<FileEntry> {
		var items = [];
		if (baseItem != null) {
			items.push(baseItem);
		}
		if (!isGallery) {
			for (item in fancyTree.getSelectedItems()) {
				hide.tools.Extensions.ArrayExtensions.pushUnique(items, item);
			}
		} else {
			for (item in fancyGallery.getSelectedItems()) {
				hide.tools.Extensions.ArrayExtensions.pushUnique(items, item);
			}
		}
		return items;
	}

	// Deduplicate paths if they are contained in a directory
	// also present in paths, to simplify bulk operations
	function getRoots(fullPaths: Array<String>) {
		var dirs : Array<String> = [];

		for (file in fullPaths) {
			if(sys.FileSystem.isDirectory(ide.getPath(file))) {
				dirs.push(file);
			}
		}

		// Find the minimum ammount of files that need to be moved
		var roots: Array<String> = [];
		for (file in fullPaths) {
			var isContainedInAnotherDir = false;
			for (dir2 in dirs) {
				if (file == dir2)
					continue;
				if (StringTools.contains(file, dir2)) {
					isContainedInAnotherDir = true;
					continue;
				}
			}
			if (!isContainedInAnotherDir) {
				roots.push(file);
			}
		}

		return roots;
	}

	public function reveal(path: String) {
		var item = FileManager.inst.getFileEntry(path);
		if (item == null)
			return;

		if (layout == SingleTree) {
			fancyTree.selectItem(item);
		} else {
			openDir(item.parent, true);
			delayedSelectItem = item;
			queueGalleryRefresh();
		}
	}

	function contextMenu(isGallery: Bool, item: FileEntry, event: js.html.MouseEvent) {
		event.stopPropagation();
		event.preventDefault();

		var options : Array<hrt.ui.HuiMenu.MenuItem> = [];

		var collapseAll : hrt.ui.HuiMenu.MenuItem = {
			label: "Collapse All",
			click: () -> {
				for (child in root.children) {
					fancyTree.collapseItem(child);
				}
			}
		};

		var implicitFolder = false;

		// root item context menu of the file tree
		if (item == null && !isGallery)
			item = root;

		// prevent modifying the root folder to avoid user mistakes
		var canModify = !getItemAndSelection(item, isGallery).contains(root);

		// if the user selected the "current" folder in the gallery
		// prevent move/delete ... operations on it to avoid confusion and wrong operations
		if (item == null) {
			implicitFolder = true;
			item = currentFolder;
		}

		var newMenu : Array<hrt.ui.HuiMenu.MenuItem> = [];
		newMenu.push({
				label: "Directory",
				icon: "folder",
				click: createNew.bind(item.getPath(), { options : { createNew : "Directory" }, extensions : null, component : null }, isGallery),
			});

		var extIterator = Extension.EXTENSIONS.iterator();
		if (extIterator.hasNext())
			newMenu.push({isSeparator: true});
		for (e in extIterator) {
			if (e.options.createNew != null) {
				newMenu.push({
				label: e.options.createNew,
				click : function() : Void {
					createNew(item.getPath(), e, isGallery);
				},
				icon : e.options.icon,
				});
			}
		}

		if (item.kind == Dir) {
			options.push({
				label: "New ...",
				menu: newMenu,
			});
			options.push({
				isSeparator: true
			});
		}

		if (!isGallery) {

			options.push({
				label: "Collapse",
				click: () -> {
					var collapseTarget = item;
					if (item.kind != Dir)
						collapseTarget = item.parent;
					fancyTree.collapseItem(collapseTarget);
				}
			});

			options.push(collapseAll);
		}

		if (!implicitFolder) {
			if (options[options.length-1] != null && !options[options.length-1].isSeparator) {
				options.push({
					isSeparator: true,
					menu: newMenu,
				});
			}

			options.push({
				label: "Copy Path",
				click: () -> ide.setClipboard(item.getRelPath())
			});

			options.push({
				label: "Copy Absolute Path",
				click: () -> ide.setClipboard(item.getPath())
			});

			if (item.kind != Dir) {
				options.push({
					label: "Copy Link",
					click: () -> ide.setClipboard(ide.getFileLink(item.getRelPath()))
				});
			}

			options.push({
				label : "Open in Explorer",
				click : () -> hide.tools.IdeData.showFileInExplorer(item.getPath())
			});

			if (isGallery) {
				options.push({
					label : "Open in Resources", click : function() {
						ide.showFileInResources(item.getRelPath());
					}
				});
			}

			options.push({ label : "Find References", click : onFindPathRef.bind(item.getRelPath())});

			options.push({
				isSeparator: true,
				menu: newMenu,
			});

			options.push({
				label: "Clone", enabled: canModify, click: () -> {
					hide.tools.FileManager.inst.cloneFile(item);
				}
			});

			options.push({
				label: "Rename", enabled: canModify, click: () -> {
					if (!isGallery) {
						fancyTree.rename(item);
					} else {
						fancyGallery.rename(item, (newName:String) -> renameHandler(item, newName));
					}
				}, keys: config.get("key.rename"),
			});

			options.push({
				label: "Move", enabled: canModify, click: () -> {
					ide.chooseDirectory(function(dir) {
						var selection = getItemAndSelection(item, isGallery);
						var roots = FileManager.inst.getRoots(selection);
						moveFiles(dir, [for (file in roots) file.getRelPath()]);
					});
				}
			});


			options.push({
				label: "Delete", enabled: canModify, click: () -> {
					var selection = getItemAndSelection(item, isGallery);
					var roots = FileManager.inst.getRoots(selection);
					if(ide.confirm("Confirm deleting files : " + [for (r in roots) r.getRelPath()].join("\n") + '\n(Cannot be undone)'))
						FileManager.inst.deleteFiles(getItemAndSelection(item, isGallery));
				}
			});

			options.push({ label: "Replace Refs With", enabled: canModify, click : function() {
				ide.chooseFile(["*"], (newPath: String) -> {
					var files = [for (file in getItemAndSelection(item, isGallery)) file.getRelPath()];
					if(ide.confirm('Replace all refs of $files with $newPath ? This action can not be undone')) {
						var selection = [for (file in files) {from: file, to: newPath}];
						FileManager.replacePathInFiles(selection);
						ide.message("All references replaced");
					}
				});
			}});

			if (StringTools.endsWith(item.path, ".shgraph")) {
				options.push({ label: "Convert Shadergraph to HXSL", click: () -> {
					var name = item.name.split(".").shift();
					ide.chooseFileOptions((paths: Array<String>) -> {
						if (paths.length > 0) {
							hrt.shgraph.ShaderGraph.convertToHXSL(item.path, paths[0]);
						}
					}, {
						saveAs: '$name.hx',
						isAbsolute: true,
						allowNull: false,
					});
				}});
			}
		}

		if (!this.favorites.contains(item.getPath())) {
			options.push({ label: "Mark as Favorite", click : function() {
				var toAdd = [];
				var sel = fancyTree.getSelectedItems();
				if (sel.length > 0)
					toAdd = sel;
				else
					toAdd = [item];

				for (a in toAdd)
					this.favorites.push(a.getPath());
				projectState.set(FAVORITES_KEY, this.favorites);
				this.favoritesTree.rebuildTree();
				this.favoritesTree.element.parent().show();
			}});
		}
		else {
			options.push({ label: "Remove from Favorite", click : function() {
				var toRemove = [];
				var sel = fancyTree.getSelectedItems();
				if (sel.length > 0)
					toRemove = sel;
				else
					toRemove = [item];

				for (r in toRemove)
					this.favorites.remove(r.getPath());
				projectState.set(FAVORITES_KEY, this.favorites);
				this.favoritesTree.rebuildTree();
				if (this.favorites.length == 0)
					this.favoritesTree.element.parent().hide();
			}});
		}

		options.push({ label: "Refresh Thumbnail(s)", click : function() {
			var files = FileManager.inst.getRoots(getItemAndSelection(item, isGallery));
			for (file in files) {
				FileManager.inst.invalidateMiniature(file);
			}
			queueGalleryRefresh();
		}});

		if (ide.isSVNAvailable()) {
			options.push({ label : "", isSeparator: true });
			options.push({ label: "SVN Revert", click : function() {
				var fileList = FileManager.inst.createSVNFileList(getItemAndSelection(item, isGallery));
				js.node.ChildProcess.exec('cmd.exe /c start "" TortoiseProc.exe /command:revert /pathfile:"$fileList" /deletepathfile', { cwd: ide.getPath(ide.resourceDir) }, (error, stdout, stderr) -> {
					if (error != null)
						ide.quickError('Error while trying to revert files : ${error}');
				});
			}});
			options.push({ label: "SVN Log", click : function() {
				var path = item.getPath();
				js.node.ChildProcess.exec('cmd.exe /c start "" TortoiseProc.exe /command:log /path:"$path"', { cwd: ide.getPath(ide.resourceDir) }, (error, stdout, stderr) -> {
					if (error != null)
						ide.quickError('Error while trying to log file ${path} : ${error}');
				});
			}});
			options.push({ label: "SVN Blame", click : function() {
				var path = item.getPath();
				js.node.ChildProcess.exec('cmd.exe /c start "" TortoiseProc.exe /command:blame /path:"$path"', { cwd: ide.getPath(ide.resourceDir) }, (error, stdout, stderr) -> {
					if (error != null)
						ide.quickError('Error while trying to blame file ${path} : ${error}');
				});
			}});
		}

		hide.comp.ContextMenu.createFromPoint(event.clientX, event.clientY, options);
	}

	function onFindPathRef(path: String) {
		var refs = ide.search(path, ["hx", "prefab", "fx", "cdb", "json", "props", "ddt"], ["bin"]);
		ide.open("hide.view.RefViewer", null, null, function(view) {
			var refViewer : hide.view.RefViewer = cast view;
			refViewer.showRefs(refs, path, function() {
				ide.openFile(path);
			});
		});
	}

	function refreshBreadcrumbs() {
		breadcrumbs.replaceChildren();
		var path = [];
		var current = currentFolder;
		while (current != null) {
			path.push(current);
			current = current.parent;
		}

		for (i => _ in path) {
			var current = path[path.length-i-1];
			hide.html.Html.build(breadcrumbs,
				<li>
					<hide-button id="crumb" class="quiet medium-square quiet transparent" label={current.name} onclick={() -> openDir(current, true)}/>
				</li>
			);
			if (i == path.length - 1)
				crumb.setAttribute("aria-current", "page");
		}
	}

	function refreshHistoryArrows() {
		buttonBack.toggleAttribute("disabled", historyPos <= 0);
		buttonForward.toggleAttribute("disabled", historyPos >= history.length - 1);
	}

	function previousDir() {
		historyPos  = hxd.Math.imax(historyPos - 1, 0);
		openDir(history[historyPos], true, false);
	}

	function forwardDir() {
		historyPos = hxd.Math.imin(historyPos + 1, history.length - 1);
		openDir(history[historyPos], true, false);
	}

	function openDir(item: FileEntry, syncTree: Bool, recordHistory: Bool = true) {
		if (item.kind == Dir) {
			if (recordHistory) {
				history.splice(historyPos+1, history.length);
				history.push(item);
				historyPos = history.length - 1;
			}
			refreshHistoryArrows();
			currentFolder = item;
			queueGalleryRefresh();
		}

		if (syncTree) {
			fancyTree.selectItem(item, true);
		}

		refreshBreadcrumbs();
	}

	static var _ = hide.ui.View.register(FileBrowser, { width : 350, position : Bottom });
}
