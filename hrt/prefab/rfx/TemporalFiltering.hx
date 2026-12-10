package hrt.prefab.rfx;

class TemporalFilteringShader extends h3d.shader.ScreenShader {

	static var SRC = {

		@:import h3d.shader.ColorSpaces;

		@const var VARIANCE_CLIPPING : Bool;
		@const var CATMULL_ROM : Bool;
		@const var VELOCITY : Bool;

		@param var velocityBuffer : Sampler2D;
		@param var prevFrame : Sampler2D;
		@param var curFrame : Sampler2D;
		@param var amount : Float;

		@param var prevCamMat : Mat4;
		@param var cameraInverseViewProj : Mat4;

		@const var PACKED_DEPTH : Bool;
		@param var depthChannel : Channel;
		@param var depthTexture : Sampler2D;

		@const var KEEP_ALPHA : Bool;
		@const var KEEP_SKY_ALPHA : Bool;

		var isSky : Bool;

		function clipAABB( aabb_min : Vec3, aabb_max : Vec3, p : Vec4, q : Vec4) : Vec4	{
			// note: only clips towards aabb center (but fast!)
			var p_clip = 0.5 * (aabb_max + aabb_min);
			var e_clip = 0.5 * (aabb_max - aabb_min) + 0.00000001;

			var v_clip = q - vec4(p_clip, p.w);
			var v_unit = v_clip.xyz / e_clip;
			var a_unit = abs(v_unit);
			var ma_unit = max(max(a_unit.x, a_unit.y), a_unit.z);

			if (ma_unit > 1.0)
			{
				return vec4(p_clip, p.w) + v_clip / ma_unit;
			}
			else
			{
				return q;// point inside aabb
			}
		}

		// Reduce blurriness from billinear filter
		// https://gist.github.com/TheRealMJP/c83b8c0f46b63f3a88a5986f4fa982b1
		// https://vec3.ca/bicubic-filtering-in-fewer-taps/
		function sampleCatmullRom( tex : Sampler2D, uv : Vec2 ) : Vec4 {
			var texSize = tex.textureSize();

			var samplePos = uv * texSize;
			var texPos1 = floor(samplePos - 0.5) + 0.5;

			var f = samplePos - texPos1;

			var w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
			var w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
			var w2 = f * (0.5 + f * (2.0 - 1.5 * f));
			var w3 = f * f * (-0.5 + 0.5 * f);

			// Work out weighting factors and sampling offsets that will let us use bilinear filtering to
			// simultaneously evaluate the middle 2 samples from the 4x4 grid.
			var w12 = w1 + w2;
			var offset12 = w2 / (w1 + w2);

			// Compute the final UV coordinates we'll use for sampling the texture
			var texPos0 = texPos1 - 1;
			var texPos3 = texPos1 + 2;
			var texPos12 = texPos1 + offset12;

			texPos0 /= texSize;
			texPos3 /= texSize;
			texPos12 /= texSize;

			var result = vec4(0.0);
			result += tex.getLod(vec2(texPos0.x, texPos0.y), 0.0) * w0.x * w0.y;
			result += tex.getLod(vec2(texPos12.x, texPos0.y), 0.0) * w12.x * w0.y;
			result += tex.getLod(vec2(texPos3.x, texPos0.y), 0.0) * w3.x * w0.y;

			result += tex.getLod(vec2(texPos0.x, texPos12.y), 0.0) * w0.x * w12.y;
			result += tex.getLod(vec2(texPos12.x, texPos12.y), 0.0) * w12.x * w12.y;
			result += tex.getLod(vec2(texPos3.x, texPos12.y), 0.0) * w3.x * w12.y;

			result += tex.getLod(vec2(texPos0.x, texPos3.y), 0.0) * w0.x * w3.y;
			result += tex.getLod(vec2(texPos12.x, texPos3.y), 0.0) * w12.x * w3.y;
			result += tex.getLod(vec2(texPos3.x, texPos3.y), 0.0) * w3.x * w3.y;

			return vec4(result.rgb, result.a);
		}

		function getPixelPosition( uv : Vec2 ) : Vec3 {
			var d = PACKED_DEPTH ? unpack(depthTexture.get(uv)) : depthChannel.get(uv).r;
			var tmp = vec4(uvToScreen(uv), d, 1) * cameraInverseViewProj;
			tmp.xyz /= tmp.w;
			isSky = d == 1.0;
			return tmp.xyz;
		}

		function fragment() {
			var curSample = curFrame.get(calculatedUV);
			var curColor = rgb2ycocg(curSample.rgb);

			var prevUV : Vec2;

			if ( VELOCITY ) {
				var velocity = velocityBuffer.get(calculatedUV).xy;
				prevUV = calculatedUV + velocity;
				isSky = (PACKED_DEPTH ? unpack(depthTexture.get(calculatedUV)) : depthChannel.get(calculatedUV).r) == 1.0;
			}
			else {
				var curPos = getPixelPosition(calculatedUV);
				var prevPos = vec4(curPos, 1.0) * prevCamMat;
				prevPos.xyz /= prevPos.w;
				prevUV = screenToUv(prevPos.xy);
			}

			var prevSample = max((CATMULL_ROM) ? sampleCatmullRom(prevFrame, prevUV) : prevFrame.getLod(prevUV, 0), 0.0);
			var prevColor = rgb2ycocg(prevSample.rgb);

			if ( VARIANCE_CLIPPING ) {
				var invResolution = 1 / curFrame.textureSize();

				var lt = rgb2ycocg(curFrame.getLod(calculatedUV + (vec2(-1.0,  1.0 ) * invResolution ), 0).rgb);
				var ct = rgb2ycocg(curFrame.getLod(calculatedUV + (vec2( 0.0,  1.0 ) * invResolution ), 0).rgb);
				var rt = rgb2ycocg(curFrame.getLod(calculatedUV + (vec2( 1.0,  1.0 ) * invResolution ), 0).rgb);
				var lc = rgb2ycocg(curFrame.getLod(calculatedUV + (vec2(-1.0,  0.0 ) * invResolution ), 0).rgb);
				var rc = rgb2ycocg(curFrame.getLod(calculatedUV + (vec2( 1.0,  0.0 ) * invResolution ), 0).rgb);
				var lb = rgb2ycocg(curFrame.getLod(calculatedUV + (vec2(-1.0, -1.0 ) * invResolution ), 0).rgb);
				var cb = rgb2ycocg(curFrame.getLod(calculatedUV + (vec2( 0.0, -1.0 ) * invResolution ), 0).rgb);
				var rb = rgb2ycocg(curFrame.getLod(calculatedUV + (vec2( 1.0, -1.0 ) * invResolution ), 0).rgb);

				var neighborMin = min(lt, min(ct, min(rt, min(lc, min(curColor, min(rc, min(lb, min(cb, rb))))))));
				var neighborMax = max(lt, max(ct, max(rt, max(lc, max(curColor, max(rc, max(lb, max(cb, rb))))))));
				var neighborAvg = (lt + ct + rt + lc + curColor + rc + lb + cb + rb) / 9.0;

				var neighborMin2 = min(min(min(min(lc, curColor), ct), rc), cb);
				var neighborMax2 = max(max(max(max(lc, curColor), ct), rc), cb);
				var neighborAvg2 = (lc + curColor + ct + rc + cb ) / 5.0;

				neighborMin = (neighborMin + neighborMin2 ) * 0.5;
				neighborMax = (neighborMax + neighborMax2 ) * 0.5;
				neighborAvg = (neighborAvg + neighborAvg2 ) * 0.5;

				prevColor = clipAABB(neighborMin, neighborMax, vec4(neighborAvg, 1), vec4(prevColor, 1)).xyz;
			}

			var blendFactor = amount;

			if ( ( prevUV.x > 1.0 || prevUV.x < 0.0 || prevUV.y > 1.0 || prevUV.y < 0.0 ) || isSky )
				blendFactor = 0.0;

			pixelColor.rgb = ycocg2rgb(mix(curColor, prevColor, blendFactor));

			if ( KEEP_ALPHA )
				pixelColor.a = curSample.a;
			else if ( KEEP_SKY_ALPHA )
				pixelColor.a = isSky ? curSample.a : 1.0;
			else
				pixelColor.a = 1.0;
		}
	}
}

