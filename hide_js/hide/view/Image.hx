package hide.view;

private typedef CompressionParams = {
	var format : Null<String>;
	var filter : String;
	var mips : Bool;
	var alpha : Bool;
	var alphaThreshold : Int;
	var alphaCoverage : Bool;
	var alphaCoverageThreshold : Float;
	var size : Int;
}

enum ViewMode {
	Compressed;
	Uncompressed;
	Comparison;
}

private class ImageViewerShader extends hxsl.Shader {

	static var SRC = {

		@param var compressedTex : Sampler2D;
		@param var uncompressedTex : Sampler2D;
		@param var textureCube : SamplerCube;
		@param var textureArray : Sampler2DArray;
		@param var layer : Float;
		@param var mipLod : Float;
		@param var exposure : Float;
		@param var comparisonFactor : Float;
		@param var rangeMin = 0.;
		@param var rangeMax = 1.;
		@param var isRangeLinear = true;

		@const var channels : Int;
		@const var isCube : Bool;
		@const var isArray : Bool;

		var pixelColor : Vec4;
		var calculatedUV : Vec2;
		var transformedNormal : Vec3;

		@:import h3d.shader.ColorSpaces;

		function fragment() {
			if( isCube )
				pixelColor = textureCube.getLod(transformedNormal, mipLod);
			else if( isArray )
				pixelColor = textureArray.getLod(vec3(calculatedUV, layer), mipLod);
			else {
				if (calculatedUV.x > comparisonFactor)
					pixelColor = uncompressedTex.getLod(calculatedUV, mipLod);
				else
					pixelColor = compressedTex.getLod(calculatedUV, mipLod);
			}
			pixelColor.rgb *= pow(2, exposure);
			switch( channels ) {
			case 0, 15:
				// nothing
			case 1:
				pixelColor = vec4(pixelColor.rrr, 1.);
			case 2:
				pixelColor = vec4(pixelColor.ggg, 1.);
			case 4:
				pixelColor = vec4(pixelColor.bbb, 1.);
			case 8:
				pixelColor = vec4(pixelColor.aaa, 1.);
			default:
				if( channels & 1 == 0 ) pixelColor.r = 0;
				if( channels & 2 == 0 ) pixelColor.g = 0;
				if( channels & 4 == 0 ) pixelColor.b = 0;
				if( channels & 8 == 0 ) pixelColor.a = 1;
			}

			var color = isRangeLinear ? srgb2linear(pixelColor.rgb) : pixelColor.rgb;
			color = (color - rangeMin) / (rangeMax - rangeMin);
			pixelColor.rgb = isRangeLinear ? linear2srgb(saturate(color)) : color;
		}

	}

}

class Image extends FileView {

	static var BACKGROUND_SQUARE_SIZE = 128;
	static var BACKGROUND_DARK_COLOR = 0xFF1E2528;
	static var BACKGROUND_LIGHT_COLOR = 0xFF2D373C;

	static var DEFAULT_FILTER = "FANT";
	static var FILTERS = ["Point", "Box"];
	static var FILTER_PARAMS = ["POINT", "FANT"];
	static var PROPERTIES_DEFAULT_SIZE = 320;
	static var DEFAULT_ALPHA_THRESHOLD = 128;

	var scene : hide.comp.Scene;
	var cam : Dynamic;

	var bmp : h2d.Bitmap;
	var params : CompressionParams;
	var isCube : Bool;
	var isFlipped = false;
	var rangeBoundMin = 0.;
	var rangeBoundMax = 1.;
	var isDraggingRange = false;
	var isDraggingRangeMin = false;

	var sphere : h3d.scene.Mesh;
	var interactive : h2d.Interactive;
	var shader : ImageViewerShader;
	var viewMode : ViewMode = Compressed;
	var sourceSize : Int;

	// UI Fields
	var root : h2d.Object;
	var background : h2d.Bitmap;
	var tools : hide.comp.Toolbar;
	var sliderBmp : h2d.Graphics;
	var formatSelect : js.html.SelectElement;
	var alphaField : js.html.Element;
	var alphaCheckbox : js.html.InputElement;
	var alphaInput : js.html.InputElement;
	var mipsField : js.html.Element;
	var mipsCheckbox : js.html.InputElement;
	var alphaCoverageField : js.html.Element;
	var alphaCoverageCheckbox : js.html.InputElement;
	var alphaCoverageRange : js.html.InputElement;
	var alphaCoverageInput : js.html.InputElement;
	var sizeInput : js.html.InputElement;
	var filterSelect : js.html.SelectElement;
	var loadedFormat : js.html.SpanElement;
	var nativeFormat : js.html.SpanElement;
	var uncompressedWeight : js.html.SpanElement;
	var compressedWeight : js.html.SpanElement;
	var maxSize : js.html.SpanElement;
	var zoomInput : js.html.InputElement;
	var mipSlider : js.html.InputElement;
	var mipSelect : js.html.SelectElement;
	var mipTools : js.html.Element;
	var rangeBar : js.html.Element;
	var rangeMinInput : js.html.InputElement;
	var rangeMaxInput : js.html.InputElement;

