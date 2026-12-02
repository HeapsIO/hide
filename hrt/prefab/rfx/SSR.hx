package hrt.prefab.rfx;

class SSRShader extends h3d.shader.ScreenShader {
	static var SRC = {

		@param var depthBuffer : Sampler2D;
		@global var camera : {
			var position : Vec3;
			var zNear : Float;
			var zFar : Float;
		}

		@const var USE_MASK : Bool;
		@const var USE_ROUGHNESS : Bool;
		@const var CHECK_ANGLE : Bool;

		@param var ssrNormalMask : Sampler2D;

		@param var texSize : Vec2;
		@param var hdrMap : Sampler2D;
		@param var roughnessMap : Sampler2D;
		@param var normalMap : Sampler2D;

		@param var cameraView : Mat4;
		@param var cameraInverseView : Mat4;
		@param var cameraProj : Mat4;
		@param var cameraInverseProj : Mat4;
		@param var cameraPos: Vec3;

		@param var intensity : Float;
		@param var colorMul : Float;
		@param var thickness : Float;
		@param var maxRoughness : Float;
		@param var minCosAngle : Float;
		@param var rayMarchingResolution : Float;
		@param var maxSteps : Float;
		@param var minIntensity : Float;

		@param var frustum : Buffer<Vec4, 6>;

		@param var vignettingRadius : Float;
		@param var vignettingSoftness : Float;

		@param var depthBufferPrecision : Float;

		var screenDepth : Float;

		function reflectedRay(ray : Vec3, normal : Vec3) : Vec3 {
			return ray - 2.0 * dot(ray, normal) * normal;
		}

		function getViewPos(uv:Vec2):Vec4 {
			screenDepth = depthBuffer.getLod(uv, 0).r;
			var ruv = vec4(uvToScreen(uv), screenDepth, 1);
			var vpos = ruv * cameraInverseProj;
			return vpos / vpos.w;
		}

		function intersectViewRayWithFrustum( start : Vec3, dir : Vec3 ) : Vec3 {
			var wStart = vec4(start, 1.0) * cameraInverseView;
			wStart /= wStart.w;
			var wDir = normalize(dir * cameraInverseView.mat3());

			var minT = 1000000.0;
			for ( i in 0...6 ) {
				var plane = frustum[i];
				var num = plane.w - ( plane.x * wStart.x + plane.y * wStart.y + plane.z * wStart.z );
				var denom = plane.x * wDir.x + plane.y * wDir.y + plane.z * wDir.z;
				var t = num / denom;
				if ( denom != 0.0 && t > 0.0 )
					minT = min( minT, t );
			}

			var wEnd = wStart.xyz + wDir * minT;
			var vEnd = vec4(wEnd, 1.0) * cameraView;
			return vEnd.xyz / vEnd.w;
		}

		// scale thickness by an approximation of minimum difference between to depth step.
		// https://www.sjbaker.org/steve/omniv/love_your_z_buffer.html
		function scaledThickness(z : Float) : Float {
			var t = thickness * camera.zNear * depthBufferPrecision;
			return t * z * z / (depthBufferPrecision * camera.zNear - z);
		}

		function fragment() {

			var intensityFactor = 0.0;
			var normal = vec3(0.0);
			if ( USE_ROUGHNESS ) {
				intensityFactor = 1 - smoothstep(0.0, maxRoughness, roughnessMap.get(calculatedUV).g);
				normal = normalMap.get(calculatedUV).rgb;
			}
			if ( USE_MASK ) {
				var normalMask = ssrNormalMask.get(calculatedUV);
				normal = mix(normal, normalMask.rgb, normalMask.a);
				intensityFactor = mix(intensityFactor, 1.0, normalMask.a);
			}
			if (intensityFactor * intensity <= minIntensity)
				discard;
			if (normal.dot(normal) <= 0)
				discard;

			var positionFrom = getViewPos(calculatedUV);
			var camDir = normalize(positionFrom.xyz);
			var viewNormal = normalize( normal * cameraView.mat3() );
			var reflectedRay = reflectedRay(camDir, viewNormal);
			reflectedRay = normalize(reflectedRay);

			var positionTo = intersectViewRayWithFrustum(positionFrom.xyz, reflectedRay);

			var startFrag = calculatedUV * texSize;
			var roundStartFrag = roundEven(startFrag);

			var endFrag = vec4(positionTo, 1.0) * cameraProj;
			endFrag.xyz /= endFrag.w;
			endFrag.xy = screenToUv(endFrag.xy);
			endFrag.xy *= texSize;
			var roundEndFrag = roundEven(endFrag);

			if ( roundStartFrag.x == roundEndFrag.x && roundStartFrag.y == roundEndFrag.y )
				discard;

			var ray = endFrag.xy - startFrag.xy;
			var rayLength = length(ray);
			var stepCount = min(ceil(rayLength * rayMarchingResolution), maxSteps);
			var increment = ray / stepCount;
			var frag = startFrag.xy + increment;
			var uv = frag / texSize;

			var angleCorrection = 1.0 / abs(dot(camDir, viewNormal));

			var iStepCount = int( ceil( min(stepCount,length(texSize)) / 4 ) );
			var hit = 0;
			var hitDepthRatio = 0.0;
			for ( curStep in 0...iStepCount ) {
				var results : Array<Bool, 4> = [false, false, false, false];
				var depthRatio : Array<Float, 4> = [0.0, 0.0, 0.0, 0.0];

				@unroll
				for ( i in 0...4 ) {
					var curPos = getViewPos(uv);
					var viewDistance = (positionFrom.z * positionTo.z) / mix(positionTo.z, positionFrom.z, float( curStep * 4 + i + 1 ) / stepCount );
					var depth = viewDistance - curPos.z;
					var t = scaledThickness(curPos.z) * angleCorrection;
					results[i] = depth >= 0.0 && depth < t && screenDepth < 1;
					depthRatio[i] = 1.0 - saturate(depth / t);
					frag += increment;
					uv = frag / texSize;
				}

				if (results[0] || results[1] || results[2] || results[3]) {
					hit = 1;
					for ( j in 0...4 ) {
						if (results[j]) {
							uv = (frag - (increment * (4 - j))) / texSize;
							hitDepthRatio = depthRatio[j];
							break;
						}
					}
					break;
				}
			}

			if ( hit != 1 )
				discard;

			if ( CHECK_ANGLE ) {
				var reflectionNormal = normalMap.get(uv).rgb;
				if (dot(reflectionNormal, normal) > minCosAngle || reflectionNormal.dot(reflectionNormal) <= 0)
					discard;
			}

			var screenPos = uvToScreen(uv);
			var dist = length(screenPos);
			var vignetting = smoothstep(vignettingRadius, vignettingRadius-vignettingSoftness, dist);

			var fragmentColor = hdrMap.get(uv).rgb;
			pixelColor = saturate(vec4(fragmentColor * colorMul, intensity * intensityFactor * vignetting * hitDepthRatio));
		}
	}
}

