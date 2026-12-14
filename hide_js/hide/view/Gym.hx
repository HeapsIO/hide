package hide.view;

typedef DebugRect = {left : Float, top : Float, right : Float, bottom : Float};

class Gym extends hide.ui.View<{}> {
	static final DEBUG_CONTAINER_SELECTOR = "hide-split-container, hide-tab-container, hide-panel-base, hide-panel, hide-panel-sub, hide-toolbar";
	static inline var DEBUG_OUTLINE_STEP = 4;
	static inline var DEBUG_OUTLINE_MIN_SIZE = 8;
	static inline var DEBUG_LABEL_MARGIN = 2;

	static function clearContainerOverlays(demo : js.html.Element) {
		demo.querySelector(":scope > .gym-debug-overlays")?.remove();
	}

	/**
		Rebuilds an overlay for each container : an edge touching its parent's outline is drawn inside it,
		and the labels are moved right until they don't overlap.
	**/
	static function layoutContainerOverlays(demo : js.html.Element) {
		clearContainerOverlays(demo);

		var document = demo.ownerDocument;
		var layer = document.createDivElement();
		layer.classList.add("gym-debug-overlays");
		demo.append(layer);

		var demoRect = demo.getBoundingClientRect();
		var insets = new js.lib.Map<js.html.Element, DebugRect>();
		var placedLabels : Array<DebugRect> = [];

		for (node in demo.querySelectorAll(DEBUG_CONTAINER_SELECTOR)) {
			var container : js.html.Element = cast node;
			var rect = container.getBoundingClientRect();
			if (rect.width == 0 || rect.height == 0)
				continue;

			var inset = {top: 0.0, right: 0.0, bottom: 0.0, left: 0.0};
			var parent = container.parentElement.closest(DEBUG_CONTAINER_SELECTOR);
			var parentInset = parent != null ? insets.get(parent) : null;
			if (parentInset != null) {
				var parentRect = parent.getBoundingClientRect();
				inset.top = Math.max(0, parentRect.top + parentInset.top + DEBUG_OUTLINE_STEP - rect.top);
				inset.left = Math.max(0, parentRect.left + parentInset.left + DEBUG_OUTLINE_STEP - rect.left);
				inset.bottom = Math.max(0, rect.bottom - (parentRect.bottom - parentInset.bottom - DEBUG_OUTLINE_STEP));
				inset.right = Math.max(0, rect.right - (parentRect.right - parentInset.right - DEBUG_OUTLINE_STEP));
			}

			// Keep small containers visible
			var maxVertical = Math.max(0, rect.height - DEBUG_OUTLINE_MIN_SIZE);
			if (inset.top + inset.bottom > maxVertical) {
				var scale = maxVertical / (inset.top + inset.bottom);
				inset.top *= scale;
				inset.bottom *= scale;
			}
			var maxHorizontal = Math.max(0, rect.width - DEBUG_OUTLINE_MIN_SIZE);
			if (inset.left + inset.right > maxHorizontal) {
				var scale = maxHorizontal / (inset.left + inset.right);
				inset.left *= scale;
				inset.right *= scale;
			}

			insets.set(container, inset);

			var overlay = document.createDivElement();
			overlay.classList.add("gym-debug-overlay");
			overlay.dataset.container = container.localName;
			layer.append(overlay);

			var box = document.createDivElement();
			box.classList.add("box");
			var boxLeft = rect.left - demoRect.left + inset.left;
			var boxTop = rect.top - demoRect.top + inset.top;
			box.style.left = '${boxLeft}px';
			box.style.top = '${boxTop}px';
			box.style.width = '${rect.width - inset.left - inset.right}px';
			box.style.height = '${rect.height - inset.top - inset.bottom}px';
			overlay.append(box);

			var labelElement = document.createDivElement();
			labelElement.classList.add("label");
			labelElement.textContent = container.localName;
			overlay.append(labelElement);

			var labelRect = labelElement.getBoundingClientRect();
			var label : DebugRect = {left: boxLeft, top: boxTop, right: boxLeft + labelRect.width, bottom: boxTop + labelRect.height};

			var overlapping = true;
			while (overlapping) {
				overlapping = false;
				for (placed in placedLabels) {
					if (label.left < placed.right + DEBUG_LABEL_MARGIN && placed.left < label.right + DEBUG_LABEL_MARGIN
						&& label.top < placed.bottom + DEBUG_LABEL_MARGIN && placed.top < label.bottom + DEBUG_LABEL_MARGIN) {
						var shift = placed.right + DEBUG_LABEL_MARGIN - label.left;
						label.left += shift;
						label.right += shift;
						overlapping = true;
						break;
					}
				}
			}

			placedLabels.push(label);
			labelElement.style.left = '${label.left}px';
			labelElement.style.top = '${label.top}px';
		}
	}