	override function onDisplay() {
		cleanUp();

		var viewEl = element.get(0);
		viewEl.innerHTML = "";

		hide.html.Html.build(viewEl,
			<div class="flex vertical">
				<div class="toolbar"></div>
				<hide-split-container id="partition" class="image-partition">
					<div class="scene-area">
						<div class="heaps-scene"></div>
						<div class="identifiers">
							<label>Compressed</label>
							<label>Uncompressed</label>
						</div>
					</div>
					<div id="properties" class="image-properties" anchor="next" size={globalState.get("propertiesSize") ?? PROPERTIES_DEFAULT_SIZE}>
						<div class="section">
							<div class="title">Texture</div>
							<div class="field">
								<label>Loaded as</label>
								<span id="loaded-format" class="value"></span>
							</div>
							<div class="field">
								<label>Native format</label>
								<span id="native-format" class="value"></span>
							</div>
							<div class="field">
								<label>Uncompressed</label>
								<span id="uncompressed-weight" class="value"></span>
							</div>
							<div class="field">
								<label>Compressed</label>
								<span id="compressed-weight" class="value"></span>
							</div>
						</div>
						<div class="section">
							<div class="title">Compression</div>
							<div class="field">
								<label>Format</label>
								<select id="format" title="Compression format used to compress texture" onchange={() -> onValueChanged()}></select>
							</div>
							<div id="alpha-field" class="field">
								<label>Alpha</label>
								<div class="row">
									<input id="use-alpha" type="checkbox" title="Does the BC1 format use alpha" onchange={() -> onValueChanged()}/>
									<input id="alpha-threshold" type="number" placeholder="Threshold" title="Alpha threshold value" onchange={() -> onValueChanged()}/>
								</div>
							</div>
							<div id="mips-field" class="field">
								<label>Mip maps</label>
								<div class="row">
									<input id="mips" type="checkbox" title="Generate mip maps for the texture" onchange={() -> onValueChanged()}/>
								</div>
							</div>
							<div id="alpha-coverage-field" class="field">
								<label>Alpha coverage</label>
								<div class="row">
									<input id="use-alpha-coverage" type="checkbox" title="Scale the alpha of each mip map to keep the alpha test coverage of the full size texture" onchange={() -> onValueChanged()}/>
									<input id="alpha-coverage-range" type="range" min="0.01" max="0.99" step="0.01" title="Alpha test threshold of the materials using this texture" oninput={() -> alphaCoverageInput.value = alphaCoverageRange.value} onchange={() -> onValueChanged()}/>
									<input id="alpha-coverage-threshold" type="number" min="0.01" max="0.99" step="0.01" title="Alpha test threshold of the materials using this texture" onchange={() -> { alphaCoverageRange.value = alphaCoverageInput.value; onValueChanged(); }}/>
								</div>
							</div>
							<div class="field">
								<label>Size</label>
								<div class="row">
									<input id="size" type="number" onchange={() -> onValueChanged()}/>
									<span id="max-size" class="value"></span>
								</div>
							</div>
							<div class="field">
								<label>Resize filter</label>
								<select id="filter" title="Image filter used to resize texture" onchange={() -> onValueChanged()}></select>
							</div>
						</div>
						<div class="actions">
							<input type="button" value="Reset preview" title="Reset preview compression." onclick={() -> resetPreview()}/>
							<input type="button" class="reset-compression" value="Reset compression" title="Remove the current compression rules applied to this texture, from props.json file." onclick={() -> resetCompression()}/>
						</div>
					</div>
				</hide-split-container>
			</div>
		);

		partition.addEventListener("split-resize", (_) -> globalState.set("propertiesSize", properties.offsetWidth));

		this.formatSelect = format;
		this.alphaField = alphaField;
		this.alphaCheckbox = useAlpha;
		this.alphaInput = alphaThreshold;
		this.mipsField = mipsField;
		this.mipsCheckbox = mips;
		this.alphaCoverageField = alphaCoverageField;
		this.alphaCoverageCheckbox = useAlphaCoverage;
		this.alphaCoverageRange = alphaCoverageRange;
		this.alphaCoverageInput = alphaCoverageThreshold;
		this.sizeInput = size;
		this.filterSelect = filter;
		this.loadedFormat = loadedFormat;
		this.nativeFormat = nativeFormat;
		this.uncompressedWeight = uncompressedWeight;
		this.compressedWeight = compressedWeight;
		this.maxSize = maxSize;

		var formats = [for (f in @:privateAccess hxd.fs.Convert.CompressIMG.TEXCONV_FMT.keys()) f];
		formats.sort(Reflect.compare);
		formats.unshift("none");
		for (f in formats)
			hide.html.Html.build(formatSelect, <option value={f}>$f</option>);
		for (i => f in FILTERS)
			hide.html.Html.build(filterSelect, <option value={FILTER_PARAMS[i]}>$f</option>);

		scene = new hide.comp.Scene(config, null, element.find(".heaps-scene"));
		isCube = new hxd.res.Image(getLocalEntry()).getInfo().flags.has(IsCube);

		this.viewMode = fileState.get("ViewMode");
		if (this.viewMode == null)
			this.viewMode = Compressed;

		var identifiers = element.find(".identifiers");
		identifiers.css(this.viewMode.match(ViewMode.Comparison) ? {"visibility":"inherit"} : {"visibility":"hidden"});

		shader = new ImageViewerShader();
		tools = new hide.comp.Toolbar(null,element.find(".toolbar"));

		tools.addSeparator();

		var tgCompressed = tools.addToggle("show-compressed", "file-zip-o", "Show compressed texture", "", function (e) {
			tools.element.find(".show-uncompressed").removeAttr("checked");
			tools.element.find(".show-comparison").removeAttr("checked");

			if (bmp != null) {
				fileState.set("ViewMode", Compressed);
				this.viewMode = Compressed;

				var identifiers = element.find(".identifiers");
				identifiers.css(this.viewMode.match(ViewMode.Comparison) ? {"visibility":"inherit"} : {"visibility":"hidden"});

				applyShaderConfiguration();
			}
		}, this.viewMode.match(Compressed), null, None, false);
		tgCompressed.element.addClass("show-compressed");

		var tgUncompressed = tools.addToggle("show-uncompressed","file-image-o", "Show uncompressed texture", "", function (e) {
			tools.element.find(".show-compressed").removeAttr("checked");
			tools.element.find(".show-comparison").removeAttr("checked");

			if (bmp != null) {
				fileState.set("ViewMode", Uncompressed);
				this.viewMode = Uncompressed;

				var identifiers = element.find(".identifiers");
				identifiers.css(this.viewMode.match(ViewMode.Comparison) ? {"visibility":"inherit"} : {"visibility":"hidden"});

				applyShaderConfiguration();
			}

		}, this.viewMode.match(Uncompressed), null, None, false);
		tgUncompressed.element.addClass("show-uncompressed");

		var tgComparison = tools.addToggle("show-comparison","arrows-h", "Show comparison between compressed and uncompressed texture", "", function (e) {
			tools.element.find(".show-uncompressed").removeAttr("checked");
			tools.element.find(".show-compressed").removeAttr("checked");

			if (bmp != null) {
				fileState.set("ViewMode", Comparison);
				this.viewMode = Comparison;

				var identifiers = element.find(".identifiers");
				identifiers.css(this.viewMode.match(ViewMode.Comparison) ? {"visibility":"inherit"} : {"visibility":"hidden"});

				applyShaderConfiguration();
			}

		}, this.viewMode.match(Comparison), null, None, false);
		tgComparison.element.addClass("show-comparison");

		tools.addSeparator();

		for( i in 0...4 ) {
			var name = "RGBA".charAt(i);
			tools.addToggle("Channel"+name, "", "Channel "+name, name, function(b) {
				shader.channels &= ~(1 << i);
				if( b ) shader.channels |= 1 << i;
			}, null, null, State);
		}

		if (!isCube) {
			tools.addSeparator();

			tools.addToggle("flip-texture", "arrows-v", "Flip texture", null, function(b) {
				isFlipped = b;
				refreshFlip();
			}, false, null, None);

			hide.html.Html.build(tools.element.get(0),
				<div class="tb-group zoom-tools">
					<div class="button2" title="Reset zoom" onclick={() -> setZoom(1)}><hide-icon icon={HideRes.icon.scale1_1}/></div>
					<div class="button2" title="Fit" onclick={() -> fit()}><hide-icon icon={HideRes.icon.fullscreen}/></div>
					<input id="zoom-input" class="zoom-input" type="text" title="Zoom" onchange={() -> setZoom(Std.parseFloat(zoomInput.value) / 100)}/>
				</div>
			);

			this.zoomInput = zoomInput;
			keys.register("image.fit", {name: "Fit", category: "Image"}, fit);
			tools.addSeparator();
		}

		hide.html.Html.build(tools.element.get(0), <div id="mip-tools" class="tb-group mip-tools"/>);
		this.mipTools = mipTools;

		hide.html.Html.build(tools.element.get(0),
			<div class="tb-group range-tools">
				<input id="range-min-input" class="range-input" type="text" title="Range min" onchange={() -> setRangeBounds(Std.parseFloat(rangeMinInput.value), Std.parseFloat(rangeMaxInput.value))}/>
				<div id="range-bar" class="range-bar" onpointerdown={(e) -> onRangePointerDown(e)} onpointermove={(e) -> onRangePointerMove(e)} onpointerup={() -> isDraggingRange = false}>
					<div class="range-gauge"/>
					<hide-icon class="range-handle range-min" icon={HideRes.icon.diamond}/>
					<hide-icon class="range-handle range-max" icon={HideRes.icon.diamond}/>
				</div>
				<input id="range-max-input" class="range-input" type="text" title="Range max" onchange={() -> setRangeBounds(Std.parseFloat(rangeMinInput.value), Std.parseFloat(rangeMaxInput.value))}/>
				<div class="button2" title="Reset range" onclick={() -> setRangeBounds(0, 1)}><hide-icon icon={HideRes.icon.back_arrow}/></div>
				<div id="range-linear-button" class="button2" title="Toggle linear space" checked={true} onclick={() -> toggleRangeLinear(rangeLinearButton)}><hide-icon icon={HideRes.icon.gamma}/></div>
			</div>
		);

		this.rangeBar = rangeBar;
		this.rangeMinInput = rangeMinInput;
		this.rangeMaxInput = rangeMaxInput;
		refreshRange();

		// We don't want to load old texture from cache because convert rule might
		// have been changed
		@:privateAccess getLocalFileSystem().fileCache.remove(state.path);

		scene.onReady = function() {
			if (isCube) {
				var ls = new h3d.scene.fwd.LightSystem();
				ls.ambientLight.set(1,1,1);
				scene.s3d.lightSystem = ls;
				scene.s3d.renderer = new h3d.scene.fwd.Renderer();
				this.cam = new h3d.scene.CameraController.OrbitCameraController(scene.s3d);
			} else {
				createBackground();
				root = new h2d.Object(scene.s2d);
				var cam2d = new hide.tools.CameraController2D(root);
				cam2d.onZoomChanged = refreshZoom;
				this.cam = cam2d;
			}

			scene.loadTexture(state.path, state.path, function(compressedTexture) {
				scene.loadTexture(state.path, state.path, function(uncompressedTexture) {
					onTexturesLoaded(compressedTexture, uncompressedTexture);
				}, false, true);
			}, false);
		};
	}