class SSR extends RendererFX {

	public static var REFERENCE_WIDTH = 2560;
	public static var REFERENCE_HEIGHT = 1440;
	public static var LOW_RES_DEPTH = false;
	public static var MIN_INTENSITY = 0.;
	public static var MAX_STEPS = 0;

	public var ssrPass : h3d.pass.ScreenFx<SSRShader>;

	var blurPass = new h3d.pass.Blur();
	var ssr : h3d.mat.Texture;
	var normalMaskOutput : h3d.pass.Output;

	@:s public var debugSSRMask : Bool = false;
	@:s public var intensity : Float = 1.;
	@:s public var colorMul : Float = 1.;
	@:s public var thicknessValue : Float = 0.0001;
	@:s public var blurRadius : Float = 1.0;
	@:s public var textureSize : Float = 0.5;
	@:s public var useMask : Bool = false;
	@:s public var useRoughness : Bool = true;
	@:s public var maxRoughness : Float = 0.75;
	@:s public var minAngle : Float = 5.0;
	@:s public var rayMarchingResolution : Float = 0.5;
	@:s public var support4K : Bool = false;
	@:s public var vignettingRadius : Float = 1.0;
	@:s public var vignettingSmoothness : Float = 0.35;

	function new(parent, shared) {
		super(parent, shared);
	}

	override function makeRendererFXInstance() {
		super.makeRendererFXInstance();
		ssrPass = new h3d.pass.ScreenFx(new SSRShader());
		normalMaskOutput = new h3d.pass.Output("ssrNormalMask",[
			Vec4([Value("output.normal",3),Swiz(Value("output.color"),[W])])
		]);
	}