	override function onDisplay() {
		element.empty();
		element.addClass("hide-gym");

		{
			var toolbar = section(element, "Buttons");

			toolbar.append(new Element("<h1>Size</h1>"));

			toolbar.append(new Element('<fancy-toolbar>
				<fancy-button class="fancy-small make-small">
					<span class="label">Small</span>
				</fancy-button>
				<fancy-button class="fancy-medium make-medium">
					<span class="label">Medium</span>
				</fancy-button>
				<fancy-button class="fancy-big make-big">
					<span class="label">Big</span>
				</fancy-button>
			<fancy-toolbar>'));

			var demo = new Element("<div></div>").appendTo(toolbar);

			var small = toolbar.find(".make-small");
			var med = toolbar.find(".make-medium");
			var big = toolbar.find(".make-big");
			function setSize(newSize: Int) {
				demo.toggleClass("fancy-small", newSize == 0);
				demo.toggleClass("fancy-medium", newSize == 1);
				demo.toggleClass("fancy-big", newSize == 2);

				small.toggleClass("selected", newSize == 0);
				med.toggleClass("selected", newSize == 1);
				big.toggleClass("selected", newSize == 2);
			}

			small.click((e) -> setSize(0));
			med.click((e) -> setSize(1));
			big.click((e) -> setSize(2));

			setSize(1);

			demo.append(new Element("<h1>Button</h1>"));
			demo.append(new Element('<fancy-button><span class="ico ico-gear"></span></fancy-button>'));

			demo.append(new Element("<h1>Selected</h1>"));
			demo.append(new Element('<fancy-button class="selected"><span class="ico ico-gear"></span></fancy-button>'));

			demo.append(new Element("<h1>Text button</h1>"));

			demo.append(new Element('<fancy-button><span class="label">Options</span></fancy-button>'));
			demo.append(new Element('<fancy-separator></fancy-separator>'));
			demo.append(new Element('<fancy-button class="selected"><span class="label">Options</span></fancy-button>'));

			demo.append(new Element("<h1>Icon and text button</h1>"));
			demo.append(new Element('<fancy-button><span class="ico ico-gear"></span><span class="label">Options</span></fancy-button>'));
			demo.append(new Element('<fancy-separator></fancy-separator>'));
			demo.append(new Element('<fancy-button class="selected"><span class="ico ico-gear"></span><span class="label">Options</span></fancy-button>'));


			demo.append(new Element("<h1>Icon and really long text button</h1>"));
			demo.append(new Element('<fancy-button><span class="ico ico-gear"></span><span class="label">Lorem ispum sit dolor amet</span></fancy-button>'));

			demo.append(new Element("<h1>Icon and dropdown aside </h1>"));
			demo.append(new Element('
				<fancy-toolbar>
					<fancy-button>
						<span class="ico ico-eye"></span>
					</fancy-button>
					<fancy-button class="compact"></fancy-button>

					<fancy-separator></fancy-separator>

					<fancy-button class="selected">
						<span class="ico ico-eye"></span>
					</fancy-button>
					<fancy-button class="compact"></fancy-button>
				</fancy-toolbar>
				'));

			demo.append(new Element("<h1>With dropdown</h1>"));
			demo.append(new Element('
				<fancy-toolbar>
					<fancy-button class="dropdown">
						<span class="label">Options</span>
					</fancy-button>
					<fancy-separator></fancy-separator>
					<fancy-button class="dropdown">
						<span class="ico ico-filter"></span>
					</fancy-button>
				</fancy-toolbar>
			'
			)
			);

			demo.append(new Element("<h1>Icon text and dropdown aside </h1>"));
			demo.append(new Element('
				<fancy-toolbar>
					<fancy-button>
						<span class="ico ico-gear"></span>
						<span class="label">Options</span>
					</fancy-button>
					<fancy-button class="compact"></fancy-button>
			'));


			demo.find(".compact, .dropdown").click((e:js.jquery.Event) -> {
				hide.comp.ContextMenu.createDropdown(cast e.currentTarget, getContextMenuContent(), {});
			});

			demo.append(new Element("<h1>Toolbar</h1>"));
			demo.append(new Element(
				'<fancy-toolbar>
					<fancy-button>
						<span class="ico ico-home"></span>
					</fancy-button>
					<fancy-button>
						<span class="ico ico-clipboard"></span>
					</fancy-button>
					<fancy-button>
						<span class="ico ico-gear"></span>
					</fancy-button>
					<fancy-separator></fancy-separator>
					<fancy-button class="selected">
						<span class="ico ico-pencil"></span>
					</fancy-button>
					<fancy-button>
						<span class="ico ico-eraser"></span>
					</fancy-button>
					<fancy-button>
						<span class="ico ico-paint-brush"></span>
					</fancy-button>
				</fancy-toolbar>'));

			demo.append(new Element("<h1>Contenteditable</h1>"));
			var ce = new hide.comp.ContentEditable(demo);
			ce.element.text("Edit me !");

			var ce2 = new Element("<fancy-name>Edit me too !</fancy-name>");
			demo.append(ce2);
			ce2.get(0).contentEditable = "true";
			var ce3 = new hide.comp.ContentEditable(null,ce2);
			ce3.onChange = (v) -> trace(v);
			demo.append(new Element("<fancy-button>Focus</fancy-button>").click((_) -> ce.element.focus()));
		}

		{
			var toolbar = section(element, "Windows");

			var btn = new Element("<fancy-button><span class='label'>Open subwindow 'test'</span></h1>");

			toolbar.append(btn);

			var subwindow : js.html.Window;
			var scene : hide.comp.Scene;

			btn.on("click", (_) -> {
				subwindow = js.Browser.window.open("", "test","popup=true");

					var jq = new Element(subwindow.document.body);
					jq.empty();
					jq.append(new Element("<p>This is a triumph</p>"));
					var container = new Element("<div></div>");
					jq.append(container);

					// var paragraphs = subwindow.document.querySelectorAll("p");
					// for (p in paragraphs) {
					// 	p.textContent = "This is the begining of something great";
					// }

					scene = new hide.comp.Scene(config, container, null);

					scene.onReady = () -> {
						new h3d.scene.CameraController.OrbitCameraController(scene.s3d);
						var box = new h3d.scene.Box(scene.s3d);
						box.material.mainPass.setPassName("overlay");

						var text = new h2d.Text(hxd.res.DefaultFont.get(), scene.s2d);
						text.text = "Hello world";
						text.x = 8;
						text.y = 8;
					};

					var drag = new Element('<div draggable="true">Drag Me</div>').appendTo(jq);
					drag.get(0).addEventListener("dragstart", (ev: js.html.DragEvent) -> {
						ev.dataTransfer.setData("text/plain", "foo");
						ev.dataTransfer.dropEffect = "copy";
					});
			});

			var btn = new Element("<fancy-button><span class='label'>Spawn cube in subwindow</span></h1>");
			toolbar.append(btn);

			btn.on("click", (_) -> {
				var box = new h3d.scene.Box(0xFFFFFFFF, scene.s3d);
				box.setPosition(hxd.Math.random(10),hxd.Math.random(10),hxd.Math.random(10));
				box.material.mainPass.setPassName("overlay");
				box.material.color.r = hxd.Math.random();
				box.material.color.g = hxd.Math.random();
				box.material.color.b = hxd.Math.random();
			});

			var dropZone = new Element("<div>Drop something on me from the other window</div>").appendTo(toolbar);
			dropZone.get(0).addEventListener("drop", (ev : js.html.DragEvent) -> {
				ev.preventDefault();
				var data = ev.dataTransfer.getData("text/plain");
				dropZone.text(data);
			});

			dropZone.get(0).addEventListener("dragover", (ev : js.html.DragEvent) -> {
				ev.preventDefault();
				ev.dataTransfer.dropEffect = "copy";
			});

			var btn2 = new Element("<fancy-button><span class='label'>Localhost 5500</span></h1>").appendTo(toolbar);
			btn2.on("click", (_) -> {
				subwindow = js.Browser.window.open("http://127.0.0.1:5500/", "test","popup=true");
			});
		}

		{
			var sceneSection = section(element, "Scene");
			hide.html.Html.build(sceneSection.get(0),
				<div>
					<hide-toolbar>
						<hide-button id="detachButton" label="Detach"/>
						<hide-button id="newWindowButton" label="New Window"/>
					</hide-toolbar>
					<div id="sceneContainer" style="height: 400px"></div>
				</div>
			);

			function createScene(parent : js.html.Element) {
				var scene = new hide.comp.Scene(config, new Element(parent), null);
				scene.onReady = () -> {
					var cube = new h3d.prim.Cube(1, 1, 1, true);
					cube.addNormals();
					cube.addUVs();
					var mesh = new h3d.scene.Mesh(cube, h3d.mat.Material.create(h3d.mat.Texture.genNoise(64)), scene.s3d);
					scene.resetCamera(mesh, 1.5);
					new h3d.scene.CameraController.OrbitCameraController(scene.s3d).loadFromCamera();

					var tile = h2d.Tile.fromColor(0xFF8000, 24, 24).center();
					var square = new h2d.Bitmap(tile, scene.s2d);
					square.setPosition(24, 24);

					var fps = new h2d.Text(hxd.res.DefaultFont.get(), scene.s2d);
					fps.setPosition(48, 16);

					scene.onUpdate = (dt) -> {
						square.rotation += dt * 2;
						fps.text = 'FPS: ${scene.engine.fps}';
					};
				};
				return scene;
			}

			var scene : hide.comp.Scene = null;
			var detached : hide.comp.SubWindow = null;

			sceneSection.get(0).addEventListener("toggle", () -> {
				if (scene == null)
					scene = createScene(sceneContainer);
			});

			detachButton.onclick = (_) -> {
				if (scene == null || detached != null)
					return;
				var sceneEl = scene.element.get(0);
				detached = new hide.comp.SubWindow(sceneContainer.clientWidth, sceneContainer.clientHeight);
				detached.title = "Scene (detached)";
				detached.anchor = sceneContainer;
				detached.setContent(sceneEl);
				detached.onClose = () -> {
					sceneContainer.append(sceneEl);
					detached = null;
				};
			};

			newWindowButton.onclick = (_) -> {
				var sub = new hide.comp.SubWindow(640, 480);
				sub.title = "Scene";
				sub.anchor = sceneContainer;
				var content = sub.window.document.createDivElement();
				content.style.height = "100%";
				sub.setContent(content);
				createScene(content);
			};
		}


		{
			var toolbar = section(element, "Offscreen Rendering");
			var btn = new Element("<fancy-button><span class='label'>Render test.thumb.png</span>").appendTo(toolbar);

			btn.get(0).onclick = (e) -> {
				var fm = hide.tools.FileManager.inst;
			}

			var btn = new Element("<fancy-button><span class='label'>Test thumbnail generator</span>").appendTo(toolbar);

			var sub : js.node.child_process.ChildProcess = null;

			var remoteSocket : hxd.net.Socket = null;

			btn.get(0).onclick = (e) -> {

				if (sock != null) {
					sock.close();
				}

				sock = new hxd.net.Socket();

				sock.onError = (msg) -> {
					trace("Socket error " + msg);
				}

				sock.onData = () -> {
					trace("sock.onData");
					while(sock.input.available > 0) {
						var data = sock.input.readLine().toString();

						trace("recieved data sock.onData", data);
					}
				}

				sock.bind("localhost", 9669, (rs: hxd.net.Socket) -> {
					trace("new connexion");
					remoteSocket = rs;

					remoteSocket.onError = (msg) -> {
						trace("Socket error " + msg);
					}

					remoteSocket.onData = () -> {
						trace("rawsocket.onData");

						while(remoteSocket.input.available > 0) {
							var data = remoteSocket.input.readLine().toString();

							trace("recieved data", data);
						}
					}
				});

				var win = electron.Window.open('app.html?thumbnail=true');
				win.on("closed", () -> {
					sock.close();
					sock = null;
				});
			}

			var btn = new Element("<fancy-button><span class='label'>Send message</span>").appendTo(toolbar);
			btn.get(0).onclick = (e) -> {
				remoteSocket.out.writeString("Test message\n");
			}

			var btn = new Element("<fancy-button><span class='label'>Rethrow test</span>").appendTo(toolbar);
			btn.get(0).onclick = (e) -> {
				rethrowTest1();
			}
		}

		{
			var toolbar = section(element, "Drag & Drop 2");
			var btn = new Element("<fancy-button><span class='label'>Drag Me</span></h1>").appendTo(toolbar);

			hide.tools.DragAndDrop.makeDraggable(btn.get(0), (event: hide.tools.DragAndDrop.DragEvent, data: hide.tools.DragAndDrop.DragData) -> {
				switch (event) {
					case Start:
						data.setThumbnail(btn.get(0));
					case Stop:
				}
			});

			var dropTarget1 = new Element("<fancy-button><span class='label'>Target 1</span></h1>").appendTo(toolbar);
			var dropTarget2 = new Element("<fancy-button><span class='label'>Target 2</span></h1>").appendTo(toolbar);

			for (target in [dropTarget1, dropTarget2]) {
				hide.tools.DragAndDrop.makeDropTarget(target.get(0), (event: hide.tools.DragAndDrop.DropEvent, data: hide.tools.DragAndDrop.DragData) -> {
					var name = target.find("span").text();
					switch(event) {
						case Move:
							trace("move", name);
						case Enter:
							trace("enter", name);
							target.get(0).style.outline = "1px solid blue";
						case Leave:
							trace("leave", name);
							target.get(0).style.outline = null;
						case Drop:
							trace("drop", name);
					}

				});
			}
		}

		{
			var toolbar = section(element, "Html");
			var demos : Array<js.html.Element> = [];
			var showContainers = false;

			function buildDemo(parent : js.html.Element) {
				hide.html.Html.build(parent,
				<div class="gym-html-demo" id="demoRoot">
					<hide-split-container>
						<hide-tab-container anchor="previous" size="250">
							<hide-panel label="Scene">Scene tree</hide-panel>
							<hide-panel label="Files">Files</hide-panel>
						</hide-tab-container>
						<hide-split-container direction="vertical">
							// Note : we don't create a hide-panel-base here because
							// we want the same background as the previous split container
							// as this is the hide base layout
							<hide-tab-container>
								<hide-panel-base label="Viewport">
									<hide-toolbar>
										<hide-group>
											<hide-button icon={HideRes.icon.edit}/>
											<hide-button icon={HideRes.icon.clear}/>
											<hide-button checked icon={HideRes.icon.stroke}/>
										</hide-group>
										<hide-button icon={HideRes.icon.settings}/>
										<hide-button label="Options"/>
									</hide-toolbar>
									<hide-split-container>
										<hide-panel>
											<div class="html-gym-scene"></div>
										</hide-panel>
										<hide-tab-container fixed>
											<hide-panel label="Tree">
											</hide-panel>
											<hide-panel label="Props">
											</hide-panel>
											<hide-panel label="Tab 3">
											</hide-panel>
										</hide-tab-container>
										<hide-tab-container fixed>
											<hide-panel label="Properties">
												<hide-toolbar>
													<hide-group>
														<hide-button icon={HideRes.icon.edit}/>
														<hide-button icon={HideRes.icon.clear}/>
														<hide-button checked icon={HideRes.icon.stroke}/>
													</hide-group>
													<hide-button icon={HideRes.icon.settings}/>
													<hide-button label="Options"/>
												</hide-toolbar>
											</hide-panel>
										</hide-tab-container>
									</hide-split-container>
								</hide-panel-base>

								////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////

								<hide-panel-base label="Viewport 2">
									<hide-split-container>
										<hide-panel>
											<div class="html-gym-scene">
												<hide-toolbar class="floating">
													<hide-group>
														<hide-button icon={HideRes.icon.edit}/>
														<hide-button icon={HideRes.icon.clear}/>
														<hide-button checked icon={HideRes.icon.stroke}/>
													</hide-group>
													<hide-button icon={HideRes.icon.settings}/>
													<hide-button label="Options"/>
												</hide-toolbar>
											</div>
										</hide-panel>
										<hide-tab-container fixed>
											<hide-panel label="Tree">
											</hide-panel>
											<hide-panel label="Props">
											</hide-panel>
											<hide-panel label="Tab 3">
											</hide-panel>
										</hide-tab-container>
										<hide-tab-container fixed>
											<hide-panel label="Properties">
												// <hide-toolbar>
												// 	<hide-group>
												// 		<hide-button icon={HideRes.icon.edit}/>
												// 		<hide-button icon={HideRes.icon.clear}/>
												// 		<hide-button checked icon={HideRes.icon.stroke}/>
												// 	</hide-group>
												// 	<hide-button icon={HideRes.icon.settings}/>
												// 	<hide-button label="Options"/>
												// </hide-toolbar>
											</hide-panel>
										</hide-tab-container>
									</hide-split-container>
								</hide-panel-base>


							</hide-tab-container>
							<hide-tab-container id="logs" anchor="next" size="150">
								<hide-panel-base label={'Filebrowser'}>
									<hide-toolbar>
										<hide-group>
											<hide-button icon={HideRes.icon.edit}/>
											<hide-button icon={HideRes.icon.clear}/>
											<hide-button checked icon={HideRes.icon.stroke}/>
										</hide-group>
										<hide-button icon={HideRes.icon.settings}/>
										<hide-button label="Options"/>
										<hide-group>
											<hide-button class="transparent" icon={HideRes.icon.edit}/>
											<hide-button class="transparent" icon={HideRes.icon.lock}/>
											<hide-button class="transparent" icon={HideRes.icon.ruler}/>
										</hide-group>
									</hide-toolbar>
									<hide-split-container>
										<hide-panel>
											<x-gym-example-comp>
												<p>Scroll test</p>
												<p>Omnis nesciunt placeat cupiditate. Voluptatem veniam dolore praesentium. Cumque totam fugiat nemo molestiae architecto ut ut laudantium. Ipsam reiciendis vero totam aut qui. Harum at quia ex ut quia.
												Deleniti necessitatibus praesentium inventore numquam. Quis incidunt commodi odio cumque. Quia aperiam dicta iure in. Quos necessitatibus illum non. Eum illo sequi vero voluptas eaque et dolorem dolorem.
												Et illo porro eum totam. Provident corrupti voluptatem deserunt. Sunt culpa minima distinctio eius ex. Necessitatibus voluptatem ab officia corrupti vero.
												Officia vitae repellendus culpa labore aliquid iste molestias. Rem dolorem eos fugiat nobis. At in perspiciatis iste. Ducimus aperiam sint quaerat eius.
												Et dolores quibusdam voluptate incidunt. Culpa repellendus sit inventore. Vel minima ipsam praesentium magnam aut facilis aut. Ducimus consequatur aspernatur eveniet quaerat et qui. Excepturi iusto deserunt deleniti.
												Occaecati ullam totam sunt repellendus est aut nemo. Sit nihil repellat omnis ab sapiente rem vero dolorum. Consequatur ut voluptas distinctio illum ea enim libero magnam. Provident voluptatum et est voluptatibus quidem. Consectetur sunt vel deleniti.
												Quaerat quos qui velit veniam dicta totam enim. Consequatur voluptatibus enim officia. Occaecati quis odio et vel quia est necessitatibus. Autem doloribus vitae ab iusto explicabo magni. Ut qui excepturi optio rerum ipsam.
												Et tenetur maiores dignissimos velit quis. Iure quidem totam perferendis illo amet voluptatibus. Sunt assumenda minus vero consequuntur perferendis saepe ea. Aut incidunt id consequatur tempore atque repellat praesentium. Possimus placeat quae qui expedita quisquam eligendi. Debitis pariatur non eius eveniet quibusdam laudantium perspiciatis.
												Ut qui consequatur qui maiores a fuga commodi occaecati. Voluptatem et sunt quia. Qui aut iusto qui delectus. Vel fugit explicabo aspernatur sapiente. Tempore ea sit non consequuntur. Necessitatibus rerum non explicabo dolorem.
												Aut at sunt ut qui delectus. Quis ullam error voluptas commodi magni voluptatem sit. Nostrum et accusantium tempore voluptatem. Ex quidem inventore ipsam.</p>
											</x-gym-example-comp>
											
											// example of a toolbar at the bottom
											<hide-toolbar>
												<hide-group>
													<hide-button icon={HideRes.icon.edit}/>
													<hide-button icon={HideRes.icon.clear}/>
													<hide-button checked icon={HideRes.icon.stroke}/>
												</hide-group>
												<hide-button icon={HideRes.icon.settings}/>
												<hide-button label="Options"/>
											</hide-toolbar>
										</hide-panel>
										<hide-panel>
											// empty panel for the split
										</hide-panel>
									</hide-split-container>
								</hide-panel-base>
							
							
								<hide-panel label={'Log'}>
									<hide-toolbar>
										<hide-group>
											<hide-button icon={HideRes.icon.edit}/>
											<hide-button icon={HideRes.icon.clear}/>
											<hide-button checked icon={HideRes.icon.stroke}/>
										</hide-group>
										<hide-button icon={HideRes.icon.settings}/>
										<hide-button label="Options"/>
									</hide-toolbar>
								</hide-panel>
							</hide-tab-container>
						</hide-split-container>
						<hide-tab-container anchor="next" size="300">
							<hide-panel label="Properties">Properties</hide-panel>
						</hide-tab-container>
					</hide-split-container>
				</div>
				);

				demoRoot.classList.toggle("show-containers", showContainers);
				demos.push(demoRoot);

				var resizeObserver = new hide.comp.ResizeObserver((_, _) -> {
					if (demoRoot.classList.contains("show-containers"))
						layoutContainerOverlays(demoRoot);
				});
				for (node in demoRoot.querySelectorAll(DEBUG_CONTAINER_SELECTOR))
					resizeObserver.observe(cast node);
			}

			function toggleContainers(checked : Bool) {
				showContainers = checked;
				for (demo in demos) {
					demo.classList.toggle("show-containers", checked);
					if (checked)
						layoutContainerOverlays(demo);
					else
						clearContainerOverlays(demo);
				}
			}

			hide.html.Html.build(toolbar.get(0),
				<hide-toolbar>
					<hide-button id="openWindowButton" label="Open in window"/>
					<hide-button label="Show containers" oncheck={(_, checked) -> toggleContainers(checked)}/>
				</hide-toolbar>
			);

			openWindowButton.onclick = (_) -> {
				var sub = new hide.comp.SubWindow(1280, 720);
				sub.title = "Html demo";
				sub.anchor = toolbar.get(0);
				var content = js.Browser.document.createDivElement();
				content.classList.add("hide-gym");
				buildDemo(content);
				sub.setContent(content);
			};

			buildDemo(toolbar.get(0));
		}

		//<hide-button onclick={() -> logs.append(js.Browser.document.createElement("hide-panel"))}>Add log tab</hide-button>

		{
			function buttons(parent : js.html.Element) {
				hide.html.Html.build(parent,
					<div style="display: contents">
						<hide-group>
							<hide-button icon={HideRes.icon.edit}/>
							<hide-button icon={HideRes.icon.clear}/>
							<hide-button checked icon={HideRes.icon.stroke}/>
						</hide-group>
						<hide-button icon={HideRes.icon.settings}/>
						<hide-button label="Options"/>
						<hide-button icon={HideRes.icon.settings} label="Options"/>
						<hide-button class="small-square" icon={HideRes.icon.sort}/>
						<hide-button class="medium-square" icon={HideRes.icon.sort}/>
						<hide-button class="quiet" icon={HideRes.icon.settings}/>
						<hide-button class="quiet" label="Options"/>
						<hide-button class="quiet" icon={HideRes.icon.settings} label="Options"/>

						<hide-button class="transparent" icon={HideRes.icon.settings}/>
						<hide-button class="transparent" label="Options"/>
						<hide-button class="transparent" checked label="Options"/>
						<hide-button class="transparent" icon={HideRes.icon.settings} label="Options"/>

						<hide-button class="quiet transparent" icon={HideRes.icon.settings}/>
						<hide-button class="quiet transparent" label="Options"/>
						<hide-button class="quiet transparent" checked label="Options"/>
						<hide-button class="quiet transparent" icon={HideRes.icon.settings} label="Options"/>

					</div>
				);
			}

			var toolbar = section(element, "Toolbar");
			hide.html.Html.build(toolbar.get(0), <hide-toolbar id="bar"></hide-toolbar>);
			buttons(bar);

			var hideButtons = section(element, "Hide Buttons");
			hide.html.Html.build(hideButtons.get(0), <div id="flex" style="display: flex; flex-direction: row; border: 1px solid red"></div>);
			buttons(flex);

			function openDropdown(e : js.html.MouseEvent) {
				hide.comp.ContextMenu.createDropdown(cast e.currentTarget, getContextMenuContent(), {});
			}

			hide.html.Html.build(hideButtons.get(0),
				<div>
					<h1>Size</h1>
					<hide-toolbar>
						<hide-button class="small-square" icon={HideRes.icon.settings}/>
						<hide-button class="medium-square" icon={HideRes.icon.settings}/>
						<hide-button icon={HideRes.icon.settings}/>
					</hide-toolbar>

					<h1>Button</h1>
					<hide-button icon={HideRes.icon.settings}/>

					<h1>Quiet</h1>
					<hide-button class="quiet" icon={HideRes.icon.settings}/>

					<h1>Text button</h1>
					<hide-button label="Options"/>

					<h1>Icon and text button</h1>
					<hide-button icon={HideRes.icon.settings} label="Options"/>

					<h1>Icon and really long text button</h1>
					<hide-button icon={HideRes.icon.settings} label="Lorem ispum sit dolor amet"/>

					<h1>Icon and dropdown aside</h1>
					<hide-group>
						<hide-button icon={HideRes.icon.visibility}/>
						<hide-button class="small-dropdown" onclick={openDropdown}></hide-button>
					</hide-group>

					<h1>With dropdown</h1>
					<hide-toolbar>
						<hide-button class="dropdown" onclick={openDropdown} label="Options"/>
						<hide-button class="dropdown" onclick={openDropdown} icon={HideRes.icon.sort}/>
					</hide-toolbar>

					<h1>Icon text and dropdown aside</h1>
					<hide-group>
						<hide-button icon={HideRes.icon.settings} label="Options"/>
						<hide-button class="small-dropdown" onclick={openDropdown}></hide-button>
					</hide-group>

					<h1>Toolbar</h1>
					<hide-toolbar>
						<hide-group>
							<hide-button icon={HideRes.icon.folder}/>
							<hide-button icon={HideRes.icon.copy}/>
							<hide-button icon={HideRes.icon.settings}/>
						</hide-group>
						<hide-group>
							<hide-button icon={HideRes.icon.edit}/>
							<hide-button icon={HideRes.icon.clear}/>
							<hide-button icon={HideRes.icon.stroke}/>
						</hide-group>
					</hide-toolbar>
				</div>
			);

			var hideIcons = section(element, "Hide Icons");
			hide.html.Html.build(hideIcons.get(0),
				<div>
					<hide-icon icon={HideRes.icon.add}/>
					<hide-button icon={HideRes.icon.add}/>
					<hide-group>
						<hide-button icon={HideRes.icon.axis}/>
						<hide-button icon={HideRes.icon.rotation}/>
						<hide-button icon={HideRes.icon.scale}/>
					</hide-group>
					<hide-group>
						<hide-button class="small-square" icon={HideRes.icon.axis}/>
						<hide-button class="small-square" icon={HideRes.icon.rotation}/>
						<hide-button class="medium-square" icon={HideRes.icon.scale}/>
					</hide-group>
				</div>
			);
		}

		{
			var sliders = section(element, "Hide Sliders");
			hide.html.Html.build(sliders.get(0),
				<div>
					<h1>Default</h1>
					<hide-slider id="defaultSlider"/>

					<h1>Range [0, 10] with unit</h1>
					<hide-slider id="rangeSlider" unit="m/s"/>

					<h1>Int, wrapping in [0, 360]</h1>
					<hide-slider id="intSlider" unit="°"/>

					<h1>Exponential [0.01, 100]</h1>
					<hide-slider id="expSlider"/>

					<h1>Indeterminate</h1>
					<hide-slider id="indeterminateSlider"/>
				</div>
			);

			rangeSlider.min = 0;
			rangeSlider.max = 10;
			rangeSlider.showRange = true;
			rangeSlider.value = 2.5;

			intSlider.int = true;
			intSlider.wrap = true;
			intSlider.min = 0;
			intSlider.max = 360;
			intSlider.value = 90;

			expSlider.expScale = 1.2;
			expSlider.min = 0.01;
			expSlider.max = 100;
			expSlider.showRange = true;
			expSlider.value = 1;

			indeterminateSlider.indeterminate = true;

			for (slider in [defaultSlider, rangeSlider, intSlider, expSlider, indeterminateSlider]) {
				slider.onValueChange = (v, isTemporary, doSnap) -> {
					slider.indeterminate = false;
					slider.value = slider.int ? Math.round(v) : v;
				};
			}
		}
	}

	function rethrowTest1() {
		try {
			rethrowTest2();
		} catch (e) {
			js.Lib.rethrow();
		}
	}

	function rethrowTest2() {
		try {
			rethrowTest3();
		} catch(e) {
			js.Lib.rethrow();
		}
	}

	function rethrowTest3() {
		throw "Error Lol";
	}

	var subwin: js.html.Window;
	static var sock: hxd.net.Socket;


	static function section(parent: Element, name: String) : Element {
		return new Element('<details><summary>$name</summary></details>').appendTo(parent);
	}

	static public function onBeforeReload() {
		sock?.close();
		sock = null;
	}

	static function getContextMenuContent() : Array<hrt.ui.HuiMenu.MenuItem> {

		var radioState = 0;
		return [
			{label: "Label"},

			{isSeparator: true},
			{label: "Basic"},
			{label: "Disabled", enabled: false},
			{label: "Icon", icon: "pencil"},
			{label: "Checked", checked: true},
			{label: "Unchecked", checked: false},
			{label: "Keys", keys: "Ctrl+Z"},
			{label: "Long Keys", keys: "Ctrl+Shift+Alt+Z"},
			{label: "Keys Disabled", keys: "Ctrl+D", enabled: false},

			{label: "Radio", isSeparator: true},
			{label: "Green", radio: () -> radioState == 0, click: () -> radioState = 0, stayOpen: true },
			{label: "Blue", radio: () -> radioState == 1, click: () -> radioState = 1, stayOpen: true },
			{label: "Red", radio: () -> radioState == 2, click: () -> radioState = 2, stayOpen: true },

			{label: "Edit", isSeparator: true},
			{label: "Copy", keys: "Ctrl+C"},
			{label: "Paste", keys: "Ctrl+V"},
			{label: "Cut", keys: "Ctrl+X"},

			{label: "Menus", isSeparator: true},
			{label: "Submenu", menu: [
				{label: "Submenu item 1"},
				{label: "Submenu item 2"},
				{label: "Submenu item 3"},
			]},
			{label: "Very long", menu: [
				for (i in 0...200) {label: 'Item $i'}
			]}
		];
	}

	static var _ = hide.ui.View.register(Gym);
}