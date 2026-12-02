package hide.ui;

typedef CommandPaletteSection = {
	title : String,
	entries : Array<CommandPaletteEntry>,
}

typedef CommandPaletteEntry = {
	label : String,
	?detail : String,
	?keys : String,
	?icon : String,
	?ranges : hide.Search.SearchRanges,
	// Either query or action is mandatory for an entry in the command palette
	?query : String,
	?action : Void -> Void,
}

class CommandPalette {
	static var current : CommandPalette;

	public static inline var COMMAND_PREFIX = ">";
	public static inline var SHEET_PREFIX = "#";
	public static inline var PROJECT_PREFIX = "~";
	public static inline var ID_PREFIX = "@";
	static var SKIPPED_FOLDERS = [ "node_modules", "save", "shaders", "bin" ];
	static inline var MAX_FILES = 100;
	static inline var MAX_SHEETS = 10;
	static inline var MAX_IDS = 200;

	var ide : hide.Ide;

	var selected = 0;
	var menu : electron.Menu;
	var projects : Array<{dir : String, name : String}> = [];
	var files : Array<String>;
	var batchFiles : Array<String>;
	var cdbIds : Array<{sheet : cdb.Sheet, line : Int, label : String, searchText : String, detail : String, isSeparator : Bool}>;

	var element : js.html.Element;
	var input : js.html.InputElement;
	var results : js.html.Element;
	var entries : Array<CommandPaletteEntry> = [];
	var rows : Array<js.html.Element> = [];

	public function new( anchor : js.html.Element, menu : electron.Menu, query : String = "") {
		current?.close();
		current = this;
		ide = hide.Ide.inst;
		this.menu = menu;

		for (dir in [ide.projectDir].concat(ide.recentProjects)) {
			dir = dir.split("\\").join("/");
			if (!Lambda.exists(projects, p -> p.dir == dir) && sys.FileSystem.isDirectory(dir))
				projects.push({dir: dir, name: ide.getProjectName(dir)});
		}

		var doc = js.Browser.document;
		hide.html.Html.build(doc.body,
			<div id="root" class="command-palette" popover="auto">
				<input id="search" type="text" spellcheck="false" placeholder={'Search sheets and files, type $COMMAND_PREFIX for commands, $SHEET_PREFIX for sheets, $ID_PREFIX for ids, $PROJECT_PREFIX for projects'}/>
				<div id="list" class="results"></div>
			</div>
		);
		element = root;
		input = search;
		results = list;

		var rect = anchor.getBoundingClientRect();
		var width = Math.min(Math.max(rect.width, 600), js.Browser.window.innerWidth - 16);
		var left = Math.max(8, rect.left + (rect.width - width) * 0.5);
		element.style.width = width + "px";
		element.style.left = left + "px";
		element.style.top = "0px";

		element.addEventListener("toggle", onToggle);
		input.addEventListener("input", (_) -> refresh());
		input.addEventListener("keydown", onKeyDown);

		element.showPopover();

		var inputRect = input.getBoundingClientRect();
		var inputOffset = inputRect.top - element.getBoundingClientRect().top;
		element.style.top = Math.max(0, rect.top + (rect.height - inputRect.height) * 0.5 - inputOffset) + "px";

		setQuery(query);
	}

	public function close() {
		if (current == this)
			current = null;
		if (element.matches(":popover-open"))
			element.hidePopover();
		element.remove();
	}

	function refresh() {
		var value = input.value;
		var sections;
		if (StringTools.startsWith(value, COMMAND_PREFIX))
			sections = getCommandSections(StringTools.trim(value.substr(COMMAND_PREFIX.length)));
		else if (StringTools.startsWith(value, SHEET_PREFIX))
			sections = [{title: "Database sheets", entries: getSheetEntries(createSearch(value.substr(SHEET_PREFIX.length)), null)}];
		else if (StringTools.startsWith(value, ID_PREFIX))
			sections = [{title: "Database ids", entries: getIdEntries(value.substr(ID_PREFIX.length))}];
		else if (StringTools.startsWith(value, PROJECT_PREFIX))
			sections = [{title: "Projects", entries: getProjectEntries(createSearch(value.substr(PROJECT_PREFIX.length)))}];
		else
			sections = getSearchSections(createSearch(value));

		results.innerHTML = "";
		entries = [];
		rows = [];
		for (section in sections) {
			if (section.entries.length == 0)
				continue;
			hide.html.Html.build(results, <div class="section">${section.title}</div>);
			for (entry in section.entries)
				addRow(entry);
		}
		if (entries.length == 0)
			hide.html.Html.build(results, <div class="empty">No matching results</div>);
		select(0);
	}

