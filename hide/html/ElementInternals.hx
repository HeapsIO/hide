package hide.html;

#if js
/**
	Default semantics of a custom element, returned by `attachInternals()`. ARIA values are strings, as their attributes.
**/
@:native("ElementInternals")
extern class ElementInternals {
	var role : Null<String>;
	var ariaExpanded : Null<String>;

	/** Labels of a `formAssociated` element **/
	var labels(default, never) : js.html.NodeList;

	/** Custom states, matched by `:state(name)` **/
	var states(default, never) : js.lib.Set<String>;
}
#end