	override function onActivate() {
		if (tools != null)
			tools.refreshToggles();
	}

	override function onRebuild() {
		if ( scene != null ) {
			scene.dispose();
			scene = null;
		}
		super.onRebuild();
	}

	override function onResize() {
		if( bmp == null ) return;

		var scale = Math.min(1,Math.min((contentWidth - 20) / bmp.tile.width, (contentHeight - 20) / bmp.tile.height));

		var cam2d = Std.downcast(cam, hide.tools.CameraController2D);
		if (cam2d != null) {
			@:privateAccess cam2d.curPos.set(bmp.tile.width / 2, bmp.tile.width / 2, (1 / bmp.tile.width) * 500);
		}
		else {
			bmp.setScale(scale * js.Browser.window.devicePixelRatio);
			bmp.x = -Std.int(bmp.tile.width * bmp.scaleX) >> 1;
			bmp.y = -Std.int(bmp.tile.height * bmp.scaleY) >> 1;
		}

		updateSliderVisual();
	}

	override function save() {
		if( !canSave() )
			return;

		var propsFilePath = getPropsFilePath();
		var props : Dynamic = sys.FileSystem.exists(propsFilePath) ? haxe.Json.parse(sys.io.File.getContent(propsFilePath)) : {};
		var fsConvert = Reflect.field(props, "fs.convert");
		if (fsConvert == null) {
			fsConvert = {};
			Reflect.setField(props, "fs.convert", fsConvert);
		}
		Reflect.setField(fsConvert, state.path, paramsToConvertRule(params));
		sys.io.File.saveContent(propsFilePath, ide.toJSON(props));

		@:privateAccess getLocalFileSystem().fileCache.remove(state.path);
		getConvertRule();
		hxd.res.Loader.currentInstance.cleanCache();
		markSaved();
	}