@:access(h3d.scene.Renderer)
class TemporalFiltering extends hrt.prefab.rfx.RendererFX {

	@:s public var amount : Float = 0.85;
	@:s public var varianceClipping : Bool = true;
	@:s public var catmullRom : Bool = true;
	@:s public var velocity : Bool = true;
	@:s public var jitterPattern : FrustumJitter.Pattern = Halton_2_3_x8;
	@:s public var renderMode : String = "AfterTonemapping";
	@:s public var keepAlpha : Bool = false;
	@:s public var keepSkyAlpha : Bool = false;

	public var frustumJitter = new FrustumJitter();
	public var pass = new h3d.pass.ScreenFx(new TemporalFilteringShader());
	var curMatNoJitter = new h3d.Matrix();
	var prevMatJittered = new h3d.Matrix();
	var prevProjJittered = new h3d.Matrix();
	var historyIndex = 0;

	override function start( r:h3d.scene.Renderer) {
		r.ctx.computeVelocity = velocity;
		frustumJitter.curPattern = jitterPattern;
		frustumJitter.update();
		setJitterOffsets(r.ctx);
	}

	function setJitterOffsets( ctx : h3d.scene.RenderContext ) {
		@:privateAccess ctx.cameraJitterOffsets.set(
			-frustumJitter.curSample.x / ctx.renderResolutionWidth, frustumJitter.curSample.y / ctx.renderResolutionHeight,
			-frustumJitter.prevSample.x / ctx.renderResolutionWidth, frustumJitter.prevSample.y / ctx.renderResolutionHeight);
	}