	function setQuery( query : String ) {
		input.value = query;
		input.focus();
		refresh();
	}

	function addRow( entry : CommandPaletteEntry ) {
		var index = entries.length;
		hide.html.Html.build(results,
			<div id="row" class="entry">
				<div class={"ico ico-" + (entry.icon ?? "chevron-right")}></div>
				<span id="label" class="label">${entry.label}</span>
				<span class="detail">${entry.detail ?? ""}</span>
				<span class="keys">${entry.keys ?? ""}</span>
			</div>
		);
		if (entry.ranges != null)
			hide.Search.cssHighlight(label, entry.ranges);
		row.onmousemove = () -> {
			if (selected != index)
				select(index);
		};
		row.onclick = () -> run(entry);
		entries.push(entry);
		rows.push(row);
	}

	function select( index : Int ) {
		if (rows.length == 0)
			return;
		rows[selected]?.classList.remove("selected");
		selected = index < 0 ? 0 : (index >= rows.length ? rows.length - 1 : index);
		rows[selected].classList.add("selected");
		rows[selected].scrollIntoView({block: js.html.ScrollLogicalPosition.NEAREST});
	}

	function run( entry : CommandPaletteEntry ) {
		if (entry == null)
			return;
		if (entry.query != null) {
			setQuery(entry.query);
			return;
		}
		close();
		entry.action();
	}

	function getSearchSections( search : hide.Search.SearchQuery ) : Array<CommandPaletteSection> {
		if (search != null) {
			return [
				{title: "Database sheets", entries: getSheetEntries(search, MAX_SHEETS)},
				{title: "Files", entries: getFileEntries(search)},
			];
		}
		var actions : Array<CommandPaletteEntry> = [];
		actions.push({
			label: "Show and run commands",
			keys: COMMAND_PREFIX,
			icon: "terminal",
			query: COMMAND_PREFIX,
		});
		actions.push({
			label: "Go to database sheet",
			keys: SHEET_PREFIX,
			icon: "database",
			query: SHEET_PREFIX,
		});
		actions.push({
			label: "Go to database id",
			keys: ID_PREFIX,
			icon: "key",
			query: ID_PREFIX,
		});
		actions.push({
			label: "Switch project",
			keys: PROJECT_PREFIX,
			icon: "folder-open",
			query: PROJECT_PREFIX,
		});
		actions.push({
			label: "Show project in explorer",
			icon: "external-link",
			action: () -> hide.tools.IdeData.showFileInExplorer(ide.projectDir),
		});
		return [{title: "Actions", entries: actions}];
	}

	function getProjectEntries( search : hide.Search.SearchQuery ) : Array<CommandPaletteEntry> {
		var projectEntries : Array<CommandPaletteEntry> = [];
		for (project in projects) {
			var dir = project.dir;
			var name = project.name;
			var isCurrent = dir == ide.projectDir;
			if (search != null && hide.Search.computeSearchRanges(name + " " + dir, search) == null)
				continue;
			projectEntries.push({
				label: name,
				detail: isCurrent ? dir + " (current)" : dir,
				icon: isCurrent ? "folder-open" : "folder",
				ranges: hide.Search.computeSearchRanges(name, search),
				action: () -> {
					if (!isCurrent)
						ide.switchProject(dir);
				},
			});
		}
		sortByMatch(projectEntries, search);

		projectEntries.push({
			label: "Open project folder...",
			icon: "folder-open",
			action: () -> ide.chooseProject(),
		});
		return projectEntries;
	}

	function getIdEntries( query : String ) : Array<CommandPaletteEntry> {
		if (!ide.isProjectValid())
			return [];
		if (cdbIds == null)
			gatherCdbIds();

		var sheetName : String = null;
		var colon = query.indexOf(":");
		if (colon >= 0) {
			sheetName = query.substr(0, colon).toLowerCase();
			query = query.substr(colon + 1);
		}
		var search = createSearch(query);

		var result : Array<CommandPaletteEntry> = [];
		for (id in cdbIds) {
			if (sheetName != null && id.sheet.name.toLowerCase() != sheetName)
				continue;
			if (search != null && hide.Search.computeSearchRanges(id.searchText, search) == null)
				continue;
			var sheet = id.sheet;
			var line = id.line;
			result.push({
				label: id.label,
				detail: id.detail,
				icon: id.isSeparator ? "bookmark" : "key",
				ranges: hide.Search.computeSearchRanges(id.label, search),
				action: () -> hide.comp.cdb.Editor.openReference2(sheet, [hrt.tools.CdbUtils.PathPart.Line(line)]),
			});
		}
		sortByMatch(result, search);
		return result.slice(0, MAX_IDS);
	}