	public function applyShaderConfiguration() {
		switch (this.viewMode) {
			case  Compressed:
				{
					shader.comparisonFactor = 1;

					if (interactive != null)
						interactive.remove();

					if (sliderBmp != null)
						sliderBmp.alpha = 0;
				}

			case Uncompressed:
				{
					shader.comparisonFactor = 0;

					if (interactive != null)
						interactive.remove();

					if (sliderBmp != null)
						sliderBmp.alpha = 0;
				}

			case Comparison:
				{
					if (sliderBmp == null)
						drawSlider();
					else
						sliderBmp.alpha = 1;

					bmp.addChild(sliderBmp);

					var bounds = new h2d.col.Bounds();
					sliderBmp.getSize(bounds);

					if (interactive != null)
						interactive.remove();

					interactive = new h2d.Interactive(bmp.tile.width,bmp.tile.height,bmp);
					interactive.propagateEvents = true;
					interactive.x = bmp.tile.dx;
					interactive.y = bmp.tile.dy;

					sliderBmp.x = bmp.tile.width / 2.0 - bounds.width / 2.0;
					shader.comparisonFactor = 0.5;
					var clicked = false;

					function updateSlider(e: hxd.Event) {
						if (!clicked)
							return;
						sliderBmp.x = e.relX - (bounds.width * sliderBmp.scaleX) / 2.0;
						shader.comparisonFactor = e.relX / interactive.width;
					}

					interactive.onPush = function (e) {
						clicked = true;
						updateSlider(e);
					}

					interactive.onRelease = function (e) {
						clicked = false;
					}

					interactive.onMove = function (e) {
						updateSlider(e);
					};
				}

				default:
					trace("Not implemented yet");
		}
	}

