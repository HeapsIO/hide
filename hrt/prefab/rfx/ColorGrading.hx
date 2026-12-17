package hrt.prefab.rfx;

import hxd.Pixels;

class ColorGradingFunc extends hxsl.Shader {
	static var SRC = {
		function getColorGrading(base : Vec3, lut : Sampler2D, size : Float) : Vec3 {
			var innerWidth = size - 1.0;
			var sliceSize = 1.0 / size;
			var slicePixelSize = sliceSize * sliceSize;
			var sliceInnerSize = slicePixelSize * innerWidth;
			var blueSlice0 = min(floor(base.b * innerWidth), innerWidth);
			var blueSlice1 = min(blueSlice0 + 1.0, innerWidth);
			var xOffset = slicePixelSize * 0.5 + base.r * sliceInnerSize;
			var yOffset = sliceSize * 0.5 + base.g * (1.0 - sliceSize);
			var s0 = vec2(xOffset + (blueSlice0 * sliceSize), yOffset);
			var s1 = vec2(xOffset + (blueSlice1 * sliceSize), yOffset);
			var slice0Color = texture(lut, s0).rgb;
			var slice1Color = texture(lut, s1).rgb;
			var bOffset = mod(base.b * innerWidth, 1.0);
			return mix(slice0Color, slice1Color, bOffset);
		}
	}

	public static function getColorGrading(base : h3d.Vector, pixels : hxd.Pixels,  size : Int) {
		var innerWidth = size - 1;
		var blueSlice0 = hxd.Math.imin(hxd.Math.floor(base.b * size), innerWidth);
		var blueSlice1 = hxd.Math.imin(blueSlice0 + 1, innerWidth);
		var xOffset = hxd.Math.imin(Std.int(base.r * innerWidth), innerWidth);
		var yOffset = hxd.Math.imin(Std.int(base.g * innerWidth), innerWidth);
		var s0x = xOffset + blueSlice0 * size;
		var s1x = xOffset + blueSlice1 * size;
		var slice0Color = h3d.Vector.fromColor(pixels.getPixel(s0x, yOffset));
		var slice1Color = h3d.Vector.fromColor(pixels.getPixel(s1x, yOffset));
		var bOffset = base.b * innerWidth % 1.0;
		// TODO : need interpolation on r and g channels.
		slice0Color.lerp(slice0Color, slice1Color, bOffset);
		return slice0Color;
	}
}

class ColorGradingTonemap extends hxsl.Shader {
	static var SRC = {

		@param var size : Int;
		@param var intensity : Float;
		@param var lut : Sampler2D;
		var hdrColor : Vec4;
		var pixelColor : Vec4;

		@:import ColorGradingFunc;

		function fragment() {
			var colorGrading = getColorGrading(pixelColor.rgb, lut, size);
			pixelColor.rgb = mix(pixelColor.rgb, colorGrading, intensity);
		}
	}
}

class ColorGradingTonemapBlend extends ColorGradingTonemap {
	static var SRC = {

		@param var lut1 : Sampler2D;
		@param var lut2 : Sampler2D;
		@param var blendFactor : Float = 0;
		@:import ColorGradingFunc;

		function fragment() {
			var c1 = getColorGrading(pixelColor.rgb, lut1, size);
			var c2 = getColorGrading(pixelColor.rgb, lut2, size);
			pixelColor.rgb = mix(pixelColor.rgb, mix(c1, c2, blendFactor), intensity);
		}
	}
}

@:access(h3d.scene.Renderer)
class ColorGrading extends RendererFX {

	var tonemap = new ColorGradingTonemap();
	public var customLut : h3d.mat.Texture;
	public var customLutsBlend : { from : h3d.mat.Texture, to : h3d.mat.Texture } = null;

	@:s var size : Int = 16;
	@:s var texturePath : hrt.prefab.FilePath;
	@:s public var intensity : Float = 1;

	public function getLutTexture() {
		if( texturePath == null ) return null;
		return hxd.res.Loader.currentInstance.load(texturePath).toTexture();
	}

