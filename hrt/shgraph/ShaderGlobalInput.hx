package hrt.shgraph;

using hxsl.Ast;

@name("Global")
@description("Global Inputs")
@group("Input")
@color("#0e8826")
class ShaderGlobalInput extends ShaderNode {

	@prop("Variable") public var variableIdx : Int = 0;

	static public var globalInputs : Array<{display: String, g: Variables.Global}> =
		[
			{display: "Time", g: Time},
			{display: "Pixel Size", g: PixelSize},
			{display: "Camera Global Position", g: CameraPosition},
			{display: "Screen shader source", g: SourceTexture},
		];

	public function new(idx: Null<Int>) {
		variableIdx = idx ?? variableIdx;
	}

	override function loadProperties(props:Dynamic) {
		// fix wrongly formatted variableIdx values
		var idx : Dynamic = props.variableIdx;
		if (idx is String)
			props.variableIdx = Std.parseInt(idx) ?? 0;
		super.loadProperties(props);
	}

	var outputs : Array<ShaderNode.OutputInfo>;
	override public function getOutputs() {
		if (outputs == null) {
			var global = globalInputs[variableIdx].g;
			var info = Variables.Globals[global];
			outputs = [{name: "output", type: ShaderGraph.typeToSgType(info.type)}];
		}
		return outputs;
	}

	override function generate(ctx: NodeGenContext) {
		var v = ctx.getGlobalInput(globalInputs[variableIdx].g);

		ctx.setOutput(0, v);
		if (v.t.match(TSampler(_,_))) {
			var uv = ctx.getGlobalInput(CalculatedUV);
			var sample = AstTools.makeGlobalCall(Texture, [v, uv], TVec(4, VFloat));
			ctx.addPreview(sample);
		}
		else {
			ctx.addPreview(v);
		}
	}

	override public function getAliases(name: String, group: String, description: String) {
		var aliases = super.getAliases(name, group, description);
		for (i => input in globalInputs) {
			aliases.push({
				nameSearch : name + " - " + input.display,
				group: group,
				description: description,
				args: [i],
				searchAlias: [input.display],
			});
		}
		return aliases;
	}

	#if editor
	override public function getPropertiesHTML(width : Float) : Array<hide.Element> {
		var elements = [];
		var element = new hide.Element('<div style="width: 120px; height: 30px"></div>');
		element.append(new hide.Element('<select id="variable"></select>'));

		var input = element.children("select");
		for (indexOption => c in ShaderGlobalInput.globalInputs) {
			var name = c.display;
			input.append(new hide.Element('<option value="${indexOption}">${name}</option>'));
			if (this.variableIdx == indexOption) {
				input.val(indexOption);
			}
		}
		input.on("change", function(e) {
			var value = Std.parseInt(input.val()) ?? 0;
			outputs = null;
			this.variableIdx = value;
			requestRecompile();
		});

		elements.push(element);

		return elements;
	}
	#end

}