	public function cleanUp() {
		if (scene != null)
			scene.dispose();

		sliderBmp = null;

		if (bmp != null && !bmp.tile.isDisposed())
			bmp.tile.dispose();

		bmp = null;
		sphere = null;
		root = null;
		background = null;
		interactive = null;
		shader = null;
	}

	public function updateImageCompressionInfos() {
		maxSize.textContent = '/ $sourceSize px';
		uncompressedWeight.textContent = '${getTextureMemSize(state.path)} MB';
		nativeFormat.textContent = getTextureNativeFormat(state.path).getName();
		setFileFormat(new hxd.res.Image(getLocalEntry()).getFormat());
	}

	public function replaceImage(path : String) {
		var bytes = sys.io.File.getBytes(path);
		var res = hxd.res.Any.fromBytes(path, bytes);
		setFileFormat(res.toImage().getFormat());
		setTexture(res.toTexture());
	}

	public function getTextureMaxSize(): Int {
		var path = ide.getPath(state.path);
		var bytes = sys.io.File.getBytes(path);
		var res = hxd.res.Any.fromBytes(path, bytes);
		var t = res.toTexture();

		return t.width;
	}

	public function getTextureMemSize(path: String) {
		// Return texture mem size in MB
		var p = ide.getPath(path);
		var bytes = sys.io.File.getBytes(p);
		var res = hxd.res.Any.fromBytes(p, bytes);
		var t = res.toTexture();

		return @:privateAccess floatToStringPrecision(t.mem.memSize(t) / (1024 * 1024));
	}

	public function getTextureNativeFormat(path: String) {
		var p = ide.getPath(path);
		var bytes = sys.io.File.getBytes(p);
		var res = hxd.res.Any.fromBytes(p, bytes);
		var t = res.toTexture();

		return t.format;
	}

	public function floatToStringPrecision(number:Float, ?precision=2) {
		number *= Math.pow(10, precision);
		return Math.round(number) / Math.pow(10, precision);
	}

	public function updateSliderVisual() {
		var cam2d = Std.downcast(cam, hide.tools.CameraController2D);
		if (cam2d != null && sliderBmp != null) {
			var oldWidth = sliderBmp.getSize().width;
			sliderBmp.scaleX = (1 / cam2d.getZoom()) * 2;
			var offset = sliderBmp.getSize().width - oldWidth;
			sliderBmp.x -= offset;
		}

		// todo : handle slider zoom for cam 3d
	}

	public function drawSlider() {
		if (sliderBmp == null)
			sliderBmp = new h2d.Graphics(root);

		sliderBmp.clear();
		sliderBmp.beginFill(0xFFFFFF, 1);
		sliderBmp.drawRect(0,0,2, bmp.tile.height);
		sliderBmp.endFill();

		updateSliderVisual();
	}


	function onError() {
		Ide.inst.quickError('Can\'t load texture with this compression parameters, original texture is loaded instead!');
	}