	override function begin( r:h3d.scene.Renderer, step:h3d.impl.RendererFX.Step ) {
		if( step == MainDraw ) {
			var ctx = r.ctx;
			var s = pass.shader;

			setJitterOffsets(ctx);
			var jitter = @:privateAccess ctx.cameraJitterOffsets;

			curMatNoJitter.load(ctx.camera.m);
			ctx.camera.jitterOffsetX = jitter.x;
			ctx.camera.jitterOffsetY = jitter.y;
			ctx.camera.update();
			// Update inverse proj
			ctx.camera.getInverseProj();
			s.cameraInverseViewProj.initInverse(curMatNoJitter);
			@:privateAccess r.ctx.cameraPreviousViewProj.load(prevMatJittered);
			@:privateAccess r.ctx.cameraPrevProj.load(prevProjJittered);
		}
	}

	override function end( r:h3d.scene.Renderer, step:h3d.impl.RendererFX.Step ) {
		var ctx = r.ctx;

		if( ( step == AfterTonemapping && renderMode == "AfterTonemapping") || (step == BeforeTonemapping && renderMode == "BeforeTonemapping" ) ) {
			r.mark("TemporalFiltering");
			ctx.engine.driver.beginEvent("TemporalFiltering");
			var output : h3d.mat.Texture = ctx.engine.getCurrentTarget();
			var depthMap : Dynamic = ctx.getGlobal("depthMap");
			var history0 = r.allocTarget("prevFrame", false, 1.0, output.format);
			var history1 = r.allocTarget("nextFrame", false, 1.0, output.format);
			var prevFrame = historyIndex == 0 ? history0 : history1;
			var nextFrame = historyIndex == 0 ? history1 : history0;
			historyIndex = 1 - historyIndex;
			if ( prevFrame.flags.has(WasCleared) ) {
				resolve(r, output, prevFrame, depthMap, nextFrame);
				r.setTarget(output, NotBound);
				h3d.pass.Copy.run(nextFrame, output);
			} else
				h3d.pass.Copy.run(output, nextFrame);
			nextFrame.flags.set(WasCleared);
			pass.shader.prevCamMat.load(curMatNoJitter);

			ctx.camera.jitterOffsetX = 0;
			ctx.camera.jitterOffsetY = 0;

			// Remove Jitter for effects post TAA
			prevMatJittered.load(r.ctx.camera.m);
			prevProjJittered.load(r.ctx.camera.mproj);
			r.ctx.camera.update();
			// Update inverse proj
			r.ctx.camera.getInverseProj();
			ctx.engine.driver.endEvent();
		}
	}

	function resolve( r : h3d.scene.Renderer, output : h3d.mat.Texture, prevFrame : h3d.mat.Texture, depthMap : Dynamic, ?target : h3d.mat.Texture ) {
		var ctx = r.ctx;
		var curFrame = output;
		if( target == null ) {
			curFrame = r.allocTarget("curFrame", false, 1.0, output.format);
			h3d.pass.Copy.run(output, curFrame);
		}

		var s = pass.shader;
		s.curFrame = curFrame;
		s.curFrame.filter = Linear;
		s.prevFrame = prevFrame;
		s.prevFrame.filter = Linear;
		s.amount = amount;

		s.PACKED_DEPTH = depthMap.packed != null && depthMap.packed == true;
		if( s.PACKED_DEPTH ) {
			s.depthTexture = depthMap.texture;
		}
		else {
			s.depthChannel = depthMap.texture;
			s.depthChannelChannel = depthMap.channel == null ? hxsl.Channel.R : depthMap.channel;
		}

		s.VARIANCE_CLIPPING = varianceClipping;
		s.CATMULL_ROM = catmullRom;
		var pbrRenderer = Std.downcast(r, h3d.scene.pbr.Renderer);
		var useVelocity = velocity && pbrRenderer != null;
		if ( useVelocity ) {
			s.velocityBuffer = ctx.getGlobal("velocity");
			s.velocityBuffer.filter = Nearest;
		}
		s.VELOCITY = useVelocity;

		s.KEEP_ALPHA = keepAlpha;
		s.KEEP_SKY_ALPHA = keepSkyAlpha;

		r.setTarget(target == null ? output : target, NotBound);
		pass.render();
	}

