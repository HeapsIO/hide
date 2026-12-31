package hrt.prefab.rfx;

import hrt.prefab.VolumetricSphere.VolumetricSphereObject;

@:access(h3d.scene.Renderer)
@:access(h3d.scene.pbr.Renderer)
class VolumetricSceneRendering extends RendererFX {

	public static var DEBUG = false;

	@:s public var k : Float = 0.5;
	@:s public var cellSize : Float = 0.5;
	@:s public var density : Float = 0.1;
	@:s public var color : Int = 0xFF0000;
	@:s public var minStep : Float = 0.1;

	var scene : h3d.scene.pbr.VolumetricScene;
	var upsample = new h3d.pass.ScreenFx(new h3d.shader.DepthAwareUpsampling());
	var builtCount = -1;
	var builtScenePos = new h3d.Vector();

	override function begin( r : h3d.scene.Renderer, step : h3d.impl.RendererFX.Step ) {
		if( step != (DEBUG ? Overlay : BeforeTonemapping) )
			return;
		var pbr = Std.downcast(r, h3d.scene.pbr.Renderer);
		if( pbr == null )
			return;
		if( scene == null )
			scene = new h3d.scene.pbr.VolumetricScene(createShader());
		updateScene(r);
		if( scene.groups.length == 0 )
			return;
		r.mark("VolumetricScene");
		var engine = r.ctx.engine;
		if( DEBUG ) {
			engine.pushTarget(r.ctx.getGlobal("ldrMap"), 0, 0, NotBound);
			scene.renderDebug(r.ctx, getDepth(pbr));
			engine.popTarget();
			return;
		}
		setupShader(r.ctx);
		var target = r.allocTarget("volumetricScene", false, 0.5, RGBA16F);
		target.clear(0, 0);
		engine.pushTarget(target);
		scene.minStep = minStep;
		scene.density = density;
		scene.color.setColor(color);
		scene.render(r.ctx, getHalfDepth(pbr));
		engine.popTarget();

		var up = upsample.shader;
		up.source = target;
		up.sourceDepth = getHalfDepth(pbr);
		up.destDepth = getDepth(pbr);
		up.inverseProj = r.ctx.camera.getInverseProj();
		upsample.pass.blend(One, OneMinusSrcAlpha);
		engine.pushTarget(pbr.textures.hdr, 0, 0, NotBound);
		upsample.render();
		engine.popTarget();
	}

	function createShader() : h3d.scene.pbr.VolumetricScene.VolumetricSceneShader {
		return new h3d.scene.pbr.VolumetricScene.VolumetricSceneShader();
	}

	function setupShader( ctx : h3d.scene.RenderContext ) {
	}

	function getDepth( r : h3d.scene.pbr.Renderer ) : h3d.mat.Texture {
		return r.textures.albedo.depthBuffer;
	}

	function getHalfDepth( r : h3d.scene.pbr.Renderer ) : h3d.mat.Texture {
		return getDepth(r);
	}

	function updateScene( r : h3d.scene.Renderer ) {
		var s3d = r.ctx.scene;
		if( builtCount == VolumetricSphereObject.objects.length && scene.k == k && scene.cellSize == cellSize
			&& builtScenePos.x == s3d.x && builtScenePos.y == s3d.y && builtScenePos.z == s3d.z )
			return;
		builtCount = VolumetricSphereObject.objects.length;
		builtScenePos.set(s3d.x, s3d.y, s3d.z);
		scene.k = k;
		scene.cellSize = cellSize;
		scene.spheres = [];
		for( o in VolumetricSphereObject.objects ) {
			if( o.getScene() != s3d )
				continue;
			var m = o.getAbsPos();
			var s = m.getScale();
			var radius = hxd.Math.max(s.x, hxd.Math.max(s.y, s.z));
			scene.spheres.push(new h3d.scene.pbr.VolumetricScene.VolumetricSceneSphere(m._41, m._42, m._43, radius));
		}
		scene.rebuild(r.ctx);
		trace(scene.getInfos());
	}

	override function dispose() {
		super.dispose();
		scene?.dispose();
		builtCount = -1;
	}

	override function edit2( ctx : hrt.prefab.EditContext2 ) {
		ctx.build(
			<category("Volumetric Scene")>
				<slider min="0.01" field={k}/>
				<slider min="0.05" field={cellSize}/>
				<slider min="0" field={density}/>
				<color field={color}/>
				<slider min="0.01" field={minStep}/>
			</category>
		);
	}

	static var _ = Prefab.register("rfx.volumetricSceneRendering", VolumetricSceneRendering);
}