	function onValueChanged() {
		setParams({
			format: formatSelect.value == "none" ? null : formatSelect.value,
			filter: filterSelect.value,
			mips: mipsCheckbox.checked,
			alpha: alphaCheckbox.checked,
			alphaThreshold: Std.parseInt(alphaInput.value),
			alphaCoverage: alphaCoverageCheckbox.checked,
			alphaCoverageThreshold: alphaCoverageRange.valueAsNumber,
			size: Std.parseInt(sizeInput.value)
		});
	}

	function onTexturesLoaded(compressedTexture: Null<h3d.mat.Texture>, uncompressedTexture: Null<h3d.mat.Texture>) {
		uncompressedTexture.filter = Nearest;

		shader.uncompressedTex = uncompressedTexture;

		setTexture(compressedTexture);
		if (!isCube)
			refreshZoom();

		sourceSize = getTextureMaxSize();
		params = convertRuleToParams(getConvertRule());
		refreshInspector();
		updateImageCompressionInfos();
	}

	function setFileFormat(format: hxd.res.Image.ImageFormat) {
		loadedFormat.textContent = format.getName();
	}

	function setTexture(t : h3d.mat.Texture) {
		if (bmp != null) {
			if (!bmp.tile.isDisposed())
				bmp.tile.dispose();
			bmp.remove();
			bmp = null;
		}
		if (sphere != null) {
			sphere.material.texture.dispose();
			sphere.remove();
			sphere = null;
		}
		tools.element.find(".hide-range").remove();
		mipTools.replaceChildren();

		if (isCube) {
			var prim = new h3d.prim.Sphere(1,64,64);
			prim.addNormals();
			prim.addUVs();
			shader.textureCube = t;
			shader.isCube = true;
			sphere = new h3d.scene.Mesh(prim, scene.s3d);
			sphere.material.texture = t;
			sphere.material.mainPass.addShader(shader);
			sphere.material.shadows = false;
		} else {
			bmp = new h2d.Bitmap(h2d.Tile.fromTexture(t), root);
			refreshFlip();
			bmp.addShader(shader);
			if( t.layerCount > 1 ) {
				shader.isArray = true;
				shader.textureArray = cast(t, h3d.mat.TextureArray);
				tools.addRange("Layer", function(f) shader.layer = f, 0, 0, t.layerCount-1, 1);
			} else {
				shader.compressedTex = t;
			}
			drawSlider();
		}

		shader.mipLod = 0;
		if( t.flags.has(MipMapped) ) {
			t.mipMap = Linear;
			hide.html.Html.build(mipTools,
				<div class="mip-slider-container" title="Mip map">
					<input id="mip-slider" type="range" min="0" max={t.mipLevels - 1} step="0.01" value="0" oninput={() -> setMipLod(Std.parseFloat(mipSlider.value))}/>
					<select id="mip-select" class="mip-select" onchange={() -> setMipLod(mipSelect.selectedIndex)}>
						for (idx in 0...t.mipLevels) {
							<option>${'Mip $idx - ${hxd.Math.imax(t.width >> idx, 1)}x${hxd.Math.imax(t.height >> idx, 1)}'}</option>
						}
					</select>
				</div>
			);
			this.mipSlider = mipSlider;
			this.mipSelect = mipSelect;
			setMipLod(0);
		}

		if( hxd.Pixels.isFloatFormat(t.format) ) {
			tools.addRange("Exposure", function(f) shader.exposure = f, 0, -10, 10);
		}

		compressedWeight.textContent = '${@:privateAccess floatToStringPrecision(t.mem.memSize(t) / (1024 * 1024))} MB';

		applyShaderConfiguration();
		onResize();
	}

	function setZoom(zoom : Float) {
		var cam2d : hide.tools.CameraController2D = cam;
		cam2d.setZoom(zoom);
	}

	function fit() {
		var cam2d : hide.tools.CameraController2D = cam;
		var zoom = Math.min(scene.s2d.width / bmp.tile.width, scene.s2d.height / bmp.tile.height);
		cam2d.set(bmp.tile.width / 2, bmp.tile.height / 2, zoom);
	}

	function refreshZoom() {
		var cam2d : hide.tools.CameraController2D = cam;
		zoomInput.value = Math.round(cam2d.getZoom() * 100) + "%";
		updateSliderVisual();
	}

	function setMipLod(lod : Float) {
		shader.mipLod = lod;
		mipSlider.value = '$lod';
		mipSelect.selectedIndex = Math.floor(lod);
	}

	function setRangeBounds(min : Float, max : Float) {
		rangeBoundMin = min;
		rangeBoundMax = max;
		shader.rangeMin = min;
		shader.rangeMax = max;
		refreshRange();
	}

