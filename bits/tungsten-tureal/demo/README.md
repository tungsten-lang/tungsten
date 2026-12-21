# Meridian

Meridian is a real-time rendering study for Tureal, the engine behind Tidelight. The camera moves through a flooded solar observatory as its brass rings rotate and the courtyard falls into night. The geometry, camera cuts, motion, lighting, soundtrack and user controls are authored in Tungsten. The portable renderer uses raylib, OpenGL and GLSL 330. Compatible Macs can also use the Metal ray tracer.

## Beacon

Start `./build/meridian --beacon` or press **F12**. Reference shading and the stereo score start with the flight. Press **M** to mute the music. Press **U** for a wider pass along the causeway or start it directly with `--valley`. Five gold moons orbit a polished planet. On compatible Apple GPUs, the first view traces the valley, trees, causeway, glass and moving brasswork together. Press **H** to inspect instance counts, refits, frame intervals and GPU time.

In Metal press **period** for the fluted lens. Press **O** to compare its closed back and rim with a thin sheet. Press **Y** to replace the drifting banks of fog with uniform mist. Try **R** for straight rays, then **R** again to restore refraction. Switch **C** off and on to isolate the light concentrated on the dial. **V** freezes the glass at its original shape. **P** clears the mist. Press **period** to return to the flight.

Press **comma** for a close-up, then **minus** to toggle the textured hits. Watch the terrain reflected around the two banks of windows behind the viewer. Press **comma** again to fly. The dedicated Metal launcher requests 1920 × 1080 at 100% scale. **H** shows the actual traced dimensions. **F10** cycles through Auto, 60%, 80% and native. Only Auto changes the resolution in response to load.