	function gatherCdbIds() {
		cdbIds = [];
		for (sheet in ide.database.sheets) {
			if (sheet.props.hide || sheet.idCol == null || sheet.lines == null)
				continue;
			var separatorTitles : Array<String> = [];
			var separatorIndex = 0;
			for (i in 0...sheet.lines.length) {
				while (separatorIndex < sheet.separators.length && sheet.separators[separatorIndex].index == i) {
					var separator = sheet.separators[separatorIndex];
					var level = separator.level ?? 0;
					if (separatorTitles.length > level)
						separatorTitles.splice(level, separatorTitles.length);
					if (separator.title != null) {
						var path = [sheet.name].concat(separatorTitles).join(" > ");
						cdbIds.push({sheet: sheet, line: i, label: separator.title, searchText: separator.title, detail: path, isSeparator: true});
					}
					separatorTitles[level] = separator.title;
					separatorIndex++;
				}
				var id : String = Reflect.field(sheet.lines[i], sheet.idCol.name);
				if (id == null || id == "")
					continue;
				var disp = sheet.index.get(id)?.disp ?? id;
				var path = [sheet.name].concat(separatorTitles).join(" > ");
				cdbIds.push({sheet: sheet, line: i, label: disp, searchText: disp == id ? id : disp + " " + id, detail: disp == id ? path : id + " - " + path, isSeparator: false});
			}
		}
	}

	function getSheetEntries( search : hide.Search.SearchQuery, maxCount : Null<Int> ) : Array<CommandPaletteEntry> {
		if (!ide.isProjectValid())
			return [];
		var result : Array<CommandPaletteEntry> = [];
		for (sheet in ide.database.sheets) {
			if (sheet.props.hide)
				continue;
			var ranges = hide.Search.computeSearchRanges(sheet.name, search);
			if (search != null && ranges == null)
				continue;
			result.push({
				label: sheet.name,
				icon: "database",
				ranges: ranges,
				action: () -> hide.comp.cdb.Editor.openReference2(sheet, []),
			});
		}
		result.sort((a, b) -> Reflect.compare(a.label.toLowerCase(), b.label.toLowerCase()));
		sortByMatch(result, search);
		return maxCount == null ? result : result.slice(0, maxCount);
	}

	function getFileEntries( search : hide.Search.SearchQuery ) : Array<CommandPaletteEntry> {
		if (!ide.isProjectValid())
			return [];
		if (files == null) {
			files = [];
			for (entry in @:privateAccess hide.tools.FileManager.inst.fileIndex) {
				if (entry.kind == File && !entry.ignored)
					files.push(entry.getRelPath());
			}
		}

		var matches : Array<{path : String, name : String, rank : hide.Search.MatchRank}> = [];
		for (path in files) {
			if (hide.Search.computeSearchRanges(path, search) == null)
				continue;
			var name = haxe.io.Path.withoutDirectory(path);
			matches.push({path: path, name: name, rank: hide.Search.getMatchRank(haxe.io.Path.withoutExtension(name), search)});
		}
		matches.sort((a, b) -> {
			if (a.rank != b.rank)
				return (a.rank : Int) - b.rank;
			if (a.path.length != b.path.length)
				return a.path.length - b.path.length;
			return Reflect.compare(a.path, b.path);
		});

		var result : Array<CommandPaletteEntry> = [];
		for (m in matches.slice(0, MAX_FILES)) {
			var path = m.path;
			result.push({
				label: m.name,
				detail: haxe.io.Path.directory(path),
				icon: "file-o",
				ranges: hide.Search.computeSearchRanges(m.name, search),
				action: () -> ide.openFile(ide.getPath(path)),
			});
		}
		return result;
	}

