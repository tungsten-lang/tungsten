# Tureal and Tidelight 0.81.0

Tureal is a native 3D scene engine for Tungsten. Tidelight is its first game, a turn-based strategy game with fourteen expeditions, a chart editor and campaign replays. Both the engine and the game are under development.

[Trail & Error — Platte Valley](trail/README.md) is an isometric settlement game. Run `./compile --release -o build/platte platte.w` and then `./build/platte`. Choose **Set out** to start in March or **Crossroads** to manage a mill and three working freight routes. On supported Macs the [Metal map renderer](lib/metal_map.w) draws the terrain, vehicles, shadows and interface. Use `--portable` for OpenGL. The [hex map](lib/hex_grid.w) supports weighted routes and picking elevated terrain with the orbit camera.

Run `./build/meridian --beacon` or press **F12** in Meridian for [Beacon](demo/README.md#beacon). On supported Macs the whole scene uses [hardware ray tracing](#hardware-ray-tracing). The dedicated launcher requests 1920 × 1080 and starts at 100% render scale with reference shading and stereo music. **U** switches between the close flight and the wider Valley route. **I** compares reference and live shading. **Z** toggles shadow batching in flight. **Space** holds a four-sample reference. Press **period** for the fluted lens. **O** switches between a closed solid and a thin sheet. **Y** switches between drifting ground fog and uniform mist. **V** flattens the waves, **R** straightens the rays, **C** toggles caustics and **P** clears the air. **Comma** inspects the planet, **minus** toggles texture sampling and **H** shows traced dimensions and GPU timings. **Slash** switches to the portable renderer. See [measurements and limits](ROADMAP.md#beacon-0810) and [Mac demo instructions](#assemble-the-beacon-demo).

Run `./build/tidelight --loom` to watch a single GLSL shader animate sixteen balloons over Crown Inlet. **Space** pauses, **Tab** swaps fabrics and **H** hides the overlay. Open `./build/tidelight --loom-editor` to [make a print](#pattern-studio) for the harbor balloon. The [Mac demo](#assemble-the-loom-demo) includes an editable chart with a winning route, a film and the [launch and frame measurements](ROADMAP.md#shader-loading-and-chart-transitions).

Run `./build/tidelight --skylark` for the [Skylark flight](demo/SKYLARK.txt) over Crown Inlet. As the camera pulls back, watch sixteen balloons change detail. The overview holds while the renderer loads each mesh with private textures, then shares the textures again. **Tab** takes control of the switch, **Space** pauses and **H** hides the counters. Try the [expedition](#crown-inlet) with `--crown-inlet` or inspect the three meshes with `--skylark-editor`. See the [load measurements](ROADMAP.md#texture-sharing-across-model-levels) and [Mac kit instructions](#assemble-the-skylark-demo).

The [Linux build guide](demo/LINUX.md) covers the relocatable x86-64 and ARM64 releases, checksums, editor, replay checks and renderer profiling.

Run `./build/tidelight --shipwright` for [Shipwright](demo/SHIPWRIGHT.txt). The fleet has three meshes per boat. The editor can now generate the middle one from the original. Watch the counts from eight to ten seconds as the camera holds still and all 21 boats switch to the full mesh. Press **Tab** to take control, **Space** to pause and **H** to hide the counts. Try `./build/tidelight --shipwright-editor` to [make another level](#generate-an-alternate-mesh), review the [measurements](ROADMAP.md#automatic-detail-generation) or [assemble the Mac demo](#assemble-the-shipwright-demo).

Run `./build/tidelight --flotilla` to follow 21 boats off Windward. At eight seconds the camera holds still while the fleet switches to its full meshes. At ten seconds automatic selection resumes. **Tab** takes manual control, **Space** pauses and **H** hides the counts. Run `./build/tidelight --flotilla-editor` to [edit the detail levels](#choose-mesh-detail). See [performance measurements](ROADMAP.md#imported-mesh-detail-in-the-chart-editor) and [the Mac kit](#assemble-the-flotilla-demo).

Run `./build/tidelight --helm` for an 18-second [gamepad tour](#play-with-a-controller). Follow the crew across Lantern Bay, plot a course and draw a row of windmills on Windward. The caption in the top right shows the controls. Press **Esc** to exit. This tour plays a fixed sequence of controller samples and works without a connected pad. The editor now [reuses unchanged chart rows](ROADMAP.md#editor-snapshots) when recording undo and recovery data.

Run `./build/tidelight --regatta` for [Regatta](demo/REGATTA.txt). Lay out the windmills, moor the cutters and hang flags around the lighthouse. **Tab** switches between local updates and rebuilding all placements during the ridge edit. **Space** pauses and **H** hides the counters. Open the starting chart with `./build/tidelight --regatta-editor`. See [object layouts](#place-scenery), [measurements](ROADMAP.md#districts-and-object-layouts) and [build the kit](#assemble-the-regatta-demo).

Run `./build/meridian --constellation` or press **F11** for [Constellation](demo/README.md#constellation). One streamed braid appears 64 times around the clock, moons and hanging lights. **F9** cycles packed ranges, ordinary multi-draw and individual draws. **F3** compares shared and per-copy detail, **F4** hides or restores the 60 pendants, **H** shows pass statistics, **[** and **]** change the page budget and **V** colors clusters. See [index packing](ROADMAP.md#packed-mesh-indices) and [mesh selection](ROADMAP.md#per-placement-mesh-detail).

Try the [lamp depth viewer](demo/LANTERNS.txt) in `./build/tidelight --lanterns`. Press **P** to look out from the closest stationary light. **G** changes geometry submission and **Tab** changes static shadow caching on the next live frame. To inspect a specific lamp, start `./build/tidelight --optics-editor` and press **P**. See the [profile and verification](ROADMAP.md#lamp-depth-and-crew-shadows) or run `tools/bench-lamps` on an idle GPU.

Explore [Stillwater](demo/STILLWATER.txt) with `./build/tidelight --stillwater`. Pause with **Space**. Use **Tab** to compare water finishes, **V** to inspect the reflection camera and **R** to cycle its resolution. Keys **1–4** choose Classic, Glass, Satin and Choppy. **0** restores the flight. See [measurements](ROADMAP.md#0510--stillwater) and [build the demo](#assemble-the-stillwater-demo).

Play the seven-day rescue with `./build/tidelight --lagoon` or choose **Expeditions → Lagoon**. The western flats close on day three. The market and grove supply the prism and timber for the north passage. The east flats reopen on day five. Open the same level in **Tides → Waves** with `./build/tidelight --water-editor`. Use **Finish** to tune the reflection, **L** to change the time of day, then playtest the draft.

Run `./build/tidelight --pulse` for [Pulse](demo/PULSE.txt). Fly through Sunbreak at four render scales. **Space** pauses. **Tab** opens two 4× magnifiers. Drag to inspect the same detail before and after temporal AA. **V** shows moving objects. **1–4** select fixed scales. **A** selects Auto, **F** selects Fast and **0** restores the script. Try **F12** during a pan. See [frame timings](ROADMAP.md#0500--frame-pacing) and [assemble the kit](#assemble-the-pulse-demo).

Run `./build/tidelight --sunbreak` for [The high pass](demo/SUNBREAK.txt). **Space** pauses. Try **1–4** for different skies, **C** to clear the clouds, **V** to inspect sunlight transmission and **Tab** to compare fixed and contact-hardening shadows. **0** restores the automatic tour. Play with `--high-pass` or edit the sky with `--sky-editor`.

Run `./build/tidelight --breakers` for [a flight over the outer reef](demo/BREAKERS.txt). Press **Space** to pause, **1–4** to try the four seas, **Tab** to split the image, and **D** to change when water is drawn. **0** restores the automatic tour. Play with `--outer-reef` or open the wave editor with `--breakers-editor`.

Run `./build/tidelight --tides` to follow [two rescues on Saltglass](demo/TIDES.txt). **Tab** pulls back from the crew, **H** hides the overlay and **Space** pauses. Use `--saltglass` to play the expedition or `--tides-editor` to author its tide table.

Run `./build/tidelight --focus` for [Focus on Windward](demo/FOCUS.txt). **Space** freezes the sails or flag. Drag to inspect an edge in both magnifiers, **V** cycles magnification and **H** hides the overlay. **R** shows how much of the previous frame survives. **1** selects depth cutoff, **2** selects surface recovery and **3** restores weighted history. **Tab** switches the opaque camera path. Filter and camera changes made while paused take effect on resume. **0** restores the defaults. See the [measurements](ROADMAP.md#weighted-temporal-history) and [demo kit](#assemble-the-focus-demo).

Run `./build/tidelight --optics` for [Light on the causeway](demo/OPTICS.txt). Pause at six seconds with **Space**. Keys **1–5** adjust one source from Pinpoint to Wide. **Tab** toggles the split, **U** isolates the lamp, **H** hides the overlay and **0** restores the script. Start `./build/tidelight --optics-editor` to edit the same planted scene or `./build/tidelight --play assets/levels/causeway.isle` to sail it. See the [measurements](ROADMAP.md#lamp-optics-and-shadow-cost) and [demo kit](#assemble-the-optics-demo).

Run `./build/tidelight --lanterns` for [Lanterns](demo/LANTERNS.txt), an 18-second night flight over Windward. Watch the lamp draw count change at West light. Pause at the causeway with **Space**. **V** cycles between automatic, fixed, split and soft shadows. **U** isolates the nearest stationary lamp, **Tab** changes shadow caching, **0** restores the script and **H** hides the overlay. See the [timings](ROADMAP.md#moving-shadows-at-dusk) and [demo kit](#assemble-the-lanterns-demo).

Run `./build/tidelight --breeze` for an 18-second [motion study](demo/BREEZE.txt). Watch the draw count change as the windmill turns. Press **Space** to freeze the frame, **V** to cycle through color, split and vector views, **Tab** to switch grouping on the next frame and **0** to restore the script. **H** hides the captions. See the [measurements](ROADMAP.md#batched-motion-vectors) and [demo kit](#assemble-the-breeze-demo).

Run `./build/tidelight --windward` for a 24-second [planting tour](demo/WINDWARD.txt). **Tab** toggles transform reuse, **Space** pauses and **H** hides the counters. Try `./build/tidelight --garden` to edit the island yourself, or `./build/tidelight --play assets/levels/windward.isle` to play this bonus chart. See the [upload measurements](ROADMAP.md#instance-and-terrain-uploads) and [demo kit](#assemble-the-windward-demo).

Run `./build/tidelight --passage` for a 40-second voyage through [Bell Shoal](demo/PASSAGE.txt). The director sets five destinations. The in-game planner supplies every move and wait. **Tab** switches between the crew and the whole chart, **Space** pauses and **H** hides the captions. Run `./build/tidelight --bell` to play. See [course controls](#bell-shoal-and-course-planning), [measurements](ROADMAP.md#voyage-orders-and-route-planning) and the [demo kit](#assemble-the-passage-demo).

Run `./build/tidelight --chartwork` to build a lighthouse island in 18 seconds on a private copy of Glass Strait. **Space** pauses, **H** hides the overlay and **Tab** switches subsequent strokes between local updates and full chart scans. The counters hold the work of the last commit. Undo and redo scan the full chart. See the [controls](demo/CHARTWORK.txt), [measurements](ROADMAP.md#editing-terrain-in-motion) and [demo kit](#assemble-the-chartwork-demo).

Run `./build/tidelight --sunlight` for [Sunlight](demo/SUNLIGHT.txt). A moving divider shows fixed and contact-hardening shadows in the same frame. Press **Space** to pause, **Tab** to cycle through views, **V** to see shadow visibility and **H** to hide the controls. **0** restores the divider, **1** fills the frame with soft sunlight and **2** restores the fixed filter. See the [measurements](ROADMAP.md#directional-shadow-work) and [demo kit](#assemble-the-sunlight-demo).

Run `./build/tidelight --headlands` for [Headlands](demo/HEADLANDS.txt). The second lap repeats the camera path with packed terrain and per-cell culling. Press **Space** to pause and **Tab** to switch paths. Keys **1–3** isolate cells submitted to the camera, reflection and sun. **0** combines them, giving camera cells priority. **H** hides the panels. In a live game or editor, **F3** shows the packed vertex memory or the number of draws reusing shader and transform state. See the [measurements](ROADMAP.md#ordinary-frame-costs) and [demo kit](#assemble-the-headlands-demo).

Run `./build/tidelight --wayfinder` for [Wayfinder](demo/WAYFINDER.txt). Two laps visit the same three beacons. Compare the arrival counters at 0:01 and 0:10. On the second lap the engine prepares the next view while the pointer hovers over the chart. **Space** pauses, **H** hides the overlay and **Tab** switches preparation mode. See the [timings](ROADMAP.md#preparing-a-camera-cut) and [demo kit](#assemble-the-wayfinder-demo).

Run `./build/tidelight --strata` for [Strata](demo/STRATA.txt). The camera circles the western beacon as the sky darkens. Press **Space** to pause. Keys **1–5** show the scene, captured colors, normals, outgoing light and indirect light. Rotate a grid view with **,** and **.** and cut through its layers with **[** and **]**. **0** resumes automatic views. **Tab** switches between general and specialized shaders and forces a fresh lighting capture. **H** hides the panels. See the [measurements](ROADMAP.md#triangle-selection-for-indirect-lighting) and [Strata kit](#assemble-the-strata-demo).

Run `./build/tidelight --landfall` for [Landfall](demo/LANDFALL.txt). The camera flies from the western beacon to the eastern rocks and back, then repeats the trip with storage enabled. Compare material bindings on the first visits at 0:00 and 0:09. Then compare newly traced rays on the return at 0:06 and 0:15. Press **Tab** to toggle grouping and storage and **H** to hide the panels. See the [camera cut measurements](ROADMAP.md#first-visits-and-lighting-capture) and [Landfall kit](#assemble-the-landfall-demo).

Run `./build/tidelight --crossing` to watch [Glass Strait](demo/CROSSING.txt) on the game renderer. The camera follows the same path past the lighthouse twice, then visits the harbor as the lamps come on. Press **Tab** to switch how the next grid move is handled. **H** hides the counters. See the [lighting measurements](ROADMAP.md#moving-indirect-light) and the [Crossing kit](#assemble-the-crossing-demo).

The separate [Meridian renderer demo](demo/README.md) puts a perspective camera inside a flooded observatory. Fly through it, inspect individual passes, run a fixed 1080p benchmark or export the scene geometry for independent comparison. From this directory run `./compile --release -o build/meridian meridian.w`, then `./build/meridian`. Press **H** for controls.

Start [Rift](demo/README.md#rift) with `./build/meridian --rift` or press **8**. The flight opens in Alpenglow. Pause over the causeway with **Space**, press **P** to clear the valley mist and **I** to toggle contact shading. Press **U** for the original midday preset. **V** shows the terrain pages and **C** forces the root mesh. Toggle **J** to inspect temporal AA on the railings. Press **H** for counters, then **Z** to compare individual page calls with multi-draw. See the [flight measurements](ROADMAP.md#terrain-submission) for results.

Run `./build/meridian --eclipse` or press **0** for [Eclipse](demo/README.md#eclipse). A close orbit follows two glowing rings across a banded planet as the skylight changes. **X** steps through the velocity view and the transparency mask. Press **U** to compare temporal filtering on the moving light trails and **P** to toggle path reuse. Press **F6** to compare temporal filters during the orbit. **F7** pauses on a 25-sample reference. See the [image quality and timing results](ROADMAP.md#temporal-reconstruction).

Press **H**, then **F10** to cycle through scene resolutions, Auto and Fast. **J** toggles temporal AA at the current scale. The [Scale demo](#assemble-the-scale-demo) repeats two camera moves at three quality settings. Its [measurements](ROADMAP.md#frame-pacing-and-reconstruction) cover Eclipse and the Night Market editor.

In both clockwork rooms, press **H** for per-pass calls, then **F9** to switch between individual draws and multi-draw for streamed geometry. The [mesh measurements](ROADMAP.md#shared-buffers-for-streamed-meshes) compare those modes with the original independent meshes.

Launch [Orrery](demo/README.md#orrery) with `./build/meridian --orrery` or press **9**. Press **V** to reveal how the golden braid breaks into mesh clusters. **O** shuts the skylight, **Z** changes the reach of indirect light and **X** shows how the orbiting moons move across the image. Press **Space** to pause and **H** to see a map of the light paths updated by the last change. **F2** switches between affected paths and full retracing for the next roof change. **F5** compares probe visibility methods with long rays active. See the [release measurements](ROADMAP.md#local-changes-to-indirect-light).

Press **7** for [Silver](demo/README.md#silver), **Space** to freeze the light rig and **P** to remove the room reflection. **U** changes the silver finish. Press **6** for the [porcelain gallery](demo/README.md#the-porcelain-gallery) and **I** to toggle indirect light. The [offline comparison](demo/README.md#inspect-the-same-frame-with-different-settings) shows both applications at fixed camera positions. Switch off individual effects or split a frame down the middle to see what changes.

## Silk and Festival

Run `./build/meridian --silk` or press **F8**. Two standards share one mesh on the causeway. Press **X** to see how different parts of the cloth move, **O** to switch off the wind and **T** twice to inspect the normals. See the [motion measurements](ROADMAP.md#animated-materials).

Run `./build/tidelight --play demo/Festival.isle` for a five-day expedition separate from the campaign. The western sandbar floods on even days. Bring a crew home, trade for a second prism and light both beacons. The striped stall is just south of port. Leave enough actions for the return trip.

Open **Chart editor → Objects** and choose **Pennant**. The cloth follows the same wind animation in the placement preview and during play. The pole and cloth are picked at their rest positions. Texture packages work with the built-in motion. Enabling a reviewed custom fragment on this prop replaces its animated material.

## See lighting change during an edit

Run `./compile --release -o build/tidelight tidelight.w`, then `./build/tidelight --edits`. From an extracted macOS build run `Tidelight.app/Contents/MacOS/tidelight --edits`. This 18-second tour uses a private chart. It raises the square, adds and moves a windmill, plants a grove, digs a pond and undoes all six edits. The first operation raises the square twice.

The map at the upper left shows the light paths updated by the last change. Each square corresponds to a column of twelve probes. Dark squares received no updates. The brightest squares received at least 256. The percentage counts paths across all directions and heights.

The bottom of the screen holds the counts from the first rendered frame of each change. The numbers under the title separate new terrain triangles from ones copied when resizing a mesh. On wide screens you can see the triangles and draw calls submitted for local shadows. Each gold column represents one lamp. Its six squares represent the faces of its shadow map. The teal strip marks which of the 24 height layers had any voxels refreshed. The number above it counts individual surface voxels. Gray marks cached work. Light transport still runs each frame.

Press **Tab** to switch subsequent edits between local updates and rebuilding dirty chunks with a full lighting refresh. **Space** pauses, **H** hides the overlay, **F3** shows current frame statistics and **Esc** ends the study. The tour also accepts the graphics shortcuts listed below.

## Build files and releases

`bits/tungsten-tureal/build/` is disposable. After stopping any builds, tests and players using it, run `./clean` in this directory or remove the directory itself. The next native compile recreates the private compiler store, texture library and any required geometry. This also works when compiling the terrain, Orrery, glTF import or compressed texture checks separately.

| Directory | What survives `./clean` |
| --- | --- |
| `releases/VERSION/` | Versioned Mac app ZIPs, verified Linux archives, demo kit ZIPs, versioned tour recordings and SHA-256 files |
| `.deps/` | Checksum-verified third-party inputs for native compilation, packaging and the optional import tests. Removing these requires downloading them again. |
| `assets/`, `demo/`, `tests/`, `tools/` | Authored content, generator sources, shader examples, fixtures and manifests |
| `~/.tidelight/` | Saved games, local library, editor work, PNG bakes and exported charts. An explicit `TIDELIGHT_HOME` changes this location. |

Keep player data outside `build/`. The directory is also scratch space for benchmark logs, generated comparison frames, test profiles and intermediate reports. Save any custom output you want to keep elsewhere. Release files and dependency downloads are local and ignored by Git. The packaging tools save the current version from `Bitfile` and print the destination. Rebuilding a release of the same name replaces the local copy.

The geometry cookers and Mac packager remove their staging directories on exit. `./compile` requests a daily sweep of this bit's private store with a 1,024 MiB size target. Tungsten protects entries used in the last day, so active builds can exceed that target. Set `TUNGSTEN_CACHE_MAX_SIZE_MB` to choose a different store budget. Externally selected stores retain their own cleanup policy.

Run `./check-release` after packaging or cleaning. It verifies checksums in the current release directory. On macOS it unpacks each available Beacon or Loom kit in a temporary directory, verifies both signatures and opens the editor in an empty profile. Beacon compares 41 portable views and, in a Metal kit, 22 hardware views. Loom bakes a reference print and starts the exported chart. This check needs no build directory.

```sh
cd bits/tungsten-tureal
./clean
./compile --release -o build/tidelight tidelight.w
./compile --release -o build/meridian meridian.w
./build/tidelight --loom-editor
```

## Play from a checkout

The tested setup is Apple Silicon, the compiler from this checkout, pkg-config and raylib 6.2. The compiler must already be built. Run these commands from the checkout root.

```sh
cd bits/tungsten-tureal
./compile --release -o build/tidelight tidelight.w
./build/tidelight
./build/tidelight --editor
```

The compile wrapper supplies raylib's include directory and shared library, plus the native companion via `TUNGSTEN_C_INCLUDES`. It uses a private build store under `build/` unless one has been set. Changes to game logic require recompilation. Charts, models and shaders are ordinary files in `assets/`.

The first native compile needs Clang with C++17, `ar`, `curl`, `shasum` and access to GitHub. [native/build-textures](native/build-textures) fetches about 5 MiB of [Basis Universal v2.50](https://github.com/BinomialLLC/basis_universal/tree/9bebe16726b3a61c8c213eeee3b7cffb462ef34e), including the Zstandard decompressor. It checks each file against [the SHA-256 manifest](native/basis.sha256), then links a local static library. The sources and notices remain in `.deps/basis-src/` for offline rebuilds. The finished app needs no network access.

## Play with a controller

Connect a controller recognized by raylib. Release the sticks and buttons, then press **Menu** or **Start** to see the controls. Button names use the Xbox layout. The mouse and keyboard can take over immediately. Release the pad before switching back.

| Where | Controller input |
| --- | --- |
| Chart | **D-pad** moves one tile at a time relative to the camera. Hold to repeat. Press **A** to move or interact. |
| Camera | **LB / RB** rotate, **LT / RT** zoom out and in. The right stick pans. Press it to return to the crew. |
| Pointer | The left stick points freely at the map or any button. Press **A** to choose and **B** to go back. |
| Expedition | **X** surveys and **Y** ends the day. Press the left stick to open the atlas. |
| Course | **View / Select** opens the planner. Pin a destination with **A**, confirm one leg with **X** and close with **B**. |
| Editor | Press the left stick for the toolbox. Navigate with the **D-pad**, press **A** to select, then **B** to return to the grid. Hold **A** and move to paint. Releasing commits the gesture. Press **B** during a drag to cancel it. |
| Editing history | **X** undoes, **Y** redoes and **View / Select** playtests. Press **B** in the playtest to return. |
| Settings | **Up / Down** selects a row and **Left / Right** changes it. **X** toggles mute in Audio. |
| Replay | **X** pauses or resumes. **Left / Right** steps through orders. **LB / RB** jumps to the beginning or end. **B** exits. |
| Coastal tours | **A** pauses, **X** toggles the overlay, **Y** switches comparison mode and **B** exits. The guided Helm sequence runs automatically. |

Open `./build/tidelight --regatta-editor` to try the layout from Helm. Pick the first empty tile on the ridge, hold **A** and step eight tiles right. Release to add four windmills with spacing set to two. The mill at the end keeps its original rotation. Disconnecting during a stroke cancels it.

To reproduce the input tests and record Helm with FFmpeg, use a release build in this directory. The campaign test supplies normalized inputs through the game loop and skips travel time between orders. Physical controller mapping, latency and comfort still need hardware testing.

```sh
./compile --release -o build/gamepad tests/gamepad.w
./build/gamepad
./build/gamepad --panels
./build/gamepad --editor
./build/gamepad --campaign
tools/record-meridian --helm build/Helm.mp4 build/tidelight
```

## Get the fleet home

Light every tower, bring any stranded crews to safety and return to the flag at the harbor before the storm. You begin with one prism, one timber and eight action points (AP) per day. White dots mark reachable cells. Hover for a route and cost. Click to walk the entire route. The expedition visits and collects supplies at each step.

- Entering a grove costs two AP the first time and grants two timbers. High ground costs two AP. Other walkable terrain costs one.
- Explore the shaded coast to find the turquoise prism ruins. Each beacon consumes a prism on entry. A lit beacon reveals the surrounding terrain.
- Stand next to a shoal marked with a plus and click it to spend one timber and two AP on a crossing. Click the planks to travel across.
- Survey costs two AP and reveals a wider area. End the day to replenish actions. Ending the final day away from safety loses the expedition.

As your actions run out the sun sets. Your lantern and the harbor light come on at dusk. Each restored beacon sweeps a beam across the coast. Lighting follows the action counter, so you can take your time planning.

### The rescue coast

Press **M**, choose **Rescue**, then **Set sail** on Driftwood Key. Use **Survey** at the harbor to spot both rescue rings. Visit one ring and return home. Your traveling companion wears a blue jacket and a white cap. Passing through port on a longer route drops off a crew before the next pickup. You can escort one crew at a time.

On the Rescue charts, sandbars marked by striped posts open on odd days. Each step costs one AP. On even days the sea covers the sand. Click an adjacent flooded bar to build a permanent crossing for one timber and two AP, or wait for the next low tide. If the tide rises beneath you, the posts provide shelter. You can step onto neighboring dry land, build toward the next post or end the day. A regular shoal always needs a crossing.

Survey also marks the nearest undiscovered rescue camp beyond its normal radius, leaving the path through the fog for you to find. Splitwater and Last Lantern combine rescues with lighting the towers. The atlas shows the mission layout, deadline and best crossing for each island. Starting a new expedition replaces the current one, so save first.

### Crown Inlet

Choose **M → Crown → Set sail**. Light both towers, bring the northern crew home and return to the harbor by the end of day seven. The flats close for days three through five. During high water, bridge the shoal to the camp and trade a timber at the market for a second prism. The [30-order route](tests/crown.route) spends its last action at the harbor on day seven.

The first visit copies the three balloon models into your library. A save or campaign replay moved to a fresh profile can recover those files from the game. A custom chart still travels with its own library and optional solution.

### Sunbreak and the cloud editor

Choose **M → Sunbreak → Set sail**. Bring the western crew home on the first two days. High water closes the flats on day three. Trade your first timber for a prism in the market, then cut through the grove on the way to the eastern channel. You need two bridges and another prism from the ruins. Light all three beacons and make two trips back to the harbor with the crews. The [solution](tests/sunbreak.route) finishes on day seven with three actions left.

Press **T** in the editor and choose **Clouds**. Choose High haze, Cumulus, Front or Overcast and adjust any of five controls. Set speed to zero to hold the pattern still. **Clear** removes the cloud layer. Changes appear in the editor immediately without a terrain upload. They support undo, redo, saved charts, recovery, playtest and replay. The clouds affect lighting only. Tide tables still govern when the flats open.

### Breakers and the wave editor

Open **M → Breakers → Set sail**. Cross the north flats on day one. The next three days of high water close both routes to the harbor. Cut timber in the grove to bridge the shoal. Find the crew, light both towers and return through the southern channel on day five or six. The [24-order solution](tests/breakers.route) finishes on day six. The atlas and replay menu track this expedition separately.

In the editor, press **T** and choose **Waves**. Start with Lagoon, Trade winds, Squall or Glacier. Adjust the direction of travel, swell height, speed, foam or color. **Original** restores the old material and removes the wave record. Changes support undo, redo, recovery, save slots, playtests and replays. Click **Tides** to change the crossing schedule. Wave settings are visual and leave crossing dates alone.

The [wave shader](assets/shaders/swell.glsl) adds the slopes of four traveling waves to shade the surface and distort reflected light. It reduces short waves at a distance and damps the swell in shallows. The sea stays flat for geometry, navigation and picking. Changing a setting clears temporal history and updates material uniforms without a terrain upload.

### Saltglass and tide tables

Open **M → Saltglass → Set sail**. Two crews are stranded across the sandbars. Light both towers and return with one crew per trip. The bars open on days two and three, close for two days and open again for the final crossing. During high water, explore the northern ruins for the other prism. Keep timber for a bridge. The [verified route](tests/saltglass.route) finishes on the final action of day seven.

The tide indicator forecasts the next change. Course planning accounts for repeated closed days and the storm deadline. The planner can ask you to wait for water to recede. You still decide where to spend timber. A saved chart, expedition or replay carries its own pattern.

### Bell Shoal and course planning

Open **M → Bell Shoal → Set sail**. Light both towers, find the stranded crew and reach the harbor within seven days. The western flats lead to a second prism. In the east, choose between crossing the sand at low tide and spending timber on a permanent bridge.

Press **P** or **Plan** on any expedition or playtest. Click the terrain or a beacon marker to pin a destination. Choose **Harbor** to plot a return. The solid gold path shows today's move. Dashed teal segments show later days. Day flags mark where to wait. The inset on large maps also shows your route.

Press **Enter** or the highlighted button to approve **one** move or rest. A pin in fog only plots to a reachable charted cell close to your goal. Each discovery can change the forecast. Survey when the route stalls. The planner accounts for the storm deadline, action costs, tides and existing bridges. It leaves trade, construction and mission objectives to you. Press **Esc** or **P** to go back to ordinary orders. A save or replay contains confirmed commands and leaves out the preview.

### Night Market

Press **M**, choose **Market**, then **Set sail**. The harbor sits between three beacon islands. You have nine days to light all three towers, rescue one crew and get home. The sun never rises here. End the day to replenish actions and change the tide.

Stand beside a striped stall and click its pink marker. One timber and one AP buy one prism. A stall closes after one sale. The first trade is within reach of the harbor. Visit the grove to the west to restock timber before you cross the channel. Keep enough timber for bridges.

### Glass Strait

Choose **Strait** in the atlas for the 30-day expedition. Two passages circle the central harbor on an 80 × 72 chart. Restore four lights and bring both crews home. A grove and a prism lie just west of the harbor. Watch the tides on the return leg and budget timber for permanent crossings.

Large charts open close to your party. The north-up inset tracks the crew in gold and shows the camera footprint in white. Hidden land has a muted color. Tower positions are public. Prisms and crews appear as you discover them. Click or drag in the inset to move the camera, including during a replay or while editing. A click from the overview also zooms in. Press **F** to see the whole chart or **G** for the close follow camera. The editor shows every landmark and makes room for the report and material panels by hiding the inset.

With Enhanced graphics and indirect lighting active, hover over a distant island on the inset. The gold marker turns teal when the lighting grid is ready. You can click immediately, including while the counter advances. The renderer can use any prepared terrain chunks and falls back to the ordinary capture if the grid is incomplete. Moving off the chart cancels unfinished work. Try this in play with `./build/tidelight --play assets/levels/strait.isle` or open Glass Strait in the atlas and press **Tab** for the editor.

| Control | Action |
| --- | --- |
| WASD or right drag | Pan |
| Wheel, Q / E, F | Zoom, quarter turn, frame the entire chart |
| G | Follow the crew up close in play, playtest or replay. Press again for the overview. |
| Space | End day |
| M | Open or close the expedition atlas |
| N | Toggle the inset map on large charts |
| Escape | Guide, save, resume, choose an island, change graphics or sound, or quit |
| F2 | Cycle through four lighting views and close the inset |
| F3 / F4 | Toggle the frame profiler or switch between automatic and full detail |
| F12 / Shift+F12 | Open or close the frame timeline, or hold its samples while playing or editing. Hover over a column to inspect the frame |
| K with F3 open | Show or hide object motion when Enhanced and Temporal AA are on |
| Shift+U with F3 open | Show temporal history weights alongside the final image. Use Enhanced and Temporal AA. Press again to close. |
| Shift+K with F3 open | Compare the pixel under the pointer before and after temporal AA at 4×. Use Enhanced and Temporal AA at any render scale. Press again to return to the frame profiler. |
| U with F3 open | Inspect the active stationary lamp closest to the camera focus in plan view. Press again to restore normal lighting |
| F5 / F9 | Save or load a voyage or the selected editor slot |
| F6 | Recompile the land shader |
| F7 | Reload the default terrain textures |
| F8 | Mute or restore all game audio |
| F10 | Save the current view without the interface |
| F11 | Toggle borderless fullscreen |
| Tab | Switch between game and editor, or leave a playtest |

Following the crew slows the visible walk and allows closer zoom. Panning releases the camera. The cost of each order stays the same. The lightkeeper faces the direction of travel, and the lantern, light and marker follow the animated hand and head. Foreground scenery in the stock shader fades where it would hide the crew.

### Save a photograph

Press **F10** during a voyage, replay or edit, or click **Photo** beside the light controls in the editor. The image covers the entire viewport, including the area beneath the side panel. PNGs go to `~/.tidelight/photos/` or `$TIDELIGHT_HOME/photos/` with a unique filename for each exposure. The application prints the full path. The editor button is visible from 1060 pixels wide.

Enhanced mode settles the visible terrain, renders the main view 25 times at the same instant and combines the samples before bloom. Expect a pause while saving. Standard mode captures its normal rendering. The next frame restores the interactive sampling rate and starts a fresh temporal history. The editor chart, undo stack and graphics preferences are preserved.

### Compare the rendering modes

Open **Menu → Watch tour** from an expedition or launch `./build/tidelight --tour`. The tour uses private copies of Lantern Bay and Night Market. It starts with the default graphics settings, inherits your audio mix and discards its changes when it ends. A tour launched from the menu returns to that menu.

| Tour control | Action |
| --- | --- |
| Space | Freeze the camera, movement, daylight and water, or resume |
| V | Compare Standard and Enhanced on exactly the same shot |
| R / C / B | Switch reflections, contact shading or bloom in Enhanced |
| L | Toggle local shadows in the tour. Try pausing over Night Market at 0:24 |
| I | Toggle indirect light in Enhanced. Check the market stalls and tree trunks. |
| F2 | Inspect the surface grid and lighting while editing |
| F3 / F4 | Show frame intervals and rendering costs or switch detail levels |
| F12 / Shift+F12 | Open or close the frame timeline, or hold its samples while playing or editing. Hover over a column to inspect the frame |
| K with F3 open | Inspect moving objects while editing with Enhanced and Temporal AA on |
| H | Hide or restore the controls and gameplay overlay |
| Esc | Return early |

Open **Menu → Graphics** in a voyage or in the editor. Switch between **Enhanced** and **Standard** at the same camera position. Use the arrow keys or click the value buttons. **Back** saves your choices in the player directory as `graphics.cfg`. These settings stay local when exporting a chart or replay.

Enhanced uses the same film pipeline as Meridian. It draws a reflection of the coast at half size by default, shades creases from camera depth, softens high-contrast edges and adds bloom around bright lights. Try the lighthouse on the east shore of Lantern Bay at night. In the editor, press **L** twice before opening Graphics. Switch off individual effects to see their contributions. Standard draws directly to the window. Both modes support 512, 1024, 2048 and 4096 pixel sun shadow maps. **Lamp shadows** offers Off, 64, 128 and 256 pixels per cube face. The default is 128. Try the market stalls at night. Watch the stripes of light on the ground behind a wall as you move a light. The same setting affects the keeper's lantern, harbor lamp, sweeping beacons and light falling on the sea.

The game's materials emit display RGB. The Enhanced pass preserves this convention and compresses highlights, so a flat custom shader can show different pixel values across modes. Only the stock terrain shader understands Tidelight's vertex animation tags and mirror clipping. Reflections use a single flat sea plane. Contact shading uses only visible depth and can show grain along thin edges.

**Indirect light** is available under Enhanced in play, editing and playtest. The grid spans 24 × 6 × 24 tiles. Small islands keep a fixed grid. On wider charts the grid follows the camera in four-tile increments, and the effect fades outside the grid. Set **Light bounces** to 1–4 when indirect lighting is active. **Skylight** adds sky illumination, longer rays and visibility checks to the indirect pass. **Temporal AA** works independently in Enhanced and tracks moving objects. **Render scale** changes the cost of the scene independently of the text, cursor and editor picking. Choose 100% (default), 83%, 75%, 67%, 50% or Auto. At reduced resolution, enable Temporal AA for reconstruction, or leave it off for spatial scaling. The F3 profiler shows the actual percentage. Photos always use full resolution.

**Soft sunlight** uses the distance between the caster and receiver to soften the far end of shadows. This costs additional shadow samples. The enhanced renderer applies it to land, water and reflected views. The fixed filter remains the default. The engine exposes the tangent of the apparent solar half-angle as `scene.sun_radius` (0 disables it, Tidelight uses 0.065). Stock shaders use `scene.sun_boundary` as the first raster column for the soft filter, normally zero. Channel view 8 displays direct sun visibility.

**Soft lamp shadows** applies a contact-hardening filter to point and spot lights. Enable Enhanced rendering and a nonzero lamp shadow resolution first. This option defaults to off, including for existing profiles. The editor's **L** shortcut cycles the light preview. At night press **F3** and **U** to inspect a single stationary lamp. The inspector uses a dim background to retain surface detail, suppresses beacon shafts and leaves the authored chart alone. **U** and **K** close each other's views. Photographs keep normal lighting. On taller windows F3 also shows lamp draws and atlas copies.

Back saves VIDEO7 locally. VIDEO1 through VIDEO6 use fixed sun filtering. VIDEO1 through VIDEO5 use 100%. VIDEO1 through VIDEO4 start with Skylight off. VIDEO1 through VIDEO3 load with one bounce and temporal AA off. VIDEO1 and VIDEO2 also default to indirect light on.

To record the 40-second tour of Lantern Bay and Night Market, install FFmpeg with libx264 and run the following from the bit directory.

```sh
./compile --release -o build/tidelight tidelight.w
tools/record-meridian --tidelight
```

The tour opens with two movement orders, brush previews, terrain edits and a sweep from day to night. At 0:23 it flies over Night Market, trades for a prism, collects timber and changes the color and aim of a light in the editor. The scripted camera and accelerated sky use the game renderer. Each 1440 × 900 frame receives two 60 Hz simulation ticks and 1,600 stereo sample frames from the game mixer. The resulting `build/Tidelight.mp4` plays at 30 fps regardless of rendering speed. Use the in-game profiler for performance measurements.

To verify a packaged build, pass an output filename and the extracted executable after `--tidelight`. For example, from the bit directory run `tools/record-meridian --tidelight build/installed.mp4 /path/to/Tidelight.app/Contents/MacOS/tidelight`.

To join both applications' recordings into a 70-second chaptered movie, first record Meridian with `tools/record-meridian` and Tidelight with `tools/record-meridian --tidelight`. Then run `ruby tools/showreel.rb`. The result is `build/Tureal.mp4`. The script also accepts three paths in order for the two movies and the output. It keeps the original timing, fits the game into the 1080p frame with side margins and adjusts the mix levels between chapters.

To include the porcelain gallery and the editor study, also run `tools/record-meridian --gallery` and `tools/record-meridian --edits`. Then run `ruby tools/showreel.rb --extended`. This writes `build/Tureal-extended.mp4` with 14 chapters, 3,000 frames and 100 seconds of stereo audio. The optional paths after `--extended` are Meridian, Tidelight, Gallery, Edits and the output movie, in that order.

### Assemble a local demo for macOS

To open with the Silver study, also run `tools/record-meridian --silver` and join all five clips with `ruby tools/showreel.rb --showcase`. The optional path order is Meridian, Tidelight, Gallery, Edits, Silver, then output. The default movie is `build/Tureal-showcase.mp4` with 19 chapters and 3,450 frames at 30 fps.

For the six-clip reel, record `tools/record-meridian --rift` too. Run `ruby tools/showreel.rb --rift` for a 145-second movie with 27 chapters in `build/Tureal-rift.mp4`. Optional paths go in the order Meridian, Tidelight, Gallery, Edits, Silver, Rift, then output. Rift plays first.

For the seven-clip demo, add `tools/record-meridian --orrery`, then run `ruby tools/showreel.rb --orrery`. The output is `build/Tureal-orrery.mp4` with 37 chapters, 5,250 frames and 175 seconds of stereo audio. Optional paths go in the order Meridian, Tidelight, Gallery, Edits, Silver, Rift, Orrery, then output. Orrery plays first.

Run `ruby tools/demo-kit.rb build/meridian-shots` with the folder containing Meridian's `baseline.png` and `alpenglow.png`. It reads the version from `Bitfile` and finds versioned app ZIPs and recordings in `build/` or `releases/VERSION/`. In `build/`, provide `Tureal-VERSION.html`, the 175-second reel as `Tureal-VERSION.mp4`, `Meridian-VERSION.glb` and the five reports `{Orrery,Rift,Silver,Edits,Harbor}-VERSION-benchmark.txt` from `meridian --benchmark-orrery`, `meridian --benchmark-rift`, `meridian --benchmark-silver`, `edits_bench` and `market_bench`. Use outputs from the same release. The tool checks app signatures and versions, makes a 540p chaptered preview and saves `releases/VERSION/Tureal-VERSION-Demo-macOS.zip`. Extract the folder before opening [START.txt](demo/START.txt). Six launchers open Eclipse, Orrery, Rift, Silver, the chart editor and the private lighting tour directly.

For an optional paired timing report, run the following commands with two extracted Mac applications. Each of the two sets contains three pairs of flights. The starting release alternates. Keep the machine on the same power profile and avoid other GPU work. The report shows both sets, including slow frames. See the [profiling procedure](ROADMAP.md#terrain-submission).

```sh
ruby tools/benchmark-rift.rb /path/to/previous/Meridian.app /path/to/current/Meridian.app
ruby tools/rift-report.rb build/meridian-shots
```

The shorter profile kit includes both apps, launchers, Rift and Edits recordings, frame times, GLB, stills and benchmark logs. Use the same version for the apps, recordings and data. Start with the two versioned ZIPs from the packaging step and the paired flight logs above. Set `M` and `G` to the extracted Meridian and Tidelight executables. Set `PRIOR` to the previous release's Rift capture directory. Use a fresh output directory for `check-meridian`.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/verified-$version
r=build/Rift-$version
./check-meridian "$M" "$shots" >build/check-meridian.log
cp "$shots/study.glb" "build/Meridian-$version.glb"
../../bin/tungsten tests/rift_pixels.w "$shots" "$PRIOR" >"$r-pixels.txt"
for test in terrain_bench edits_bench rift_profile patches pages rift_batches; do
  ./compile --release -o "build/$test" "tests/$test.w"
done
build/terrain_bench >"build/Terrain-$version-benchmark.txt"
build/edits_bench >"build/Edits-$version-benchmark.txt"
build/rift_profile >"$r-profile.txt"
for test in patches pages rift_batches; do
  "build/$test" >>"$r-profile.txt"
done
grep 'buffer bytes' build/check-meridian.log >>"$r-profile.txt"
tools/record-meridian --rift "$r.mp4" "$M"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
ruby tools/rift-report.rb "$shots"
ruby tools/demo-kit.rb --profile "$shots"
```

### Assemble the lighting demo

The [lighting kit](demo/LIGHTING.txt) includes both apps and launchers, the Orrery and Edits recordings, a five-view offline comparison, geometry, stills, correctness checks and timings. As above, supply the two versioned ZIPs, point `M` and `G` at their extracted executables, and use a fresh directory for the captures. Keep the GPU free for the three trials of each test. The [results](ROADMAP.md#local-changes-to-indirect-light) distinguish changes every frame from spaced changes with the camera in motion.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/lighting-shots-$version
out=build/Lighting-$version
./check-meridian "$M" "$shots"
cp "$shots/study.glb" "build/Meridian-$version.glb"
for test in visibility irradiance edit_lighting probe_pixels path_bench shutter_bench; do
  ./compile --release -o "build/$test" "tests/$test.w"
done
{
  build/visibility
  build/irradiance
  build/edit_lighting
  build/probe_pixels "$shots" "$out-difference.png"
} >"$out-checks.txt"
{
  for run in 1 2 3; do build/path_bench; done
  for run in 1 2 3; do build/shutter_bench; done
} >"$out-benchmark.txt"
ruby tools/lighting-report.rb "$shots" "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --orrery "build/Orrery-$version.mp4" "$M"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
ruby tools/demo-kit.rb --lighting "$shots"
```

### Assemble the temporal AA demo

The [temporal kit](demo/TEMPORAL.txt) includes both applications, the moving camera comparison, editor recording, [offline viewer](tools/temporal-report.rb), Night Market photo and raw measurements. As above, supply both versioned application archives, set `M` and `G` to their extracted executable paths and choose a fresh output directory. Run `TUREAL_KEEP_CHECK=1 ./check-package "releases/$version/Tidelight-$version-macOS.zip"` and set `FRAMES` to the `frames` subdirectory of the printed path. Run the tests serially and keep the GPU free for the timing trials.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/temporal-shots-$version
out=build/Temporal-$version
./check-meridian "$M" "$shots"
cp "$shots/study.glb" "build/Meridian-$version.glb"
cp "$FRAMES/postcard.png" "build/Postcard-$version.png"
for test in reconstruction temporal photos eclipse_bench market_temporal rift_temporal; do
  ./compile --release -o "build/$test" "tests/$test.w"
done
{
  build/reconstruction
  build/temporal
  build/photos
} >"$out-checks.txt"
{
  build/eclipse_bench --full
  build/market_temporal
  build/rift_temporal
  for run in 1 2 3; do build/eclipse_bench --time; done
} >"$out-benchmark.txt"
ruby tools/temporal-report.rb "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --orrery "build/Orrery-$version.mp4" "$M"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
ruby tools/demo-kit.rb --temporal "$shots"
```

### Assemble the Beacon demo

For a checkout where the installed compiler predates the BigInt comparison changes, see the [tested local build recipe](ROADMAP.md#rebuilding-with-the-december-16-checkout). The packaged apps run independently.

Use a Mac with the [native prerequisites](#play-from-a-checkout), Ruby and FFmpeg with libx264 and AAC. The recorder sends frames directly to the encoder. The demo kit includes both apps, launchers, the stereo film and lossless reference frames captured with the packaged programs.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
./package-macos --meridian
./package-macos
tools/record-meridian --beacon "build/Beacon-$version.mp4"
ruby tools/demo-kit.rb --beacon
./check-release
```

Unzip `releases/VERSION/Tureal-VERSION-Beacon-macOS.zip` and open `Beacon.command`.

For a [native Metal profile](ROADMAP.md#beacon-0810), open `Profile Beacon.command` in the kit or run `./build/meridian --benchmark-beacon`. Use `Profile Valley.command` or `--benchmark-valley` for the wider route. Both use a hidden window with presentation and event polling. After 30 warm-up frames they render 1,800 poses. Add `--sustain` for three consecutive circuits or `--opening` for the first 300 poses. Every frame must trace 1920 × 1080 at one sample per pixel with reference shading, motion, fog and caustics. Both benchmarks require an audio device and fail if the stereo callback consumes no samples or underruns during measurement. The report separates GPU time, host intervals, CPU waits, swap requests and returns, and mixing time. It cannot measure physical display timing. Set `TUREAL_SERIAL_TRANSPORT=1` to compare sequential fog and caustics with the same camera shading and shadow batching.

Open `Profile Close-Up.command` or run `./build/meridian --benchmark-beacon --close-up` to sample the last five seconds and first five seconds around the loop. `Profile Sustained.command` runs three complete Beacon circuits. Set `TUREAL_INLINE_SHADOWS=1` on a flight benchmark to compare the inline reference path. Set `TUREAL_QUIET_PROFILE=1` to silence only the benchmark monitor. The device callback counts nonzero stereo frames before silencing the output.

Once the opening title clears, the native, unobstructed Metal flight writes into a drawable and presents the completed frame directly. It reserves about 0.52 ms for presentation and input. Opening the controls, pausing or changing scale brings back OpenGL composition. Set `TUREAL_GL_PRESENT=1` to compare the full flight through OpenGL. With the shader comparison binary below, run `TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --drawable` to check ten captures across both paths.

The OpenGL compositor normally requests a swap 6.25 ms ahead of its 60 Hz deadline. If a slow trace has consumed the reserve, it gives the driver at least 5 ms to return while the GPU works on the next image. A full period lost restarts the clock. `TUREAL_078_PACING=1` restores the previous deadlines for timing comparisons. `TUREAL_FRAME_LOG=1` appends the individual wall-clock, GPU, wait, mixing, presentation and queue samples after playback. The timing columns overlap. Draw excludes the explicit Metal wait, and presentation includes input polling. Host intervals over 18.5 ms and 33.33 ms are counted separately. A late host interval with the GPU in budget can still reflect contention or work on a different submission.

For a shader comparison, compile `./compile --release -o build/metal_flight tests/metal_flight.w`. Run `TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --bench --native --one` for the opening or replace `--one` with `--sustain` for the circuit. Add `--reference` to trace secondary lighting in full. Replace `--native` with `--auto` for adaptive resolution. Use `--bench --steps` to measure 20 changes between 60% and 70%. Run `build/metal_flight --compare` for eight pairs of native images and exact restoration checks.

Run `build/metal_flight --overflow` to compare inline shadows, queues of one and 65 rays, and the default queue. Run `tools/check-metal-reference` to compare both reference pipelines at the same eight poses using a shared acceleration structure for each pair. This keeps the surface selection fixed when two pieces of glass intersect at equal depth. It checks the actual shader and sample count, verifies exact restoration after switching to live shading, and decodes differing captures with ffmpeg. The check allows only sparse rounding differences of one level in 8-bit RGB. It removes its temporary binary and captures on exit.

Use `tools/compare-metal PLAYER [BASELINE_PLAYER]` with the paths to two release Meridian executables to compare identical 600-pose close-ups. With one player it compares sequential general lighting against the default. The order is control, default, default, control. It averages the two GPU differences at each pose before reporting the median, then counts how many poses saved at least 5 ms. `TUREAL_FRAME_LOG=1` includes all 2,400 timings. `TUREAL_QUIET_PROFILE=1` keeps the audio device and score active while silencing the monitor.

Run `tools/bench-beacon --rays` to measure updating bounds against rebuilding the entire acceleration structure while five moons orbit. Run `tools/bench-beacon --pace` for four alternating pairs of 1080p flights in a hidden window with swap and event polling. The report includes frame intervals, time between swap returns, animation-step error and CPU time spent updating the ray index.

Run `tools/bench-beacon --optics` to compare four depth peels with weighted blended transparency on the same moving lenses, twelve bands and caustic receiver. Compare the median and p95 intervals, late frames and extra HDR copy pixels. Add `--window` to include swap and pacing.

Run `tools/bench-beacon --glass` for four alternating trials each of full-frame and cropped glass at 1920 × 1080. The offscreen comparison fixes the streaming workload. Add `--window` to use live upload deadlines, swap and the 60 Hz limiter.

Run `tools/bench-beacon --transmission` to compare cutout silk and transparent damask with partial and full sun updates. Use `--window` to include the Mac limiter and swap. The report separates frame intervals, animation error and the remaining difference between elapsed and simulated time.

Run `tools/bench-beacon --coverage` to compare CPU and GPU coverage for solid silk, then the GPU cutout material. The [isolated benchmark](tests/air_coverage_profile.w) compares one, sixteen and sixty-four placements of the animated Khronos Fox. Compile with `./compile --release -o build/cover_profile tests/air_coverage_profile.w` and run `build/cover_profile`. The compiler wrapper fetches and verifies the optional import fixtures. The timings separate submission from GPU completion.

Run `tools/bench-beacon --angular` to compare six rays, 26 narrow rays and 26 directions with wider footprints. Run `tools/bench-beacon --cloth` to compare all light faces against selective updates. Each runs four trials per setting in alternating order, prints measurements and removes its temporary player. Include `--window` on Mac for the 60 Hz limiter, swap, event polling and GPU backlog. With no mode the tool compares streaming caches. Use `--fast` to isolate the page deadline at six times normal speed.

For a single flight, compile `./compile --release -o build/air_pacing tests/air_pacing.w` and run `build/air_pacing`. Add `--cloth` or `--shutter` for continuously moving geometry. Use `TUREAL_WINDOWED_CAPTURE=1 build/air_pacing` for the windowed path.

For synchronized lighting measurements compile `./compile --release -o build/air_profile tests/air_profile.w` and run `build/air_profile --world --dense --follow`. Omit `--follow` for the fixed grid. The focused GPU checks include `tests/world_air.w`, `tests/air_occluders.w`, `tests/beacon.w`, `tests/skin.w` and `tests/deformation.w`. Run `./check-imports` to exercise animated GLBs in both the inspector and the fog volume.

### Assemble the Loom demo

Use the versioned Mac archives and set `G` to the packaged Tidelight executable. Run the timings on an idle machine. The editor check writes an export with a winning solution. The packaging tool independently renders the same frame with the archived app and compares the PNG with the portable material.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
resources="$(dirname "$G")/../Resources/assets"
./compile --release -o build/loom tests/loom.w
build/loom >build/loom.log
chart=$(sed -n 's/^Chart //p' build/loom.log)
tools/record-meridian --loom "build/Loom-$version.mp4" "$G"
tools/bench-loom "$resources" >build/loom-flight.log
tools/bench-embark "$resources" >build/visits.log
flight=$(sed -n 's/^Logs in //p' build/loom-flight.log)
visits=$(sed -n 's/^Logs in //p' build/visits.log)
ruby tools/demo-kit.rb --loom "$chart" "$flight" "$visits"
(cd build && shasum -a 256 -c "Tureal-$version-Loom-macOS.zip.sha256")
```

To compare launch costs across releases with shared textures enabled in both, append `--compare path/to/previous/profile path/to/previous/assets` to the `tools/bench-embark` invocation. Keep the previous release's `tests/embark_profile.w` executable and its cooked assets together. Without those arguments the tool compares shared and private storage in the current release.

### Assemble the Skylark demo

Start with both versioned Mac archives. Set `G` to the packaged Tidelight executable. The native test transfers a save to a fresh profile, checks editor history and exports a playable chart with a verified solution. Run the texture benchmark with the GPU idle.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
./compile --release -o build/skylark tests/skylark.w
build/skylark >build/skylark.log
chart=$(sed -n 's/^Chart //p' build/skylark.log)
tools/record-meridian --skylark "build/Skylark-$version.mp4" "$G"
tools/bench-maps >build/maps.log
maps=$(sed -n 's/^Logs in //p' build/maps.log)
tools/bench-skylark >build/flight.log
flight=$(sed -n 's/^Logs in //p' build/flight.log)
tools/bench-embark "$(dirname "$G")/../Resources/assets" >build/visits.log
visits=$(sed -n 's/^Logs in //p' build/visits.log)
ruby tools/demo-kit.rb --skylark "$chart" "$maps" "$flight" "$visits"
(cd build && shasum -a 256 -c "Tureal-$version-Skylark-macOS.zip.sha256")
```

To compare frame times across two builds, pass the earlier flight profile executable as the argument to `tools/bench-skylark`. It alternates the run order and verifies the transition frames. The logs include both simulation ticks, rendering and a GPU completion wait. The first frame and the two switches stay in the distribution.

The original balloon, atlas, chart and both alternate models can be rebuilt from the bit directory. The chart generator checks that the route wins before writing the level.

```sh
work=$(mktemp -d "$PWD/build/crown.XXXXXXXX")
../../bin/tungsten --release -o "$work/make-skylark" tools/skylark.w
../../bin/tungsten --release -o "$work/make-crown" tools/crown.w
"$work/make-skylark" "$work/skylark.glb"
"$work/make-crown" "$work/skylark.glb" "$work/pack"
cmp "$work/pack/crown.isle" assets/levels/crown.isle
diff -rq "$work/pack/library" assets/levels/library
```

### Assemble the Shipwright demo

Start with the two versioned Mac archives. Set `G` to the packaged Tidelight executable. The native editor test creates the chart and verifies a winning solution in a second library. Run the two benchmarks separately so they have the GPU to themselves.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
./compile --release -o build/shipwright tests/shipwright.w
build/shipwright >build/shipwright.log
chart=$(sed -n 's/^Chart //p' build/shipwright.log)
tools/record-meridian --shipwright "build/Shipwright-$version.mp4" "$G"
tools/bench-layout --reduce 25 assets/models/flagship.obj >build/generated.log
tools/bench-layout assets/models/flagship.obj assets/models/cutter.obj >build/authored.log
generated=$(sed -n 's/^Images and logs in //p' build/generated.log)
authored=$(sed -n 's/^Images and logs in //p' build/authored.log)
ruby tools/demo-kit.rb --shipwright "$chart" "$generated" "$authored"
(cd build && shasum -a 256 -c "Tureal-$version-Shipwright-macOS.zip.sha256")
```

### Assemble the Flotilla demo

Start with the two versioned Mac archives and set `G` to the packaged Tidelight executable. The native test exports the playable chart and a verified winning replay. Each tool prints a new output directory. Run the benchmarks one at a time.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
./compile --release -o build/flotilla tests/flotilla.w
build/flotilla >build/flotilla.log
chart=$(sed -n 's/^Chart //p' build/flotilla.log)
tools/record-meridian --flotilla "build/Flotilla-$version.mp4" "$G"
tools/bench-discovery >build/discovery.log
tools/bench-layout >build/subdivision.log
tools/bench-layout assets/models/flagship.obj assets/models/cutter.obj >build/fleet.log
discovery=$(sed -n 's/^Logs in //p' build/discovery.log)
layouts=$(sed -n 's/^Images and logs in //p' build/subdivision.log)
fleet=$(sed -n 's/^Images and logs in //p' build/fleet.log)
ruby tools/demo-kit.rb --flotilla "$chart" "$discovery" "$layouts" "$fleet"
(cd build && shasum -a 256 -c "Tureal-$version-Flotilla-macOS.zip.sha256")
```

To regenerate the close-up cutter, compile [tools/cutter.w](tools/cutter.w) and run the result with `--flagship assets/models/flagship.obj`. It shares the original cutter's palette, units and pivot.

### Assemble the Helm demo

Use the checked versioned Mac archives for both apps. Set `G` and `M` to the extracted Tidelight and Meridian executables. Run these commands in the bit directory. The kit includes the two apps, launchers, both films, the [guide](demo/HELM.txt), the timing samples and six matched layout images. To include a before-and-after comparison, give `tools/bench-history` a previous run folder as its only argument.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
tools/record-meridian --helm "build/Helm-$version.mp4" "$G"
tools/record-meridian --constellation "build/Constellation-$version.mp4" "$M"
tools/bench-history >build/helm-history.log
tools/bench-layout >build/helm-layout.log
history=$(sed -n 's/^Logs in //p' build/helm-history.log)
layouts=$(sed -n 's/^Images and logs in //p' build/helm-layout.log)
ruby tools/demo-kit.rb --helm "$history" "$layouts"
(cd build && shasum -a 256 -c "Tureal-$version-Helm-macOS.zip.sha256")
```

To evaluate your own pair, run `tools/bench-layout full.obj small.obj` with two static OBJ, glTF or GLB files in matching coordinates. Keep their textures and material files beside them. Inspect the full and alternate images in the printed directory. The test saves and reloads a private chart, compares the two F4 settings at a 48-pixel cutoff, checks that zooming restores the full model and cancels the layout. Identical input files run a control without an assignment. The default test subdivides the cutter's faces three times, preserving the palette and normals, then uses the original mesh as the alternate.

### Assemble the Regatta demo

Use the versioned Mac archives from the packaging steps above. Set `G` to the extracted Tidelight executable and `M` to Meridian. Run from the bit directory on an idle GPU. The test exports the exact finished level with a verified solution. The kit includes both apps, the chart and solution, an 18-second recording, launchers and the paired frame logs.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
out=build/Regatta-$version
tools/bench-district >"$out-profile.log"
study=$(sed -n 's/^Logs in //p' "$out-profile.log")
./compile --release -o build/regatta tests/regatta.w
./build/regatta >"$out-checks.txt"
chart=$(sed -n 's/^Export //p' "$out-checks.txt")
./check-package "releases/$version/Tidelight-$version-macOS.zip" "$chart/chart.isle" >>"$out-checks.txt"
./check-meridian "$M" >>"$out-checks.txt"
tools/record-meridian --regatta "$out.mp4" "$G"
ruby tools/demo-kit.rb --regatta "$study" "$chart"
(cd build && shasum -a 256 -c "Tureal-$version-Regatta-macOS.zip.sha256")
```

### Assemble the Constellation demo

Use the versioned Mac archives from the packaging steps above and set `M` to the extracted Meridian executable. Run from this bit directory on an idle GPU. The [study](tools/bench-indices) separates GPU readback, stage timings and the eight complete flights. The kit includes both applications, a playable chart, launchers, the film, measurements and reference files. The assembler checks both signatures and versions, decodes the film and compares five frames against independent captures.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
out=build/Constellation-$version
tools/bench-indices >"$out-profile.log"
study=$(sed -n 's/^Logs in //p' "$out-profile.log")
./compile --release -o build/constellation tests/constellation.w
./build/constellation >"$out-checks.txt"
./check-meridian "$M" >>"$out-checks.txt"
tools/record-meridian --constellation "$out.mp4" "$M"
ruby tools/demo-kit.rb --constellation "$study"
(cd build && shasum -a 256 -c "Tureal-$version-Constellation-macOS.zip.sha256")
```

### Assemble the Stillwater demo

Set `G` and `M` to the executables in the extracted Tidelight and Meridian apps. Run these commands in the bit directory after checking both archives. The [study](tools/bench-stillwater) compiles its own release tests and runs offscreen. It needs GPU access. The paired runs measure the Saltglass route. Four additional views measure reflection quality on Stillwater.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/stillwater-shots-$version
out=build/Stillwater-$version
export TUREAL_BENCH_MACHINE="$(uname -m), macOS $(sw_vers -productVersion)"
tools/bench-stillwater >"$out-checks.txt" 2>&1
./check-meridian "$M" "$shots" >>"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
tools/record-meridian --stillwater "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --stillwater "$shots"
```

### Assemble the Pulse demo

Use the verified Mac archives for this version. Set `G` and `M` to their extracted game and Meridian executables. Run from this directory. The [benchmark](tools/bench-pulse) opens a series of temporary windows. Keep the display awake and leave each window at its initial size.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/pulse-shots-$version
out=build/Pulse-$version
export TUREAL_BENCH_MACHINE="$(uname -m), macOS $(sw_vers -productVersion)"
tools/bench-pulse >"$out-checks.txt" 2>&1
./check-meridian "$M" "$shots" >>"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
tools/record-meridian --pulse "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --pulse "$shots"
```

### Assemble the Sunbreak demo

Use the verified Mac archives for this version. Set `G` and `M` to their extracted game and Meridian executables. Run from this directory. The [benchmark](tools/bench-sunbreak) opens two temporary windows. Keep the display awake and leave each window at its initial size.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/sunbreak-shots-$version
out=build/Sunbreak-$version
export TUREAL_BENCH_MACHINE="$(uname -m), macOS $(sw_vers -productVersion)"
tools/bench-sunbreak >"$out-checks.txt" 2>&1
./check-meridian "$M" "$shots" >>"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
tools/record-meridian --sunbreak "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --sunbreak "$shots"
```

The standalone report offers six views, a magnifier, filtered shadow costs, camera and frame timings and both orders of execution. The [benchmark](tests/backdrop.w) uses a separate Saltglass voyage so geometry, simulation ticks and camera positions match throughout. See the [measurements](ROADMAP.md#sun-shadow-filtering).

To add cloud shadows to a Tureal scene, set `scene.clouds` to a [CloudLayer](lib/cloud_layer.w). Supply altitude, cell span, horizontal velocity in X and Z, coverage and maximum opacity. The first four values use world units and seconds. The last two range from 0 to 1. Assign `nil` to clear the layer. A horizontal projection intersects the sun ray at the layer altitude. The density pattern repeats after 128 cells. Channel 9 shows transmission on the stock land and water materials. Call `scene.depth` with the simulation time before rendering each view family. The film and scene render methods do this automatically.

[Cloud lighting](assets/shaders/clouds.glsl) affects direct sunlight on terrain and water, reflected surfaces and sunlight injected into the diffuse transport grid. It leaves local lamps, emitted light, ambient sky terms and stored geometry intact. The layer only casts shadows. It has no visible cloud volume or atmospheric scattering.

The [sun filter](assets/shaders/sun.glsl) checks a four-texel area once when it lies inside the depth map. At the edge it checks each neighbor for coverage. Each texel keeps its own receiver-plane correction. The reference build defines `TUREAL_CHECK_EACH_TEXEL` in the shader for a per-cell comparison.

### Assemble the Breakers demo

Use the verified Mac archives for this version. Set `G` and `M` to their extracted game and Meridian executables. Run from this directory. The [benchmark](tools/bench-breakers) opens two temporary windows. Keep the display awake and leave each window at its initial size.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/breakers-shots-$version
out=build/Breakers-$version
export TUREAL_BENCH_MACHINE="$(uname -m), macOS $(sw_vers -productVersion)"
tools/bench-breakers >"$out-checks.txt" 2>&1
./check-meridian "$M" "$shots" >>"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
tools/record-meridian --breakers "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --breakers "$shots"
```

This kit includes the chart, tour, player, editor, three stereo movies and a standalone report with six magnifiable images. The [paired benchmark](tests/backdrop.w) measures five Saltglass clips with a common camera path. Readbacks and synchronous depth counts run separately from performance tests. The final comparison measures Squall against the original sea. See [measurements and limitations](ROADMAP.md#saltglass-camera-cost).

To defer a single-layer opaque background, set `scene.backdrop` to the first visible node and `scene.late_backdrop = true`. The main camera draws it after the other opaque surfaces and before transparency. This preserves coplanar foreground pixels. Leave the switch off for layered geometry and blended materials. The mirror, probe and shadow passes retain their original order. For diagnostics, set `scene.measure_backdrop` before rendering and read `scene.backdrop_samples` afterward. A result of -1 means no measurement. The counter waits for the GPU and counts passed depth samples. Normal play leaves it off.

### Assemble the Tides demo

Use the verified Mac archives for this version. Set `G` and `M` to their extracted game and Meridian executables. Run from this directory. The [benchmark](tools/bench-tides) opens three temporary windows. Keep the display awake and leave each window at its initial size.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/tides-shots-$version
out=build/Tides-$version
export TUREAL_BENCH_MACHINE="$(uname -m), macOS $(sw_vers -productVersion)"
tools/bench-tides >"$out-checks.txt" 2>&1
./check-meridian "$M" "$shots" >>"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
tools/record-meridian --tides "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --tides "$shots"
```

The game uses [an 8 MiB reserve](game/tide_cache.w) for the inactive ground mesh of each affected sector and detail level. It builds the other tide once and swaps uploads as long as the terrain is unchanged. The reserve counts vertex and shadow index storage. The existing CPU mirror budget applies separately. `coast.tides.resize(0)` evicts the reserve and disables it. See the [profile and limits](ROADMAP.md#resizing-streamed-terrain).

For a static non-pickable mesh with complete segment bounds, use `mesh.retain_segment(source, index)` as usual and finish the edit with `mesh.branch(source, empty_slot, mirror_limit)`. The source remains intact. With an empty draft, `mesh.exchange(first, second)` swaps both complete uploads including bounds, mirror data and any shadow indices. The caller updates scene bounds, visibility and lighting after a swap. Retire an unused mesh with an empty `mesh.upload(slot)`.

### Assemble the Focus demo

Run `tools/bench-history` to build the release tests and create an offline comparison in `build/History-VERSION.html`. It includes stills, 25-sample references, motion errors, synchronized GPU stages and separate whole-frame timings. Keep the GPU free during the timing runs. The companion text files contain the summary and raw measurements. Set `TUREAL_BENCH_MACHINE` to name the test machine in the report.

Use the two verified Mac archives for this version. Set `G` and `M` to their extracted executables. Run from this directory with the display awake. The [benchmark](tools/bench-focus) opens four temporary windows for timed presentation. Leave them visible at their initial size.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/focus-shots-$version
out=build/Focus-$version
export TUREAL_BENCH_MACHINE="$(uname -m), macOS $(sw_vers -productVersion)"
tools/bench-focus >"$out-checks.txt" 2>&1
./check-meridian "$M" "$shots" >>"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
tools/record-meridian --focus "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --focus "$shots"
```

The [camera trial](tests/lamp_filter.w) uses `--coverage` with identical materials and temporal settings. `Scene.solid_camera` enables the stock shader variant when the engine can rule out every rejection test. `solid_draws` counts eligible primitive groups before instancing and range splitting. `solid_triangles` counts their submitted triangles including instances. The mirror, probe and custom material paths retain their coverage tests.

The [motion trial](tests/reprojection.w) holds each scene still for a 5 × 5 spatial integration and compares three separately warmed temporal histories. `film.history_filter(false)` selects the old cutoff. `film.history_filter(true,false)` enables selective surface recovery. `film.history_filter(true)` restores weighted history. Scaled rendering retains its separate reconstruction. The [tour test](tests/focus.w) covers pausing, selecting filters, switching camera paths and inspecting the editor. `film.loupe` reads chart color before bloom and display processing and leaves the history buffers intact.

### Assemble the Optics demo

Use the two verified Mac archives for this version. Set `G` and `M` to their extracted executables and `PRIOR` to the assets directory in a 0.44.0 Tidelight build. The [benchmark](tools/bench-optics) shares the current levels, models and materials between both players. Only the reference shaders come from the previous version. The script opens two temporary windows for the presentation trials. Keep both visible and avoid resizing. Run in this directory.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/optics-shots-$version
out=build/Optics-$version
export TUREAL_BENCH_MACHINE="$(uname -m), macOS $(sw_vers -productVersion)"
tools/bench-optics "$PRIOR"
./check-meridian "$M" "$shots" >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
for t in soft_lamps optics; do
  "build/$t" >>"$out-checks.txt" 2>&1
done
build/lamp_edits --images >>"$out-checks.txt" 2>&1
tools/record-meridian --optics "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --optics "$shots"
```

The [editor check](tests/lamp_edits.w) times three controls and checks recovery data. Its separate image pass changes all eight fields and compares the optimized path with a complete scene rebuild. The [filter check](tests/lamp_filter.w) compares final RGBA, sun, mirror, main camera, motion, geometry counts and audio. The [tour test](tests/optics.w) also verifies that the final planted chart matches the playable file, then enters Playtest and sails home. The report and comparison photographs work offline.

### Assemble the Lanterns demo

Use the two verified release archives for the current version and set `G` and `M` to their extracted Tidelight and Meridian executables. Use a fresh output directory for the Meridian captures. Run in this bit with `TUREAL_WINDOWED_CAPTURE` unset. Keep other graphics work idle during paired timings.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/lanterns-shots-$version
out=build/Lanterns-$version
for t in windward_profile shadow_layers local_shadows soft_lamps lanterns crew festival; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  for t in local_shadows soft_lamps shadow_layers lanterns crew festival; do
    "build/$t"
  done
  build/shadow_layers --copies
} >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
build/windward_profile >"$out-profile.txt"
for round in 1 2 3 4; do
  for mode in Layers Disk Copies; do
    set -- --bench
    if [ "$mode" = Disk ]; then set -- "$@" --disk; fi
    if [ "$mode" = Copies ]; then set -- "$@" --copies; fi
    if [ $((round%2)) = 0 ]; then set -- "$@" --reverse; fi
    build/shadow_layers "$@" >"$out-$mode-$round.log"
  done
done
ruby tools/lanterns-report.rb "$out" 4
tools/record-meridian --lanterns "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --lanterns "$shots"
```

The report accepts `TUREAL_BENCH_MACHINE` and `TUREAL_BENCH_CONDITIONS` for hardware and load notes. It checks the order, camera, geometry, submissions and restoration counts before publishing the samples. The stage profile uses separate GPU waits. Exclude those frames from the normal timing runs.

### Assemble the Breeze demo

Set `G` and `M` to the executables in the extracted Tidelight and Meridian archives. Run from the bit directory with a new capture directory. Leave `TUREAL_WINDOWED_CAPTURE` unset. The comparison replays Windward without the diagnostic overlay. Both players reuse transform lists for color and sun. Only the motion draw path changes. Finish other graphics work before timing.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/breeze-shots-$version
out=build/Breeze-$version
for t in velocity_batches temporal deformation festival clusters silk_uploads meadow breeze; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  for t in velocity_batches temporal deformation festival clusters silk_uploads meadow breeze; do
    "build/$t"
  done
  build/silk_uploads --velocity
  build/meadow --velocity
} >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
for clock in bench passes; do
  build/meadow --velocity "--$clock" >"$out-$clock-1.log"
  build/meadow --velocity "--$clock" --reverse >"$out-$clock-2.log"
  build/meadow --velocity "--$clock" >"$out-$clock-3.log"
  build/meadow --velocity "--$clock" --reverse >"$out-$clock-4.log"
done
TUREAL_BENCH_MACHINE="$(sysctl -n machdep.cpu.brand_string)" ruby tools/breeze-report.rb "$out" 4
tools/record-meridian --breeze "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --breeze "$shots"
```

### Assemble the Windward demo

Set `G` and `M` to the executables in the extracted Tidelight and Meridian archives. Start with a new capture directory. The transfer and meadow checks compare rendered images and audio. Timed runs omit image readback. Keep other GPU work idle and leave `TUREAL_WINDOWED_CAPTURE` unset. The final kit uses two rounds with the same workload in reverse order for the second round.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/windward-shots-$version
out=build/Windward-$version
for t in instances patches brush views transfers foliage windward meadow deformation silk_uploads; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  build/foliage --small
  for t in instances patches brush views transfers foliage windward meadow deformation silk_uploads; do
    "build/$t"
  done
} >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
for mode in instances terrain both; do
  build/transfers --bench "--$mode" >"$out-$mode-1.log"
done
for mode in both terrain instances; do
  build/transfers --bench --reverse "--$mode" >"$out-$mode-2.log"
done
TUREAL_WINDOWED_CAPTURE=1 build/transfers --bench --both >"$out-window-1.log"
TUREAL_WINDOWED_CAPTURE=1 build/transfers --bench --both --reverse >"$out-window-2.log"
build/meadow --bench >"$out-meadow-1.log"
build/meadow --bench --reverse >"$out-meadow-2.log"
TUREAL_BENCH_MACHINE="$(sysctl -n machdep.cpu.brand_string)" ruby tools/windward-report.rb "$out" 2 "$out-window" "$out-meadow"
tools/record-meridian --windward "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --windward "$shots"
```

The two optional window runs use a hidden GLFW window on a Mac with an active display. If there is no display, skip both commands and use `-` in place of `"$out-window"` in the report command. The other runs wait for offscreen GPU completion and need no window.

### Assemble the Passage demo

Set `G` and `M` to the executables inside the extracted, versioned Tidelight and Meridian release archives. Use an unused capture directory. Keep other GPU work idle during the six trials. Each one runs two full victories per player on Glass Strait, first with one camera and then the other. Reverse the camera and player order on alternating trials.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/passage-shots-$version
out=build/Passage-$version
for t in course passage passage_tour strait market brush chartwork; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  build/course --small
  for t in course passage passage_tour strait market brush chartwork; do
    "build/$t"
  done
} >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
for i in 1 3 5; do
  build/passage --bench >"$out-$i.log"
  build/passage --bench --reverse >"$out-$((i+1)).log"
done
TUREAL_BENCH_MACHINE="$(sysctl -n machdep.cpu.brand_string)" ruby tools/passage-report.rb "$out-1.log" "$out-2.log" "$out-3.log" "$out-4.log" "$out-5.log" "$out-6.log"
tools/record-meridian --passage "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --passage "$shots"
```

### Assemble the Chartwork demo

Set `G` and `M` to the executables in the extracted Tidelight and Meridian release archives. Run the benchmark with other graphics work idle. Use the processor name of the machine that recorded the samples when generating a report elsewhere.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/chartwork-shots-$version
out=build/Chartwork-$version
for t in brush brush_bench chartwork renderer views residency local_shadows patches strait; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  for t in brush chartwork renderer views residency local_shadows patches strait; do
    "build/$t"
  done
} >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
for i in 1 2 3; do
  build/brush_bench >"$out-$i.log"
done
TUREAL_BENCH_MACHINE="$(sysctl -n machdep.cpu.brand_string)" ruby tools/brush-report.rb --study "$out-1.log" "$out-2.log" "$out-3.log" >"$out-benchmark.txt"
tools/record-meridian --chartwork "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --chartwork "$shots"
```

### Assemble the Sunlight demo

Use the executables from the extracted versioned Mac archives for `M` and `G`. The first profile compares both submission optimizations against the original paths with fixed filtering. The second measures the additional filter cost. Both use per-cell culling. Keep other GPU work idle during profiling.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/sunlight-shots-$version
out=build/Sunlight-$version
for t in views views_bench sun sunlight headlands headlands_pixels; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  for t in views sun sunlight headlands headlands_pixels; do
    "build/$t"
  done
} >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
sh tools/sunlight-profile build/views_bench
ruby tools/sunlight-report.rb "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --sunlight "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --sunlight "$shots"
```

Use `build/views_bench --sun` or `--water` to isolate either optimization. Add `--fence` to wait for GPU completion at each stage. Those waits affect the frame times. The final three columns measure elapsed time through initial setup and depth, then reflection, then camera, all in milliseconds.

### Assemble the Headlands demo

Set `M` and `G` to the Meridian and Tidelight executables from the extracted versioned Mac ZIPs. Use a fresh capture directory and leave other GPU work idle during the three profile trials.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/headlands-shots-$version
out=build/Headlands-$version
for t in views views_bench renderer patches headlands headlands_pixels; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  for t in views renderer patches headlands headlands_pixels; do
    "build/$t"
  done
} >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
sh tools/headlands-profile build/views_bench
ruby tools/headlands-report.rb "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --headlands "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --headlands "$shots"
```

Set `scene.cell_culling = true` for procedural scenery with `mesh.segment_bounds(wind,cell)` after each cell. Mark tagged wind geometry so the bounds include the full displacement. The engine tests each segment against the current pass and coalesces adjacent visible ranges. Use `scene.trace_cells(count)` for the optional submission chart and `scene.trace_cells(0)` to release it. Each byte of `scene.cell_trace` corresponds to one cell ID. Bits 1, 2 and 4 denote sun, mirror and camera submissions. A submitted cell can still fail the pixel depth test.

`mesh.pack(slot,sources,budget)` creates a static copy of segmented meshes sharing one coordinate system and material. It returns vertex bytes or `nil` if the inputs or byte budget prevent packing. Pass an empty source array to release the copy. Callers own invalidation. Tidelight packs the longest consecutive group of overview sectors into two material layers under an 8 MiB vertex limit. It invalidates the copies after terrain changes and uses the original nodes for close detail, custom ground materials, local shadows and lighting captures.

### Assemble the Wayfinder demo

Set `M` and `G` to the Meridian and Tidelight executables from the extracted versioned Mac ZIPs. The [profile](tools/wayfinder-profile) uses one release editor per trip with four chart clicks. Keep other GPU work idle while profiling. Use a fresh capture directory.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/wayfinder-shots-$version
out=build/Wayfinder-$version
for t in wayfinder approach chart_hover cuts residency scroll approach_bench; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  ../../bin/tungsten spec/stream_spec.w
  ../../bin/tungsten spec/volume_history_spec.w
  for t in wayfinder approach chart_hover cuts residency scroll; do
    "build/$t"
  done
} >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
sh tools/wayfinder-profile build/approach_bench
ruby tools/wayfinder-report.rb "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --wayfinder "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --wayfinder "$shots"
```

The [reader](tools/wayfinder-profile.rb) verifies the number of live triangles, queue size, admission order by frame, storage and lighting work. It separates the hover, click and following frames. To measure the paced hidden window on a Mac with a display, run `sh tools/wayfinder-profile --window build/approach_bench` and `ruby tools/wayfinder-profile.rb "$out-window.txt"`. This additional trial uses daylight. The offline report uses the offscreen trials.

### Assemble the Strata demo

Set `M` and `G` to the Meridian and Tidelight executables extracted from the two versioned Mac archives. Start with an unused capture directory. Keep other GPU work idle during the profile.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/strata-shots-$version
out=build/Strata-$version
for t in strata grid_view surface_draw cuts scroll edit_lighting jumps_bench cuts_bench; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  for t in strata grid_view surface_draw cuts scroll edit_lighting; do
    "build/$t"
  done
} >"$out-checks.txt" 2>&1
cp "$shots/study.glb" "build/Meridian-$version.glb"
sh tools/strata-profile build/jumps_bench build/cuts_bench
ruby tools/strata-report.rb "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --strata "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --strata "$shots"
```

The [profile](tools/strata-profile) changes only the shader selection in each pair. Both runs group terrain draws. The [arrival reader](tools/arrival-profile.rb) separates the first four visits from trials with extra GPU waits. The [cut reader](tools/cut-profile.rb) checks three trials per mode with loaded terrain and the region cache off. Each trial measures 80 frames per lighting preset and 12 additional frames for individual passes. The [report](tools/strata-report.rb) embeds the results and eight views in one offline HTML file.

### Assemble the Landfall demo

Set `M` and `G` to the two executables from the extracted versioned Mac ZIPs. Use a fresh capture directory. The benchmark runs the Glass Strait editor offscreen and includes its interface and GPU completion. Run the profile without other GPU jobs. To inspect an individual run, save the output of `build/jumps_bench` and pass that file to `ruby tools/jump-profile.rb`.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/landfall-shots-$version
out=build/Landfall-$version
for t in landfall residency cuts surface_draw jumps_bench cuts_bench; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  ../../bin/tungsten spec/stream_spec.w
  ../../bin/tungsten spec/volume_history_spec.w
  build/residency
  build/surface_draw
  build/cuts
  build/landfall
} >"$out-checks.txt"
cp "$shots/study.glb" "build/Meridian-$version.glb"
sh tools/landfall-profile build/jumps_bench build/cuts_bench
ruby tools/cut-profile.rb "$out-cuts.txt"
sh tools/arrival-profile build/jumps_bench >"$out-arrivals.txt"
ruby tools/arrival-profile.rb "$out-arrivals.txt"
ruby tools/landfall-report.rb "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --landfall "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --landfall "$shots"
```

The [report](tools/landfall-report.rb) compares four editor policies using the same executable. With `--cold` both reserves are disabled, `--terrain` stores only terrain and the default stores both. The fourth option, `--separate`, keeps both reserves and submits each layer separately. The [cut benchmark](tests/cuts_bench.w) keeps terrain loaded, alternates between four islands on every frame and compares both solvers with and without the region cache. Use `--off --separate` and `--off` with `cuts_bench` to isolate the effect of draw order. The [profile script](tools/landfall-profile) runs three trials of each configuration and keeps the raw samples in two files.

The [first-visit test](tools/arrival-profile) runs each side of a comparison in a fresh editor and alternates the starting mode. It runs eight pairs without added waits, plus four separate pairs with GPU waits to measure individual passes. The [reader](tools/arrival-profile.rb) verifies the order of the visits, terrain and lighting work, number of material setups and the sum of each frame’s pass times. The two benchmarks use the same initial camera, two-chunk upload budget and 20 frames per stop.

### Assemble the Crossing demo

Start from the two extracted versioned Mac ZIPs and set `M` and `G` to the Meridian and Tidelight executables. The [Crossing kit](demo/CROSSING.txt) includes both apps, the original Festival chart, three 18-second clips, a self-contained comparison, a GLB and raw data. Let the release benchmark run alone. Both direct lighting and the time of day are fixed during profiling. The tour changes the time of day on the final approach.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/crossing-shots-$version
out=build/Crossing-$version
for t in scroll crossing scroll_bench edit_lighting strait; do
  ./compile --release -o "build/$t" "tests/$t.w"
done
{
  ./check-meridian "$M" "$shots"
  ../../bin/tungsten spec/volume_scroll_spec.w
  ../../bin/tungsten spec/path_updates_spec.w
  build/scroll
  build/crossing
  build/edit_lighting
  build/strait
} >"$out-checks.txt"
cp "$shots/study.glb" "build/Meridian-$version.glb"
for run in 1 2 3; do build/scroll_bench; done >"$out-benchmark.txt"
ruby tools/crossing-report.rb "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --crossing "$out.mp4" "$G"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
ruby tools/demo-kit.rb --crossing "$shots"
```

### Assemble the Scale demo

The [Scale kit](demo/SCALE.txt) includes Meridian, Tidelight, Festival, two 18-second films, eight lossless comparison views and timing and quality data. Start with the versioned Mac ZIPs. Set `M` and `G` to the paths of the extracted Meridian and Tidelight executables. Leave the GPU free for the timing runs. The final timing pair requires a Mac display session and uses hidden windows at a 60 Hz target. The quick quality run uses odd dimensions. The full run supplies the report images.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/scale-shots-$version
out=build/Scale-$version
for test in temporal photos upscale pacing; do
  ./compile --release -o "build/$test" "tests/$test.w"
done
{
  ./check-meridian "$M" "$shots"
  ../../bin/tungsten spec/dynamic_resolution_spec.w
  ../../bin/tungsten spec/graphics_settings_spec.w
  build/temporal
  build/photos
  build/upscale --quick
  build/upscale --market --quick
  build/upscale
  build/upscale --market
} >"$out-checks.txt"
cp "$shots/study.glb" "build/Meridian-$version.glb"
{
  for mode in --full --full --full --auto; do
    build/pacing "$mode"
    build/pacing --market "$mode"
  done
} >"$out-benchmark.txt"
{
  TUREAL_WINDOWED_CAPTURE=1 build/pacing --market --auto
  TUREAL_WINDOWED_CAPTURE=1 build/pacing --auto
} >"$out-window.txt"
ruby tools/scale-report.rb "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --scale "build/Scale-$version.mp4" "$M"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
ruby tools/demo-kit.rb --scale "$shots"
```

### Assemble the Clusters demo

The [Clusters kit](demo/CLUSTERS.txt) contains the live comparison, the two apps, Festival, the Orrery and Edits films, a six-view offline report, GLB geometry and raw test results. Supply the two versioned macOS ZIPs as above and set `M` and `G` to their extracted Meridian and Tidelight executables. Run the timing trials without other GPU jobs.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/cluster-shots-$version
out=build/Clusters-$version
for test in clusters rift_batches eclipse_bench; do
  ./compile --release -o "build/$test" "tests/$test.w"
done
{
  ./check-meridian "$M" "$shots"
  build/clusters
  build/rift_batches
  ../../bin/tungsten spec/cluster_spec.w
} >"$out-checks.txt"
cp "$shots/study.glb" "build/Meridian-$version.glb"
{
  for run in 1 2 3; do build/eclipse_bench --pages; done
  "$M" --benchmark-orrery
} >"$out-benchmark.txt"
ruby tools/clusters-report.rb "$shots" "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --orrery "build/Orrery-$version.mp4" "$M"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
ruby tools/demo-kit.rb --clusters "$shots"
```

### Assemble the Silk demo

After building and extracting both macOS releases, set `M` and `G` to the absolute paths of their Meridian and Tidelight executables. Run the following from this directory, with a fresh capture destination and no other GPU workloads during the timing runs.

```sh
set -e
version=$(awk -F '"' '/^version / {print $2}' Bitfile)
shots=build/silk-shots-$version
out=build/Silk-$version
./check-meridian "$M" "$shots"
cp "$shots/study.glb" "build/Meridian-$version.glb"
for test in deformation festival eclipse_bench festival_bench; do
  ./compile --release -o "build/$test" "tests/$test.w"
done
{
  build/deformation
  build/festival
  ../../bin/tungsten spec/festival_spec.w
  ../../bin/tungsten tests/silk_pixels.w "$shots"
} >"$out-checks.txt"
{
  for run in 1 2 3; do build/eclipse_bench --motion; done
  build/festival_bench
} >"$out-benchmark.txt"
ruby tools/silk-report.rb "$shots" "$(sysctl -n machdep.cpu.brand_string)"
tools/record-meridian --silk "$out.mp4" "$M"
tools/record-meridian --edits "build/Edits-$version.mp4" "$G"
ruby tools/demo-kit.rb --silk "$shots"
```

### Listen to the coast

Open **Menu → Audio** to adjust the master, music, coast, effects and interface levels. Drag a slider, or use Up and Down to choose a channel and Left and Right to change it in five-point steps. Escape returns to the menu and saves the mix in `audio.cfg` in your player directory. F8 also works during replays and in the editor. The game can run without an audio device.

The original score, [Soundings](game/score.w), is a 32-bar theme in 6/8. The arrangement changes at night, at high tide, while accompanying a crew and while editing a chart. Follow a route to hear footsteps move across the stereo field and change on sand and planks. Listen for bells when a tower comes to life. The game [synthesizes its instruments and shore sounds](game/orchestra.w) at startup.

### Watch a crossing

The atlas keeps your fastest successful expedition on each built-in chart, ranked by day and then remaining AP. Select **Replay** beside a record to watch it. Space pauses or resumes, Left and Right move by one order, and the gold timeline jumps directly to an order. Start and Finish go to either end. Escape returns to the game or editor you left. Replays are read-only. Custom expeditions and playtests have separate progress.

## Edit a chart

In **Terrain**, press **J** for **Foliage**. Choose poppies, lupines or sea oats and 3, 6 or 10 plants per meadow tile. Raising density preserves the original stems. **Erase** clears the plants and keeps the meadow. **Pick** samples species and density. The same brush radius, fill, shape preview, undo, region stamp, save and playtest controls work on planted tiles. Changing elevation moves the bed with the soil. Replacing the meadow with another terrain removes its plants. In play, fog conceals plants until the crew discovers the tile. Foliage is decorative and leaves movement costs unchanged.

With Enhanced graphics and indirect light enabled, press **F2** to inspect lighting while you edit. Repeated presses show surface color, normals, outgoing light from the last bounce and indirect light at the captured surfaces, then close the inset. Use **,** and **.** to rotate, **[** and **]** to hide or reveal layers and **F3** for timings. Raise the shore or plant a grove and press **Z** to undo. The [inset](game/grid_view.w) reads the same 96 × 24 × 96 grid as [Strata](game/strata.w). Its amber edge marks the cut through occupied cells. The extra draw runs only with the inspector open.

The first editor session starts with a copy of your current expedition's starting chart. Use **Menu → Copy expedition chart** to copy a different one. **New** starts a blank 15 × 13 chart. Choose a brush, then drag. Fast strokes fill the cells between pointer samples and remain connected for four-way movement. The **R** button cycles through brush radii 0–3. Fill replaces the connected region of the selected terrain. Pick samples a tile. Raise and Lower adjust land elevation between 0 and 3. Moving the harbor replaces the previous one with meadow.

Press **B** or click **Free** to cycle through **Line**, **Box**, **Oval** and **Free**. In a shape mode, drag to preview the selected terrain or sculpting action and release on the chart to apply it. Release over the sidebar to cancel. **Z** undoes a whole gesture and **Y** restores it. Line follows the same connected path as Free and respects the brush radius. Box and Oval fill the footprint between two corners, even when dragged backwards. Level takes its height from the starting tile. Fill temporarily overrides the shape. The harbor always occupies one tile.

Hover over a tile to see which cells would change and their new height. Mint marks a rise, orange marks a drop and yellow marks a different terrain type. **Level** takes the height of the first dry tile you touch and keeps that height for the whole stroke. **Smooth** moves each land tile at most one step toward the average of its starting height and its dry neighbors to the north, south, east and west. Each stroke uses a snapshot, so reversing the same path gives the same result. Both brushes skip water, shoals and sandbars. Undo restores the entire stroke.

| Control | Action |
| --- | --- |
| Z / Y | Undo or redo a stroke. History holds 100 changes |
| C twice | Mark opposite corners of a rectangle to copy |
| X / V | Rotate the stamp clockwise or paste at the pointer |
| + / − by the dimensions | Add or trim a border on all four sides |
| + / − by Days | Change the deadline, from 1 through 30 days |
| T / Shift+T | Open the tide table or preview the opposite tide |
| Light or L | Cycle day, dusk and night. Dusk and night preview the beacons lit |
| Enter | Validate the chart and start a separate playtest |

Pastes clip to the grid. Resize, paste, open and recovery are undoable. **Check chart** estimates minimum actions and crossings. It finds groves reachable with the starting timber, then adds their wood and repeats. A route that already exceeds the deadline or requires inaccessible wood fails validation. The report reserves one timber per required market trade after counting reachable prism ruins. It uses optimistic bounds. It may double-count the benefit of a single plank across alternative routes, and a round trip to the most distant site may miss other mandatory detours. Playtest the route before distributing a chart.

Paint a single **Harbor** and at least one **Beacon** or **Rescue** camp. Every camp needs a separate round trip. **Sandbar** creates a tidal crossing at sea level. The action estimate assumes low tide throughout. A playtest starts at the first day of the chart's own cycle.

Press **T** for **Tides**. Click a numbered day to flip its tide, use **+** and **−** to set a period of two to eight days, or choose **Reverse tides** to invert the pattern. Each cycle must contain both high and low water. **Alternating** restores low water on odd days and high water on even days. Like other edits, changes support undo, redo and recovery. The lower forecast spans the full expedition. Click a bar or the arrows to preview a day without editing. **Shift+T** closes the table and previews the opposite state.

Win a playtest, return to the editor and choose **Check chart → Watch solution**. The replay must match the exact starting chart, including every object transform and the deadline. Changing the chart invalidates it. Undoing the change restores the match. The game validates each order and the resulting victory before accepting a shared solution.

Select one of three slots before saving or opening. Save explicitly before quitting. After paint strokes and on normal exit the editor also writes a recovery copy of unsaved work. **Menu → Recover last draft** restores that copy. The campaign, draft and playtest use independent maps.

Data lives in `~/.tidelight/` by default. Set `TIDELIGHT_HOME` to change it. A voyage save contains the original chart and a validated action log. Keep the adjacent `library/` directory with any saves that use imported objects or materials. Campaign records are in `records/`. Winning playtests are in `proofs/`, keyed by the chart's SHA-256 digest.

### Place scenery

To arrange a group, choose a model in **Objects** and select **Row**, **Grid** or **Ring**. **B** cycles those modes. Drag from one tile to another to see the models at their actual elevations. A row follows the longer axis of the drag, with one sample per step. A grid fills the rectangle. A ring traces an ellipse inside it. **Step** cycles from one to four tiles, measured from the first corner. An incomplete step at the far edge is left empty.

Gold dots mark new placements. Red diamonds mark existing objects that will be skipped. Release off the chart to cancel. Release on the chart to commit the entire layout as one undo step. Each copy can then be selected and edited independently. **Place** returns to single placement, which can replace an existing object. The saved chart uses the existing object format, including materials and held animation poses.

Choose **Objects**. Use the arrows beside the model name to cycle through the windmill, boathouse, camp, buoy, cutter, pennant and any imports. In **Place** mode the model follows the pointer. Click a tile to place it or replace its current object. The object layer is decorative. Its contents appear as you explore and leave movement costs unchanged.

| Control | Action |
| --- | --- |
| Select | Click the model or the diamond at its anchor tile |
| Move | After selecting an object, click an empty destination |
| Erase | Remove the object without modifying terrain |
| Turn or R | Rotate in 15-degree steps |
| Size | Set scale between 25% and 200% |
| Lift | Adjust the vertical position in hundredths of a tile |
| Arrow keys | Nudge the object along the chart's X and Z axes |

The last placement remains selected. Changing a transform updates it and the brush. Choose **Place** again to edit just the brush. The layer allows one object per tile. Terrain height edits move the object with the surface. Stamps include objects and rotate their facing and offsets. Pasting empty space clears an object in the destination. Undo, redo, draft recovery and slot saves include all transforms.

### Place lights

Choose **Lights** in the chart editor. Each tile has a light slot independent of its scenery and sound. For a working example, open Night Market and enter the editor. If a different draft is open, save it first and choose **Menu → Copy expedition chart**.

1. Choose **Place** and hover to preview illumination. The ring shows where the light's range intersects the ground at the base of the fixture. Click to place a light. Use **Select** to pick the marker above a lamp.
2. Use the arrows to set color, power, range, height and direction. **Point** shines in all directions. The eight compass settings aim a spotlight down at the coast. **Bare** places an invisible source at tile center. A post stands near the chosen corner.
3. Choose when the light shines. Preview daylight, dusk or night with **L**, or change the preview tide. Toggle **Day cycle** to **Night only** to keep the chart dark during play. The chart can hold up to 256 lamps. Fog hides undiscovered sources.
4. **Move** transfers a selected light to another tile. **Erase** removes just the light. Rotating a copied area rotates spot directions and post positions too.
5. **Size** controls the shadow edge independently of brightness and reach. The five presets multiply the scene's filter radius by 0, 0.5, 1, 2 or 3.5. Choose **Pinpoint** for a fixed filter. Turn on **Soft lamp shadows** in Graphics to see other sizes during play.
6. Press **O** to isolate the selected active lamp. The selection stays pinned when the camera moves. Press **I** to compare the fixed filter on the left with the selected widths on the right. The split needs Enhanced rendering and a nonzero lamp shadow resolution. It leaves the saved filter option alone. Close both previews to restore the placement guides. Photos, playtests and other tools use normal lighting.

### Place sound

Choose **Sound** in the chart editor. Each tile can hold a sound alongside terrain and an object. Use the arrows to choose a buoy bell, gulls, breakers, wind or chimes. Drop a WAV file onto the editor to add your own loop. **Listen** plays a three-second centered preview at the chosen volume, even if the source is out of range or its condition is inactive.

1. Choose **Place** and click a tile. The gold ring shows the audible radius. **Select** picks an existing source. **Move** relocates the selection to an empty sound slot. **Erase** leaves the terrain and object intact.
2. Adjust **Volume** between 0% and 100% and **Range** between 1 and 32 tiles. Changes affect the current selection and brush. Click **Place** to adjust just the brush.
3. Cycle **When** between Always, Daylight, Night, High tide and Low tide. The lighting and tide preview controls apply in the editor. Daylight includes dusk. In play, night begins with one action remaining. High tide requires a chart with a sandbar.
4. Pan the camera to hear the mix change and use **Q** or **E** to hear the stereo direction rotate. The **Coast** slider controls the layer. In play and replay, each sound starts contributing only after its tile has been discovered.

Try **Glass Strait → Chart editor → Sound → Select** and click the buoy just south of the harbor. If you already have an editor draft, save it first and choose **Menu → Copy expedition chart**. The twelve placements include night bells at the lighthouses, gulls at the camps and a reef that changes with the tide.

Editor audio files must be mono or stereo RIFF WAV with signed 16-bit PCM at 8–96 kHz, up to 30 seconds and 4 MiB per file. Use a seamless loop. The mixer averages stereo channels for spatial playback. Export retains the original bytes. A chart supports 128 sources and eight distinct custom clips. Stamps, resize, undo, recovery and sharing include this layer.

### Paint a surface

1. Choose **Terrain** to change the ground across the chart. For a single object, choose **Objects → Select** and click it. To set a material for future placements, choose **Objects → Place**.
2. Drop a texture or [folder of maps](#texture-folders) on the editor. For a custom shader, drop a trusted GLSL 330 fragment on the preview and leave **Custom shader** enabled. Click **Use on terrain**, **Use on selected object** or **Use on object brush**. Only the selected maps and explicitly enabled shader are copied into your library.
3. Open **Surface** to cycle through saved materials. **Tiling** ranges from 25% to 800%. **Strength** changes how much the surface contributes to the stock shader. **Mesh UVs** uses the model's texture coordinates. **Triplanar** projects along three local axes, useful for meshes without UVs. A custom fragment must implement these controls itself.
4. Choose **Opaque** to ignore texture alpha, **Mask** to cut out pixels below the chosen threshold or **Blend** to multiply texture alpha by the opacity percentage. Use Mask for leaves and fences that cast shadows. Use Blend for translucent glass. Enable **Two-sided** for thin sheets visible from either side.
5. **Inspect** reopens the saved maps and fragment. **Reset** restores the original model materials or default terrain. An object override affects every part of that placement. Other placements can use the same model with different finishes.

Chart edits participate in undo, stamps, saves, recovery and playtesting. A material on an unplaced brush enters the chart when you place an object. A chart supports up to 60 distinct material packages. Changing tiling or strength reuses the same package. Import a changed source again to create a new version.

### Export a material as DDS

1. Drop a folder of original bitmap maps into the chart editor. Click **Export DDS**. Tidelight writes a new folder under `~/.tidelight/cooked/<id>/` and opens the result. The original images and chart stay unchanged. A custom shader stays in the preview. The DDS export contains maps and any adjacent `CREDITS.txt`.
2. Use **View source** and **View DDS** to compare the originals with the exported files. Orbit, lighting, tiling, selected channel and mip stay in place. The separate **GPU auto** and **Decoded** controls compare two ways of loading the same DDS files.
3. Click **Use on terrain** or the corresponding object button to apply the version on screen. This copies the maps into the chart library and creates an undoable edit. **Back to chart** leaves the export on disk without applying it.

Export works on folders with still PNG, JPEG, WebP, TGA or BMP sources. A folder that already uses DDS or KTX2 can be applied directly. Export runs synchronously and can take time for large maps. Check the redistribution terms and include any required attribution when sharing a chart.

### Choose mesh detail

1. Import a static model or select an existing imported placement. Click **LOD** beside **View**. The panel reports the brush's projected size, full-detail placements and the count using each alternate. The counts include offscreen placements and omit the brush and layout previews.
2. Select **Add level**. Drop a static OBJ, glTF or GLB while the panel is open or browse the model library with the arrows. Export every level from the same origin, orientation and scale. The editor uses the primary mesh to fit and position all levels. Close the panel to return to the normal asset inspector.
3. Choose the pixel cutoff and click **Apply**. The setting belongs to this model on this chart, across every surface and placement. Each placement switches according to its size. At 100% size, 112 px means 112 pixels per tile. A 50% placement reaches the same cutoff at 224 pixels per tile. Zooming back in restores finer detail at 110% of each cutoff. **F4** toggles automatic detail for the scene.
4. Select an existing row to change or remove it. Each applied change takes one undo step. The assignment survives erasing the last placement so you can reuse the brush. Remove unused rows to exclude their files from the next export. All primary and alternate files count toward the 59-model limit. The editor supports seven authored or generated alternates per static model.

### Generate an alternate mesh

With **LOD** open, select a row or choose **Add level**. Click **Keep** to cycle through 12%, 25%, 50% and 75%. Click **Generate mesh**. The editor launches a background process using the full source mesh. You can move the camera during conversion. Set the pixel cutoff, check the resulting triangle count and click **Apply**. The stored counts come from the meshes loaded by the renderer. Changing the row or closing the panel leaves the result in the library and discards the draft.

The headless command accepts a whole percentage from 1 to 99. It reports both triangle counts and prints the path of the verified model. Keep an OBJ together with its material libraries and textures. A glTF or GLB input produces a self-contained GLB.

```sh
./build/tidelight --reduce-model assets/models/flagship.obj 25 build/reduced
tools/bench-layout --reduce 25 assets/models/flagship.obj
```

The [reducer](lib/mesh_reduction.w) keeps original vertices. It protects patch boundaries, avoids triangle flips in geometry and primary UVs, and keeps distinct vertex colors and tangent signs separated. It rejects collapses when the area-weighted RMS distance to the removed vertex’s accumulated face planes exceeds 0.5% of the largest patch dimension. This limits shrinkage on curved surfaces. The target applies to each primitive or OBJ patch. Small patches, dense seams or color gradients can prevent any safe reduction. The command exits with an error if it cannot remove any triangles.

Use static triangle lists with float positions. OBJ polygons use a triangle fan, so triangulate concave faces first. The GLB path supports interleaved channels and normalized unsigned texture coordinates. It requires at most 65,535 retained vertices per primitive. Split larger primitives first. Bake animations, skinning and morphs to static geometry, decompress meshes and expand sparse accessors before using the generator. Inspect distant silhouettes and normal maps at the intended cutoff. Mesh reduction leaves image resolution unchanged.

### Share textures across detail levels

Tidelight enables `scene.share_maps = true` in play and in the chart editor. Set it before loading models in your own Tureal scene to opt in. Compatible static GLB and glTF models reuse the whole set of textures when their channel assignments, image bytes, samplers and compression choices match. Meshes and material factors remain independent. The last owner releases the maps. Inspect individual mip levels in a private model. Animated and skinned models and unsupported layouts use the regular loader.

Open **LOD** to see unique texture storage and the bytes saved across the selected model’s loaded levels. The figures exclude geometry, driver overhead and other scenery. All files remain self-contained on disk. To compare load times on your own three meshes use `tools/bench-maps source.glb middle.glb far.glb` with identical texture sets.

### Import and share a chart

1. In the editor drop a trusted OBJ, GLB or glTF model onto the window. Inspect it and select **Add to object library**. Tureal fits the longest dimension to one tile and centers the base of the bounding box. The new brush is ready to place.
2. Keep referenced files in the model's directory or subdirectories. Tureal follows OBJ material libraries and texture references, plus glTF buffers and images. Absolute paths, parent traversal, linked files, remote references and percent-encoded URIs are rejected. Complex MTL options may need simplification. A model can contain up to 256 files totaling 256 MiB. A chart can reference 59 imported model types.
3. **Export** creates a new directory under `~/.tidelight/exports/`. Share that directory as a unit. It contains `chart.isle`, only the imported assets referenced by the chart and a matching `solution.sav` if available. Omit the solution file to share a puzzle without the answer. The content IDs include hashes of the referenced files. Check that you have permission to redistribute any models, textures, sounds and shaders you include.
4. Drop a trusted `chart.isle` into the editor to import it as an undoable edit. To play a custom expedition, open **Menu** during regular play and drop the file onto the window. This starts a new expedition, so save current progress first. Custom expeditions can be saved and resumed. The command line also accepts a project directly.

```sh
./build/tidelight --play /path/to/collection/chart.isle
./build/tidelight --play /path/to/collection/chart.isle --capture build/preview.png
```

### Harbor Call sample project

Build a shareable chart with a second cutter, an original four-bar buoy call and a verified winning solution. The [project guide](tools/Harbor-Call.md) covers opening, editing and watching the solution. Choose a fresh destination under `build/`.

```sh
./compile --release -o build/harbor tools/harbor.w
./build/harbor build/Harbor-Call
./build/tidelight --play build/Harbor-Call/chart.isle
```

### Animate a model in the editor

Drop a skinned glTF or GLB on the chart. The inspector starts playing its first supported clip. Use **Left** and **Right** to switch clips, **P** to pause or resume, and the gold track to scrub. Scrubbing pauses playback. To place a looping animation, start playback before clicking **Add to library**. To place a still pose, leave the preview paused at the desired frame.

Select a placed object and choose **View model** to change just that instance. **Apply** saves the chosen clip and playback mode. The brush supports the same controls. Changing the pose participates in undo, redo, stamps, playtesting and export. Copies with identical playback and materials share a draw group. Loops in the same group run in sync on the game clock.

### Review shared shaders

Charts open with their textures and Tureal's stock shader by default. The same applies to saved expeditions, the editor, playtests and command-line captures. A chart can carry custom GLSL. Use **Menu → Review shaders** to see the materials that include code. In the editor, click **Shader off** or **Shader on** in the Surface panel to go straight to the selected material.

- Left and Right switch materials. Scroll or use Page Up and Page Down to read the fragment. The panel shows the fragment's full SHA-256 digest and the first 16 characters of its material ID.
- **Enable for this session** compiles the reviewed source for that material. A file that changed after review or failed to compile leaves the stock shader active. **Use stock shader** unloads the custom program and keeps the maps.
- Choices follow the exact material through undo, chart changes and playtests until you quit. Saves and exports include no approvals. A different material needs a separate choice even when its name or GLSL matches.

Only use assets from sources you trust. The digest identifies the bytes. It provides no author authentication or GPU sandbox. Explicitly dropping a shader file onto the asset inspector compiles it immediately for preview. Applying that preview enables the material for this session. If the file changes before you apply it, use F6 to review the new version.

### Chart format

Undo, redo, save and recovery use the same printable chart. The editor keeps the last terrain and height arrays for comparison, checks the row width and reuses object records only while the cell order, material dictionary and immutable placements agree. Changing one windmill leaves other placements intact. Every undo entry remains a complete snapshot. The recovery file still updates atomically.

Run `tools/bench-history` to measure history creation, recovery encoding, file writes and complete transform frames. Pass a previous run directory to alternate both release builds over four trials. Each run checks undo bytes, the 100-entry limit, periodic chart round trips and file contents. See [Editor snapshots](ROADMAP.md#editor-snapshots).

Charts with only terrain and heights use `TIDELIGHT 1 DAYS` followed by equally many terrain and height rows of equal width. Charts with scenery use `TIDELIGHT 2 DAYS DEPTH` and append records after the two layers. Supported dimensions are 1–128 on each axis. The chart file can hold up to 3 MiB. A record has the form `P INDEX MODEL TURN SIZE DX DZ LIFT`. Index is zero-based in row-major order. Model is a built-in key (`mill`, `jetty`, `camp`, `buoy`, `cutter`, `pennant`) or a SHA-256 ID with a file extension. Turn counts clockwise 15-degree steps. Size, horizontal offsets and lift use hundredths. Positive X goes right along a row and positive Z goes down a column in the file.

A chart with surface overrides uses `TIDELIGHT 3 DAYS DEPTH`. Each `M DIGEST.mat` line adds one material to a zero-based table. A ground override is `T ID TILING STRENGTH PROJECTION`. Append the same four fields to a `P` record to override one object. Tiling and strength are integer percentages. Projection is `uv` or `box`. Charts without overrides keep their original version.

Changing the default coverage writes `TIDELIGHT 4 DAYS DEPTH`. A surface may end with `MODE AMOUNT SIDES`. For example, `T 0 50 100 box mask 45 2` cuts out texels below 45% alpha and draws both sides. Modes are `mask` (cutoff percent), `blend` (opacity percent) and `opaque` (always 100). Sides is 1 or 2. Omitted fields mean `mask 20 1`. Reverting every surface to those defaults preserves the earlier encoding and any matching playtest.

An animation override writes `TIDELIGHT 5 DAYS DEPTH`. A placed glTF model can have one `A INDEX CLIP HOLD` record after its placement. The cell and clip indices are zero-based. A hold of −1 loops, and a nonnegative hold selects a time in milliseconds. For example, `A 128 2 310` holds the third clip at 0.31 seconds. The default, looping the first clip if present, omits the record. Charts without overrides retain their older format.

Charts with audio use `TIDELIGHT 6 DAYS DEPTH`. Each `S INDEX KEY VOLUME RADIUS CONDITION` record gives a tile, a built-in name or SHA-256 ID ending in `.wav`, a percentage, an integer range in tiles and a condition. For example, `S 3720 bell 42 9 always` places the Glass Strait buoy bell. Conditions are `always`, `day`, `night`, `high` and `low`. Removing the last sound restores the earlier chart format if no lighting layer is present. Pre-audio Glass Strait saves and records upgrade in memory only when the older chart matches exactly after removing the sound layer and every command replays successfully.

Charts with placed lights or a fixed night sky use `TIDELIGHT 7 DAYS DEPTH`. A single `N` line locks the sky to night. Each `L INDEX HUE POWER RADIUS HEIGHT AIM CONDITION MOUNT` line adds a light. Hue indexes the eight [lamp colors](game/lamp.w) from zero. Power runs from 1–10, radius from 1–8 tiles and height from 1–12 quarter tiles. Aim 0 is a point, 1–8 run clockwise from north. Mount 0 is bare, 1–4 are posts at NE, SE, SW and NW. Conditions match the sound layer.

Planted charts use `TIDELIGHT 8 DAYS DEPTH` with one `F INDEX SPECIES COUNT` per planted meadow. Species 0–2 are poppies, lupines and sea oats. Counts are 3, 6 or 10. The loader rejects duplicate fields and non-meadow anchors. Removing the last field restores the lowest format needed for the remaining layers.

Charts with mesh alternates use `TIDELIGHT 14 DAYS DEPTH`. Include at least one `Q SOURCE PIXELS ALTERNATE` record. Both mesh fields are portable model IDs. Provide up to seven unique alternates per source in strictly descending whole pixel sizes from 4096 to 1. A source cannot be its own alternate. The renderer reads one list per placed source, even when an alternate has its own list for direct placements. All earlier layers are optional. Removing the last assignment returns the chart to the earliest format that can represent it.

An authored water finish uses `TIDELIGHT 13 DAYS DEPTH` with one `W HEADING HEIGHT SPEED FOAM COLOR FINISH` line. Finish 1 is Glass, 2 is Satin and 3 is Choppy. A cloud layer is optional. Choosing Classic restores the five-field water record and the earliest format that represents the chart. The finish affects reflected light only. It leaves the tide schedule, costs and route solver alone.

Charts with a cloud layer use `TIDELIGHT 12 DAYS DEPTH` and exactly one `C HEADING SPEED SIZE COVER OPACITY` record. Use whole decimal steps. Heading is 0–7 clockwise from north, speed 0–6, and the remaining controls 1–6. The `W` and `D` records are independent and optional. [Sunbreak](assets/levels/sunbreak.isle) uses `C 2 3 3 3 5`. Removing the sky restores the earliest applicable format. Terrain-only exports omit both sky and wave controls.

Charts with a customized sea use `TIDELIGHT 11 DAYS DEPTH`. Include exactly one `W HEADING HEIGHT SPEED FOAM COLOR` record. All fields are decimal integers. Heading runs clockwise from north in eighth turns, 0–7. Height and foam run from 0 to 6, speed from 1 to 5. Color 0–3 selects Cobalt, Jade, Slate or Ice. A custom `D` record is optional. [Breakers](assets/levels/breakers.isle) uses `D LHHHL` and `W 2 3 3 3 0`. A terrain-only export drops the wave record and keeps the tide cycle.

Charts with a custom tide cycle use `TIDELIGHT 10 DAYS DEPTH`. Include one `D` record with two to eight uppercase letters, using `H` for high and `L` for low. Both are required. [Saltglass](assets/levels/saltglass.isle) uses `D HLLH`. Day one uses the first letter, and day five repeats it. The pattern survives a terrain-only export. The default `LH` pattern omits the record and uses the earliest applicable chart format. Version 10 accepts earlier scenery, lighting, audio and planting records.

Charts with a non-default light size use `TIDELIGHT 9 DAYS DEPTH`. They can include foliage. Append a single size index to each affected light record after the mount. Use 0 for Pinpoint, 1 for Small, 3 for Large and 4 for Wide. Omit the index for Normal. A version 9 chart requires at least one explicit size. Reset all sizes to Normal to export to an earlier format. [Causeway](assets/levels/causeway.isle) is a playable example.

| Symbol | Terrain |
| --- | --- |
| . / ~ | Ocean / buildable shoal, both at elevation 0 |
| g / f / ^ | Meadow / grove / impassable mountain |
| H / B / P | Harbor / beacon / prism ruin |
| s / R | Sandbar at elevation 0 / rescue camp |
| M | Market stall, trade from a neighboring tile |

## Inspect an asset

Choose **Inspect asset** in the chart editor, then drop a trusted file or folder onto the preview. A failed load leaves the last usable preview in place. You can also open a preview directly.

```sh
./build/tidelight --inspect assets/materials/rocky_terrain_02
./build/tidelight --inspect assets/models/cutter.obj
./build/tidelight --inspect path/to/model.glb --capture build/model.png
```

Drag to orbit. Scroll to zoom. Q and E rotate the sun. **Front** aligns the camera with the Z axis. F resets the view and R reopens the file. Press Space to cycle through lighting, base color, metalness, world normals, roughness, occlusion, emission and UVs. Texture and material previews can repeat the surface 1, 2, 4 or 8 times on each face.

**Mips** shows the longest mip chain and the storage for all distinct texture objects, including their smaller levels. The line below gives the dimensions and formats for the selected surface view. Use **[** and **]** or the arrows to pin a level. Maps with shorter chains stop at their smallest image. Click the center button to restore automatic sampling. Pinning changes the sampling range only. It leaves the other levels resident.

For block textures, press **B** to compare **GPU auto** with **Decoded** at the same angle, lighting, pose and mip. This reopens the asset and retains the current shader source. The report shows the actual formats, so both modes can agree when hardware support is absent. The choice affects this preview alone. It never changes the chart or re-encodes a file. Decoding an already compressed image cannot recover detail lost during authoring.

Drop a compatible GLSL 330 `.fs` or `.frag` onto an existing preview. **Custom shader** switches the lit view between the preview shader and the stock shader. F6 reloads the fragment. The other seven views always use Tureal's channel display. Opening a new asset or pressing R clears the preview shader.

The default terrain blends its maps with the chart palette at 28%. Set `TUREAL_MATERIAL` to choose a different default folder at startup. An explicit chart surface takes precedence and starts at 30% strength on terrain or 100% on objects.

### Pattern Studio

Drop a trusted single-pass `.glsl` file onto the chart or the inspector. To get started, run `./build/tidelight --loom-editor`. The editor selects the balloon at the harbor and opens [Loom.glsl](assets/shaders/Loom.glsl). The narrow palette across the bottom of the image supplies the gondola colors. The envelope stretches the four compass faces around its circumference.

* **P** plays or pauses. Drag the ruler to scrub within the current ten seconds. The arrow keys step by a quarter second. Drag the flat preview to send pointer input.
* **Space** switches between the image and a lit cube. On the cube, drag to orbit, use the wheel to zoom and hold Q or E to move the light.
* **R** reloads the shader and channel files. An invalid edit leaves the working preview available. Use **Save PNG** to keep the current frame in a new folder below `$TIDELIGHT_HOME/cooked` (normally `~/.tidelight/cooked`).
* Choose a bake size from 256 through 2048. **Bake for selected object** assigns that frame to the selected placement. Terrain and the object brush are also valid targets. The operation participates in undo, redo and playtest. Exports carry the PNG as a regular base color. Selecting a time freezes the animation for the shared chart.

The shader supplies `void mainImage(out vec4 color, in vec2 fragCoord)`. A minimal file works without a version directive or a custom vertex shader.

```glsl
void mainImage(out vec4 color, in vec2 fragCoord) {
    vec2 uv = fragCoord / iResolution.xy;
    float band = sin(6.2831853 * (uv.x + uv.y) + iTime);
    color = vec4(.08, .43 + .27 * band, .58, 1.);
}
```

The wrapper targets desktop GLSL 330. It provides `iResolution` (vec3), `iTime`, `iTimeDelta`, `iFrameRate` (float), `iFrame` (int), `iMouse` (vec4), `iChannel0` through `iChannel3` (sampler2D) and `iChannelResolution[4]` (vec3). Pixels and input images share a bottom-left origin. For `Waves.glsl`, put optional inputs alongside it as `Waves.0.png` through `Waves.3.png`. Missing inputs are opaque black at 1 × 1. Use the supplied fragment coordinates. The wrapper flips Y for storage. Feedback buffers, sound, cube inputs and VR entry points are outside this interface. Existing surface fragments in `.fs` and `.frag` keep their own preview path on models and materials.

```sh
./build/tidelight --inspect assets/shaders/Loom.glsl --capture build/studio.png
./build/tidelight --bake-shader assets/shaders/Loom.glsl 1024 2.25 build/print.png
```

Use a fresh PNG path. The command samples a square of 16–2048 pixels per side at a time in seconds from 0 to 86400, with a 60 Hz frame index and zero pointer input.

## Engine and materials

### Procedural base color

`scene.pattern(path, size, program, slot)` claims an unused material program (3–121) and two unused consecutive texture slots. The first holds the output and the second holds the four input channels. All three resources live with the scene. Call `render` before the camera, reflection and lighting passes. A normal update writes directly to the RGBA8 texture and regenerates its mip chain. Only `bake` needs to read the result back.

```tungsten
cloth = scene.pattern("assets/shaders/Loom.glsl",1024,66,66)
node.texture = cloth.slot
cloth.render(seconds,delta,frame)
```

The [Loom tour](game/loom.w) overrides the GLB's base color and retains its metalness, roughness and occlusion maps. Reset temporal history on a hard material cut. Use `Tureal:ShaderStages.new` to snapshot material compilation counters. The context reuses identical vertex and fragment stages across scenes while keeping each linked program's uniforms independent. `Tureal:ShaderStages.clear` frees the retained stages and resets those counters. Already linked programs remain usable.

### Gamepad input

Import [Gamepad](lib/gamepad.w) with `use lib/gamepad`. It accepts a normalized six-value array containing the device slot, mapped button mask and the X and Y axes of each stick. The native adapter polls up to four mapped slots and retains the active one until disconnection. A missing device or lost window focus returns no sample. A new device must be neutral before it can send a press. Desktop activity returns control to the mouse and keyboard. The engine applies a radial dead zone, directional repeat and separate held and pressed states.

[Helm](game/helm.w) translates those states into Tidelight actions. With tile focus, camera rotation changes which grid neighbor the D-pad visits. Analog pointing uses HUD coordinates without moving the system cursor. Menus navigate the button rectangles drawn in the preceding frame. [Helm Flight](game/helm_flight.w) and the [controller checks](tests/gamepad.w) feed the same input path at 60 ticks per second without polling physical hardware.

### Scene and rendering

The public entry point is [lib/tureal.w](lib/tureal.w). [game/coast.w](game/coast.w) builds a scene and [game/app.w](game/app.w) drives input and the render loop. Tungsten owns the scene, camera, mesh construction, navigation, UI, audio mixer, game and editor. [native/device.c](native/device.c) bridges Tungsten values to raylib's structs and GPU resources. The graphics backend uses OpenGL and GLSL 330.

- A scene owns its meshes, shaders, texture sets and models. Call `scene.close` when unloading it. Closing the device releases remaining scenes, the audio stream and HUD resources. Multiple scenes can use the same numeric asset IDs.
- `Tureal:Scatter.cell(x,z,count,seed)` returns up to 16 repeatable placements per unit cell as arrays of x, z, scale and yaw in radians. [Foliage](game/foliage.w) rebuilds affected 8 × 8 pages and joins them in chart order by species. Below 29 pixels per tile the overview uses one proxy per planted tile, restoring detail at 34. Stems sway in the color, velocity and sun passes. They receive lighting and stay out of stationary lamp shadows and indirect captures.
- `scene.reserve_instances(n)` reserves up to 65,536 transforms. The default of 8,192 uses 512 KiB each for CPU and GPU matrix storage on first use. Zero selects the original raylib uploader. Oversized draws and other matrix attribute layouts also use raylib. `scene.instance_stats` returns capacity, used slots, hits, writes, bytes and wraps. Changing capacity resets the counters. **F3** shows per-frame reuse and sends on windows at least 830 pixels tall.
- `scene.mesh.patch_stats` returns cumulative attribute writes, bytes, skipped writes and resized meshes. With CPU mirrors, unchanged ranges skip their upload. On resize, the four attribute buffers get new storage under the existing vertex array. `scene.mesh.optimize_patches(false)` selects the original updates for comparison.
- `scene.mesh` streams counterclockwise triangles with world-projected UVs into a static mesh. `upload(id)` completes a batch. `scene.add(id)` creates a transformable node. Coordinates are Y up, with terrain on XZ.
- `scene.batch(slot,imported)` creates a group of copies of one mesh or imported model. Use `scene.instances(group,slot,imported)` to specify a group ID from 0 through 65,535. Append placements with `node.instance(x,y,z,scale,yaw)`. `node.pivot(x,y,z,ax,ay,az,angle)` rotates every copy about a local point and axis in radians. The same pose drives drawing, shadows, culling and picking. Call `node.clear_instances` to reset placements and pose or `scene.remove_group(node.group)` to retire the group. Use `scene.load_model` and `scene.release_model` to manage model slots independently of nodes.
- `camera.sightline(mx,my)` constructs an orthographic ray. Its terrain query intersects the upper face and sides of height columns. To select triangles within a group call `node.pick(ray,top,limit)` with starting and minimum world heights. It returns a placement index and height, or nil. Set `mesh.upload(id,true)` to retain procedural positions for triangle queries. Imported models already have CPU positions.
- `scene.model(id,path)` loads geometry using raylib. The sailing cutter uses OBJ, MTL, UVs, normals and a PNG palette. [Gltf](lib/gltf.w) reads glTF 2 color, metallic, roughness and emissive factors, normal scale, occlusion strength, double-sided faces and [alpha coverage](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#alpha-coverage). If raylib misses a map, Tungsten tries its own image codecs on external files, data URIs and embedded buffer views before committing the model. Failed replacements leave the old model loaded. Rest bounds from `scene.model_bounds(id)` are minimum XYZ followed by maximum XYZ. Alternate UV sets and glTF material extensions remain open.
- Set `node.replace_material = true` for a complete replacement and `node.triplanar = true` for box projection in the stock shader. Tidelight groups instances by model, material and settings. Different groups share the original mesh and texture resources.
- `scene.texture(id,path,channel)` replaces a single map. Channel 0 is the default. `scene.material(id,folder)` replaces the whole set after decoding and uploading all selected maps. Assign `node.texture = id`. Nodes have `tiling` and `strength`, both initially 1. Slots are numbered 0–127 separately for models, shaders and texture sets. Mesh storage grows to 65,536 slots per scene.
- `scene.shader(id,vs,fs)` loads a shader pair. `scene.fragment(id,path)` pairs a fragment with [world.vs](assets/shaders/world.vs). The shipped passes reserve 0 for shadow depth, 1 for land and 2 for water. Follow the raylib GLSL 330 interface in [land.fs](assets/shaders/land.fs). The renderer supplies `mvp`, `matModel`, `lightVP`, `sun`, `time`, `viewPos`, `colDiffuse`, `texture0` through `texture5`, `mapFlags`, `detail` (tiling and strength), `mrFactors`, `emissionFactor`, `seaLevel`, `channelView` and `shadowMap`. Engine-specific material graphs and other shader languages need conversion.

Use `scene.uniform(id,name,values,integer = false)` to bind a GLSL scalar or vector by name. Pass an array of one to four values matching the declared type. The default uploads floats. Set the last argument to `true` for signed integers. The method returns false for an absent or inactive name. Bind parameters again after reloading a shader. Tidelight updates `vessel` in its ocean shader with the cutter's XZ position and heading each frame.

`scene.pixels(id,width,height,buffer,channel = 0)` replaces a map directly from a row-major R8 or RGBA8 ByteArray. Tidelight uploads a single-channel chart to the ocean material when the shoreline changes. The fragment shader measures the distance to nearby land and shallow cells, then draws the surf, shoals and wake in world space. The cutter's hull, rig and curved sails are built by [tools/cutter.w](tools/cutter.w). From this directory run `../../bin/tungsten tools/cutter.w` to generate `build/cutter.obj` and compare it with the bundled model.

For a fragment already in memory, `scene.fragment_source(id,text)` pairs the exact string with the stock vertex program. Compilation must succeed before the old program is replaced. Use `scene.release_shader(id)` to retire an application shader at slot 3 or above while keeping its textures. Rebind users to a different shader before drawing the next frame.

### Animated materials

Use a trusted GLSL 330 function file without a version directive. [Silk](demo/shaders/silk.glsl) and the [pennant](assets/shaders/pennant.glsl) show two ways to bend vertices and update their normals. The file supplies this signature.

```glsl
void deform(inout vec3 p, inout vec3 n, inout vec3 tangent, vec2 uv,
            vec4 color, mat4 model, float t, vec4 params)
```

```tungsten
scene.deform(7,"demo/shaders/silk.glsl","demo/shaders/silk.fs",~1.65)
scene.deform_controls(7,~1.0)
node.shader = 7
```

Choose an unused slot from 3 through 121. Tidelight uses slot 64 for light shafts and 65 for pennants. The last argument to `deform` is a conservative upper bound on displacement along each local axis. It expands culling and shadow bounds before applying the instance transform. Include the entire range of all controls and poses. The function runs after skinning and before optional tagged wind. Keep it deterministic and use the provided time, transform and up to four material controls for animation.

The [loader](native/deform.h) stages the surface, shadow and motion programs together. A failed compile keeps the old material and controls. A successful reload starts a new motion history for that shader. Calling `scene.fragment` on the same slot returns to the stock vertex program. Chart packages still carry fragment source only.

The primary, mirrored, reflection cube, sun and local shadow passes share this function. The shadow pass uses standard material alpha coverage. Custom fragment discard logic needs equivalent mask data. Deforming surfaces receive indirect lighting with compatible materials and stay out of the static voxel bake. Picking uses rest geometry. Packed terrain and static GLB snapshots exclude animated materials.

### Detail and frame profiling

For static geometry, upload a full mesh to slot 16 and a lower-cost version with the same local origin and units to slot 17. This example keeps the larger placement detailed at a wider range of zoom levels.

```text
trees = scene.batch(16,false)
trees.lod(17,20)
trees.instance(1,0,3,~0.75)
trees.instance(4,0,3,~1.5)
```

Call `node.lod(slot,below)` before placing any instances. Supply up to seven alternatives in descending order of pixels per local unit. An orthographic camera projects each placement according to its own scale. [Detail](lib/detail.w) switches back to a finer mesh at 110% of the threshold to keep small zoom changes stable. Drawing, sun shadows and picking use the same choice. Retain CPU positions on every procedural mesh used for picking. Imported alternates must be loaded static models. Skinned models keep their original mesh. Tureal does not generate simplified meshes automatically.

The game divides terrain into 8 × 8 chunks. With 64 or more chunks it retains an overview mesh throughout play. At 21 pixels per tile [DetailStream](lib/stream.w) requests nearby detailed geometry, including a margin for shadow casters. The game builds up to two new chunks per frame, nearest first. Moving away retires active chunks beyond a six-tile margin. Below 18 pixels per tile the overview suffices. An edit invalidates the affected meshes, including neighboring cliffs across chunk boundaries. Chart data stays in memory. Mesh generation and uploads run on the render thread.

The game keeps up to 32 MiB of inactive vertex and sun index buffers in their original GPU slots. The budget counts 108 bytes per triangle plus six for indexed casters. It excludes active chunks, overview meshes, CPU metadata and driver overhead. Each camera move revives all requested slots before admitting newly retired ones in order of last use. The oldest retirements leave first. Edits discard stale inactive slots. Resizing the chart releases the old reserve. Set `coast.reserve_detail(0)` to release all stored detail and disable reuse.

For segmented procedural geometry, use `mesh.upload(slot,false,0,true)` and enable `scene.cell_culling` and `scene.solid_sun`. A full upload can allocate a 16-bit sun index per corner on batches of up to 65,535 vertices with over 25% reuse. Positions and alpha tags must match bit for bit within the same cell. The stock sun pass uses the index only on one-sided solid surfaces whose alpha cannot fall below the cutoff. Partial edits drop the index until a full upload. The color, picking, local-light and motion passes retain their original attributes. `mesh.sun_index_bytes(slot)` reports extra buffer bytes. `scene.solid_calls` and `scene.shared_corners` count indexed draws and repeated corner references. F3 reports that reuse in the game and editor.

The water shader reads one packed texel per fragment within the chart and its two-cell border. [Shore](game/shore.w) stores the nearest occupied columns for dry land and shallow water in each of five rows. A symmetric pair stays encoded until the shader knows which side of the tile contains the fragment. The lookup refreshes on shoreline or tide changes. Use `coast.shore_lookup(false)` for the original scalar field and 25-cell search.

On large charts **F3** also shows the active, stored and queued regions in teal, gold and pink on the navigation inset. Click a new island and return to the first one. Use **N** to show the chart if hidden. The reserve meter counts inactive vertex data only. The [Landfall tour](game/landfall.w) uses this same display. Its graph shows the queue over the first 40 rendered frames of each shot. First ready reports the first frame with an empty queue. The camera can request more chunks as the shot continues.

Press **F3** to see the median and 95th percentile of up to 120 frame intervals, including presentation waits. Sun, color, mirror, post-processing and streaming times measure CPU work and driver calls. The lighting rows show the local shadow face size, total lamp count, faces redrawn, surface voxels refreshed and CPU time in each pass. The **Grid binds / draws** row holds the last lighting capture’s material setups and draw calls through stationary frames. Restored means the last return required no geometry work. The profiler counts submitted triangles and mesh calls separately for the camera, mirror and sun. **F4** toggles `scene.lod_enabled`. Full detail requests all chunks and uses the original model slots. Wait for the queue to reach zero before comparing views. Screenshot capture calls `coast.settle` to finish pending work first.

To test lighting after edits, run these commands from the bit directory with other GPU work stopped.

```sh
./compile --release -o build/edit_lighting tests/edit_lighting.w
./build/edit_lighting
./compile --release -o build/edits_bench tests/edits_bench.w
./build/edits_bench
```

The first test compares fixed-camera images before and after forcing a rebuild at every stage of the tour. The second alternates raising and lowering the same cell. It measures 100 edits per mode in four batches, reversing the mode order halfway through. Each sample includes scene synchronization, mesh uploads, rendering and offscreen completion. Input, presentation, sound, chart history and image capture are excluded. See the [verification record](ROADMAP.md#0190--lighting-during-map-edits) for results and limitations.

To measure the stationary lights on their own, run the following with other GPU work stopped.

```sh
./compile --release -o build/market_bench tests/market_bench.w
./build/market_bench
```

This draws Night Market in Enhanced mode at 1440 × 900 with no stationary contribution, the 40 active low-tide lamps, then 256 lights including 216 synthetic sources. It repeats the same orbit in reverse test order. Each setting gets 180 timed frames after warm-up. The benchmark includes animation, rendering and GPU completion on the offscreen macOS backend. It excludes presentation, interface, gameplay, audio, light uploads and PNG capture. Compare `build/harbor-0.png`, `build/harbor-40.png` and `build/harbor-256.png` at the same pose. Fixture meshes, moonlight and the moving beams remain visible throughout.

The second half forces 20 complete lamp shadow rebuilds per mode at each density. It compares submitting every caster per face, replaying a prepared list with one atlas clear, and replaying with cell visibility tests. All three must produce identical PNGs. The reported frame time includes offscreen GPU completion. The shadow CPU time includes driver calls and any waits they incur. The two measurements overlap. See the [0.20 measurements](ROADMAP.md#verification-record-for-0200) for both benchmarks.

### Virtualized terrain

[PageCook](lib/page_cook.w) takes a depth from 0 to 8 and a square array of little-endian unsigned 16-bit heights. Each side has `32 * 2^depth + 1` samples. See [the basin generator](tools/canyon.w) for a complete example. Compiling Meridian generates `build/basin.tvg` on the first build. Ship this file with the player.

```tungsten
# During asset preparation, with use lib/page_cook
Tureal:PageCook.new(6,heights).write("basin.tvg")

# In a scene using a perspective Lens, reserve 321 page slots
pages = scene.terrain_pages("basin.tvg",32,321,shader,256,60,texture)
pages.batch(16*1024*1024)
# Before shadow and color rendering each frame
pages.update(lens,width,height,~1.5,12)
```

The example spans 256 world units centered on the origin, with heights from 0 to 60. The [scheduler](lib/pages.w) uses the view, viewport size and a projected displacement estimate to prioritize refinements. The threshold is a target in pixels. A hard slot budget takes priority. Only the directory loads up front. Each 2,450-byte page includes a one-sample border for normals. The [device](native/page.h) builds 2,048 indexed terrain triangles and 256 triangles along the edges to hide gaps. `pages.triangles` excludes these skirts.

For static opaque terrain, call `pages.batch` before the first update to allocate one vertex pool plus one 16-bit index pattern. The optional byte limit reduces capacity to fit. The pool needs 43,812 bytes per slot and 13,824 bytes of shared indices. These figures exclude the directory, driver overhead and scattered objects. `pages.buffer_bytes` reports the allocation. Each pass culls pages independently and submits visible ranges with one indexed multi-draw. Use `pages.multi_draw(false)` to measure individual calls with the same selection and buffers. Omit `batch` to retain the original independent nodes and mesh slots.

The renderer keeps the parent visible until all four children are ready. Pages outside the requested set are eligible for least-recently-used eviction. `resident` counts occupied slots, `drawn` counts selected patches before pass culling, `uploads` and `pending` report the latest update, and `reads` counts cumulative payload bytes. See [Rift](demo/rift.w) for page-local instanced vegetation. This path uses CPU selection and synchronous reads. It handles heightfields only. Large camera jumps can temporarily show coarse terrain, and replacement boundaries can pop.

For scattered objects, call `pages.scatter(provider,true)` before the first update. [FirGrove](demo/rift.w) creates one batch with `batch(scene)`. Its `populate(placements,page,bytes,height)` calls `placements.instance(x,y,z,scale,yaw)` for each tree on a newly loaded page. Each page caches its transform matrices on first display until eviction. A batch with per-instance detail selection uses the original placement scales. The renderer repacks the selected leaves in quadtree order when the selection changes. Use this option for fixed placements that share geometry and material. The default `pages.scatter(provider)` retains independent batches. Both terrain and triangle meshes order refinement requests with a [max heap](lib/page_priority.w).

### Virtualized triangle meshes

Cook a local glTF or GLB mesh into a file of independently drawable clusters. Run this from the bit directory, supplying the source file and destination. The last two arguments select the mesh and primitive by zero-based index. Both default to zero.

```sh
../../bin/tungsten -o build/cluster --release tools/cluster.w
./build/cluster model.glb build/model.tmg 0 0
./compile --release -o build/preview-mesh tools/preview-mesh.w
./build/preview-mesh build/model.tmg
```

In the [mesh preview](tools/preview-mesh.w), use the arrow keys to orbit and the wheel to zoom. Press **1** for the root mesh, **2** for cluster colors and **3** for the streamed surface. **F9** switches between multi-draw and separate calls. The preview displays the allocation and actual camera calls. It uses a neutral shader to show the geometry and vertex colors. Append `--capture build/model-shots` to write the same three views as PNGs offscreen.

[ClusterImport](lib/cluster_import.w) reads static triangle primitives in mesh coordinates, with or without indices. It accepts float positions, normals, TEXCOORD_0 and RGB or RGBA COLOR_0. Missing normals are generated from adjacent faces. Assign the material, texture and placement separately. Node transforms, skinning, morphs and material graphs are outside this cooker. To build the same file procedurally, see [Orrery](tools/orrery.w).

```tungsten
# With use lib/cluster_cook. One row per vertex, three indices per face.
# Each vertex holds [x,y,z,nx,ny,nz,u,v,0xRRGGBBAA].
Tureal:ClusterCook.new(vertices,faces,512).write("build/model.tmg")

# Use one scene slot with up to 383 resident pages and 16 MiB of storage.
mesh = scene.mesh_pages("build/model.tmg",32,383,shader,texture)
mesh.batch(16777216)
mesh.place(0,~2.68,0)
mesh.scale = ~1.0
mesh.yaw = ~0.0
# Optional additional rigid placement, with its own scale and yaw.
moon = mesh.instance(2,~2.68,0,~0.22,~0.5)
# Each frame, before rendering, target 2.5 pixels and upload at most 12 clusters.
mesh.update(lens,width,height,~2.5,12)
```

The [cooker](lib/cluster_cook.w) splits the triangle set spatially and simplifies child meshes into parents using edge collapses. Locked boundaries let adjacent clusters refine independently. Hard edges, UV seams, different vertex colors and disconnected triangles can limit simplification. A cluster must fit within 65,535 vertices and 65,535 triangles. Split very dense, seam-heavy primitives before cooking. The TMG1 file contains a 12-byte header, a [44-byte entry](lib/cluster_tree.w) per cluster, then independent vertex and index buffers. A vertex uses 36 bytes and each triangle uses three 16-bit indices.

[MeshPages](lib/mesh_pages.w) loads the directory first. Each update ranks visible branches by estimated projected error. The slot budget includes the coarser levels. A parent remains on screen until both children are resident. Offscreen branches retain coarse coverage for shadows. Unneeded pages can be evicted. Check `resident`, `drawn`, `uploads`, `pending`, `evictions` and `reads` (payload bytes). `triangles` counts the selected geometry and `covered` counts the source faces it represents.

Call `mesh.batch()` before the first read to put a rigid opaque object in a single scene slot. An optional ceiling, in bytes, reduces the slot count when necessary. Check `capacity` and `buffer_bytes` after allocation. [Storage](lib/cluster_storage.w) reserves the root, chooses a common stride for interchangeable blocks and assigns larger pages exact permanent ranges. Page starts align to a 36-byte vertex, with 16-bit indices directly after the vertices. The ceiling covers GPU payload storage, excluding the CPU directory and driver overhead. Omitting `batch` keeps the original consecutive scene slots, one per resident page.

`mesh.instance(x,y,z,scale,yaw)` requires a pooled mesh and returns a scene node. Set `place`, `visible`, positive uniform `scale` and `yaw` on copies before `update`. The main placement stays active. The selector ranks each branch by its largest visible projected error across all copies. `mesh.detail_limit(n)` adjusts the shared page budget from 1 to `capacity` while leaving allocated storage warm.

Each placement selects its own complete set of resident pages by default. It can use a coarser parent while another placement draws its children. The smallest projected error accepted for refinement determines the cutoff. Increasing `mesh.detail_guard` from 1 to 4 divides that cutoff by four, down to the requested pixel threshold. This retains more of the available detail on small objects without extra requests. The demo uses 4 for the reflective ornaments. Set `mesh.per_instance = false` for the shared selection. Both modes retain per-object transforms, culling and motion history.

`mesh.drawn` and `mesh.triangles` describe one copy at the shared detail level. `mesh.primary_triangles` describes the main placement. `mesh.placed_drawn` and `mesh.placed_triangles` sum the actual selections over `mesh.active_placements` before pass culling. Hidden copies count only in `mesh.placements`. For final camera and sun totals across the scene, read `scene.submitted` and `scene.casters`. Run [tools/bench-placements](tools/bench-placements) for paired 1080p checks.

For repeated meshes with many small submissions, call `mesh.index_cache(16777216)` once after `batch`. This enables a separate 16 MiB GPU reserve. Configuring it before the first read avoids a one-time synchronous read of the current mesh. The engine keeps a CPU copy of the resident and retained indices rebased to their physical vertices. Each pass can reuse the same [packed index ranges](native/page_indices.h) across placements and frames. The original page order is preserved. An oversized selection falls back to the original multi-draw. Per-page color uniforms and individual draws still use the original indices.

`mesh.index_bytes` gives the separate reserve. `mesh.pack_indices(false)` bypasses it while keeping the storage warm. Pass `true` to resume. `mesh.index_stats` returns nil without a cache. With one, it returns cumulative counts of original ranges, submitted ranges, cache hits, entries written, bytes written, buffer wraps and fallbacks, followed by current CPU cache bytes. A single multi-draw call can contain many ranges. The extra GPU writes are independent of the file reader's transfer limit. Use `mesh.audit_indices(true)` only in verification runs. It synchronously reads both GPU buffers to compare every effective index and returns the cumulative count checked. Pass `false` to end the audit. [tools/bench-indices](tools/bench-indices) separates verification and pass measurements from the timed flights.

Treat the file as immutable for the life of the stream. When a page with a permanent range leaves the resident set its bytes can be used again. `retained_bytes` counts those inactive payloads. `hits` and `saved_bytes` count restorations in this update. `restores` and `avoided_bytes` are cumulative. A hit takes one place in the update budget and consumes zero upload bytes. Separate writes and forced reads remain available for comparison with `mesh.map_uploads = false` and `mesh.reuse = false`.

The [selector](lib/cluster_selection.w) reuses typed Tungsten arrays for the priority queue and requested cut. Each pass culls the active pages independently. `mesh.multi_draw(false)` switches to separate calls using the same buffer and material. Set it to `true` to group the visible ranges again. `mesh.colors = true` uses separate draws for materials with a per-page `detail` uniform. Motion vectors require a matching placement and page upload in the previous primary view. Replacements and newly visible pages have no object history.

Call `mesh.stream(524288)` once after creating the mesh to enable [background reads](native/page_reader.h). This loads the root synchronously and starts a reader owned by the scene. The limit is the number of uncompressed vertex and index bytes that may be uploaded per update. It must cover `mesh.tree.max_page`, the largest non-root page. The root is outside the frame budget. Each update also honors its cluster count limit. The reader queues at most 32 requests or twice the byte limit, whichever fills first. Stale requests are discarded on completion. All GPU operations stay on the render thread.

Use `queued` and `queued_bytes` for outstanding work, `uploaded_bytes` for the latest update, `discarded` for stale completions and `resident_bytes` for the payload in live slots. Without `stream`, reads remain synchronous for deterministic captures. A rapid move can show a coarser surface while detail arrives. These opaque nodes participate in the sun shadow and planar reflection passes. They receive indirect lighting, with no contribution to the cached room probe or static local shadow maps.

### Perspective mist and contact shading

```tungsten
film.mist(~0.019,~7.0,~8.5,~175.0)
film.occlusion(~1.65,~2.65)
```

[Film](lib/film.w) accepts the extinction per world unit, base height, height over which density falls by a factor of e, and maximum ray distance. The [aerial shader](assets/shaders/aerial.fs) integrates 32 intervals to the visible surface with exponential transmittance. Each interval tests the sun shadow map when shafts and shadows are active. The regular display haze is bypassed while this mist is on. Set `film.mist(0)` to disable it.

Contact shading takes a radius in world units and a gain. A 16-sample spiral uses reconstructed positions and tangents from the camera depth buffer. It fades out as the projected radius shrinks from 16 to 8 pixels. Set `film.occlusion(1,0)` to disable it. This screen-space approximation darkens the composited scene color. Occluders outside the frame, transparent surfaces and objects hidden behind the first depth layer cannot contribute. Orthographic views keep their own `film.contact` control.

Both effects are off by default. They share a scene-resolution HDR surface allocated on demand (15.82 MiB at 1080p), participate in temporal accumulation and leave the original color available for the transparency mask. They affect the primary view only. Reserve shader slot 122 when using either effect.

### Temporal anti-aliasing

Call `film.antialias(true)` to enable the [temporal resolve](assets/shaders/temporal.fs) for a perspective or orthographic camera. [Film](lib/film.w) starts with an unshifted frame, then cycles through eight centered subpixel offsets on the main camera. Two full-resolution RGBA16F surfaces alternate between the previous and current resolved image. The fourth channel stores view depth or a negative value for unreliable history. The resolve runs before bloom and the final display filter. UI drawn after Film stays sharp.

The shader reprojects each pixel through the previous camera and discards history outside the image or at conflicting depths. At native resolution the default filter tests each contributing texel before interpolation and limits the old color using the current pixel and its four axial neighbors in compressed YCoCg. Large camera changes, projection switches, viewport changes and toggling the effect restart accumulation. Call `film.reset_history` at a cut or after replacing scene content.

Reconstruction is on by default when temporal AA is active. Where history is unavailable the shader samples the jittered image back at the stable center. It checks velocity and transparency at that center and at the rasterized sample. Strong transparency invalidates the next frame’s history there. Velocity disagreement, faster motion and the fractional part of the reprojection offset determine how strongly to favor the reconstructed center over past frames. Call `film.reconstruct(false)` for the previous algorithm. Changing the setting resets history.

After rendering, `film.history_view(0.5)` replays the latest resolve on the left half of the display using its original camera, jitter and source textures. Coral indicates fresh color, blue indicates low reuse and mint indicates strong reuse. Brightness follows scene luminance. The replay runs only when requested and never writes to the two history surfaces. It returns false without a valid temporal frame or during a velocity or reactive diagnostic.

Use `film.mirror_scale(divisor)` before resizing to choose full (1), half (2, default) or quarter (4) of each scene dimension. Sizes round up. Read `mirror_width` and `mirror_height` after rendering. The game exposes this choice under **Graphics → Reflection scale** when Sea reflections is on. Use `film.mirror_view(fraction)` after rendering to show the undistorted source on the left of an orthographic view.

Automatic resolution retains up to 64 MiB of idle raster targets per scene. Set `film.reserve_targets(bytes)` to change the cap or use zero to release the reserve and disable reuse. `reserved_bytes` estimates inactive color and depth attachment payloads. Driver overhead and active targets are extra. `target_hits` and `target_allocations` are cumulative for the scene. Returning to a fixed scale drops the reserve.

Use `film.render_scale(percent)` with an integer from 50 to 100. With `film.antialias(true)` the resolver uses five filtered taps to reconstruct the current color. It weights jittered samples by their distance from the output center. Where the interpolated previous depth fails the surface test, it checks the contributing samples separately. It keeps supported history and rejects the rest. Motion is evaluated in output pixels. Half-resolution reflections follow the raster. Use `film.viewport` for material uniforms derived from fragment coordinates. The HUD, bloom chain dimensions, temporal history and exported photo dimensions follow the display.

Use `film.render_scale(0)` for Auto or `film.render_scale(-1)` for Fast. Before each draw call `film.frame_time(ccall("w_tu_interval_ms"),ccall("w_tu_backlog"))`. The interval runs from the end of one frame to the next. On a Mac window the device counts prior frames pending just before swap. This count saturates at eight. The marker query uses a zero timeout. Offscreen and unsupported windows report −1 for the queue and retain timing-only feedback, as does `film.frame_time(ms)`.

The [controller](lib/dynamic_resolution.w) skips eight frames after changing scale. Over the next 30 frames it counts delays past 18.5 ms when earlier work is pending or the queue is unknown. A delay past 33.33 ms with pending work counts twice. Two or more pending frames count once even on time. At six points Auto reduces the raster one step through 100, 83, 75 and 67%. Fast can react after 12 frames and uses 100, 83, 67, 58 and 50%. Fast trades more fine detail for lower pixel cost. Both preserve temporal history. Four consecutive windows with at most one late frame and one point each allow an upgrade. Failed upgrades extend the delay up to 16 windows. `film.scale_mode` returns the requested policy and `film.percent` the actual scale. Fixed changes reset history when dimensions change.

**F12** shows the last 120 completed intervals in Tidelight, including the editor and tours. **Shift+F12** holds the graph without pausing the simulation. Point at a bar to inspect it or leave the chart to select the peak. Bars cap at 50 ms. A white tip indicates clipping. Orange marks below the graph show prior frames pending. Work includes simulation, drawing and driver stalls. The remaining bands show flush and marker overhead, the limiter, then swap and event processing. Offscreen the last band measures GPU completion. On other window platforms raylib includes its limiter in the final band. None of these is an isolated GPU pass measurement.

Mac windows target 60 Hz using absolute deadlines. The device flushes the last draw batch, sleeps in progressively shorter intervals and lets raylib swap and poll input. After a long stall it starts a fresh interval. The separate offscreen capture path uses a GPU wait and no frame limiter. Other window platforms retain raylib’s limiter.

For an offline reference call `film.supersample(5)`, then render normally. The side length can be 3, 5 or 7. The mode overrides temporal AA until `film.supersample(1)` restores normal sampling. Film reuses its two history surfaces for a running average in RGBA16F. The primary camera alone moves across the subpixel grid. Reflections, lighting, geometry and time are held fixed. The center sample runs last so depth-dependent display effects use the normal projection. For orthographic game rendering the averaged samples retain the material’s display RGB convention.

With TAA active, `film.velocity(1)` is the default. The [motion pass](native/motion.h) matches node identity, source instance index and joint palettes across primary views. For moving opaque and masked geometry it records displacement and previous depth where the surface matches the main depth buffer. Static pixels fall back to the camera transform. Call `node.reset_motion` when reusing a node for a different object. The page cache does this on replacement. Preserve instance order when updating a batch. The [shared wind function](assets/shaders/wind.glsl) evaluates tagged vertices at both timestamps with their respective transforms. Use `scene.deform` for custom vertex motion. Animated textures and unrelated vertex programs still need their own tracking.

Use `film.velocity(0)` for camera-only tracking or `film.velocity(2)` to inspect directions in color. For diagnostics, `film.vector(x,y)` reads back horizontal and vertical movement in pixels (positive right and down) plus previous view depth. It returns nil where no object vector was written.

Call `film.flow_view(0.5,1.0)` after rendering and before the HUD for a half-screen view of the current object motion. The first argument controls the width from the left. The second multiplies display-pixel displacement for visualization. The shader samples one arrow per 32-pixel cell and compresses its length logarithmically. Teal moves right and orange moves left. Motion includes the camera's contribution on tracked surfaces. A cut clears the field. This overlay leaves the temporal history alone. `film.redisplay` repeats the last display pass while the scene stays paused and returns false when the output size changes or history was reset.

Direct replay groups adjacent moving meshes in submission order. Each draw carries up to 128 transform pairs in a 16 KiB uniform block. Mesh, culling mode, wind, deformation program and both skin palettes must match. Streamed pages retain their multi-draw ranges. Single instances and materials without the paired variant use the regular shader. `film.moving` counts submissions before grouping and `film.motion_calls` counts actual calls. Set `film.batch_velocity = false` to replay each mesh separately without discarding history.

When blended or additive surfaces are queued in the main view, Film lazily allocates one additional RGBA16F surface and copies the opaque color before blending. The resolve uses the color change to reduce history weight and rejects the previous depth where a bright effect disappears. This helps objects with transparency without assigning them a single velocity. Dim overlays, intersecting layers and subpixel effects can still leave artifacts. Disable with `film.reactive = false`. Use `film.velocity(3)` to inspect the affected regions in gold. Camera-only mode bypasses this pass.

The [motion replay](native/motion.h) evaluates each animated vertex against both sets of controls, joint palettes and instance transforms. Direct replay uses existing vertex arrays and binds the depth texture once. Set `film.direct_velocity = false` for the material-based fallback. For offline profiling only, set `film.motion_timings = []`. Each entry contains the moving draw count, submission time in milliseconds and total time through GPU completion in milliseconds. These waits perturb normal frame timing. Set the field to `nil` to stop collecting samples.

### Hardware ray tracing

[Hardware](lib/hardware.w) draws the current scene through a perspective lens. The Mac backend requires macOS 14 or later, the Apple9 GPU family or later and Metal ray tracing support. It compiles [the shader](assets/shaders/hardware.metal) on the device. `TUREAL_DISABLE_METAL=1` selects the portable demo path.

```tungsten
rt = scene.hardware
if rt.available?()
  rt.percent = 100
  rt.samples = 1
  rt.pipeline = false
  rt.render(lens,time)
else
  film.render(time,lens,0,0,~242.0)
```

Call inside the normal drawing frame. Update streamers and poses first. Every visible node participates, including off-camera instances. Mesh LOD follows the full-detail perspective path. Paged geometry uses each placement's selected cut. A shader-only sky enclosing the camera can set `node.trace_visible = false` to use the analytic sky. Use `primary_visible` for camera visibility and `casts` or the optional `trace_casts` override for shadow visibility.

By default, hit shading interpolates vertex color, normals and UVs, then applies the albedo texture and base color. Indexed glTF materials and procedural meshes share a Metal shader. `node.ray_material(mirror,glow,color,projection,texture,tile)` supplies overrides. The projections are 0 for mesh UVs, 1 for a sphere centered at the mesh origin, 2 for box mapping and 3 for local XY. Set texture to -1 to remove the node map. `rt.textured = false` disables the sampled RGB contribution while retaining alpha tests. Choose one or four samples per pixel. Live pipelining can present the previous frame. Use synchronous rendering for exact readback.

The renderer builds one triangle acceleration structure per mesh or page and refits the instance tree when only transforms change. Geometry edited through the mesh API gets a new revision. Skinning uses the CPU pose for the hardware mesh and recomputes face normals. The backend copies new GL geometry and maps into Metal. The Metal kernel writes its finished color into an IOSurface shared with the window compositor. A completion check protects the GL read and a fence protects Metal reuse. Up to three surfaces rotate. If sharing is unavailable, or `TUREAL_COPY_TRACE=1` is set, the renderer uploads the completed image through raylib. It supports shadowed sunlight, point lights and spots, two mirror continuations, cutouts and bounded colored transmission. Metal and GL use separate shader programs. The CPU query API below remains independent.

Set `rt.interactive = true` for the live Metal shader. The default is reference shading. Both modes trace a primary ray for every pixel at one sample, including textured hits, direct shadows, glass boundaries, fog and caustics. The live mode halves the main fog integration budget to eight samples per segment. Mirrors with strength at least 0.5 trace one textured hit with simplified sunlight and haze. Weaker mirrors use a dim sky reflection and glass uses sky for its Fresnel reflection. The reference mode can trace two mirror continuations and a scene reflection at the first glass entrance. Switching modes invalidates the image while allowing unchanged light volumes and photon maps to survive.

At one sample the reference shader can specialize for opaque shadow casters and closed glass. Metal reports the side of each shadow intersection directly, saving the vertex and texture work needed for a visible hit. The renderer checks all instances, even those off camera. Cutouts, refracting sheets and blended shadow casters outside closed solids select the general pipeline. Set `TUREAL_GENERAL_TRACE=1` before launch to compare the general pipeline on the same flight.

During the specialized flight the GPU groups shadow queries when at most 19 lanes in a SIMD group need the same light. A second dispatch traces these rays through the same scene, including colored glass absorption. Pixels without queued work finish immediately. A pixel with one queued shadow finishes in the visibility pass. For two or more, the last ray submitted owns the partially shaded color and pixel address. A final indirect pass follows those lists and adds the remaining contributions before tone mapping. Both indirect passes use the same GPU-produced count and neither scans all screen pixels. Reflections and transmitted rays keep their original bounce and sampling limits. A closed glass boundary needs the normal and the medium properties. Only a surface whose albedo is used, such as an object seen in the glass, needs texture sampling on this path.

`rt.shadow_limit` controls the maximum number of deferred rays. The default is 1,048,576, with a maximum of 2,097,152. At 1080p the default scratch space occupies 44 MiB for queued rays and 16 MiB for the partial colors and pixel addresses, shared between submissions. A ray beyond the limit runs inline. The renderer uses the inline pipeline for a zero limit, targets over 2,097,152 pixels, or an unavailable scratch buffer. Live shading, four-sample stills and the general pipeline always use inline shadows.

#### Solid glass and drifting fog in Metal

Configure once before drawing. This example assumes a glass node with blend coverage and a spotlight aimed at a receiver eight world units away.

```tungsten
pane.solid_glass(~0.22,~0.95,~1.0,~1.52)
pane.metal_deform("demo/shaders/flutes.metal",[1,-1,1,0])
scene.caustics(spot,[pane],8,384,~1.0,~0.25)
rt.medium([-12,0,-12],[12,16,12],~0.025,~0.85,3,32)
```

- **Solids.** For a watertight mesh with outward winding, `node.solid_glass(r,g,b,ior)` specifies the transmitted RGB fraction per world unit. Metal finds each boundary on the deformed mesh, including back faces, and follows Snell refraction or total internal reflection. A stack tracks up to four overlapping instances. The last material entered wins. The camera can start inside one solid. Keep each closed shell in one mesh instance. Reversed winding, open seams and features thinner than the 0.001 world-unit ray offset can produce incorrect exits. The surface uses an approximate Fresnel term with one scene lookup at a primary entrance. Use `node.glass(r,g,b,ior,thickness)` for the previous thin sheet model. The portable path retains its sheet optics.
- **Deformation.** A source file defines `void deform(thread Vertex &v, uint index, float time, float4 controls)`. See the [vertex layout](assets/shaders/deform.metal), [lens](demo/shaders/flutes.metal) and [ribbons](demo/shaders/ribbons.metal). Write local positions, normals, UVs or RGBA bytes. Update normals when bending a surface. Each invocation starts from the original vertex after any CPU skinning. The compute pass writes a private buffer and refits the mesh before tracing. Independent mesh refits use one Metal encoder with separate scratch ranges. The renderer ends the batch before reusing a range or updating the instance tree. A node's instances share a pose. Separate nodes can run different programs or controls on the same source. Call `pane.metal_controls([1,1,0,0])` to update the four values or `pane.metal_deform(nil)` to remove the hook. Programs compile once per path per scene. Topology stays fixed.
- **Light transport.** `medium` takes two world corners, extinction per world unit, scattering albedo, order count (1–6) and cells per axis (8–96). The grid stores isotropic light from the sun, scene lamps and projectors. Further orders exchange light through six shadow-tested neighbor links. The ray shader integrates the clipped part of each segment, including reflections and refractions. Pass zero extinction to remove the volume. Set `rt.transport = false` to bypass it temporarily.
- **Density.** Call `rt.density(values,side)` with a cubic `f32[]` of nonnegative multipliers, side 2–128, in `x+side*(y+side*z)` order. The call snapshots the data. Submit a changed lattice with another call. `rt.drift(x,y,z)` translates it in fractions of the world box with periodic wrapping, without another upload. `rt.heterogeneous = false` temporarily selects a uniform medium. `rt.density(nil)` removes the lattice. See [the ground fog generator](demo/beacon.w).
- **Caustics.** Up to four `scene.caustics` and `scene.add_caustic` projectors trace through the selected solids or sheets, testing scene geometry on the way to the receiver. For sheets the exit follows the original triangle orientation and thickness is in world units. Concentrated light adds to opaque surfaces within the configured depth tolerance. Use separate projector lamps to avoid duplicate lighting. `rt.caustics = false` removes their focus. `rt.refraction = false` straightens transmission and disables the focus too.
- **Reuse.** Unchanged geometry, material, light and medium inputs allow camera moves without rebuilding the volume or photon maps. Identical synchronous frames retain the last image, including across UI changes. Dynamic geometry, sampled textures and lighting invalidate the cached result.

`rt.stats` reports unique meshes, placements, placed triangles, mesh builds, instance tree action (0 unchanged, 1 refit, 2 rebuild), maps, GPU milliseconds and CPU wait milliseconds. Indices 8–12 give deformed vertices, mesh refits, volume cells, projector sample slots before circular clipping and reuse (0 recomputed, 1 lighting retained, 2 image retained). Index 13 is 1 for a shared image. Index 14 counts uploaded density samples. Indices 15 and 16 are the traced width and height. Index 17 is 1 for live shading and 0 for reference. Index 18 is 1 for the specialized reference pipeline. Index 19 gives the actual sample count. Indices 20–22 give shadow queue capacity, batched rays and overflow rays traced inline. These describe the returned image, which can lag the latest submission by one frame. See [solid glass tests](tests/metal_solids.w), [coverage tests](tests/hardware.w), [transport tests](tests/metal_transport.w) and [the 1080p study](tests/metal_flight.w).

### Ray tracing

Register the meshes that can be hit by rays, including those outside the view. Use the original positions from an imported model or retain a procedural mesh with `mesh.upload(slot,true)`. Set `node.primary_visible = false` for a light card that appears in traced reflections but stays out of the camera image. The primary camera can also have a separate `scene.view_nodes` list. The geometry index uses full-detail triangles in world coordinates, applied instance transforms and skeletal poses.

```tungsten
rays = scene.rays
rays.add(mirror,[~0.82,~0.91,1],~0.94)
rays.add(lamp,[1,~0.5,~0.2],0,4)
hit = rays.cast([0,1,5],[0,0,-1],100)
if hit != nil
  << hit.point
  << hit.normal
blocked = rays.occluded?([0,1,5],[0,0,-1],3)
```

The material arguments are linear RGB, mirror fraction and emission multiplier. `cast` and `occluded?` normalize the input direction. Distances are in world metres, with a default minimum of 0.0001. A hit identifies the node, instance and triangle, distance, position, facing geometric normal and barycentric weights. A miss returns `nil` from `cast`. Use `rays.remove(node)` or `rays.clear` to withdraw geometry.

Use `#include "rays.glsl"` in an opaque fragment program for the same index on the GPU. `traceClosest` and `traceOccluded` take an origin, unit direction and minimum and maximum distance. The first also takes an output `RayHit`. `traceRadiance` adds directional lighting, visibility, emission and a configurable number of specular hits. See [Mercury](demo/shaders/mercury.fs) and [the CPU and GPU test](tests/ray_index.w). The ray library uses texture unit 10, shared with planar mirrors and previous peel depth. Use a separate material for those passes.

The scene updates the tree at the start of depth rendering. CPU queries also check for changes. Unchanged poses reuse the tree. Moving vertices update its bounds without repartitioning. Set `rays.refit = false` to compare full rebuilds. Use `scene.invalidate_geometry` after overwriting a retained mesh in place. The counters `rays.builds`, `rays.refits`, `rays.triangles` and `rays.ms` expose the cost. The implementation expands instances up to 1,048,576 triangles and 65,536 registered nodes. It treats triangles as opaque and double-sided. GPU-only vertex deformations, texture maps and alpha tests are outside this intersection model.

### Transparency and lights

`node.coverage("auto")` uses the glTF material or a 20% mask for other meshes. Override it with `node.coverage("mask",~0.5,true)` for a 50% cutoff with both faces drawn. Other modes are `"opaque"`, `"blend"` and `"add"`. The stock shader multiplies translucent alpha by `node.opacity`, initially 1. Masked pixels use the same cutoff in the sun shadow pass. Blended and additive primitives test against solid depth and skip depth writes. By default the renderer sorts them back to front across all visible instances by transformed mesh center. Intersecting surfaces or concave shells can still overlap incorrectly. `scene.transparent` counts queued primitives.

Enable `node.transmission = true` for a blended mesh or a glTF model with blended primitives. Register the node in the [world volume](demo/README.md#using-the-volume) to attenuate higher scattering orders and track changes to the opacity, texture and pose. Sun and local shadows use stable spatial sampling. Blended primitives default to casting no shadows and additive effects always let light through. For cached shadows outside the volume, invalidate the old and new caster bounds when editing the material.

```tungsten
silk.coverage("blend",~0.5,true)
silk.transmission = true
silk.opacity = ~0.85
film.world_volume(-16,-8,-16,~0.5,[],[silk])
```

Use `glass` on a blended node to enable RGB transmission, including through sun and local shadows. The first three arguments give the filter at unit optical density, followed by the refractive index (1–4) and slab width in world units (0–1000). For alpha `a` the fraction transmitted in each band is `(1-a) * max(filter,1e-8)^a`. Width affects displacement only. The defaults of index 1 and width 0 leave rays straight. `pane.clear_glass` removes the filter and refraction and leaves `transmission` enabled.

```tungsten
pane.coverage("blend",~0.5,true)
pane.opacity = ~0.25
pane.glass(~0.002,~0.55,~1.0,~1.52,~0.35)
scene.transparency_layers(3)
film.world_volume(-16,-8,-16,~0.5,[],[pane])
```

The primary Film view peels four depths per pixel automatically for glass. Set `scene.transparency_layers(1)` through `scene.transparency_layers(8)` to select a budget, including for ordinary compatible blends. Use `scene.transparency_layers(nil)` to restore automatic selection. With excess layers the nearest and the farthest layers that fit survive. Equal depths collapse. A one-layer budget keeps the nearest. By default, screen-space displacement is limited to 48 raster pixels on each axis. Opaque foregrounds reject displaced samples and refraction fades at the edges. Use `scene.crop_glass = false` to compare with the full-frame reference. `scene.peel_pixels` counts composite pixels and `scene.peel_pixels(true)` counts extra copied pixels.

For a deep stack of intersecting surfaces, call `scene.weighted_transparency(true)`. One additive pass accumulates weighted light and displacement, opacity and RGB optical density. The resolve samples the background once. Layer count is unbounded by the peel budget. Weights approximate visibility, so use `scene.weighted_transparency(false)` for a small number of sharply ordered refractors.

```tungsten
scene.reflection.room([0,1,0],[-12,-6,-2,12,6,6],256)
scene.offscreen_refraction = true
scene.weighted_transparency(true)
spot = Tureal:Light.new(16,[48,48,48],11,16).place(0,0,6).aim(0,0,-1)
scene.caustics(spot,[pane,blocker],8,512,~1.0,~0.25)
```

The room probe captures six HDR faces without the refracting glass. With offscreen refraction on, the displacement limit becomes half the raster width. Where samples leave the image or hit an opaque foreground, a box-corrected lookup estimates the background. Set `scene.reflection.cached = true` only when the surroundings stay fixed. Without a ready probe the image fades to the undisplaced sample near its edge.

The spotlight projects onto a plane perpendicular to its axis, eight metres away in this example. The remaining arguments set map size (32–1024), gain and receiver tolerance in metres. Supply the glass and opaque blockers in the lamp cone, including those outside the camera. The closest refractor uses its shading normal at entry and a flat back face aligned to the projector. The additive result affects opaque surfaces within the receiver band. A dedicated projector avoids counting the direct light twice. Call `scene.add_caustic(other_spot,[second_pane],6,256,~0.8,~0.3)` to add another projector. Up to four lights have independent poses, caster lists, map sizes, receiver distances, gains and tolerances. A single pass sums their contributions. `scene.caustics` replaces the whole set. Use `scene.receiver_only = true` to hide its refractors from the main view, or `scene.caustics(nil)` to disable it.

`scene.cache_caustics = true` reuses the light map when emitter and tracked object state match. Check `scene.focus_updates` for actual redraws. Call `scene.invalidate_geometry` after editing a mesh in place. Leave caching off for untracked time-dependent shader inputs.

Custom shaders can include `layer_air.glsl` and call `glassLayer` with light and transmission outputs at locations 0 and 1 as in [Prism](demo/shaders/prism.fs). The include reserves output 3 for weighted moments. The stock land material and [Beacon silk](demo/shaders/veil.fs) also support peeling. Direct draws, mirrors, probes and queues containing additive effects or incompatible shaders use mesh sorting, with ordinary straight alpha in place of eye-ray filtering and refraction.

With a full-screen camera volume using single scattering or world transport, compatible blended surfaces sample fog at their own depths. For ordinary straight alpha apply `layerAir(color,length(viewPos-world))` to linear radiance. Comparison wipes, isolated scattering and separate camera-space multiple scattering apply fog after transparency using opaque depth.

Set `scene.night` between 0 and 1 to blend into moonlight. Add up to twelve [lights](lib/light.w) to `scene.lights`. A point light needs a radius and linear RGB intensity. Supply inner and outer half-angles in degrees for a spot.

```text
lamp = Tureal:Light.new(~8.0,[~12.0,~7.0,~2.0],5,12)
scene.lights.push(lamp.place(3,2,1).aim(1,-~0.3,0))
```

For up to 256 additional stationary lights, pass an array of placed lights to `scene.stationary(lamps)`. Call it again after changes or pass `[]` to clear. [LightGrid](lib/light_grid.w) takes a snapshot and bins each light into all overlapping XZ cells. The land and sea shaders test distance and cone per fragment. The main and reflected views share the same texture. Check `scene.light_grid.peak` for the largest number of candidates in one cell and `references` for the total across all cells. Lights that overlap heavily still cost more to draw.

The stock [land shader](assets/shaders/land.fs) shows how to read `lightBounds` and `lightAtlas` for custom fragments. The four bounds values hold the XZ origin, reciprocal cell size and grid side length. Zero side length means there are no stationary lights.

Use `lamp.source_size(factor)` to scale the apparent disk radius from 0 to 16 times the scene filter. The default multiplier is 1. Set it before publishing a stationary list or change a moving light directly. For a stationary size edit, `scene.source_size(index,factor)` updates one slot in the current snapshot without rebuilding the map or bins. Publishing a new list replaces these edits. The `emitter` radius still controls which geometry gets excluded around the source. The stock shader packs the widths of 256 stationary and 12 moving lights into 67 vec4 uniforms, in shadow atlas order.

Tidelight selects the eight closest lit towers to the camera center and adds a harbor lamp and a traveling lantern at dusk. The [beam shader](assets/shaders/shaft.fs) draws additive slices through the mist. A single direction steers each beam and its spot on land and sea.

Custom shaders can read `baseFactor`, `opacityScale` and `coverage` (mode 0–3, cutoff, normal scale, occlusion strength). The fragment must implement discards and output alpha. The moving light inputs are `night`, `lightCount` and three vec4 arrays of length 12. `lightSource` stores position and radius, `lightDirection` stores axis and outer cosine, and `lightPower` stores linear RGB and inner cosine. Both cosines are below −1 for a point light.

### Local shadow maps

Enable [local shadows](lib/local_shadows.w) on a scene using `scene.local_shadows.resolution(128)`. New scenes default to zero. A shadowed point or spot light uses six views of its surroundings so the cone can turn without changing the captured geometry. A scene can hold 256 stationary sources and 12 moving sources at once. The atlas reduces the requested face size by powers of two when needed to fit a 4096 × 4096 texture. Inspect `pixels`, `faces`, `rendered`, `calls`, `triangles` and `ms` on the shadow object for the actual resolution, faces updated, lamps updated, geometry submissions and CPU time.

```text
atlas = scene.local_shadows
atlas.resolution(128)
atlas.cached = true
lantern = Tureal:Light.new(5,[~3.0,~1.1,~0.4]).emitter(~0.12)
scene.lights.push(lantern.place(2,1,3))
```

- Uncached scenes render all faces with the current poses and animation time. In cached scenes, report changed geometry with `scene.invalidate_bounds` as described below. Use `scene.invalidate_geometry` when an edit has no known bounds. Position, range and emitter radius changes automatically redraw the affected lamp. Replacing a stationary lamp still requires publishing the list again.
- Set `atlas.track_poses = true` and mark moving nodes with `node.moving_caster = true` to track their world bounds automatically. Tidelight uses this for skinned crew. Bounds include the current joint transforms, model transform and deformation margin. For manual tracking call `atlas.track(x,y,z,radius)` or `atlas.track_box(bounds)` before each depth pass. Old and new footprints both count, so leaving a light's reach clears the old shadow. The cached pass uses full model detail for a stable silhouette. Wind on static scenery is frozen at time zero.
- Tidelight enables `atlas.range_culling` and `atlas.indexed`. The first rejects boxes entirely outside the lamp sphere. The second shares the sun's existing index buffer for segmented, one-sided geometry with guaranteed opaque coverage. Enable segment culling and request a sun index at upload for that path. Read `atlas.indexed_calls` and `atlas.shared_corners` after rendering. A custom replacement for depth slot zero disables both shortcuts and invalidates the cached maps.
- Call `scene.lamp_panorama(index,x,y,width,height)` after the camera pass to draw a 360° view of the current lamp distances. Use a 2:1 rectangle and zero-based indices in atlas order, stationary lights first. It returns false for missing shadows, an invalid light or an unavailable shader. The view uses the same lookup as the material shader and requires no CPU readback.
- With `atlas.layered = true`, mark tracked moving objects with `node.moving_caster = true`. The engine stores a second atlas of static geometry. Each affected face first copies back the static color and depth, then draws only moving objects. This uses an extra color and depth attachment at the same resolution. The [Meridian demo](demo/observatory.w) uses this for its rotating rings.
- Tidelight enables `atlas.auto_layers`. With caching and a tracked animation box it can retain an additional static layer up to 2048 × 2048, about 32 MiB. Automatic mode retries with a single atlas on allocation failure. The explicit `layered` switch overrides the automatic limit. Mark moving casters in both modes. The engine automatically tracks the bounds of deformed materials.
- Grouped restores copy static gaps along with the selected tiles, budgeting at most four times the selected area. The current and previous moving footprints both belong to the selection. All restores finish before the moving draws. Set `atlas.coalesce = false` for individual face restores. Read `using_layers`, `copies` and `copy_pixels` after rendering. Only the first six tiles per active light in the row-major distance atlas have defined contents. The diagnostic `snapshot` performs a synchronous readback.
- `atlas.filter(radius, boundary)` sets the apparent radius in world units for stock surface shaders. Zero selects four comparisons throughout. The optional boundary is the first filtered camera raster column and scales with the planar mirror. Tidelight uses 0.10 tile. Eight search taps estimate a blocker plane. Twelve bilinear comparisons filter the penumbra with fresh cube projections at each tap. Very dim contributions and near-grazing receivers retain the fixed filter. Wide penumbrae are capped, small occluders can be missed and this filter does not change the beam or diffuse transport. `scene.light_grid.lamp_channel(x,z)` returns a diagnostic channel for the nearest stationary lamp, or zero for an empty grid.
- `node.casts = false` excludes all shadow passes. `node.local_caster = false` excludes local maps and the diffuse surface grid. Tidelight tracks the crew, while moving boats, birds, rotors, looping model animations and decorative lamp housings are excluded from local casting. Those objects can still receive light and shadows. A light's `emitter(radius)` excludes geometry within that distance of its center to let light escape its casing.
- Opaque and masked materials cast shadows. Both the regular and reflected views share the same result. The land and water shaders filter four radial depth comparisons. The spotlights also test this depth along the beam. This computes direct visibility only. Thin objects can shimmer, and small blockers can vanish at low resolutions.

For a static procedural mesh, call `mesh.segment_bounds` after each logical part, including the last. Pass `true` for the stock wind tags on foliage and flags. Tureal retains the vertex ranges and tests each part against the current shadow face. A single multi-draw submits the surviving ranges in their original order. Skinned meshes, instance groups and batches with an unmarked tail use the ordinary whole-mesh path. The draw counter counts API submissions, so one submission can include several ranges.

For an edit to a static, non-pickable mesh, issue changed geometry and call `mesh.segment_bounds` on each new part. For each unchanged part, call `mesh.retain_segment(slot,index)` instead. The zero-based index refers to nonempty parts in the previous upload. Finish with `mesh.upload(slot)` on the same slot. Pass a third argument in bytes to keep a CPU copy of a compact mesh for future resizes. See [Sector](game/coast.w) for how to keep indices aligned as parts disappear. Recording a complete geometry export requires a full build.

Set `atlas.segment_culling = false` to draw whole batches for comparison. Set `atlas.batched = false` to submit each caster separately for every face and clear each tile individually. Call `atlas.invalidate` after changing a comparison setting to force a complete redraw. With batching enabled a full rebuild can clear all faces together. Partial updates retain the other tiles, including their depth. The list of native draw commands lasts for one pass, so moving a placement or changing a material never reuses a previous frame's transforms or shader bindings.

File-based shaders loaded through `scene.shader` and `scene.fragment` can use `#include "local.glsl"` for the [engine's light lookup and shadow functions](assets/shaders/local.glsl). Texture units 12 and 13 belong to the light grid and local depth atlas. Only that library, `irradiance.glsl`, `field.glsl`, `visibility.glsl`, `paths.glsl` and `reflection.glsl` expand from the engine shader directory. Fragments compiled directly from reviewed source have no include expansion.

### Local reflections

[Reflection](lib/reflection.w) captures six square RGBA16F views from one point in the scene. Rendering happens after the sun, local shadows and diffuse lighting, before the optional water or floor mirror and the main view. To enable it on the stock metallic shader or a custom shader, set the eye, box and face resolution in world coordinates.

```tungsten
probe = scene.reflection
probe.room([0,~1.86,0],[-~3.2,0,-~4.1,~3.2,~5.2,~8.0],512)
sculpture.probe_visible = false
```

The eye must be strictly inside the box. Choose 32, 64, 128, 256, 512 or 1024 pixels per face. Keep the central subject out of the probe to avoid looking through its interior. Exclude planar mirror surfaces from the cube and disable their own `reflects` flag. For curved procedural geometry, `mesh.smooth_tri(a,b,c,color,na,nb,nc)` supplies individual vertex normals.

For a custom linear shader include [reflection.glsl](assets/shaders/reflection.glsl) and call `roomReflection(world,reflect(-view,n),roughness,sky)` with unit vectors, perceptual roughness between 0 and 1 and a distant fallback color. Texture unit 7 holds the cube. The shader projects the ray onto the room box to correct parallax, then approximates the rough reflection footprint with filtered mip levels. It fades to the fallback near the box boundary, outside it and in uncaptured directions. Interior geometry may slide at oblique angles. Each scene has one probe, with no recursive reflections or ray tracing.

New probes are disabled. After `room`, all six faces refresh every frame. Use `probe.cached = true` for static surroundings. The camera can move freely. Call `probe.invalidate` after changing lights, visibility, materials or transforms. Geometry invalidation and box changes also mark the probe dirty. Toggle `probe.enabled` to compare. The counters `faces`, `triangles`, `calls` and `ms` report this frame's work. CPU submission time can overlap GPU execution. See [measured frame costs](ROADMAP.md#verification-record-for-0210).

### World-space indirect lighting

The [irradiance field](lib/irradiance.w) computes one to four diffuse bounces from nearby geometry, including surfaces outside the camera view. New scenes default to zero gain. In a scene using the stock terrain shader, enable it before rendering.

```tungsten
field = scene.irradiance
field.region(8,~1.75,6,~0.25)
field.cached = true
field.iterations(2)
field.gain(~0.85)
```

`region` takes the center X, Y and Z followed by the voxel spacing in world units. The field captures 96 × 24 × 96 voxels with two oblique projections per horizontal layer. The [surface shader](assets/shaders/land.fs) stores the diffuse reflectance, normal, height and emission of an opaque or alpha-tested surface. It samples the current material maps. Transparent meshes, skinned actors and moving casters do not populate the grid. They can receive indirect light.

Report the old and new bounds of a static mesh to both lighting caches when it moves. For a placement group pass its zero-based instance index to `node.bounds`.

```tungsten
scene.invalidate_bounds(node.bounds)
node.place(8,0,3)
scene.invalidate_bounds(node.bounds)
```

Use just the old footprint for a removal and the new footprint for an addition. The bounds are six world coordinates ordered as minimum X, Y, Z followed by maximum X, Y, Z. For a procedural batch, `mesh.segment_bounds` reports the vertices since the previous marker or upload in mesh coordinates. Tidelight bakes terrain in world coordinates. It tracks each tile, affected shoreline neighbors, cliff faces and the old and new geometry of streamed chunks.

The renderer clears and redraws only affected cube faces and one enclosing rectangle per affected height layer. The full projection stays fixed for both oblique views. Edits made with bounce disabled accumulate until it is enabled. More than 128 outstanding boxes force a complete local shadow rebuild. Use `scene.invalidate_geometry` for global material or shader changes. A fixed grid also rebuilds its surfaces when moved or resized. The **Voxels / CPU ms** row can show zero refreshed voxels while the two lighting passes below still run.

1. [Radiance](assets/shaders/radiance.fs) uses the sun shadow map, local lights, their shadow atlas and emissive surfaces. Set `field.sunlight` to the linear RGB output of a white diffuse surface facing the sun and `field.lamp_gain` to the indirect intensity scale for local lamps.
2. [Gather](assets/shaders/gather.fs) normally traces 32 directions in antipodal pairs from each empty probe in a 48 × 12 × 48 grid. Rays stop at the first occupied voxel. A hit facing away still blocks light. Radiance fades between nine and sixteen voxel lengths.
3. [Irradiance](assets/shaders/irradiance.glsl) interpolates the constant and three directional coefficients of each color channel. The reflected and primary cameras read the same field. Custom file shaders can follow [porcelain.fs](demo/shaders/porcelain.fs) to write and read the field. Reserve shader slots 123 through 125 and texture units 11, 14 and 15 for it. Film uses shader slots 126 and 127 and reserves 122 for atmospheric effects.

To include the sky, enable the extended solver and supply linear RGB for the zenith and horizon. Reserve texture unit 8 for occupancy. The [extended gather](assets/shaders/gather.fs) traces 64 directions up to 48 voxel lengths. Upward rays that reach the limit or leave the grid without hitting a surface sample the sky. The [receiver](assets/shaders/field.glsl) weights eight nearby probes, rejecting probes behind the surface, inside geometry or separated from the biased receiver by occupied cells. By default [visibility.glsl](assets/shaders/visibility.glsl) walks every crossed cell. Set `field.cell_visibility = false` to check three interior samples and the target, which can miss short crossings. This setting only affects extended lighting. Changes to visibility, sky colors and solver mode invalidate the cached room reflection.

```tungsten
field.extended = true
field.sky([~0.5,~0.8,~1.2],[~0.3,~0.2,~0.1])
field.iterations(2)
```

By default, the [capture pass](native/surface_draw.h) groups the lighting draws of each segmented, static mesh across horizontal layers. Each direction still draws meshes in scene order. The renderer only changes projection, viewport, scissor and visible ranges between grouped draws. The two strips of a diagonal move never overlap. Meshes without segments, imported meshes and instance groups keep their individual material setup. Set `field.grouped = false` to replay the original per-layer order. The setting takes effect on the next capture. `field.material_binds` counts material setups, while `field.calls` counts geometry draw calls, including calls that reuse a setup. Both are zero on a complete cache hit.

The stock terrain shader has two variants for segmented capture. Both omit skinning, instancing and tangent input on eligible geometry. Terrain with only vertex colors also skips material texture reads. The general shader handles imported, animated and custom materials. Replacing the stock material discards the variants. Set `field.specialize = false` to use the general path for the next capture or call `field.invalidate` to force a refresh. The `field.specialized` counter records draws that used either variant. This switch is independent of `field.grouped`.

The [path pass](assets/shaders/trace.fs) stores a first-hit address and geometric weight per direction in an RG32F atlas. A miss still sees the current sky. The atlas is 6.75 MiB for 32 directions or 13.5 MiB for 64. With cached geometry or multiple bounces, `field.reuse_paths` defaults to true. A full surface rebuild or a reach change invalidates the entire path atlas. Sky, lights, shadow maps and surface radiance remain live. Turn off path reuse for direct traversal on every bounce.

With cached geometry, a local recapture projects the changed voxel bounds back along each ray direction onto the twelve probe planes. The [planner](lib/path_updates.w) includes gaps covered by the surface scissor rectangles and pads for floating-point error. The renderer overwrites those atlas rectangles in a single batch. Regions may include unaffected rays. Set `field.local_updates = false` to retrace the whole atlas on the next edit.

For a moving region call `field.region(x,y,z,pitch,true)` with cached geometry. The [window](lib/volume_scroll.w) follows whole horizontal probe steps at a fixed height and pitch. Snap the horizontal corner to whole voxels. Tidelight uses a 0.25-tile pitch and moves by four tiles on charts wider or deeper than 24 tiles. Each world cell maps to a fixed location in a 96 × 96 ring on each layer. The device splits redraw rectangles at wrap boundaries and unwraps the result for the existing transport shaders. No surface or path readback is needed. Pitch and height changes, fractional probe steps and moves with pending edits normally require a fresh capture.

The [path update](lib/path_updates.w) retains a rectangle of safe origins for each direction. Outside each rectangle, trace from the new location. Inside, translate a previous first hit into the new atlas. A hit past the outgoing boundary now sees the environment. The new lighting pass reevaluates radiance every frame. `field.scrolling = false` disables strip updates on overlapping moves. Disable `field.scroll_paths` to keep overlapping surfaces while retracing all paths. Disable `field.cell_culling` to submit entire terrain meshes to intersecting slices. Moving windows can allocate an additional 5.06 MiB of surface color storage plus depth and a second 6.75 or 13.5 MiB path atlas. If allocation fails, the renderer falls back to a full update.

For disjoint camera jumps, `field.reserve_regions(n)` retains up to three inactive surface rings and their first-hit paths. The engine defaults to zero. Tidelight uses three. The [history](lib/volume_history.w) requires a cached, aligned, camera-following grid and an exact saved origin and spacing. Storage grows on demand. A full slot holds 5.06 MiB of surface color, depth and either 6.75 or 13.5 MiB of ray data. The limit excludes active targets, scratch space and driver overhead. Changing the limit releases all inactive targets. Use `field.reserve_regions(0)` to turn it off.

Submit edits to `scene.invalidate_bounds(box)` as usual. For a reversible detail switch between two immutable variants, submit all departing and arriving bounds with `scene.invalidate_bounds(box, id, full)` using a stable sector id and the same destination boolean for every call. The renderer repairs any outstanding changes after a return. Replacing a variant requires invalidating its original and new bounds. Tidelight drops all saved region records on terrain edits, including changes to inactive meshes. `scene.invalidate_geometry` drops the records and forces a fresh capture.

`field.restored` identifies a restored grid, including one requiring local repairs. `field.updated_paths` counts new rays with path reuse enabled. The render loop still computes radiance and all bounces from the current light sources on every frame. `field.scrolled` identifies a successful move this frame. `field.retained_voxels` counts the overlap and `field.last_scroll.strips` gives the entering rectangles after a successful move. The diagnostic `field.surface_snapshot` reads all three contiguous RGBA16F planes. Both diagnostic snapshots stall rendering.

`field.using_paths` indicates use of the cache. `field.traces` counts tracing passes this frame, including partial passes. `field.updated_paths` counts entries traced this frame, excluding hits copied from another position and `field.last_update` retains the size of the last cache refresh. `field.path_count` is the capacity for the selected reach. `field.path_bytes` reports the active path atlas payload. The diagnostic `field.path_snapshot` reads the complete valid RG32F cache into a byte array and stalls for GPU completion.

Each iteration runs radiance and gather. The first uses direct light and emission. Later iterations add 92% of the previous gather to the incoming light before applying surface reflectance. The field starts over every frame, so removing a light takes effect on the next render. `field.iterations(n)` accepts integers from 1 through 4 and defaults to 1. `field.passes` reports the last render's iteration count. More bounces reuse the captured surfaces.

The grid stores one surface per voxel. Thin objects, narrow gaps and surfaces close to voxel boundaries can lose detail or leak light. The directional approximation smooths the incoming light and clamps bright sources. The grid has finite reach and omits glossy reflection paths. The ambient term in a material is independent of the sky contribution. Disable indirect light to avoid the initial grid build and per-frame transport passes.

### Texture folders

Put one material at one resolution in each directory. The resolver recognizes case-insensitive suffixes after a space, hyphen or underscore. An optional size such as `_1k` can follow the suffix. The bundled folder demonstrates Poly Haven's naming. The following channels use the same UV coordinates.

| Slot | Map | Example suffixes |
| --- | --- | --- |
| 0 | Base color, sRGB | `diff`, `albedo`, `Color`, `BaseColor` |
| 1 | Metalness | `metal`, `metallic`, `metalness` |
| 2 | Normal | `nor_gl`, `NormalGL`, `normal`, `NormalDX` |
| 3 | Roughness | `rough`, `roughness` |
| 4 | Ambient occlusion | `ao`, `AmbientOcclusion` |
| 5 | Emission, sRGB | `emission`, `emissive` |

`ARM` and `ORM` store occlusion in red, roughness in green and metalness in blue. `MetallicRoughness` uses green and blue only. Separate maps win per channel. Explicit DirectX normal maps have green inverted on import. OpenGL normals take priority. Two equally preferred files for the same channel produce an error.

Standalone maps support PNG, JPEG, WebP, TGA and BMP. Data maps bypass color management. Base color and emission are converted to linear light in the shader. The renderer uses supplied tangent signs when present and screen derivatives otherwise.

### Compressed textures

- [TextureLayout](lib/texture_layout.w) reads legacy and DX10 DDS blocks and [KTX2](https://registry.khronos.org/KTX/specs/2.0/ktxspec.v2.html) level indexes. Supported block formats are unsigned BC1–BC5 and BC7. KTX2 also accepts common uncompressed pixel formats, Zstandard and zlib. Use single 2D images up to 16,384 per axis and 67,108,864 pixels. Arrays, cubemaps, volumes, BC6H and signed BC formats are unsupported.
- [TextureData](lib/texture_data.w) passes compatible blocks to OpenGL. It decodes unsupported formats and preserves the authored mip levels, including partial chains. A single image gets generated mips. Ordinary uncompressed DDS follows the [core decoder](../../core/codec/image/gputex.w) and uses only its base image as input. The sampler uses trilinear filtering and repeat wrapping.
- KTX2 Basis Universal images can use ETC1S or UASTC LDR. The glTF importer honors [KHR_texture_basisu](https://github.com/KhronosGroup/glTF/tree/main/extensions/2.0/Khronos/KHR_texture_basisu), including embedded GLB images and optional PNG fallbacks. A declared Basis source takes priority. Invalid Basis data fails the replacement and retains the previous model. Materials that share a Basis image in the same channel reuse the upload.
- The engine prefers BC7 or BC3 for Basis color on compatible cards. UASTC normals can use BC5 and packed UASTC scalar data can use a separate BC4 texture per channel. For custom shaders, `(mapFlags & 4096) != 0` indicates a two-component normal. Remap RG to signed XY and reconstruct positive Z with `sqrt(max(0.0, 1.0 - dot(xy, xy)))` before applying normal strength. See [land.fs](assets/shaders/land.fs).

Set `scene.upload.compressed = false` before loading an asset to request decoded uploads. Query `scene.texture_info(slot, channel, material)` for width, height, mip count, format, bytes and texture ID. Omit `material` for a regular texture set. glTF material index zero corresponds to model slot material 1 because raylib reserves 0. Use `scene.preview_mip(slot, level, true)` for a model or omit the last argument for a texture set. Pass −1 to restore automatic sampling. Byte counts cover the mip payload and exclude driver overhead.

### Offline material cooking

The [Tungsten cooker](lib/material_cook.w) uses the same filename and packed-channel rules as the renderer. It needs the compiler and no graphics context. Give it a fresh destination directory. It publishes the files together after all maps have encoded.

```sh
./cook-material assets/materials/rocky_terrain_02 build/stone
./build/tidelight --inspect build/stone
TUREAL_MATERIAL="$PWD/build/stone" ./build/tidelight --editor
```

| Input | DDS | Smaller levels |
|---|---|---|
| Base color or emission | BC1 for opaque pixels, BC3 for alpha | Average linear light weighted by alpha, then return to straight sRGB |
| Normal | BC5 XY | Invert DirectX green on input, average the vectors and normalize before encoding. Assume positive Z |
| Metalness, roughness or occlusion | BC4 per map | Average the selected channel as linear data |

Every level comes from uncompressed pixels. [The filter](lib/texture_cook.w) includes fractional contributions at odd boundaries. [The encoder](lib/block_encoder.w) extends the last texel into partial blocks. Compression is lossy. Check thin cutout details at the intended scale since the filter does not preserve a particular alpha test's coverage.

`tools/stage-assets build/release-assets` creates a game asset tree with the terrain folders cooked. Try it with `TUREAL_ASSETS="$PWD/build/release-assets" ./build/tidelight`. The Mac packager runs this step automatically. The checkout retains the source JPEGs. Cooking trades a larger archive for a smaller GPU texture footprint on compatible hardware.

### Skeletons and attachments

An imported skinned model starts in its rest pose. Each scene node can sample its own time. The following example plays the first clip on a model with at least one clip and reads the world position of the first joint in the skin.

```tungsten
actor = scene.model(1,"models/runner.glb")
actor.place(4,0,2)
actor.animate(0,seconds)
point = actor.socket(actor.rig.joints[0])
```

Pass `false` as the third argument to clamp at the endpoints. For a transition, create `Tureal:Pose.new(actor.rig)`, mix the outgoing clip at full weight, then call `pose.mix(next_clip,seconds,weight)` and `actor.skin(pose.update)`. A pose starts with the rest transforms, so unkeyed channels keep their prior values. The hierarchy includes helper nodes. Mesh weights index the skin's joint list, while `pose.rotate` and `node.socket` use hierarchy indices. A batch shares one pose. Its placement matrices still apply separately to rendering and picking.

[Mariner](game/crew.w) builds the original figures with `Rig.joint`, `Rig.bind` and `mesh.weights`. Weights apply to subsequent vertices until changed or uploaded. The device normalizes up to four influences per vertex. Animated bounds enclose every transformed joint region. For a pick, the engine deforms only candidate meshes on the CPU. Pass `true` to `mesh.upload(slot,true)` to retain procedural positions for picking.

[GltfSkin](lib/gltf_skin.w) supports one skin on one mesh node, up to 64 joints, [glTF 2 inverse binds](https://github.com/KhronosGroup/glTF/blob/main/specification/2.0/Specification.adoc#skins), and dense float translation, rotation and scale tracks with step, linear or cubic spline interpolation. Multiple skins and oversized rigs fall back to static geometry. Multiple nodes referencing one skin and sparse animation accessors are unsupported. Morph weights and animation of unskinned models are ignored. The stock vertex shader reserves locations 9–12 for instance transforms and 13–14 for joint indices and weights. Custom vertex programs need matching deformation logic.

Tidelight groups ground and props into 8 × 8 sections. Shore changes affect neighboring cells, as do height changes where the overview removes buried cliff faces. After one accepted order the [chart cache](game/charts.w) checks newly revealed cells, consumed sites, new bridges and any sandbars affected by a tide change. The inset updates just the affected rows. A new voyage, undo or multi-command replay seek triggers a complete scan. Edits that fit the existing mesh ranges write in place. Resizing a mesh also copies unchanged ranges in order. Large resizes can still wait for the GPU.

The [voyage comparison](tests/passage.w) uses `app.local_orders = false` and `app.coast.cache_edits = false` on the reference player to force full scans and limit CPU copies to compact overview ground. Both players regenerate the same changed geometry. The game keeps the crossing symbol on adjacent tiles where a build order is possible. Movement dots come from `routes.reached`.

Use [Tureal:TimedRoutes](lib/grid.w) to search a grid with time-dependent entry costs. Call `routes.search(origin,start,deadline)` with a block taking a destination cell and a departure tick. Return the earliest legal arrival tick, including waits, or -1 for an impassable cell. Entries must take positive time, depend only on the destination and departure tick and never allow a later departure to arrive sooner. The search spans at most 65,535 ticks. Read `routes.arrival[cell]` for the earliest tick or -1, and `routes.path(cell)` for the steps after the origin. The [course planner](game/course.w) uses one tick per AP and checks the first leg against the ordinary movement search.

`coast.rebuilt` counts dirty sections. `coast.uploaded` counts regenerated triangles. `coast.copied` counts retained triangles moved during resizes. The editor displays the last two counts under **F3**. Set `coast.patches = false` to regenerate whole dirty chunks as a reference. The [patch regression](tests/patches.w) compares both paths. The [sculpt benchmark](tests/terrain_bench.w) alternates them over the same brush path at two viewing distances.

The [brush regression](tests/brush.w) also checks sparse chart changes against a complete scan. `mesh.reserve_mirrors(bytes)` limits retained CPU vertex copies for the scene. Each opt-in upload supplies its own byte ceiling as the third argument to `mesh.upload`. Reducing the pool releases copies without changing displayed geometry. `mesh.mirror_bytes` measures retained storage and `mesh.mapped_bytes` accumulates mapped vertex ranges during packing and resizing. Tidelight allows 4 MiB per editable batch and 64 MiB in total. The overview uses a separate 8 MiB GPU vertex budget. After a brush stroke it can repack up to eight ranges independently, preserving ground and prop order.

For mutable texture fields call `scene.pixels(id,w,h,buffer,channel,false)` to allocate a point-sampled map with one level. `scene.update_pixels(id,x,y,w,h,buffer,channel)` accepts tightly packed R8 or RGBA8 bytes matching the original format. Out-of-range rectangles and updates to mipmapped textures raise before any upload. The packed shore field has a two-tile apron on all sides. One wet tile can affect a 5 × 5 rectangle, or 100 bytes.

The renderer culls each transformed instance against the camera and light independently. `scene.submitted` and `scene.casters` report triangle totals. `scene.calls` and `scene.shadow_calls` report mesh draw calls in those passes. Set `scene.culling = false` or `scene.instancing = false` for reference frames. A vertex shader without the `instanceTransform` attribute uses individual draws automatically. Games can set `scene.receiver_height` to the maximum absolute height of visible shadow receivers to fit the directional shadow map to a close view. Choose 512, 1024, 2048 or 4096 pixels per side with `scene.shadow_quality(size)` or the in-game menu.

To try your own assets, use trusted local files. Either override can be set on its own.

```sh
TUREAL_MATERIAL=/path/to/maps TUREAL_SHADER=/path/to/shaders ./build/tidelight
```

The shader override accepts a single fragment file or a directory containing `world.vs` and `land.fs`. F6 retains the last successful program if recompilation fails. F7 retains the previous set if a new texture cannot load. `TUREAL_ASSETS` can replace the full asset root.

### Mix and record sound

The [Tungsten mixer](lib/mixer.w) renders interleaved stereo at 48 kHz. Construct a `Tureal:Sound` from a mono or interleaved stereo `f64[]`, channel count and sample rate. For existing clips, include [lib/sound_file.w](lib/sound_file.w) in a compiled project. The reader decodes WAV, AIFF, FLAC, MP3, Ogg Vorbis and Ogg Opus through the Tungsten codec library. Clips load completely into memory. Compressed clips can include encoder padding, so use trimmed PCM for seamless loops.

Save this example beside `tidelight.w` and compile with `./compile --release -o build/example example.w`. Run it with a local audio file as its first argument.

```tungsten
use lib/output
use lib/sound_file

mix = Tureal:Mixer.new
mix.listen(0,0,0,~0.0)
mix.gain("effects",~0.8)
clip = Tureal:SoundFile.read(argv().first)
voice = mix.play(clip,"effects")
voice.place(3,1,0,12)
voice.send = ~0.25
out = Tureal:WaveWriter.new("build/example.wav")
begin
  300.times -> out.push(mix.render(800))
ensure
  out.close
```

The example records five seconds. The listener takes world coordinates, yaw in radians and an optional stereo width. Each placed voice has a radius. `play` takes optional bus, volume, pan, pitch ratio, loop flag, delay in output frames and priority. The default limit is 64 voices. When full, the mixer keeps higher priorities and retires the oldest among equals. `gate(frames,release)` sets a duration including a linear release. `stop(fade)` fades a playing voice over the given frame count. `send` controls the contribution to the shared reverb.

For a live stream call `Tureal:Audio.connect`. If it succeeds, poll `Tureal:Audio.needed` on the game thread each frame. When the result is positive, push that many frames with `Tureal:Audio.push(mix.render(n))`. Call `Tureal:Audio.close` when finished. The [native queue](native/pcm_ring.h) targets 80 ms of buffered audio. The device callback copies completed samples and supplies silence if it runs short. Check `Tureal:Audio.underrun_frames` for missed frames.

Tidelight calls `GC.enable` at startup to reclaim transient frame and audio data. For continuous playback use `block = mix.render(n,block)` with `block` initially nil. After `Audio.push` returns, the next render can safely overwrite the same stereo buffer. A different frame count produces a new buffer. Omit the second argument when keeping earlier blocks.

Use [SoundField](lib/sound_field.w) to keep a set of spatial loops on a shared transport. Each slot takes a stable ID, a `Sound`, XYZ coordinates, a positive radius and a gain. Pitch and initial offset in source frames are optional. The field ranks potential voices by attenuated gain, with a small preference for already playing voices. A returning loop resumes at the sample implied by the mix clock. Departing voices release over 480 frames. The budget counts active loops and excludes these short fades.

```text
field = Tureal:SoundField.new(mix,"sea",8)
source = Tureal:SoundSource.new(1,clip,3,0,2,12,~0.35)
field.replace([source])
mix.listen(x,0,z,yaw)
field.update(x,0,z)
block = mix.render(800)
```

Replace the source list on scene changes, update the listener and the field before each render, and call `field.clear` when leaving the scene. Tidelight uses a horizontal plane so the audible distance matches the radius in the chart editor.

## Verify and package

```sh
./check
./check-audio
./check-gpu
./check-imports
./check-compression
./build/tidelight --capture build/frames
./package-macos
```

The focused checks run on the compiler, interpreter and Ruby implementation. They include winning action sequences for all fourteen charts, replay seeking and export to a second asset library. `./check-audio` tests six file formats, concurrent queue access, the adaptive score and byte-identical PCM with different block sizes. Add `--device` to exercise an output device twice with digital silence. `./check-gpu` runs release builds. It exercises the game, editor and inspector, compares streamed and full-detail views of a 128 × 128 chart, checks culling, instancing, picking, shadows, alpha, local lights, surface overrides, spatial sound placement and scene ownership, and benchmarks a 64 × 64 chart with 4,096 animated windmills. The game capture command exports 34 PNGs covering gameplay, editing, lighting, surfaces, sound placement, the inspector, audio settings, atlas, both tide states, Glass Strait, Night Market, trading, Bell Shoal, route planning, the light editor, local shadow settings, indirect light, skylight and temporal AA. It also writes `mix.wav` and a two-second `sound-layer.wav`.

To reproduce the last scenario, run `../../bin/tungsten --release tools/strait.w` after creating `build/`. Compare the generated `build/strait.isle` and `build/strait.route` against the files in `assets/levels/` and `tests/`. The [generator](tools/strait.w) walks the chart using normal expedition commands.

For an uninterrupted graphics test, compile and run `./compile --release -o build/expedition tests/expedition.w && ./build/expedition`. It follows all 122 orders, then rotates the camera during a complete replay. The timing includes the rendered scene, HUD, streaming and command processing, with no audio device or screenshot export. Set `TUREAL_ASSETS` to the staged assets folder to measure the cooked build. Run `./build/expedition --mix build/voyage.wav` with a fresh destination to include the complete offline mix, voice budget and synchronization checks.

On macOS, hidden tests and captures render to a multisampled framebuffer in a CGL context. This needs GPU access and works with the display asleep. Each frame waits for GPU completion without a frame cap. Set `TUREAL_WINDOWED_CAPTURE=1` to use the older 60 FPS capped hidden window. That path and Linux captures require a graphical desktop. Hidden captures use a fixed simulation step and never open the sound device.

To review motion, [tools/crossing.w](tools/crossing.w) plays two days at Lantern Bay, edits the chart, previews the lighting, exports DDS, inspects a normal map, applies the material, adjusts music volume and rescues both crews on Driftwood Key. Supply a fresh output directory with at least 2 GiB free. It writes every other frame from the 60 Hz simulation and 800 stereo frames per simulation tick. FFmpeg is optional and only needed to encode the PNG sequence and soundtrack together.

```sh
./compile --release -o build/crossing tools/crossing.w
./build/crossing build/crossing-frames
ffmpeg -framerate 30 -i build/crossing-frames/%d.png -i build/crossing-frames/mix.wav -c:a aac -b:a 224k -c:v libx264 -crf 16 -pix_fmt yuv420p -movflags +faststart build/Tidelight.mp4
```

For the longer expedition, append `--strait` to the frame recording command. This cut skips between days by playing the recorded commands, visits a rescue camp, opens the level editor, changes the buoy bell's range and activation and returns to the final approach to port. Set `TUREAL_ASSETS` to the staged release directory to record with cooked textures.

Run `./check-package path/to/Tidelight-macOS.zip` on the archive just built. Optionally append a trusted exported `chart.isle` and then a preview model path. The script unpacks the archive into a new directory, checks signing, notices and linked assets, rebuilds the cooked files independently, renders with a clean player profile, and compares 57 PNGs and two WAVs against the local release executable. Supplying both optional paths adds two more PNGs. The check removes its own work directory on exit. Set `TUREAL_KEEP_CHECK=1` to retain a comparison for inspection or for the temporal kit.

`./check-compression` downloads a [pinned test set](tests/compression.sha256) to `build/compression/` and verifies each hash. It tests authored mip colors, channel accuracy, storage, damaged files, a GLB with two image sources, portable charts and playtesting. It renders [StainedGlassLamp](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/StainedGlassLamp) © 2021 Wayfair and [AnisotropyBarnLamp](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/AnisotropyBarnLamp) © 2023 Wayfair, LLC, both by Eric Chadwick under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). These previews use Tureal's own lighting and material subset. The models and their textures stay outside the game package.

`./check-imports` is optional. The [fixture downloader](tests/fetch-imports) obtains eight [Khronos sample models](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models) including [AlphaBlendModeTest](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/AlphaBlendModeTest), [Fox](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/Fox) and [RiggedSimple](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/RiggedSimple), plus [raylib's grayscale fragment](https://github.com/raysan5/raylib/blob/master/examples/shaders/resources/shaders/glsl330/grayscale.fs). It verifies SHA-256 checksums before use. See each upstream model directory for author and license details. These fixtures stay under `build/imports` and are excluded from the game package. The test intentionally logs diagnostics for one invalid fragment and a missing model. On builds without raylib JPEG support, image warnings precede the fallback checks.

The macOS packager creates a fresh directory under `build/`, embeds raylib and assets, signs the bundle ad hoc, verifies it and creates a ZIP for local QA. The package targets the build host architecture. On macOS the compile wrapper defaults to the minimum OS of the installed raylib library and respects an explicit `MACOSX_DEPLOYMENT_TARGET`. The package uses `tools/lighthouse.png` for its icon. Re-render it with `./compile --release -o build/icon tools/icon.w && ./build/icon` and review `build/lighthouse.png` before replacing the source icon. Public distribution, other platforms and Steam integration remain open in [ROADMAP.md](ROADMAP.md).

The original game assets are supplied under the repository license. Terrain uses [Rocky Terrain 02 by Amal Kumar](https://polyhaven.com/a/rocky_terrain_02) under [CC0](https://polyhaven.com/license). Its attribution travels with the textures. Raylib is by Ramon Santamaria and contributors. Its license accompanies the packaged library. Fonts are loaded from the host system.