Press **I** during flight to compare live and reference shading at one sample per pixel. Look for the difference in the faint reflections on the glass and metal. Moving frames can lag one frame behind the camera. **Space** holds a native four-sample reference. Try **I** while paused for the one-sample live view at the same pose. Open `Profile Beacon.command` or run `./build/meridian --benchmark-beacon` to [profile the reference flight with audio](../ROADMAP.md#beacon-0810). Use `Profile Valley.command` or `--benchmark-valley` to measure the wider path. Append `--sustain` to either CLI benchmark for 5,400 frames. Open `Profile Close-Up.command` for the 600 frames around the closest approach to the glass. **Z** switches between inline and batched shadow rays during the reference flight. **H** shows the batched count and the host, swap, GPU and wait times. After the title fades, frames go straight to a Metal drawable. Opening the controls restores OpenGL composition. Set `TUREAL_GL_PRESENT=1` to keep that path for the whole flight.

The film opens with a lower pass across the overlapping lenses. The camera crosses the lap boundary 1.5 seconds into the shot. Open `Reference/crosslight.png` to inspect the one-second mark without captions. The benchmarks still use the original route. Set `TUREAL_SERIAL_TRANSPORT=1` for a control run with sequential fog and caustics and the general lighting shaders.

**Slash** switches between Metal and the portable renderer. On other machines the portable renderer starts automatically. In that mode, **comma** then **minus** compares sky and traced reflections. **Period** holds the left lens. Tap **minus** to see the refracted jewel outside the frame. Repeat the close-up key to return.

In the portable wide shot, **minus** cycles through clear glass, colored glass, screen and room refraction, one white lamp, weighted bands, the bare receiver, two lamps, sky reflection, traced metal and the full planetarium. **F5** shows transmission. See [the moving meshes](mercury.w), [the lens assembly](prism.w) and [the renderer API](../README.md#hardware-ray-tracing).

Press **=** to leave glass and cycle through 85% and 35% opacity scales on damask, solid silk and open lace. The scale multiplies the woven texture’s alpha. **F5** on fabric shows the fraction blocked. **`]`** toggles fabric and exposes the overhead field at 15.3 metres. The gold boundary follows a point 14 metres along the white camera bearing. **F9** switches to fixed bounds and back. Press **`-`** to return to glass.

Press **F3** to hide the banners, pause at the comparison pose and turn on a jade lamp beyond the lens. Compare the map and mist with **`[`** to alternate between six axial rays and 26 finite footprints. **F4** drives a sliding shutter and reverses it mid-travel. Press **F3** to turn off the lamp, **`]`** to restore the cloth and **Space** to resume.

**Tab** cycles through the split, camera volume, isolated indirect light, sun alone, single scattering and world volume. The split uses matched exposure. The isolated view boosts exposure sixfold. In the [24-second film](../README.md#assemble-the-beacon-demo), compare uniform and layered fog at 3.5 and 5.5 seconds. At 7.5 seconds the fog rolls under the arch while the camera and lamps stay put. Compare the sheet at 10 seconds with the curved solid at 12.33 seconds. Both sides of the glass move from 14.67 seconds.

### Using the volume

Set up a perspective Film with nonzero mist and a grid size in raster pixels. Here the first scattering event uses a 192 × 108 × 64 camera grid at 1080p. Scattering orders two and three use the world grid. The last argument of `scattering` is the albedo, the fraction of extinguished light available to scatter again.

```tungsten
film.mist(~0.026,~8.0,~20.0,~90.0)
film.volumetrics(10,~3.5)
film.scattering(3,~0.9)
film.world_volume(-49,~3.5,-49,~1.125,[bridge],[gate,cloth,pane])
film.world_air.follow(~14.0)
film.world_air.angular_samples(26)
```

The first three arguments of `world_volume` give the lower corner. With a pitch of 1.125 metres, 64 × 32 × 64 cells cover 72 × 36 × 72 metres. Supply fixed geometry in the first list and changing nodes in the second. Moving casters invalidate both their previous and current bounds. Reconfigure after replacing fixed geometry. [Rift](rift.w) registers the stonework, sliding gate, fabric and glass panes together.

Use `cloth.coverage("mask",~0.5,true)` and a base map with an alpha channel. Imported glTF primitives use their own modes and thresholds by default. Use `cloth.coverage("blend",~0.5,true)` with `cloth.transmission = true` to let part of the light through. Set `cloth.opacity` to scale the alpha. Calling `pane.glass` on a blended node also enables transmission. The GPU combines posed meshes, skinning, shader deformation and texture coverage with the static mask. See [coverage](../assets/shaders/air_cover.fs) and [resolve](../assets/shaders/air_resolve.fs).

[World transport](../assets/shaders/air_world.fs) integrates the higher orders along six or 26 directions, with light from inside and outside the camera frustum. Set `film.world_split = ~1.0` for camera-space transport or `~0.0` for world transport. Use `film.scatter_only = true` to inspect indirect light, `film.scattering(1)` to keep just the first event or `film.volumetrics(0)` to disable the grid. Supported order counts run from one to six.

`follow` centers the box on a point along the view direction and snaps it to the original cell lattice. `film.world_air.follow(nil)` restores the fixed bounds. A padded static mask avoids a full bake on small shifts. Inspect `shifts`, `bakes`, `updates` and `solves` on [WorldAir](../lib/world_air.w). Reading `blocked` is a diagnostic that can synchronize the GPU.

The six-axis mode is the engine default. `angular_samples(26)` enables weighted edge and corner rays and widens the source footprint with distance. `angular_samples(26,false)` keeps the directions narrow for measurement. After switching modes in a live temporal view, call `film.reset_history`. [Veil](veil.w) builds a 63-joint fabric mesh using `corner_weights` to vary the blend within each triangle.

Run `./build/meridian --capture-beacon build/beacon-views` for 41 portable reference views and a restoration check. On supported Macs it also records twenty hardware views. Compare `reference.png` and `reference-motion.png` with `live.png` and `live-motion.png` at one sample per pixel. The same two poses at four samples are `flutes.png` and `drift.png`. See `valley.png` for the wider flight at one second. Compare `medium.png` with `clear-air.png`, `uniform.png` and `gust.png` from the amber side. Compare `sheet.png` and `flutes.png` for the closed lens. Compare `flutes.png` with `unbent.png`, `unfocused.png`, `rigid.png` and `drift.png` for straight transmission, disabled caustics, original geometry and one second of motion. Compare `metal.png` with `albedo.png` for matched texture sampling, inspect the reflected valley in `bronze.png` and follow the pullback through `arcade.png` and `canyon.png`. Compare `focus.png` with `twins.png` for the second projector, `trace-off.png` with `trace.png` for secondary rays, and `rays.png` with `facets.png` for moving geometry. Compare `screen.png` and `outside.png` for offscreen light, `focus.png` and `receiver.png` for caustics and `orbit.png` and `weave.png` for the rotating bands. Compare `clear.png`, `filtered.png` and `prism.png` at the same pose. Inspect `prism-map.png` for the transmission map and `crossing.png` for the moving panes. Compare `fold.png`, `lace.png`, `damask.png` and `sheer.png`, then `silk-map.png`, `lace-map.png`, `damask-map.png` and `sheer-map.png` to see the absorbed fraction. Compare `beacon.png`, `signal.png`, `partial.png` and `shutter.png` for lamp off, on, partially screened and screened. See `map.png` for the live slice and `fixed.png` for the original bounds. Compare `six-map.png` to `fine-map.png`. The player runs a complete jitter cycle per portable view, traces one sample per pixel for the five flight views and four for the other Metal views and verifies byte-exact restoration.

## Compare render scales

In Eclipse, press **H** and look at the lower right. Press **F10** three times to compare a 965 × 543 raster with full 1440 × 810 output at the default window size. **J** switches between spatial and temporal scaling. **F7** gives a full-size, 25-sample reference. On the next two steps after 67%, F10 selects 50% and then Auto. Watch how fine edges fare on the illuminated orbit and on Rift’s causeway. The [Scale kit](../README.md#assemble-the-scale-demo) includes the matched camera moves, original comparison frames and the [offscreen measurements](../ROADMAP.md#frame-pacing-and-reconstruction).

## Run the study

Use the [same compiler and native prerequisites as Tidelight](../README.md). From `bits/tungsten-tureal` run

```sh
./compile --release -o build/meridian meridian.w
./build/meridian
```

The thirty-second tour loops automatically. The camera passes over the reflecting pool, circles the plinth, moves inside the colonnade for a close-up, descends through twilight and retreats at night. The score uses Tidelight's synthesised instruments with a new arrangement. If the audio device is unavailable the tour runs silently.

| Keys | Result |
|---|---|
| H or F1 | Show controls, submitted triangle counts, geometry draws and rolling frame times |
| Space | Freeze camera, machinery, water and lighting. Free movement and audio remain active |
| 1 to 5 | Jump to a shot and return to the tour camera |
| 6 | Inspect indirect lighting in the porcelain gallery |
| 7 | Enter Silver and follow the camera around a polished trefoil |
| 8 | Fly through Rift and over the causeway |
| F8 | Fly between two standards on the same causeway |
| O / X | In Silk, change the wind or cycle motion views |
| U / P / I | In Rift, switch presets, toggle mist or toggle contact shading |
| Z | In Rift, compare indexed multi-draw with individual calls for the same pages |
| 9 | Visit the Orrery and follow the moving clockwork |
| 0 | Enter Eclipse for a close orbit through changing daylight |
| P / U | In Eclipse, toggle ray path reuse or reactive temporal filtering |
| V / C | In Rift or Orrery, show individual pages or switch to the root mesh |
| O / Z | In Orrery or Eclipse, toggle the shutter or switch between short and extended light paths |
| F10 | Enable temporal AA and cycle 83%, 75%, 67%, 50%, Auto and 100% scene resolution |
| F9 | In Orrery or Eclipse, switch between individual cluster calls and multi-draw |
| F2 / F5 | In either clockwork view, change the next path update or switch probe visibility with long rays active |
| X | Enable temporal AA and cycle through object vectors, the direction overlay and camera-only tracking |
| J | Toggle temporal anti-aliasing for the current scene |
| F6 | Enable object motion and switch between reconstructed and previous temporal AA |
| F7 | Pause to inspect a 25-sample still. Press again to leave the reference or Space to resume |
| Y | Cycle one through four diffuse bounces in Orrery, the gallery, Silver or the observatory |
| P | Toggle the room reflection in Silver or on the observatory's metals |
| U / O | In Silver, change roughness or hide the light rig behind the camera |
| I | Toggle indirect light when shadows and textured materials are active |
| WASD, Q / E, Shift | Move horizontally, descend or climb, move faster |
| Drag or arrow keys, wheel | Look around, change vertical field of view |
| Enter | Rejoin the camera path at the current time |
| N | Cycle automatic light, night and day |
| R, K, G, B | Toggle reflection, all shadows, sun shafts and bloom |
| L | Toggle local shadows independently with shadows enabled |
| T | Cycle textured, plain material and normal visualization |
| M, F, Esc | Mute, toggle fullscreen, exit |

To inspect the water, press **5**, pause, and switch **R** off and on. Try **1** and **K** to see the shadows cast by the arcade. Shafts use the same shadow map and turn off when shadows are disabled. The free camera has height and travel limits but can pass through solids.

Press **5** and pause with **Space**. Press **L** while watching the columns and trees on either side of the solar core. The bright bands from the gaps between the rings move over the courtyard as the machinery turns. The ten turquoise lamps and the central orb use the same light grid as Tidelight. The [depth cache](../lib/local_shadows.w) holds the static courtyard separately from the rotating mechanism. Switching off local shadows preserves the lighting and sun shadow map.

## Silk

Run `./build/meridian --silk` or press **F8**. Follow the red and blue standards from opposite sides of the bridge. Both panels use the same grid of 26,112 triangles. Their rest-space UVs anchor the crest, woven stripes and hem. The [vertex shader](shaders/silk.glsl) derives the normal from neighboring points on the folded cloth. This is procedural motion without a cloth solver or collisions.

Press **X** for the velocity view. Hue shows the screen direction of a moving surface. Press **X** again for camera-only reprojection and once more for per-vertex tracking. **O** switches off the gust. **Space** pauses both camera and simulation. **8** restores the unadorned crossing.

For a fixed-camera comparison run `./build/meridian --capture-silk build/silk-shots`, then `../../bin/tungsten tests/silk_pixels.w build/silk-shots`. The test measures the response on each banner and checks that the central dial remains stationary. The [18-second recording](../tools/record-meridian) uses a locked camera from 7 to 12.5 seconds. The velocity overlay begins at 9 seconds.

## Eclipse

Run `./build/meridian --eclipse`, launch `Eclipse.command` in the Mac demo or press **0**. The camera circles the [clock](orrery.w) while the room cycles from darkness to daylight and back. The glowing trails travel along [two transparent discs](shaders/rings.fs) inclined at different angles. Near arcs cross the planet and the far arcs disappear behind it.

Press **F6** while moving to compare temporal filters. To inspect one frame, press **F7**. This pauses time and renders 25 primary-camera samples per draw. **Space** leaves the reference and resumes the tour. The [offline comparison](../README.md#assemble-the-temporal-aa-demo) has 4× detail views and measurements for both the game and demo. For a fixed one-second pose the capture command writes `eclipse.png`, `eclipse-previous.png` and `eclipse-reference.png`.

Press **X** once for object motion. Press it again to see the transparency mask. Gold marks pixels where blending changed the opaque color. Tureal reduces history weight there and rejects contaminated history when a bright arc moves away. Press **X** twice more to pass through camera-only tracking and return to the complete filter. Use **U** for a direct comparison with the mask disabled.

**H** shows the queue, upload volume, page counts, timing and path state. With **P**, compare tracing on each bounce against the [path cache](../assets/shaders/trace.fs). Change the light with **N**. The cached addresses still point to the same surfaces, so they can be reused with new radiance. Press **O** to move the shutter. That change to the occupied volume requires new ray hits. **Space** pauses animation while the stream settles.

The 30-second film repeats a two-second orbit with individual calls and multi-draw. It preloads the opening view and limits later uploads to 256 KiB per frame. It shows the coarse mesh at 0:04, individual clusters at 0:06.5 and the refined surface at 0:09. At 0:11.5 the camera follows the fading light. At 0:14.5 and 0:17.5 the shutter closes and opens. Motion vectors appear at 0:20.5 and the transparency mask at 0:23. The previous temporal filter at 0:25 and the reconstructed view at 0:27.5 use identical 75-frame camera passes. The first frames of streaming can vary with storage and scheduling.

## Constellation

Open `Constellation.command` in the Mac kit, run `./build/meridian --constellation` or press **F11**. Sixty hanging lights, three moon cages and the central braid share one [streamed geometry buffer](../lib/mesh_pages.w). The camera can refine the red moon's cage while the smaller ornaments draw coarser geometry.

Press **Space** to pause and **F3** to compare shared detail with per-copy selection. **F4** switches between four and 64 copies. The counter compares selected triangles with the shared total at the same camera position, before pass culling. **H** shows pass counts. Use **[** or **]** to cycle 63, 191 and 383 pages. **V** colors clusters and **X** cycles motion diagnostics. Drag to look around, press **Enter** to return to the flight or **9** to enter the original Orrery.

Press **F9** to cycle packed index ranges, one range per page with multi-draw, and individual draws. The first two modes can submit many ranges in one call. In per-copy mode the mint bar compares submitted ranges with the page ranges that passed culling for the sun, reflection, main view and motion. **H** shows the per-pass draw calls and index bytes written this frame. The 16 MiB index buffer is separate from the 9.7 MiB geometry buffer.

Run `tools/record-meridian --constellation build/Constellation.mp4` for an 18-second 1080p recording. It starts with shared detail, switches to per-copy selection at 2.5 seconds and colors clusters near the red moon. At 9.4 seconds the counters switch from triangles to ranges. At 11.9 seconds packing turns on, preserving triangle selection and motion history. Run [tools/bench-indices](../tools/bench-indices) for full flights, [tools/bench-placements](../tools/bench-placements) for detail selection or [tools/bench-geometry](../tools/bench-geometry) for streaming checks.

## Orrery

In **Orrery** and **Eclipse**, press **H** and watch the four call counts on the right. Press **F9** to compare the same shared buffer with individual calls or multi-draw. The timer starts over while motion history and the selected geometry stay intact. Turn off **V** before comparing. The color diagnostic uses one material value per cluster. The first four seconds of the [recording](../README.md#assemble-the-clusters-demo) repeat the orbit in both modes. The [release test](../tests/eclipse_bench.w) includes the older independent meshes as a third path.

Run `./build/meridian --orrery`, open `Orrery.command` in the Mac demo, or press **9**. The [clock](orrery.w) has a banded planet, small orbiting moons, a toothed dial and a gilded braid. The [braid](../tools/orrery.w) contains 196,608 triangles. Its 1,023 clusters use the [same mesh format](../README.md#virtualized-triangle-meshes) as the glTF cooker. The player starts with the root loaded and up to 383 slots. A background reader supplies more detail under a 512 KiB upload limit. Press **H** for counts and frame times.

1. **Mesh detail**. Pause with **Space** and press **C** to compare the braid with its 3,680-triangle root mesh. Restore the detailed mesh and press **V**. Each colored patch represents one selected cluster. Move in and out with **W** and **S** and watch clusters change. The 30-second movie shows this comparison from 0:04.
2. **Light transport**. Turn off cluster colors. Watch the upper surfaces and the stone columns between the warm and cool glass. **O** closes a shutter over the opening. **Z** compares the extended solver, including occluded sky, with short local rays. Both start at two diffuse bounces. **Y** changes the bounce count. Use the viewer for a fixed camera comparison.
3. **Path updates**. With **H** visible and **P** set to reuse paths, press **O**. The upper-right map shows the number of paths updated in each column of twelve probes. Dark squares stayed untouched. Press **F2**, then **O** to compare with full retracing. Sky and lamp changes still update the light that travels along those paths. The movie shows the map from 0:11.5 through 0:20.5.
4. **Visibility**. With long rays active, press **F5**. Compare the light along the pillars as the renderer checks every crossed voxel or just three interior points and the destination. Switching resets the temporal history. The [lighting comparison](../ROADMAP.md#local-changes-to-indirect-light) amplifies the pixel differences.
5. **Motion**. Resume the tour with **Space**. **X** switches from object-aware temporal AA to an overlay showing direction by hue and speed by brightness. Press again for camera-only tracking and once more to restore object tracking. A paused mechanism has no object velocity.

Use `./build/meridian --capture-orrery build/orrery-shots` to capture this room alone. Each motion comparison uses nine consecutive frames ending at two seconds. The skylight and cluster comparisons hold the camera and animation fixed. Compare `orrery.png` with `orrery-sampled.png` for visibility and `closed.png` for the shutter. `roof-update.png` includes the diagnostic map. See [assembling the lighting demo](../README.md#assemble-the-lighting-demo) for the offline viewer and recordings. The [benchmark](../ROADMAP.md#verification-record-for-0240) repeats a four-second move, first with the root mesh, then adding streamed detail, extended lighting, object vectors, path reuse and background reads. The seventh configuration follows the separate Eclipse camera path. Each mode preloads the first view, warms up for 12 frames and measures the next 120. The separate [cluster test](../tests/clusters.w) starts with empty slots.

## Rift

Run `./build/meridian --rift`, open `Rift.command` in the Mac demo, or press **8**. The initial build [cooks the basin](../tools/canyon.w) from a 2,049 × 2,049 heightfield. The finest surface has 8,388,608 triangles. The crossing and astrolabe use separate static meshes. The fir trees follow the active terrain pages.

The flight starts in **Alpenglow**. Press **Space** when the bridge comes into view. Toggle **P** to trace the shape of light passing between mountain peaks. Toggle **I** to see contact shading along the arches. Press **U** to switch to the original midday flight with simple crowns. Press it again to restore Alpenglow with both effects. These controls also work in free flight.

Press **H** to see the number of resident, drawn and newly uploaded pages. **V** colors the [terrain](../README.md#virtualized-terrain) by detail level. Turn toward a mountain and watch the patches change as you approach. **C** forces a single coarse patch. Undrawn pages can remain in the cache. **Space** pauses the tour while the renderer keeps refining the view. Look along the bridge railing and toggle **J**. Temporal AA starts enabled here.

For a controlled comparison, press **Space**, wait for new pages to reach zero, and press **Z**. Watch the camera and sun calls change under **H** while their triangle counts hold steady. Both modes share the same vertex pool, selected pages, instance matrices and bound materials. The frame history stays intact and the timer starts a new sample window. This isolates call submission. The release comparison in the [profile](../ROADMAP.md#terrain-submission) also includes the changes to streaming and forest transforms.

The 30-second recording opens with the flight. At 0:04 it reveals page colors. At 0:07 the valley mist returns. At 0:11 and 0:15 the camera repeats the same move with spatial and temporal filtering. At 0:19 the porcelain gallery holds still under direct light, then adds one bounce at 0:22 and four at 0:25. In the live gallery press **6**, **Space**, then **Y**. Watch the cool side of the knot where one loop shades another. **I** disables or restores all indirect light.

Use `./build/meridian --capture-rift build/rift` for matched stills or `./build/meridian --benchmark-rift` for the [1080p flight and gallery measurements](../ROADMAP.md#alpenglow). The benchmark preloads the starting camera and excludes initial page loading. Interactive play starts with a cold cache.

## Silver

Press **7** or launch `./build/meridian --silver`. Hold the camera still with **Space**. Toggle **P** and look at how the bands of light follow the sculpture. **U** changes the silver's roughness from 0.082 to 0.49 without touching the gold trim. The sculpture uses individual vertex normals computed from neighboring sections of the sweep. **R** toggles the independent mirror in the stone floor.

The three glowing rings are behind the starting camera. Press **O** to hide them or drag the camera around to find them. In a fixed frame with room reflections disabled, hiding these rings must change no pixels. With reflections enabled, hiding them must change the image. The recorder and offline viewer use the same player. The viewer checks both conditions before it writes the file.

The [local reflection capture](../README.md#local-reflections) renders six 512 × 512 views in linear HDR. The sculpture sees offscreen geometry, but it cannot reflect itself. A box approximates the walls and the prefiltered mip levels approximate roughness. In the observatory, press **3**, then **Space** and **P** to try the same effect on the moving mechanism. That scene uses a 256-pixel cube centered on the sun. It excludes the mechanism, water and pollen from the cube. The separate water mirror stays active.

Use `./build/meridian --capture-silver build/silver` for just this room or `./build/meridian --benchmark-silver` for the [frame-time comparison](../ROADMAP.md#verification-record-for-0210). The benchmark hides the moving rig so a static cache remains valid. A live cube redraws all six views every frame. Reusing the last capture is appropriate only if the room and lighting stay fixed.

## The porcelain gallery

Press **6** or launch `./build/meridian --gallery`. Two white spotlights point away from the sculpture and illuminate the red and blue panels. A third, nearly neutral light falls from above. Pause with **Space** and toggle **I**. The colored patches on the porcelain disappear while the two walls stay bright. Move close to the sculpture so the side panels leave the frame. They still contribute light because the [probe grid](../lib/irradiance.w) operates in world space. **N** switches off the overhead source in night mode. Keys **1** through **5** return to the observatory.

The [sculpture](gallery.w) follows a trefoil curve with an elliptical cross section. The porcelain, brass and stone use the same surface capture interface as Tidelight. Its shader writes linear diffuse reflectance, normals and emission to the grid. The two light sources use the ordinary spotlight and shadow atlas code. Both the reflected colors and the visibility tests are computed on the GPU.

## Reproduce the evidence

```sh
./build/meridian --capture build/meridian-shots
./build/meridian --poster build/Meridian
./build/meridian --geometry build/Meridian.glb
./build/meridian --benchmark
./build/meridian --benchmark-rift
./build/meridian --benchmark-orrery
./check-meridian
tools/record-meridian --orrery
tools/record-meridian --silk
tools/record-meridian --rift
tools/record-meridian
tools/record-meridian --gallery
tools/record-meridian --silver
./package-macos --meridian
```

- Capture saves 95 PNGs including seven Silk views, fifteen shot samples, the control panel and matched effect comparisons. Compare `local.png`, `without-local.png` and `local-restored.png` at 26 seconds. The separate poster command adds the PNG extension.
- The check runs a fresh capture and GLB export. It tests for changes when switching each pass, byte-identical restoration, valid geometry buffers and bounds, camera placement and scene counts. It uses the checkout compiler for a [pixel test](../tests/gallery_pixels.w) on three areas of the porcelain and one area of the wall. The [Eclipse pixel test](../tests/eclipse_pixels.w) checks the motion mask against the visible rings and a patch of the opaque planet. The check accepts an optional path to an extracted app's executable.
- The benchmark samples the complete 30-second observatory camera path at 0.1-second increments with 12 warm-ups and 300 measured frames per configuration. It repeats with indirect lighting off, then with indirect lighting back on and planar reflection off. It measures wall time including animation, CPU submission and completion of the GPU work on the macOS offscreen context. It excludes loading, display presentation, UI, audio, reading pixels and encoding. The HUD measures live presentation intervals separately.
- The recorder needs Ruby and FFmpeg with libx264 and AAC. It renders 900 fixed-time 1920 × 1080 frames and 1,600 samples per channel per frame into `build/Meridian.mp4`. Playback at 30 fps is independent of rendering speed.
- The Orrery recorder creates the 30-second `build/Orrery.mp4`. See [assembling the seven clips](../README.md#assemble-a-local-demo-for-macos) for the complete reel.
- The gallery recorder creates `build/Gallery.mp4`. This 12-second study holds the camera fixed from 3 to 8 seconds. Indirect lighting turns off at 3.7 seconds and returns at 6.8 seconds. Compare the uncompressed `gallery.png`, `gallery-direct.png` and `gallery-restored.png` files from the capture command for exact pixel values.
- The macOS packager stages a relocatable, ad hoc signed app under `build/` and saves a versioned ZIP and checksum in `releases/VERSION/`. The bundle includes the shared library, source textures and licenses. It has no Steam integration or publisher signature.

### Inspect the same frame with different settings

From the bit directory, run the capture command above, then build the Night Market frames and the offline viewer.

```sh
./compile --release -o build/market_bench tests/market_bench.w
./build/market_bench
ruby tools/compare.rb
```

Open `build/Tureal.html` locally in a current browser. **Gallery** isolates diffuse bounce lighting. **Courtyard** shows the full render and seven alternate passes at 3.8 seconds. Choose **After dark** for the effect of shadows on the eleven lights and **Night Market** to see the same harbor with 0, 40 or 256 stationary lights. **A only**, **Split view** and **B only** keep the camera and animation fixed. Tab selects a control group and the arrow keys change the selection.

The viewer opens on **Alpenglow**. Compare the mist, contact shading and midday preset. In **Eclipse**, inspect the mask, turn off reactive filtering or hide the luminous trails. In **Orrery**, compare the open sky against the shutter or short rays. **Clusters** isolates streamed detail and **Motion** shows where geometry writes vectors. Use **3× detail** to compare fine features. In **Rift**, compare the full surface with the root page or inspect page colors. Try **Edges** with **3× detail** to compare nine accumulated samples against a single frame. In **Gallery**, compare four bounces with direct light, one bounce or two. **Silver** shows the room and sky reflections, material roughness, rear light and floor mirror. **Rings** shows the effect on brass. The default viewer embeds 48 full-resolution PNGs for 35 comparisons across thirteen scenes. It needs no server or scripts and compares Tureal captures only. To change the Meridian capture directory and destination, run `ruby tools/compare.rb build/other-shots build/other.html`.

To add five before-and-after editor comparisons, run the following after the captures above.

```sh
./compile --release -o build/edit_lighting tests/edit_lighting.w
./build/edit_lighting >build/edits.log
ruby tools/compare.rb build/meridian-shots build/WithEdits.html build/edits.log
```

This adds a fourteenth scene for a total of 40 comparisons. Open **Editing**. Switch between **A only** and **B only** to see each change to the square. The counts describe the work done at that step in the sequence. The viewer checks each edited PNG against a full lighting rebuild and verifies the undo image before embedding the results.

## What the scene tests

[Foundry](foundry.w) constructs stone arches, fluted columns, concentric gear bands, a solar core, repeating mountain ridges and individual leaves. The courtyard uses [Rocky Terrain 02](../assets/materials/rocky_terrain_02/CREDITS.txt), a CC0 material by Amal Kumar from Poly Haven. Its JPEG base color, OpenGL normal and packed ambient occlusion, roughness and metallic channels use Tureal's ordinary material loader. The shader sets the brass and stone metallic factors separately.

[Film](../lib/film.w) shares the scene's shadow map between the primary camera and a half-resolution mirrored camera. Opaque world shaders clip submerged fragments in the mirror. The water surface is excluded from the mirrored view, samples it with animated wave slopes and varies reflectance with view angle. The main target stores linear radiance in RGBA16F. The display pass integrates haze through the shadow map up to the camera depth, combines quarter-resolution bloom, smooths edges and tone maps for display. Film reserves slots 126 and 127, and 122 when [perspective mist or contact shading](../README.md#perspective-mist-and-contact-shading) is active. Tidelight uses the orthographic path of the same pipeline for its [Enhanced graphics mode](../README.md#compare-the-rendering-modes).

The observatory uses a 4096-pixel sun shadow map, 66 local shadow faces of 256 pixels each, direct lighting, one diffuse bounce, an ambient sky term, one planar reflection and instanced geometry. The volume uses 0.46 m voxels. Its lighting approximates the lamp falloff and omits the rotating apparatus from the cached surface grid. The apparatus still casts direct shadows and receives indirect light. Perspective rendering uses the highest authored mesh detail. Fine edge shimmer, clipping at the mirror plane and indirect light leaks are possible. The glow of the core is an authored effect. The tour defaults to one bounce. Press **Y** for up to four diffuse bounces. The compact grid cannot represent detailed geometry or transport light between distant rooms.

## Comparing with Unreal

[Epic's Unreal Engine 5.9 release notes](https://dev.epicgames.com/documentation/unreal-engine/unreal-engine-5-9-release-notes) describe a much wider animation, profiling and authoring toolchain. The heightfield and static mesh streamers, finite diffuse grid and native-resolution temporal filter cover only a subset of the use cases for [Nanite virtualized geometry](https://dev.epicgames.com/documentation/en-us/unreal-engine/nanite-virtualized-geometry-in-unreal-engine) and [Lumen global illumination](https://dev.epicgames.com/documentation/en-us/unreal-engine/lumen-global-illumination-and-reflections-in-unreal-engine). This demo demonstrates Tureal's own rendering path. Neither the images nor the performance measurements include an Unreal run.

For a controlled geometry inspection, import the exported GLB with vertex colors and instancing preserved. It freezes the scene at 3.8 seconds, matching `baseline.png` in the capture folder. There are 18 shared meshes, 719 placements, 138,335 unique triangles and 912,156 triangles including instances. Coordinates are glTF metres with Y up. The embedded perspective camera is at approximately (−0.1583, 2.4287, 16.76), aimed at (0, 4.8427, 0). Use 16:9 and a vertical field of view of 42.9 degrees. Compare silhouettes, placement and framing. Use identical hardware, resolution, color, shadow settings and equivalent materials before timing either engine.

The GLB contains positions, normals, linear vertex colors, object matrices, a plain material and the camera. It omits the sky box, animated pollen, music, map textures, material programs, rig motion, post-processing and illumination. Water is a solid colored reference plane. Importers may expand instances or ignore the embedded camera. Treating this file as an identical lighting or performance workload would give a misleading result.