	override function edit2( ctx : hrt.prefab.EditContext2 ) {
		ctx.build(
			<root>
				<category("Rendering")>
					<range(0.0, 1.0) field={amount}/>
					<checkbox field={varianceClipping}/>
					<checkbox field={catmullRom}/>
					<checkbox field={velocity}/>
					<select([
						{value: "BeforeTonemapping", label: "Before Tonemapping"},
						{value: "AfterTonemapping",  label: "After Tonemapping"},
					]) label="Render Mode" field={renderMode}/>
					<checkbox field={keepAlpha}/>
					<checkbox field={keepSkyAlpha}/>
				</category>
				<category("Jitter")>
					<select([
						{value: "Still",            label: "Still"},
						{value: "Uniform2",         label: "Uniform2"},
						{value: "Uniform4",         label: "Uniform4"},
						{value: "Uniform4_Helix",   label: "Uniform4 Helix"},
						{value: "SkewButterfly",    label: "SkewButterfly"},
						{value: "Rotated4_Helix",   label: "Rotated4 Helix"},
						{value: "Rotated4_Helix2",  label: "Rotated4 Helix2"},
						{value: "Poisson10",        label: "Poisson10"},
						{value: "Pentagram",        label: "Pentagram"},
						{value: "Halton_2_3_x8",    label: "Halton_2_3_x8"},
						{value: "Halton_2_3_x16",   label: "Halton_2_3_x16"},
						{value: "Halton_2_3_x32",   label: "Halton_2_3_x32"},
						{value: "Halton_2_3_x256",  label: "Halton_2_3_x256"},
						{value: "MotionPerp2",      label: "MotionPerp2"},
						{value: "MotionVPerp2",     label: "MotionVPerp2"},
					]) label="Pattern" field={jitterPattern}/>
				</category>
			</root>
		);
	}

	#if editor
	override function edit( ctx : hide.prefab.EditContext ) {
		ctx.properties.add(new hide.Element('
			<dl>
				<dt>Amount</dt><dd><input type="range" min="0" max="1" field="amount"/></dd>
				<dt>Variance Clipping</dt><dd><input type="checkbox" field="varianceClipping"/></dd>
				<dt>CatmullRom</dt><dd><input type="checkbox" field="catmullRom"/></dd>
				<dt>Velocity</dt><dd><input type="checkbox" field="velocity"/></dd>
				<div class="group" name="Jitter">
					<dt>Pattern</dt>
						<dd>
							<select field="jitterPattern">
								<option value="Still">Still</option>
								<option value="Uniform2">Uniform2</option>
								<option value="Uniform4">Uniform4</option>
								<option value="Uniform4_Helix">Uniform4 Helix</option>
								<option value="Uniform4_DoubleHelix">Uniform4 DoubleHelix</option>
								<option value="SkewButterfly">SkewButterfly</option>
								<option value="Rotated4">Rotated4</option>
								<option value="Rotated4_Helix">Rotated4 Helix</option>
								<option value="Rotated4_Helix2">Rotated4 Helix2</option>
								<option value="Poisson10">Poisson10</option>
								<option value="Pentagram">Pentagram</option>
								<option value="Halton_2_3_x8">Halton_2_3_x8</option>
								<option value="Halton_2_3_x16">Halton_2_3_x16</option>
								<option value="Halton_2_3_x32">Halton_2_3_x32</option>
								<option value="Halton_2_3_x256">Halton_2_3_x256</option>
								<option value="MotionPerp2">MotionPerp2</option>
								<option value="MotionVPerp2">MotionVPerp2</option>
							</select>
						</dd>
				</div>
				<div class="group" name="Rendering">
					<dt>Render Mode</dt>
						<dd><select field="renderMode">
							<option value="BeforeTonemapping">Before Tonemapping</option>
							<option value="AfterTonemapping">After Tonemapping</option>
						</select></dd>
					<dt>Keep alpha</dt><dd><input type="checkbox" field="keepAlpha"/></dd>
					<dt>Keep sky alpha</dt><dd><input type="checkbox" field="keepSkyAlpha"/></dd>
				</div>
			</dl>
		'),this, function(pname) {
			ctx.onChange(this,pname);
		});
	}
	#end

	static var _ = Prefab.register("rfx.temporalFiltering", TemporalFiltering);

}