	function getCommandSections( query : String ) : Array<CommandPaletteSection> {
		function addCommands( item : electron.MenuItem, path : String, commands : Array<CommandPaletteEntry> ) {
			if (item.type == Separator || !item.enabled || item.label == null || item.label == "")
				return;
			if (item.submenu != null) {
				var subPath = path == "" ? item.label : path + " > " + item.label;
				for (sub in item.submenu.items)
					addCommands(sub, subPath, commands);
				return;
			}
			var label = path == "" ? item.label : path + ": " + item.label;
			commands.push({
				label: label,
				keys: @:privateAccess item.accelerator,
				icon: item.type == Checkbox ? (item.checked ? "check-square-o" : "square-o") : "chevron-right",
				action: () -> item.click(),
			});
		}

		var commands : Array<CommandPaletteEntry> = [];
		for (item in menu.items)
			addCommands(item, "", commands);
		commands.push({
			label: "Project: Switch project...",
			icon: "folder-open",
			query: PROJECT_PREFIX,
		});
		commands.push({
			label: "Project: Show project in explorer",
			icon: "external-link",
			action: () -> hide.tools.IdeData.showFileInExplorer(ide.projectDir),
		});
		commands.push({
			label: "Project: Copy project path",
			icon: "copy",
			action: () -> electron.Clipboard.set(ide.projectDir),
		});

		if (ide.isWindows && ide.isProjectValid()) {
			if (batchFiles == null) {
				batchFiles = [];
				findBatchFiles();
				batchFiles.sort(Reflect.compare);
			}
			for (file in batchFiles) {
				commands.push({
					label: "Run: " + file,
					icon: "terminal",
					action: () -> runBatch(file),
				});
			}
		}

		var search = hide.Search.createSearchQuery(query.toLowerCase());
		if (search == null)
			return [{title: "Commands", entries: commands}];

		var matches : Array<CommandPaletteEntry> = [];
		for (command in commands) {
			var ranges = hide.Search.computeSearchRanges(command.label, search);
			if (ranges == null)
				continue;
			command.ranges = ranges;
			matches.push(command);
		}
		sortByMatch(matches, search);
		return [{title: "Commands", entries: matches}];
	}

	function findBatchFiles( dir : String = "" ) {
		var absDir = dir == "" ? ide.projectDir : ide.projectDir + "/" + dir;
		var entries = try node.Fs.readdirSync(absDir, {withFileTypes: true}) catch (_) {
			return;
		}
		for (entry in entries) {
			var path = dir == "" ? entry.name : dir + "/" + entry.name;
			if (entry.isDirectory()) {
				var isSkipped = StringTools.startsWith(entry.name, ".") || SKIPPED_FOLDERS.contains(entry.name) || absDir + "/" + entry.name == ide.resourceDir;
				if (!isSkipped)
					findBatchFiles(path);
			} else if (entry.isFile() && haxe.io.Path.extension(entry.name).toLowerCase() == "bat") {
				batchFiles.push(path);
			}
		}
	}

	function runBatch( file : String ) {
		var name = haxe.io.Path.withoutDirectory(file);
		var dir = ide.projectDir + "/" + haxe.io.Path.directory(file);
		js.node.ChildProcess.exec('start "$name" "$name"', {cwd: dir}, (error, _, _) -> {
			if (error != null)
				ide.error(error.message);
		});
	}

	function sortByMatch( entries : Array<CommandPaletteEntry>, search : hide.Search.SearchQuery ) {
		if (search == null)
			return;
		var ranks = new Map<String, hide.Search.MatchRank>();
		for (entry in entries)
			ranks.set(entry.label, hide.Search.getMatchRank(entry.label, search));
		entries.sort((a, b) -> {
			var rank = (ranks.get(a.label) : Int) - ranks.get(b.label);
			if (rank != 0)
				return rank;
			return a.label.length - b.label.length;
		});
	}

	function createSearch( query : String ) : hide.Search.SearchQuery {
		return hide.Search.createSearchQuery(StringTools.trim(query).toLowerCase());
	}

	function onToggle( e : Dynamic ) {
		if (e.newState == "closed")
			close();
	}

	function onKeyDown( e : js.html.KeyboardEvent ) {
		switch (e.key) {
			case "ArrowDown":
				select(selected + 1);
			case "ArrowUp":
				select(selected - 1);
			case "PageDown":
				select(selected + 10);
			case "PageUp":
				select(selected - 10);
			case "Enter":
				run(entries[selected]);
			case "Escape":
				close();
			default:
				return;
		}
		e.preventDefault();
		e.stopPropagation();
	}

}
