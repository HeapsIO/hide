package hrt.shader;

class Dithering extends hxsl.Shader {
	static var SRC = {
		@param @range(0,1) var alpha : Float = 1.0;

		var pixelColor : Vec4;

		function bayer2x2( p : Vec2 ) : Float {
			return 2.0 * abs(p.x - p.y) + p.y;
		}

		function fragment() {
			var pixel = mod(floor(fragCoord.xy), 4.0);
			var bayer4x4 = 4.0 * bayer2x2(mod(pixel, 2.0)) + bayer2x2(floor(pixel * 0.5));
			var threshold = (bayer4x4 + 0.5) / 16.0;
			if( pixelColor.a * alpha < threshold )
				discard;
		}
	};
}
