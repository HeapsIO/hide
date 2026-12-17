package dx;

import dx.Dx12;

class SceneTarget {

	static var bound : SceneTarget;
	static var boundDepthResource : GpuResource;

	public var output(default, null) : h3d.mat.Texture;
	var depth : h3d.mat.Texture;

	public function new( width : Int, height : Int ) {
		output = new h3d.mat.Texture(width, height, [Target]);
		output.depthBuffer = h3d.mat.Texture.getDefaultDepth();
		depth = new h3d.mat.Texture(width, height, output.depthBuffer.format);
		depth.alloc();
	}

	public function resize( width : Int, height : Int ) {
		unbind();
		output.resize(width, height);
		depth.resize(width, height);
		depth.alloc();
	}

	public function bind() @:privateAccess {
		if( bound == this && !isBindingLost(this) )
			return;
		release();
		output.depthBuffer = h3d.mat.Texture.getDefaultDepth();
		depth.alloc();
		swapDepth();
		bound = this;
		boundDepthResource = output.depthBuffer.t.res;
	}

	public function dispose() {
		unbind();
		output.dispose();
		depth.dispose();
	}

	function unbind() {
		if( bound == this )
			release();
	}

	static function isBindingLost( target : SceneTarget ) @:privateAccess {
		var d = h3d.mat.Texture.getDefaultDepth();
		// the driver can reuse the address of the depth resource it released on resize
		return d.t.res != boundDepthResource || d.width != target.output.width || d.height != target.output.height;
	}

	static function release() {
		var target = bound;
		if( target == null )
			return;
		bound = null;
		if( isBindingLost(target) )
			target.depth.resize(target.output.width, target.output.height);
		else
			target.swapDepth();
	}

	function swapDepth() @:privateAccess {
		var d = output.depthBuffer;
		var t = d.t;
		var w = d.width;
		var h = d.height;
		d.t = depth.t;
		d.width = depth.width;
		d.height = depth.height;
		depth.t = t;
		depth.width = w;
		depth.height = h;
	}
}