	function execute( r : h3d.scene.Renderer, step : h3d.impl.RendererFX.Step ) {
		if ( !checkEnabled() || debugSSRMask || (!useRoughness && !useMask) )
			return;

		r.mark("SSR");
		r.ctx.engine.driver.beginEvent("SSR");

		var ssrShader = ssrPass.shader;

		var hdrMap = r.ctx.getGlobal("hdrMap");
		ssrShader.hdrMap = hdrMap;
		var pbrRenderer = cast(r, h3d.scene.pbr.Renderer);
		@:privateAccess ssrShader.roughnessMap = pbrRenderer.textures.pbr;

		var normalMap = r.ctx.getGlobal("normalMap").texture;
		ssrShader.normalMap = normalMap;
		var t = r.ctx.engine.getCurrentTarget();
		ssrShader.texSize = new h3d.Vector((t == null ? r.ctx.renderResolutionWidth : t.width), (t == null ? r.ctx.renderResolutionHeight : t.height));
		ssrShader.colorMul = colorMul;
		ssrShader.intensity = intensity;
		ssrShader.thickness = thicknessValue;
		ssrShader.maxRoughness = maxRoughness;
		ssrShader.USE_ROUGHNESS = useRoughness;
		if ( minAngle == 0 )
			ssrShader.CHECK_ANGLE = false;
		ssrShader.minCosAngle = Math.cos(hxd.Math.degToRad(minAngle));
		var resRescale = 1.0;
		if ( !support4K )
			resRescale = hxd.Math.max(1.0, hxd.Math.max(ssrShader.texSize.x / REFERENCE_WIDTH, ssrShader.texSize.y / REFERENCE_HEIGHT));
		ssrShader.rayMarchingResolution = hxd.Math.clamp(rayMarchingResolution / resRescale);
		ssrShader.maxSteps = MAX_STEPS > 0 ? MAX_STEPS : 1e9;
		ssrShader.minIntensity = MIN_INTENSITY;

		ssrShader.cameraView = r.ctx.camera.mcam;
		ssrShader.cameraInverseView = r.ctx.camera.getInverseView();
		ssrShader.cameraProj = r.ctx.camera.mproj;
		ssrShader.cameraInverseProj = r.ctx.camera.getInverseProj();
		ssrShader.cameraPos = r.ctx.camera.pos;

		ssrShader.vignettingRadius = vignettingRadius;
		ssrShader.vignettingSoftness = vignettingSmoothness;

		var depth = @:privateAccess pbrRenderer.textures.albedo.depthBuffer;
		var depthBufferBits = switch(depth.format) {
		case Depth16: 16;
		case Depth24, Depth24Stencil8: 24;
		case Depth32: 32;
		default: throw "not a depthBuffer";
		}
		ssrShader.depthBufferPrecision = 1 << depthBufferBits;
		if( LOW_RES_DEPTH ) {
			var lowDepth = r.allocTarget("ssrDepth", false, textureSize / resRescale, R32F);
			lowDepth.filter = Nearest;
			var prevFilter = depth.filter;
			depth.filter = Nearest;
			h3d.pass.Copy.run(depth, lowDepth);
			depth.filter = prevFilter;
			ssrShader.depthBuffer = lowDepth;
		} else
			ssrShader.depthBuffer = depth;

		ssrShader.frustum = r.ctx.getCameraFrustumBuffer();

		ssrShader.USE_MASK = useMask;

		ssr = r.allocTarget("ssr", false, textureSize / resRescale, hdrMap.format);
		ssr.clear(0, 0);
		var prevFilter = depth.filter;
		if( !LOW_RES_DEPTH ) depth.filter = Linear;
		r.ctx.engine.pushTarget(ssr);
		ssrPass.render();
		r.ctx.engine.popTarget();
		depth.filter = prevFilter;

		blurPass.radius = blurRadius;
		blurPass.apply(r.ctx, ssr);

		h3d.pass.Copy.run(ssr, r.ctx.engine.getCurrentTarget(), Alpha);
		r.ctx.engine.driver.endEvent();
	}