	function onRangePointerDown(e : js.html.PointerEvent) {
		if (e.button != 0)
			return;
		rangeBar.setPointerCapture(e.pointerId);
		var value = getRangeValueAt(e.clientX);
		isDraggingRange = true;
		isDraggingRangeMin = value < (shader.rangeMin + shader.rangeMax) / 2;
		dragRange(value);
	}

	function onRangePointerMove(e : js.html.PointerEvent) {
		if (!isDraggingRange)
			return;
		dragRange(getRangeValueAt(e.clientX));
	}

	function getRangeValueAt(clientX : Float) : Float {
		var rect = rangeBar.getBoundingClientRect();
		var t = hxd.Math.clamp((clientX - rect.left) / rect.width, 0, 1);
		return rangeBoundMin + t * (rangeBoundMax - rangeBoundMin);
	}

	function dragRange(value : Float) {
		if (isDraggingRangeMin)
			shader.rangeMin = Math.min(value, shader.rangeMax);
		else
			shader.rangeMax = Math.max(value, shader.rangeMin);
		refreshRange();
	}

	function refreshRange() {
		var span = rangeBoundMax - rangeBoundMin;
		rangeBar.style.setProperty("--range-min", '${(shader.rangeMin - rangeBoundMin) / span}');
		rangeBar.style.setProperty("--range-max", '${(shader.rangeMax - rangeBoundMin) / span}');
		rangeMinInput.value = '${Math.round(shader.rangeMin * 100) / 100}';
		rangeMaxInput.value = '${Math.round(shader.rangeMax * 100) / 100}';
	}

	function toggleRangeLinear(button : js.html.Element) {
		shader.isRangeLinear = !shader.isRangeLinear;
		button.toggleAttribute("checked", shader.isRangeLinear);
	}

	function refreshFlip() {
		bmp.scaleY = isFlipped ? -1 : 1;
		bmp.y = isFlipped ? bmp.tile.height : 0;
	}

	function createBackground() {
		var pixels = hxd.Pixels.alloc(2, 2, RGBA);
		pixels.setPixel(0, 0, BACKGROUND_DARK_COLOR);
		pixels.setPixel(1, 1, BACKGROUND_DARK_COLOR);
		pixels.setPixel(1, 0, BACKGROUND_LIGHT_COLOR);
		pixels.setPixel(0, 1, BACKGROUND_LIGHT_COLOR);
		background = new h2d.Bitmap(h2d.Tile.fromPixels(pixels), scene.s2d);
		background.tileWrap = true;
		background.smooth = false;
		background.setScale(BACKGROUND_SQUARE_SIZE);
		refreshBackground();
		scene.onResize = refreshBackground;
	}

	function refreshBackground() {
		background.tile.setSize(scene.s2d.width / BACKGROUND_SQUARE_SIZE, scene.s2d.height / BACKGROUND_SQUARE_SIZE);
	}

	function getPropsFilePath() {
		return ide.getPath(haxe.io.Path.join([haxe.io.Path.directory(state.path), "props.json"]));
	}

	function setParams(newParams : CompressionParams) {
		var oldParams = params;
		undo.change(Custom(function(isUndo) {
			params = isUndo ? oldParams : newParams;
			refreshParams();
		}));
		params = newParams;
		refreshParams();
	}

	function refreshParams() {
		refreshInspector();
		refreshTexture();
	}

	function refreshInspector() {
		formatSelect.value = params.format ?? "none";
		filterSelect.value = params.filter;
		mipsCheckbox.checked = params.mips;
		alphaCheckbox.checked = params.alpha;
		alphaInput.disabled = !params.alpha;
		alphaInput.value = '${params.alphaThreshold}';
		sizeInput.value = '${params.size}';
		alphaField.style.display = params.format == "BC1" ? "" : "none";
		mipsField.style.display = params.format == null ? "none" : "";
		alphaCoverageCheckbox.checked = params.alphaCoverage;
		alphaCoverageRange.value = '${params.alphaCoverageThreshold}';
		alphaCoverageInput.value = '${params.alphaCoverageThreshold}';
		alphaCoverageField.style.display = canUseAlphaCoverage(params) ? "" : "none";
		alphaCoverageRange.style.display = alphaCoverageInput.style.display = params.alphaCoverage ? "" : "none";
	}

	static function canUseAlphaCoverage(params : CompressionParams) {
		if (!params.mips)
			return false;
		return switch (params.format) {
			case "RGBA", "RGBA16F", "RGBA32F", "RGBA16U", "BC3", "BC7": true;
			case "BC1": params.alpha;
			default: false;
		}
	}