	override function end( r:h3d.scene.Renderer, step:h3d.impl.RendererFX.Step ) {
		if( !checkEnabled() ) return;
		if( step == BeforeTonemapping ) {
			r.mark("ColorGrading");
			tonemap.intensity = intensity;
			tonemap.size = size;

			if (Std.isOfType(tonemap, ColorGradingTonemapBlend)) {
				var blendTonemap : ColorGradingTonemapBlend = cast tonemap;
				blendTonemap.lut1 = customLutsBlend.from;
				blendTonemap.lut2 = customLutsBlend.to;
				if( blendTonemap.lut1 != null && blendTonemap.lut2 != null && intensity > 0 )
					r.addShader(blendTonemap);
			}
			else {
				tonemap.lut = customLut != null ? customLut : getLutTexture();
				if( tonemap.lut != null && intensity > 0 )
					r.addShader(tonemap);
			}
		}
	}

	override function modulate(t : Float) {
		var c : ColorGrading = cast super.modulate(t);
		c.intensity = this.intensity * t;
		return c;
	}

	override function transition( r1 : h3d.impl.RendererFX, r2 : h3d.impl.RendererFX ) : h3d.impl.RendererFX.RFXTransition {
		var c1 : ColorGrading = cast r1;
		var c2 : ColorGrading = cast r2;
		var c = new ColorGrading(null, null);
		c.customLutsBlend = { from : @:privateAccess c1.customLut == null ? c1.getLutTexture() : c1.customLut, to: @:privateAccess c2.customLut == null ? c2.getLutTexture() : c2.customLut };
		var blendTonemap = new ColorGradingTonemapBlend();
		blendTonemap.blendFactor = 0.;
		c.tonemap = blendTonemap;
		c.size = c1.size;
		c.texturePath = c2.texturePath;
		c.intensity = c1.intensity;
		return { effect : cast c, setFactor : (f : Float) -> {
			blendTonemap.blendFactor = f;
			c.size = hxd.Math.round(hxd.Math.lerp(c1.size, c2.size, f));
			c.intensity = hxd.Math.lerp(c1.intensity, c2.intensity, f);
		} };
	}

	override function edit2( ctx : hrt.prefab.EditContext2 ) {
		ctx.build(
			<root>
				<category("Color Grading")>
					<file label="LUT" field={texturePath} type="texture"/>
					<range(1, 256) int field={size}/>
					<range(0, 1) field={intensity}/>
				</category>
				<category("Debug")>
					<button("Create default") id="createDefault"/>
				</category>
			</root>
		);

		createDefault.onClick = () -> {
			function saveTexture( path : String ) {
				var step = hxd.Math.ceil(255/(size - 1));
				var p = hxd.Pixels.alloc(size * size, size, RGBA);
				for( r in 0 ... size ) {
					for( g in 0 ... size ) {
						for( b in 0 ... size ) {
							p.setPixel(r + b * size, g, 255 << 24 | ((r*step) << 16) | ((g*step) << 8 ) | (b*step));
						}
					}
				}
				sys.io.File.saveBytes(path, p.toPNG());
				p.dispose();
			}
			ctx.chooseFileSave("defaultLUT.png", saveTexture);
		};
	}

	#if editor

	override function edit( ctx : hide.prefab.EditContext ) {

		var e = new hide.Element('
			<div class="group" name="Color Grading">
				<dl>
					<dt>LUT</dt><dd><input type="texturepath" field="texturePath"/></dd>
					<dt>Size</dt><dd><input type="range" min="1" max="256" step="1" field="size"/></dd>
					<dt>Intensity</dt><dd><input type="range" min="0" max="1" field="intensity"/></dd>
				</dl>
			</div>
			<div class="group" name="Debug">
				<div align="center" >
					<input type="button" value="Create default" class="createDefault" />
				</div>
			</div>
		');

		var but = e.find(".createDefault");
		but.click(function(_) {
			function saveTexture( name : String ) {
				var step = hxd.Math.ceil(255/(size - 1));
				var p = hxd.Pixels.alloc(size * size, size, RGBA);
				for( r in 0 ... size ) {
					for( g in 0 ... size ) {
						for( b in 0 ... size ) {
							p.setPixel(r + b * size, g, 255 << 24 | ((r*step) << 16) | ((g*step) << 8 ) | (b*step));
						}
					}
				}
				var path = ctx.ide.getPath(name);
				sys.io.File.saveBytes(path, p.toPNG());
				p.dispose();
			}
			ctx.ide.chooseFileSave("defaultLUT.png", saveTexture);
		});

		ctx.properties.add(e, this, function(pname) {
			ctx.onChange(this, pname);
		});
	}
	#end

	static var _ = Prefab.register("rfx.colorGrading", ColorGrading);

}