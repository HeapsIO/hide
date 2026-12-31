package hide.comp;

enum Side {
	None;
	Left;
	Right;
	Top;
	Bottom;
}

class DetachablePanel extends hide.comp.Component {
	// don't touch the width ? on resize check the new height to not go beyond min bottom

	var currentSide = Side.None;
	public var defaultState = {
		left : "",
		right : "",
		top : "unset",
		width : "unset",
	};
	public var minWidth = 300;
	public var minBottom = 20;
	var minHeight = 100;

	public function new(?parent : Element, ?el : Element) {
		super(parent, el);
		element.addClass("detachable-panel");
		var layoutControls = new Element('<div class="layout-controls">
			<div class="splitter horizontal handle-right"><div class="drag-handle"></div></div>
			<div class="splitter horizontal handle-left"><div class="drag-handle"></div></div>
			<div class="splitter vertical handle-top"><div class="drag-handle"></div></div>
		</div>');
			// <div class="splitter vertical handle-bottom"><div class="drag-handle"></div></div>

		var document = js.Browser.document;
		var el = element.get(0);

		var startState = { x : 0, y : 0, left : 0, right : 0, top : 0, bottom : 0, width : 0, height : 0 };
		function onMove(e : js.html.MouseEvent) {
			switch (currentSide) {
			case Left:
				e.stopPropagation();
				var newLeft = e.clientX;
				if( newLeft < 0 )
					return;
				var diff = newLeft - startState.left;
				var newWidth = startState.width - diff;
				if( newWidth < minWidth ) {
					newLeft = startState.left + startState.width - minWidth;
					newWidth = minWidth;
				}
				el.style.left = newLeft + "px";
				el.style.width = newWidth + "px";
			case Right:
				e.stopPropagation();
				var newWidth = startState.width + e.clientX - startState.x;
				if( startState.left + newWidth > js.Browser.window.innerWidth )
					newWidth = Std.int(js.Browser.window.innerWidth) - e.clientX;
				if( newWidth < minWidth )
					newWidth = minWidth;
				el.style.width = newWidth + "px";
			case Top:
				e.stopPropagation();
				var diffx = startState.x - e.clientX;
				var newLeft = startState.left - diffx;
				if( newLeft < 0 )
					newLeft = 0;
				if( newLeft + startState.width > js.Browser.window.innerWidth )
					newLeft = Std.int(js.Browser.window.innerWidth) - startState.width;
				el.style.left = newLeft + "px";

				var newHeight = startState.height + startState.y - e.clientY;
				if( newHeight < minHeight )
					newHeight = minHeight;
				el.style.setProperty("--height", newHeight + "px");
			case Bottom:
			case None:
			}
		}
		// the document listeners only live during a drag : the panel is recreated with each inspector
		function onEnd(e : js.html.MouseEvent) {
			document.removeEventListener("mousemove", onMove);
			document.removeEventListener("mouseup", onEnd);
			document.removeEventListener("mouseleave", onEnd);
			if( e.type == "mouseup" && currentSide != None )
				saveLayout();
			currentSide = None;
		}
		function initDrag(e : js.jquery.Event) {
			startState = {
				x : e.clientX,
				y : e.clientY,
				left : Std.parseInt(element.css("left")),
				right : Std.parseInt(element.css("right")),
				top : Std.parseInt(element.css("top")),
				bottom : Std.parseInt(element.css("bottom")),
				width : Std.parseInt(element.css("width")),
				height : Std.parseInt(element.css("height")),
			}
			el.style.width = startState.width + "px";
			el.style.right = "unset";
			document.addEventListener("mousemove", onMove);
			document.addEventListener("mouseup", onEnd);
			document.addEventListener("mouseleave", onEnd);
		}

		layoutControls.find(".handle-right .drag-handle").first().mousedown((e : js.jquery.Event) -> {
			currentSide = Right;
			initDrag(e);
		});
		layoutControls.find(".handle-left .drag-handle").first().mousedown((e : js.jquery.Event) -> {
			currentSide = Left;
			initDrag(e);
		});
		layoutControls.find(".handle-top .drag-handle").first()
			.mousedown((e : js.jquery.Event) -> {
				currentSide = Top;
				initDrag(e);
			})
			.dblclick((e) -> {
				e.preventDefault();
				resetLayout();
			});

		layoutControls.appendTo(element);
	}

	function saveLayout() {
		var el = element.get(0);
		var style = js.Browser.window.getComputedStyle(el);
		displayState.set("detachedOffsets", { left : style.left, right : style.right, height : el.style.getPropertyValue("--height") });
	}

	public function resetLayout() {
		element.css(defaultState);
		element.get(0).style.removeProperty("--height");
		displayState.set("detachedOffsets", {});
	}

	public function setDetached(val) {
		element.toggleClass("detached", val);
		if( val ) {
			var existingState : { ?left : String, ?right : String, ?height : String } = displayState.get("detachedOffsets");
			if( existingState != null ) {
				element.css({ left : existingState.left, right : existingState.right });
				if( existingState.height != null )
					element.get(0).style.setProperty("--height", existingState.height);
			}
		}
	}
}