	function refreshTexture() {
		if (params.format == null) {
			replaceImage(ide.getPath(state.path));
			return;
		}

		var tmpPath = StringTools.replace(Sys.getEnv("TEMP"), "\\", "/") + "/tempTexture.dds";
		var comp = new hxd.fs.Convert.CompressIMG(null, "dds");
		comp.setSource(ide.getPath(state.path));
		comp.dstPath = tmpPath;
		comp.originalFilename = haxe.io.Path.withoutDirectory(state.path);
		comp.params = paramsToConvertRule(params);
		try {
			comp.convert();
		} catch (e) {
			onError();
			replaceImage(ide.getPath(state.path));
			return;
		}
		replaceImage(tmpPath);
	}

	function resetPreview() {
		setParams(convertRuleToParams(getConvertRule()));
	}

	function resetCompression() {
		var propsFilePath = getPropsFilePath();
		if (sys.FileSystem.exists(propsFilePath)) {
			var props : Dynamic = haxe.Json.parse(sys.io.File.getContent(propsFilePath));
			var fsConvert = Reflect.field(props, "fs.convert");
			if (fsConvert != null && Reflect.hasField(fsConvert, state.path)) {
				if (!ide.confirm('Do you really want to remove ${state.path} from ${propsFilePath} ?'))
					return;

				Reflect.deleteField(fsConvert, state.path);
				if (Reflect.fields(fsConvert).length == 0)
					Reflect.deleteField(props, "fs.convert");

				if (Reflect.fields(props).length == 0)
					sys.FileSystem.deleteFile(propsFilePath);
				else
					sys.io.File.saveContent(propsFilePath, ide.toJSON(props));
			}
		}

		params = convertRuleToParams(getConvertRule());
		refreshParams();
		markSaved();
	}

	function markSaved() {
		lastSaveTag = undo.currentID;
		modified = false;
	}

	function getLocalFileSystem() : hxd.fs.LocalFileSystem {
		return Std.downcast(hxd.res.Loader.currentInstance.fs, hxd.fs.LocalFileSystem);
	}

	function getLocalEntry() {
		return @:privateAccess new hxd.fs.LocalFileSystem.LocalEntry(getLocalFileSystem(), haxe.io.Path.withoutDirectory(state.path), state.path, ide.getPath(state.path));
	}

	function getConvertRule() : hxd.fs.FileConverter.ConvertRule {
		var fs = getLocalFileSystem();
		@:privateAccess fs.convert.configs.clear();
		@:privateAccess fs.convert.loadConfig(state.path);
		try {
			fs.convert.run(getLocalEntry());
		} catch (e) {
			onError();
		}
		return @:privateAccess fs.convert.getConvertRule(state.path);
	}

	function convertRuleToParams(rule : hxd.fs.FileConverter.ConvertRule) : CompressionParams {
		var ruleParams : Dynamic = rule?.cmd?.params;
		if (ruleParams == null)
			return { format: null, filter: DEFAULT_FILTER, mips: false, alpha: false, alphaThreshold: DEFAULT_ALPHA_THRESHOLD,
				alphaCoverage: false, alphaCoverageThreshold: h3d.mat.Defaults.defaultKillAlphaThreshold, size: sourceSize };

		return {
			format: ruleParams.format,
			filter: ruleParams.filter ?? DEFAULT_FILTER,
			mips: ruleParams.mips == true,
			alpha: ruleParams.alpha != null,
			alphaThreshold: ruleParams.alpha ?? DEFAULT_ALPHA_THRESHOLD,
			alphaCoverage: ruleParams.alphaCoverage != null,
			alphaCoverageThreshold: ruleParams.alphaCoverage ?? h3d.mat.Defaults.defaultKillAlphaThreshold,
			size: ruleParams.size ?? sourceSize
		};
	}

	function paramsToConvertRule(params : CompressionParams) : Dynamic {
		if (params.format == null)
			return { convert : "none", priority: 10000000 };

		var convertRule : Dynamic = { convert : "dds", format : params.format, mips : params.mips, priority: 10000000 };
		if (params.size != sourceSize) {
			convertRule.size = params.size;
			convertRule.filter = params.filter;
		}
		if (params.alpha)
			convertRule.alpha = params.alphaThreshold;
		if (params.alphaCoverage && canUseAlphaCoverage(params))
			convertRule.alphaCoverage = params.alphaCoverageThreshold;
		return convertRule;
	}

	static var _ = Extension.registerExtension(Image,hide.Ide.IMG_EXTS.concat(["envd","envs"]),{ icon : "picture-o", name: "Image" });

}