	function drawMask(r : h3d.scene.Renderer, step : h3d.impl.RendererFX.Step ) {
		if ( !useMask )
			return;
		var ssrNormalMask = r.allocTarget("ssrNormalMask", true, 1.0, RGBA16F);
		ssrNormalMask.clear(0,0);
		r.ctx.engine.pushTarget(ssrNormalMask);
		var pbrRenderer = Std.downcast(r, h3d.scene.pbr.Renderer);
		normalMaskOutput.setContext(r.ctx);
		if ( pbrRenderer != null )
			normalMaskOutput.draw(r.get("ssrNormalMask"));
		r.ctx.engine.popTarget();

		ssrPass.shader.ssrNormalMask = ssrNormalMask;

		if ( debugSSRMask ) {
			var hdr = r.ctx.engine.getCurrentTarget();
			hdr.clear(0);
			h3d.pass.Copy.run(ssrNormalMask, hdr, Alpha);
			return;
		}
	}

	override function begin( r : h3d.scene.Renderer, step : h3d.impl.RendererFX.Step ) {
		if( step == Forward ) {
			drawMask(r, step);
			execute(r, step);
		}
	}

	override function edit2( ctx : hrt.prefab.EditContext2 ) {
		ctx.build(
			<root>
				<category("SSR")>
					<checkbox label="Use mask" field={useMask}/>
					<checkbox label="Use roughness" field={useRoughness}/>
					<range(0.0, 1.0) label="Intensity" field={intensity}/>
					<range(0.0, 1.0) label="Color Mul" field={colorMul}/>
					<range(0.0, 1.0) label="Max Roughness" field={maxRoughness}/>
					<range(0.0, 90.0) label="Min Angle" field={minAngle}/>
					<range(0.0, 1.0) label="Thickness" field={thicknessValue}/>
					<range(0.0, 1.0) label="Ray marching resolution" field={rayMarchingResolution}/>
					<range(0.0, 5.0) label="Blur radius" field={blurRadius}/>
					<range(0.0, 1.0) label="Texture size" field={textureSize}/>
					<checkbox label="Support 4K" field={support4K}/>
					<range(0.0, 1.0) label="Vignetting radius" field={vignettingRadius}/>
					<range(0.0, 1.0) label="Vignetting smoothness" field={vignettingSmoothness}/>
				</category>
				<category("Debug")>
					<checkbox label="Debug SSR mask" field={debugSSRMask}/>
				</category>
			</root>
		);
	}

	#if editor
	override function edit( ctx : hide.prefab.EditContext ) {
		ctx.properties.add(new hide.Element('
		<div class="group" name="SSR">
			<dl>
				<dt>Use mask</dt><dd><input type="checkbox" field="useMask"/></dd>
				<dt>Use roughness</dt><dd><input type="checkbox" field="useRoughness"/></dd>
				<dt>Intensity</dt><dd><input type="range" min="0" max="1" field="intensity"/></dd>
				<dt>Color Mul</dt><dd><input type="range" min="0" max="1" field="colorMul"/></dd>
				<dt>Max Roughness</dt><dd><input type="range" min="0" max="1" field="maxRoughness"/></dd>
				<dt>Min Angle</dt><dd><input type="range" min="0" max="90" field="minAngle"/></dd>
				<dt>Thickness</dt><dd><input type="range" min="0" max="1" field="thicknessValue"/></dd>
				<dt>Ray marching resolution</dt><dd><input type="range" min="0" max="1" field="rayMarchingResolution"/></dd>
				<dt>Blur radius</dt><dd><input type="range" min="0" max="5" field="blurRadius"/></dd>
				<dt>Texture size</dt><dd><input type="range" min="0" max="1" field="textureSize"/></dd>
				<dt>Support 4K</dt><dd><input type="checkbox" field="support4K"/></dd>
				<dt>Vignetting radius</dt><dd><input type="range" min="0" max="1" field="vignettingRadius"/></dd>
				<dt>Vignetting smoothness</dt><dd><input type="range" min="0" max="1" field="vignettingSmoothness"/></dd>
			</dl>
		</div>
		<div class="group" name="Debug">
			<dl>
				<dt>Debug SSR mask</dt><dd><input type="checkbox" field="debugSSRMask"/></dd>
			</dl>
		</div>
		'),this);
	}
	#end

	static var _ = Prefab.register("rfx.ssr", SSR);

}
