package hide.comp;

class Component {

	var ide : hide.Ide;
	public var componentName(get, never) : String;
	public var element(default,null) : Element;
	public var displayState(default, null) : hide.tools.EditorState = new hide.tools.EditorState();

	function new(parent:Element,el:Element) {
		ide = hide.Ide.inst;
		if( el == null )
			el = new Element('<div>');
		this.element = el;
		if( parent != null )
			parent.append(element);
	}

	public function remove() {
		element.remove();
	}

	final function get_componentName() return Type.getClassName(Type.getClass(this));

}