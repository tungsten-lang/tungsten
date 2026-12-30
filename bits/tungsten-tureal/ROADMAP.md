# Tureal / Tidelight

## Playable vertical slice

- [x] Inspect the host toolchain and choose the native graphics interface
- [x] Build the Tungsten scene, GPU material pipeline, camera and picking
- [x] Verify standard OBJ and PNG loading plus a GLSL 330 override with local test assets
- [x] Build the route solver, expedition economy, objectives and fog of war
- [x] Create original island maps, art, effects, audio and UI
- [x] Implement the editor, validation, history, playtest and persistence
- [x] Run focused simulation tests and inspect live renders
- [x] Package and smoke-test a standalone local release build

## Larger production goals

- [ ] Expand the engine with streaming, asset cooking, animation, physics, scalable lighting, profiling and authoring tools
- [ ] Develop and playtest the full campaign, combat-free strategy systems, visual and sound direction
- [ ] Measure and optimize target hardware budgets. Test accessibility, controller support, localization and save migrations
- [ ] Certify target platforms, audit licenses, sign builds and verify Steam depot installs, cloud saves and store review with the publisher

## Verification record for 0.1.0

- The four focused spec files passed under compiled Tungsten, interpreted Tungsten and Ruby. Normal action logs completed Lantern Bay on day 6 of 7, The Narrows on day 8 of 9 and Gull's Reach on day 12 of 12.
- The release graphics check completed 120 frames at 1280 × 720 in 2.025 seconds in a hidden, 60 FPS capped window on the development Mac. This covers one scene on a single host. There are no frame-time percentiles or minimum hardware measurements yet.
- The Apple Silicon ZIP was unpacked separately. The ad hoc signature verified and the app generated voyage, editor, playtest and guide frames. A local PNG and alternate GLSL fragment shader changed the output. Wider third-party asset compatibility needs a test corpus.
- Manual mouse and keyboard playtesting, audio listening, long sessions and independent hardware testing are outstanding. The linker reported a runtime archive built for macOS 27.0.1 while targeting 27.0. Verify an explicit deployment target before distribution.

## 0.2.0 · Large charts and scene ownership

- [x] Partition static geometry into 8 × 8 chunks. Cover changes to fog, harvesting, elevation, shoals, bridge construction, undo and map replacement.
- [x] Scope GPU assets to each scene, reuse upload memory and drop mesh buffers on map shrink.
- [x] Cull transformed bounds against both views and offer four shadow resolutions.
- [x] Keep fast strokes connected, fix harbor relocation on backtracking and add a chart report for action and timber bounds.
- [x] Set a consistent deployment target for the compiler and runtime. Render the packaged icon from the game's lighthouse mesh.

All six focused spec files passed on compiled, interpreted and Ruby Tungsten. All three winning command sequences still work. The release graphics tests compared identical PNGs when rebuilding the test chart from scratch, closing a second scene, restoring shadow resolution and switching culling on and off at several camera angles. One comparison submitted 35,034 of 136,272 triangles for the camera and 64,364 of 136,260 for shadows.

### Development Mac measurements

`tests/terrain_bench.w` builds a 64 × 64 chart with 395,504 triangles in a hidden 1280 × 720 window. The sculpt timings cover the mesh update after a single height change. They exclude undo history and file I/O. Times vary with host load. Camera frame times include the 60 FPS cap.

| Release run | Initial build | Median sculpt | 95th percentile sculpt |
| --- | ---: | ---: | ---: |
| Original whole chart | 89.04 ms | 85.15 ms | 86.43 ms |
| 0.2.0 | 91.85 ms | 1.66 ms | 1.71 ms |

The last edit uploaded 6,020 triangles. For the full overview and close orbit the 95th percentile frame times were 17.08 and 17.02 ms. In a separate paired memory check with `/usr/bin/time -l`, maximum resident memory went from 816 MiB to 169 MiB. These measurements apply to this machine and test scene.

The rebuilt Apple Silicon ZIP was unpacked into a new directory and passed strict ad hoc signature verification. The app declared macOS 27.0 and produced all five captures, both with default assets and an alternate PNG and GLSL pair. No Steam depot was published.

## 0.3.0 · Asset import and inspection

- [x] Decode standalone texture sets with Tungsten codecs. Recognize common material names, split ORM channels, flip DirectX normal maps and preserve the previous GPU set on failed imports.
- [x] Use supplied tangent signs, generate a tangent basis where absent, separate linear data from sRGB inputs and add emissive materials and cutout shadows.
- [x] Bundle Poly Haven's CC0 Rocky Terrain 02 and load the original cutter through OBJ and MTL. Support a single raylib-compatible GLSL fragment file.
- [x] Open models, textures and folders in the chart editor or standalone inspector. Preview eight surface views and apply a terrain material for the session.
- [x] Verify five Khronos GLBs, a stock fragment shader, a set of same-device comparisons and an unpacked app.

All seven focused specs passed on each of the three Tungsten implementations. The release import check compared interior samples across 45 pairs of geometric and normal-mapped hemispheres in two test models. It checked decoded scalar values, an sRGB round trip, byte-identical renders of packed and split materials and matching BMP, TGA and lossless WebP fixtures. Invalid shader and texture replacements retained their last good frames. The sample corpus covers a subset of glTF and GLSL.

The graphics test rendered 120 gameplay frames in 2.024 seconds at the 60 FPS limit. The 395,504-triangle 64 × 64 chart built in 92.53 ms. Over 21 elevation edits the median update took 1.67 ms and the 95th percentile took 1.71 ms. The overview and close view 95th percentiles were 17.06 ms and 17.01 ms on this development Mac.

The 5.4 MiB Apple Silicon archive was unpacked separately, passed strict ad hoc signature verification and declared macOS 27.0. The unpacked application captured six game and editor views with its bundled shaders, repeated them with an external grayscale fragment and opened a GLB from outside the bundle. A visible app launch was observed. Automated gameplay and inspector checks call the game actions directly. Mouse, keyboard, drag and drop, listening tests and extended sessions still need independent verification.

## 0.4.0 · Scenery and portable charts

- [x] Add an object layer to all three charts. Expose selection, move, rotation, scale, lift, offsets, erasing, stamps, undo, recovery and playtesting in the editor.
- [x] Import static models into a local library. Export the chart with only its referenced assets. Verify hashes on import into a second library and preserve existing data on failed edits.
- [x] Render repeated meshes and models with instancing. Match picking to animated poses and account for terrain tops and sides. Test the fallback, culling, fog, angle changes and model release.

All ten focused spec files passed on compiled, interpreted and Ruby Tungsten. The three victory routes still finished on days 6, 8 and 12. The asset suite loaded all five GLBs, tested a stock fragment shader and exercised a textured model through placement, selection from four angles, export and playtest. A signed approximate float used by terrain picking exposed a discrepancy in the Ruby implementation. The fix and focused parser examples are under `implementations/ruby`.

The release renderer submitted 4,412 triangles in 3 color draws with instancing and 201 without. The 64 × 64 map built in 110.07 ms. Its median and 95th percentile sculpt times were 2.00 and 2.03 ms. With 4,096 animated windmills, the full view submitted 1,157,405 triangles in 137 color draws and 1,157,393 in 136 shadow draws. Across 60 samples at 1280 × 720 on the development Mac, median frame time was 16.98 ms and the 95th percentile was 17.10 ms. The test runs with a 60 FPS cap.

The 5.5 MiB Apple Silicon archive targets macOS 27.0. After extraction, its checksum, strict ad hoc signature, bundled assets and version passed inspection. In a clean player directory the unpacked app reproduced all nine standalone PNGs byte for byte, including a shared chart with an imported GLB and Gull's Reach. The model copied to the fresh library also matched the source bytes.

On macOS 27.0.1 the first launch spent about 132 seconds waiting before the first frame. A process sample showed the system loader at startup. The exact cause is unresolved. A repeat launch rendered all seven default views in 1.48 seconds. Verify cold launch on independent hosts with distribution signing before release.

## 0.5.0 · The rescue coast

- [x] Add Driftwood Key, Splitwater and Last Lantern to the atlas. Implement alternating tides, refuge posts, permanent crossings, rescue signals and one escort per round trip.
- [x] Add the sandbar and rescue brushes, tide preview and route bounds for multiple crews. Record a playtest victory against the exact chart and include its validated solution on export.
- [x] Persist the best campaign crossing for each island. Offer playback, pause, stepping, seeking, restart and return to the original session.
- [x] Add runtime pixel uploads and named GLSL scalar and vector parameters. Drive breaking waves from the chart and the wake from the cutter's position and heading.
- [x] Generate the original 516-triangle cutter in Tungsten and reproduce the OBJ byte for byte on all three implementations.
- [x] Check an extracted app against the standalone executable with isolated player folders.

All eleven focused spec files passed on compiled, interpreted and Ruby Tungsten. Winning routes finished the first chapter on days 6, 8 and 12 and the second on days 3, 9 and 15. Checks covered separate rescues, a pickup after dropping off another crew on the same journey, distant signals, custom save identity, invalidated and damaged solutions, and rewinding without changing campaign progress. A successful route establishes feasibility. Independent playtesting and balance work remain open.

The release GPU suite verified movement frames around pickup and drop-off, tide changes, rollback after a failed pixel upload, and chart and campaign replay controls. The import test checked actual output pixels from float, integer and vector shader parameters. Instancing reduced 201 draws to 3 for 53,712 triangles. The 64 × 64 terrain built in 107.23 ms and its median and 95th percentile sculpt times were 1.97 ms and 2.09 ms. The animated windmill overview submitted 1,157,898 triangles in 137 color draws with a 17.02 ms 95th percentile over 60 capped frames at 1280 × 720 on the development Mac.

The 5.5 MiB Apple Silicon ZIP passed strict ad hoc signature and resource checks. All twelve PNGs matched the standalone game byte for byte, including the custom map and model preview. On this host the first ten captures took 1.87 seconds together. The long startup wait seen with 0.4.0 did not recur in this test. Its cause remains unknown.

## 0.6.0 · Surface editing and glTF materials

- [x] Add a Surface panel for the ground, object brush and individual objects. Save tiling, strength, UV or triplanar mapping, maps and an optional GLSL fragment. Carry the assignments through history, stamps, drafts, playtests, solution validation and shared charts.
- [x] Share models across material variants. Recycle texture, shader and instance group slots when changing charts. Test independent coloration, rollback, missing files and reapplication on the GPU.
- [x] Preserve glTF 2 metallic, roughness and emissive factors without maps. Check the defaults for an unassigned primitive. Exercise a stock fragment, external GLB and JPEG material together.
- [x] Add macOS offscreen rendering with four samples per pixel for captures and graphics tests when no active monitor is available.
- [x] Extract and verify the Apple Silicon ZIP and compare fresh-profile captures against the local release.

All 13 focused spec files passed on compiled, interpreted and Ruby Tungsten. The surface test changed 6,400 pixels to the selected test color on one cutter and zero on its neighbor. Undo reproduced the original frame. Redo and importing the chart into another library reproduced the edited frame byte for byte after the source files were deleted. A second test rendered 180 windmills with 180 different repeat settings, using one material and 360 animated instance groups.

The Khronos import checks exercised five GLBs, including normal maps with mirrored tangents. The three-triangle glTF fixture verified explicit, zero and default metalness and roughness, plus red, green and blue emission values in the channel view. The portable test chart used BoxTextured, Rocky Terrain 02 and raylib's grayscale fragment.

On the development M3 Max a release build submitted 1,157,898 triangles in 137 color calls and 1,157,886 in 136 shadow calls for 4,096 animated mills. At 1280 × 720, 60 offscreen frames had a median time of 7.99 ms and a 95th percentile of 9.21 ms. The 64 × 64 terrain built in 166.08 ms. Sculpting a single height had a 95th percentile of 2.79 ms across 21 samples. These measurements include GPU completion without presentation or a frame limiter. Older results include a 60 FPS cap.

The 5.5 MiB arm64 local archive targets macOS 27.0. Its strict ad hoc signature and resources passed verification. All 13 captures from the unpacked app matched the standalone executable byte for byte, as did both libraries after importing the custom chart. The first eleven captures took 2.90 seconds together. This test used a local GPU without window input or audio. The package has no distribution signing, notarization or Steam depot verification.

## 0.7.0 · Transparency and beacon lighting

- [x] Import glTF coverage, two-sided lighting, normal scale and occlusion strength. Decode missing model textures with Tungsten and preserve a live model on a failed replacement.
- [x] Sort transparent primitives across scene nodes and instances. Verify depth, shadow silhouettes and restored render state against reference images and Khronos AlphaBlendModeTest.
- [x] Render rotating lighthouse beams and local lights in the game. Preview dusk and night in the editor.
- [x] Add coverage and face controls to the Surface panel. Save extended settings in version 4 charts and retain older encodings for unchanged charts.
- [x] Exercise play, editing, capture and package verification.

All 14 focused spec files passed on compiled, interpreted and Ruby Tungsten. Two focused Ruby runtime examples also passed under standalone RSpec. They cover binary Base64 input and output, and directory listing through the sandbox-aware builtin. Bundler lacked the locked gems on this host.

The release GPU checks measured red values of 149 in direct sun and 51 behind an alpha-tested pane. The shadow disappeared when the cutoff rose above the pane's alpha. Turning a red spot toward a wall raised its center from 36 to 131 and left the sample outside the cone unchanged. The editor restored the exact night image at the same simulation time after leaving playtest. The six-model Khronos checks include AlphaBlendModeTest with its embedded JPEG, alpha ramp and three cutoffs.

On the development M3 Max, the 64 × 64 chart built in 104.05 ms. Editing one height had a 95th percentile of 2.42 ms across 21 samples. The 4,096 animated mill scene submitted 1,157,898 triangles in 137 color calls. At 1280 × 720 its 60 offscreen frames had a median of 4.88 ms and a 95th percentile of 5.28 ms. This measures one synthetic scene without presentation.

The 5.6 MiB local Apple Silicon archive targets macOS 27.0. The ad hoc signature and assets verified. All fifteen captures matched the standalone game byte for byte, including dusk, night and a version 4 chart using a GLB, a Poly Haven texture set and a stock raylib fragment. Both fresh player libraries matched. Input and audio still need live testing.

## 0.8.0 · Review shared shaders

- [x] Keep textures usable when a shared material includes code. Use the stock shader until the player opts into each custom fragment for the session.
- [x] Add in-game source review, material identity, explicit activation, revocation and compile error recovery.
- [x] Verify inspector, history, imported charts, play, saved expeditions and exported libraries. Compare offscreen package output.
- [x] Record a moving gameplay and editing check using the game loop.

The 14 focused spec files passed on all three implementations. The GPU checks covered three same-name materials, two with identical code. Each material required its own choice. The ground test pixel changed from green to magenta after activation. A second test restored the stock frame byte for byte on revocation. A change made after either preview or review prevented activation. Invalid GLSL kept its texture visible. Saving did not grant permissions to a later session.

All twelve import checks passed including the unmodified raylib fragment. The 5.6 MiB arm64 macOS 27.0 archive passed the local signature and file checks. All 15 offscreen captures matched the standalone executable, including an imported chart under a fresh profile. The custom chart was the only capture to change between 0.7.0 and 0.8.0 under the same inputs. It now opens with the stock shader.

The silent gameplay recording covers two days at Lantern Bay, placing and rotating a windmill, the lighting previews and a complete Driftwood Key crossing. The 1280 × 800 H.264 file decoded to all 971 frames at 30 fps. The final victory screen showed two crews safe on day 3 with one action remaining.

## 0.9.0 · Character animation

- [x] Reproduce the contradictory numeric equality checks found while loading inverse binds, compare clean builds and verify the fix across engines.
- [x] Build a Tungsten joint hierarchy with keyframe interpolation, clip blending, attachments and glTF skin import.
- [x] Skin the same weighted mesh on the GPU for color, shadow and transparency. Keep bounds and triangle picking consistent.
- [x] Animate the lightkeeper and the rescued sailor during travel, turns and idle. Attach the lantern light to the moving hand.
- [x] Preview and scrub imported animation in the inspector. Verify real models, movement and replay transitions, package and record.
- [x] Preserve per-object looping clips and held poses in chart history, stamps, playtests and portable exports.
- [x] Add a close follow camera and fade obstructing foreground scenery around the crew.

The clean baseline and the strict rebuild at `82cc418a` both printed `VERIFIED stage 1 .ll == stage 2 .ll`. The two small parity programs cover boxed float inequality and a first instance-variable write inside a block. The rebuilt compiler also reproduced ten images of the crew and weighted meshes byte for byte. The main checkout retained its installed compiler.

All 15 focused spec files passed on compiled, interpreted and Ruby Tungsten. Fourteen import checks covered eight GLBs and a stock raylib fragment. The editor round trip retained two instances sharing a rig, one looping and one held at 310 ms. The reference models remain outside the archive.

The GPU suite compared a deformed mesh against its exact hit height and checked a displaced shadow on the receiving surface. A separate crowd comparison submitted 2,543,628 triangles for 1,024 figures with eight poses and one floor. Instancing reduced color calls from 1,025 to 9. Mean squared error against the individual draws was 0.061 in 8-bit RGBA channels. This measures draw submission and image agreement on the development Mac. The figures share eight poses, so the result does not establish the cost of a thousand independently simulated units.

The 5.6 MiB macOS 27.0 arm64 archive passed checksum, local ad hoc signature and dependency checks. All 15 game and editor images matched the standalone release, including a custom chart with animation. The two additional animated inspector previews also matched.

The silent 38-second recording includes the close camera, a lighthouse at night, object editing, the atlas and a complete rescue. All 1,141 frames decoded at 1280 × 800 and 30 fps. Both crews returned to port on day 3 with one action left.

## 0.10.0 · Sound and music

- [x] Mix sample-accurate stereo playback, spatial sources, buses, fades and reverberation in Tungsten. Support standard sound files and offline output.
- [x] Compose an original adaptive score and environmental soundscape. Time movement and discovery sounds to the visible journey.
- [x] Add independent volume controls with persistent settings. Cover menu, replay and editor transitions.
- [x] Compare live and captured output paths, listen to a gameplay recording and verify the local Mac package.

The stereo queue preserved the order of 1,000,003 frames in a two-thread test. Core Audio accepted 38,880 frames of silence and a second stream of 168,480 frames from the muted game mixer with zero underruns. Listening checks used the offline game recording.

The 48 kHz mix produced identical PCM16 output over six seconds with both fixed 800-frame blocks and irregular blocks of 257 to 3,840 frames. All six input formats decoded. The rescue test covered a mid-route delivery, pause and replay seek, and wrote 602 ticks of picture and sound at exactly 800 stereo frames per tick.

A ten-minute offline score test exposed a 1.15 GB peak resident set. Enabling Tungsten's collector at application startup brought that test down to 71 MB. With reusable dry and reverb buffers the mixer ran for 30 simulated minutes in 6.24 seconds on the development Mac, with a 100 MB peak resident set and zero dropped voices. This includes changing level, tide, day, editor state and interface cues. These memory measurements cover the audio test process without a renderer.

All 18 focused specs passed on the compiled, interpreted and Ruby engines. The GPU suite reported 32 passes and the external asset checks reported 14. An additional simulated pointer check covered slider capture, bounds, release and the reset button. The ad hoc signed macOS 27.0 arm64 archive is 5.7 MiB. A fresh unpack produced 16 identical PNGs and an identical WAV compared with the standalone release, including a custom chart with an animated model.

The 42.23-second demo includes the two-crew rescue, a night crossing, object placement and the audio settings panel. All 1,267 frames decoded at 1280 × 800 and 30 fps. The 48 kHz stereo track and video have equal duration. The AAC mix measured −23.2 LUFS integrated, peaking at −6.8 dB true peak. Re-recording the entire route with the collector and reusable buffers produced a byte-identical WAV.

## 0.11.0 · Compressed textures

- [x] Import DDS and KTX2 mip chains, preserve block compression on capable GPUs and supply a decoded fallback.
- [x] Support Basis Universal ETC1S and UASTC in standalone materials and glTF. Include the transcoder, Zstandard decoder and notices in the local build.
- [x] Inspect texture dimensions, storage and individual mip levels. Test real model imports, editor transfer and failed replacement.
- [x] Verify release captures and the standalone Mac package with compressed assets and a clean profile.

All 19 bit specs passed under compiled, interpreted and Ruby Tungsten. Release checks reported 33 graphics passes, 14 general import passes and eight compression passes. The fixtures include all 23 KTX2 images in the two [lamp samples](README.md#compressed-textures). A GLB with both PNG and Basis sources selected Basis. Truncation and a damaged Basis source left the previous preview intact.

The development Mac supports BC1–5. The BC7 test checked block passthrough in memory and CPU fallback using a known red block. Direct BC7 display needs another machine. The inspector compared GPU and decoded modes with the same geometry, lens, pose and lighting. Storage includes every mip, with repeated texture IDs counted once. Errors are root mean square over the visible model in 8-bit RGB.

| Model | Distinct maps | Decoded bytes | GPU auto bytes | Lit error | Largest error in six views |
|---|---:|---:|---:|---:|---:|
| AnisotropyBarnLamp | 5 | 61,516,455 | 19,573,512 | 2.50 | 3.14 |
| StainedGlassLamp | 26 | 87,206,560 | 24,729,472 | 6.91 | 7.40 |

The 6.4 MiB arm64 macOS 27.0 archive passed checksum, ad hoc signing, dependency and codec notice checks. Seventeen PNGs and one WAV from a fresh unpack matched the standalone release byte for byte. This included the compressed preview and an exported chart with a material override. The test assets are external to the archive.

## 0.12.0 · Offline materials

- [x] Build a Tungsten material cooker with channel-aware mip generation and DDS block encoding.
- [x] Measure quality and storage for the game terrain. Verify alpha, normals, scalar planes, odd sizes and reproducible output.
- [x] Add DDS export, source comparison and application to the editor, including history and transfer to a fresh player.
- [x] Stage cooked terrain for the Mac game, retain the editable originals in the checkout, and check the packaged game and editor.

Twenty focused spec files passed on all three Tungsten implementations, including a known BC3 block covering all color and alpha selectors. The release graphics suite reported 41 passes, the general asset tests 14 and the compression tests eight. FFmpeg independently decoded all five terrain files. Repeated cooks, the editor and the package produced byte-identical DDS maps.

The development Mac stored 15,379,111 bytes of terrain maps from the three 1K JPEGs and 4,194,384 bytes from the five DDS files, a 72.7% reduction. Both measurements include all 11 levels. Full-resolution root mean square error in 8-bit channel values was 3.02, 2.56 and 3.03 in base color, 1.40 and 1.48 in normal XY, 0.02 in metalness, 0.34 in roughness and 0.38 in occlusion. In six 1440 × 900 screen comparisons with the previous build, full-frame error stayed below 0.16 on a 0–255 scale.

The ad hoc arm64 macOS 27.0 ZIP grew from 6,726,967 to 8,039,152 bytes. From a new unpack, 17 PNGs and one WAV matched the release using independently staged data. This includes a glTF Basis chart and a model preview. An additional chart exported after applying the cooked terrain also produced identical library contents and an identical frame on both paths.

The 49.63-second gameplay and editor recording used the same staged terrain as the app. It shows the night crossing, windmill placement, DDS export, mip 2 of the BC5 normal map, terrain application and the two-crew rescue. All 1,489 frames decoded at 1280 × 800 and 30 fps. The 48 kHz stereo track has matching duration and measured −23.6 LUFS integrated with a −6.5 dB true peak.

## 0.13.0 · Scene scale and profiling

- [x] Choose mesh detail per placement from projected size, with stable transitions, matching shadows and triangle picking.
- [x] Stream detailed terrain in view, support larger editable charts and keep edits, fog and the campaign consistent across scale changes.
- [x] Add live frame and submission measurements, benchmark populated scenes against full detail and compare captures.
- [x] Add Glass Strait, the seventh expedition, with in-game navigation and an editable 80 × 72 chart.
- [x] Verify release builds, portable large charts and the Mac package.

All 24 focused spec files passed on the compiler, interpreter and Ruby implementation. The release suite reported 52 graphics, 10 audio, 14 general import and eight compression passes. Glass Strait's 122 orders light four towers and return both crews to the harbor on day 29 of 30. The test selected each of 94 movement or bridge orders from four camera angles, saved during an escort, restored, won and rewound the replay. Human playtesting is still needed.

On a 128 × 128 test chart, settled close and rotated frames matched full detail byte for byte with 38 and 95 of 256 chunks loaded at high detail. A boundary edit rebuilt three chunks. Undo, eviction and return reproduced the original frame. The overview retains all chart data and simplified geometry. Detailed terrain is generated on demand on the render thread.

The 64 × 64 benchmark measured 60 offscreen frames per mode at 1280 × 720 after five warmup frames, including GPU completion. Both settings kept all 4,096 animated windmills visible with 137 color and 136 shadow calls. The overview intentionally uses different silhouettes and simpler terrain. The figures below are from a single development Mac.

| Detail | Color triangles | Shadow triangles | Median | p95 |
| --- | ---: | ---: | ---: | ---: |
| Full | 1,157,898 | 1,157,886 | 5.49 ms | 6.42 ms |
| Automatic | 225,138 | 225,126 | 3.28 ms | 3.64 ms |

The 8,023,807-byte arm64 macOS 27.0 ZIP passed ad hoc signing, license file, dependency and asset checks. A clean unpack matched all 20 standalone PNGs and a WAV byte for byte. The comparison included a portable 128 × 128 chart, a Basis-compressed glTF model, the new campaign chapter and both the large and small editor views.

[The continuous run](tests/expedition.w) rendered 4,934 frames following the keeper, then played back the entire recording with an orbiting camera. Including the final hold it rendered 9,889 frames at 1280 × 800. It generated 198 detailed chunks, with a peak of 90 resident. Including orders and excluding six warmup frames, p50 was 4.26 ms, p95 6.36 ms and p99 10.65 ms. Ten of 9,883 intervals exceeded 16.67 ms. Peak resident set size was 211,501,056 bytes. This run used cooked assets without sound or display synchronization, and overlapped the end of video production.

The separate 31.07-second Glass Strait recording shows the atlas, a crossing, a beacon at night, an escort, editor placement and the return to port. All 932 frames decoded at 1280 × 800 and 30 fps. Stereo 48 kHz audio and video have equal duration. Integrated loudness measured −23.1 LUFS and true peak −7.4 dB.

## 0.14.0 · Spatial sound in the level editor

- [x] Add independent sound placements, validated WAV assets, undo, copy, rotate, resize, export and older chart compatibility.
- [x] Mix audible sources by distance, time, tide and fog. Bound simultaneous voices and preserve loop phase during camera movement.
- [x] Add editor controls for placement, selection, range, gain, conditions and audition. Author a sound layer for Glass Strait.
- [x] Exercise the complete editor, audio, replay and portable package paths with the new layer.

All 27 bit specs passed in compiled, interpreted and Ruby Tungsten, including a separate set of sound capacity checks. The release tests reported 55 graphics, 10 audio, 14 general asset import and eight compression passes. The WAV tests compared every decoded stereo frame against the codec implementation, verified pan reversal and distance falloff, and detected tampering on import. Old Glass Strait records and saves passed the chart and command validation checks.

The Mac archive targets arm64 macOS 27.0 and is ad hoc signed for local testing. Its ZIP is 8,050,363 bytes. From a fresh unpack, 21 PNGs and two WAV files matched the standalone executable byte for byte, including the sound editor, the 80 × 72 chart with an imported sound, and the Basis model inspector. Each test profile received an identical asset library.

In a repeat of the 4,096-mill test with no other Tureal renderer running, full detail measured 9.17 ms median and 11.46 ms p95. Automatic detail measured 9.00 ms median and 12.95 ms p95. The 80.6% reduction in submitted color triangles was repeatable. Frame times varied substantially across runs and the p95 regressed on this run. This is insufficient evidence for a hardware target or a guaranteed speedup.

Two 9,889-frame follow and replay runs produced byte-identical 164.82-second stereo mixes with 7,911,200 frames at 48 kHz. Both reached 42 concurrent voices, including up to three audible chart sources, with zero dropped voices. The second run, without another Tureal renderer, took 110.94 seconds. Its offscreen frame median was 10.04 ms, p95 18.21 ms and p99 26.16 ms. Of 9,883 intervals measured after warmup, 794 exceeded the 16.67 ms budget. The timing includes offline mixing and WAV writes. It does not measure a live audio device or display.

The 35.10-second Glass Strait video includes a buoy audition, radius adjustment and daylight rule. All 1,053 frames decoded at 1280 × 800, 30 fps. Its stereo 48 kHz AAC track had the same duration and measured −23.3 LUFS integrated with a −7.3 dB true peak.

The separate [Harbor Call project](tools/Harbor-Call.md) reproduced byte for byte from a fresh build, including the imported OBJ, MTL, texture, synthesized WAV, chart and winning solution. A second profile replayed the solution to day 29. After ZIP extraction the ad hoc app and standalone executable produced identical game images and asset libraries.

## Meridian · Perspective renderer study

- [x] Add reusable perspective, planar reflection and high dynamic range passes to the scene renderer.
- [x] Build a flooded observatory with animated machinery, cinematic cameras and controllable lighting.
- [x] Export a GLB geometry reference with matching camera so the scene can be compared independently.
- [x] Inspect captures, compare individual passes and measure frame times across the tour.
- [x] Package the interactive study, verify the extracted build and record the tour.

The [Meridian study](demo/README.md) passed the camera spec on compiled, interpreted and Ruby Tungsten. All 55 checks in the existing graphics suite passed. The extracted Apple Silicon app passed ad hoc signature verification and produced byte-identical poster and GLB files to the development build. The GLFW window path also rendered the scene, with the local display constraining the hidden window to 1800 × 1080. Manual keyboard, mouse and audio device testing remain open.

The 1080p captures changed with reflection, bloom, sun shafts, shadows, texture maps and normal visualization. Restoring all settings reproduced the reference PNG exactly. The independent Ruby check verified GLB chunks, index references, position bounds, normal lengths, color ranges, camera placement and 912,156 placed triangles. Unreal Editor was unavailable for an import or matched run. The 30-second movie decoded with 900 frames and 48 kHz stereo audio at −17.8 LUFS integrated and −3.4 dB true peak.

### Packaged Meridian measurements

Three sequential runs on an Apple M3 Max with macOS 27.0.1 used the offscreen 1920 × 1080 path. Each mode measured 300 frames after 12 warm-ups, averaging 597,216 main-view triangles and 19.76 main-view draws. The timings include shadow, reflection when enabled, primary, post-processing and a GPU completion fence. System load was high even after the other Tureal tests finished. The one-minute load average exceeded 120 during the runs.

| Run | Planar reflection | Mean fps | Median ms | p95 ms | p99 ms | Frames over 16.67 ms |
|---|---|---:|---:|---:|---:|---:|
| 1 | On | 39.13 | 9.68 | 126.72 | 164.79 | 82 |
| 1 | Off | 49.23 | 7.21 | 85.17 | 176.14 | 65 |
| 2 | On | 42.18 | 8.81 | 120.65 | 183.50 | 67 |
| 2 | Off | 58.05 | 6.87 | 79.60 | 148.72 | 56 |
| 3 | On | 37.57 | 11.07 | 109.33 | 183.09 | 101 |
| 3 | Off | 46.09 | 7.39 | 94.53 | 200.42 | 66 |

With all effects enabled, 250 of 900 measured frames exceeded 16.67 ms. Profile the stalls under controlled host load and live presentation before setting a frame rate target. The measurements cover Tureal alone.

## 0.15.0 · Tidelight coastal rendering

- [x] Extend the shared film pipeline to the isometric camera, with reflections, depth-based contact shading and bloom.
- [x] Rework the harbor, lighthouse, vegetation and shoreline for gameplay and editing.
- [x] Provide persistent rendering controls and profile each pass without changing charts or replays.
- [x] Move reachable markers clear of the courier at close range and check their click targets.
- [x] Add terrain change previews, leveling and smoothing with stroke history and direction-independent results.
- [x] Record a reproducible tour of the game and editor with the native sound mix.
- [x] Play the tour in an isolated game session, pause it to compare effects and verify the return to the original chart.
- [x] Compare fixed cameras, validate gameplay and editing, then package and smoke-test the new game build.

### Local evidence for 0.15.0

The graphics settings, terrain, sculpt, tide, camera tour and streaming specs passed on compiled, interpreted and Ruby Tungsten. The release GPU tests covered precise movement targets, selection, terrain preview and undo, playtest isolation, scene ownership, custom shader approval and revocation, large charts, rigging and spatial audio. A magenta texture on one of two ships produced 6,400 matching pixels in Standard and 4,913 pixels in the expected highlight band in Enhanced. The other ship had zero matching pixels in either mode.

The 128 × 128 chart matched the full-detail images with 38 of 256 detailed chunks resident in one view and 95 in a rotated view. Meridian's perspective reference image matched its earlier capture byte for byte. Its camera tests and geometry checks passed again.

One release run of `tests/terrain_bench.w` on the development Mac used a 64 × 64 chart and a hidden 1280 × 720 target. Each rendered frame includes a GPU wait through `glFinish`. Sculpt measurements time the terrain update alone. The host was running other jobs.

| Workload | Samples | Median ms | p95 ms |
| --- | ---: | ---: | ---: |
| Single terrain change | 21 | 1.56 | 13.03 |
| Rotating overview | 60 | 8.23 | 29.84 |
| Close camera | 60 | 7.41 | 30.53 |
| 4,096 animated mills at full detail | 60 | 11.67 | 36.39 |
| 4,096 animated mills at automatic detail | 60 | 10.81 | 31.45 |

Automatic detail submitted 225,138 main-view triangles against 1,639,970 at full detail, with 137 color calls in both modes. The tail times exceed the 16.67 ms frame budget for 60 Hz. No Unreal measurements were taken.

The Apple Silicon app passed strict ad hoc signature verification on macOS 27.0.1. In a separate directory 21 PNGs and two WAVs matched the standalone release with independently cooked assets, including a large exported chart and a Poly Haven preview. The extracted app recorded 720 frames and 24 seconds of stereo sound. The recording was decoded and sampled visually. Live keyboard and mouse operation, listening tests, notarization and Steam deployment remain open.

## 0.16.0 · Night Market

- [x] Index stationary point and spot lights in world space and verify their contribution against the existing moving lights.
- [x] Author, save, rotate, undo and share chart lighting independently of models and sounds.
- [x] Render lamp fixtures, directional pools, sea reflections and a lighting preview with editable controls.
- [x] Build a night expedition with a verified solution and replay. Keep the first seven charts and their saves intact.
- [x] Add market trading, a stall brush, inventory checks and bridge and trade costs in the chart survey.
- [x] Check the packaged editor and game on the GPU and record a tour of the new lighting.
- [x] Measure a repeatable camera path with 0, 40 and 256 stationary lights and save matched frames.

The campaign spec completed all eight expeditions under compiled Tungsten, the interpreter and Ruby. The Night Market solution returned to port on day eight of nine. The GPU test selected all 216 targets across four headings, replayed the win and rewound to the first purchase. Changing the chart clock, undoing, switching to a new chart and copying the campaign restored the expected lighting. A single stationary spotlight in slot 256 reproduced the moving spotlight's PNG exactly.

The Apple Silicon ZIP passed strict ad hoc signature verification. The extracted game matched 24 PNGs and two WAVs from the standalone release, including a fresh Night Market import and a material preview. Its 40-second recording decoded at 1440 × 900 with 1,200 frames and 48 kHz stereo. The live tour test returned to the same unsaved draft and voyage.

### Night Market lighting measurements

The [release test](tests/market_bench.w) drew the harbor at 1440 × 900 on an Apple M3 Max running macOS 27.0.1. Both laps used identical animation and camera positions. The second lap reversed the order of the three light counts. The 256-light case added 216 synthetic lights across the bay. Fixtures and moving lights remained in every image.

| Stationary sources | Peak candidates per cell | Timed frames | Median ms | p95 ms |
| ---: | ---: | ---: | ---: | ---: |
| 0 | 0 | 180 | 6.40 | 33.95 |
| 40 | 16 | 180 | 6.48 | 17.39 |
| 256 | 52 | 180 | 8.15 | 26.40 |

The times include GPU completion and exclude chart loading, atlas upload, gameplay, UI, audio and presentation. All three p95 times exceed the 16.67 ms budget at 60 Hz. The high variance at zero lights warrants a separate investigation. There is no matched Unreal run. Only the sun casts mapped shadows, and local lights do not supply indirect illumination.

## 0.17.0 · Local shadows

- [x] Render point and spot light shadows for solid and alpha-tested geometry on land, water and in reflections.
- [x] Cache depth for static scenery, handle moving lanterns and edits, and expose quality and profiling controls.
- [x] Verify occlusion, visibility at cube seams, recovery after edits and scene isolation. Compare matching views and measure release performance.
- [x] Package both apps, compare their output and record the updated lighting.
- [x] Provide an offline viewer for nine fixed-camera comparisons. Exercise all three layouts at desktop and mobile widths.

The three Tungsten implementations passed the local shadow, graphics preference, light and grid specs. A postfix `while` in the Ruby parser used to execute its body once even when its condition began false. The fix has a parity spec covering shadow atlas sizing and zero iterations.

The GPU checks covered all six directions, cube corners, masked casters, moving lights and geometry, cache restoration, an edited chart and reflected light. One test reduced the red channel behind a wall from 153 to 49 while the exposed pixel remained 243. In Meridian at 26 seconds the layered cache updated 26 of 66 faces, submitting 1,668,576 depth triangles instead of 5,191,487. The cached render matched the full redraw. The game tracks the crew and lantern but omits decorative moving props from the local shadow pass.

### Release measurements

These are separate offscreen runs on an Apple M3 Max under macOS 27.0.1. Both include GPU completion and exclude display, audio and the HUD. Meridian ran from an extracted app. Each mode used 12 warm-up frames and 300 measurements over the same camera path.

| Meridian at 1920 × 1080 | Median ms | p95 ms | p99 ms | Frames over 16.67 ms |
| --- | ---: | ---: | ---: | ---: |
| Full | 8.30 | 8.92 | 9.47 | 0 |
| Without planar reflection | 7.64 | 8.18 | 9.40 | 0 |

The [harbor test](tests/market_bench.w) used four moving lights in addition to the stationary sources below. First frames include shadow map generation. The two warm laps gave 180 measurements per row. The last row includes 216 synthetic lights.

| Night Market at 1440 × 900 | Face size in pixels | First frame ms | Median ms | p95 ms |
| --- | ---: | ---: | ---: | ---: |
| 0 stationary | 128 | 4.44 | 3.58 | 6.38 |
| 40 stationary | 128 | 22.66 | 5.45 | 7.29 |
| 256 stationary | 64 | 80.84 | 7.88 | 9.32 |

The first 40-light and 256-light frames exceeded the 60 Hz budget. An earlier run with the layered cache had 17 slow frames in Meridian. Before layering, the reflection-disabled run coincided with multi-second stalls on this machine. The cause is unresolved. These samples cannot establish sustained frame rates or performance relative to Unreal.

Both ad hoc app signatures passed verification. The installed game matched 27 PNGs and two WAVs from the standalone build, including the extra imported assets. The demo passed its restoration checks and exported 719 placements with 912,156 triangles to GLB. Re-recording the apps after the shadow boundary fix reproduced the hashes of both source movies. The 70-second reel includes 2,100 frames, ten chapters and stereo audio. The [offline comparison](demo/README.md#inspect-the-same-frame-with-different-settings) passed 54 view checks in headless Chrome at 1440 × 900 and 390 × 844.

## 0.18.0 · World-space indirect lighting

- [x] Voxelize static surfaces with albedo, emission and normals, including textured and masked geometry.
- [x] Relight the volume from shadowed direct lights. Gather directional irradiance and apply it to both primary and mirrored views.
- [x] Verify offscreen diffuse color transfer, occlusion, light changes, scene ownership and cache invalidation.
- [x] Add a hands-on gallery lighting experiment with a fixed direct light reference.
- [x] Expose the effect in Meridian, the game, editor and comparison viewer. Preserve previous graphics settings.
- [x] Measure the cost at fixed camera poses, verify the packaged applications and record both scenes.

The [room test](tests/irradiance.w) put a red reflector outside the camera view. The floor changed from RGB (114, 108, 138) to (161, 108, 138). A divider restored (114, 108, 138). With a horizontal spotlight aimed away from the floor the same sample reached (158, 108, 138). A blue emissive texture produced (114, 108, 166) in the absence of direct illumination on the wall. Both directional and lamp shadows feed the calculation. Color transfer has finite range and can leak across geometry thinner than one voxel.

The volume, camera path and preferences specs passed under compiled Tungsten, interpreted Tungsten and Ruby. On the GPU the 128 × 128 chart matched full detail with 38 of 256 chunks in a close view and 95 in a rotated view. Editing a shared boundary rebuilt three chunks. Undo, eviction and returning to the original camera restored the original image. The Glass Strait test selected 376 targets, saved and restored the escort and replayed the expedition. The shared material test retained distinct shading between instances and kept unapproved custom fragments inactive.

### Packaged evidence

Both 0.18.0 Apple Silicon archives were extracted separately and passed strict ad hoc signature verification. The Tidelight app matched 29 PNGs and two WAVs, including the extra chart, material and model checks. Meridian produced 33 images. The [gallery test](tests/gallery_pixels.w) sampled two 9 × 9 regions on the sculpture. With indirect light enabled one changed from (72, 69, 62) to (210, 104, 78), the other from (67, 57, 42) to (87, 176, 182). The wall remained at (254, 194, 76). Restoring the light and leaving the room recovered the exact gallery and courtyard frames. The unmodified day and night views with bounce off matched the previous release. The reflected camera test saw the blue component rise from 85 to 104. A cold rebuild at night agreed with the daytime cache relit at night.

The extracted executables recorded the 360-frame gallery clip and the 2,100-frame game and observatory reel with ten chapters. Both decoded with stereo audio. The offline viewer passed 78 checks covering 13 comparisons, three layouts and two browser sizes. Automatic checks exercised offscreen rendering and scripted input. Live playtests, controller, independent hardware, release signing and Steam installation remain open.

### Fixed camera path timings

Tests used the Apple M3 Max and macOS 27.0.1. Each Meridian row measures 300 warmed offscreen frames at 1920 × 1080. The standalone and extracted builds ran at different times. Each one used the same path in the observatory with planar reflections enabled.

| Build | Indirect light | Median ms | p95 ms | p99 ms | Frames over 16.67 ms |
| --- | --- | ---: | ---: | ---: | ---: |
| Standalone | On | 10.04 | 10.88 | 11.83 | 1 |
| Standalone | Off | 8.97 | 9.85 | 10.30 | 0 |
| Extracted app | On | 12.92 | 15.03 | 17.75 | 6 |
| Extracted app | Off | 11.87 | 16.61 | 19.74 | 14 |

The difference between runs exceeds the median difference between settings. Presentation, input, audio, loading and asset preparation were excluded. There was no Unreal benchmark. These timings do not establish a minimum specification.

At 1440 × 900 with the 40 authored stationary lights, the 180 warmed Night Market frames had a 6.98 ms median and a 9.06 ms p95. The first frame with those lights took 34.65 ms. Rebuilding the surface grid with warm shadow maps took 216 geometry calls in a 19.34 ms frame. The 256-light stress case took 107.16 ms for its first frame and 13.72 ms at p95 after warmup. These spikes still affect interactive editing.

## 0.19.0 · Lighting during map edits

- [x] Benchmark a single-cell terrain edit on Night Market with a forced rebuild as a control.
- [x] Track changed geometry in the renderer and update affected lamp shadows and surface voxels.
- [x] Record the Night Market editing demonstration from a packaged executable.
- [x] Compare edited images against fresh captures, run focused checks and test both packaged demos.
- [x] Validate the extended showreel and repeat the release benchmark after recording.

### Verified changes

The editor now invalidates lighting for the old and new world bounds of changed cells and static placements. The terrain builder records each cell's actual triangle bounds. Changes to shoreline and exposed cliffs include adjacent cells across chunk boundaries. Streaming reports the outgoing and incoming meshes. The renderer tests the boxes against lamp faces, rebakes affected static layers and limits both oblique voxel passes to scissored rectangles. The sun, light injection and probe gather still run on every frame.

The table shows actual refresh counts in `tests/edit_lighting.w`. Each fixed-camera image at 1440 × 900 matched the following cache hit and a forced full rebuild byte for byte. The six undos reproduced the original image. Raising the terrain under an existing mill and then removing the mill also matched the reference. Moving an offscreen reflector while lighting was disabled left no stale light after enabling it again.

| Operation | Lamp faces | Surface voxels | Layers touched |
| --- | ---: | ---: | ---: |
| Open Night Market | 264 | 221,184 | 24 |
| Raise one cell twice | 25 | 180 | 5 |
| Place windmill | 18 | 120 | 6 |
| Move windmill | 25 | 260 | 9 |
| Plant grove | 27 | 360 | 10 |
| Dig pond | 44 | 1,055 | 10 |
| Undo all six changes | 44 | 1,055 | 8 |

The 128 × 128 streaming fixture matched full detail with 38 and 95 of 256 chunks resident at two camera poses. Editing a corner rebuilt the three dependent chunks. The original frame returned after undo and after eviction. Compiled, interpreted and Ruby checks covered chunk dependencies, placement identity, cube-face seams and volume boundaries.

Both arm64 macOS 27.0 archives passed ad hoc signature checks after extraction. The game reproduced 29 PNGs and two WAVs from 0.18.0. The observatory and gallery movies matched their 0.18.0 recordings byte for byte. The editor study uses the game session and mixer in its own private workspace. Press Tab to force the following edits through the full lighting path.

The extended reel decoded with 3,000 frames, 100 seconds of stereo audio and 14 chapters. The packaged observatory also reproduced its exported geometry and all 33 captures.

Three runs of the release benchmark after recording on the M3 Max at 1440 × 900 gave the following results. Each run measured 100 edits per mode. Each timed edit changed one tile, rebuilt the affected mesh, drew the scene and waited for GPU completion. The timings exclude input, chart history, audio and presentation.

| Lighting refresh | Median ms by run | p95 ms by run | Frames over 16.67 ms |
| --- | --- | --- | ---: |
| Local | 10.68, 11.72, 11.14 | 11.35, 12.95, 12.16 | 0 / 300 |
| Full | 23.03, 24.81, 23.93 | 24.09, 25.83, 25.87 | 300 / 300 |

An earlier run with other jobs active took 56.18 ms locally and 135.69 ms with full rebuilding at the median. A later run measured 25.50 and 56.22 ms. The timings vary widely with system load. The frame comparisons and work counts stayed the same. These are offscreen measurements on one machine and there is no matched Unreal timing.

## 0.20.0 · Terrain shadow visibility

- [x] Establish the cost of a cold atlas. With 256 stationary lights plus four dynamic lights, Tureal submitted 19,368,420 depth triangles and the first frame took 55.36 ms.
- [x] Reuse cell boundaries for lamp visibility and preserve the original drawing order.
- [x] Compare full and filtered frames for all lighting densities, including edits and wind.
- [x] Verify packaged builds and document repeatable measurements.
- [x] Bundle both applications, direct editor and lighting tour shortcuts, reference geometry and camera, benchmarks, offline comparisons and a chaptered preview. After extraction into a second location the apps reproduced all 62 PNGs and both WAVs byte for byte, including the imported Night Market chart, cutter model and Rocky Terrain 02 material.

### Verification record for 0.20.0

The [Night Market and terrain benchmarks](README.md#detail-and-frame-profiling) ran three times on one M3 Max under macOS 27.0.1. Each release build drew at 1440 × 900 offscreen and waited for GPU completion. Times exclude presentation, UI and audio. Compare columns within the same run. System load varied between versions.

Every sample in the table rebuilds all six faces per lamp with a warm voxel grid. Four moving lights remain in every scene. Immediate mode submits individual meshes. Batched mode records the same draws for replay and clears the atlas once. Filtered mode also rejects terrain cells outside each face and submits the remaining ranges together. Bounds now include wind displacement, which increased the unfiltered count slightly from the 0.19 baseline above.

| Stationary lights | Triangles before → filtered | Draws before → filtered | Immediate median ms | Batched median ms | Filtered median ms |
| ---: | ---: | ---: | --- | --- | --- |
| 0 | 421,284 → 175,476 | 145 → 123 | 9.05, 8.64, 8.85 | 8.58, 8.31, 8.29 | 9.04, 8.75, 8.53 |
| 40 | 3,938,425 → 806,527 | 1,260 → 1,016 | 27.45, 26.27, 30.23 | 25.96, 24.68, 29.26 | 29.03, 26.86, 26.69 |
| 256 | 19,418,171 → 2,705,659 | 6,107 → 4,413 | 91.63, 83.34, 87.70 | 84.33, 76.93, 78.28 | 70.05, 78.56, 69.04 |

Each median covers 20 frames. All three modes produced byte-identical PNGs at each density. Filtering saved 86% of submitted shadow triangles at 256 lights and reduced the median frame time in all three runs relative to immediate mode. At 40 lights it saved 80% of triangles with mixed timing results. The first frame at 256 lights, including atlas resizing, still took 133–151 ms. On the warmed 180-frame orbit the 40-light p95 ranged from 22–34 ms and the 256-light p95 from 24–46 ms.

The edit benchmark changes the height of one cell and includes terrain upload. Both modes keep cell filtering enabled to isolate the cost of rebuilding the light caches. Local updates touched 25 of 264 shadow faces and 180 of 221,184 surface voxels. The edited frames matched a full rebuild and restoring the terrain recovered the original frame.

| Edit mode | Median ms by run | p95 ms by run | Frames over 16.67 ms |
| --- | --- | --- | ---: |
| Local | 19.25, 18.39, 17.97 | 28.22, 30.60, 30.28 | 238 / 300 |
| Full | 42.70, 37.83, 40.84 | 67.84, 72.10, 73.24 | 300 / 300 |

Both Apple Silicon ZIPs were extracted and their ad hoc signatures checked. The 33 Meridian captures and GLB, 29 Tidelight captures and two WAVs matched the previous build. The interactive comparison passed all 18 comparisons in three view modes at both 1440 × 900 and 390 × 844. All comparison images come from Tureal. There is no matched Unreal run or independent hardware result.

## 0.21.0 · Local reflections

- [x] Add scene-owned HDR cubemaps with box projection, a roughness response, capture exclusions and reuse for static lighting.
- [x] Build an interactive reflection study with a moving off-camera subject and a fixed-camera reference.
- [x] Test face orientation, scene lifetime, toggles, restoration and cost on the GPU.
- [x] Update the movie, viewer, checked Mac demo and reproduction notes.

### Verification record for 0.21.0

Three runs of `meridian --benchmark-silver` used the extracted macOS release on one M3 Max at 1920 × 1080. Each mode swept the same camera path twice for 60 frames per sweep, after six warm-up frames. The second sweep reversed the order of the modes. The rear light rig was hidden so the cache remained valid. Each sample includes rendering the stone mirror, the main image, post-processing and offscreen GPU completion. Presentation, UI, sound and recording are excluded.

| Mode | Median ms by run | p95 ms by run | Over 16.67 ms |
| --- | --- | --- | ---: |
| Sky only | 3.16, 3.10, 3.27 | 3.88, 3.77, 4.18 | 0 / 360 |
| Cached 512 | 3.12, 3.08, 3.30 | 3.92, 3.60, 4.21 | 0 / 360 |
| Live 256 | 3.57, 3.41, 3.69 | 4.28, 3.96, 4.60 | 0 / 360 |
| Live 512 | 3.73, 3.64, 3.87 | 4.35, 4.25, 4.87 | 0 / 360 |

The six views added 162,384 submitted triangles in 16 draws per live refresh in this test. A cached probe submitted none after warm-up. These figures apply only to the Silver room. The denser Night Market game benchmark still measured a median of 37.73 ms for a full shadow rebuild at 256 stationary lights. The live application and other hardware can have different costs. No Unreal timing is available.

The reflection and tour specs passed under the compiler, interpreter and Ruby implementation. A GPU fixture checked six HDR directions, two positions, texture resizing, capture exclusions, cache invalidation and closing one of two scenes. The editor and diffuse light GPU tests passed. Toggling the rear rings changed the image only with the probe active. Reusing the frozen cube and restoring the live cube both reproduced the original image byte for byte.

The extracted game matched the standalone release. Against 0.20, eight game PNGs differed by one step in one or two 8-bit color channels per frame. The observatory GLB remained identical. The comparison viewer passed 138 layout and selection checks across 23 comparisons at 1440 × 900 and 390 × 844. The native recordings produced 3,450 output frames, 115 seconds of stereo sound and 19 chapters.

## 0.22.0 · Lighting, temporal sampling and geometry streaming

- [x] Iterate world-space diffuse transport and test light removal, convergence and cache behavior.
- [x] Add jittered projection, reprojection, neighborhood limiting, disocclusion rejection and cut resets.
- [x] Cook and stream hierarchical geometry pages under fixed GPU and per-frame upload limits.
- [x] Exercise all three in the native player and verify the new recording, comparisons and extracted package.

### Verification record for 0.22.0

Three runs of `meridian --benchmark-rift` used the extracted release at 1920 × 1080 on one M3 Max. Rift preloads the initial view, warms up for 12 frames and measures 180 positions along the same flight per mode. The gallery warms up for eight frames and measures 60 frames per setting at a fixed pose. The times include page updates and offscreen GPU completion. They exclude startup, presentation, sound, UI, readback and encoding.

| Scene | Median ms by run | p95 ms by run |
| --- | --- | --- |
| Rift, spatial AA | 18.00, 17.68, 17.95 | 20.46, 20.05, 20.67 |
| Rift, temporal AA | 18.75, 18.16, 18.06 | 21.84, 21.35, 20.57 |
| Gallery, one bounce | 2.83, 2.88, 2.91 | 3.03, 3.10, 3.31 |
| Gallery, two bounces | 4.16, 4.17, 4.11 | 4.32, 4.34, 4.30 |
| Gallery, four bounces | 6.49, 6.51, 6.46 | 6.70, 6.65, 6.72 |

Rift exceeded 16.67 ms on 427 of 540 spatial frames and 430 of 540 temporal frames. Each pass ended with 321 resident pages out of 5,461. There were 756 uploads during each measured flight, peaking at 12 per frame. A separate cold-start test capped residency at 97 slots and uploads at seven. It checked complete coverage after camera jumps and reproduced the initial image after 120 evictions. Paging covers the 8,388,608-triangle heightfield. The bridge and its metalwork remain regular meshes.

In the [temporal test](tests/temporal.w) the camera moves about 1/16 pixel per frame over a fine pattern. The sum of absolute red-channel differences over 24 frame pairs in a 150 × 100 window fell from 20,010,646 to 2,599,557. This measures temporal stability on that pattern, without evaluating sharpness or independently moving objects. Depth changes, camera cuts and the orthographic path passed separately.

The [gallery pixel test](tests/gallery_pixels.w) measured a shaded 9 × 9 patch at (1200, 350). Its mean display RGB changed from (49, 42, 40) at one bounce to (52, 72, 92) at two and (53, 73, 93) at four. The direct panel stayed at (254, 194, 76). Removing the source discarded its light. Re-enabling the effects restored matching images byte for byte.

The terrain cooker, camera tour, irradiance and graphics preferences passed on all three Tungsten implementations. Binary streaming also exposed two Ruby host issues. A typed u8 array lost its element type at write time, and a failed class method could retry without its block, discarding file validation errors. The [file handle tests](../../spec/core/file_handle_spec.w) cover both cases.

The extracted game matched the standalone release across 30 PNGs and two WAVs. The viewer passed 168 layout and selection checks at desktop and phone widths. The six recordings produced 4,350 frames, 145 seconds of stereo audio and 27 chapters. Both local app signatures passed verification. No Unreal run or independent hardware measurements are included.

## 0.23.0 · Mesh clusters, skylight and motion

- [x] Track transforms and deformation across consecutive color passes and verify velocity reprojection.
- [x] Add occluded sky transport and visibility-aware probe sampling.
- [x] Stream ordinary 3D triangles under a fixed residency and upload budget.
- [x] Record the new study, compare images and verify both Mac applications.

### Verification record for 0.23.0

The [Orrery](demo/README.md#orrery) benchmark ran three times on one M3 Max Mac at 1920 × 1080. Each configuration uses the same four-second path with temporal sampling, two diffuse bounces, a preloaded first view and 12 warm-up frames. Each run measures 120 frames per row. Wall time includes animation, page selection, upload, drawing and waiting for GPU completion. Presentation, HUD, audio and recording are excluded.

| Cumulative configuration | Median ms in run order | 95th percentile ms | Frames over 16.67 ms |
| --- | --- | --- | --- |
| Root mesh, short rays, camera AA | 4.78, 4.95, 4.40 | 18.70, 8.73, 5.97 | 9, 1, 0 |
| Streamed detail | 11.16, 9.11, 8.41 | 29.52, 18.54, 12.03 | 17, 8, 0 |
| Extended lighting | 14.93, 13.44, 12.59 | 43.64, 19.79, 13.75 | 43, 12, 1 |
| Object vectors | 15.23, 14.75, 12.53 | 44.46, 24.36, 13.22 | 39, 38, 0 |

The full pass exceeded 16.67 ms on 77 of 360 frames. The variability between runs makes small differences between settings inconclusive. There is no Unreal timing or sustained 60 fps claim.

**Geometry.** The 196,608-triangle braid has a 3,680-triangle root. Each streamed run ended with 383 resident clusters out of 1,023 and selected 192 clusters with 98,304 triangles. There were 26 uploads per timed path, at most two per frame. The [cold test](tests/clusters.w) used 63 slots and a cap of five uploads, kept all source faces represented during jumps and restored identical pixels after 40 evictions. A separate [preview](tools/preview-mesh.w) of the local Khronos WaterBottle GLB showed 774 triangles at the root and 4,510 triangles across 16 leaves. Repeated cooks and captures matched byte for byte. Split normals, UVs and other locked borders can prevent reduction entirely on triangle soup.

**Lighting.** In the [irradiance test](tests/irradiance.w), a distant red reflector raised the red channel of a shaded patch from 114 to 127. Offscreen baffles reduced the blue channel under the sky from 221 to 165. Removing them restored the open-sky image exactly. Geometry beyond the finite grid cannot block the sky. Small features may still leak light.

**Motion.** The [temporal test](tests/temporal.w) measured horizontal motion of +19.31 and −19.31 pixels on opposing placements and a vertical displacement of −9.65 pixels for a moving joint. On a fine pattern moving one pixel per frame, the sum of absolute red-channel errors against a stationary reference fell from 252,388 to 145,946 with object tracking. The 150 × 100 patch ends at the same pose and jitter index after 17 frames. This is a single synthetic test. Occlusion, cuts and stationary frames were checked separately.

The focused cluster, glTF, rig, tour, graphics settings and irradiance specs passed on compiled Tungsten, the interpreter and Ruby. Both ad hoc signed apps were extracted and checked. Meridian reproduced 71 PNGs and the reference GLB. Tidelight matched 31 PNGs and two WAVs with an extra chart and model.

The viewer passed 204 checks covering 34 comparisons in three display modes at 1440 × 900 and 390 × 844. The full reel and preview each contain 175 seconds of stereo audio, 5,250 frames and 37 chapters. Both applications, the HTML, reference captures and all five timing logs in the extracted demo matched the verified files. The five launchers passed shell syntax and executable permission checks.

## 0.24.0 · Streaming, indirect light and temporal stability

- [x] Cache geometric light paths across bounces and frames while recomputing radiance.
- [x] Load triangle pages off the render thread under a byte budget and test camera jumps.
- [x] Track procedural wind and reject stale history under translucent effects.
- [x] Update Orrery, compare release timings and verify the extracted players.

### Verification record for 0.24.0

The [player](demo/player.w) ran three times from the extracted release on one Apple Silicon M3 Max Mac. Each mode preloads the initial camera, warms up for 12 frames and measures 120 frames at 1920 × 1080. The figures include CPU work, uploads and GPU completion. They exclude the initial fill, window presentation, sound, HUD and recording.

| Configuration | Median ms in run order | 95th percentile ms |
| --- | --- | --- |
| Root mesh | 3.91, 3.92, 3.86 | 4.04, 4.04, 3.98 |
| Streamed detail | 5.14, 5.01, 5.14 | 5.77, 5.32, 5.99 |
| Extended lighting | 10.17, 10.05, 10.16 | 10.57, 10.26, 10.60 |
| Object vectors, retrace each bounce | 10.23, 10.26, 10.40 | 10.42, 10.68, 10.60 |
| Reuse ray hits | 4.99, 4.96, 5.09 | 5.24, 5.15, 5.39 |
| Add background reads | 4.86, 5.05, 6.43 | 5.08, 5.31, 8.52 |
| Eclipse, separate camera and effects | 5.43, 5.32, 5.40 | 6.12, 5.65, 6.00 |

**Lighting.** The first six rows are cumulative on an identical flight. With object vectors, replacing 240 full ray traversals over the 120 measured frames with cached hit addresses roughly halved median frame time. Both configurations recomputed all two-bounce lighting. A separate four-bounce test and a moving nine-sample Eclipse shot each matched the corresponding freshly traced pixels exactly. In the [lighting test](tests/irradiance.w), a sky change needed zero new traversals, while adding and removing an offscreen baffle each needed one. The hit cache consumes 13.5 MiB for 64 directions. Every surface edit still invalidates it in full.

**Mesh streaming.** The [cold test](tests/clusters.w) limited uploads to five clusters and 128 KiB per update and the queue to 256 KiB. Peak payload was 130,536 bytes. All four settled views matched synchronous reads byte for byte after 40 evictions. Abrupt cuts, teardown with pending reads and a truncated payload preserved the root or ended cleanly. Background reads introduce a delay before refinement. The measured asynchronous flight ended with 24 uploads and 12 frames with requests pending, versus 26 uploads and no pending frames in the synchronous case. These measurements establish the frame budget for uploads. They do not show a consistent timing improvement from the reader.

**Motion.** The [temporal test](tests/temporal.w) detected 1.17 pixels of wind motion on a stationary placement. Pausing or removing its animation tag stopped the motion. A pane hidden behind opaque geometry left the mask clear. In [Eclipse](tests/eclipse_pixels.w), 130,141 of 132,161 gold pixels coincided with visible ring light. The center of the opaque planet had none. Turning the filter off changed 105,608 mask pixels above the test threshold. This measures the location and extent of the response. It does not measure perceived sharpness.

**Scope.** No timed Orrery or Eclipse frame exceeded 16.67 ms on this machine. The separate Rift flight still exceeded that threshold on 131 of 180 frames with temporal AA. Its median was 17.47 ms and its 95th percentile was 20.67 ms. These are offscreen development measurements. No Unreal comparison run or minimum-spec certification is included.

The tour, irradiance and cluster specifications passed with compiled Tungsten, the interpreter and Ruby. The import checks covered the eight local Khronos GLBs and an unmodified raylib fragment shader. The repackaged game matched the standalone release across 31 PNGs and two WAVs with optional chart and model inputs. The packaged demo produced 79 PNGs and retained the previous geometry export exactly.

The offline viewer passed 222 selections covering 37 comparisons in three display modes at 1440 × 900 and 390 × 844. Both movie sizes decoded successfully with 5,250 frames, 175 seconds of stereo audio and 37 chapters. The extracted applications passed strict ad hoc signature checks and matched the individual verified bundles. Six launchers passed executable and shell syntax checks. Checksums verified all 19 release artifacts.

## Alpenglow

### 0.25.0 · Rift performance and atmospheric lighting

- [x] Time three 0.24.0 flights and capture reference frames.
- [x] Isolate vegetation, terrain and camera pass costs in release builds.
- [x] Combine the active forest into one instanced draw per pass. Retain per-tree culling and reset motion identity on replacement.
- [x] Share the mesh refinement heap with terrain. Reuse the selection when the camera holds still and finish pending reads.
- [x] Add perspective contact shading and height-dependent shadowed mist before temporal AA.
- [x] Repeat the same midday flights, measure the new lighting separately and compare the captures.
- [x] Verify the application bundles, offline comparisons and recordings.

### Reproducing the profile

Run these commands from the bit directory on the same machine, one at a time.

```sh
./compile --release -o build/rift_profile tests/rift_profile.w
./build/rift_profile
./compile --release -o build/rift_batches tests/rift_batches.w
./build/rift_batches
./compile --release -o build/meridian meridian.w
./build/meridian --benchmark-rift
./build/meridian --capture-rift build/rift-current
../../bin/tungsten tests/rift_pixels.w build/rift-current
```

Pass a second capture directory from 0.24.0 to the last command to compare five fixed views. The [pass profiler](tests/rift_profile.w) flushes and waits for the GPU at every stage. Its times include CPU work and synchronization. They do not add up to normal frame times. Removing a layer also changes the number of covered pixels. Use the uninterrupted benchmark for frame budgets.

With separate vegetation batches, removing just the trees reduced median sun time from 10.25 to 4.62 ms in the first diagnostic run. A second run isolated the batch change with the new scheduler active in both variants. Median counts below include the sun, reflected camera and main camera. All three passes used the same number of triangles in both modes.

| Midday forest | Draws | Sun triangles | Mirror triangles | Camera triangles | Stream ms | Sun ms | Mirror ms | Camera ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Separate groups | 896 | 682,697 | 444,086 | 480,340 | 0.96 | 8.71 | 4.85 | 5.63 |
| Shared group | 589 | 682,697 | 444,086 | 480,340 | 1.34 | 4.27 | 2.78 | 3.36 |

Packing placements when the selected leaves changed added CPU work. Removing the grouped trees saved only three more median draws. Removing terrain cut that count from 589 to 9. Terrain submission and repacking are the next places to measure. The detailed Alpenglow camera submitted a median 748,022 triangles. The initial atmospheric shader took 2.29 ms with synchronization before the distant contact cutoff was adjusted.

The [batch regression test](tests/rift_batches.w) compares both submission paths at 960 × 540 through 64 frames of movement, partial refinement, a forced root and recovery. Every frame matched on page count, uploads, pending pages and the triangle counts of all three views. Neither path generated object velocities for the stationary landscape. The total fell from 53,087 to 34,694 draws. The final frames differed by 0.061 RMS on an 8-bit RGB scale.

### Flight results

These measurements used the offscreen Apple Silicon M3 Max renderer at 1920 × 1080 with completion at the end of each frame. Each flight preloaded the initial view, warmed up for 12 frames, then sampled the same 30-second route at 180 positions. Every configuration used 321 slots and uploaded 756 pages with a peak of 12 per frame. The sun target stayed at 4096 × 4096. The mirror stayed at 960 × 540. Each cell reports the median and 95th percentile in milliseconds. Run order within the three pairs was old first, new first, old first.

| Temporal AA on | Pair 1 | Pair 2 | Pair 3 | Over 16.67 ms |
|---|---:|---:|---:|---:|
| 0.24.0 midday | 24.25 / 34.15 | 21.71 / 25.00 | 23.64 / 29.27 | 524 of 540 |
| 0.25.0 midday | 7.90 / 9.52 | 7.56 / 9.18 | 7.53 / 9.78 | 0 of 540 |
| 0.25.0 Alpenglow | 7.82 / 9.12 | 7.66 / 8.79 | 8.29 / 10.50 | 3 of 540 |

The first two rows compare the same scene. Alpenglow changes tree geometry, light direction, exposure and atmospheric effects. It runs last within each new build. The runs exclude presentation, input, audio, overlays and cold shader setup. An earlier set of paired trials during development had large stalls, including 167 and 241 ms 95th percentiles in two midday runs. The cause remains unconfirmed. Both logs are retained. The final run used the corrected shader. A subsequent change gave the two mist and sun-shaft captures distinct filenames without changing rendering. These measurements do not establish a guaranteed frame rate, a minimum machine specification or parity with another engine.

The [image check](tests/rift_pixels.w) found RMS differences of 0.015 to 0.127 on an 8-bit RGB scale across five original views. Grouped instances can differ at silhouettes because their transforms run in the vertex shader. The camera, materials, terrain cut and visibility tests stayed the same. At six seconds in Alpenglow, the mist threshold was crossed by 1,662,102 pixels and the contact threshold by 295,253. Neither threshold measures preference or physical accuracy. The corrected contact pass left the distant sky test region unchanged above threshold. Restoring both effects reproduced the nine-sample capture byte for byte.

### Package verification

The page priority, terrain cooker, cluster and tour specifications passed compiled Tungsten, the interpreter and Ruby. GPU checks covered page eviction, asynchronous mesh reads, instance motion, occluded transparency with and without fog, and camera cuts. Both packaged applications passed strict ad hoc signature checks and matched their independently extracted bundles. Meridian produced 83 captures. Its exported observatory geometry matched 0.24.0 exactly. Tidelight matched the standalone game with the optional chart and glTF inputs, including editor lighting and six undos.

The offline viewer passed 240 selections across 14 scenes, 40 comparisons, three layouts and two viewport sizes. Both sets of [timing charts](tools/rift-report.rb) passed desktop and mobile checks. The full and preview reels decoded successfully with 5,250 frames, 175 seconds of stereo audio and 37 chapters. All six launchers passed permission and shell syntax checks. The SHA-256 manifest verified 23 artifacts. The builds are for local Apple Silicon testing. Steam integration, notarization and independent hardware qualification remain open.

## Terrain submission

- [x] Recheck the 0.25.0 release flight and save the original frames.
- [x] Share a bounded vertex buffer and topology across terrain slots.
- [x] Submit only visible pages in one indexed multi-draw per pass.
- [x] Compare cold streaming, camera cuts, eviction, memory bounds and restored pixels against the separate page path.
- [x] Cache static scatter transforms per page and invalidate the cache on repopulation.
- [x] Regenerate changed cells in Tidelight and instrument both construction and copying.
- [x] Check the extracted apps, both editor detail levels and six-step undo.
- [x] Time the final releases in balanced order and verify the profile kit.

### 0.26.0 · Rift and Tidelight

On the 1080p Rift camera at six seconds the sun, reflection and camera together issued 616 geometry calls with individual page ranges and 12 with multi-draw. **Z** switches only the submission method. Both modes use the same 14,077,476-byte pool. The 321 slots share an index buffer. That count excludes driver overhead, the page directory, textures and vegetation. Multi-draw reduces calls into the driver. It still draws each visible range.

The [64-frame test](tests/rift_batches.w) counted 53,087 calls with independent forest and terrain batches, 34,694 with a single instanced forest, and 768 with both optimizations. Every frame matched the selected page counts, uploads and triangle totals in all three passes. The last two paths had identical settled pixels. [Page tests](tests/pages.w) covered a byte limit one byte short of 98 slots, a teleport, a return and 120 evictions with 97 slots. The eight fixed Rift captures from the two releases were byte identical, including Alpenglow, the contact and mist comparisons, layered page colors, root-only terrain and both AA modes. The static GLB matched 0.25.0 exactly.

### Paired release measurements

Two sets of three pairs compared extracted macOS releases on the same M3 Max. The starting build alternated across all six pairs. Each flight at 1920 × 1080 with temporal AA used 12 warmup frames and 180 timed frames. The median column is the median of six flight medians. The p95 range shows the lowest and highest individual flight p95. Counts use all 1,080 timed frames per row.

| Camera | Release | Median ms | Range of p95 ms | Over 16.67 ms |
|---|---|---:|---:|---:|
| Midday | 0.25.0 | 12.97 | 15.98–18.38 | 77 |
| Midday | 0.26.0 | 7.03 | 9.69–10.80 | 6 |
| Alpenglow | 0.25.0 | 13.43 | 16.75–20.28 | 111 |
| Alpenglow | 0.26.0 | 7.78 | 9.98–11.99 | 10 |

All flights had 756 uploads, a peak of 12 per frame, and 321 of 5,461 pages resident at the end. Every new flight issued 2,160 geometry calls across its 180 measured frames. These paired runs measure the entire release change, including tree transform caching. The earlier prototype with a shared vertex pool but no transform cache had intermittent p95 spikes above 60 ms under load. Host load varied, so use the paired results and repeat on the target machine. This test waits for the GPU but excludes presentation, UI, audio and input. No cross-engine or minimum hardware claim follows from it.

The [stage profiler](tests/rift_profile.w) waits for the GPU after each pass. With the forest already combined, enabling the terrain pool increased the median streaming stage from 1.92 to 2.37 ms in this run. The sun fell from 6.21 to 3.69 ms, the reflected view from 4.28 to 2.46 ms and the main camera from 4.97 to 3.06 ms. The median triangle counts stayed at 682,697, 444,086 and 480,340 respectively. Use the paired flights for overall timing.

The [profile kit](README.md#assemble-a-local-demo-for-macos) contains both locally signed Apple Silicon apps for macOS 27, the two recorded tours, six launchers and the offline report. The extracted kit matched both tested applications, both recordings and the benchmark files. The report displayed four summaries, 24 trial bars and four sculpt timings at both 1440 × 900 and 390 × 844. The videos decoded with 900 and 540 frames and stereo sound. The player produced 84 screenshots. The game matched the standalone executable with the Night Market chart and glTF preview.

### Cell updates in the editor

[ChartCache](game/charts.w) already knew which neighboring cells were affected. [Coast](game/coast.w) now regenerates those cells in each resident detail level. The [mesh editor](native/patch.h) coalesces contiguous ranges and replaces only the changed vertices when offsets stay fixed. If an edit changes topology, it assembles new streams while the old buffers are still valid. Each overview ground mesh can retain up to 64 KiB for resizing, at most 16 MiB for all 256 chunks of a 128 × 128 chart. A larger resize can still wait for a GPU read. A transient CPU buffer of 108 bytes per output triangle is needed during replacement.

The first implementation sent several small writes into newly allocated buffers. It regressed the overview sculpt median from 0.89 to 2.30 ms. A CPU mirror alone still took 2.01 ms. Timing generation and upload separately showed that the overview ground upload accounted for about 50 ms of each 42-edit block. Assembling complete streams before replacement brought this stage below 0.3 ms per block in the diagnostic build.

The final [release benchmark](tests/terrain_bench.w) alternated whole chunks and changed cells in four blocks, with 84 edits per policy per camera distance. The brush raised 21 cells and returned over the same cells, crossing the edges at columns 24 and 32. Times cover CPU work through submission. Rendering, GPU completion, editor history and disk access are excluded.

| 64 × 64 chart | Whole chunks p50 / p95 ms | Changed cells p50 / p95 ms | Regenerated | Copied | Whole chunks |
|---|---:|---:|---:|---:|---:|
| Overview | 0.89 / 1.28 | 0.60 / 1.01 | 6,328 | 14,888 | 91,104 |
| Close | 5.96 / 20.02 | 1.13 / 2.11 | 94,840 | 14,888 | 1,443,104 |

The [12-edit comparison](tests/patches.w) changed heights, holes, bridges, wind-animated vegetation, structures and tides at chunk boundaries. It matched images, bounds and submitted triangle counts against full dirty-chunk regeneration, including the return to overview. It generated 13,860 triangles and copied 151,107 of the 407,610 in the reference. The separate [Night Market benchmark](tests/edits_bench.w) includes lighting, drawing and GPU completion. With local lighting it measured 12.63 / 16.38 ms at p50 / p95 across 100 edits. Forcing a lighting refresh took 30.99 / 44.84 ms. Both used the new geometry path.

The chunk, stream, page priority, terrain cooker, cluster and tour specs passed compiled, interpreted and on Ruby. Release tests also exercised camera jumps, batched character motion, wind, skinning, transparent occlusion, shadow targets, playtest, map replacement and independent scene release.

## Local changes to indirect light

- [x] Project edited voxels onto the affected probes for each ray direction.
- [x] Update only those rectangles in the first-hit cache.
- [x] Compare complete path atlases and rendered images with full retracing.
- [x] Measure edit and roof changes, including the time spent finding affected paths.
- [x] Show the work in the live game and demo. Verify packaged builds.
- [x] Compare cell traversal against an analytic blocker and measure its cost separately.

### 0.27.0 · Night Market and the Orrery

The [planner](lib/path_updates.w) projects a conservative box covering all recaptured voxels onto the twelve probe layers along each ray direction. The [GPU update](native/irradiance.h) draws one batch of non-overlapping rectangles into the existing atlas. The renderer keeps the first-hit addresses and attenuation outside the rectangles. It recomputes the light traveling along these paths every frame. The projection only applies to cached surfaces with an unchanged grid and reach. A region change, full rebuild or solver change retraces all paths.

Early release measurements put planning at 0.384 ms for the short Market rays, 0.837 ms for long rays and 0.791 ms for the shutter. Moving the inner loop to typed Tungsten arithmetic and writing the rectangles into a packed byte array brought these readings to 0.034, 0.054 and 0.054 ms. The update map computes column totals lazily from the same rectangles.

The [paired release test](tests/path_bench.w) alternates full, local, local and full retracing, keeping partial surface capture in both policies. It compares the entire RG32F cache and the rendered frame for both states. The table shows the median of three results for each statistic on an M3 Max at 1440 × 900 offscreen. Each run has 80 complete frames per policy, including GPU completion. Each phase measurement uses a separate set of 20 samples with synchronization between passes. Times are in milliseconds. The frame samples exclude readback, presentation and sound.

| Change | Paths updated | Local plan | Trace full → local | Frame p50 full → local | Frame p95 full → local | Frames over 16.67 ms full → local, of 240 |
|---|---:|---:|---:|---:|---:|---:|
| Raise square, short rays | 3,905 / 884,736 | 0.035 | 1.03 → 0.66 | 13.16 → 13.06 | 17.94 → 17.46 | 19 → 19 |
| Raise square, long rays | 16,517 / 1,769,472 | 0.053 | 1.49 → 0.72 | 15.24 → 14.35 | 18.13 → 17.89 | 35 → 25 |
| Toggle roof every frame | 40,178 / 1,769,472 | 0.055 | 1.87 → 0.77 | 11.70 → 12.16 | 15.16 → 15.19 | 6 → 9 |

The fixed-camera shutter stress case slowed down in all three runs. Its separate phase timings show higher capture and light transport times with local updates. Timing those passes separately inserts waits, so the measurements do not isolate the cause. Tail latency varied considerably. For example, local long-ray Market p95 ranged from 15.97 to 28.07 ms.

The [moving orbit](tests/shutter_bench.w) enables temporal AA, advances the clock and leaves 14 warm frames between changes. In each run the roof changed 20 times per policy. Changed-frame p50 went from 12.76 to 12.30 ms and p95 from 14.82 to 14.48 ms. The first of three runs had a slightly slower local median. Warm p50 went from 12.82 to 12.96 ms. Both modes remain available through **F2**. Keep local updates enabled for the editor and spaced changes. Test frequent switches on target hardware.

The [visibility shader](assets/shaders/visibility.glsl) checks each cell crossed between a biased receiver and a nearby probe when extended lighting is active. In the [one-cell box test](tests/visibility.fs), the analytic reference detected 13,080 crossings. Three interior samples missed 3,522 of them. Traversal matched the reference. The moving camera with a warm path cache took 11.72 / 16.89 ms at p50 / p95 with sampling and 11.98 / 17.22 ms with traversal. The [pixel comparison](tests/probe_pixels.w) found 571,071 pixels with a change of at least four levels in one RGB channel in the 1080p Orrery. The difference image shows magnitude and cannot establish ground truth for that room. Subvoxel gaps and missing geometry remain.

### Verification and reproduction

The projection and irradiance specs passed on compiled Tungsten, the interpreter and Ruby. The [editor check](tests/edit_lighting.w) compared full atlas bytes and images across the initial scene, five operations and six undos. The irradiance, reflection, temporal AA and local shadow GPU checks passed. Packaged Meridian produced 86 PNGs. Eight Rift comparisons and the GLB matched 0.26.0 byte for byte. Packaged Tidelight matched the standalone game for 31 PNGs and two WAVs including optional chart and glTF inputs.

Follow the [lighting kit instructions](README.md#assemble-the-lighting-demo) to rebuild the two recordings, raw logs and offline report. The five views and 17 table rows passed layout checks at 1440 × 900 and 390 × 844. Both recordings decoded completely with stereo audio. The extracted archive matched both tested app bundles, strict signatures, clips, report and logs. All six launchers were executable and passed shell syntax checks. This kit targets local Apple Silicon testing.

## Temporal reconstruction

- [x] Build a fixed-time, supersampled HDR reference for the main camera.
- [x] Measure revealed surfaces, moving opaque and transparent edges, and the Eclipse camera.
- [x] Improve the temporal resolve and compare quality and GPU time with the previous implementation.
- [x] Expose the comparisons in Meridian and verify the packaged renderer and Tidelight editor.
- [x] Compare moving terrain and a rotating chart. Add a clean photo export to the game and editor.

### 0.28.0 · Resolving motion

[Film](lib/film.w) integrates an odd square grid of camera offsets using its existing pair of RGBA16F history surfaces. The camera remains fixed in time with the center sample last. A [coverage pattern](tests/coverage.fs) repeats once per pixel in both axes. The 3 × 3, 5 × 5 and 7 × 7 references matched separately shaded constant radiances for 2, 6 and 8 covered subpixels to within one display level on average. The primary samples share reflections, shadows, geometry and lighting. Depth-dependent display effects use center depth. Tidelight's orthographic materials keep their display RGB convention.

The [temporal shader](assets/shaders/temporal.fs) reconstructs center color on rejected history. Velocity disagreement and the contribution of transparent layers are tested at the raster sample and stable center. Either can invalidate history for the following frame. Bilinear interpolation variance and motion magnitude reduce the contribution of prior samples. Reducing it for all moving pixels had increased the [fine pattern test](tests/temporal.w) error sum from 145,946 to 172,084 for exact one-pixel motion. Including the fractional offset brought it to 144,792. The stationary pattern and slow pan retained their original measurements.

In the [controlled test](tests/reconstruction.w) two diagonal panels translate 5.375 pixels per frame over a striped surface. Against 49 samples per pixel, the trailing opaque edge fell from 21.63 to 11.68 RGB RMSE and the leading edge from 20.78 to 11.41. The newly revealed strip went from 5.34 to 3.05. On the translucent panel the corresponding edges went from 17.87 to 9.63 and 17.12 to 9.84. The swept background improved from 1.52 to 0.94 and the untouched background stayed at 0.75.

### Matched camera comparisons

[Quality measurements](tests/quality.w) compare the displayed RGB values, including bloom and tone mapping, with 25 subpixel samples at the same time. Two sequences of eight frames follow twelve warm-ups each. The second number is the error in the change between successive frames over fourteen frame pairs. Both metrics use root mean square error in 8-bit channel levels. The change measurement includes errors in motion and cannot isolate flicker.

| View | Spatial color / change | Previous TAA | Reconstructed TAA |
|---|---:|---:|---:|
| [Eclipse](tests/eclipse_bench.w) · 1920 × 1080 | 6.26 / 8.66 | 8.05 / 10.25 | 5.23 / 6.65 |
| [Night Market](tests/market_temporal.w) · 1440 × 900 | 3.52 / 4.90 | 6.15 / 7.35 | 3.73 / 4.84 |
| [Rift](tests/rift_temporal.w) · 1920 × 1080 | 3.03 / 4.18 | 3.71 / 4.89 | 2.60 / 3.37 |

The new filter is the default when temporal AA is active. The game's default remains spatial. Its Night Market color score was better and the difference in frame-change error was small. In Meridian use **F6** for the two temporal methods and **F7** to inspect a 25-sample reference.

### Timing and verification

Each 1080p Eclipse release trial on the M3 Max used 128 frames per policy in four blocks, testing the previous filter in the first and fourth. Timings include GPU completion and exclude display, audio, capture and reference rendering. Separately synchronized vector and resolve timings varied from 3.67 to 12.80 ms across the six blocks of measurements. There is no consistent evidence for a faster resolve. The median of the three p50 frame times improved by 0.77 ms. The p95 increased in every trial.

| Trial | Previous p50 / p95 ms | Reconstructed p50 / p95 ms |
|---|---:|---:|
| 1 | 27.50 / 44.55 | 26.92 / 49.74 |
| 2 | 31.09 / 48.41 | 27.02 / 54.06 |
| 3 | 27.69 / 49.19 | 26.13 / 50.14 |

The graphics settings and tour specs passed on all three engines. The [photo test](tests/photos.w) verified distinct saves, chart preservation, history restart and standard mode. Packaged Tidelight matched 32 PNGs and two WAVs including the optional inputs. Meridian produced 88 PNGs. The previous Eclipse mode matched the 0.27.0 image exactly. The Rift, temporal and Alpenglow stills matched both releases with the corresponding setting. To reproduce that check, pass both capture directories in release order to `build/rift_temporal`. The GLB and unchanged spatial, observatory, gallery and Silver views matched 0.27.0.

The [temporal demo](README.md#assemble-the-temporal-aa-demo) passed archive and checksum verification. Both extracted apps matched the signed test bundles. All six launchers passed shell and executable checks. The 900-frame Orrery and 540-frame editor recordings decoded with stereo audio. Both zoom levels and all four views worked in three scenes at 1440 × 900 and 390 × 844. Live input, sustained frame pacing and additional GPU families still need testing.

## Animated materials

- [x] Share displacement between primary, reflected, sun, local shadow and velocity views.
- [x] Track previous material parameters and reload all shader variants atomically.
- [x] Test coverage, culling, pause, camera cuts, moving instances, skinning and shadow updates.
- [x] Demonstrate the material in a playable scene and profile the motion pass.
- [x] Verify the local macOS game, editor and renderer builds.

The 0.29.0 [Silk flight](demo/README.md#silk) uses two placements of one grid. Each vertex is evaluated at both timestamps after applying the corresponding pose. Material revisions prevent a new program from replaying its predecessor. The [GPU test](tests/deformation.w) deliberately fails the third shader variant, then measures motion with the previously installed shader. It also checks that the shadow of an animated wall agrees with a physical wall, that an uncovered lamp lights its receiver and that a hidden caster leaves no stale reflection.

With a locked camera the [image comparison](tests/silk_pixels.w) found 139,989 changed pixels on the left and 156,349 on the right in the motion view. The central strip had zero above the test threshold. Switching the gust off and back on reproduced the original PNG exactly. These waves are procedural. Picking stays on the rest mesh and moving surfaces do not contribute to the static indirect-light bake.

### Motion replay measurements

The [Eclipse release benchmark](tests/eclipse_bench.w) ran offscreen on an Apple M3 Max at 1920 × 1080. Each trial used material, direct, direct and material blocks in that order. Each mode measured 64 synchronized motion passes and 96 separate full frames. Draw count had a median of 185. The eight compared images in each block matched the reference RGB exactly. Direct replay keeps the camera depth texture bound, reuses each vertex array and avoids resending matching transforms. The CPU column includes any time spent waiting inside the driver. Fenced time also waits for GPU completion. All times are milliseconds.

| Trial | Replay | CPU median | Fenced median | Frame p50 | Frame p95 |
|---|---|---:|---:|---:|---:|
| 1 | Material | 1.586 | 10.646 | 27.43 | 51.25 |
| 1 | Direct | 0.679 | 9.016 | 24.96 | 44.60 |
| 2 | Material | 1.495 | 2.644 | 13.34 | 16.88 |
| 2 | Direct | 0.638 | 1.516 | 14.21 | 35.98 |
| 3 | Material | 1.481 | 2.617 | 13.76 | 16.82 |
| 3 | Direct | 0.637 | 1.629 | 13.60 | 17.89 |

Median CPU submission across trials fell about 57%. Full-frame p95 increased in two trials. These measurements establish a reduction in the cost of sending motion draws. They do not establish a steady frame rate. The earlier comparison with uniform reuse alone gave inconclusive frame times.

### Festival shadow measurements

[Festival](demo/Festival.isle) is a standalone five-day expedition. [The solution test](spec/festival_spec.w) verifies a rescue, a trade, two lights and a return to port in 39 actions. It repeats the solution on a fresh voyage. The chart and editing checks passed on the compiler, interpreter and Ruby implementation. [The game test](tests/festival.w) exercises the palette, preview and material lifetime across chart changes.

The [night editor test](tests/festival_bench.w) rotates through two shadow strategies in a fixed 1440 × 900 view. The deployed path retains the transformed box for each animated caster, reuses face intersections for unchanged volumes and refreshes the union of current and departing regions. The box reduced this view from 74 to 73 dirty faces, from 432 to 431 calls and from 511,597 to 510,371 triangles. It saved little work here. Across three paired runs the median frame times for sphere and box respectively were 45.20 and 42.47, 22.99 and 16.67, then 16.66 and 17.14 ms. Background load varied substantially.

Layering reduced submission to 71 draws but incurred extra depth copies. A separate trial clearing all 78 faces at once increased median frame time in two of three comparisons. That experiment was removed. The game retains the selective redraw path. Reduce the affected area of long thin objects further before adding more dynamic lights.

### 0.29.0 package verification

The [Silk kit](README.md#assemble-the-silk-demo) passed archive, checksum and signature checks. The eight launchers passed executable and shell syntax checks. The extracted apps matched the tested bundles. Festival started from the extracted chart using a clean profile. Tidelight produced matching standalone and packaged sets of 32 PNGs and two WAVs. Meridian produced 95 PNGs. The GLB, observatory, Rift, spatial, gallery, Silver and Eclipse reference files matched 0.28.0 exactly.

The individual Silk command and full tour had identical velocity images. Four color pixels in the wide shot and 25 in the detail shot differed by at most two levels per channel. Between the initial and final 0.29.0 full tours one channel changed by one level in one pixel of Silver's satin comparison. Each tour passed its restore checks. Both 540-frame movies decoded with 48 kHz stereo audio. All six report views passed at 1440 × 900 and 390 × 844. Physical input, sustained pacing, other GPUs, distribution signing, notarization and Steam integration remain open.

## Shared buffers for streamed meshes

- [x] Trace the 185 median velocity draws in Eclipse to independently uploaded moving clusters.
- [x] Batch variable-sized mesh pages across scene passes and preserve each page's motion history.
- [x] Compare image, coverage, eviction, submission and frame timing results against individual meshes.
- [x] Expose live comparisons in Meridian and verify the updated demo package.

### Eclipse submission measurements

The [mesh streamer](lib/mesh_pages.w) previously needed a scene node for every resident cluster. In 0.30.0 the Orrery uses one node and 11,595,816 bytes of GPU storage for up to 383 pages. Reserving a block as large as the aligned root for every slot would take 49,292,100 bytes. The [allocator](lib/cluster_storage.w) keeps one root block and separate free lists for groups of similarly sized pages. The mesh directory, CPU tracking arrays and driver allocations are extra.

The [Tungsten selector](lib/cluster_selection.w) stores the projected error queue and active cut in typed arrays. Two exploratory runs before and after this change on the same shared multi-draw path measured median mesh update times of 1.22 and 0.26 ms respectively. Each run had only eight uploads in the 96 measured frames. A cold start or a teleport is a different workload.

The [release benchmark](tests/eclipse_bench.w) uses the new selector in all three modes. Independent creates individual meshes and nodes. Shared binds the pool once and issues separate index draws. Multi submits all surviving ranges together. All three use direct velocity replay. Run in the bit directory with the GPU otherwise idle.

```sh
./compile --release -o build/eclipse_bench tests/eclipse_bench.w
for run in 1 2 3; do build/eclipse_bench --pages; done
```

Apple M3 Max, macOS, offscreen OpenGL at 1920 × 1080. Each trial repeats the same camera move in forward and reverse **mode order**. Scene measures the elapsed time inside the sun, mirror and primary view submissions combined. Motion measures CPU submission of the velocity pass. Fenced includes waiting for that pass to finish. These are medians over 64 samples. The final two columns use 96 separate frames per mode without added pass fences or image reads. The offscreen frame ends with a GPU wait. All times are milliseconds.

| Trial | Mode | Scene calls | Scene | Motion calls | Motion | Fenced | Frame p50 | Frame p95 |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | Independent | 399 | 5.314 | 185 | 0.727 | 1.894 | 20.70 | 40.17 |
| 1 | Shared | 399 | 1.256 | 185 | 0.273 | 1.168 | 13.86 | 30.75 |
| 1 | Multi | 26 | 1.206 | 5 | 0.268 | 1.133 | 12.61 | 29.61 |
| 2 | Independent | 399 | 5.687 | 185 | 0.738 | 1.889 | 22.14 | 41.15 |
| 2 | Shared | 399 | 1.079 | 185 | 0.254 | 1.077 | 13.30 | 28.48 |
| 2 | Multi | 26 | 1.349 | 5 | 0.281 | 1.242 | 12.70 | 29.64 |
| 3 | Independent | 399 | 5.802 | 185 | 0.760 | 1.970 | 19.70 | 44.63 |
| 3 | Shared | 399 | 1.220 | 185 | 0.273 | 1.150 | 13.65 | 31.80 |
| 3 | Multi | 26 | 1.103 | 5 | 0.260 | 1.139 | 14.06 | 34.70 |

Median frame time across trials fell 39% from independent meshes to multi-draw. Most of the improvement came from sharing buffers and state. Multi-draw reduced the number of API calls in every trial. It lost to separate shared-buffer draws on p95 in two trials. The slowest multi-draw frames took 48.90, 45.77 and 37.59 ms with zero uploads. Page upload work alone cannot explain those spikes. Additional runs on other hardware and live presentation tests are needed.

The camera, mirror and sun triangle counts, coverage and selected page counts matched across the six 96-frame blocks of each trial. All eight RGB readbacks matched at corresponding jitter positions. The [cluster regression test](tests/clusters.w) also compared 22 frames across camera cuts, rotation, scale, translation, replacement, history reset and diagnostic color changes. The [selector and storage spec](spec/cluster_spec.w) passed on the compiler, interpreter and Ruby implementation. BoxTextured and WaterBottle GLBs cooked and rendered in the mesh preview. WaterBottle matched its older TMG and all three preview images byte for byte.

In a separate four-second flight the packaged player used background reads with a preloaded initial view. The 120-frame Eclipse path measured 14.30 ms median and 32.76 ms p95. It spent 38 frames above 16.67 ms, uploaded 40 pages and had 21 frames with work pending. The asynchronous Orrery path measured 11.82 ms median and 36.39 ms p95. It spent 29 frames above 16.67 ms, uploaded 24 pages and had 12 frames with work pending. These fly through different views. The comparison above holds the camera path fixed and uses synchronous reads.

### 0.30.0 package verification

The [Clusters kit](README.md#assemble-the-clusters-demo) passed archive integrity and SHA-256 checks. Both extracted apps passed ad hoc signature verification and matched the tested app bundles. The eight launchers passed executable and shell checks. The corrected F9 panel uses separate columns for each pass. Four controls images changed in the last build. The other 93 images and the GLB stayed byte-identical.

Meridian generated 97 PNGs and the GLB with 912,156 placed triangles. The ten checked images from 0.29.0 matched byte for byte, including the detailed mesh, page colors, object velocity and Eclipse. The packaged Tidelight run with Festival and the glTF inspector matched the standalone run across 32 PNGs and two WAVs. The Festival test covered preview, placement, undo, playtest and material lifetime. The 30-second Orrery and 18-second Edits recordings passed decoding and stereo checks. The six offline views passed at 1440 × 900 and 390 × 844.

The macOS package script now derives both version fields from Bitfile. The final 0.30.0 bundles have build number 30.0. Executable bytes before the signing data, frameworks and resources matched the tested builds. Meridian exported the matching GLB from the final ZIP, and Tidelight rendered the matching Festival frame with an empty player profile.

This build targets local testing on Apple silicon with macOS 27. It has no distribution signature, notarization or Steam integration. Physical controls, other drivers, sustained frame pacing and hardware requirements remain unverified.

## Frame pacing and reconstruction

- [x] Profile submission, GPU completion and frame outliers on the same flight and editor path.
- [x] Reduce scene shading cost while keeping display detail, stable camera motion and accurate picking.
- [x] Compare quality against a full-resolution reference, including disocclusion and moving transparency.
- [x] Check the new controls in rendered panels, saved graphics preferences and both packaged apps.
- [x] Compare the Mac window limiter against an absolute deadline at native resolution and in Auto.
- [x] Package a local demo with repeatable camera moves, two comparison scenes, raw timings and a zoomable offline report.

### Measurements for 0.31.0

The [release profiler](tests/pacing.w) times the render thread, submission wall time and the final OpenGL wait separately. The offscreen run drains the GPU after each frame. It includes scheduling and driver delays. Its pass breakdown uses extra fences in separate warm-up frames. For the initial 80-frame Eclipse trace the longest frame took 58.99 ms. Submission consumed 9.01 ms and completion took 49.98 ms. The thread used 8.14 ms of CPU time across both. GPU timestamps were unavailable on the test Mac.

On one Apple M3 Max, three paired trials measured 160 moving frames per fixed scale per scene. The table gives the median of each column. Each 600-frame comparison ran a longer path twice per setting, in native, Auto, Auto, native order. Both paths spent 372 of the 600 Auto frames at the 67% floor. Temporal AA was active throughout.

| Scene | Frames per setting | Scale | Median ms | p95 ms | Over 16.67 ms |
| --- | ---: | --- | ---: | ---: | ---: |
| Eclipse 1920 × 1080 | 160 | 100% | 22.64 | 41.72 | 97 |
| Eclipse | 160 | 75% | 17.58 | 38.54 | 85 |
| Eclipse | 160 | 67% | 18.78 | 39.54 | 87 |
| Night Market 1440 × 900 | 160 | 100% | 20.75 | 47.49 | 116 |
| Night Market | 160 | 75% | 20.31 | 44.47 | 106 |
| Night Market | 160 | 67% | 16.87 | 44.01 | 87 |
| Eclipse | 600 | 100% | 19.18 | 43.19 | 351 |
| Eclipse | 600 | Auto | 15.56 | 38.65 | 286 |
| Night Market | 600 | 100% | 22.24 | 46.67 | 441 |
| Night Market | 600 | Auto | 20.51 | 45.85 | 393 |

Results varied. On the first Eclipse trial 67% missed the budget 69 times and native missed 54. The slowest Auto frame in Night Market took 86.16 ms, including 84.40 ms in submission and 10.78 ms on the CPU. The worst native frame took 67.38 ms. A smaller scene alone cannot deliver consistent 60 Hz here. Scaling stays opt-in.

The [image test](tests/upscale.w) compares two paths per scene, 16 frames and 14 adjacent changes against 25-sample references. At 67% the temporal resolve reduced Eclipse RGB RMSE from 8.11 to 7.47 and change RMSE from 10.89 to 9.41. Native temporal AA scored 5.23 and 6.65. In Night Market the corresponding errors fell from 5.95 and 8.15 to 5.49 and 7.13. Native scored 3.72 and 4.83. Both paths also passed at odd display dimensions.

### Mac window timing

The 60 Hz window test uses the same two 300-frame paths per mode with a buffer swap, input polling and pacing. It allows driver overlap and has no per-frame completion fence. The initial raylib cap yielded 18.08 ms and 18.12 ms median intervals in Eclipse and Night Market. Replacing the relative wait with a [deadline](native/device.c) and shorter sleeps brought the mean to 16.67 ms. On an initial three-step wait, 20 of the 600 Auto intervals in Night Market exceeded 18.5 ms and resolution dropped. The final bounded half-interval sleeps reduced this on the repeat run.

| Hidden Mac window | Mode | Median ms | p95 ms | Worst ms | Over 18.5 ms / 600 |
| --- | --- | ---: | ---: | ---: | ---: |
| Eclipse | 100% | 16.46 | 17.89 | 25.02 | 3 |
| Eclipse | Auto | 16.55 | 17.90 | 20.08 | 3 |
| Night Market | 100% | 16.65 | 17.23 | 19.07 | 1 |
| Night Market | Auto | 16.65 | 17.19 | 18.32 | 0 |

Both Auto trials stayed at 100% for all 600 frames. The deadline reduced median and p95 intervals on these paths. The slowest frames still exceeded the old cap’s worst intervals. The initial cap ran Eclipse first and the final trial ran Night Market first. The times describe intervals between frames in a hidden window. Visible presentation, physical input latency and other hardware remain untested.

### 0.31.0 package verification

The GPU tests tracked motion in output pixels through five fixed scales and automatic changes. The editor retained 25 selections at nine scale changes and restored its raster after exporting a full-size photo. The extracted game matched standalone frames and audio. Ten native Meridian PNGs and the exported GLB matched 0.30.0 byte for byte. After the pacing change all 101 Meridian images, the GLB, the game captures and both movies matched the first 0.31.0 build exactly. The offline report passed view selection, zoom and table checks at 1440, 390 and 320 pixels wide. The [Scale kit](demo/SCALE.txt) contains both locally signed apps, 18-second Scale and Edits clips, Festival, the GLB, reference views and test output.

## Moving indirect light

- [x] Profile camera moves across the lighting grid on Glass Strait.
- [x] Retain overlapping voxel surfaces and reuse first-hit paths without reading GPU data back.
- [x] Compare axis moves, diagonal moves, edits, teleports and changes of lighting settings to full rebuilds.
- [x] Measure release performance and update the game, demo and verification record.

### Lighting measurements for 0.32.0

A [Glass Strait stress run](tests/scroll_bench.w) moved across a four-tile grid boundary every frame at 1440 × 900 with warmed terrain. The original 0.31.0 capture submitted 1,934,104 triangles and 386 calls on a representative crossing. In the initial release run the short-ray full update took 40.87 ms median, including the final offscreen wait. Separate synchronization put the surface capture at 30.44 ms and ray tracing at 2.14 ms. The first sliding implementation shifted the raster viewport. The resulting interpolation differences changed 24 diffuse texels and 221 normal or height texels on the first move. The final implementation keeps world cells in fixed physical positions and captures with the same world projection for each page. This makes a rebuild more expensive when the window straddles page boundaries. The table compares policies with the **same** new layout.

Three release trials on one Apple M3 Max each used 64 measured frames per mode, interleaving the policies in forward and reverse order. The table gives the median of each column across trials. CPU time covers the render thread. Wall time includes the final GPU wait. Terrain loading, gameplay, audio and window presentation are excluded. Counts are from the same westbound move in each trial.

| Capture policy | Triangles | Draws | Short median / p95 ms | Short CPU ms | Skylight median / p95 ms | Skylight CPU ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Full window | 2,571,806 | 484 | 46.06 / 77.30 | 13.62 | 50.04 / 85.99 | 15.19 |
| Cull cells in each slice | 501,108 | 417 | 39.36 / 73.96 | 13.59 | 40.73 / 68.00 | 13.80 |
| Recapture entering strips | 112,916 | 122 | 23.32 / 56.21 | 8.78 | 26.85 / 50.56 | 9.01 |
| Also rebase cached rays | 112,916 | 122 | 22.65 / 53.50 | 8.36 | 25.22 / 55.91 | 8.93 |

An axis move retains 184,320 of 221,184 voxels. The renderer traces 190,080 of 884,736 paths for short rays or 531,648 of 1,769,472 paths with skylight. Sky uses two bounces and twice as many directions. Reusing paths improved the median in both modes. With skylight, retracing all rays after a strip update had a lower p95. Set `field.scroll_paths = false` to test that tradeoff. Neither median reaches the 16.67 ms budget in this stress run.

### Crossing verification

The [GPU fixture](tests/scroll.w) compares complete half-float surface atlases, RG32F ray records and camera PNGs with full captures. Axis moves, diagonal moves, teleports, ring seam edits, disabled lighting, a change of ray count, overlapping invalidation, skipped windows and negative coordinates passed. Twelve clean frames of the [interactive tour](game/crossing.w) matched across the repeated camera moves. The window and path projection specs passed compiled, interpreted and on Ruby. Glass Strait passed 376 projected orders, save and restore, the 30-day route, replay, editor navigation and playtest.

The packaged Tidelight game matched standalone captures. Compared with 0.31.0, four of the 33 game images changed on Glass Strait. Long voyage, sound layer, strait editor and strait changed 982, 15,652, 15,736 and 6,446 pixels respectively. The largest image RGB RMSE was 0.0923 on an 8-bit scale, with a peak channel difference of 30. One of 101 Meridian images, silver-floor, differed by one channel step at one pixel. The GLB, Scale and Edits movies matched 0.31.0 exactly. The [Crossing kit](demo/CROSSING.txt) adds a third movie, live tour, measurements and eight offline views. The report passed all view, zoom and table checks at 1440, 390 and 320 pixels wide.

## Streaming in the level editor

- [x] Measure camera jumps, detail builds and panning on Glass Strait in a release build.
- [x] Address the largest measured stalls and expose the work in the editor.
- [x] Verify cold and repeat visits, edits and undo, with image and residency checks.
- [x] Re-run the release profile and check the packaged game.

### Terrain measurements for 0.33.0

The [editor profile](tests/jumps_bench.w) runs 12 jumps between four locations on Glass Strait, two 72-frame pans and a 24-frame hold. Eight overview frames precede the 408 measured frames. Each jump gets 20 frames without forced loading. An Apple M3 Max rendered the editor at 1440 × 900 offscreen in release mode with the default lighting, the interface and a GPU wait at the end of each draw. The benchmark excludes sound, physical input, display pacing and image capture.

The original executable was built before the changes. The second executable runs both new policies. Trial order was original, cold, stored in the first round, stored, original, cold in the second and cold, stored, original in the third. Each column gives the middle of three runs. Wall measures the whole frame, CPU measures active render-thread time, and detail measures the terrain update including driver calls. All times are in milliseconds.

| Policy | Built | Reused | Detail p95 | Wall p50 / p95 | CPU p50 / p95 | Frames over 16.67 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.32.0 | 367 | 0 | 15.68 | 27.24 / 59.43 | 11.86 / 27.06 | 314 |
| New generators, storage off | 367 | 0 | 3.47 | 24.49 / 53.64 | 10.80 / 20.04 | 290 |
| New generators, 32 MiB reserve | 86 | 281 | 2.31 | 23.69 / 51.13 | 9.81 / 19.39 | 283 |

The original and storage-off runs matched in all 408 frames on voxel counts, builds, active and queued chunks and active triangles. The default reserve peaked at 19,253,592 bytes of inactive vertex attributes. Active mesh data, overview meshes, metadata and driver allocations are separate. During the eight repeated jumps the reserve supplied all 188 requests. Detail p95 on those visits fell from 15.68 to 0.08 ms. The first frame of a jump still cost a median 44.47 ms with storage. Even on the stationary hold, median wall time ranged from 8.90 to 26.42 ms across the nine trials. These runs do not establish a minimum hardware specification.

The [mesh fixture](tests/growth.w) timed sets of 128 shapes on the render thread, excluding uploads. In one release comparison the medians fell from 8.92 to 1.29 ms for spruce, 5.75 to 1.28 for meadow, 5.66 to 0.51 for crag, 3.23 to 0.43 for bank, 0.33 to 0.17 for taper and 0.82 to 0.12 for block. All 13,519,872 bytes of recorded positions, normals and RGB values matched. Both records had SHA-256 `2b5a0cd5aec4541128b55f66c202417eaae01331d9f12a52606a00d6888c95cc`.

### Landfall verification

The [flight](tests/landfall.w) follows two identical laps with an empty overview at each start. On the first return to the western beacon, two chunks were built immediately and 46 were pending. The first complete frame was 24. The second lap restored 48 slots on the first return frame with no builds. During the following 89 frames the camera requested another four stored chunks and one fresh build. The two arrivals differ at 18,611 pixels, and both later pairs matched byte for byte. The [editor check](tests/residency.w) compared an independent editor with storage off and forced lighting rebuilds. Color, all surface atlas planes and every first-hit ray matched after jumps, an offscreen edit affecting three chunks, undo, pressure at 1 MiB and disabling the reserve.

Stream, chunk and plan view specs passed compiled, interpreted and on Ruby. The 128 × 128 chart matched full detail with 38 and 95 active chunks out of 256. Twelve edits matched full mesh rebuilds. The 30-day voyage, 376 projected orders, replay, crew, Crossing and the interactive editing tour passed. All 33 packaged Tidelight images and both audio recordings matched standalone output and 0.32.0. Of 101 Meridian images, only silver-floor differed from 0.32.0, at one pixel where red changed from 40 to 41. The GLB, Scale and Edits movies matched exactly.

The [Mac kit](demo/LANDFALL.txt) includes the new 540-frame movie with a stereo score, live flight and eight offline views. All views, zoom and the timings table passed checks at 1440, 390 and 320 pixels wide. The ZIP passed extraction, signature, contents and checksum checks. The local Apple Silicon apps still require independent hardware and release testing.

## Indirect light on camera cuts

- [x] Separate surface capture, tracing and transport on rapid camera jumps and return trips.
- [x] Reduce the cost of the limiting pass and integrate it with streamed geometry.
- [x] Compare all cached surfaces, paths and rendered frames with a forced rebuild.
- [x] Verify the editor, game, demo and packaged build and record release timings.

### Return visits in 0.34.0

The [lighting history](lib/volume_history.w) stores three inactive regions in addition to the active grid. A camera cut can swap in the earlier physical ring and first-hit paths. Changes to terrain detail since the capture require local repairs only where the geometry still differs. The solver always refreshes the radiance, including the current sky, sun and light sources. Active and inactive rings never share writable attachments.

The [release profile](tools/landfall-profile) ran on an Apple M3 Max at 1440 × 900, offscreen, using OpenGL. Times include the editor UI and GPU completion. Physical input, sound and presentation pacing are excluded. Each column is the middle result of three trials. The run order rotated so each editor policy started a round. Timing varied considerably between sessions, including on the stationary hold. Compare the policies measured together below.

| Reserves | Repeat arrival p50 / p95 (ms) | Repeat arrival CPU p50 (ms) | Full route p50 / p95 (ms) | Pan p95 (ms) | Frames over 16.67 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Neither | 25.56 / 35.12 | 19.97 | 9.42 / 19.31 | 16.32 | 26 |
| Terrain | 23.82 / 33.80 | 18.75 | 9.10 / 16.56 | 14.78 | 20 |
| Terrain and lighting | 9.49 / 13.35 | 8.17 | 9.00 / 15.51 | 15.61 | 17 |

The [editor route](tests/jumps_bench.w) includes 408 frames. Repeat arrival uses only the first frame of each of the eight return visits. With both reserves those frames refreshed zero voxels, and all 24 measured returns took less than 16.67 ms. Terrain work matched the terrain-only policy across every frame. The four first visits still ranged from 21.14 to 40.11 ms across the three trials. Panning p95 was 0.83 ms higher with both reserves. The workload still exceeds a 60 fps budget on individual frames.

The [cut profile](tests/cuts_bench.w) settles terrain at four positions before switching islands every frame. The [reader](tools/cut-profile.rb) checks triangle counts, the queue, trace count and restoration state. The wall and CPU columns use 80 frames per trial. The last three columns are medians of 12 additional samples per trial with separate GPU waits. Those waits include submission and synchronization. Grid includes the swap or surface capture. Day uses 32 directions and one bounce. Sky uses 64 directions and two bounces.

| Mode | Lighting reserve | Wall p50 / p95 (ms) | Thread p50 (ms) | Grid (ms) | Rays (ms) | Transport (ms) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Day | Off | 22.48 / 26.00 | 17.12 | 17.91 | 0.88 | 0.89 |
| Day | On | 9.22 / 11.91 | 8.22 | 0.63 | <0.01 | 0.85 |
| Sky | Off | 24.10 / 27.44 | 18.22 | 18.44 | 1.29 | 1.34 |
| Sky | On | 9.78 / 11.28 | 8.77 | 0.63 | <0.01 | 1.29 |

Three extra slots cost up to 35.44 MiB of surface colors and ray hits with short rays, or 55.69 MiB with long rays, plus depth buffers, metadata and driver overhead. Previously allocated targets can remain resident until reused, resized or released. Use `field.reserve_regions(0)` to release inactive storage. Terrain has its own 32 MiB limit.

### Lighting cache verification

The [GPU comparison](tests/cuts.w) checks all three surface planes, every ray, and rendered PNGs against an independent scene with forced rebuilds. It covers a four-island cycle, a change in sunlight and bounce count, switching ray count, a subsequent scroll, a return during loading, single-slot eviction and release. The return during loading refreshed 101,376 of 221,184 cells and 1,170,619 of 1,769,472 rays. The [editor test](tests/residency.w) also matched after an offscreen edit and undo. History, moving grid and terrain stream specs passed on compiled Tungsten, interpreted Tungsten and Ruby.

Landfall now shows the number of new rays on the first frame of each shot. The first westward return traced 884,736 rays. The second restored all 48 requested terrain chunks and traced zero rays. Both later pairs matched exactly. The scrolling, Crossing, patch, editor lighting, 128-square streaming, 30-day voyage, replay and tour tests passed. The packaged game matched its standalone reference. All 33 game images, two audio recordings, 101 Meridian images, the GLB and the Edits and Scale movies matched 0.33.0.

The [Landfall kit](demo/LANDFALL.txt) includes both ad hoc signed Apple Silicon apps for macOS 27, a live tour, three 18-second movies, an offline comparison and the full samples. The eight views, magnification and five tables passed at 1440, 390 and 320 pixels wide. Extraction, signature, file comparisons, launcher syntax and SHA-256 verification passed. Distribution signing, independent hardware coverage, live frame pacing and Steam release checks remain open.

## First visits and lighting capture

- [x] Measure visibility, bindings and draw submission on a first visit.
- [x] Optimize the limiting work on unvisited terrain and overlapping grid moves.
- [x] Compare surfaces, ray paths and pixels in the game, editor and demo.
- [x] Repeat the release profiles and verify the updated Mac build.

### Grouped surface drawing in 0.35.0

An early profile spent 6–11 ms submitting terrain ranges on a cut. [Lighting capture](lib/irradiance.w) now queues the views of each strip and [draws each mesh](native/surface_draw.h) across all applicable heights before changing materials. The renderer clears partial regions once, keeps both projection directions in order and preserves the original draw order at each pixel. The maximum extra scratch space is 384 views (58.5 KiB on this host) per active scene. Allocation failure falls back to the original traversal. Set `field.grouped = false` to compare it. There are no extra terrain buffers.

The [release comparisons](tools/landfall-profile) used one Apple M3 Max with offscreen OpenGL at 1440 × 900. Numbers are the middle of three trial results per column. Wall time includes the editor, submission and GPU completion, excluding sound and display pacing. Host load varied considerably even during stationary frames. Compare the modes within this run.

Four cuts with terrain loaded and the lighting reserve disabled needed **380 material setups instead of 2,525**. Draw and triangle counts matched. Each row uses 80 frames per trial plus 12 extra samples with separate GPU waits for the grid timing. Day uses 32 rays and one bounce. Sky uses 64 rays and two bounces.

| Light | Capture | Wall p50 / p95 (ms) | Thread p50 (ms) | Grid p50 (ms) |
| --- | --- | ---: | ---: | ---: |
| Day | Per layer | 36.73 / 55.81 | 23.49 | 26.19 |
| Day | Grouped | 32.13 / 46.15 | 18.13 | 20.04 |
| Sky | Per layer | 42.44 / 73.33 | 23.51 | 24.96 |
| Sky | Grouped | 36.07 / 56.03 | 18.29 | 23.05 |

On the [408-frame route](tests/jumps_bench.w) with both reserves active, median / p95 frame time changed from 24.00 / 45.49 ms to 22.56 / 42.12 ms. Both modes built 86 chunks and restored 281. The grouped path still exceeded 16.67 ms on 301 frames in the middle trial by count. The first two stops were slower. The four first-visit medians in route order went from 36.79, 51.36, 46.82 and 43.14 ms to 68.52, 62.40, 43.81 and 35.11 ms. These include loading detail. The slowest grouped first visit took 75.37 ms.

The [surface checks](tests/surface_draw.w) compare complete surface planes, paths and pixels for equal-depth draws in both orders, mixed models, a diagonal scroll and fractional pitch. The moving grid, region history, irradiance and terrain reserve specs passed on all three language implementations. The editor checks covered local changes, undo, offscreen replacement, terrain pressure and a 30-day voyage with save and replay. The extracted builds reproduced all 33 game images, two audio files, 101 Meridian images, GLB and the Scale and Edits movies from 0.34.0.

### Paired first visits

The [follow-up experiment](tools/arrival-profile) repeated just the first four stops, starting a fresh process on each side and alternating which went first. The [reader](tools/arrival-profile.rb) requires matching voxel, draw, triangle, ray and active terrain counts. Each pair uses the same two-chunk upload limit and 20 frames per stop. Across 32 first visits per mode, median wall time fell from **37.78 to 31.00 ms** and median thread time fell from 27.82 to 24.45 ms. Grouping won 23 of 32 comparisons. The p95 rose slightly from **55.44 to 56.17 ms**. The first two slowdowns in the three-trial route were inconsistent across runs.

| Stop | Per layer (ms) | Grouped (ms) | Median paired difference (ms) | Faster with grouping |
| --- | ---: | ---: | ---: | ---: |
| 1 | 39.43 | 31.12 | −8.90 | 7 of 8 |
| 2 | 35.36 | 32.03 | −0.27 | 4 of 8 |
| 3 | 37.57 | 30.80 | −6.01 | 7 of 8 |
| 4 | 38.36 | 30.34 | −7.87 | 5 of 8 |

Four more pairs included GPU synchronization between passes. The largest interval was still the surface grid, with median wall time of 24.58 ms per layer traversal and 19.43 ms grouped. In the grouped runs the time up to lighting, including terrain and shadows, was 7.19 ms. The ray update took 4.29 ms. These medians come from 16 additional samples per mode and include queue waits. The editor preset disables temporal AA.

The [Landfall kit](demo/LANDFALL.txt) adds live material counters, all timing samples and a report with ten views and nine tables. Report navigation and magnification passed at 1440, 390 and 320 pixels wide. The archive passed extraction, content comparisons, ad hoc signature verification, launcher checks and SHA-256 verification. It targets Apple Silicon and macOS 27. Distribution signing and Steam testing remain open.

## Triangle selection for indirect lighting

- [x] Check the first-visit profile and range submission path.
- [x] Measure a reusable height index against grouped capture with the same lighting settings.
- [x] Replace the slower index experiment with static geometry shader variants. Keep textured shading identical.
- [x] Verify surfaces, ray hits, render order, mesh edits and memory limits.
- [x] Expose the surface grid and transported light in the editor and a recorded flight.
- [x] Update the demo and repeat the paired first-visit test.

### Strata · 0.36.0

The surface grid was the largest synchronized interval on arrival. A height index cut the first island's submitted triangle count from 884,594 to 442,373, but daylight cuts slowed from 27.16 to 31.03 ms in the trial. A separate fragment simplification changed three values in the half-float surface data by one step. Both experiments were discarded.

The [stock vertex shader](assets/shaders/world.vs) now omits skinning, instance transforms and tangents when capturing eligible segmented terrain. Meshes with vertex colors alone also skip material texture reads. The [renderer](native/device.c) preserves the general material path for imported models, instances and custom shaders. Replacing the stock shader releases both variants. Of 2,525 draws across four populated grids, 2,405 used a variant. Shader selection preserved draw counts, material setups, triangle counts, cell coverage and ray counts.

The [paired test](tools/strata-profile) uses the same release executable in both modes. These measurements come from the offscreen 1440 × 900 OpenGL editor on an Apple M3 Max. They include the interface and GPU completion and exclude display pacing, audio, physical input and the optional inspector. Both modes group layer draws. The earlier Landfall trials used a different build and run.

| First visits | Median frame | p95 frame | Median thread CPU | Median terrain | Median indirect pass |
| --- | ---: | ---: | ---: | ---: | ---: |
| General | 25.41 ms | 35.72 ms | 20.12 ms | 3.02 ms | 10.37 ms |
| Static variants | 20.65 ms | 23.51 ms | 17.19 ms | 2.88 ms | 7.31 ms |

Each side of eight pairs opened a new editor, then made four stops. The order alternated. Static variants were faster on 29 of 32 visits. On the second island they won seven pairs with a median paired reduction of 3.47 ms. The overall median fell 18.7%. A previous run before the sampler fix measured a 19.2% median improvement but a smaller p95 change, from 35.18 to 33.66 ms. The upper tail varies between runs.

Four extra pairs measured each stage with a GPU wait. Median time for grid capture fell from 16.40 to 11.01 ms. Active CPU time on the render thread before the wait fell from 8.25 to 5.89 ms. Synchronized ray updates took 2.51 and 2.47 ms respectively. These intervals include driver and queue waits and are measured separately from the frame percentiles.

The [second experiment](tests/cuts_bench.w) loaded the terrain first, disabled the region cache and changed islands every frame. Each table entry is the middle of three trial results. Each trial includes 80 frame samples per preset plus 12 separate cuts with waits to time the stages. Day uses 32 rays and one bounce. Sky uses 64 rays and two bounces.

| Loaded terrain | Shader | Median / p95 frame (ms) | Median thread CPU (ms) | Synchronized grid (ms) |
| --- | --- | ---: | ---: | ---: |
| Day | General | 24.57 / 33.91 | 17.42 | 16.07 |
| Day | Static variants | 22.27 / 32.93 | 15.09 | 12.05 |
| Sky | General | 28.78 / 40.19 | 17.45 | 17.89 |
| Sky | Static variants | 24.68 / 38.49 | 15.33 | 11.86 |

The grid still dominates the synchronized breakdown and median frame time on this route exceeds the 16.67 ms budget for 60 fps.

The [grid inspector](assets/shaders/grid.fs) walks the renderer's surface data directly on the GPU. Press **F2** in the editor to inspect surface color, normals, outgoing light and incoming indirect light. The [Strata flight](demo/STRATA.txt) shows a cut through the western beacon, then follows the light through sunset. **Tab** rebuilds the grid with the other shader path.

The [mixed-material test](tests/surface_draw.w) checks raw surface planes, ray records and rendered pixels, including depth ties, diagonal strip updates, fractional pitch and shader replacement. The test also exposed an inactive sampler left pointing at the previous batch's texture after a scroll. The tracer and gather pass now use a valid source binding when their cached inputs are disabled. The [editor test](tests/grid_view.w) checks grid inspection, a chart edit, undo and disabled lighting. The [flight test](tests/strata.w) covers all 540 frames and verifies layer limits, rotation, shader switching and identical paused captures.

Ten GPU checks passed. The irradiance, scrolling, region history and streaming specs passed on all three language implementations. The extracted apps reproduced 33 game images, two audio files, 101 Meridian images, the exported GLB and the Scale and Edits movies from 0.35.0 byte for byte. The [offline report](tools/strata-report.rb) passed navigation, magnification and timing table checks at widths of 1440, 390 and 320 pixels. The Apple Silicon kit passed archive, signature, launcher, file comparison and SHA-256 checks. It requires macOS 27 and uses ad hoc signatures for local testing. Distribution signing and Steam testing remain open.

## Preparing a camera cut

- [x] Trace the terrain admission order, camera focus, region history and active GPU targets.
- [x] Predict the destination detail set and prepare meshes within the inactive byte limit.
- [x] Capture the predicted grid in stages and trace its rays without changing the active view.
- [x] Use the chart hover in play and the editor. Keep unannounced jumps immediate.
- [x] Compare captures, raw lighting and admission order against cold visits, including interruptions and edits.
- [x] Measure the whole hover and cut, update the interactive demo and verify the packaged build.

### Wayfinder · 0.37.0

The [chart](game/navigator.w) waits for a tenth of a second on the same cell before requesting a distant view. It uses the same camera focus and zoom as the actual click. Work runs only after the visible terrain queue has drained, with cached indirect light active. A click moves the camera immediately.

The [demand planner](lib/stream.w) predicts which chunks the next normal frame will admit. [Approach](game/approach.w) prepares one of those chunks at a time within the existing 32 MiB reserve. The prepared meshes remain invisible and count against the two-chunk admission limit on arrival. They are the first to be evicted. A full reserve leaves the corresponding sectors at overview detail for the grid preview. The renderer patches those cells if higher detail arrives.

An inactive [lighting slot](lib/volume_history.w) holds the new geometry. Each of eight steps captures three nonadjacent layers. The final step traces the rays and restores the active logical atlas. The renderer publishes a slot only after every layer and the trace succeed. A changed target or a geometry edit can discard the partial slot. The lighting solver still evaluates current lamps, sky, shadows and both diffuse bounces on the arrival frame.

### Paired chart clicks

The [release profile](tools/wayfinder-profile) opens a fresh Glass Strait editor for each side of six pairs per lighting mode. It alternates which side runs first. Each trip uses four chart clicks with 24 frames before each click and 23 afterwards. The [reader](tools/wayfinder-profile.rb) checks the live triangle counts, active chunks, pending queue, admission budget, storage and lighting work across all 4,608 frames. This route uses the chart's actual focus height and zoom. It differs from the earlier scripted camera resets.

| Mode | Arrival median / p95 (ms) | Median render thread CPU (ms) | Clicks over 33.33 ms |
| --- | ---: | ---: | ---: |
| Day on demand | 37.36 / 54.54 | 21.52 | 18 of 24 |
| Day with preview | 22.51 / 34.83 | 9.81 | 2 of 24 |
| Sky on demand | 36.05 / 60.38 | 20.92 | 15 of 24 |
| Sky with preview | 21.12 / 39.13 | 10.52 | 3 of 24 |

Preview won 21 of 24 comparisons in each preset. The median paired reduction was 14.97 ms for daylight and 13.70 ms for skylight. Work moved into the hover. Its median rose from 22.00 to 22.83 ms in daylight and from 21.48 to 23.55 ms with skylight. The mean across each complete route changed from 24.32 to 24.27 ms and from 24.36 to 24.84 ms respectively. Whole-route p95 was 41.89 and 42.11 ms with preview. A sustained 60 fps remains out of reach on these routes.

Measurements use an Apple M3 Max at 1440 × 900 in the offscreen OpenGL release renderer. They include UI and GPU completion. Input is scripted, audio is off and no display pacing is included. Two attempts to run the additional 60 Hz window trial failed because GLFW could not find a primary monitor. The [profile command](README.md#assemble-the-wayfinder-demo) supports repeating that trial separately.

The [cold comparison](tests/approach.w) checks pixels, all three half-float surface planes, ray records and resident meshes against a second editor. It covers a cut with overlap, changing lights, interrupted preparation, a height edit, a zero-byte terrain reserve and a change in ray count. The [chart check](tests/chart_hover.w) covers play, editing, dragging and cancellation. The [540-frame flight](tests/wayfinder.w) reproduced all sampled clean views across laps. Each of the three prepared arrivals reused two terrain chunks, 221,184 surface cells and 1,769,472 first intersections.

The streaming, region history, irradiance and scrolling specs passed on compiled, interpreted and Ruby Tungsten. The extracted 0.37.0 apps matched 0.36.0 across 134 reference images, two audio files, the GLB and the Edits and Scale films. The offline report passed at 1440, 390 and 320 pixels wide. The ad hoc Apple Silicon archive passed extraction, file checks, signature verification, launcher syntax and SHA-256 verification. The included Glass Strait launcher opens the 30-day expedition as a custom chart. Its first frame was checked from the extracted player. Steam integration, distribution signing and hardware testing remain open.

## Ordinary frame costs

### Headlands · 0.38.0

- [x] Measure the cost of sun shadows, reflections and the main camera on two charts in the release player.
- [x] Test finer visibility and submission costs in close views and overviews, including exact frame comparisons.
- [x] Repeat the release profiles and verify the playable demo.
- [x] Verify the extracted apps, reference media and offline kit.

Sampling the release player showed substantial work in the graphics driver submitting repeated draws. The close editor sent 686,805 triangles across three passes. The overview needed only 137,280 triangles but used 409 calls. The new renderer makes two changes.

- [x] Use the existing wind-expanded bounds to test each terrain cell against each view. Merge adjacent vertex ranges without changing their order and reuse the program, transform and unchanged samplers across compatible draws. The close editor submitted 484,663 triangles, including 75,682 in the camera and 74,076 in the mirror. Of 194 calls, 155 reused state.
- [x] Pack the longest uninterrupted run of distant sectors by material. Glass Strait uses 4,644,972 extra vertex bytes. The overview kept 137,280 triangles and dropped to 43 calls. Custom ground layers and close views use the original meshes. An edit invalidates both packed layers. The Apple driver warned about direct buffer copies, so assembly uses retained CPU arrays where available and mapped reads otherwise.

The [release profile](tests/views_bench.w) ran at 1440 × 900 on one Apple M3 Max with the offscreen OpenGL renderer. Each of three trials used independent players advancing at the same simulation tick. The renderer alternated order across six paired blocks of 18 frames per view, excluding two settling frames per block. Each result covers 288 frames including the interface and GPU completion. Audio, physical input and display pacing were off.

| View | Base p50 / p95, ms | Fine p50 / p95, ms | Active CPU p50, ms | Fine faster |
| --- | ---: | ---: | ---: | ---: |
| Glass Strait voyage | 18.05 / 34.54 | 17.12 / 32.35 | 7.19 → 6.77 | 139 / 288 |
| Glass Strait editor | 21.45 / 41.49 | 19.78 / 38.99 | 10.28 → 9.80 | 151 / 288 |
| Chart overview | 20.07 / 40.42 | 15.21 / 32.28 | 11.97 → 6.83 | 194 / 288 |
| Night Market editor | 14.54 / 27.24 | 13.06 / 26.01 | 6.22 → 5.92 | 164 / 288 |

The median paired change was −5.06 ms in the overview. Voyage was mixed at +0.92 ms despite a lower overall median. The close editor exceeded 33.33 ms in 38 frames versus 31 originally. Rebuilding the overview on an already loaded chart cost 14.52 ms p50 and 44.10 ms p95 for the complete first frame, compared with 23.57 and 35.83 ms for the original path. With only 18 first frames per path that p95 is the maximum. Consistent 60 fps remains open.

The [buffer checks](tests/views.w) compared the full sun map, HDR reflection and camera, motion vectors and final image across an orbit, terrain edits and chart changes. Replays start outside the detail retention band so they use identical terrain. The [flight](tests/headlands.w) compared all 270 paired draw and triangle counts. Two [lockstep players](tests/headlands_pixels.w) reproduced all 270 views byte for byte before controls and fade. The chart tracks submitted cells and cannot distinguish an occluded surface from a visible one.

The focused stream, chunk, detail and plan view specs passed on compiled, interpreted and Ruby Tungsten. Debug and release players passed the raw view checks. The extracted apps matched 0.37.0 across 134 reference images, two audio files, the GLB and the Edits and Scale films. Headlands recorded 540 frames and 18 seconds of stereo sound. The offline report passed at 1440, 390 and 320 pixels wide. Both ad hoc signatures, the ZIP checksum, launcher syntax and extracted files passed verification. The extracted player opened Glass Strait as a 30-day custom chart. The build remains local to Apple Silicon. Display pacing, additional hardware, distribution signing and Steam testing remain open.

## Directional shadow work

- [x] Measure the effect of sun shadows, reflections, indirect lighting and post processing on the loaded voyage.
- [x] Compare stationary and animated shadow work, including changes to the light, casters and chart.
- [x] Measure complete release frames, retain improvements backed by the results and expose them in the player.
- [x] Compress the shore neighborhood and test both sides of every five-cell configuration.
- [x] Add contact-hardening sunlight to the renderer, graphics settings, editor and a playable comparison with a visibility view.
- [x] Verify the final paired trials, offline report and extracted Sunlight kit.

On the loaded voyage at 1440 × 900, the first release sweep measured a median of 17.84 ms. Turning off shadows reduced it to 11.93 ms. Disabling the sea reflection instead gave 12.43 ms. These isolated changes guided the investigation. They are sensitive to driver scheduling and their effects do not add. A trial that kept a second 2048² map of stationary shadows avoided 91% of the overview shadow triangles but increased median frame time from 12.80 to 16.87 ms. The copy cost ruled it out.

The [index builder](native/sun_indices.h) redirects repeated positions within each cell. Wind tags stay distinct. [The original vertex program](assets/shaders/world.vs) runs unchanged, since simplifying its branches changed a moving sun map. Only surfaces guaranteed to pass the alpha test use the solid fragment variant. The two large overview layers keep the original draws. The [shader tests](tests/sun.w) cover wind, alpha masks, replacement shaders, edits, mixed albedo and two-sided geometry. Inactive mesh budgets now include the index bytes.

[Shore](game/shore.w) packs ten nearest-column choices in 30 bits. On Glass Strait the base level grows from 5,760 bytes to 25,536 bytes including the offshore apron, replacing up to 25 repeated texture fetches with one. The shader retains the same distance dot products. Replacing those with explicit multiply-adds changed a few half-float values. The [shore spec](spec/shore_spec.w) passed on all three Tungsten engines. [Views](tests/views.w) compared the sun texture, linear mirror and camera images, moving-object vectors and display output. [Headlands](tests/headlands_pixels.w) matched all 270 pairs of clean frames.

[Sunlight](demo/SUNLIGHT.txt) compares the fixed filter against [contact hardening](assets/shaders/sun.glsl). A center sample and 16 surrounding samples estimate the average distance to blockers. The receiver plane corrects the depth tests on slopes. Sixteen bilinearly filtered comparisons soften the edge, with the search and filter radius capped at 16 shadow texels. This can miss thin casters or underestimate wide shadows. The test with two boxes recorded 3,941 partially lit pixels at a height of 0.1 and 17,897 at 2.5. Each of the three midpoint wipes was checked against separate fixed and soft views. The game setting defaults to off.

### Sunlight release measurements

The [release benchmark](tests/views_bench.w) ran on an Apple M3 Max at 1440 × 900 offscreen, including gameplay, interface and GPU completion. Two players ran the same animation in alternating order. Every row compares 288 pairs of warm frames from three trials, excluding two settling frames per block. Both players used per-cell culling. Base used the original sun and water paths. The new path enabled shared sun vertices and packed shores. Both used fixed filtering. The [report generator](tools/sunlight-report.rb) checks frame order and matching triangle and draw counts.

| View | Base p50 / p95 ms | New p50 / p95 ms | Active CPU median ms | Median paired change ms | Shared corners |
| --- | ---: | ---: | ---: | ---: | ---: |
| Voyage | 7.54 / 19.96 | 7.49 / 20.21 | 6.41 → 6.26 | −0.20 | 513,275 |
| Editor | 11.41 / 22.27 | 11.14 / 24.62 | 9.67 → 9.43 | −0.48 | 665,662 |
| Overview | 7.42 / 14.96 | 8.25 / 17.54 | 6.08 → 6.34 | +0.95 | 0 |
| Market | 7.08 / 12.64 | 7.01 / 12.58 | 5.88 → 5.80 | 0.00 | 268,685 |

The close editor improved on 163 of 288 pairs. Its p95 increased in the final run despite an earlier improvement from 30.39 to 23.96 ms. A follow-up isolated the overview shoreline with 576 pairs and measured 8.08 / 17.00 ms for the scalar path and 7.96 / 14.91 ms for the lookup. With forced waits between stages, another 576 pairs measured 2.37 / 5.51 ms for the camera pass and 2.49 / 6.12 ms with packing. The overview result varies and the reduction in texture fetches does not establish a consistent timing gain. The steady trial excludes initial mesh indexing and rebuilding the shore field.

With both optimizations enabled, a separate 288-pair study per view compared fixed and soft sunlight. Voyage p50 / p95 rose from 7.50 / 18.36 to 11.10 / 33.47 ms and editor from 11.16 / 20.75 to 11.58 / 34.20 ms. The overview measured 7.88 / 19.41 and 7.51 / 15.62, the market 7.07 / 17.23 and 6.98 / 16.93. The largest slowdowns justify leaving the filter optional.

Version 0.39.0 passed the focused shore, chunk and settings specs in compiled, interpreted and Ruby Tungsten. The extracted Tidelight app matched the standalone player on 34 images and two WAV files. Meridian matched 101 images and the GLB from 0.38.0. The Edits and Scale films also matched. Sunlight decoded at 540 frames with 18 seconds of stereo audio. The offline viewer passed all eight tabs and zoom at 1440, 390 and 320 pixels wide. Both local signatures, ZIP checksum, launchers and extracted app contents passed verification. The extracted game loaded Glass Strait on day one. Live display pacing, additional hardware and Steam distribution remain unverified.

## Editing terrain in motion

- [x] Separate input, terrain, lighting, map, upload and frame costs on repeated strokes. Measure initial detail indexing.
- [x] Bound CPU mirrors for editable geometry and compare with synchronous vertex reads. Exercise trimming down to zero.
- [x] Repack only changed sections in the overview and verify the original layer order.
- [x] Keep changes local through the editor, chart and renderer, preserving undo, lighting and image correctness.
- [x] Add line, rectangle and ellipse tools with reversible previews, history and clipped terrain markers.
- [x] Build and record Chartwork with the packaged player.
- [x] Verify representative strokes, camera changes and the full reference path with paired release measurements.
- [x] Verify both extracted apps, the offline report, recordings, launcher scripts and a playable Glass Strait load.

The initial release profile on Glass Strait measured a 4.43 ms median close-up water edit. The navigation map alone took 1.26 ms, the chart scan 0.80 ms and shore packing and upload 0.57 ms. A separate six-cut check recreating 364,330 detail triangles measured 62.97 ms with sun indexing and 58.93 ms without it. Those are end-to-end settling times on three samples each. The index still costs time on first use.

Version 0.40.0 propagates the actual cells touched by a brush through chunk invalidation, the navigation map and the packed shoreline. A changed water sample needs just 100 bytes on this chart, down from 25,536. Lamps and the harbor invalidate lighting when added, removed, moved or raised. Chart replacement, undo, redo and tide changes still use full scans. Free, Line, Box and Oval share preview and painting rules. The [Chartwork tour](game/chartwork.w) builds a lighthouse island with five gestures, then undoes and restores the last edit. The two buoys and bell move to other moorings only in the private tour.

Three release runs on Apple M3 Max at 1440 × 900 used two players. Each painted 16 adjacent tiles in Glass Strait with grove, ocean and meadow brushes, alternating which player went first. Each view and path has 432 measured frames after discarding a warmup round per trial. Both use the same segmented mesh updates. Scan uses the original chart and marker sweeps, compact ground mirrors and a single packed range. Local adds sparse updates, clipped marker traversal, editable mesh copies and split overview ranges. These are comparisons within one build. Times in milliseconds use pooled nearest-rank percentiles. Frame time includes the edit, interface and offscreen GPU completion. It excludes pointer input, recovery writes on release and window presentation.

| View | Edit p50 / p95 | Frame p50 / p95 | Render thread p50 | Frames over 33.33 ms |
| --- | ---: | ---: | ---: | ---: |
| Close scan | 3.77 / 22.14 | 31.22 / 58.92 | 14.68 | 188 |
| Close local | 1.01 / 1.89 | 26.00 / 50.53 | 11.33 | 108 |
| Wide scan | 3.20 / 6.33 | 24.90 / 52.21 | 12.44 | 110 |
| Wide local | 0.56 / 0.97 | 20.94 / 43.46 | 9.34 | 71 |

Local won 278 close and 261 wide pairs. The median paired frame changes were −6.54 and −4.39 ms. The median mapped vertex range dropped from 1,249,560 bytes close and 2,264,760 wide to zero in both views. Mapped bytes describe requested ranges, not physical bus traffic. Peak retained CPU vertex copies reached 42.3 MiB of a 64 MiB budget. Separate temporary scratch storage and GPU buffers are outside that limit. Splitting the overview into up to eight ranges cut the median packed upload from 4,459,320 to 819,180 bytes and increased draws from 15 to 27. The first packing pass still constructs the entire view. The p95 frame times remain above 33.33 ms.

The [paired render test](tests/brush.w) compares full frame bytes including the interface, HDR buffers, scene counts and editor history through edge edits, seam crossings, light changes, undo, redo, camera changes, shaped strokes and reduction of the CPU budget to zero. [Chartwork](tests/chartwork.w) checks HDR, motion and resolved samples through both scan paths. The focused brush, sculpt, terrain, picking, chart and shoreline specs passed compiled, interpreted and Ruby Tungsten. [Reproduce the measurements](README.md#assemble-the-chartwork-demo).

The extracted 0.40.0 Tidelight player matched its standalone build on all 34 images and both WAV files. Against 0.39.0, six editor captures changed only in the brush controls and hint after fixing a fractional row index that had shifted markers. Meridian matched 100 of 101 prior images and the GLB. A single red value in one Silver pixel differed by one. Independent repeat captures of Silver matched exactly. The 540-frame Chartwork film decoded with 18 seconds of stereo audio. Edits and Scale matched their previous recordings. The offline page passed six tabs, zoom, timings and layout checks at widths of 1440, 390 and 320 pixels. The local kit passed ZIP integrity, SHA-256, both ad hoc signatures and syntax checks on 16 launchers. Its game loaded Glass Strait on day one. Hardware input, visible frame pacing, distribution signing, notarization and Steam release testing remain open.

## Voyage orders and route planning

- [x] Profile Glass Strait from departure through the last rescue and return. Separate simulation, terrain, interface and map costs.
- [x] Reduce redundant work on orders. Compare gameplay, replay, fog, tides, lighting and complete frames with the reference path.
- [x] Add multi-day route planning to the game and playtest mode. Respect chart knowledge, terrain, the storm deadline and tide changes.
- [x] Demonstrate planning and record paired release timings on the campaign route.
- [x] Check both packages, the offline study, the interactive tour and the three packaged movies.

An instrumented 0.40.0 player followed the full 122-order Glass Strait solution. The 87 non-rest orders that invalidated terrain had a median simulation time of 0.07 ms. Terrain took 4.00 ms, the interface 1.50 ms, the inset 1.40 ms and scenery 0.09 ms. The median total order took 7.12 ms. This single-player profile located work to remove. The paired tests below use two players and a separate reference path.

Version 0.41.0 carries the exact changed cells from each accepted command to the terrain, shoreline, landmarks and inset. Distant flooded flats can use separate 5 × 5 updates. The game now reserves the same bounded vertex copies as the editor. The interface limits bridge symbols to adjacent crossings. Movement dots keep their row order. Full scans still handle new charts, restored voyages and jumps in replay history.

[Passage](game/passage.w) follows five destination pins across Bell Shoal. A [time-dependent search](lib/grid.w) finds earliest arrivals on known terrain, including waits for the ebb. The [planner](game/course.w) recalculates after each order. The tour takes 19 confirmations to deliver the second light and the rescued sailor on the last day. Its voyage stays out of campaign history.

The nine campaign solutions passed under compiled Tungsten, the interpreter and Ruby. The graphics tests covered the new atlas entry, picking above the terrain, saving with an escort, resuming, replaying, playtesting and the map inset at 1024 × 680 and 1440 × 900. The [paired render check](tests/passage.w) matched scene and marker counts, render buffers and final RGBA bytes including the HUD for 122 orders on Glass Strait and 61 on Night Market.

Six release trials on an Apple M3 Max at 1440 × 900 used two independent players. Each player warmed up for six frames. The reference scanned all cells and rows and kept CPU mesh copies only for compact overview ground. The local path used order deltas and a 64 MiB pool. Players alternated first position on every order. Even trials reversed both player and camera order. Fixed stayed at the harbor. Travel moved to the party before each measurement and turned 90° every 21 orders.

Each row covers 732 first frames after a command, including the order itself, HUD and offscreen GPU completion. Times are pooled nearest-rank percentiles in milliseconds. The planner was closed. Motion between orders, audio, pointer input and window presentation are outside the measurement.

| View | Order p50 / p95 | Frame p50 / p95 | Render thread p50 | Frames over 33.33 ms |
| --- | ---: | ---: | ---: | ---: |
| Fixed scan | 7.96 / 73.35 | 23.34 / 108.25 | 15.70 | 295 |
| Fixed local | 2.66 / 22.26 | 17.19 / 62.51 | 11.25 | 211 |
| Travel scan | 8.05 / 74.49 | 26.93 / 111.43 | 17.41 | 296 |
| Travel local | 2.68 / 27.51 | 21.00 / 75.72 | 12.81 | 238 |

Local was faster in 617 fixed pairs and 592 traveling pairs. The median paired changes were −5.13 and −4.92 ms. Trials 4–6 slowed down for both players. The local travel median ranged from 13.48 to 43.42 ms across the six runs. The cause of the change is unresolved. The [report](tools/passage-report.rb) includes the individual results and retains all stalls.

Median map rows fell from 72 to 6 and median mapped vertex ranges fell from 1,070,280 bytes to zero. The largest tide upload fell from 25,536 to 700 bytes. Peak retained mesh copies grew from 2.04 MiB to 41.67 MiB fixed and 45.61 MiB traveling. These numbers exclude transient allocations and other scene memory.

The extracted Tidelight app matched the standalone player on all 37 PNGs and two WAV files. Meridian passed its 101-image suite and exported the GLB. Against 0.40.0 one channel of one pixel in `silver-dark.png` differed by one level. The isolated Silver captures matched exactly and the full sequence matched 0.39.0.

The native Passage tour ran all 1,200 frames, including the wide camera, pause and return. Its 40-second recording decoded with stereo 48 kHz audio. Edits and Scale matched their 0.40.0 movies byte for byte. The offline report passed all six view switches, zoom, layout and table checks at 320, 390 and 1440 pixels wide. The macOS kit passed archive, checksum, signature, content and 18 launcher syntax checks. The extracted app loaded the included Glass Strait chart. Physical input, visible presentation and independent hardware remain untested.

## Instance and terrain uploads

- [x] Sample a release victory and identify the driver operations stalling the main thread.
- [x] Retain and reuse instance transforms across passes. Check exact content, multiple materials, animation and capacity limits.
- [x] Profile the remaining upload costs, especially updates of terrain with stable offsets.
- [x] Add deterministic foliage painting to the level editor. Preserve vegetation through saves, history, region operations and playtests.
- [x] Compare complete frames and first-order costs through Glass Strait, including the slower samples.
- [x] Exercise the active planner, crew audio and streamed terrain. Show the improvements in the demo and editor.
- [x] Verify packaged builds and update the play and measurement notes.

### Windward measurements

The first 10-second sample of the 0.41 release on Glass Strait had 5,919 main thread samples. Of those, 912 included raylib’s instanced draw, 533 included terrain patching, 888 included driver subrange writes and 353 included the final GPU wait. Stacks can overlap. Buffer deletion appeared inside the instanced draw. This suggested separating transform traffic from the cost of editing terrain.

In 0.42 each scene can retain up to 8,192 transforms by default. The [stream](native/instance_stream.h) checks every byte in an ordered list, including any interior changes. An endpoint hash selects a candidate. A miss appends into unused buffer space. Wrapping replaces the backing storage before any range is reused. The default budget costs 512 KiB of CPU matrix data and 512 KiB of GPU storage per active scene plus metadata. Drivers can retain old stores while draws finish. The [mesh uploader](native/patch.h) skips equal attribute ranges on mirrored meshes and reuses vertex array and buffer names across resizes.

The [paired release run](tests/transfers.w) uses the 122 Glass Strait orders, a moving camera, the planner pinned to harbor, the HUD and one offline stereo block per rendered frame. Six warmup frames precede measurement. Each order goes to both players, alternating the leader, and the order of players and tests reverses every other round. Both paths use 0.41's local chart updates. Timings start just before the order and finish after the frame. Camera setup and the travel between moves fall outside the sample.

The initial four rounds on one Apple M3 Max at 1440 × 900 with an active display gave 488 first frames per row and path. These measurements preceded the Silk layout correction described below. Offscreen times in milliseconds include GPU completion. The table uses pooled nearest-rank percentiles, with a fresh baseline for each pair. The last column counts frames over 33.33 ms.

| Change | Frame median | Frame p95 | Render thread median | Final wait median | Over budget |
| --- | ---: | ---: | ---: | ---: | ---: |
| Transform lists | 38.30 → 36.06 | 72.48 → 64.03 | 18.50 → 16.25 | 6.95 → 7.50 | 303 → 282 |
| Terrain updates | 40.10 → 36.27 | 72.13 → 65.35 | 18.31 → 17.35 | 6.98 → 6.90 | 314 → 280 |
| Both | 40.00 → 32.77 | 81.61 → 64.00 | 18.18 → 15.77 | 7.14 → 7.92 | 314 → 237 |

Together the changes won 323 of 488 paired orders. The median paired saving was 5.48 ms. Across the four rounds, baseline medians varied from 37.49 to 42.27 ms and optimized medians from 29.78 to 37.65 ms. The optimized p95 ranged from 54.39 to 65.35 ms. Display, low power and thermal state samples before and after the runs stayed constant. The final wait covers only the last `glFinish`. Other calls can stall. Frame costs still vary across trials.

Each victory reused 839 transform lists and wrote 389 lists totaling 77,056 bytes with no wrap. Terrain attribute writes fell from 6,860 to 3,093. The 3,767 skipped writes saved 7,269,600 of 162,595,188 requested bytes. Both paths resized 474 meshes. Rest orders alone accounted for 268 resizes and 44,729,712 bytes on both paths. The largest remaining delays also occur on ordinary moves. With both changes, movement p95 was 64.22 ms and rest p95 was 60.39 ms.

Two more rounds on that build used a hidden GLFW window with swaps and the 60 Hz limiter. In these runs GPU work can spill into later frames. Median wall time fell from 18.83 to 16.87 ms and p95 from 34.55 to 29.71 ms. Frames over 33.33 ms fell from 17 to 3 out of 244. These results exclude visible presentation, hardware audio playback and physical input.

### Final build under load

For the corrected build we repeated all three comparisons, reversing the test and player order in the second round. Other workloads kept the Mac heavily loaded. Keep these measurements separate from the earlier runs. A paired comparison reduces the impact of changing load but cannot remove it. The [report recipe](README.md#assemble-the-windward-demo) writes one row per sample and includes every frame in the pooled times.

With both changes, 244 paired orders gave a median of 66.08 → 54.42 ms, render-thread median of 21.12 → 17.67 ms and order median of 6.52 → 4.91 ms. The optimized frame was faster in 146 of 244 pairs. Frames over 33.33 ms fell from 192 to 176. Pooled p95 fell from 231.26 to 222.71 ms, but the two rounds moved in opposite directions. P95 fell from 179.05 to 165.14 ms in round one and rose from 274.57 to 291.25 ms in round two. Both medians improved. This workload still misses the 30 fps budget on most orders.

The two hidden window runs brought median time from 22.74 to 18.55 ms and p95 from 44.63 to 33.55 ms. Frames above 33.33 ms fell from 45 to 13 of 244. Waiting for completion on every frame is expensive under load. The paced window can queue work and does not measure end-to-end display latency.

The final Windward runs isolated transform reuse with the terrain uploader held constant. Each row pools two 48-frame excerpts per player. Both players render offscreen and mix stereo sound. Captions are hidden. These times include camera motion and simulation, whereas Glass Strait measures the first frame after each order.

| Windward shot | Median ms | p95 ms | Lists reused | Lists written |
| --- | ---: | ---: | ---: | ---: |
| Planting | 51.88 → 36.76 | 191.12 → 201.48 | 2,048 | 832 |
| Breeze | 41.80 → 29.02 | 177.91 → 162.75 | 1,370 | 454 |
| Dusk | 98.31 → 64.39 | 230.47 → 199.10 | 3,330 | 1,758 |

The median improved in every shot. The slowest planting frames worsened. The final tests ran under heavy background load with an active display. The power and thermal readings sampled before and after each run stayed constant. The 30 fps movie uses a fixed recording clock.

### Planting and play

The [Windward chart](assets/levels/windward.isle) is a separate eight-day voyage. The [editor](game/editor.w) stores only species and density per planted tile. The [renderer](game/foliage.w) regenerates placements deterministically on 8 × 8 pages and reassembles changed species in page order. Motion history resets on regrouping. Overview proxies replace the individual stems at distance. Wind affects color, sun shadows and motion vectors. Plants receive light and stay out of the cached lamp shadows and indirect captures.

The first uploader changed two Silk close-ups when the sun saw two banners but the camera saw one. The original raylib draw kept the four matrix attributes enabled with a divisor of one. Disabling them between passes changed color and some velocity samples on Apple GL. Keeping the vertex layout consistent through culling fixed that difference. The [Silk regression](tests/silk_uploads.w) checks both close-ups and the wide shot over a full jitter cycle plus the cut frame for each view.

The [Windward comparison](tests/meadow.w) advances two simulation ticks and two stereo blocks for every rendered frame, with the captions hidden. It samples 48 consecutive frames from each of three camera moves after nine warmups per clip. Identical cache settings matched exactly across all frames. Between the raylib and cached paths, the shadow, reflection and motion planes, submission counts and audio were identical. Three HDR camera frames differed. Of 144 final RGBA frames, 142 matched exactly. Frames 399 and 436 differed by a single 8-bit step in seven and three RGB channels respectively. The test rejects alpha changes, any difference greater than one step and changes at or above 0.01% of RGB channels in a frame.

The [tour](game/windward.w) plants an oval, a line and a box before descending to the mill and bringing on the night lights. The editor and voyage passed at 1024 × 680 and 1440 × 900, including density changes, undo and redo, saving, playtesting, discovery and a 19-order return on day six. The planting, shape, lamp, session and campaign specs passed in compiled Tungsten, the interpreter and Ruby.

With the planner and stereo mix active, all 122 Glass Strait orders matched the previous upload paths in the intermediate planes, final RGBA, draw counts, geometry and WAV data. The full 720-frame Windward test alternated storage modes and counted 15,115 hits and 7,349 uploads in the shared buffer. It ended with 1,092 plants, up from 922. The 1,024-character fixture covered eight animated poses and 2,543,628 triangles. Other checks exercised forced buffer rollover, oversized groups, identical endpoints around a changed interior transform, procedural terrain edits and camera, sun and reflection passes.

The packaged Tidelight app matched the standalone renderer on 39 images and both WAV files. Relative to 0.41, two images are new and six images differ only in the toolbar where Foliage sits beside Market. All 101 packaged Meridian images and the GLB matched 0.41 byte for byte after the Silk correction. The Edits and Scale films matched as well.

The 0.42 Windward archive passed extraction, checksum, ad hoc signature and contents checks. Both apps matched the builds tested separately. Playing the bundled island and opening the garden editor from the extracted app reproduced both reference frames. The offline report passed navigation, zoom, table and width checks at 320, 390 and 1440 pixels. This is a local arm64 macOS 27 build. Visible display pacing, live sound and input latency, other systems and Steam distribution remain open.

## Batched motion vectors

0.43.0 adds [Breeze](demo/BREEZE.txt), an 18-second flight over the completed Windward meadow. Pause to inspect the last frame or press V for a split view. F3 followed by K opens the same diagnostic in play and in the editor with Enhanced and Temporal AA enabled. The overlay reads the current velocity and HDR camera textures after the resolve. It never feeds the arrows or labels back into the next frame.

The [replay pass](native/motion.h) keeps the submission order and the original instance IDs through visibility changes. Adjacent instances can share a call when they use the same mesh, sidedness, wind, deformation program and current and previous skin palettes. An optional [shader variant](assets/shaders/velocity.vs) indexes a block of 128 transform pairs. Singletons, streamed page ranges, older shaders and material replay keep their existing paths. The mechanism only changes the object motion pass. Tracking, culling and replay lists still run on the CPU.

The [focused comparison](tests/velocity_batches.w) draws 257 moving placements in three calls and compares all captured planes across cuts, deformed and skinned geometry, imported primitives, and motion resets. It also checks that split view alters only the requested half and that the display can be restored exactly at 100% and 67% resolution. [Breeze](tests/breeze.w) covers all 540 frames, manual override, pause, hidden controls and the editor. The playing scene at frame 131 issued 19 motion draws for 786 submissions. Frame 496 issued 22 for 1,100. Both counters cover motion replay alone.

- [x] Profile moving plant and lantern views with pass boundaries and the regular frame clock.
- [x] Replay compatible moving geometry in batches with both current and previous transforms. Check visibility changes, skinning, deformation, wind, page history and overlapping meshes.
- [x] Add live game and editor counters and a native demonstration of motion vectors.
- [x] Measure paired release runs and compare the actual motion fields, resolved pixels and game state against individual draws.
- [x] Verify the updated demo, release players and offline report.

The 0.43.0 Breeze archive passed ZIP and SHA-256 checks. The extracted arm64 apps matched the tested builds and passed ad hoc signature verification. The extracted Windward and meadow editor views matched the packaged references. The offline report passed all six navigation, magnification, image and table checks at 320, 390 and 1,440 pixels. Breeze, Edits and Scale each contain 540 frames and 18 seconds of 48 kHz stereo audio. This is an internal macOS 27 build. Live controls, audio device playback, other platforms, distribution signing and Steam validation remain open.

The [paired release profile](tests/meadow.w) on an Apple M3 Max with macOS 27.0.1 replayed three Windward shots at 1440 × 900 offscreen. Each of four rounds covered 48 matched frames per shot after nine warmups. The players alternated going first and reversed that order every round. Whole-frame time includes two ticks of simulation, a stereo mix and GPU completion. A second set of trials waited for the GPU before and after velocity replay. Submit measures wall time through the last motion submission. Done includes the following wait. Each table entry gives individual then grouped medians in milliseconds except counts and p95.

| View | Draws | Submit | Done | Frame | Frame p95 | Active thread |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Planting | 734 → 18 | 3.45 → 0.38 | 9.48 → 4.41 | 40.93 → 34.04 | 74.70 → 70.72 | 8.34 → 5.30 |
| Mill | 119 → 7 | 0.70 → 0.26 | 3.62 → 4.54 | 41.13 → 39.62 | 71.93 → 69.95 | 5.13 → 4.73 |
| Dusk | 1,033 → 20 | 4.74 → 0.38 | 10.43 → 5.71 | 62.17 → 43.41 | 111.05 → 105.75 | 14.17 → 9.46 |

Planting, mill and dusk respectively saved 4.76, 2.98 and 3.00 ms at the median of the paired frame differences. Batching finished sooner on 123, 110 and 105 of the 192 pairs per shot. The mill clock through GPU completion got worse and its whole-frame median increased in two rounds. Long frames remain common. Dusk exceeded 33.33 ms on 134 grouped frames. Other CPU jobs kept the Mac busy, and load varied considerably. Use these measurements to identify CPU costs. Repeat with visible presentation on an idle system before setting a frame budget. [Rebuild the study](README.md#assemble-the-breeze-demo) for all raw samples.

The two Windward players each made three edits and ended with 1,092 plants. Over 144 frame pairs the triangle counts, lighting and camera images before temporal filtering, and audio agreed. The two GPU shader variants can round differently. Where both wrote vectors, the largest horizontal and vertical differences were 0.00550 and 0.00172 display pixels. Previous depth differed by at most one half-precision step. At pixel (1401, 463) of frame 610 the individual path left a hole among eight covered neighbors. Grouping wrote a vector there with the same depth as the sample immediately below, differing by 0.00550 and 0.00215 pixels in the two axes. No coverage was lost.

The [acceptance check](tests/velocity_error.w) measures vector error only where both passes wrote motion. It separately rejects coverage losses and accepts at most one newly covered sample per frame, surrounded by coverage on both paths and supported by adjacent depth and motion. The cloth comparison requires exact coverage. The test also rejects a shared component error above 0.01 pixel or a depth difference above one half-precision step. Synthetic failures cover missing motion, an open edge, wrong depth and incoherent motion.

Of 559,872,000 resolved RGB components, 796 changed. Of those, 85 changed by more than one 8-bit step. Peak difference was 57 and the highest frame RMS was 0.0401 steps. Temporal filtering can amplify tiny differences when the decision to accept history changes. The two renders are visually close but can differ at individual pixels. The earlier transform reuse comparison still showed ten single-step differences in two frames, with identical motion fields.

The packaged game reproduced all 39 stills and two audio files from 0.42.0. Meridian reproduced the GLB and 98 of 101 images. In the animated silk and its restored view 316 pixels differed by at most one step. The motion diagnostic differed at 586 pixels by at most two steps. The 27-pair raw silk check measured at most 0.00367 pixels per component and identical coverage. The Scale and Edits movies reproduced the earlier files byte for byte.

## Moving shadows at dusk

- [x] Profile 72 frames across three Windward shots, including the camera, shadow setup, light transport and temporal passes.
- [x] Compare the two local shadow paths and reduce redundant work on animated faces. A steady Windward dusk frame now submits 59 lamp draws and 85,176 triangles in place of 410 draws and 387,875 triangles. Two rectangular transfers restore the 61 moving faces before the first draw.
- [x] Compare all 48 Windward dusk shadow atlases, four intermediate surfaces, final pixels and sound against redraw and individual restores. Exercise movement, removal and edits in the local shadow fixture.
- [x] Expose the saved work in the game and editor and build an interactive night study.
- [x] Measure release frame times, repackage the players and check the extracted demo.

### 0.44.0 · Lanterns

[Lanterns](demo/LANTERNS.txt) runs for 540 frames at 30 Hz in a private copy of the Windward editor. The tour raises and relocates one light to cast a moving pennant shadow across the path. It shows 420 lamp draws becoming 60 after the static layer is warm. The benchmark below leaves all lights in their original positions. The wipe changes the surface filter in a single render. Press **U** to inspect the nearest stationary lamp, or use **F3**, then **U** in the game and editor.

The initial [stage profile](tests/windward_profile.w) recorded a median of 1.26 ms for setup and shadows while planting and 6.21 ms at dusk with 22 lights. In that dusk run the camera took 7.79 ms. These measurements fence individual passes. They helped locate the repeated work but include synchronization costs. Use the separate [paired runs](tests/shadow_layers.w) to assess the change. The [report](tools/lanterns-report.rb) retains the raw samples.

| Windward dusk at 1440 × 900 | Median / p95 frame ms | Median lamp submission ms | Median thread ms | Frames above 33.33 ms |
| --- | ---: | ---: | ---: | ---: |
| Redraw all casters in affected faces | 43.48 / 118.09 | 4.21 | 8.87 | 133 / 192 |
| Automatic cache with grouped restores | 38.41 / 109.52 | 1.47 | 6.13 | 119 / 192 |
| One copy per face | 81.25 / 128.29 | 21.31 | 17.14 | 187 / 192 |
| Same layers with grouped copies | 41.89 / 108.94 | 1.54 | 6.67 | 132 / 192 |
| Cached, fixed filter | 38.59 / 112.92 | 1.38 | 5.98 | 125 / 192 |
| Cached, soft filter | 53.04 / 135.80 | 1.27 | 5.87 | 170 / 192 |

Compare each adjacent pair. Four alternating rounds per comparison used independent players with nine warm-up frames and 48 pairs per round. The normal frame clock includes two simulation ticks, audio mixing and the final GPU wait. On this busy M3 Max running macOS 27.0.1, the automatic path was faster in 118 of 192 pairs. The median of the paired changes was −4.13 ms. One of the four rounds had a slightly slower cache median. This test excludes window presentation and establishes no minimum frame rate. The extra layer uses about 18 MiB here, with a 32 MiB limit for automatic activation. On allocation failure automatic mode retries with a single atlas.

An early 16-tap search and 16-tap filter cost an extra 33.39 ms per matched frame at the median. The final shader uses eight search taps, twelve bilinear taps and an intensity-dependent radius, with each tap reprojected across cube boundaries. The final paired median increase was 13.05 ms. The two trials were under different loads. The filter stays opt-in. A test half-plane gave 2 transition pixels with the standard filter, 4 near contact, 22 with a small disk and 44 after doubling its radius. Seams, corners, split placement and the fixed fallback passed.

The two restoration comparisons matched all 48 distance atlases, sun maps, mirrors, HDR frames, motion buffers, final RGBA frames and stereo mixes. An additional 12 poses matched a fresh rebuild across crew movement, undo, redo, hand lamp removal and return. The removed lamp's tiles can keep old data while unallocated. Tests cover every live tile and the reused slots. Local shadow planning, lamp indexing and profile migrations passed compiled, interpreted and Ruby Tungsten.

The extracted Tidelight build matched all 40 standalone PNGs and both WAVs. Meridian matched the previous 101 PNGs and GLB. The three 18-second films decoded through the final frame. Three samples from the encoded Lanterns film scored above 0.975 SSIM against release captures. The six offline views and magnification passed at 1440, 390 and 320 pixels wide. The combined archive passed integrity, ad hoc signature and checksum checks. The bundled Windward game and garden launches reproduced the package captures. This remains an internal Apple Silicon build. Distribution signing, independent device testing and Steam release work remain open.

## Lamp optics and shadow cost

- [x] Replay matching dusk shots through the previous and candidate shaders. Check both camera and mirror results before measuring full frames.
- [x] Simplify cube addressing and measure the effect with fixed and normal-sized lights. Profile the editor and remove redundant rebuilds.
- [x] Give artists control over individual light source widths. Exercise changing one light independently, persistence, playtest, undo and replay.
- [x] Update the interactive study and verify the packaged game, editor and engine demo.

### Verification record for 0.45.0

[Optics](demo/OPTICS.txt) follows one lamp over the causeway. Pause during the second shot to switch the same shadow between five source sizes. The [playable chart](assets/levels/causeway.isle) is the final state of this tour, including the relocated post and 1,092 plants. It follows the Windward route. The [editor shortcut](game/optics.w) selects that lamp in a clean copy. Its preview pins a chart cell even as lights enter and leave the active list.

The [editor benchmark](tests/lamp_edits.w) alternated complete scene rebuilds with targeted updates on a release build on an M3 Max, macOS 27.0.1. Each row covers 192 pairs in four runs. The time through submission includes history and excludes the subsequent draw. Total includes a real recovery write. Both paths encode recovery data once. The three comparisons showed fewer stalls at the 95th percentile.

| Control | Median edit ms, full → local | Median with recovery ms | p95 with recovery ms |
| --- | ---: | ---: | ---: |
| Source size | 1.540 → 0.377 | 2.340 → 1.072 | 2.717 → 1.350 |
| Aim | 1.410 → 0.838 | 2.139 → 1.514 | 2.749 → 2.540 |
| Color | 1.411 → 1.158 | 2.156 → 1.878 | 2.638 → 2.327 |

Size updates one float in the existing stationary light list. Aim changes the grid. Color also changes the glass in the fixture mesh. All eight controls were exercised in a separate set of 16 paired renders. Final RGBA, all four intermediate images, shadow maps, packed lights, history counts and recovery bytes matched full rebuilds.

[Lamp filtering](assets/shaders/local.glsl) computes the atlas row once per lookup. The normal disk keeps eight blocker taps and twelve bilinear comparisons. Above 0.15 world units the blocker search adds eight inner taps and the center, and weights neighboring blocker contributions separately. This reduced hard patches behind thin casters. The [strip probe](tests/soft_lamps.w) measured a center value of 0 for the fixed filter and 252 for a 0.35 disk. Transition widths for contact, small and doubled disks were 4, 22 and 44 pixels. Very wide or grazing shadows can still show discrete samples.

The [shader trial](tests/lamp_filter.w) compared 0.44.0 shaders with the new ones in one host on the original Windward chart. Only the shader tree changed between players. Each player had its own temporal and lighting history. The 144 matched pairs for readback agreed on geometry counts, shadow and motion data, reflections, output alpha and stereo audio. HDR differed in 13 dusk frames and 11 mill frames. Four final RGB channels differed by one level in total.

| 1440 × 900 | Offscreen median ms, prior → new | Window median ms, prior → new | Window p95 ms, prior → new | Median paired change in window ms |
| --- | ---: | ---: | ---: | ---: |
| Fixed | 37.17 → 40.06 | 26.24 → 24.22 | 78.25 → 90.29 | +0.99 |
| Dusk | 49.11 → 46.59 | 54.88 → 49.27 | 154.04 → 149.38 | −5.64 |
| Mill | 48.85 → 51.47 | 45.33 → 48.74 | 155.60 → 164.32 | +3.65 |

Four offscreen and two windowed rounds alternated order after ten warmups per view, sampling 48 pairs per round. The offscreen clock waits for GPU completion. The windowed clock includes presentation and frame pacing. These runs shared a busy GPU. The median paired change can differ from the difference between two medians. Windowed dusk improved in both rounds and the mill close-up regressed in both. There is no consistent frame speedup. These shots use normal sizes. Budget larger disks separately. Soft lamp shadows remain opt-in.

Chart, lighting, recovery and library checks passed on compiled, interpreted and Ruby Tungsten. The minimum-size editor test covered undo, redo, clocks, inactive edits and playtest isolation. The causeway playtest completed 19 orders and returned home on day six. The extracted game matched 42 standalone images and two WAVs. Meridian matched all 101 previous images and its GLB. The offline comparison and zoom passed at 1440, 390 and 320 pixels wide. See [reproduction steps](README.md#assemble-the-optics-demo).

All three films decoded through 540 frames with 18 seconds of stereo sound. Three Optics frames compared with release captures scored 0.976, 0.987 and 0.977 SSIM. The extracted kit passed archive, SHA-256, ad hoc signature and launcher checks. Causeway play and editor captures matched their package references. This is an internal Apple Silicon build. Independent hardware, distribution signing, notarization and Steam depot testing remain open.

## Camera coverage and temporal stability

- [x] Compare the cost of lamp width lookup and coverage handling in the Windward and mill views.
- [x] Specialize camera shading for proven opaque surfaces. Verify cutouts, foreground fading, mirror coverage, edits and shader replacement.
- [x] Measure matched frames and temporal rejection against a supersampled camera path. Check both motion and color error.
- [x] Put the improvement in a controllable study and verify the packaged game and renderer.

### Verification record for 0.46.0

The stock camera material now skips the sea, alpha and actor rejection tests when coverage is guaranteed. The decision is per primitive and considers the selected cells, minimum alpha, material mode, albedo mix, camera direction and both crew silhouettes. Explicitly opaque primitives may still need foreground fading. Segmented terrain reuses bounds, wind and alpha data from the segment builder during upload. Patches and packed terrain carry those properties forward.

The temporal filter now checks individual bilinear neighbors near a depth discontinuity at native resolution. Motion vectors still provide the previous location and expected depth. A weak match favors the current center estimate. The filter cannot recover history if an averaged depth looks correct by coincidence. It adds texture reads near rejected edges. Experiments changing the upscaler increased frame difference error at 67%, so its reconstruction remains unchanged.

The [motion comparison](tests/reprojection.w) uses 1440 × 900 output, ten warmup frames per temporal history and sixteen measured frames per view. The reference integrates 25 subpixel positions at fixed time per image. Values are RGB RMSE and RMSE of the change between adjacent frames in 8-bit output units. Each cell lists the previous cutoff followed by surface history.

| View | Native RGB | Native change | 67% RGB | 67% change |
| --- | ---: | ---: | ---: | ---: |
| Mill | 4.270 → 4.197 | 5.811 → 5.719 | 6.422 → 6.422 | 8.472 → 8.472 |
| Pennant | 4.100 → 4.072 | 5.764 → 5.726 | 7.135 → 7.135 | 9.256 → 9.256 |
| Harbor | 5.009 → 4.889 | 6.742 → 6.567 | 6.874 → 6.874 | 9.048 → 9.048 |

Across the native frames, RGB error fell from 4.477 to 4.401 and frame difference error from 6.122 to 6.017. This study covers short camera arcs, moving foliage, the rotor and cloth. It does not establish stability over long camera paths.

The [coverage test](tests/lamp_filter.w) uses the same new temporal filter on both sides. It isolates camera shader selection. In 144 paired frames all output channels, sun maps, mirror, HDR camera and motion buffers, submitted counts and stereo samples matched exactly. Median triangle shares on the simpler path were 93.26% in the two Windward views and 93.65% in the mill close-up.

Release timings on an Apple M3 Max, macOS 27.0.1, 1440 × 900 under heavy shared load. Fixed uses standard shadows. Dusk follows the same route with soft shadows. Mill moves in close. Each round alternated the starting player for 48 pairs per view after ten warmups. All values in milliseconds. Each arrow goes from general shading to opaque selection. The paired change is the median of the individual differences.

| View | Offscreen p50 | Offscreen p95 | Paired change | Window p50 | Paired change |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fixed | 58.76 → 54.88 | 114.99 → 103.72 | −5.71 | 27.98 → 30.88 | +2.15 |
| Dusk | 84.35 → 53.44 | 126.73 → 119.35 | −10.31 | 35.21 → 39.08 | +5.58 |
| Mill | 54.46 → 56.50 | 134.82 → 125.32 | −1.82 | 45.44 → 55.61 | +4.12 |

Four offscreen rounds include GPU completion. One round reversed the paired gains in Dusk and Mill. Two window rounds include presentation and a 60 Hz limiter. Switching players every frame can shift queued work across the timing boundary. A separate run with GPU waits around the main camera measured medians of 34.84 → 42.29, 66.55 → 45.77 and 53.61 → 32.93. The unchanged reflection pass also varied. These numbers cannot establish target hardware budgets or a general speedup.

Two further window rounds used `--blocks`. Each renderer ran twelve consecutive frames with the GPU queue drained at each boundary. The order reversed between pairs and rounds. Each view has eight paired blocks. This includes a final completion wait, the game loop, audio mixing, presentation and the 60 Hz limiter. The mean across all 288 frames per side went from 44.79 to 39.12 ms. The second round ran under substantially different load, especially for the two soft shadow shots.

| Window, mean ms per frame | Round 1 | Round 2 | Combined | Blocks faster |
| --- | ---: | ---: | ---: | ---: |
| Fixed | 44.17 → 38.32 | 47.74 → 33.39 | 45.96 → 35.86 | 7/8 |
| Dusk | 62.27 → 58.82 | 18.96 → 17.78 | 40.62 → 38.30 | 8/8 |
| Mill | 73.98 → 64.93 | 21.64 → 21.45 | 47.81 → 43.19 | 4/8 |

The alternating runs preceded the final change to combine segment metadata on upload. The consecutive runs used the final upload path. Both sides within each trial always used identical upload code. The 144-frame pixel and audio check passed again on that build.

[Focus](demo/FOCUS.txt) shows the raw and reconstructed frame through synchronized magnifiers. The [test](tests/focus.w) ran all 540 frames and verified cuts, zoom, pause, controls, inspector modes, resolution fallback and private storage. The camera inspector also works on player charts with F3 and Shift+K. Graphics settings, frame statistics and adaptive resolution passed compiled, interpreted and Ruby checks. The release GPU checks covered camera selection, terrain patches, sun, material layers, velocity grouping, temporal history and two scaled scenes.

Tidelight's 42 packaged images and two audio files matched the standalone build. Only the native temporal image changed from 0.45.0. Meridian passed its 101-image checks and exported an identical GLB. Forty-one images changed from 0.45.0. Replacing only the temporal shader in an isolated copy of the new renderer restored all 101 previous images byte for byte.

The local Apple silicon kit passed ZIP integrity, SHA-256, both ad hoc signature checks, app comparisons, 27 launcher syntax and permission checks and extracted chart and editor captures. Focus, Edits and Scale each contain 540 frames and 18 seconds of stereo audio at 48 kHz. Three decoded Focus frames measured SSIM 0.973–0.980 against the test captures. The offline report passed all six views and zoom at widths 1440, 390 and 320. Steam installation, distribution signing and independent hardware testing remain open.

## Resizing streamed terrain

- [x] Profile the first rendered frame after each Glass Strait order. Separate stable writes, changed mesh sizes, submission and GPU completion.
- [x] Reduce transfers for retained geometry on variable-size edits and verify the real game and chart editor against the existing path.
- [x] Expose the result in a playable chart, diagnostics and a reproducible demo.
- [x] Verify release archives and compare sustained play on a visible display.

### Verification record for 0.47.0

The [transfer test](tests/transfers.w) followed all 122 Glass Strait orders. The chart has 28 changes of tide. These accounted for 268 of 474 buffer resizes. On those orders the old path built 55,146 triangles and copied 359,018. A change in the number of vertices forced the renderer to upload even the copied sections.

[Mesh](lib/mesh.w) now supports an alternate upload from a segmented static source and can exchange the two versions. [Coast](game/coast.w) keeps a spare slot per sector and detail level for ground only. The [reserve](game/tide_cache.w) reuses the least recently used eviction policy for streamed detail. It covers up to 8 MiB of inactive vertex and index data. Metadata and the existing CPU mirror pool are separate. A change to an affected cell or its neighbors, dropping a detail level or resizing the chart invalidates the corresponding version. Animated props and the water mask retain their own update paths.

One crossing restored 216 meshes containing 326,620 triangles. It needed 52 resizes at dawn and used at most 2.24 MiB of the reserve. Dawn patch writes fell from 1,072 to 208 and bytes from 44,729,712 to 9,454,752. The full route fell from 148.13 to 114.49 MiB. Other orders still needed 206 resizes. All 122 paired final images, intermediate view buffers, geometry counts and stereo audio matched with reuse disabled. The [editor test](tests/tide_versions.w) also checked invalid slots, mirror pressure, undo, dirty sectors, eviction, resize and a playtest.

Release build on Apple M3 Max, macOS 27.0.1 at 1440 × 900. [Reproduce](tools/bench-tides) with both players using sparse updates, instance reuse, the same moving camera, course planner and offline stereo mix. Four offscreen and two windowed runs alternated the first player on each order and reversed the starting side each run. Rows show p50 and p95 in ms for rests. Frame time includes the order, rendering and either completion or presentation. The GPU wait is the final offscreen synchronization.

| Measurement | Rebuild | Reuse |
| --- | ---: | ---: |
| Order, offscreen | 3.65 / 6.78 | 2.34 / 4.40 |
| Order CPU | 3.40 / 4.57 | 2.25 / 3.35 |
| GPU wait | 5.50 / 14.79 | 3.99 / 13.66 |
| Complete frame | 23.09 / 37.69 | 22.05 / 35.75 |
| Order, windowed | 4.18 / 20.08 | 2.73 / 16.25 |
| Presented frame | 17.26 / 31.22 | 16.40 / 33.70 |

On non-rest orders the offscreen median changed from 23.44 to 23.05 ms and p95 from 40.96 to 41.08 ms. Windowed p95 at dawn got worse in this sample. The win is concentrated in updating terrain. A separate continuous [Saltglass](tests/tides.w) stress run presented all 900 tour frames including first use, two fixed ticks per frame and stereo mixing to disk. Median and p95 measured 16.74 and 45.45 ms, with 111 frames over 33.33 ms. The longest was the first draw at 226.06 ms. The encoded movie plays at 30 fps.

The tenth expedition has two low tides with a two-day closure between them. Its [proof](tests/saltglass.route) brings both crews home on day seven. The editor can author a repeating forecast, preview specific days and retain legacy chart encodings. The timetable, campaign, voyage, session, planner, lamp, tide and chunk specs passed compiled, interpreted and Ruby runs. [Tides](demo/TIDES.txt) plays the same proof and restores 12,150 triangles in five meshes.

An instrumented windowed repeat took 231.98 ms on its first frame. Of 120 subsequent frames over 33.33 ms, the longest interval was presentation on 63, drawing on 55 and simulation on two. Presentation includes the frame limiter and swap. Drawing includes any stalls while submitting to the driver. A third run serialized the rendering passes offscreen. Over 899 frames the main camera took 9.28 / 33.24 ms at p50 / p95, scene setup with depth and lights 5.25 / 16.60 ms, mirror 3.93 / 12.13 ms and motion plus temporal AA 2.49 / 11.16 ms. These fenced timings lose normal overlap. The three stereo mixes matched byte for byte.

The packaged Tidelight matched the standalone build across 44 images and two stereo mixes. Of the prior 42 images, only three atlas headings and eleven tide buttons changed. The first Meridian check failed to reproduce the gallery image after toggling indirect light. That run discarded its captures. An isolated repeat matched all 101 prior images and the exported GLB exactly. The new [gallery stress test](tests/gallery_restore.w) passed 15 restorations across three fresh scenes. The cause of the original mismatch remains open. The archive check now retains the three gallery frames on failure.

The 0.47.0 Apple silicon kit passed archive integrity, SHA-256, ad hoc signature and extracted app comparisons. All 30 launchers passed permission and shell syntax checks. Extracted Saltglass, Windward and Causeway game and editor images matched the corresponding package captures. The offline report passed six panel, zoom and table checks at 1440, 390 and 320 pixels wide. Tides has 900 frames and a 30-second stereo mix at 48 kHz. Three decoded frames measured 0.980 to 0.986 SSIM against the source. Edits and Scale matched the previous recordings byte for byte.

## Saltglass camera cost

- [x] Measure local and sun filtering separately on matched camera paths. Count water samples that pass depth testing.
- [x] Remove avoidable work and compare intermediate and final images, motion, audio and windowed performance.
- [x] Show the results on a playable scene and in a reproducible demo. Verify the player and editor.

Run [tools/bench-breakers](tools/bench-breakers) on macOS. [BackdropTrial](tests/backdrop.w) advances two independent players through the same Saltglass voyage. It draws six warm-up frames and 24 measured pairs at each of five positions, starting at frames 156, 229, 343, 630 and 841. Presentation, offscreen completion and passes with GPU fences have separate runs. Each alternates the starting player and repeats in the opposite order. No pixel readback or synchronous depth query runs during these timings.

The first opaque surface is the ocean. It normally covers the entire viewport, including land. [Scene](lib/scene.w) can move that surface to the end of the main opaque pass and use a strict depth comparison to keep equal-depth terrain visible. Queued transparency still draws afterward. The earlier order is retained when the backdrop is missing or no longer first. The [ordering test](tests/backdrop_order.w) checks depth ties, empty and filtered lists, mirror views and glass.

At 1440 × 900, 90,246,235 of 155,520,000 water samples failed depth with terrain in place. That is 58.0% over 120 frames. This measures depth coverage. Drivers may still execute fragment code for some rejected samples. Final color, HDR, mirror, shadow and motion buffers, submissions, mission outcome and stereo audio matched exactly on this route.

Release measurements in milliseconds on an Apple M3 Max with macOS 27.0.1, with other jobs running. The paired column is the median of 240 individual differences, last minus first.

| Work | Water first p50 | Water last p50 | Paired change | First p95 | Last p95 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Fenced main camera | 10.406 | 9.801 | −0.398 | 34.008 | 32.565 |
| Offscreen frame | 21.118 | 20.048 | −1.018 | 58.075 | 54.635 |
| Presented frame | 16.772 | 16.855 | −0.011 | 51.964 | 48.220 |

The main camera improved in 140 of 240 pairs. Its paired changes were −0.513 and −0.338 ms by round. The window medians remained close to 16.7 ms and had a long tail. This leaves sustained 60 fps unproven. In separate single rounds of 120 pairs, soft sun shadows added 3.087 ms and soft lamp shadows added 1.059 ms to the median paired camera time with water first. With water last and both filters enabled, the Squall material added 0.059 ms relative to the original water. These estimates are sensitive to contention.

[Breakers](demo/BREAKERS.txt) uses the eleventh campaign chart. The [film](game/breakers.w) demonstrates four seas, a split view and a live sample counter. [SeaState](game/sea_state.w) adds five wave controls and a version 11 chart record. The [editor check](tests/waves.w) compares the two draw orders with individual presets, custom edits and restored settings. The [mission test](tests/breakers.w) wins on day six, saves the result, seeks a replay and reopens the wave panel.

The campaign, sea state, session, tide, calendar and [chart exchange](spec/breakers_spec.w) checks passed on native, interpreted and Ruby Tungsten. A winning playtest and its modified sea survived export to a clean player library. All eleven campaign charts have successful command sequences. Independent balance testing remains open.

The packaged Tidelight 0.48.0 matched the release binary on 46 PNGs and two WAVs. Compared with 0.47.0, four images changed by more than one 8-bit step, confined to the new atlas tabs and Waves button. Another 32 images changed by at most one step. Meridian matched all 101 prior PNGs and the GLB, including gallery restoration. Breakers runs for 720 frames with 24 seconds of 48 kHz stereo. Three decoded frames scored 0.981–0.986 SSIM against the test captures. Edits scored 0.996 SSIM over the previous film and matched the audio. Scale matched byte for byte.

The local Apple silicon kit passed ZIP, SHA-256, ad hoc signature and application comparisons. All 33 launchers passed syntax and permission checks. Extracted game and editor captures matched for Breakers, Saltglass, Causeway and Windward. The Glass Strait shortcut matched a standalone custom chart launch with cooked release textures. A campaign launch has a different title and starting state, and the uncooked source maps also produce small color differences. The report passed photo, zoom and table checks at widths 1440, 390 and 320. Distribution signing, Steam installation and testing on other hardware are still open.

## Sun shadow filtering

- [x] Separate the cost of searching for blockers from the penumbra filter in the Saltglass camera and mirror.
- [x] Optimize the dominant work. Retest map borders, clear depth, slopes, cutouts, moving casters and contact hardening against a reference.
- [x] Measure complete frames and show the result on a playable chart with a reproducible comparison.

[Sunbreak](demo/SUNBREAK.txt) introduces the twelfth campaign chart. The [31-order solution](tests/sunbreak.route) trades with the market, bridges both eastern shoals and finishes on day seven. The [cloud deck](lib/cloud_layer.w) projects the same moving density field along the sun direction in the main camera, reflected camera and [diffuse injection](assets/shaders/radiance.fs). Artists control travel, speed, size, cover and opacity. It casts shadows and has no visible volume. The editor serializes it as a version 12 chart, independently of sea state and tide schedule.

[tools/bench-sunbreak](tools/bench-sunbreak) compares two independent release players at 1440 × 900. It preserves the specialized material programs and runs the five Saltglass clips from the preceding study. Each pair alternates order with the second round reversed. Each run measures 120 pairs after six warm-up frames per clip. All timing runs disable pixel readbacks. The map is static in content, with the same changes of light, movement, weather settings and tides within each pair except in the explicit cloud comparison.

A center depth test, a 17-point blocker search and the complete shadow filter were timed separately. The search diagnostic uses the sum and count to display a value for the filter radius. An initial screen measured +0.705 ms for the search and +2.653 ms for the filter on the main camera. The repeat with the final shader measured +0.483 and +1.460 ms. These are median paired differences with diagnostic outputs. The filter is the larger term in both tests.

A vectorized texture gather changed 241 color channels across 60 frames, with one change of 13 steps. The scalar gather and a portable four-texel bounds test preserved all buffers over the same clips. In two screening rounds the median paired camera change was −0.528 ms with the gather and −0.731 ms with the bounds test. The shipped [filter](assets/shaders/sun.glsl) uses the portable test. It retains all 16 taps, the original sample order, depth decoding and per-texel slope correction. Footprints crossing an edge use individual bounds checks. Define `TUREAL_CHECK_EACH_TEXEL` to force the reference.

The final paired runs on an Apple M3 Max with macOS 27.0.1 under shared load gave the following milliseconds. The paired change is the median of individual differences across 240 pairs.

| Work | Per cell p50 | Footprint p50 | Paired change | Per cell p95 | Footprint p95 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Main camera with fences | 11.614 | 10.726 | −0.560 | 33.440 | 35.786 |
| Offscreen frame | 25.338 | 24.372 | −0.572 | 57.728 | 61.798 |
| Window frame | 16.831 | 16.686 | −0.023 | 47.459 | 49.869 |

The camera won 139 of 240 pairs. Median paired changes were −0.962 and +0.157 ms across rounds. The mirror changed by −0.170 ms paired. With the optimized filter, the moving Front preset added a median paired 0.173 ms to the main camera relative to clear skies. This excludes shadow setup and diffuse transport.

The p95 increased on all three clocks. Offscreen frames over 33.33 ms fell from 73 to 61 and presented frames over that threshold rose from 28 to 29. In 17 of the 29, the player spent at least half its time after draw submission in the final wait and presentation. A 60 fps budget remains unproven. An independent idle-display run is needed before drawing conclusions about the tail.

Both players matched exactly across 150 frames including warm-ups on shadow depth, mirror, HDR, motion where available and final color, with equal submission counts, final mission outcome and stereo audio. [Sky and edge checks](tests/sky_light.w) compare moving casters over a sloped plane at 512, 1024, 2048 and 4096 pixels per side, plus world alignment during a pan and a full wind cycle. The [indirect light test](tests/irradiance.w) blocks direct and bounced light from an off-camera wall with an opaque cloud layer, then recovers the original pixels. The [player check](tests/sunbreak.w) exercises the whole film, paused changes, campaign, replay, editor, save and recovery.

The weather, campaign, session and chart exchange checks passed on native, interpreted and Ruby Tungsten. Meridian's 101 images and exported GLB matched 0.48.0 byte for byte. All 48 packaged Tidelight captures and two WAVs matched the release player with cooked materials. Five earlier images changed within the atlas and editor header controls. The two new captures show Sunbreak and the sky editor.

The local macOS kit passed archive integrity, SHA-256, both ad hoc signatures and syntax and permission checks for all 36 launchers. Extracted game and editor images matched for Sunbreak, Breakers, Saltglass, Causeway and Windward, as did the custom Glass Strait launch. The report passed all six images, magnification, tables and layout checks at 1440, 390 and 320 pixels wide. Sunbreak has 720 frames and 24 seconds of 48 kHz stereo. Three decoded frames measured 0.984–0.987 SSIM against test captures. Edits and Scale matched the prior movies byte for byte. The kit still needs distribution signing, Steam installation and independent hardware tests.

## 0.50.0 • Frame pacing

- [x] Trace the submission, limiter and presentation costs across Saltglass. In the first 900-frame run, 125 frames after startup exceeded 33.33 ms. The longest phase was draw submission on 58, flushing on 50, swap and events on 15 and simulation on two. The 60 Hz sleep was never the largest contributor to those misses.
- [x] Test earlier resolution changes under sustained graphics load. Compare both automatic policies to timing alone and a fixed full raster.
- [x] Compare the wider sun bounds test against the original in identical camera frames, including graphics buffers and audio.
- [x] Bring frame diagnostics into the game, editor and demo. Verify the packaged players.

### GPU backlog and automatic resolution

On macOS each window frame now ends with a graphics marker after the last draw. The device polls earlier markers with zero timeout just before swap and counts outstanding frames, up to eight. A high count indicates unfinished work in the queue. It cannot tell how long any specific pass took. The initial experiment used two 899-frame runs per setting, in opposite orders. Polling alone showed prior work pending on 193 of 199 intervals over 33.33 ms. Explicit waits at one or two queued frames gave 204 and 209 long intervals respectively. The shipped renderer keeps polling and has no extra blocking wait.

The [resolution controller](lib/dynamic_resolution.w) tracks both elapsed time and backlog. In the [delayed update test](tests/pressure.w) all 45 measured frames were late with an idle queue. The old timing policy reduced the raster to 83%. Auto held 100%. The new Fast setting allows earlier reductions and a 50% floor. Both automatic modes retain the full-size temporal history. Fixed 100% remains the default.

The [benchmark](tools/bench-pulse) ran twelve complete Saltglass voyages with the release renderer on one Apple M3 Max running macOS 27.0.1 under variable load. Each 1440 × 900 run included two simulation ticks per frame, 23 orders, audio mixing, draw submission, the 60 Hz limiter, swap and input polling. Physical input and hardware audio playback were excluded. The first frame cost 60.8 to 108.3 ms and was excluded from each run. The remaining 2,697 intervals per mode are pooled below. The last three columns count intervals over 33.33 ms per run.

| Resolution policy | Mean ms | Median ms | p95 ms | Forward | Reverse | Mixed |
|---|---:|---:|---:|---:|---:|---:|
| Fixed 100% | 19.869 | 16.668 | 42.450 | 97 | 0 | 162 |
| Timing only | 18.420 | 16.666 | 32.590 | 37 | 8 | 66 |
| Auto | 18.632 | 16.667 | 33.126 | 40 | 9 | 78 |
| Fast | 17.967 | 16.664 | 27.705 | 10 | 8 | 17 |

The machine briefly had enough headroom to run the entire second native pass with no previous frame pending. That makes pooled differences a poor estimate of isolated speedup. Across the three native runs 249 of 259 long frames had prior work pending. The longest interval was drawing on 245, flush on 13 and simulation on one. Auto retained resolution during the controlled delay but was slightly slower than timing alone on this route. Fast used half resolution for 2,089 of 2,697 frames. Its lower p95 costs real detail. The 60 fps target remains open.

The [quality test](tests/upscale.w) compared sixteen moving frames per scene against 25 samples per output pixel. At half scale in Night Market (721 × 451 output), temporal reconstruction lowered RGB error from 11.78 to 10.43 and frame-change error from 13.54 to 11.57. In Eclipse (961 × 541) the corresponding changes were 16.55 to 14.05 and 20.19 to 16.65. Native temporal RGB error was 5.75 and 7.59 respectively. Values are root mean square differences in 8-bit output units.

### Shadow bounds experiment

The test generated a shader that checks a margin around the entire shadow disk and skips individual checks in the interior. Both players matched exactly across 150 frame pairs including warm-ups, sun, mirror, HDR, available motion, display pixels, submissions, expedition and sound. In 240 timed pairs the median fenced camera changed from 11.847 to 11.341 ms, but the median of the paired changes was +0.153 ms. Offscreen frames with final completion waits rose from 19.561 to 20.984 ms, with paired changes of +0.096 and +0.521 ms across the two rounds. The game keeps the existing per-footprint test.

### Pulse

The [flight](demo/PULSE.txt) covers four render scales, interactive magnification of the input and temporal output, object motion and live Auto and Fast modes. F12 opens the same [120-frame timeline](game/timeline.w) in the game, editor and tours. Shift F12 holds the graph. The window test recorded 120 intervals with 35 showing prior work pending and five exceeding 33.33 ms. The full offscreen film has 720 frames and 24 seconds of 48 kHz stereo. Four decoded frames measured 0.979 to 0.982 SSIM. The Edits and Scale movies matched 0.49.0 byte for byte.

The new resolution settings, controller and trace specs passed on compiled, interpreted and Ruby Tungsten. The packaged Tidelight player matched the standalone game and 0.49.0 on 48 images and two WAV files. The first Meridian check found one changed green channel at (1703, 74) in the restored gallery. The value went from 105 to 104. The same executable then passed the unchanged strict check, matching all 101 prior images and the GLB. The [gallery diagnostic](tests/gallery_restore.w) ran 15 restorations each with and without `--layers`. Capturing the initial and final images on each of three independent scenes showed identical sun maps, lamp atlases, surface volumes, HDR cameras and output bytes. The first mismatch remains unexplained.

The Pulse report passed image selection, magnification, twelve frame plots, tables and layout checks at 1440, 390 and 320 pixels wide. The Apple Silicon archive passed extraction, SHA-256, both ad hoc signatures and all 37 launcher syntax and executable checks. The extracted apps matched the archives tested separately. The island and editor captures matched for Saltglass, Sunbreak, Breakers, Windward and Causeway, as did the custom Glass Strait launch. Distribution signing, Steam installation and independent hardware tests remain outstanding.

## 0.51.0 • Stillwater

- [x] Measure the cost and image fidelity of a specialized reflection pass on the Saltglass crossing.
- [x] Bring water and reflection improvements into the playable game, chart editor and a new flight.
- [x] Verify the release players, offline study and extracted demo.

### Measured changes

The [release study](tools/bench-stillwater) uses two independent players on Saltglass at 1440 × 900. Both run 23 orders and mix stereo sound. Five clips each get six warm-up pairs and 24 timed pairs. Order alternates by frame, then reverses for round two. The GPU stage runs wait after each pass. Separate whole-frame runs wait once at the end. No presentation or physical audio playback is included.

On an Apple M3 Max running macOS 27.0.1 under shared load, the median paired change on the 60 resizing frame pairs was −0.798 ms of CPU time. Over all 240 pairs, changes in total frame time were mixed. Quarter reflections saved time in both rounds at a cost in water detail. Columns show independent medians and the median of differences within pairs.

| Measured time | First setting, ms | Second setting, ms | Paired change, ms |
|---|---:|---:|---:|
| Resize CPU, release → reuse | 8.120 | 7.553 | −0.798 |
| All CPU, release → reuse | 7.189 | 6.992 | −0.147 |
| Frame, release → reuse | 21.266 | 20.363 | +0.011 |
| Reflection pass, half → quarter | 5.260 | 3.988 | −0.299 |
| Frame, half → quarter | 24.736 | 24.389 | −1.777 |

The [stress test](tests/backdrop.w) drives the Fast controller through pressure and recovery outside the clocks, changing dimensions every four frames. Idle render surfaces are retained by slot and exact dimensions in least-recently-used order. The [pool](native/film.h) excludes full-size temporal history and bloom. It avoided 98 of 165 allocations over 150 frames, with 63.75 MiB in idle color and depth payloads at peak. Driver overhead and active surfaces are extra. A zero-byte budget disables reuse. Fixed resolution drops the reserve.

The initial eviction test caught the framebuffer changing during a copy of opaque color before alpha blending. Restoring the previous binding after eviction fixed this. All 150 pairs then matched exactly in sun depth, reflection, HDR, available motion, displayed pixels, geometry counts, route and audio. The windowed 60 fps target remains open.

An earlier experiment tried removing discard operations for reflected geometry whose bounds clear the sea. Rigid draws without vertex tags covered only 42,236 of 5,391,227 reflected triangles. Extending the fast path to procedural geometry with wind margins covered 3,286,636 triangles. Both versions changed pixels, so neither ships.

### The lagoon

The [thirteenth expedition](assets/levels/stillwater.isle) uses the first two days of low tide for the west rescue. A [31-order route](tests/stillwater.route) trades timber for a prism, crosses a new bridge and brings all three beacons online by day seven. The campaign, chart finish, weather and graphics settings specs passed on compiled, interpreted and Ruby Tungsten.

The [flight](demo/STILLWATER.txt) renders four views with two indirect passes, temporal AA and moving objects. The editor writes the finish into version 13 charts. The player controls reflection size independently. Half remains the default. Glass, Satin and Choppy vary ripple distortion, sky fill and the spread of lamp reflections. Classic uses the previous water model. The [image check](tests/mirror.w) compares each frozen shot to a full-size mirror at the same first temporal sample with overlays hidden. Across four shots, RGB root mean square error was 0.68–2.61 at half and 1.09–4.16 at quarter in 8-bit output units. Returning to full restored all four images exactly.

The [game check](tests/stillwater.w) includes the whole flight, a frozen source inspection, finish comparisons, scripted victory, replay, undo and redo, draft recovery, save, reload and editor playtest. The packaged Tidelight capture sequence now visits the reflection scale control before lamp shadows. Photo tests cover ten render-scale selections including Fast. The standalone game and extracted app matched on 52 PNGs and two audio tracks.

The initial Meridian run failed the exact restored object image check. That pair was discarded by the temporary directory cleanup. The [check](check-meridian) now retains both images on failure. An isolated rerun of the unchanged player passed all exact checks and matched 0.50.0 on 101 images and one GLB. The [motion diagnostic](tests/orrery_restore.w) repeated the camera-only and velocity sequence three times at 1920 × 1080 with final readbacks and three times with `--layers`. All nine samples matched across sun, mirror, HDR, available motion and displayed color in each instrumented repeat. The initial mismatch remains unexplained.

### Release checks

The offline Stillwater report passed six image selections, magnification and table layout checks at 1440, 390 and 320 pixels wide. Two recordings from the game builds before and after the package capture script correction produced byte-identical Stillwater and Edits films. Stillwater contains 720 frames at 1440 × 900 and 24 seconds of 48 kHz stereo audio. Four decoded frames measured 0.983–0.986 SSIM against engine captures. The Scale film matched 0.50.0 exactly. Across versions Edits measured 0.996 SSIM. Of the 48 prior Tidelight stills, 14 include changed interface layouts. Of the remaining 34 images, four matched exactly, 28 changed by at most one 8-bit step, one by two steps and one by three.

The Apple Silicon demo passed ZIP extraction, SHA-256, both ad hoc signatures, syntax and executable checks for 40 launchers, and a file comparison of each app with its tested standalone package. Extracted Stillwater, Sunbreak, Breakers, Saltglass, Windward, Causeway and Glass Strait entry points reproduced their reference captures. Independent hardware, store installation, distribution signing and notarization remain open.

## Linux portability

- [x] Build native ARM64 and x86-64 Linux players from the Tungsten game and runtime.
- [x] Exercise the renderer under Mesa, check cross-platform output and profile the most expensive path.
- [x] Verify an extracted package with cooked textures, fonts, notices, independent save data, editor and replay.

The [Linux build guide](demo/LINUX.md) covers the local QA workflow. Both target players use position-independent release objects and statically linked raylib 6.2. A fresh Ubuntu 24.04 ARM64 build ran in Podman. The Ubuntu 22.04 x86-64 executable ran under QEMU with Mesa virgl forwarding to ARM64 llvmpipe. Those runs validate compatibility. They cannot establish hardware frame budgets.

- The ARM64 source material path exposed a missing Linux GC root. A global JPEG zigzag table could disappear after a collection. The compiler now identifies boxed globals and class slots for adoption and marking on Linux. The new focused spec reproduced the lost array before the fix and passed on both Linux architectures afterward. The original JPEG material and the cooked DDS package both rendered. The clean HEAD bootstrap and the patched compiler build both verified stage identity.
- For 12 fenced Stillwater frames at 1440 × 900, median camera color took 214.67 ms on ARM64 llvmpipe, followed by final processing at 123.50 ms and shadow preparation at 80.38 ms. On the development M3 Max the corresponding values were 1.44, 1.26 and 2.19 ms. This is the default game view with temporal filtering off. The Stillwater flight separately exercises temporal filtering and the reflection camera.
- The two quarter-resolution bloom passes now combine adjacent Gaussian weights using linear sampling. Across 12 alternating pairs at 481 × 271, the two-pass median fell from 35.33 to 22.13 ms on llvmpipe. Other VM work was concurrent. The five-run Mac study showed no consistent paired improvement. The reference and optimized images differed by at most one 8-bit step on either renderer. These figures isolate bloom and do not measure a full-frame speedup.
- A difference in local lighting followed the virgl driver when reproduced on ARM64. The camera shader now uses the back-face flag only on two-sided materials. The normalized mean absolute channel difference between editor images on the two Linux targets fell from 4.04% to 0.15%. The lagoon difference fell from 1.73% to 0.026%.

## Lamp depth and crew shadows

Tureal 0.52.0, Apple M3 Max, offscreen macOS OpenGL, 1440 × 900, default game settings. The new [Stillwater profile](tests/stillwater.w) separates setup, node preparation and local lights, sun depth, indirect lighting, reflections, camera and finishing passes. The original first interval combined four of those stages. In an early steady sample, local preparation took 1.19 ms and sun depth took 0.58 ms.

- [x] Reject casters and cell ranges beyond spherical light reach. Preserve instanced transform arithmetic even when only one placement survives. Falling back to a precomposed matrix changed 16 bytes of the first gameplay atlas and 225 bytes of the editor atlas during development.
- [x] Reuse existing sun indices on opaque segmented lamp draws. Keep the emitter exclusion radius and spherical cutoff in the shader. End each run before changing the cube face. Reloading the depth shader discards both stock variants and invalidates cached maps.
- [x] Track animated joint bounds in world space. Restore previous and current crew footprints from the cached static layer when the atlas fits the existing budget. Preserve manual sphere tracking for callers with their own bounds.
- [x] Keep two-sided normals independent of the lamp selector. The old two-sided flag overlapped the lowest bit of the beam index. The stock shader now uses a separate boolean.
- [x] Add live panoramic shadow inspection to Lanterns and the chart editor. Check all six axes, atlas row wrapping, lamp selection, pausing, tool changes and the minimum window size.

### Measurements

Run [tools/bench-lamps](tools/bench-lamps) to build the release checks, verify the images and collect three rounds of raw logs. These are lower medians and nearest-rank 95th percentiles. The first experiment fences the GPU just before node preparation and after the lamp pass. The lantern moves with the keeper's animated hand. The editor case forces all 264 faces of 44 lights to rebuild each time.

| Local preparation | Samples per mode | Median ms, original → current | p95 ms | Draw calls | Triangles |
| --- | ---: | ---: | ---: | ---: | ---: |
| Moving lantern | 90 | 1.798 → 1.097 | 2.066 → 1.334 | 161 → 43 | 215,402 → 81,138 |
| Night Market editor | 36 | 6.445 → 5.549 | 9.289 → 6.657 | 1,016 → 889 | 806,527 → 669,524 |

The lantern median was 1.634 ms with range checks alone, 1.391 ms with indexing alone and 1.269 ms together. Adding pose bounds reduced the affected faces from 31 to 26 and took 1.225 ms. Restoring static depth reduced it to 1.097 ms. The extra static layer increased submission time from 0.430 to 0.502 ms while reducing total time including GPU completion. Automatic layering still caps the extra allocation at 32 MiB.

The [gameplay comparison](tests/lamp_play.w) uses independent warmed games at the starting position, a breathing keeper, an animated hand light and the game HUD. It alternates order every frame. No intermediate fences or image readbacks run during these timings. The offscreen Mac frame boundary waits for GPU completion.

| Full frame | Pairs | Median ms, original → current | p95 ms | Lamp draws |
| --- | ---: | ---: | ---: | ---: |
| Night Market | 288 | 3.047 → 2.782 | 3.321 → 3.117 | 161 → 43 |
| Stillwater | 288 | 2.622 → 2.540 | 3.037 → 2.907 | 80 → 34 |

Each chart matched the original distance atlas and final RGBA frame for 24 consecutive frames. The [geometry comparison](tests/lamp_depth.w) verified six modes for the keeper and four for the editor. The separate Windward test matched 48 atlases, sun, mirror, HDR, motion vectors, final images and stereo audio across shadow policies. It also checked 12 crew poses with undo, redo, departure and return. Both macOS package renders of Lanterns matched byte for byte over 540 frames with stereo audio.

## Weighted temporal history

Tureal 0.53.0, Apple M3 Max, macOS OpenGL, release builds at 1440 × 900. Run [tools/bench-history](tools/bench-history) for the offscreen study. [Focus](demo/FOCUS.txt) now includes a split view of the actual history weight with three selectable filters.

- [x] Test each contributing history depth before interpolating color. Account for camera motion where the velocity buffer has no object sample. Clamp against the current pixel and four axial neighbors.
- [x] Match the stable view-projection and eye-depth transforms before using one aligned history texel for stationary pixels. Keep the four-texel depth test for moving geometry. Share 30% of the stable center with the jittered sample at rest to reduce shimmer.
- [x] Clear velocity once after movement or a target change. On subsequent empty passes, advance the transforms and palettes, preserve the blank inspection texture and omit velocity reads. Continue testing transparent coverage.
- [x] Replay the resolve on demand without advancing history. Show the contribution of the previous frame in Focus with **R** and in the game and editor with **F3** then **Shift+U**. The diagnostic adds another draw when visible. Disable it for timings.
- [x] Reproduce the false depth match between two unrelated planes. The [regression](tests/history_view.w) also checks a partial overlay, the next frame, both temporal surfaces, camera and object movement, stops, resizes and velocity inspection. RGBA and flow images matched with and without blank reuse.

### Reference images

The [camera study](tests/reprojection.w) animates the mill, pennant and harbor at the same wind phases in both camera modes. Each clip has ten warmups and 16 measured frames. The comparison uses 25 spatial samples at each frozen time. RGB measures root mean square error in 8-bit steps. Change measures the error in the difference between consecutive frames, excluding the cuts.

| Camera | Filter | RGB | Change |
| --- | --- | ---: | ---: |
| Moving | Cutoff | 4.477 | 6.122 |
| Moving | Selective surface | 4.401 | 6.017 |
| Moving | Weighted | 4.300 | 5.954 |
| Fixed | Selective surface | 5.120 | 4.657 |
| Fixed | Weighted | 4.730 | 4.701 |
| Fixed | Weighted with aligned sampling | 4.721 | 4.691 |

All three moving clips improved on both measures. At 67% scale all three selections produced identical bytes for all 48 moving frames. With a fixed camera the final filter improved color but increased change error by 0.034 relative to selective recovery. The first aligned variant exceeded the 0.2% squared-error allowance relative to weighted sampling. The stable-center adjustment reduced both errors below the four-tap result. These short sequences cannot establish quality on unrelated content.

### Matched frame timings

The [benchmark](tests/history_bench.w) alternates two independently warmed games, then reverses the starting order for the second round. Each row pools 288 pairs. Temporal time sums velocity and resolve with GPU waits. Separate full frames include the camera, animation, drawing and one final GPU wait. Travel compares selective with weighted history. Fixed enables aligned sampling with the wind still moving. Still also freezes animation and isolates reusing a blank velocity texture.

| Comparison | Temporal median ms | Frame median ms | Median paired frame change ms | Frame p95 ms |
| --- | ---: | ---: | ---: | ---: |
| Travel | 1.903 → 1.863 | 15.629 → 15.584 | −0.117 | 31.808 → 32.959 |
| Fixed | 1.925 → 1.899 | 15.066 → 15.129 | +0.144 | 23.881 → 24.934 |
| Still | 1.523 → 0.902 | 15.412 → 15.051 | −0.086 | 28.077 → 26.356 |

The isolated empty velocity pass fell from 0.550 to 0.002 ms and improved in 288 of 288 pairs. Travel and fixed frame differences were small and their tails were worse. The aligned path gives a measurable image benefit over the four-tap version at rest. Its effect on frame time is inconclusive. These offscreen samples exclude input, presentation, audio mixing and the cost of the inspection UI.

The full flight passed 540 frames including camera cuts, pause, zoom, all three filter selections and the editor overlay. [check-package](check-package) matched 50 PNGs and two WAVs from the extracted macOS app to the standalone release. The 18-second recording has 540 H.264 frames and 48 kHz stereo. Frames 73, 238 and 422 scored 0.973, 0.987 and 0.980 SSIM relative to the native captures. The dynamic resolution, graphics settings and frame statistics specs passed on compiled, interpreted and Ruby Tungsten.

## Shared mesh residency

Tureal 0.54.0, Apple M3 Max, macOS OpenGL. [Constellation](demo/README.md#constellation) places a 196,608-triangle braid around the central mechanism and each of three independently moving moons. All four placements use one 1,023-page directory and a 10,174,068-byte geometry buffer. Press **F11** in Meridian or run `./build/meridian --constellation`.

- [x] Split the release profile into projected-error selection, page service and cut assembly. Track time in synchronous file reads and payload validation plus GPU writes.
- [x] Select an interchangeable block size from the real mesh sizes. Retain the root and larger payloads in aligned dedicated ranges. Keep the previous byte ceiling and make a restored slot start a fresh motion generation.
- [x] Replace recursive cut assembly, boxed slot lookup and per-frame mask allocation with [typed arrays](lib/cluster_residency.w). Preserve sibling order, least-recent eviction, first-slot tie breaking and complete fallback coverage.
- [x] Map the pooled buffer once during a burst of writes. Flush each validated range, preserve untouched geometry and unmap before drawing. Keep individual uploads available as a fallback and for testing.
- [x] Rank each branch by the maximum visible projected error across independently moving placements. Share the selected cut and page budget. Keep per-placement culling and current and previous transforms.

### Streaming costs

[tools/bench-geometry](tools/bench-geometry) runs the current release modes. The 0.53.0 comparison used a saved release executable with the same three stage timestamps. Four rounds reversed execution order on alternating runs. [Mesh flight](tests/mesh_flight.w) selects geometry at a 1920 × 1080 projection without drawing the frame. Cold means an empty GPU page pool. The directory has already loaded and the file may be cached by the OS. The median is the lower middle sample. Jump p95 pools all 80 updates of each jump and return.

| Slots | Buffer bytes | Cold ms | Hold ms | Turn ms | Jump p95 ms |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 63 | 5,144,040 → 3,366,144 | 14.185 → 1.534 | 0.024 → 0.002 | 0.027 → 0.003 | 0.040 → 0.002 |
| 383 | 11,595,816 → 10,174,068 | 23.938 → 5.388 | 0.154 → 0.007 | 0.423 → 0.065 | 1.388 → 0.196 |
| 767 | 18,646,056 → 15,576,804 | 29.287 → 5.957 | 0.160 → 0.008 | 0.388 → 0.066 | 0.283 → 0.010 |

All 15,408 updates matched on requested transfers including hits, total bytes including avoided reads, pending count, evictions, drawn clusters, triangles and resident payload. At 383 slots the cold write and validation interval fell from 18.921 ms using individual updates to 2.120 ms with mapping. The new hold cut took 0.002 ms versus 0.124 ms originally. The same route restored 14 pages and skipped 303,564 bytes. Reuse saved bandwidth but made little difference to time. With 767 slots the route did not revisit any evicted pages.

The separate [Eclipse test](tests/eclipse_bench.w) compared independent meshes, separate draws in one buffer and multi-draw over 576 offscreen frames. RGB matched across eight jitter positions and the pass triangle counts were identical. The multi-draw stream median and p95 changed from 0.245 and 0.871 ms to 0.043 and 0.098 ms. The full frame median changed from 6.889 to 6.492 ms and p95 from 19.957 to 19.588 ms. These single full-scene trials include scheduling noise. A 56.091 ms frame spent 40.889 ms in the main pass.

### Correctness

The first asynchronous implementation let small requests pass a larger one at the byte limit. This reordered the draw list and changed a camera-jump image. The worker now stops at the first over-budget page and queues retained hits in order. A separate language issue appeared when a `break` inside `Int.times` failed to stop a compiled loop at 32 jobs. The [queue](lib/mesh_pages.w) puts its bound directly in a while condition. The language issue remains open.

The [secondary placement test](tests/shared_mesh.w) matched the single-object renderer across 30 frames, including HDR, shadow, mirror, motion and display, with the main placement offscreen. Two copies moving inward produced 15,917 and 15,912 pixels of opposite motion. Hiding the right one removed every right-side vector. The [storage and traversal specs](spec/cluster_residency_spec.w) passed on compiled, interpreted and Ruby Tungsten. The original mesh, terrain, worker error and eviction checks passed.

The packaged Meridian check produced 101 PNGs and a validated GLB. The Constellation recording has 540 frames at 1920 × 1080 with 48 kHz stereo sound. Five decoded views measured 0.983–0.988 SSIM against independent captures. The game produced 50 PNGs and two WAVs matching both the standalone build and 0.53.0. This release has local Apple silicon checks only.

## Per-placement mesh detail

Tureal 0.55.0 extends [Constellation](demo/README.md#constellation) with twelve hanging strings of five individually turning brass cages. The same clock, three orbiting moons and 60 pendants share a 10,174,068-byte geometry pool. **F4** switches between four and 64 placements. **F3** selects shared or per-copy detail.

- [x] Profile the 0.54.0 renderer at three points along the flight. Check how much of the mesh reaches the sun, mirror and camera.
- [x] Keep one priority queue, one upload budget and one least-recently-used page directory. Store each placement's projected error at the corresponding entry in the bounded request order.
- [x] Choose a complete set of pages for each placement. Keep ancestors of needed branches even when projected errors increase lower in the tree. Reuse the parent if either child is missing.
- [x] Give each placement its own compact list of physical slots and bounds. Record a row index for lighting passes. Keep motion keyed to the node and its previous page revisions as hidden placements leave the list.
- [x] Test partial sibling arrivals, row compaction, opposite motion and unchanged transfer demand. Compare small ornament quality across four detail settings and expose the shared triangle count during playback.
- [x] Repeat the paired timing trials at four and 64 copies. Compare 24 images and the motion between consecutive frames with the shared-detail renderer.
- [x] Decode the full recording, compare five frames with independent captures and verify both packaged apps.

### Frame and triangle counts

The first four-copy [profile](tests/placement_bench.w) found the same 393,216 braid triangles selected in the wide and approach shots. At close range the sun still received about 451,400 triangles including the surrounding room. Selecting a second time by recomputing projections increased wide-shot mesh update time from 0.058 to 0.134 ms. Reusing the projections in a reverse walk through the accepted splits brought it down to 0.071 ms in the first comparison.

[tools/bench-placements](tools/bench-placements) runs a separate image check followed by three release trials on an Apple M3 Max, macOS OpenGL at 1920 × 1080. Each trial compares both modes in four blocks of 64 frames per camera segment. The first 16 frames of each block warm up the scene, leaving 96 timed frames per mode. The second trial reverses mode and scene order. The table gives the median of the three trial medians and of the three nearest-rank p95s. It includes frame completion with synchronous page service. Music, HUD, image readback and display synchronization are outside these timings.

| Copies | Shot | Median ms, shared → per copy | p95 ms, shared → per copy | Mean braid triangles before culling |
| ---: | --- | ---: | ---: | ---: |
| 4 | Wide | 7.042 → 6.945 | 24.981 → 18.235 | 393,216 → 347,232 |
| 4 | Approach | 6.901 → 6.922 | 23.399 → 18.183 | 393,216 → 238,666 |
| 4 | Close | 6.188 → 6.056 | 19.438 → 20.204 | 389,802 → 183,428 |
| 64 | Wide | 21.660 → 14.348 | 36.732 → 30.913 | 6,291,456 → 2,831,360 |
| 64 | Approach | 15.435 → 10.237 | 29.555 → 20.105 | 6,291,456 → 1,367,995 |
| 64 | Close | 14.782 → 9.940 | 24.456 → 14.053 | 6,236,842 → 1,077,861 |

The 64-copy wide shot spent an extra 0.197 ms updating mesh pages. The main pass went from 5,376,667 to 2,834,674 triangles, the sun from 6,366,436 to 2,906,340 and the mirror from 157,933 to 91,054. The per-copy median improved by 33–34% in these three shots. The p95 of two shots still exceeded 16.67 ms. Four copies showed little change in median and a slower close-up p95. Across all 4,608 updates, corresponding frames matched in shared cluster and triangle counts, requested bytes and pages including retained hits, remaining requests and resident bytes.

### Image quality

The [selector](lib/cluster_selection.w) keeps at least one owner for every accepted split. Smaller objects can keep additional resident detail using `detail_guard`. Run the benchmark executable with `--chimes --sweep` to compare 1, 1.4, 2 and 4. The 64-copy close-up at the most aggressive setting selected 619,058 triangles on the sampled frame. The demo uses 4, which selected 1,028,936. This reduced RGB root mean square difference from 7.501 to 3.298 and consecutive-frame difference error from 9.505 to 4.622. The shared renderer is a comparison image with the same page limit and camera motion. It is not a ground truth render.

| Shot | RGB RMSE on 0–255 values | Frame difference RMSE |
| --- | ---: | ---: |
| Wide | 2.211 | 2.913 |
| Approach | 3.284 | 4.650 |
| Close | 3.298 | 4.622 |

Each row covers eight consecutive temporal jitter positions after 16 warmup frames. The [placement test](tests/shared_mesh.w) separately disables pass culling to verify exact camera, shadow and mirror totals during partial uploads, visibility changes and mode switches. It also checks opposite motion for two placements and exact single-placement results for 30 frames including HDR and velocity. [Cluster](spec/cluster_spec.w) and [residency](spec/cluster_residency_spec.w) specs passed compiled, interpreted and Ruby Tungsten.

### Packaging checks

The [full flight](tests/constellation.w) checked coverage, at most 12 arrivals and 256 KiB of uploads per update through 540 frames, then returned to four copies, one and 64. The [Eclipse comparison](tests/eclipse_bench.w) kept matching pass counts across 576 frames and exact RGB over eight jitter positions. The extracted Meridian app produced the 18-second 1080p film with stereo audio at 48 kHz. Decoded frames 74, 146, 222, 325 and 476 measured 0.981–0.986 SSIM against the asynchronous test. The other scenes produced 101 PNGs and a validated GLB.

The [Tidelight check](check-package) compared 50 PNGs and two WAVs with the standalone build. All 52 also matched 0.54.0 byte for byte. Both apps use local ad hoc signatures for Apple silicon and require macOS 27 or later. These measurements cover one offscreen Mac configuration.

## Packed mesh indices

Tureal 0.56.0 adds an optional index cache for pooled TMG1 geometry. Press **F11** in Meridian, then **F9** to compare packed ranges, the original multi-draw and individual draws. **H** shows the separate API call counts and bytes written this frame. The [recording](demo/README.md#constellation) switches from page ranges to packed ranges at 11.9 seconds. The percentage on screen counts ranges removed, which differs from frame time saved.

- [x] Profile the 64-copy wide shot with synchronized pass boundaries and ordinary frames. Separate thread time, submission intervals and the final GPU wait.
- [x] Reuse ordered 32-bit indices for frequently repeated subsets of eight physical slots. Preserve pass culling, slot generations and the exact order of the motion-eligible subset. Keep the original paths available for color labels, oversize requests and comparisons.
- [x] Support activation on a warm scene and measure cold writes, reuse, buffer wraps and fallbacks. Hold references to rebased source indices for retained payloads.
- [x] Compare the actual GPU buffers with a tight budget. Verify appearance, shadows, reflections and motion through changes of visibility, page limit, grouping mode and camera angle.
- [x] Run four paired full flights, reversing the renderer order on alternate trials. Check per-frame scene work and page demand.
- [x] Verify the packaged demo, game and editor.

### What the profile found

[geometry_cost.w](tests/geometry_cost.w) uses two 128-frame traversals at 1920 × 1080 on an M3 Max, with 24 warmup frames each. The first traversal waits for GPU completion between passes, so the times include synchronization. Median sun time changed from 3.681 to 3.113 ms, camera color from 6.026 to 6.036 ms and velocity replay from 3.217 to 2.412 ms. In the second traversal, with only the normal offscreen wait at frame end, median render thread CPU time fell from 12.968 to 6.990 ms. Median final wait grew from 0.700 to 2.746 ms. The thread reaches the final wait earlier and GPU stalls remain visible.

Each [group](native/page_indices.h) uses an exact mask of selected slots and the newest revision in that mask. Every replacement or restoration gets a fresh revision greater than all prior revisions. A change to any selected slot therefore invalidates that group. Entries use a four-way table. New indices append into unused storage. Exhausting the reserve retires the backing store before the next append. An individual selection that cannot fit uses the original buffer. The [motion pass](native/motion.h) saves the ordered slot IDs at camera submission, before the next placement reuses the culling lists.

With a 16 MiB reserve, groups of 16 reduced the 540-frame flight to 635,645 ranges but wrote 1,598,630,496 bytes. Groups of eight submitted 1,105,982 ranges and wrote 460,240,584 bytes. The shorter groups retained more useful entries, reducing packed index traffic by 71% and wraps from 95 to 27. The selected configuration reserves 16 MiB of GPU memory on top of the 9.7 MiB geometry buffer. Cache metadata and rebased sources ended at 2,832,028 CPU bytes, excluding driver storage.

### Index and image verification

The [stress test](tests/index_flight.w) enables the cache after filling the mesh. Its 1 MiB reserve forced 1,533 wraps and 140 fallbacks. Four audited frames read both GPU buffers and compared 60,973,284 effective vertex indices. Over 48 paired frames, sun, mirror, motion, final display and demand matched in the selected configuration's verification run. Sixteen HDR channels differed by one representable half-float step. An earlier trial produced three display-channel differences of one 8-bit step. The uncached control matched exactly. The test requires exact geometry, shadow, reflection and velocity results and bounds rounding in the two color buffers.

### Full flight

[tools/bench-indices](tools/bench-indices) pairs four 540-frame release flights at 1080p, reversing the order every other trial. Both use per-placement detail at a quality margin of four. The timed blocks start with the first pose resident and use synchronous streaming with the same 12-page budget. They include frames through GPU completion and exclude the HUD, recording, music, readbacks and presentation. Each row pools 2,160 frames. Times use the lower median and nearest-rank p95.

| Submission | Median ms | p95 ms | Thread CPU median ms | Thread CPU p95 ms | Frames over 16.67 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Original multi-draw | 11.617 | 23.574 | 10.264 | 13.822 | 273 |
| Packed multi-draw | 9.436 | 19.118 | 6.596 | 8.202 | 183 |

Packing reduced median frame time by 18.8%, p95 by 18.9% and median thread CPU time by 35.7%. The final GPU wait rose from 1.486 to 2.846 ms. Across all 4,320 frames the two modes agreed on placed triangles, camera, sun and mirror triangles, moving submissions, page arrivals and pending count. Each packed flight reduced 5,695,163 page ranges to 1,105,982 ranges without a fallback. The 16 MiB reserve wrapped 27 times and received 460,240,584 bytes over the route. These are internal GPU buffer updates in addition to streamed mesh payloads.

The separate 540-frame asynchronous flight passed its page, byte and mode checks. [The Mac kit](README.md#assemble-the-constellation-demo) decoded all 540 packaged video frames. Five samples scored 0.981–0.986 SSIM against the corresponding independent captures. Meridian produced 101 PNGs and a validated GLB. Tidelight's 50 PNGs and two audio files matched both the standalone release and 0.55.0. Both local signatures and the SHA-256 checksum passed after ZIP extraction. The package targets Apple silicon, macOS 27 or later.

## Districts and object layouts

- [x] Profile single-tile terrain strokes on a campaign chart and on the same chart with 2,880 props. Measure scenery updates, frame times and CPU work.
- [x] Update changed placements in place. Check picking, detail selection, lighting and animated parts against a full rebuild.
- [x] Let authors lay out multiple objects with a live preview and one undo step. Test occupied cells, custom models, save and playtest.
- [x] Measure selected object transforms with history and recovery enabled. Update cached transforms for translation, yaw and scale and compare against full rebuilds.
- [x] Show the tools in a running demo, repeat paired timings and verify the packaged game and editor.

### Editing cost

The first release profile measured 0.060 ms for a full scenery sync with 23 objects and 3.056 ms with 2,880. A single tile in that dense district took 4.348 ms before drawing. A selected mill transform took 12.838 ms before drawing with undo and recovery. One isolated chart encode took 1.904 ms. These are medians from the initial runs, separate from the paired trials below.

`Node.replace_instance` changes one local matrix and retains the batch's ordered placement list, pivot and detail history. A scale change forces detail selection at the next prepare. The editor tracks each cell's prop, group offset and last ground height. It invalidates both old and new static caster bounds and moves an animated windmill's sails along with its tower. Changes to batch membership, including newly discovered objects, still rebuild the ordered list. An immutable transform can record the previous chart directly for undo. This saves a second encode to decide whether the value changed.

[tools/bench-district](tools/bench-district) ran three release trials at 1440 × 900 on the M3 Max with offscreen OpenGL. Both paths include drawing, HUD and GPU completion. The 80 × 72 Glass Strait chart has a level strip for 16 consecutive height edits. Two independent players stay at the same animation time and alternate which renders first on successive rounds. Painting measures one sample inside an active stroke, excluding the history snapshot, release and recovery. The transform trials alternate whole runs with a selected mill, including history and atomic recovery writes. Verification reads are outside the timer. Both paths use the new history code. Times are in milliseconds, pooled by workload.

| Action | Update | Frames | Edit median | Frame median | Frame p95 | Over 16.67 ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Paint among 23 | Full | 288 | 0.739 | 8.555 | 27.862 | 34 |
| Paint among 23 | Local | 288 | 0.655 | 8.790 | 13.523 | 5 |
| Paint among 2,880 | Full | 288 | 5.438 | 14.730 | 19.572 | 54 |
| Paint among 2,880 | Local | 288 | 0.664 | 9.966 | 14.635 | 8 |
| Transform among 2,880 | Full | 90 | 11.208 | 20.124 | 26.223 | 84 |
| Transform among 2,880 | Local | 90 | 4.889 | 13.437 | 17.259 | 5 |

Dense median frames fell by 32.3% for painting and 33.2% for transforms. On the smaller chart the median frame rose by 0.235 ms. Long frames varied across trials. No object stood on the small chart's edited strip. The dense strip changed 144 placements over the three trials, compared with 829,440 rewrites on the full path.

Two additional runs set `TUREAL_WINDOWED_CAPTURE=1` for the [release benchmark](tests/district_bench.w). This uses the hidden macOS window and its 60 Hz pacing loop. Excluding the first sample of each stroke after history work left 180 frames per case. On the dense scene median thread CPU fell from 11.387 to 7.275 ms and median edit time from 4.735 to 0.550 ms. The median frame stayed at 16.65 ms in both cases. The p95 fell from 17.001 to 16.794 ms. On the small scene median thread CPU fell from 5.719 to 5.567 ms and p95 frame time from 18.003 to 17.728 ms. Physical display timing and input latency remain unmeasured.

### Regatta

[Regatta](demo/REGATTA.txt) uses the real object and terrain tools. Two editor instances matched on 29 rendered samples through row, grid and ring previews, placement, ridge elevation and the night transition. The nine-cell ridge stroke moved five props. Full synchronization wrote 405 placements and local synchronization wrote five. Four undos recovered Windward exactly. Four redos restored the playable chart, which passed the 19-order route and exported with a verified solution.

The [dense comparison](tests/district_check.w) matched 44 paired frames and 704 picks. [The editor test](tests/layout.w) exercised preview cancellation, a separate OBJ import, reload, visibility and victory. The Glass Strait and Night Market routes matched the full renderer across 183 orders. Layout, object, shape, session and detail specs passed under the compiler, interpreter and Ruby implementation.

The [0.57.0 kit](README.md#assemble-the-regatta-demo) targets Apple silicon and macOS 27. Tidelight matched 52 standalone PNGs and both audio files. The object palette was the only change to an existing 0.56.0 capture. Meridian's 101 PNGs and GLB matched the previous version byte for byte. The packaged Tidelight recording decoded all 540 frames with 18 seconds of stereo audio. Five independent samples scored 0.954–0.973 SSIM. Both ad hoc signatures, the launcher syntax, the chart and solution bytes, the recording and the ZIP checksum passed after extraction.

## Gamepad and Linux playthroughs

- [x] Add native gamepad polling, analog dead zones, button edges, directional repeat and hot-plug handling to Tureal.
- [x] Integrate tile selection, pointer movement, camera control, menus, planning, replay and editor gestures into the Tidelight frame loop.
- [x] Exercise campaign routes and drag editing with scripted gamepad samples and compare the existing captures.
- [x] Add a [guided gamepad tour](game/helm_flight.w) of course planning, survey, row placement, undo, redo and playtesting.
- [x] Build and check the release game on macOS and both Linux targets. Separate simulated input coverage from physical device testing.

Tureal 0.58.1. [Gamepad](lib/gamepad.w) handles the device and button state. [Helm](game/helm.w) maps that input onto the chart, buttons and camera. A test caught a D-pad jump from Graphics straight past Save and a second one from Save into another row. Focus now prefers buttons whose bounds intersect the direction of travel. The guide uses the controller's undo key. Changing devices, losing focus or taking over with the mouse cancels a held editor stroke.

The [frame driver](tests/gamepad.w) completed the thirteen expeditions on the Mac in 711 orders over 3,078 rendered frames. It supplies normalized controller samples, skips travel time between orders and checks the saved solution at each victory. Tests also covered replay, audio and graphics settings, save and restore, planning, tool selection, layout placement, disconnect during a drag, undo, redo, terrain cancellation and playtesting. The [input spec](spec/gamepad_spec.w) and the campaign, session, object, layout, shape, chart row and material specs passed on compiled Tungsten, interpreted Tungsten and Ruby.

The Apple silicon Mac build matched 51 existing PNGs and two WAV files. Meridian matched all 101 PNGs and the 912,156-triangle GLB from 0.57.0. The packaged and standalone games produced byte-identical 540-frame Helm recordings with the same cooked texture set. The comparison with source textures averaged 0.9932 SSIM across the 540 frames, with identical decoded audio. After extracting the [Helm demo kit](README.md#assemble-the-helm-demo), both ad hoc signatures, the shell launchers, two videos, measurement summaries and archive checksum passed verification.

Both extracted Linux archives ran under Xvfb and Mesa. The checks covered the lagoon, water and object editor, camera coverage, navigation, planner, menus, settings, save and restore and the Stillwater victory, replay, recovery, undo, redo and playtest. Ubuntu 24.04 ARM64 used llvmpipe. Ubuntu 22.04 x86-64 used CPU emulation and a native ARM64 renderer via virgl. Both used the isolated Tungsten toolchain with Linux GC roots. These checks leave physical gamepads, physical Linux GPUs, Steam Deck and Steam installation unverified.

## Editor snapshots

- [x] Measure undo, recovery encoding and the atomic file operation separately.
- [x] Reuse unchanged grid and object rows. Test against uncached serialization across material, playback, object and terrain changes.
- [x] Compare release builds on the same machine over alternating trials and verify the final frames.

Four alternating release trials using [bench-history](tools/bench-history) on the M3 Max at 1440 × 900 with the build VM stopped. The prior build is the 0.58.0 controller candidate. All times are milliseconds. Each of the first five rows has 400 samples per build. The two rendered rows each have 120. They include scenery updates, history and recovery. The frame ends after GPU completion.

| Work | Prior median | 0.58.1 median | Prior p95 | 0.58.1 p95 |
| --- | ---: | ---: | ---: | ---: |
| 24 objects, both snapshots and disk | 0.832 | 0.303 | 1.003 | 0.427 |
| 2,880 objects, transform and undo snapshot | 1.005 | 0.293 | 1.283 | 0.350 |
| Recovery encoding | 1.004 | 0.297 | 1.288 | 0.323 |
| Atomic write | 0.413 | 0.296 | 0.654 | 0.455 |
| 2,880 objects, both snapshots and disk | 2.449 | 0.888 | 6.106 | 1.095 |
| Complete edit | 2.591 | 1.151 | 4.991 | 1.399 |
| Complete frame | 7.598 | 5.939 | 10.835 | 8.295 |

The editor retains complete undo and recovery strings. It compares both grid layers and the row width, then reuses records for unchanged immutable placements while cell order and material IDs agree. File writes use the same atomic operation. Timing variation in that operation cannot be attributed to the cache. The [row spec](spec/chart_rows_spec.w) checks cached and ordinary chart bytes. The [district check](tests/district_check.w) matched 44 paired frames and 704 picks.

The [200-frame trace](tests/nudge_bench.w) with the VM stopped had a 6.757 ms median, 9.423 ms p95, 9.967 ms maximum and one collection. During concurrent Linux work, 17 of 200 frames exceeded 16.67 ms. None coincided with a collection. The slowest took 45.33 ms, including 36.79 ms of elapsed editing time and 1.95 ms of edit thread CPU time. The trace cannot separate scheduler delay and file waits inside that interval. Measurements are offscreen and exclude display latency.

## Imported layout previews

[bench-layout](tools/bench-layout) compares two authored versions of a static model and checks the zoom transition in both directions. Its default fixture splits the cutter's faces three times to get 33,024 triangles and assigns the original 516-triangle asset below 48 pixels per tile. Generating the original cutter still reproduces the shipped OBJ byte for byte. This tests the existing detail selector with a supplied pair. Ordinary imports still use the source mesh until an alternate is explicitly configured.

Each row uses 12 timed frames per view after four warm-ups, alternating order on the same offscreen Mac. Triangle counts include the rest of the camera view. SSIM compares one matching screenshot per pair.

| Copies | Full triangles | Alternate triangles | Full median ms | Alternate median ms | SSIM |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 16 | 528,922 | 8,794 | 2.229 | 1.844 | 0.999995 |
| 64 | 2,114,074 | 33,562 | 4.175 | 1.908 | 0.999965 |
| 256 | 8,454,682 | 132,634 | 12.247 | 2.202 | 0.999872 |

At 256 copies, preview construction took 0.122 ms with the full mesh and 0.145 ms with the alternate. The final GPU wait fell from 11.048 to 0.709 ms. Both previews left placement, pick and static lighting data untouched. The synthetic subdivision preserves shape, so these scores do not predict the fidelity of a simplified third-party model.

Passing both OBJ files explicitly reproduced all three submission counts and SSIM values. A control using [one static glTF](tests/factors.gltf) for both levels produced identical frame pairs at all three densities.

## Imported mesh detail in the chart editor

- [x] Persist per-model detail levels through edits, drafts, playtests and chart transfers.
- [x] Share loaded alternates across placements, brush previews and grid layouts. Add editor controls and exercise them on the GPU.
- [x] Profile the saved assignments, test discovery and produce the Flotilla video, chart and Mac kit.

Flotilla 0.59.0 uses an original 10,084-triangle cutter with curved sails, rails, rigging and a life ring. Its distant mesh has 516 triangles. The 21 imported boats have different sizes and share a 112 px cutoff. In the recorded wide view, switching to automatic detail reduced camera submissions from 364,384 to 163,456 triangles. These totals include the island. The model levels use shared source coordinates and separate resident GPU slots. Streaming and simplifying arbitrary meshes remain separate work.

[The native test](tests/flotilla.w) edits levels, tries a skinned alternate, releases unused slots, checks picking and previews, then exports the chart. It plays the 19-order route from a fresh library with a mid-voyage save and restore, watches the transferred solution and rejects an incomplete project. The packaged game matched 54 reference captures and both audio files. These checks used ad hoc macOS 27 builds on Apple silicon.

### Imported preview measurements

[The layout test](tools/bench-layout) now reloads its saved chart in both runs. It compares the F4 settings at a 48 px cutoff. Release builds on an M3 Max rendered 1440 × 900 offscreen with four warmups and 12 samples per configuration. Frame times include GPU completion. SSIM compares the full images, including the editor and background.

| Primary | Copies | Full median ms | Automatic median ms | Full camera triangles | Automatic triangles | SSIM |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Flagship | 16 | 1.803 | 1.685 | 161,882 | 8,794 | 0.999467 |
| Flagship | 64 | 2.260 | 1.845 | 645,914 | 33,562 | 0.997981 |
| Flagship | 256 | 5.067 | 1.939 | 2,582,042 | 132,634 | 0.992236 |
| Subdivision | 256 | 11.758 | 1.772 | 8,454,682 | 132,634 | 0.999872 |

At 256 flagships the median GPU wait fell from 3.844 ms to 0.732 ms while preview construction took 0.116 and 0.119 ms. The distant cutter omits small fittings and changes the sail curvature. Inspect the captures when choosing a cutoff for another asset. The identical-file glTF control produced SSIM 1.0 at all three densities.

### Discovery in dense groups

Before the change, discovering 591 placements across 77 orders triggered 25,015 placement writes. A moving frontier now inserts visible objects in their original chart order. The renderer shifts the affected batch's matrix suffix and keeps placement indices, mesh choices and windmill rotors aligned. Casters with unchanged world bounds retain their cached lighting.

[The discovery benchmark](tools/bench-discovery) alternates incremental and full scenery updates. Each of three paired Glass Strait runs completed 122 orders with 2,880 props at 1280 × 800. The comparisons checked ordered cell lists and camera and shadow triangle counts every order, plus object picking and seven exact image pairs per run. This table covers drawing-thread CPU time inside `Scenery.sync` only. Counts are per route.

| Orders | Path | Placement writes | Median ms | p95 ms |
| --- | --- | ---: | ---: | ---: |
| 77 with discoveries | Full rebuild | 25,015 | 0.5337 | 0.7638 |
| 77 with discoveries | Incremental | 591 | 0.0675 | 0.1549 |
| 45 other | Full rebuild | 17,245 | 0.5865 | 0.7669 |
| 45 other | Incremental | 2 | 0.0041 | 0.0083 |

The placement counter tracks transforms written by the scene layer. Inserting at the front of a large batch still moves later matrices and updates their indices. Rendering, route finding, display pacing and input latency are outside this timer.

## Automatic detail generation

- [x] Reuse the streaming cooker's geometry checks and add attribute-aware quadric reduction for imported models.
- [x] Generate portable OBJ and GLB alternatives with original materials and verify them in the editor, game and asset library.
- [x] Compare automatically reduced models with original models and authored alternates on the GPU. Update the playable demonstration.

Shipwright 0.60.0 adds a generated mesh between the original flagship and its hand-built distant cutter. At the fixed comparison view all 21 placements switch from 2,522 to 10,084 triangles each. The recorded camera pass submitted about 116,300 triangles with automatic selection and 275,100 at full detail. These numbers include the island and other moving scenery. The film's 30 fps is the recording rate.

[MeshReduction](lib/mesh_reduction.w) accumulates area-weighted plane quadrics. It chooses one endpoint for each collapse to keep the original attributes. The [shared edge checks](lib/edge_reducer.w) test the local topology and winding. The importer also checks primary UV orientation. OBJ patches separate opposite sail faces, creases and material changes. glTF primitives retain their materials, vertex formats, transforms and embedded images. Textures can dominate the resulting file size. The bottle fell from 8,966,700 to 8,865,420 bytes despite reducing the mesh by 75%.

### Release profiles on Apple M3 Max

Sampling the first eight seconds of the MetalRoughSpheres conversion at 2 ms intervals showed frequent dynamic dispatch and garbage collection while building and ranking edge candidates. The second implementation uses arrays indexed by vertex for flags and remapping, allocates incident lists only for live vertices, reuses unchanged faces and avoids nested block calls in the inner loops. Each process converted 501,776 triangles into 125,444, published into an empty library and read the asset back. Comparing the GLBs byte for byte gave identical results across all four runs.

| Order | Original seconds | Optimized seconds | Original peak MiB | Optimized peak MiB |
| --- | ---: | ---: | ---: | ---: |
| Optimized first | 12.72 | 10.43 | 579 | 567 |
| Original first | 12.65 | 10.45 | 604 | 560 |

The [layout test](tools/bench-layout) alternates which setting draws first. Both sessions reload the saved assignment. At 1440 × 900 offscreen, with 256 preview placements, each row compares 12 timed frames after four warm-ups. The table shows the lower median with GPU completion included. SSIM measures similarity across the entire frame, including the unchanged background. Compare individual silhouettes in the PNG pairs too.

| Source and alternate | Full camera triangles | Alternate camera triangles | Full ms | Alternate ms | SSIM |
| --- | ---: | ---: | ---: | ---: | ---: |
| Flagship, generated 25% | 2,582,042 | 646,170 | 4.664 | 2.265 | 0.999431 |
| Flagship, authored cutter | 2,582,042 | 132,634 | 4.642 | 1.704 | 0.992236 |
| WaterBottle, generated 25% | 1,155,098 | 289,306 | 2.295 | 1.903 | 0.990124 |

The advantage shrank with fewer placements. At 16 bottles the generated run took 1.617 ms versus 1.573 ms at full detail. Across three new libraries the median conversion time including process startup and verification was 376 ms for the flagship and 131 ms for the bottle. The external test models are local fixtures and are excluded from the demo kit.

[The native editor check](tests/shipwright.w) renders during generation, applies the draft, verifies actual loaded triangle counts, exercises undo and redo, ignores a late result after the panel closes, zooms through all three levels and replays a transferred winning route. The editor keeps the full and alternate models resident. Generation supports static geometry and is independent of the streamed cluster path. The recorded build uses ad hoc signatures on Apple silicon macOS 27. Physical input, other GPUs, cross-platform packaging for this version and Steam distribution still need verification.

## Texture sharing across model levels

- [x] Profile a full glTF and two generated meshes with driver-reported texture storage and GPU completion.
- [x] Reuse resident textures across compatible models without decoding them again. Verify eviction order, replacements, editor history and unchanged pixels.
- [x] Add a playable textured scene and show measured map storage in the detail editor and demo.
- [x] Compare release timings and verify the extracted Mac package and portable solution.

### Skylark measurements

The [release benchmark](tools/bench-maps) loads the original mesh and two generated levels on an Apple M3 Max. Each run releases all three slots between samples. Two runs per mode in private, shared, shared, private order discard one warmup each, leaving ten measured sets per mode. The timer includes GPU completion. The driver queries for texture IDs and sizes happen after each timer stops. Each time column is a separate median.

| Model | Mode | Original ms | Middle ms | Far ms | All three ms | Unique maps | Texture MiB |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Skylark | Private | 14.074 | 14.029 | 13.979 | 42.106 | 12 | 24 |
| Skylark | Shared | 14.234 | 0.864 | 0.677 | 15.792 | 4 | 8 |
| WaterBottle | Private | 227.309 | 227.124 | 227.401 | 681.876 | 18 | 168 |
| WaterBottle | Shared | 229.339 | 6.329 | 5.791 | 241.463 | 6 | 56 |

The first load pays for the image decode and upload plus a content fingerprint. The [scene registry](lib/resident_maps.w) lets compatible alternates stage geometry without the images and borrow the resident textures. The final owner frees them. Materials can vary in tint and factors. Missing support for a layout or temporary storage falls back to loading the full model. The files retain their images for portability. The byte counts cover the textures visible to GL and exclude allocator overhead, geometry and CPU memory. These are loading tests on one machine. The external WaterBottle fixture is excluded from the game and demo.

The [pixel test](tests/resident_maps.w) matched all eight views per pair with a tinted glTF, Skylark, WaterBottle, AlphaBlendModeTest and NormalTangentMirrorTest. It also exercised a failed replacement, changed image bytes, mip isolation, slot reuse and release in different orders. The curved envelope exposed shrinkage under aggressive simplification. A plane-distance limit now retains 4,112 triangles in the far mesh, up from 3,542. Its width stays within 0.002 of the original 1.819 units. The middle mesh has 9,054 triangles against 18,108 up close.

The [fourteenth expedition](assets/levels/crown.isle) and [flight](game/skylark.w) share the same chart. The [campaign check](tests/skylark.w) won in 30 orders on day seven, transferred a mid-route save and replay to an empty profile, and exported a winning editor playtest with its models. The controller driver completed 741 orders over 3,248 simulated frames across fourteen expeditions. Seven focused specs passed on compiled, interpreted and Ruby Tungsten. The extracted Mac game matched the standalone binary on 57 PNGs and two WAVs. The demo archive passed signature, checksum, video decode, portable chart and editor checks on fresh and populated profiles. The Mac builds use ad hoc signatures.

The [compressed-texture check](tests/compression.w) also verified that a Basis GLB can share all 12 mip levels. A decoded copy received separate texture IDs, and releasing the first model preserved the other models’ chains. The two external lamp fixtures passed channel comparisons, library transfer and editor playtest.

### Time to open Crown Inlet

The [campaign benchmark](tools/bench-embark) used the extracted Mac kit’s cooked assets at 1440 × 900. Each release process started with an empty player library. Half opened Crown directly and half opened it through the atlas. Each switched to Lantern Bay before returning through the atlas. The order of the four combinations reversed on each trial. Both paths checked actual GPU storage. The Linux software renderer tests were running on the same host.

| First playable frame | Samples per mode | Private median ms | Shared median ms |
| --- | ---: | ---: | ---: |
| Select in the atlas | 8 | 93.110 | 64.420 |
| Return from Lantern Bay | 16 | 83.836 | 56.410 |
| Open directly, including game initialization | 8 | 211.814 | 182.889 |

Each timer ends when the GPU completes the first frame. The direct launch begins after window creation. The other paths start at chart selection after rendering the atlas. These offscreen tests exclude audio hardware, operating system launch and presentation. Texture sharing removed about 29 ms from the median first visit. Most of the remaining delay after atlas selection came from the synchronous chart and scenery change, which took 55.664 ms at the median.

### Skylark frame profile

The [flight benchmark](tools/bench-skylark) replays 540 frames at 1440 × 900 with two simulation ticks per frame. It waits for the GPU and excludes audio output, encoding, readback and display presentation. The first trace showed a spike when the comparison reloaded all three models together. The flight now keeps the original texture donor and changes one alternate per rendered frame. Reversing the switch works with the clock paused. This comparison runs only in the demo. Normal play uses sharing throughout.

Four release flights per build alternated run order on the same M3 Max. Linux builds and software renderer tests were also running on the host during the comparison. Each switch measurement takes the longer of the two frames, then the median of those peaks across the four runs. Frame percentiles include the first draw and both transitions.

| Measurement | Reload all three | Keep primary |
| --- | ---: | ---: |
| Switch to private, peak ms | 50.060 | 17.994 |
| Switch to shared, peak ms | 22.683 | 4.458 |
| Full flight median ms | 5.111 | 5.079 |
| Full flight p95 ms | 6.469 | 6.411 |
| Frames over 16.67 ms out of 2,160 | 12 | 12 |
| Frames over 33.33 ms out of 2,160 | 8 | 4 |

The remaining four frames over 33.33 ms were the first draws, with a 47.130 ms median. Scene creation took another 196.621 ms at the median. Both steps still block startup. The comparison now misses a 60 Hz budget twice when loading private textures. The [demo](demo/SKYLARK.txt) includes both sets of raw timings and the independent three-model benchmark.

### Linux verification for Crown Inlet

- [x] Add the independent player and editor captures, shared texture comparisons, save transfer, replay and portable solution to the Linux package checks.
- [x] Verify both extracted archives on Linux with Mesa and Xvfb.

The 0.61.0 Linux archives passed the [extracted game checks](tools/linux-check) on Ubuntu 24.04 ARM64 and emulated Ubuntu 22.04 x86-64. Both used Mesa software rendering under Xvfb. Both showed the same 4, 8, 12, 8, 4 sequence of unique textures while changing the two alternate meshes. The full levels and shader directories matched the Mac game byte for byte. All three release archive checksums passed. These tests leave physical GPU timing, audio hardware, controllers, Steam runtime integration and Steam Deck compatibility open.

## Shader loading and chart transitions

- [x] Trace the initial program builds, first map transition and warm revisit. Separate stage compilation from linking.
- [x] Reuse compiled GLSL stages within the active graphics context and reduce unnecessary work in the volume capture variants.
- [x] Check rollback, eviction, independent uniforms and rendering across shadows, lighting, temporal AA and editor reloads.
- [x] Compare first and repeated chart loads against 0.61.0 and verify the Mac game and demo archives.

In a release trace on an Apple M3 Max, scene initialization took 89 ms. The depth, terrain and ocean programs were ready at 8, 58 and 71 ms respectively. Compiling the same world vertex program several times wasted about 1.4 ms per repeat. Even the terrain fragment used only to record a surface for indirect light took about 6 ms to compile. The first balloon load took 15 ms and installing the cloth programs took another 26 ms. The driver exposed zero program binary formats.

[Material linking](native/shader_stages.h) now keeps the 16 most recently used vertex and 16 fragment stages in the graphics context. Keys compare every source byte after expansion. The maximum retained text is 2 MiB, excluding driver allocations. A longer source compiles for one link. Programs detach their stages after linking, so a cache eviction cannot change an existing material. Screen passes using the default raylib vertex shader bypass the cache. The two surface capture programs exclude camera lighting, sky and reflections.

[Campaign benchmark](tools/bench-embark), release, 1440 × 900 offscreen on that Mac. Each trial started a process with an empty player library and the corresponding release's packaged assets. Both builds used shared textures. The order alternated over eight trials per route. Medians include GPU completion and exclude window creation, display presentation and playback. Filesystem and driver caches stayed warm between processes.

| Elapsed time in ms | 0.61.0 | 0.62.0 | Samples per build |
| --- | ---: | ---: | ---: |
| App setup on shortcut route | 88.462 | 66.453 | 8 |
| Setup through first Crown Inlet frame | 178.399 | 143.904 | 8 |
| Atlas choice through first frame | 62.853 | 54.182 | 8 |
| Revisit through first frame | 55.419 | 40.092 | 16 |

Each new process made 16 successful material links across both visits with 14 stage compilations, 18 hits, no evictions and 164,595 bytes of retained source. The [stage lifetime test](tests/shader_stages.w) covers failed compile and link, independent uniforms, oversized sources, recency, eviction, manual clearing and context teardown.

Both Mac apps passed signature checks. The packaged game matched 59 reference images and two WAVs byte for byte. Of the previous version's 57 images, 54 matched exactly. Surface, report and playtest differed at two, one and one pixels respectively, each by one 8-bit level in one or two channels. The separate surface tests matched color, lighting data and ray hits. The Meridian checks covered reflections, GI convergence, mesh cuts, multi-draw, animated cloth, motion vectors, temporal reconstruction and a GLB export with 912,156 placed triangles.

## Procedural textures

- [x] Run single-pass mainImage shaders into a scene texture with four PNG inputs, animation, mipmaps and export.
- [x] Add editor preview, playback, reload, baking, undo and portable chart coverage.
- [x] Show the animated material on the Crown Inlet models in a playable and recorded study.
- [x] Check the extracted Linux builds on ARM64 and x86-64.

Both Linux targets passed 13 checks each in containers with Mesa and a virtual display. These included shader reload, portable solution replay, campaign editing and launching the extracted package. The archives contained the original levels and the same shaders as the Mac kit. The x86-64 run used emulation. Physical GPU and Steam Deck testing remain open.

[Loom](game/loom.w) replaces the base color of sixteen balloons with one animated 1024 × 1024 map. One pass writes the texture for all three model levels. The [pattern test](tests/pattern.w) checks orientation, alpha, discard, input channels, pointer, clock, resize, overlapping slots, mips and export. The [editor test](tests/loom.w) exercises a broken shader reload and transfers a still print to one placement. It checks undo and redo, completes the playtest, exports the solution and replays it in an empty profile without the shader source. Switching fabric while paused clears stale temporal data. The hidden-overlay comparison now restores the exact original frame.

[Flight benchmark](tools/bench-loom) on the same Mac with staged assets. Four alternating flights per mode, 540 frames each at 1440 × 900. The same program allocated the texture before timing both modes. The original run used the GLB image throughout. The live run generated the moving fabric every frame after the first. Each frame includes two simulation updates, drawing and a GPU wait. No presentation, HUD, readback, encoding or sound output.

| Fabric | Median ms | p95 ms | Maximum ms | Frames over 16.67 ms |
| --- | ---: | ---: | ---: | ---: |
| Original | 5.268 | 6.908 | 45.746 | 4 / 2,160 |
| Animated | 5.333 | 6.902 | 41.093 | 4 / 2,160 |

The four slow frames in each mode were first draws. The medians differ by 0.065 ms on this host. These measurements do not set a display frame rate or a minimum machine specification.

## Disposable build directory

- [x] Preserve the current demo, packaged players, exported solution, benchmark logs and checksums outside the build tree.
- [x] Move the checksum-verified Basis, raylib and optional test inputs to a separate, renewable download cache.
- [x] Rebuild Tidelight and Meridian in an empty build tree with the checkout compiler. Verify regenerated terrain and Orrery pages against the previous bytes.
- [x] Run the import, compression, shader, editor, terrain, replay and restoration checks. Verify the packaged Mac apps and reconstruct the kit using saved release inputs.
- [x] Remove superseded packages, test outputs and the obsolete private compiler tree.
- [x] Verify that cleaning the new scratch tree leaves the standalone game, editor and release checksums intact.

The Linux object build now starts with a fresh compiler snapshot cache for each target. Earlier compilations in a shared cache had changed three objects. Repeating the build with isolated caches matched all ten objects per target byte for byte.

After [clean](clean) removed the rebuilt tree, [check-release](check-release) verified all six SHA-256 checksums and both Mac signatures. In a fresh player profile, the extracted app reproduced the editor capture and baked PNG exactly and rendered the exported chart. The check left `build/` absent.

## Beacon

- [x] Profile 1080p Rift streaming, directional shadows, reflections, camera, air, temporal resolve and display.
- [x] Reuse terrain traversal storage and verify the cuts and timing on the same camera path.
- [x] Integrate shadowed point and spot lights through the air using the scene light grid.
- [x] Add an interactive Meridian flight and record a comparison with the same camera.
- [x] Verify the extracted Mac demo, preserve measurements and remove build scratch.

Release builds on an Apple M3 Max, offscreen at 1920 × 1080. The initial Rift pass profile over 180 Alpenglow samples measured median times of 1.13 ms streaming, 2.10 ms for sun shadows, 1.15 ms for reflections, 1.36 ms for the camera, 1.54 ms for fog and contact shading, 0.68 ms for the temporal pass and 0.91 ms for display. These intervals use extra GPU waits. The whole-frame trials below keep CPU and GPU work overlapped until frame completion. They exclude display presentation, audio, readback and encoding.

### Terrain

The selector decodes bounds once per internal page and reuses a typed heap, request order, rectangles and refinement flags. Only admitted uploads create request records. Four paired Rift trials alternated the original and updated selector before the lighting changes. Each trial covered 360 frames. Drawn page counts, uploads, pending requests, cumulative evictions and triangle counts for the sun, reflected view and main camera agreed at every position.

| Range of trial medians in ms | Original | Reused storage |
| --- | ---: | ---: |
| Selection alone | 0.483–0.577 | 0.005–0.009 |
| Streaming including selection | 0.640–1.252 | 0.129–0.228 |
| Complete frame | 5.055–6.690 | 4.548–4.964 |

The terrain draw order now follows the quadtree. Previously, recycled buffer positions could change depth ties between adjacent page skirts. Independent meshes and pooled pages produced identical settled pixels with grouped trees. The 64-frame test also checked uploads, missing pages, all three triangle counts and motion across camera changes.

### Lighting

Beacon uses 192 × 108 × 64 camera cells at 1080p. Each cell integrates two intervals and tests narrow spotlights across each interval. The renderer accumulates premultiplied radiance and opacity, looks up the field at the visible depth and applies temporal reconstruction. The wider option uses 120 × 68 × 64 cells. This is single scattering in a height-dependent medium. Thin beams, shadow boundaries and very bright emitters can show the cell spacing.

The moving spotlights use the same cached radial shadows as stationary lamps. On the bridge, only the static terrain and tree selection changes the directional shadow. An opt-in scene revision identifies the current set of casters. Changing the sun, projection, resolution or scene owning the map forces a fresh pass. Callers must update the revision whenever caster geometry, transforms, visibility or opacity changes. General animated scenes leave it unset.

Two flights per mode ran in opposite orders from the same pose. Each mode had 96 separately fenced fog and contact samples and 192 whole frames. The full grid reused the sun map on 146 of 192 timed frames.

| Lighting | Air median ms | Frame median ms | Frame p95 ms |
| --- | ---: | ---: | ---: |
| Original directional march | 2.786 | 5.082 | 8.352 |
| Grid, sun only | 2.569 | 4.765 | 9.794 |
| Grid, 13 lamps, redraw sun every frame | 2.797 | 6.788 | 13.738 |
| Grid, 13 lamps, reuse sun | 3.153 | 5.200 | 9.232 |
| Wider grid, 13 lamps, reuse sun | 2.830 | 5.028 | 9.700 |

Under constant density, the grid differed from the directional march by a mean 0.055 of one 8-bit RGB level. A light behind the receiver made zero difference. The stationary and moving representations of one point source matched exactly. An off-camera blocker fully extinguished the test beam. The other GPU checks include forced shadow refresh, another scene overwriting the map, 67% rendering, native restoration and switching back to daylight. Measurements cover one machine and vary with host load.

## Multiple scattering in Beacon

- [x] Profile the previous Beacon release at 1920 × 1080.
- [x] Measure depth culling, remove the slower versions and reuse settled paused frames.
- [x] Transport light through the air across camera rays and check blocking and convergence.
- [x] Compare scattering orders in the flight, capture and recording.
- [x] Test the Mac kit and editor after clearing build output.

At 7.6 seconds the film isolates light scattered at least twice, displayed at six times the normal exposure. At 13 seconds a wipe compares one and three orders at identical exposure. All four spotlights and nine stationary lamps keep their aim and intensity through the wipe. In the interactive demo, pause with Space and use Tab to cycle views. Y changes the number of orders and O switches between heavy and light mist.

### How the light travels

The renderer computes both the phase-weighted light reaching the camera and the angular mean of the first scattering event. The latter uses the spare full-resolution scan buffer until the direct-light scan begins. A smaller grid combines two depth layers and a filtered 3 × 3 footprint. It carries a radiance source and extinction per metre. Samples behind the nearest visible surface contribute no energy. Each later order gathers light from both radial directions and four transverse directions. Their orientation changes between depth layers to reduce streaks around small lamps.

Each step adds the original source to 90% of the transported radiance from the previous step. The final pass subtracts the original source and integrates the remainder along the camera ray. This adds higher orders exactly once while leaving the single-scatter opacity intact. The demonstration uses three orders. The engine supports one through six.

At 1080p the 192 × 108 × 64 direct grid uses two RGBA16F textures. Three additional 64 × 36 × 32 textures cost 1.69 MiB in total. The maximum extra allocation is 2.64 MiB at 80 × 45 × 32. These figures exclude driver overhead and any idle resize reserve.

This is a camera-relative approximation. Rays stop at the grid boundary and use visible depth for blockers. Hidden fog outside the camera volume cannot return light. Thin objects can disappear between cells, and coarse silhouettes are visible in the isolated view. Later orders assume isotropic redistribution. Surface global illumination runs separately.

### Timings on Apple M3 Max

Five release runs at 1920 × 1080 offscreen, with dense mist and the same moving camera. Each run traversed the modes in both orders. Each mode recorded 96 separately synchronized air and contact samples and 192 whole frames after warmup. Whole-frame timing includes one GPU completion wait and excludes presentation, recording and audio. Each column reports the median of the five corresponding statistics, in milliseconds.

| Mode | Air median | Frame median | Frame p95 |
| --- | ---: | ---: | ---: |
| Single scattering | 2.267 | 4.473 | 7.994 |
| Two orders | 3.000 | 5.089 | 9.244 |
| Three orders | 2.855 | 5.344 | 8.644 |
| Four orders | 3.019 | 5.108 | 9.462 |
| Three orders with 16-pixel cells | 2.875 | 5.398 | 10.518 |
| Paused, three orders drawn again | | 4.571 | 6.808 |
| Paused, settled frame reused | | 0.779 | 1.271 |

Three orders added 0.871 ms to the median of the moving frame medians. The individual three-order medians ranged from 4.375 to 6.440 ms and p95 ranged from 6.811 to 15.849 ms. Host load varied enough to obscure small differences between adjacent orders. The original light mist produced 4.747 ms for single and 5.225 ms for three orders in a separate trial.

The paused player waits for terrain uploads and nine temporal samples, then redraws the display from the resolved HDR image. A camera or lighting change resumes rendering. Reuse reduced the paused median by 83% with byte-identical output. Terrain and control changes, native resolution restoration, an odd grid at 67%, and a second scene sharing the sun map were exercised. A separate depth reduction pass saved too little lamp work to cover its own cost consistently. The shipping shader reads scene depth directly.

### Checks

A 40 × 80 strip outside the radius of a red point light had zero red-channel change after a single scattering event and 7,609 summed 8-bit levels of change with three orders. A hidden light behind a wall and a shadowed spotlight both contributed zero. The summed absolute RGB increments for orders two through six decreased from 4,902,374 to 718,737, 119,510, 20,579 and 3,566 in the test scene. In Beacon the mean absolute change from one to three orders was 8.67 display levels at the matched capture pose.

To reproduce from the bit directory, compile `tests/air_profile.w` with `./compile --release -o build/air_profile tests/air_profile.w` and run `build/air_profile --scatter --dense` five times. Use `tests/air_grid.w` for light transport and `tests/beacon.w` for the interactive scene.

## World-space fog in Beacon

- [x] Measure the original camera volume on the same 1080p route.
- [x] Integrate a fixed world volume with the existing sun and lamp shadows.
- [x] Rasterize fine triangle coverage across transport paths and test off-camera light and blockers.
- [x] Profile moving and stationary sources, optimize and record a matched comparison.
- [x] Verify both Mac apps and the demo kit with an empty build tree.

### Beacon 0.65.0

Press F3 to light a jade lamp outside the camera view. Press F4 to close a 12 mm shutter and again to reopen it. Tab compares the camera volume on the left and the world volume on the right at equal exposure. The 24-second film freezes the shot at 10 seconds, closes the shutter at 15 seconds and reopens it just before 17 seconds.

The 192 × 108 × 64 camera grid still integrates the first scattering event at 1080p. A separate 64 × 32 × 64 grid covers 72 × 36 × 72 metres of the valley. It samples the sky, sun, point lights and spotlights using the scene's shadow maps. Each subsequent order gathers along the six world axes to the edge of the box or until transmission falls below 0.0001. The camera samples the higher orders with trilinear interpolation limited by face coverage. Indirect light fades over two cells at the volume boundary.

Three RGBA16F textures and an RGBA8 coverage texture add 3.50 MiB at any output size, excluding driver overhead. The camera-relative comparison allocates another 1.69 MiB at 1080p when first used. Each geometry snapshot uses a temporary 768 KiB mask. The bridge alone covers 4,279 connections in part or in full. Sixteen samples per connection count the union of intersecting triangles, so coincident faces cannot darken a path twice.

### Release measurements on Apple M3 Max

Five offscreen trials at 1920 × 1080 used the same camera path in dense fog with three scattering orders. Each trial visited the modes in both orders. Each row gives the median of five trial statistics in milliseconds. The air pass includes contact shading and has 96 separately synchronized samples per trial. The 192 whole frames per trial wait once for GPU completion and exclude presentation, readback, sound and encoding.

| Moving camera | Air median | Air p95 | Frame median | Frame p95 |
| --- | ---: | ---: | ---: | ---: |
| Camera volume, sweeping lights | 3.141 | 5.099 | 6.093 | 22.621 |
| World volume, sweeping lights, coverage off | 3.141 | 5.285 | 5.799 | 22.642 |
| World volume, sweeping lights, coverage on | 3.216 | 5.414 | 6.177 | 23.153 |
| World volume, fixed lights, forced redraw | 3.294 | 5.183 | 6.279 | 22.309 |
| World volume, fixed lights, reuse | 2.487 | 3.717 | 5.427 | 16.752 |

With fixed lights the field was reusable on 146 of 192 frames in each run. Changes to the visible terrain refreshed the sun map on the remaining frames. Reuse reduced the median air time by 24.5% and the median whole frame by 13.6%. Rotating a beam invalidates the field. With sweeping lights the covered world volume's frame medians ranged from 5.802 to 6.561 ms and p95 ranged from 20.257 to 24.186 ms. This variability exceeds the small median difference from the camera volume. The long frames exceed a 60 Hz budget. An experiment branching around unobstructed texture reads took longer in all three paired air measurements and was removed.

### Correctness and limits

The GPU test placed a lamp fully outside the camera frustum. At a receiver 6.5 metres away its scene-linear red contribution was 1.035 with an open path and zero across a 12 mm wall in a 500 mm grid. A half-height rail passed 50.2%. Reversing the light direction, crossing a vertical slice boundary and rotating a wall instance also blocked the path. Changing the camera left the measured cell identical, including a forced redraw. The imported cutter OBJ covered 299 connections. Duplicating its placement left that count unchanged and moving the parent outside the box reduced it to zero.

In Beacon the camera-only captures with the side lamp off, on and shuttered matched byte for byte. In the world view, switching the lamp on changed the mean absolute RGB value by 11.61 of 255 display levels. Closing the shutter changed it by 12.49 levels relative to the open view. Removing both restored the original image exactly.

The field has fixed bounds and six discrete directions. Narrow lights can show directional streaks. The 4 × 4 coverage pattern can miss narrow projected slivers and cannot resolve every gap. Selected opaque meshes require a new snapshot when edited. The bridge and shutter contribute coverage in Beacon. Other objects can still cast ordinary shadows. This study concerns fog lighting only. It covers one Mac and does not establish performance on other hardware.

To reproduce from the bit directory, compile `./compile --release -o build/air_profile tests/air_profile.w` and run `build/air_profile --world --dense` five times. The focused checks are `tests/world_air.w`, `tests/air_grid.w`, `tests/beacon.w` and `tests/local_shadows.w`.

The four GPU checks passed. Tour, light grid and lamp specs passed on compiled, interpreted and Ruby Tungsten. The extracted Meridian app passed all 13 checks. Packaged Tidelight matched 57 PNGs and two WAVs. After `./clean`, `./check-release` verified all four checksums, both ad hoc signatures, nine lighting captures and the editor in a fresh profile. The build directory remained absent.

## Moving fog and frame pacing

- [x] Profile Beacon by terrain cut, sun refresh and frame completion.
- [x] Track the view with a bounded grid and preserve the world-space lattice.
- [x] Update moving opaque blockers and verify overlap, removal, teleports and return.
- [x] Optimize measured frame costs and compare the same flight in alternating test order.
- [x] Capture the moving bounds and animated shutter in the interactive demo and film.
- [x] Check both packaged apps and verify the kit with the build directory removed.
- [x] Verify six focused specs on compiled, interpreted and Ruby Tungsten. The package checks covered 13 Meridian groups and 57 PNGs and two WAVs from Tidelight. The final clock rebuild reproduced all 13 Beacon views including restoration. After cleanup the extracted kit matched twelve reference views and the editor, with both signatures and all four checksums verified.

### Beacon 0.66.0

Press F5 for an overhead slice through the fog at 15.3 metres. The white marker shows the camera and its bearing. The gold border marks the active region. F9 switches between moving and fixed bounds. Press F3 to pause and activate a jade lamp outside the shot. F4 slides a 12 mm shutter into its path or reverses it. Compare the light under the arch with the light on the map. Tab gives the camera and world comparison. In the 24-second film the map appears at 2.1 seconds, the camera stops at 10 seconds and the shutter begins moving just before 14 seconds.

### How the grid moves

The 64 × 32 × 64 volume follows a point 14 metres along the view direction. Its corner moves by integer multiples of 1.125 metres in all three axes. The samples remain aligned with the valley. A shift recomputes light transport for the new box, including light entering the view from outside the old box. Higher orders still fade over the outer two cells. The map reads the current GPU field and triangle coverage directly.

Opaque static triangles are rasterized into an 80 × 48 × 80 coverage mask. Moving the window up to eight cells from the last bake on any axis only copies its interior. Beyond that distance, the renderer bakes a new neighborhood. This handles a long camera cut in a single update. Two 768 KiB working masks store the previous and current state. Together with the padded mask and 512 KiB packed texture copy they need about 3.76 MiB of CPU storage before allocator overhead. The GPU allocation remains 3.50 MiB for the field and coverage.

Each changed pose starts from the original static coverage and adds the current rigid blockers. The GPU receives the span of rows with changed transmission. A stationary volume can reuse the previous solve if a small movement left the same coverage and the lights and shadow maps stayed unchanged. Registered shadow casters invalidate the cached maps on movement or disappearance. The side shutter only affects transport, as it lies outside the lamp's direct reach.

### Streaming and verification

The terrain streamer compares the set of refined branches after each selection. If the set is unchanged and completely resident, the packed draw list and tree placements are still valid. Eviction uses packed page IDs and ages with stable ties. Live Beacon flights allow 2 ms for page reads, uploads and foliage generation per frame. A page can finish past the deadline. Parent terrain stays visible until all four children arrive. Full preloads, film recording and reference captures retain deterministic page counts.

The camera sweep shifted the volume 58 times with seven static bakes. The cropped bridge image matched a full rasterization byte for byte. The synthetic test also matched after a teleport and return. It exercised a moving wall overlapping a half rail, a pivot, an instance replacement, hiding a caster, direct shadow refresh and a stationary light cache. A deliberately exhausted streaming allowance still admitted one page, preserved complete terrain coverage and settled to the same pixels as an unrestricted load. Three terrain submission paths agreed across 64 changing cuts.

### Release timings on Apple M3 Max

Each 1920 × 1080 trial flew the same route twice, discarding 36 warmup frames and measuring the next 240 each time. These are medians of four trial statistics in milliseconds. The test alternated the order of the two configurations. Both move the volume and sweep the lamps. The control rasterizes all static triangles on every shift, reconstructs the terrain list and admits up to 12 pages. The live path adds padded coverage, terrain reuse and the 2 ms allowance.

| Offscreen, normal speed | Rebuild | Live |
| --- | ---: | ---: |
| Static bakes including warmup | 43 | 5 |
| Terrain median | 0.202 | 0.046 |
| Terrain p95 | 1.348 | 1.200 |
| Render thread CPU p95 | 6.076 | 4.716 |
| Frame median | 5.637 | 5.590 |
| Frame p95 | 22.207 | 28.756 |

The volume shifted 42 times including warmup. Both paths uploaded 200 pages during the measured frames. The live path saved 77% of median terrain time and reduced render thread CPU p95 by 22%. Both improved in all four pairs. Offscreen frames include one GPU completion wait. Whole-frame p95 got worse in three pairs, with stalls longer than 100 ms on both paths. In the longest control frame, 209 of 213 ms elapsed in the final wait.

At six times the camera speed, both paths used the caches. Adding just the deadline changed median frame time from 6.509 to 6.987 ms and p95 from 23.259 to 23.470 ms. It left requests pending on 11 to 20 of 480 frames per run, with at most eight pages pending. The deadline limits additional work once a page finishes. It cannot interrupt an individual slow read or GPU upload.

The synchronized lighting profile used 96 separate pass samples per case. With moving lights, the median air pass took 2.899 ms including contact shading and occlusion. With stationary lights, the moving volume could reuse 128 of 192 solves. The air pass median was 2.501 ms with reuse and 2.833 ms with forced updates.

### Window and animation timing

The same four pairs ran again in a hidden Mac window with the 60 Hz limiter, swap and event polling. The render thread CPU p95 dropped in every pair, from a median of 3.911 to 2.715 ms. Both configurations had a median frame time of 16.667 ms. Median trial p95 changed from 18.975 to 17.841 ms. Two pairs improved and two regressed. The live path had between two and 60 intervals above 18.5 ms per 480 frames. No prior GPU marker was pending at swap. The changing cost of swap and event polling contributed to the variation. These runs exclude audio, physical input and display scanout.

Beacon now advances its camera, lighting and shutter using the time between swap requests on Mac. The previous swap and event poll count toward the next step. A long stall counts once, with the same 100 ms animation limit as before. The on-screen profiler and resolution controller keep the complete frame interval. Other platforms keep their existing animation clock.

Four more runs compared both animation clocks on the same frames. The first two numeric columns measure p95 absolute deviation from 16.667 ms. The last two show actual intervals between completed frames and how often those intervals exceeded 18.5 ms. The camera path was sampled at fixed times so each clock saw identical workloads.

| Route | Previous step error | Swap request step error | Frame p95 | Late out of 480 |
| --- | ---: | ---: | ---: | ---: |
| Flight 1 | 3.498 ms | 0.040 ms | 18.582 ms | 26 |
| Moving shutter 1 | 3.730 ms | 0.036 ms | 20.091 ms | 67 |
| Moving shutter 2 | 2.348 ms | 0.024 ms | 18.733 ms | 33 |
| Flight 2 | 2.780 ms | 0.020 ms | 17.661 ms | 16 |

Both moving-shutter runs updated coverage 553 times including warmup, with 30 volume shifts and five static bakes. The steadier animation steps reduce variation in camera travel between successive frames. Swap and driver stalls still limit delivery.

From a source checkout, run `tools/bench-beacon` and `tools/bench-beacon --window` for the paired flights. Add `--fast` to compare the deadline alone. For the shutter, compile `./compile --release -o build/air_pacing tests/air_pacing.w` and run `TUREAL_WINDOWED_CAPTURE=1 build/air_pacing --shutter`. The clock comparison appears in the `raw_error` and `step_error` rows.

### Scope

Moving blockers support rigid transforms of opaque meshes and instances. Reconfigure the volume after changing mesh data, membership or static geometry. Skinned geometry, alpha cutouts and animated vertices still need a different coverage pass. Six propagation directions can produce cross-shaped streaks around a bright point light, visible on the map. Motion across the volume boundary can change the available incident light. The work measures fog lighting and terrain delivery on one Mac.

## Deforming occluders and directional fog

- [x] Measure the prior Beacon route and shutter on a release build.
- [x] Sample posed meshes, vertex shaders and moving instances for the air field.
- [x] Verify 26 transport directions and diagonal occlusion against an isolated cell.
- [x] Animate cloth, compare angular settings and record a new Beacon film.
- [x] Profile and reduce the cost of the new paths.
- [x] Check both packages and confirm that the kit runs after cleanup.

### Beacon 0.67.0

Watch the two hanging banners during the opening flight. The camera holds at 9 seconds as a lamp outside the picture illuminates the fog. At 11.5 seconds the overhead map switches from six axes to 26 directions at the same exposure. At 14 seconds a 12 mm shutter slides across the lamp's path. The banners return at 17.5 seconds.

In the player, use `]` to hide or restore the fabric and Space to freeze a pose. F5 opens the map. F3 sets up the lamp comparison, `[` switches sampling and F4 moves the shutter. The reference images include two fabric poses, the map with fabric and both angular settings with the lamp lit.

### What changed

The two banners share a 63-joint pose. Each triangle corner blends up to four joints. An authored wind motion pins the top rail and adjusts the drop as the fabric swings out. The volume sees the posed triangles before rasterizing the connections between cells. A mesh with a shared skin is posed once for all its placements during coverage. Custom vertex deformation uses the same vertex stage as the surface, with a synchronous transform feedback readback for each mesh placement.

Only lamps whose shadow faces intersect the previous or current caster bounds need fresh renders. Large groups, uncertain bounds and tagged wind fall back to a full refresh. The sun still redraws when a caster changes. Four animated poses and removal reproduced the entire local shadow atlas and rendered image byte for byte against forced refreshes.

The six-axis solver remains the default for other scenes. Beacon adds 12 edge and eight corner directions, with a normalized 26-point Lebedev rule. Each step accounts for its physical length. At a shared edge or corner the least open incident face limits the crossing in both directions. The GPU caches these fractions until coverage changes. The wide mode gradually increases the source footprint over one to nine cell widths. Three separable filters exchange light through open faces while retaining blocked contributions at their source. The world textures occupy 3.5 MiB in the base mode and 6 MiB once wide mode has allocated its work textures, excluding the camera grid and driver overhead.

### Optical checks

With a single emitting cell in uniform fog, the red channel at six steps along an axis, edge and corner increased by 0.39955, 0 and 0 with six axes. The narrow 26-direction mode gave 0.11415, 0.11131 and 0.10258. All 26 increments agreed with their expected weights and path attenuation to within 0.6% relative to the axial reference. At a point six cells across and three cells back, widening the footprint raised the increment from zero to 0.00267.

A sealed 12 mm wall blocked all nine probes on the far side at two and four scattering orders. The tests moved it with four joint weights, instances, shader time and material controls. Seeking back restored coverage. A wind-driven leaf settled on pause and returned to its original 480 connections when wind was disabled. The imported RiggedSimple and Fox animations changed the number of covered connections from 436 to 549 and 680 to 667 respectively, then restored the original counts.

### Frame times

Release build on one Apple M3 Max, macOS 27.0.1, 1920 × 1080. Each offscreen trial ran two flights, each with 36 warmup frames and 240 measured frames. The table gives the median of each statistic across four trials per setting, reversing the order each trial. Intervals include streaming, rendering and GPU completion. They exclude video capture, sound and display presentation. The two groups use different sections of the flight.

| Flight and setting | Median ms | p95 ms | Render thread CPU median ms | Frames over 16.67 ms per 480 |
| --- | ---: | ---: | ---: | ---: |
| Lamp flight, six axes | 5.40 | 13.21 | 3.29 | 13 |
| Lamp flight, 26 narrow | 7.58 | 17.30 | 3.58 | 28 |
| Lamp flight, 26 wide | 7.90 | 15.45 | 4.31 | 19 |
| Fabric, 26 wide, all lamp faces | 11.80 | 23.11 | 6.67 | 80 |
| Fabric, 26 wide, selective refresh | 10.95 | 23.26 | 6.63 | 63.5 |

Selective updates reduced local shadow work from 37,440 to 7,680 faces per trial, or 78 to 16 per frame. The median frame improved by 0.85 ms. The 95th percentile was essentially unchanged and the median trial maximum rose from 41.84 to 80.43 ms. The long frames need further investigation. Host load varied, so the earlier single 0.66.0 runs are excluded from the paired comparisons.

In a separate pass profile with dense fog and a moving volume, the median air pass took 2.28 ms for camera space, 4.34 ms for an open world grid and 5.13 ms with coverage. With lamp aim held fixed, 128 of 192 frames reused the field. The median air pass fell from 5.36 to 2.00 ms. These timings include synchronization between passes.

One hidden-window run per route included the limiter, swap and event polling. Median and p95 frame intervals were 16.66 and 17.95 ms without fabric, 16.65 and 20.25 ms with it. Respectively 10 and 56 frames out of 480 exceeded 18.5 ms. These runs do not measure physical scanout or establish a sustained 60 Hz target.

From a source checkout use `tools/bench-beacon --angular` and `tools/bench-beacon --cloth`. Add `--window` for presentation timing. For synchronized pass timings, compile `./compile --release -o build/air_profile tests/air_profile.w` and run `build/air_profile --world --dense --follow`.

### Limits

The volume handles opaque meshes. Reconfigure after changing static geometry, mesh data or membership. Cloth motion is authored. The discrete directions and approximate footprints can leave faint streaks near compact lights. Conservative corner tests may darken small openings. Light beyond the finite world box remains unavailable. The comparison measures Tureal settings on one Mac. There is no engine-to-engine benchmark or distribution certification.

## GPU coverage and cutout fog

- [x] Capture the previous release flight with animated cloth.
- [x] Project posed and alpha-tested triangles directly into GPU coverage.
- [x] Verify cutouts, sub-ray unions, skinning, wind and material changes.
- [x] Profile coverage and optimize the animated flight.
- [x] Record the updated Beacon film and verify the packaged game and editor after cleanup.

### Beacon 0.68.0

Press Space to hold a pose. Press `=` to switch the same pair of banners between solid silk and openwork. F5 shows blocked rays from the front. The bright dots come from the GPU coverage pass, before the engine averages the 16 rays on each connection. Press `]` to remove the silk and see the overhead light field. F3 holds the camera by the bridge, `[` changes the number of transport directions and F4 slides the shutter.

In the film, compare the solid pose at 6.4 seconds with the cutouts at 7.7 seconds. The lamps, exposure and camera stay fixed across that switch. At 9 seconds the display changes to the overhead field for the off-camera lamp comparison. The fabric returns at 17.5 seconds.

### Where the work runs

The material vertex program writes each posed vertex to one pixel in three floating-point textures. The entries hold world position, vertex alpha, local position, normal and UV. An instanced draw reads triangle corners from these textures using the existing mesh indices or consecutive vertices. Larger batches split at the 65,536-vertex limit. The visible surface, shadow and fog passes share the same skin palette, deformation controls and wind function.

For each connection to a neighboring cell, the coverage shader checks a grid of four by four rays. It interpolates the material coordinates at the triangle crossing and applies the alpha cutoff. Maximum blending combines hits on each ray across moving meshes. The resolve takes the union with the static bit mask before counting hits, so overlapping layers block a ray only once. Where no static triangle crosses a connection, four bilinear samples count all 16 hits. The result feeds the existing six- or 26-direction solver.

The additional textures are allocated on first use. Their nominal payload is 3 MiB for vertex data, 8 MiB for the projected rays and 0.75 MiB for static masks. Driver padding and bookkeeping are excluded. The render loop transfers no deformed vertices back to the CPU. Static opaque baking, pose preparation and submission still use CPU time. Diagnostic calls to inspect a cell or count occupied links read GPU data.

### Verification

Two coincident half-open masks transmitted 50.2% of the axial test light. A solid rail across the open half brought this to zero. Sliding the masks half a pitch to overlap the rail restored the half-open response. Tests also changed a texture in place, replaced the entire map, varied the alpha cutoff and strength, and switched to triplanar coordinates.

The imported AlphaBlendModeTest scene covered 5,901 connections using its authored material modes and 6,356 with an opaque override. RiggedSimple, Fox and tagged foliage returned to their initial coverage after a seek or wind reset. The tests combine shader time, skin and material controls on the same mesh.

In Beacon the solid pose matched the retained CPU path byte for byte. Including the bridge, 4,772 connections were at least partially blocked with solid silk and 4,767 with the cutouts. This count omits changes in the blocked fraction on connections that remain partially closed. The cutout changed the local light atlas. Holding the pose submitted no new coverage draws. Forcing a shadow refresh reproduced the same image. Restoring solid silk reproduced the original image and shadow atlas.

### Isolated coverage profile

Apple M3 Max, macOS 27.0.1, release builds. The same animated Fox mesh used one, sixteen and sixty-four placements. Sixty-four smaller instances exercise two batches in the fixed-size vertex atlas. Each setting ran twice in reverse order with 12 warmup and 96 measured updates per run. Each update starts and ends at a GPU fence. Submission time includes pose comparison and command encoding. Completion time includes submission and waiting for the GPU. These samples exclude animation clip evaluation, lighting, shadows, presentation and diagnostic readbacks.

| Instances | Posed triangles | CPU submit ms | GPU submit ms | CPU complete ms | GPU complete ms | CPU p95 ms | GPU p95 ms |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 576 | 0.190 | 0.193 | 0.190 | 1.072 | 0.424 | 1.525 |
| 16 | 9,216 | 0.884 | 0.209 | 0.884 | 1.668 | 2.292 | 5.745 |
| 64 | 36,864 | 1.863 | 0.271 | 1.864 | 2.277 | 7.128 | 2.970 |

The first four timing columns give medians. Both p95 columns measure completion. CPU and GPU refer to the coverage implementation. Both submission times are measured on the host. Batching reduced host work substantially for many placements. The CPU reference finished sooner at the median in all three cases. The GPU path also supports alpha textures, shader motion and geometry released from host memory. All four runs ended with matching occupied-link counts for each group size.

From a checkout, compile `./compile --release -o build/cover_profile tests/air_coverage_profile.w` and run `build/cover_profile`. The compile wrapper obtains the optional Khronos fixtures and verifies their SHA-256 checksums. Run `tools/bench-beacon --coverage` for whole flights.

### Beacon flight at 1920 × 1080

Each release trial ran two flights with 36 warmup and 240 measured frames per flight. The table gives the median of each statistic over four trials, reversing the order each time. The offscreen frame includes streaming, shadow updates, drawing and GPU completion. It excludes frame capture, audio and presentation.

| Coverage and fabric | Median ms | p95 ms | Median trial maximum ms | Render thread CPU median ms |
| --- | ---: | ---: | ---: | ---: |
| CPU solid | 10.54 | 31.01 | 80.91 | 6.49 |
| GPU solid | 10.26 | 32.52 | 74.24 | 6.49 |
| GPU cutout | 10.22 | 35.25 | 105.23 | 6.49 |

Both banners fit in one coverage batch per frame. The static mask was uploaded 30 times in 552 frames including warmup. All modes redrew 7,680 local shadow faces over the 480 measured frames. The small differences between medians are within the observed host variation. The machine was heavily loaded, and the cutout path had the longest p95. The earlier single 0.67.0 baseline of 10.48 ms median and 17.45 ms p95 was collected separately.

A separate hidden-window cutout run included event polling, the limiter and buffer swaps. Median interval was 16.66 ms, p95 was 17.44 ms and the maximum was 27.40 ms. Ten of 480 intervals exceeded 18.5 ms. No terrain requests remained pending at frame end. This check excludes physical scanout.

### Limits

Alpha tests are binary and sample the finest resident mip. Thin holes can fall between sub-rays. Blended and additive glTF layers do not block the fog. Custom fragment-only discard logic needs a matching base mask. The GPU path covers ordinary mesh buffers, including skinned and instanced meshes. Packed terrain pages still use authored blockers. The light field has finite bounds and 26 discrete directions. The silk motion is authored. These are measurements of Tureal on one machine, with no comparison run in another engine.

## Transmission and shadow updates

- [x] Measure the 0.68.0 cutout flight with and without a window.
- [x] Implement and test transmission through moving, layered materials.
- [x] Reduce work during caster updates and measure frame pacing.
- [x] Update Beacon, verify the release and clear the build tree.

### Beacon 0.69.0

Open Beacon.command and press Space. The equals key cycles through damask at 85% and 35% opacity scale, solid silk and open lace. F5 shows the light blocked along the sampled rays. The camera, folds, exposure and lamp aim stay fixed between 5.2 and 9 seconds in the film. Compare solid silk at 5.2, the denser weave at 6.4 and the lighter one at 7.7. The side lamp and shutter study begins at 9 seconds. The moving weave returns at 17.5.

### Transmission

Enable transmission on a node with a blended material. The world volume samples vertex alpha, material factors and texture alpha at each triangle crossing. Each sub-ray starts fully open and retains the product of one minus each surface opacity. A shared triangle edge belongs to just one side of a sheet. The solver combines these samples with opaque geometry before averaging the 16 rays per connection. The grid still uses the original textures. GPU updates skip the extra CPU packing and upload of a connection map that the resolve will overwrite.

Direct sunlight and lamps use fixed, stratified thresholds in each 4 × 4 block of shadow texels. A layer can pass some rays and block others. Ordinary depth testing keeps the nearest accepted crossing on each ray. These maps also light fog and indirect sources. Spatial sampling can leave grain at low resolutions or when surfaces move.

In the ordinary Beacon view the renderer first integrates light to opaque depth. It then draws the transparent surfaces in back-to-front order over that result, looking up the camera volume at each fragment’s own distance. Depth testing uses the opaque depth buffer. The temporal filter compares the fogged background with the fogged composite to detect changes.

### Light checks

Two coincident 50% sheets transmitted 25.09% of the light from a small axial emitter. Opening the same half of both sheets yielded 62.35%. Two 75% sheets passed 6.28%. A solid rail covering half of two 39% sheets left 18.82%. A separate sun visibility test measured 49.99% absorption for a 50% caster.

Moving a background wall ten metres behind a fully opaque blended surface changed zero output pixels. Its mean absolute difference from an ordinary opaque draw was 0.0084 of one 8-bit RGB level. The checks also cover a foreground wall, full transparency, repeated shadow samples and a forced refresh after changing the silk opacity.

### Frame pacing

When a tracked caster moves, the sun pass projects both its previous and current bounds into the shadow map. It clears only that rectangle and culls against the smaller area while preserving the original projection for drawing. A changed terrain cut, a new light projection, another scene using the map, unknown bounds or a large affected region triggers a full update. The reference mode is available through `scene.partial_sun = false`.

On macOS, a late driver flush or wake resets the limiter deadline to avoid a burst of catch-up swaps. Meridian and Tidelight use the interval between swap requests for animation. A small correction carries up to 2 ms of elapsed time between steps. Larger stalls and queue buildup release the balance. Offline capture keeps its fixed time step.

### Release measurements at 1920 × 1080

Apple M3 Max, macOS 27.0.1. Run `tools/bench-beacon --transmission` from the checkout. Each trial followed two flights, with 36 warmup and 240 measured frames per flight. Four trials per setting reversed order on every other trial. The offscreen frame includes GPU completion. The median and p95 columns report the median of four trial statistics. The last columns count all 1,920 measured frames per setting.

| Material and sun update | Median ms | p95 ms | Longest ms | Frames over 16.67 ms |
| --- | ---: | ---: | ---: | ---: |
| Lace, partial | 16.77 | 24.79 | 62.67 | 996 |
| Damask, full | 17.31 | 33.24 | 113.16 | 1,194 |
| Damask, partial | 14.07 | 23.25 | 127.60 | 829 |

The median damask flight cleared 680 million sun texels with partial updates and 8.05 billion with full redraws, a 91.6% reduction. All settings refreshed 7,680 local light faces per trial. The paired damask median improved in each trial. The median render-thread CPU time fell from 6.12 to 5.93 ms. System load varied substantially. The same lace flight ranged from 9.39 to 22.42 ms median. A 0.68.0 cutout baseline collected before the load rose measured 7.53 ms median and 9.81 ms p95. These separate runs cannot establish a release-to-release speedup.

In a separate 480-frame hidden-window damask run with event polling, swaps and the Mac 60 Hz limiter, intervals were 16.68 ms median, 17.88 ms p95 and 26.81 ms maximum. Two exceeded 18.5 ms. No terrain requests remained pending. On those same frames the p95 absolute deviation from a 60 Hz animation step was 1.315 ms for raw frame time, 0.019 ms for swap requests and 0.004 ms with the new correction. The largest carried balance was 0.225 ms. This measures simulation timing separately from presentation jitter.

### Limits

Transmission is scalar. It does not model colored absorption, refraction or thickness. The world volume samples a finite grid, and the direct shadows approximate partial transparency spatially. Alpha blending still uses mesh-center sorting. The surface fog pass requires compatible blended shaders and a single full-frame volume. Mixed additive queues, comparison wipes and the separate camera-space multiple scattering path use background depth. The measurements cover one Mac. Hidden windows exclude physical scanout.

## Next engine and game work

- [ ] Compare the 26-direction footprints and overlapping volumes with a high-sample reference. Investigate colored extinction, depth sorting at intersections, coverage resolution at distance and the longest presentation stalls on a second GPU.

- [ ] Reduce first-frame stalls in lighting preparation and image decode. Check launch, both Skylark transitions and the animated Loom material with live presentation and other GPUs.

- [ ] Evaluate model reduction on color gradients, multiple UV channels and larger primitives. Measure peak memory during conversion alongside a live editor and the transition cost when loading many generated levels.

- [ ] Check small chart frame-time variation under live presentation. Stress front insertions when a survey reveals a large part of a single batch.

- [ ] Trace the remaining long final GPU waits with live presentation. Compare directional shadow and velocity cost on a second GPU. Test adaptive index memory budgets and changes in residency under pressure.

- [ ] Measure CPU culling and driver stalls on a second GPU, including uploads while previous frames still use the buffer. Profile the long Eclipse camera frame. Investigate page transitions under changing light and movement.

- [ ] Reduce shimmer at fixed camera angles without losing the moving-edge gains. Measure longer wind cycles, thin silhouettes, glass, exposure changes, unsteady frame intervals and physical display timing on a second GPU.

- [ ] Repeat the lamp benchmarks with live presentation and longer moving routes on other GPUs. Check CPU cost and memory pressure when automatic layering enters or leaves its budget. Retest the updated renderer on both Linux targets.

- [ ] Repeat Linux checks on a physical x86-64 GPU and Steam Deck. Test input, audio, frame pacing, a long save session and Steam runtime compatibility. Compare two-sided surface normals on hardware and virtual drivers.

- [ ] Repeat the target reserve comparison on an idle display with a live automatic resolution trace and a second GPU. Measure the tradeoff between pool size, in-flight memory and frame latency.
- [ ] Capture the first divergent Orrery sample under load and trace it through motion, history and final conversion if the restoration mismatch recurs.

- [ ] Repeat the [Pulse study](tools/bench-pulse) on a second GPU and under controlled load. Separate the 206 resizes during travel from driver stalls during drawing. Check quality at intermediate scales and recovery when load falls.
- [ ] Isolate the intermittent gallery mismatch during a full room transition. Capture intermediate probe radiance and final display conversion at the affected pixel on a failing run.

- [ ] Repeat native history and camera measurements on an idle display and a second GPU. Separate fragment cost from queue delays. Check long pans, disocclusions at nearly equal depths, p95 and sustained frame budgets in the game and editor.

- [ ] Repeat the windowed mill timing with an idle GPU. Isolate the cost of accessing source sizes, large emitters, sparse and dense masks. Check bias on grazing surfaces and fine geometry.

- [ ] Trace the largest resolved pixel differences at temporal rejection boundaries. Compare to a supersampled motion reference. Measure the cost and stability of a gradual rejection weight.

- [ ] Profile the remaining Windward dusk lighting cost, draw submission stalls and frame pacing. Check camera clipping and live input on a visible display.

- [ ] Trace Glass Strait orders that stall before the final GPU wait. Separate the 474 mesh resizes from stable ranges. Repeat the planner and audio timing on a visible window with device playback.

- [ ] Reduce cold index creation costs. Measure the filter with live presentation and reduce its long frames without losing the contact test.

- [ ] Profile first overview packing, large fills, recovery saves, audio and long editor frames with a visible window. Measure the paired voyage with presentation enabled.

- [ ] Reduce the cost of hover frames, aborted previews and unannounced cuts. Test the paired chart route with presentation, real pointer movements and shorter dwell times. Track p95 across runs.
- [ ] Investigate Eclipse p95 and the cost of temporal reconstruction on slower GPUs. Check changing exposure and long camera paths.
- [ ] Profile terrain selection and page reads on slower storage. Test GPU-driven selection, mesh seams and cold camera jumps.
- [ ] Measure subvoxel leaks and extend the coverage of the probe grid. Investigate the repeated shutter slowdown with GPU counters.
- [ ] Refine foot placement on slopes. Verify physical input, audio and long-running sessions on independent hardware.
- [ ] Playtest all fourteen expeditions for balance, expand the campaign and test replay compatibility across gameplay revisions.
- [ ] Reduce cold lighting costs, simultaneous streaming and edit stalls and the p95 of long-ray grid moves. Profile mesh copies when the editable scene exceeds its memory budget.
- [ ] Profile the slowest frames on representative machines, including the cost of terrain uploads, the rotating camera, lights, sound mixing and the editor. Repeat under live presentation before setting minimum specifications.

## Filtered glass and transparency

- [x] Measure the release damask flight.
- [x] Transport RGB across shadow maps and world connections.
- [x] Sort crossing layers per pixel and refract the background.
- [x] Update the interactive Beacon study and film.
- [x] Measure and optimize the release, verify the kit and clear build output.

### Beacon 0.70.0

Pause with Space and press the minus key to cycle through clear, colored and refracting glass. The lamps stay white. Trace a brass spoke across the bevel and watch the rim that passes in front switch sides within the overlap. F5 shows the axial RGB transmission measured on the GPU. White means all three bands pass. Press = for the fabric tests. The 24-second film holds a matching view at 5, 7 and 9 seconds, then resumes motion at 11 seconds.

### How much light gets through

The material combines surface opacity with absorption per color channel. For alpha `a` the transmitted fraction is `(1-a) × max(filter,1e-8)^a`. Overlapping filters multiply at each of 16 samples per connection before averaging. The world volume stores three 8-bit fractions per connection for the six-axis and 26-direction gathers. The CPU keeps the static solid mask. The GPU adds moving coverage. Sun and local shadows use stratified coverage with independent nearest depths per color channel.

Two sheets at 50% opacity with a filter of (1, 0.5, 0.125) give a known result. The release test measures the increase in cell radiance from a white source relative to the unobstructed increase.

| Path | Red | Green | Blue |
| --- | ---: | ---: | ---: |
| Expected | 25.00% | 12.50% | 3.125% |
| Six directions, axial | 25.09% | 12.56% | 3.149% |
| 26 narrow directions, diagonal | 25.12% | 12.56% | 3.127% |

A separate sun test with one 50% sheet and a filter of (1, 0.25, 0.01) measured 49.99%, 74.97% and 95.02% **absorption**. The scalar path returned to its original result after removing the filter. Reversing intersecting meshes produced identical pixels. Other checks covered the nearest layer with a budget of one, ordinary alpha, zero opacity, unity refractive index, opaque foregrounds and agreement with full-frame rendering.

### Frame cost

Apple M3 Max, macOS 27.0.1, 1920 × 1080, release build. Run `tools/bench-beacon --glass` for the paired comparison. Each trial has two flights, each with 36 warmup frames and 240 measured frames. The two variants alternate order across four trials. Offscreen times include streaming, submission and GPU completion. With the upload deadline disabled, each run uploaded 376 pages, refreshed 9,252 local shadow faces and drew 1,452,048,564 sun pixels. Both variants use two layers, temporal antialiasing and the same moving filters.

| Metric | Full frame | Cropped with first copy reused |
| --- | ---: | ---: |
| Composite pixels per trial | 1,990,656,000 | 881,178,432 |
| Extra HDR copy pixels per trial | 1,990,656,000 | 533,528,626 |
| Median frame, ms | 11.832 | 11.224 |
| 95th percentile, ms | 29.162 | 25.605 |
| Median submission, ms | 7.520 | 7.334 |
| Median completion wait, ms | 3.615 | 3.380 |
| Worst observed frame, ms | 127.842 | 74.482 |
| Frames over 16.67 ms across 1,920 | 408 | 313 |

The time rows use the median of each statistic across trials, except the worst frame. The crop follows the projected bounds of the posed meshes. A 50-pixel border protects displaced bilinear reads. Reusing the opaque HDR image saved for the temporal reactive mask avoids another copy on the first layer. Copy counts exclude that shared image. Composite work fell 55.7% and additional copies fell 73.2%. Full-resolution intermediate buffers still cost about 63 MiB at 1080p.

Median frame time fell in all four final pairs. The 95th percentile fell in three. Load varied during the run. An exploratory comparison with live upload deadlines gave 10.58 vs 10.70 ms median and 12.57 vs 14.66 ms at the 95th percentile. The pixel savings are repeatable. A timing gain on another flight or machine remains unproven.

With the hidden Mac window, live upload pacing, event processing, swap and the 60 Hz limiter, the final cropped run measured 16.666 ms median, 16.819 ms at the 95th percentile and 17.004 ms worst. Zero of 480 intervals exceeded the 18.5 ms presentation threshold. An earlier run exceeded it 93 times with a 30.006 ms maximum. These samples do not establish sustained 60 Hz. For the previous damask scene, individual offscreen runs measured 8.869 ms median and 18.594 ms p95 before this work and 9.106 ms median and 13.562 ms p95 afterward. Neither single run establishes a trend.

### Rendering limits

The primary Film view handles one to eight distinct depths per pixel for compatible blended shaders. The demo uses two and the automatic glass budget is four. The last pass keeps the nearest surface. Excess interior layers can disappear, and equal depths collapse. Direct draws, mirrors, probes and queues mixed with additive effects or incompatible shaders use center sorting and ordinary alpha. Per-layer fog requires a full view with single scattering or world transport.

Refraction projects the exit point of a parallel slab using the surface normal and Snell’s law. It reads the accumulated HDR background within 48 raster pixels per axis. A foreground depth test and an edge fade limit leaks. The screen cannot supply hidden or offscreen detail. Shadow maps approximate filtered light with finite samples. The system has no refracted shadow paths, dispersion or caustics. Results cover one development Mac. The applications use ad hoc signatures.

## 0.70.0 verification notes

The first strict Meridian run showed the intermittent Gallery issue previously seen in 0.50.0. The green channel at (1703, 74) changed from 105 to 104 on restoration. The original, direct and restored PNGs are retained in `releases/0.70.0/evidence/gallery-initial/`. The following two full captures matched the original Gallery image exactly.

[Gallery restoration](tests/gallery_restore.w) now captures a mismatch before the next lighting pass overwrites it. Use `--layers` to compare intermediate images and `--stress` for 150 restorations across three handles. One failing stress run had identical sun, lamp and voxel surface maps, eight differing HDR bytes and one differing display byte. An explicit-gradient shader experiment also reproduced it. The original shader passed other runs, including 150 cycles each with and without intermediate readback on the Clang build. The root cause remains open. No tolerance was added.

The local Cinder assembler rejected `and.16b` while compiling two validation helpers. For those checks use `TUNGSTEN_BACKEND=clang ./check-meridian` with the extracted player path, and `TUNGSTEN_BACKEND=clang ./check-package` with the game archive. These checks use the same released applications.

The final Meridian run passed 13 checks. The packaged game matched the release binary on 57 PNGs and two WAVs. After removing `build/`, `./check-release` verified all four checksums and both application signatures. A fresh profile reproduced the 30 Beacon views and the editor image. The build directory remained absent. The 359 MiB release directory includes the extracted kit, its archive, both standalone app archives, the 24-second film and test evidence.

## Beyond the frame

- [x] Profile the two-pane release.
- [x] Add weighted blended transparency and parallax-corrected offscreen refraction.
- [x] Focus colored light from refracting meshes onto a receiver.
- [x] Stage and record the new Beacon study.
- [x] Verify the GPU results, measure paired flights and retest without build output.

### Beacon 0.71.0

Open Beacon.command. Press period to hold a close-up. Tap minus to switch between a screen sample and a ray that reaches a jewel beyond the right edge. Press period again to return. Press Space to freeze the wide shot. Minus cycles from the twelve bands to the bare receiver, clear filters, colored filters, screen refraction, room refraction, focused light and back to the bands.

In Beacon.mp4 look at the right edge at 4 and 6.5 seconds. The film returns to the wide shot at 9 seconds, adds focused light at 11, hides the lenses at 13.5 and restores all the glass in motion at 16.5. Each comparison holds the lamp, camera, exposure and dial fixed.

| Reference files | What to look for |
| --- | --- |
| screen.png and outside.png | Light from a stud beyond the right edge of the camera |
| prism.png and focus.png | Curves of concentrated cyan and amber light on the dial |
| receiver.png | The light pattern with both lenses hidden from the eye |
| orbit.png and weave.png | Twelve interleaved ribbons passing around the two lenses |

#### Measured frame intervals

Apple M3 Max, macOS 27.0.1, release build, 1920 × 1080. Run `tools/bench-beacon --optics`. Both variants animate the same two fluted lenses and twelve bands with a 512-pixel probe, a 512-pixel caustic map, three orders of scattering, 26 directions and temporal AA. Each trial follows two flights, each with 36 warmup and 240 measured frames. Four trials per variant alternate the order of execution. Each table entry is the median of four trial statistics. Offscreen time includes terrain streaming and GPU completion with the same upload policy. A late frame exceeds 16.67 ms.

| Per 480 frames | Four depth peels | Weighted blend |
| --- | ---: | ---: |
| Median interval | 17.049 ms | 14.934 ms |
| 95th percentile | 37.556 ms | 35.999 ms |
| Median of trial maxima | 87.001 ms | 108.473 ms |
| Late frames | 258.5 | 192.5 |
| Median thread time | 10.108 ms | 9.285 ms |
| Pixels in resolve rectangles | 2,916,468,688 | 729,117,172 |
| Additional HDR pixels copied | 2,985,984,000 | 0 |
| Local shadow faces | 9,252 | 9,252 |

The median fell 12.4%. Weighted blending ran faster at the median in all four pairs. Its worst single frame took 140.407 ms against 128.506 ms for peeling. The long tail remains a problem. One separate weighted run in a hidden Mac window, including the live upload deadline, limiter and swap, measured 16.662 ms median, 20.257 ms p95 and 24.595 ms maximum. 39 of 480 intervals exceeded the window threshold of 18.5 ms. This is a single-machine sample, with no guarantee of a steady 60 Hz.

The earlier 0.70.0 two-pane flight on this machine measured 11.348 ms median and 21.799 ms p95. One two-pane flight with the new dial, wider refraction footprint and fluted normals measured 11.708 and 23.411 ms. The paired table above controls for the new content. The raw trial logs are in the release evidence directory.

#### Implementation and limits

- The primary view uses a displaced sample of the opaque scene where available. Across a six-pixel border and at rejected foreground samples it uses a parallax-corrected six-face HDR room capture. A cached probe saves redraws for fixed scenery. Its single viewpoint and box can miss occluded detail. Screen displacement is bounded to half the raster width in this mode.
- A dedicated white projector rasterizes the closest lens and opaque blockers in light space. Each valid sample refracts through the shading normal and a flat exit face. Colored energy accumulates on a plane perpendicular to the lamp. The eye pass reconstructs the opaque surface position from depth and restricts the added light to a narrow band around that plane. The light map is reusable while emitter and caster state match. The model supports one projector and one receiver band. It does not trace arbitrary paths through stacked lenses or subtract the corresponding energy from a direct lighting pass.
- Weighted blended order-independent transparency sums light, RGB optical density, opacity, depth and displacement into three full-precision floating-point targets. A single resolve reads the HDR copy already needed by the temporal reactive mask. This saves three additional copies here. The accumulators cost about 95 MiB at 1080p. The visibility weights and shared displacement are approximations. Depth peeling remains available for precise ordering up to its layer budget. The two techniques produce different images.

#### Image checks

Reversing twelve intersecting sheets changed zero readback values. Reversing twelve colored refractors, including coincident geometry, changed the sum of absolute channel differences by one level across the entire 480 × 320 image. Dropping four sheets changed the sum by 797,680 levels. The off-camera emitter was invisible on the direct path and changed the refracted image by 1,954,756 levels. Switching probe modes forced a refresh. A stationary scene reused its maps.

A pair of tilted facets concentrated light into the unlit gap between them, increasing the sampled red channel from 106 to 214. Removing a facet reduced the contribution. Removing both restored the image exactly. Other checks cover a blocker behind the camera, changing light color, the receiver depth, cropped and full-frame resolves, and restoring the original lens positions.

## 0.71.0 verification notes

After removing the disposable build directory, `./check-release` verified four SHA-256 digests and both app signatures. It unpacked the archive in a fresh profile, matched all 36 Beacon images and the editor image byte for byte, and left `build/` absent. `releases/0.71.0/` occupies 389 MiB including the extracted kit, archives, film and evidence.

The ad hoc signed macOS builds passed 13 Meridian checks and the packaged Tidelight comparison of 57 PNGs and two WAVs. The 24-second recording contains 720 frames at 1920 × 1080 and a stereo 48 kHz score. The new studies live in `tests/optical_transport.w` and `tests/beam.w`. Both run in `check-gpu`. Focused release checks also covered `glass`, `beacon`, `reflection`, `air_grid` and `layers`.

During development I overwrote the untracked Causeway tour test in `tests/optics.w`. I could not recover the original text. I reconstructed the test from the tour, report inputs and documentation, then ran both the quick test and all 540 frames. It checks the five source sizes, power, range, depth, pause, split and isolation controls. The planted level matched `assets/levels/causeway.isle` with 1,092 plants. The editor and 19-order playthrough passed. The reconstructed test may differ from the original in coverage.

### Rebuilding with the December 16 checkout

The installed compiler was built at `6b0c8903`. It could check the new code but could not link against the work in progress in the shared core. It omitted a declaration of `w_rt_bigint_compare_mag`. The old revision alone also lacked a runtime string escape already fixed in the working tree. For this build I used a private copy of the checkout's runtime, compiler sources and core, with the earlier compatible BigInt comparison file. The launchers accept an optional `TUREAL_TOOLCHAIN` path. A matching compiler and core can use the normal commands without this override.

This temporary recipe reproduced the new GPU tests locally from the bit directory. It assumes the same installed compiler and checkout state. The normal `./clean` removes the temporary copy. The packaged Mac programs do not need a compiler.

```sh
(
  set -eu
  mkdir -p build
  toolchain=$(mktemp -d "$PWD/build/matched.XXXXXXXX")
  git -C ../.. archive 6b0c8903 bin data Bitfile VERSION | tar -x -C "$toolchain"
  cp ../../bin/tungsten-compiler "$toolchain/bin/"
  cp -R ../../compiler ../../core ../../runtime "$toolchain/"
  git -C ../.. show 6b0c8903:core/numeric/big_int_compare.w >"$toolchain/core/numeric/big_int_compare.w"
  # Additional compatible runtime files used to build 0.73.0
  git -C ../.. show 740b8852:core/runtime/bigint_rt.w >"$toolchain/core/runtime/bigint_rt.w"
  git -C ../.. show 740b8852:core/runtime/strings.w >"$toolchain/core/runtime/strings.w"
  # The 0.74.0 build also used the matching division primitives
  git -C ../.. show 740b8852:core/runtime/bigint_div_fft_gmp.w >"$toolchain/core/runtime/bigint_div_fft_gmp.w"
  # The 0.76.0 build also used the matching exception helpers
  git -C ../.. show 740b8852:core/runtime/exceptions_io.w >"$toolchain/core/runtime/exceptions_io.w"
  export TUREAL_TOOLCHAIN="$toolchain" TUNGSTEN_BACKEND=clang
  ./compile --release -o build/matched-transport tests/optical_transport.w
  build/matched-transport
)
```

## Traced light

- [x] Measure the current Beacon window and identify late frames.
- [x] Add a shared triangle BVH for Tungsten and GLSL ray queries, including moving geometry.
- [x] Project multiple independently cached caustic lights in a single receiver pass.
- [x] Improve frame pacing, profile paired release runs and check image stability.
- [x] Record and package the updated demo, test the game and clean build output.

### Beacon 0.72.0

Open Beacon.command. Five golden moons orbit a silver globe in front of the fluted lenses. Press comma to hold the close-up and minus to compare the sky with traced reflections. Look for the two banks of windows behind the camera and the small reflections of the moving moons. Press comma again to resume.

In Beacon.mp4 compare the enamel dial at 4 and 6.5 seconds. A blue projector joins the white one at the same pose and exposure. The close-up at 9 seconds starts with the sky and horizon. At 11.5 seconds the metal reflects the surrounding meshes. The moons resume moving at 14 seconds. The last shot shows the complete assembly and twelve glass bands.

| Reference images | Comparison |
| --- | --- |
| focus.png and twins.png | One white beam and two independently projected beams |
| trace-off.png and trace.png | Sky shading and two traced secondary hits from the same pose |
| rays.png and facets.png | Moving instances, both projectors and weighted transparency |
| screen.png and outside.png | Screen refraction and the off-camera jewel in the room probe |
| receiver.png | Light focused on the bare enamel receiver |

#### Ray tracing

The scene builds one bounding volume hierarchy (BVH) over registered full-detail meshes. It transforms retained procedural triangles and indexed models into world space, including their instance and skeletal poses. Tungsten and GLSL traverse the same packed nodes. Misses skip to the next sibling. A closest hit returns a position, normal, barycentric coordinates, object, instance and triangle. The obstruction query stops at the first hit in its distance interval.

The primary pass rasterizes the planet and its moons. Opaque material shaders trace rays from those surfaces. The demo uses up to two secondary intersections, emissive windows behind the viewer, shadow rays to a directional light and a sky fallback. The twelve ribbons use weighted transparency. The lens comparison still uses a room capture.

The GPU implementation uses ordinary GLSL and floating-point textures. It has no hardware ray-tracing dependency. A node supplies a constant linear material for ray hits. The current intersection model is opaque and double-sided. It excludes texture alpha, GPU-only vertex deformation and unregistered geometry. It expands instances and supports up to 1,048,576 triangles per scene. The demo traces 5,032 triangles. It does not trace the eight-million-triangle terrain.

Moving geometry can keep the tree partitions and refit the bounds. The scene rebuilds after invalidation or a triangle-count change. A refit remains correct for large changes of pose, but traversal may get more expensive as subtrees overlap. Static poses reuse the tree and its GPU upload.

#### Caustics

Each of up to four spotlights can have its own caster list, optical map resolution, gain, distance and depth tolerance. An unchanged light reuses its map independently of the others. One receiver pass reconstructs each opaque world position, tests the active bands and adds their contributions. The comparison holds the first map at 512 × 512 and adds a 320 × 320 map. The moving planetarium uses 384 × 384 and 320 × 320.

Each light follows the nearest refractor through its shading normal and a flat exit interface to a receiver plane. This additive model excludes general multi-interface light paths and redistribution of energy from the direct pass.

#### Measured performance

Apple M3 Max, macOS 27.0.1. All trials used release binaries and 1920 × 1080 with temporal AA, 26 directions, three scattering orders, moving geometry, two projectors and the same 12 bands. Four pairs reverse execution order on alternating trials. Each trial includes two flights of 36 warmup and 240 measured frames. Table entries are medians of four trial statistics.

| Offscreen with GPU completion | Rebuild every frame | Refit |
| --- | ---: | ---: |
| Median index update | 0.623 ms | 0.178 ms |
| Index update p95 | 1.030 ms | 0.326 ms |
| Median frame interval | 15.330 ms | 14.330 ms |
| Frame p95 | 34.467 ms | 22.143 ms |
| Frames over 16.67 ms per 480 | 167.5 | 90.5 |

Run `tools/bench-beacon --rays`. Index time covers CPU work and submitting the tree upload. The refit path made two builds and 550 refits, including warmup. Each path projected 1,104 light maps. Median index cost fell in every pair, by 71% across the trial medians. Overall frame time improved in three pairs. System load varied, with a worst single frame of 161.55 ms on the refit path. The full frame difference includes more than the change in index cost.

| Hidden Mac window with live streaming | Previous limiter | Split limiter |
| --- | ---: | ---: |
| Median interval | 16.665 ms | 16.666 ms |
| Frame p95 | 19.017 ms | 17.509 ms |
| Swap-return interval p95 | 19.017 ms | 17.995 ms |
| Animation step error p95 | 0.026 ms | 0.110 ms |
| Frames over 18.5 ms per 480 | 45 | 16.5 |
| Worst individual interval | 39.447 ms | 36.954 ms |

Run `tools/bench-beacon --pace`. The Mac limiter reserves one twelfth of the 60 Hz period (1.39 ms) for swap and event polling. Unused time is charged to the limiter. The animation clock removes that tail when estimating request cadence. The measurement tracks the actual return from the driver separately from the paced frame boundary. It cannot measure display scanout.

The initial two 0.71.0 flights had 0 and 29 late intervals. In the latter, median swap and polling cost was 3.975 ms on late frames. An initial variable reserve improved frame p95 but raised animation step error p95 to 0.302 ms. The fixed reserve avoids adjusting request phase every frame. In the final comparison it reduced late intervals in three pairs, with higher animation variation than the previous limiter. The fourth pair had 74 late frames with the new limiter and 54 with the old. The renderer still misses the 60 Hz budget under load.

The release evidence directory includes base-1.log and base-2.log for the earlier flights, rays.log for the tree comparison, pace.log for the initial variable reserve and fixed.log for the final comparison.

#### Verification

The focused ray checks compare CPU and GPU hits, shadow segment length, visibility, instance movement, skeletal pose changes, rebuilding and refitting. A mirror test traces a second hit against an indexed glTF emitter behind the origin. Hiding that emitter from the camera preserves the reflection. Moving it or rotating the mirror removes it. A four-projector check compares reordered lights, independent cache updates and removal of stale maps.

The timing flights preceded a final camera visibility fix to the window panels in the exit shot. All 41 reference frames and the restoration image matched the corrected player byte for byte. The film uses the corrected camera visibility throughout.

## 0.72.0 verification notes

The installed Tungsten compiler still reported revision `6b0c8903`. As in 0.71.0, this release used the [isolated local toolchain recipe](#rebuilding-with-the-december-16-checkout) with the Clang backend. The shared compiler and core were left untouched. For interpreter checks the installed `tungsten-repl` image and its sidemap were copied into the temporary toolchain. The frame clock and tour specs passed compiled, interpreted and via Ruby.

The first integrated run encountered a GPU command buffer error when tracing in a scene with the planar water material. Ray texture binding now belongs to the material draw, and the GLSL traversal validates forward progress. Subsequent focused checks, all three profiles and the release recording completed without a repeat. The final camera visibility flag is independent of the probe and of the ray geometry list.

The corrected player passed all 13 Meridian checks. Packaged Tidelight matched the independent build across 57 PNG and two WAV comparisons. After `./clean`, `./check-release` verified all four checksums, both application signatures, 41 Beacon views and the editor capture in a fresh profile. The build tree remained absent. The 435 MiB release directory includes the extracted kit, its ZIP, the app archives, recording and evidence.

## Hardware rays

- [x] Build Metal acceleration structures from scene geometry and live page cuts.
- [x] Shade textured primary, shadow and reflection hits in the demo.
- [x] Measure release frame intervals and optimize the presentation path.
- [x] Verify geometry updates, materials and the fallback.
- [x] Record and verify the packaged apps, then remove disposable output.

### Beacon 0.73.0

The Metal renderer traces primary visibility, shadows and up to two specular reflections through a shared scene. In the wide reference at time zero, 255 meshes make up 2,397 instances and 1,298,104 placed triangles. The moving study ends at 2,900 instances and 1,460,070 placed triangles. These are the active streamed surfaces, including terrain skirts and objects behind the camera. The terrain source contains 8,388,608 triangles. The portable Mercury shader still uses its own 5,032-triangle index.

Compare metal.png with albedo.png to see albedo sampling switched on and off with geometry, time and alpha coverage held fixed. The close-up in bronze.png shows the two window banks behind the camera. Look along the bridge in arcade.png and at the valley in canyon.png. The recording and reference images use four samples per pixel at 1920 × 1080. Their render times are independent of the live measurements below.

#### Frame pacing

Release builds on an Apple M3 Max, using a hidden 1920 × 1080 window, 60 Hz target and one camera sample per pixel. A late frame is an application frame interval above 18.5 ms. Each Metal trial advances the same camera and animation for 270 frames, discarding the first 30. Two trials per swap policy each ran synchronous, pipelined, pipelined and synchronous passes. Policy order was adaptive, fixed, fixed, adaptive. Ranges below span the four individual p95 results. The frame clock includes streaming, encoding, limiter and swap. It cannot measure panel scanout.

| Metal at 1152 × 648, upscaled to 1080p | Late / 960 | Frame p95, ms |
|---|---:|---:|
| Fixed reserve, synchronous | 42 | 16.69–20.08 |
| Fixed reserve, pipelined | 44 | 17.04–21.33 |
| Adaptive reserve, synchronous | 64 | 17.23–25.01 |
| Adaptive reserve, pipelined | 17 | 16.91–17.67 |

The final row uses the live scheduling policy at a fixed resolution to isolate timing. It queues the current trace before waiting for the previous result and adds up to one frame of latency. At most two sets of output and instance buffers are live. Each adaptive pipelined run had a median application interval of 16.66 ms. The slowest interval reached 40.14 ms. GPU clocks and other activity vary across runs. The swap policy alone did not consistently help the synchronous renderer.

At native 1920 × 1080, an initial pair and a second set in synchronous, pipelined, pipelined and synchronous order produced the following results. All six passes used the adaptive swap reserve.

| Native 1080p | Late / 720 | Frame p95 per run, ms | CPU wait p95 per run, ms |
|---|---:|---|---|
| Synchronous | 214 | 24.79, 23.03, 23.32 | 18.68, 13.76, 13.50 |
| Pipelined | 9 | 16.84, 16.88, 17.14 | 0.97, 0.001, 0.001 |

The first synchronous run had a 101.69 ms outlier. On the repeat alone, pipelining reduced late intervals from 72 to 7 in 480 frames per mode. The longest pipelined interval was 35.96 ms. These are application timings on one development computer, with other local work running during some trials.

The live demo starts at native resolution and uses the pipelined schedule. After a sustained run of GPU times above 16.1 ms or completion waits above 4 ms, it can step down to 80% or 60%. Recovery needs 90 frames of headroom for the next pixel count. During a separate stress check with other work in progress, two automatic pipelined passes spent 192 frames at native, 288 at 80% and none at 60%. Their p95 intervals were 17.12 and 17.62 ms, with 17 of 480 over 18.5 ms. F10 locks a manual scale or returns to automatic control. Pausing gives a synchronous native four-sample reference.

For the portable optical scene, two 480-frame trials with the fixed reserve had 31 and 48 late frames and p95 of 18.91 and 19.36 ms. The adaptive reserve had 17 and 27 late frames and p95 of 18.33 and 18.59 ms. Its worst frame took 69.36 ms, including 60.06 ms in swap and event polling. The original pre-change trials had 52 and 41 late frames.

#### Cost and limits

New meshes and maps cross from OpenGL to Metal once per revision. The first wide view built 255 bottom-level acceleration structures and took 112 ms on the GPU in one cold run. The next material-only view built none. A typical moving pass refitted the instance structure about 211 times and built 144 new mesh structures in 240 measured frames as terrain pages changed. Changes to the mesh list or visibility masks rebuild the instance structure. A pose with skinning currently regenerates geometry on the CPU. Geometry edited only inside a GLSL vertex shader is outside this path.

Ray hits interpolate UVs and vertex attributes, sample mipmapped sRGB albedo and use a shared shading model. Alpha testing is limited to twelve candidates per intersection. Colored sheets continue along the incident ray with bounded transmission. Shadow rays stop after five sheets. The hardware path has its own sky and haze. Switch to the portable renderer for refractive caustics, volumetric transport and custom GLSL materials. This is a separate real-time rendering option with a GL presentation copy. Unreal Engine parity and production path tracing remain outside this release.

#### Reproduce from the Tureal source directory

```sh
./compile --release -o build/metal_flight tests/metal_flight.w
build/metal_flight
TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --bench
TUREAL_WINDOWED_CAPTURE=1 TUREAL_FIXED_SWAP=1 build/metal_flight --bench
TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --bench --native
TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --bench --auto
./compile --release -o build/paced tests/air_pacing.w
TUREAL_WINDOWED_CAPTURE=1 build/paced --glass --rays
TUREAL_WINDOWED_CAPTURE=1 TUREAL_FIXED_SWAP=1 build/paced --glass --rays
```

#### Verification

Metal API validation passed on the M3 Max. The hardware checks cover interpolated glTF texture coordinates, alpha testing, live texture edits, reflection-only geometry, instance sharing and refit, mesh replacement, empty scenes, skeletal movement, local lights and frame ownership. The flight returned to byte-identical pixels after changing cuts. The packaged demo produced five additional Metal views and restored the portable scene exactly. With Metal disabled, 41 portable views and the restoration frame matched byte for byte. The automatic resolution build reproduced all 47 frames. The controller, swap clock and tour specs passed the compiled, interpreter and Ruby lanes.

The standalone Tidelight check compared 57 images and two audio files. The demo includes both the strategy game and the editor. The Mac apps carry ad hoc signatures for local QA.

## 0.73.0 verification notes

The final archived player passed all 13 Meridian checks. The 720-frame recording contains 24 seconds of 1920 × 1080 H.264 video and 48 kHz stereo AAC. After removing the 1.3 GiB disposable tree with `./clean`, `./check-release` checked all four hashes, both ad hoc app signatures, 46 packaged reference views, exact scene restoration and the editor in a fresh profile. It left the build tree absent. The 527 MiB version directory includes the extracted kit, its 208 MiB archive, both application archives, the film and test evidence.

The installed Tungsten compiler predated changes in the shared checkout. This build used the [temporary compatible toolchain](#rebuilding-with-the-december-16-checkout) with Clang. The private copy also used `bigint_rt.w` and `strings.w` from revision `740b8852` to keep decimal parsing and its exported runtime function in sync. The copy and its compiler images were removed with the build tree. No shared compiler, runtime or core file was changed.

## Light through moving glass

- [x] Run custom Metal vertex deformation before tracing and refit dynamic geometry.
- [x] Inject, scatter and integrate lighting in a bounded world volume.
- [x] Trace refracted caustics through the moving optics with shadowed receivers.
- [x] Profile and optimize the live player and check individual effects.
- [x] Record, package and verify the demo after removing disposable output.

### Beacon 0.74.0

#### See the effects

Open `Beacon.command` on a Mac with Apple9-family hardware ray tracing and macOS 14 or later. Press **period** for the fluted lens. Use **R** to straighten the rays and **R** again to bend them. Toggle **C** to isolate the two lamps focusing on the dial, **V** to flatten the ripples and **P** to clear the air. **Comma** holds the planet. **Minus** switches the color texture at ray hits. **H** shows geometry, lighting and frame timing. **Space** holds a full-resolution four-sample view. **F10** cycles the live render scale. **Slash** switches to the portable renderer.

The 24-second film uses the same engine. It opens above the valley. The camera holds on amber glass at four seconds, with mist returning at six seconds. At eight seconds the brass dial is visible through straight transmission. Refraction returns at 10.33 seconds and caustics at 12.67. At 15 seconds the two shaped lenses and twelve ribbons begin to deform. The closing shot pulls back past the mirrored planet.

The reference views use the packaged player's native 1920 × 1080 four-sample path. For each pair below a changed pixel differs by at least 8 out of 255 in at least one RGB channel. The fractions measure the extent of each visible change.

| First view | Second view | Change | Changed pixels |
| --- | --- | --- | ---: |
| clear-air | medium | Three scattering orders | 70.33% |
| unbent | unfocused | Refracted view, both without focus | 25.09% |
| unfocused | flutes | Two caustic projectors | 34.90% |
| rigid | flutes | Deformation on both lenses and ribbons | 48.78% |
| flutes | drift | One second of animation | 59.32% |

#### Inside the renderer

Tungsten uploads the current mesh cut, poses, controls, lights and bounds. An MSL compute hook can write position, normal, UV and vertex color from a mesh-local source vertex, its index, time and four controls. It runs after skinning. Programs compile once per scene and path. The two lenses and one ribbon mesh evaluate 77,568 vertices per moving frame. Metal refits their three bottom-level acceleration structures and updates the instance tree. Primary rays, reflection rays, shadows, volume visibility and light paths see those same vertices.

A 32 × 32 × 32 half-float grid stores scattering in a box around the causeway. Each cell queries visibility to the sun, nine point lights, four moving spots and two projectors. Additional orders exchange RGB light along the six axial directions. Ray-tested transmittance is shared across each neighboring pair. Incident light, projector paths and camera segments use Beer–Lambert extinction inside the box. Primary and transmitted segments take up to 16 samples each. Reflections take up to four.

Two cones use 384 × 384 and 320 × 320 sample grids. Of the 249,856 possible slots, only samples inside the cones emit rays. Entry and exit use Snell's law. Energy is accumulated in fixed-point RGB on the GPU, then filtered and applied to opaque hits inside the receiver depth band. Lamp intensity and focus gain are independent.

The world lighting and projector maps survive camera-only changes when all scene inputs match. Identical synchronous views reuse their completed image and skip both GPU dispatch and the upload to raylib. A held one-sample lens study averaged 0.96 ms per iteration over 60 offscreen repeats with Metal validation enabled. That test excludes the live presentation limiter.

#### Frame timing on one Apple M3 Max

The release benchmark streams the first 4.5 seconds of a moving flight into a 1920 × 1080 window with a 60 Hz target and one sample per pixel. Each pass discards the first 30 of 270 frames. The order is synchronous, pipelined, pipelined, synchronous. Late means a measured interval above 18.5 ms. The pipeline can show one frame of latency. These are frame intervals and GPU timestamps, with no measurement of input-to-display latency.

| Build and mode | GPU median, ms | Frame p95, ms | Late / 480 |
| --- | ---: | ---: | ---: |
| 0.73.0 native pipeline, previous effects | 9.61 / 9.98 | 17.30 / 17.17 | 8 |
| 0.74.0 first implementation, native pipeline | 20.29 / 20.31 | 26.18 / 26.13 | 240 |
| 0.74.0 packaged shader, native synchronous | 13.69 / 13.82 | 19.66 / 20.45 | 61 |
| 0.74.0 packaged shader, native pipeline | 13.82 / 13.82 | 16.81 / 17.02 | 4 |
| 0.74.0 packaged shader, automatic pipeline | 10.07 / 13.87 | 16.96 / 16.81 | 6 |
| 0.74.0 repeat, native pipeline | 14.03 / 13.85 | 46.53 / 72.68 | 284 |
| 0.74.0 repeat, automatic pipeline | 10.39 / 10.70 | 79.78 / 47.57 | 320 |

In the first series the automatic controller held 80% (1536 × 864) throughout the first measured pipeline pass and 100% throughout the second. The worst native pipeline frame in that series was 26.16 ms. A preceding build before incident light clipping measured 16.29 / 16.47 ms GPU medians with 54 late native intervals.

The second series used the same executable with other Tureal jobs stopped. Native median render-thread CPU time rose from 2.32 / 2.41 ms to 7.85 / 8.16 ms. The longest end-of-frame call reached 109.54 ms. The automatic controller held 80% for both measured pipeline passes. Lowering pixel cost did not restore the cadence. The trace does not identify the cause of those CPU and presentation spikes. Sustained 60 fps remains an open target.

Isolating each feature on the first implementation gave median native GPU times of 20.73 ms without mist, 20.71 without focus and 14.52 with straight transmission and no focus. That directed the work toward repeated glass intersections. Moving to the rear interface before tracing onward avoids crossing the displaced front twice. Opaque shadow rays now skip material evaluation, translucent shadows skip surface shading and secondary rays use shorter integration loops.

#### Scope

This is a Mac rendering study. It uses a single bounded homogeneous medium, isotropic scattering and finite ray budgets. Snell transmission approximates a sheet with a shaped entrance and a flat exit aligned to the original triangle. The shader skips geometry inside that thickness. It does not solve nested solids. Up to four caustic projectors illuminate depth bands chosen by the author. The result is additive and can leak across surfaces in the same band. Each Metal deformation program preserves topology and runs once per node mesh, shared by its placements. Custom GLSL needs a separate Metal implementation. Skinning still runs on the CPU and the completed image passes through raylib. Other GPUs retain the portable renderer. The apps use ad hoc signatures for local testing. No equivalent Unreal benchmark or storefront certification was performed.

#### Reproduce the study from the source tree

Use a matching Tungsten toolchain and the native prerequisites described in the README. Run from the bit directory with the GPU free.

```sh
./compile --release -o build/hardware tests/hardware.w
./compile --release -o build/metal_transport tests/metal_transport.w
./compile --release -o build/metal_flight tests/metal_flight.w
MTL_DEBUG_LAYER=1 build/hardware
MTL_DEBUG_LAYER=1 build/metal_transport
MTL_DEBUG_LAYER=1 build/metal_flight --effects
build/metal_flight
TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --bench --native
TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --bench --auto
```

Append `--dry`, `--no-focus`, `--straight` or `--rigid` to the benchmark to isolate a feature. `--pair` runs one pass of each presentation mode.

#### Verification

Metal API validation passed for indexed UV deformation, texture replacement, alpha tests, pose updates, scene replacement, cached views, independent shader controls on shared sources and switching a hook off. One 128 × 128 projector raised the red value at the test receiver from 79 to 229. The tests checked a second projector, zero gain, unit index of refraction, receiver depth rejection, shadowing and a moving blocker. Increasing the scattering order from one to four raised the RGB byte sum from 17,801,870 to 18,418,693. Moving the blocker clear restored every pixel.

The packaged demo produced 53 comparison views and restored the first portable view exactly. With Metal disabled, 41 views and the restoration frame matched byte for byte. The encoded film decoded completely. Six matches against independent captures above the captions measured 0.977–0.994 structural similarity. The controller, frame timing and tour specs passed on compiled, interpreted and Ruby Tungsten. Packaged Tidelight matched the standalone game across 57 PNG and two WAV files.

The strict Meridian test passed all 13 checks in isolation. A concurrent run during recording had one green-channel difference (59 to 58 at pixel 1887, 88) in a restored OpenGL Orrery detail frame. A new diagnostic repeated the 192-cluster, overlay, root and restored sequence three times with final readback and three times with intermediate views. All those checks passed, including the nine samples of sun, mirror, HDR camera and display output in the instrumented runs. Three moving-object restorations passed too. The cause of the original one-level discrepancy remains open. The exact comparison is unchanged.

```sh
./compile --release -o build/orrery_restore tests/orrery_restore.w
build/orrery_restore --detail
build/orrery_restore --detail --layers
```

## 0.74.0 verification notes

The 227 MiB Mac kit and 42 MiB film are under `releases/0.74.0/`. The 558 MiB version directory also contains an extracted kit, the individual apps as archives and diagnostic logs. The logs labeled `base`, `first`, `shipped` and `repeat` correspond to the comparison above. The initial Orrery mismatch is recorded in `evidence/check-meridian-concurrent.log`, with subsequent checks in `check-meridian.log` and `orrery-detail.log`.

After cleaning the 1.2 GiB build tree, `./check-release` verified the four checksums and both ad hoc signatures, reproduced all 53 packaged views, restored Beacon and matched the editor in a fresh profile. No build tree remained. The temporary [compatible toolchain](#rebuilding-with-the-december-16-checkout) was removed too. It used an older BigInt division implementation alongside the compatible runtime files because the installed compiler and the shared working tree were out of sync. The shared compiler, runtime and core were left intact.

## Solid glass and drifting fog

- [x] Profile presentation and remove the Metal frame upload from the live path.
- [x] Integrate heterogeneous fog along eye, light and projector rays.
- [x] Trace solid glass interfaces, including interior reflection and absorption.
- [x] Update the controls, comparisons and film, then measure the complete flight.
- [x] Verify the archived release after clearing disposable output.

### Beacon 0.75.0

#### What to look for

Open `Beacon.command` on a supported Mac. Press **period** to hold a close-up of the fluted lens. Press **O** to switch between the sheet and the closed lens. Watch the brass dial and the colored edges. Try **R** for straight rays, **C** to isolate the caustics and **V** to remove the waves. **Y** switches between uniform mist and drifting ground fog. **P** clears the air. Press **period** again to fly, **H** for timings or **Slash** for the portable path.

The 24-second film uses the packaged player. At 3.5 and 5.5 seconds the same arch appears in uniform and layered fog. At 7.5 seconds the density field moves while the lamps and camera stay fixed. At ten seconds the camera holds on a thin sheet. At 12.33 seconds the lens gains a rim and curved back. Both surfaces move from 14.67 seconds. The film uses offline, full-resolution frames. The live player trades resolution for time while moving and switches to four samples per pixel at native resolution when paused.

#### How the optics work

Metal samples a periodic 40³ half-float density texture in a bounded world volume. The lattice uploads once. Each gust changes a three-component offset. Local extinction controls the attenuation of incident light, projected rays and camera segments, including reflections and refractions. Three scattering orders exchange light across six axial directions. The field has finite resolution and uses isotropic scattering.

Two closed lenses and the ribbons deform 98,304 vertices per moving frame. The ray tracer follows the deformed boundaries for both the camera and the two caustic projectors. It tracks the medium between crossings, applying Beer–Lambert absorption over the distance traveled, Snell refraction and total internal reflection. The projectors use 384² and 320² sampling grids.

Each solid needs outward winding and a closed mesh within one instance. The stack holds four volumes with the most recently entered one taking precedence. Rays can start inside one solid. The shader limits traversal to 14 steps, uses an approximate Fresnel term with a single scene lookup at the primary entrance and traces straight shadow rays. Caustic receivers still use authored depth bands. Portable rendering keeps sheet optics.

#### Frame ownership and pacing

Previously a scale change waited for both Metal submissions, dropped the queued pose and showed the next pose twice. The compositor now presents the pending pose at its original resolution while the next one renders. The copy fallback reads the dimensions of the completed image too. A changed aspect ratio, renderer switch or pause still drains old work. A regression test switches between 100%, 60% and 100% with different scene content, then pauses. It reproduced the lost pose and now passes byte for byte on both display paths.

The shared path rotates up to three IOSurfaces, with completion checks before GL sampling and fences before Metal reuse. It avoids copying 8,294,400 bytes to the CPU and uploading them again for each 1080p frame. The full-resolution lens matched the copy fallback exactly. Moving frames can display the previous submission. A held image needs no additional ray dispatch.

To measure the transition, the release test alternates 60% and 70% every 12 frames. Each run contains 20 measured changes. The order was original, revised, original, revised. Both versions used the same shader and shared surfaces.

| Scale change frames only | Late / 40 | Median Metal wait in each run | p95 frame interval in each run |
| --- | ---: | ---: | ---: |
| Drain both submissions | 23 | 13.069 / 13.032 ms | 26.215 / 33.714 ms |
| Preserve the queued pose | 4 | 0.001 / 0.001 ms | 19.003 / 20.016 ms |

Across all 480 intervals of that stress test, the original had 38 late frames and the revision had 38. The improvement was concentrated at scale changes. The longest interval fell from 35.45 to 25.45 ms. Other frames still encounter GPU and driver stalls.

#### Live flight on an Apple M3 Max

The 60 Hz benchmark uses a hidden 1920 × 1080 window with real swaps and event polling. It streams the first 4.5 seconds of the camera flight at one sample per pixel. Each pass discards the first 30 of 270 frames. Late means an end-to-end interval over 18.5 ms. The test records the host frame boundary after any remaining limiter sleep, the interval between swap requests and the interval between swap returns. None measures panel scanout or input latency.

The controller starts at 80% per dimension. It reduces scale in ten-point steps down to 60% after sustained GPU or queue pressure. At 90% or above, severe pressure can drop two steps. Recovery needs 90 accumulated samples with enough projected headroom. **F10** cycles manual 60%, 80%, 100% and automatic control.

Each series runs synchronous, pipelined, pipelined, synchronous. Both automatic series spent all measured frames at 60% per dimension (1152 × 648). The two entries in each timing column are separate 240-frame passes. Results include the full glass, density, illumination, deformation and caustics workload.

| Mode | Median GPU ms | Frame p95 ms | Swap return interval p95 ms | Late / 480 |
| --- | ---: | ---: | ---: | ---: |
| Automatic, synchronous | 11.23 / 11.34 | 24.11 / 23.59 | 24.30 / 25.85 | 131 |
| Automatic, pipelined | 12.08 / 12.25 | 20.36 / 19.38 | 22.07 / 23.79 | 41 |
| Repeat, synchronous | 11.11 / 11.38 | 18.99 / 22.64 | 21.16 / 24.71 | 70 |
| Repeat, pipelined | 11.48 / 11.65 | 16.92 / 17.11 | 18.63 / 20.03 | 3 |
| Native 1080p, pipelined | 28.44 / 26.96 | 35.86 / 34.53 | 35.86 / 34.53 | 472 |

Across the two automatic series, pipelining gave 44 late frames in 960 against 201 in 960 synchronous. The median pipelined interval stayed between 16.66 and 16.69 ms. The worst pipelined frame reached 28.52 ms and the longest gap between swap returns reached 34.58 ms. Machine load varied between runs. A stable native 60 fps remains out of reach in this scene. The previous 0.74.0 workload on this Mac measured 13.79 / 13.84 ms median GPU at 1080p on a different day, with thinner optics and a smaller uniform medium.

With the old copy path and previous pacing enabled together, the automatic pipeline used 4.09 ms median render-thread CPU time over 240 frames, with 12 late. The shared path used 1.84–2.01 ms median CPU time in the four automatic passes. The CPU clock excludes sleep. Both settings and host load differed, so the timings do not isolate the effect of a single change.

The live Metal path aims to swap 6.25 ms before the 60 Hz deadline and waits out any remaining time after polling. The window thread requests interactive scheduling only while playing in the foreground or benchmarking. Two additional comparisons used alternating runs with 9.375 ms and 6.25 ms allowances in reverse order on the second pair. The longer allowance reduced late host intervals from 14 to 8 in 480. Its p95 swap return intervals were 20.88 / 19.21 ms, versus 18.52 / 19.03 ms with 6.25 ms. The release keeps 6.25 ms to favor steadier swap returns.

#### Reproduce from the bit directory

Use a matching Tungsten toolchain and the native prerequisites from the README. Run the profiles separately.

```sh
./compile --release -o build/hardware tests/hardware.w
./compile --release -o build/metal_flight tests/metal_flight.w
MTL_DEBUG_LAYER=1 build/hardware
MTL_DEBUG_LAYER=1 TUREAL_COPY_TRACE=1 build/hardware
MTL_DEBUG_LAYER=1 build/metal_flight --effects
TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --bench --steps
TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --bench --auto
TUREAL_WINDOWED_CAPTURE=1 build/metal_flight --bench --native
TUREAL_WINDOWED_CAPTURE=1 TUREAL_COPY_TRACE=1 TUREAL_LEGACY_TRACE_PACING=1 build/metal_flight --bench --auto --pair
```

The two focused Metal tests are `tests/metal_solids.w` and `tests/metal_transport.w`. Compile them with the same release flags. The solid test measured red values of 200, 108 and 41 through zero, one and two world units of glass. It also checked an air cavity, an opaque object inside a solid, a camera starting inside glass, total internal reflection and colored projector shadows. The medium test verified vacuum, unit-density equivalence, advection without re-upload, replacement and removal. The frame statistics and tour specs passed on compiled, interpreted and Ruby Tungsten.

#### Film and reference views

The packaged player produced 56 comparison views and restored its starting view exactly. The 24-second H.264 film contains 720 frames at 1920 × 1080 and a 48 kHz stereo AAC score. The entire film decoded without error. Above the captions, frames 142, 201, 331, 402 and 485 matched the corresponding uniform fog, layered fog, sheet, solid lens and moving lens captures at 0.973–0.994 structural similarity.

A changed pixel differs by at least 8 out of 255 in one RGB channel. These comparisons measure how much of the picture changes. The sheet uses a fixed thickness and tint, while the solid uses absorption per world unit.

| First view | Second view | Change | Changed pixels |
| --- | --- | --- | ---: |
| uniform | medium | Replace uniform density with the lattice | 62.49% |
| clear-air | medium | Add light transport in fog | 86.66% |
| medium | gust | Shift only the density field | 46.89% |
| sheet | flutes | Switch to the closed solid | 48.12% |
| unfocused | flutes | Enable refractive caustics | 33.33% |
| rigid | flutes | Enable shader deformation | 53.03% |
| flutes | drift | Advance the scene one second | 77.53% |

All 13 Meridian checks passed. Disabling Metal reproduced the 41 portable views and the restored frame byte for byte. Running Tidelight from its archive matched 57 PNGs and two WAV files from the standalone build.

This local Mac kit uses ad hoc signatures. It has no equivalent Unreal comparison, other-platform validation, notarization or Steam certification.

## 0.75.0 verification notes

The 247 MiB kit and 50 MiB film are in `releases/0.75.0/`. The 606 MiB version directory includes the extracted kit, both app archives and measurements. The logs in `evidence/` include `before-steps`, `after-steps` and their repeats for the resolution change test, `shipped-auto`, `repeat-auto`, `shipped-native` and `shipped-copy-auto` for the flight, and `timing-*` for the swap schedule comparison.

The build used the [private compatible toolchain](#rebuilding-with-the-december-16-checkout) including the matching division primitives. The installed compiler and four selected source files matched the recorded recipe. Their hashes are in `evidence/toolchain.log`. The shared toolchain was left intact.

After `./clean` removed 1.2 GiB including the temporary toolchain, `./check-release` verified four SHA-256 checksums, both ad hoc signatures, 56 matching Beacon images, exact restoration and the editor view from a fresh profile. The build directory stayed absent. Earlier releases and the pinned downloads were preserved.

## Native Metal flight

- [x] Measure a fixed-resolution release build and isolate the heavy passes.
- [x] Optimize ray tracing and presentation, then test a full circuit at native resolution.
- [x] Update Beacon, validate the packaged film and player, and clear the build tree.

### Beacon 0.76.0

Open `Beacon.command` to fly. **H** shows the actual traced dimensions and timings. Press **I** in motion to compare the two shaders at one sample per pixel. **Space** pauses at a four-sample native reference. **I** while paused shows the same pose with the live shader at one sample. **F10** cycles Auto, 60%, 80% and native. The player starts at native and only Auto responds to GPU pressure by changing resolution.

#### What changed

Each 1920 × 1080 live frame starts 2,073,600 camera rays. The live shader keeps textured hits, cutouts, colored shadows, both surfaces of the glass, the deformed lenses and ribbons, two caustic projectors and three scattering orders in a 40³ drifting medium. It integrates at most eight fog samples per primary segment, down from sixteen. Strong mirrors trace a single textured scene hit with simplified sunlight and haze. Weaker mirrors reflect a dim sky and glass uses sky for its Fresnel sheen. These choices lose reflected detail, especially in the brass and glass. Reference shading retains two mirror continuations and the extra scene lookup at the first glass surface.

The engine specializes both Metal pipelines at startup. A shader switch can reuse unchanged light volumes and photon maps but invalidates the final color image. One submitted frame can be in flight while the previous one is displayed. The dedicated Metal window skips the compositor’s 4× multisample resolve. That resolve covered the full-screen triangle and could do nothing for the edges inside the ray-traced image.

#### Test conditions

Apple M3 Max, macOS 27.0.1, raylib 6.2.0, release builds. The benchmark uses a hidden window with real swaps and event polling, with audio off. It discards 30 warm-up frames. The camera follows a fixed sequence of poses while scene pages stream. GPU time comes from completed Metal command buffers. Host intervals include the 60 Hz limiter. A late host frame exceeds 18.5 ms, while the GPU budget is 16.67 ms. Swap returns include driver and event processing. None of these clocks measures panel scanout.

An early window request for 1920 × 1080 produced only 1800 × 1080 on this desktop. The Mac launcher now sizes the window using its measured pixel ratio. The benchmark checks the viewport and drawable at startup and the completed Metal dimensions on every frame. All timing tables below use verified 1920 × 1080. Treat older unverified window sizes as requests.

#### Where the time went

The first two rows compare one-sample shaders over the same 240 moving frames. The last two compare the live shader over 1,800 frames with and without the redundant resolve. These runs use the standalone Metal flight test. The packaged player also draws its opening overlay.

| Flight test | Mean fps | GPU median / p95 ms | Host p95 / worst ms | Swap return p95 ms | Late frames |
| --- | ---: | ---: | ---: | ---: | ---: |
| Reference opening | 33.54 | 29.46 / 34.52 | 36.18 / 45.49 | 36.18 | 240 / 240 |
| Live opening | 59.96 | 12.66 / 16.07 | 17.15 / 24.86 | 19.83 | 6 / 240 |
| Live circuit with resolve | 59.99 | 10.97 / 16.36 | 17.24 / 28.01 | 21.63 | 45 / 1,800 |
| Live circuit without resolve | 59.99 | 10.23 / 15.58 | 17.02 / 26.02 | 19.02 | 13 / 1,800 |

The window requests a swap 6.25 ms before its deadline. In two 30-second player trials at this setting, 55 and 8 frames were late. An 8.33 ms allowance between those trials gave 27 late frames and a higher p95 swap return interval of 24.25 ms versus 21.77 and 22.56 ms. Load varied substantially across trials. The release keeps the 6.25 ms allowance.

#### Packaged player over 90 seconds

Run `Profile Beacon.command` for one 30-second circuit. For the longer run, open Terminal in the kit directory and run the command below. The executable checks every completed image for native size and the live preset. It also checks for active deformation, fog, caustics and stale image reuse.

```sh
./Meridian.app/Contents/MacOS/meridian --benchmark-beacon --sustain
```

The player extracted from the Mac archive averaged **60.00 fps over 5,400 frames**. All eighteen five-second sections rounded to 60.00 fps. The slowest rolling window of 60 frames averaged 59.75 fps. Five host intervals exceeded 18.5 ms, all isolated. The longest lasted 21.25 ms.

| Interval in milliseconds | Median | p95 | p99 | Worst |
| --- | ---: | ---: | ---: | ---: |
| Host frame | 16.67 | 16.89 | 17.21 | 21.25 |
| Metal commands | 13.77 | 17.42 | 18.91 | 22.21 |
| Swap requests | 16.67 | 16.68 | 16.72 | 22.89 |
| Swap returns | 16.66 | 18.18 | 19.77 | 26.13 |
| Waiting for Metal | 0.001 | 4.27 | 8.27 | 16.96 |

Overlapping rendering and presentation absorbed much of the variation. 476 Metal frames exceeded the 16.67 ms budget. The sustained average on this machine leaves room for occasional hitches. A visible desktop, streaming software, audio and other GPU workloads can change the result.

#### Looking at image quality

Compare `Reference/live.png` with `Reference/flutes.png`, then `live-motion.png` with `drift.png`. Each pair holds the lens and camera pose fixed. The live views use one sample and the still references use four. In a separate comparison with **both** modes at one sample per pixel, structural similarity ranged from 0.921 to 0.972 across eight poses. Switching back to reference restored the original bytes in all eight cases.

The stereo film runs at 30 fps and lasts 24 seconds. The opening and the moving shot from 14.67 seconds use live shading. The middle shots show the four-sample reference, first with changing fog, then with a thin sheet and a closed lens. Use the player for performance measurements.

#### Verification

The Metal validation layer passed the hardware, solid-glass, lighting and animation checks. The shared-image and CPU-copy paths both passed the scene tests. The frame clock, resolution controller and camera tour passed the compiled, interpreter and Ruby specs.

All 56 previous Beacon comparison frames matched 0.75.0 byte for byte. Two new live views bring the total to 58. The packaged player exported 720 video frames at 1920 × 1080 with a 48 kHz stereo soundtrack. Five decoded frames above the captions scored 0.972 to 0.994 structural similarity against independent captures of uniform mist, drifting fog, the sheet, the closed lens and live motion.

The packaged Meridian player passed all 13 checks. With Metal disabled, all 41 portable views and the restored frame matched exactly. The Tidelight game and editor produced the same 57 PNGs and two WAV files as the standalone release build.

This kit is signed ad hoc for local testing on Apple silicon. It has no notarization or Steam certification. These measurements cover Beacon on one Mac. They do not establish performance or feature parity with Unreal.

## 0.76.0 verification notes

`releases/0.76.0/` contains the 260 MiB kit, 54 MiB film, two app archives, extracted kit and evidence, totaling 639 MiB. The 90-second run is in `evidence/packaged-flight.log`. Running `Profile Beacon.command` from the extracted kit independently averaged 60.00 fps for 1,800 frames. The slowest 60 averaged 59.60 fps. Four isolated host frames exceeded 18.5 ms, with p95 of 17.18 ms across all frames and a worst interval of 23.40 ms. See `evidence/launcher.log`.

The shader comparison uses `native-reference.log` and `native-interactive.log`. The compositor comparison uses `native-circuit.log` and `nomsaacircuit.log`. The pre-fix trials are separate in `size-diagnostics/`. The image sheet in `evidence/reference-left-live-right.png` shows the reference on the left and the live preset on the right.

I used the [private toolchain recipe](#rebuilding-with-the-december-16-checkout), including the matching exception helpers. Compiler and source hashes are in `evidence/toolchain.log` and `evidence/source.sha256`. The shared compiler and core were left intact.

After `./clean` removed the 1.1 GiB build directory, `./check-release` verified all four SHA-256 checksums, both app signatures, executable launchers, 58 matching views including both native live captures, exact restoration and the editor in a fresh profile. The build directory stayed absent.

## Reference Metal with audio

- [x] Establish reference timings and verify stereo output in the benchmark.
- [x] Optimize the reference renderer and check image parity and pacing.
- [x] Rebuild Beacon and validate the Mac kit after cleaning.

### Beacon 0.77.0

Open `Beacon.command` for the original close flight or `Valley.command` for a wider pass along the causeway. **U** changes cameras, **H** shows the traced resolution, shader, sample count and GPU timing, and **M** mutes the score. Both launchers start at native scale with reference shading and music. **I** compares the lighter live shader at the same one sample per pixel. **Space** holds a four-sample reference. **F10** cycles Auto, 60%, 80% and native. Only Auto varies scale in response to GPU time.

#### Results on the M3 Max

The close flight still falls short of sustained 60 fps. The wider flight is closer. Both use the same scene, lighting and animation. Each row covers all three consecutive laps of the player extracted from the Meridian archive on macOS 27.0.1 with raylib 6.2.0.

| Metric over 5,400 frames | Beacon | Valley |
| --- | ---: | ---: |
| Mean fps | 58.07 | 59.74 |
| Slowest rolling 60 frames, fps | 47.51 | 49.46 |
| Host frames above 18.5 ms | 750 | 59 |
| Longest run above 18.5 ms | 40 | 21 |
| GPU frames above 16.67 ms | 1,389 | 272 |
| Host median / p95 / p99 / worst, ms | 16.67 / 20.46 / 23.16 / 26.59 | 16.67 / 16.98 / 19.00 / 38.41 |
| GPU median / p95 / p99 / worst, ms | 12.47 / 20.16 / 21.68 / 24.96 | 11.47 / 16.71 / 21.91 / 41.82 |
| Swap request / return p95, ms | 20.17 / 20.46 | 16.68 / 18.42 |
| Wait for Metal p95, ms | 18.22 | 4.53 |
| Mix p95, ms | 0.133 | 0.096 |
| 48 kHz stereo frames consumed | 4,464,000 | 4,338,720 |
| Audio underrun frames | 0 | 0 |

On Beacon, the first and last five seconds of each lap accounted for 749 of 750 late frames. The middle twenty seconds of every lap averaged 60 fps. On Valley, 53 of 59 late frames fell in the last five seconds of the first two laps. Load varies even at identical camera positions. GPU work can overlap the preceding frame's presentation, so a long GPU interval need not cause a late host frame.

#### How to reproduce

Open `Profile Beacon.command` or `Profile Valley.command` for one lap. For the runs above, use these commands in the kit directory, one at a time.

```sh
./Meridian.app/Contents/MacOS/meridian --benchmark-beacon --sustain
./Meridian.app/Contents/MacOS/meridian --benchmark-valley --sustain
```

The benchmark discards 30 warm-up frames and advances the camera by 1/60 second per frame. A lap always visits 1,800 poses and can take longer than 30 seconds. Use `--opening` instead of `--sustain` to isolate the first 300 poses. The hidden window swaps and polls input. The benchmark verifies the viewport and drawable, checks each returned frame for native 1920 × 1080 reference shading, deformation, fog and caustics, and rejects cached images. The limiter targets 60 Hz. GPU time comes from completed Metal command buffers. Host and swap intervals cannot establish physical panel timing.

The game mixes the score after the first render so shader compilation cannot drain the initial audio queue. The benchmark uses the same score and Core Audio output path. It fails if the device cannot open, if the callback consumes no frames or if the PCM queue underruns during measurement.

#### Reference shading

Every frame launches 2,073,600 camera rays with up to 14 interactions, two mirror continuations with direct lighting and shadows, a scene reflection at the first glass entrance and up to 16 fog samples per primary segment. The scene deforms 98,304 vertices, drives two caustic projectors and computes three scattering orders in a drifting 40³ medium.

The new single-sample shader handles closed glass and opaque shadow casters. It can determine which side of a glass boundary a shadow ray hit from Metal's triangle winding and skip reconstructing the visible material. It tracks nested media for absorption. The renderer checks every instance, including off-camera casters. Cutouts, thin refraction, blended shadow casters outside solids and four-sample views use the general pipeline. Set `TUREAL_GENERAL_TRACE=1` to force that pipeline for a comparison.

An earlier 1,800-frame run on the original reference shader averaged 56.26 fps with a GPU p95 of 22.90 ms. The optimized development build averaged 57.76 fps with a GPU p95 of 20.63 ms. The table below isolates the shader switch in the same packaged binary, with the same stereo flight and 1,800 poses in each run. These are separate trials and subject to variation in machine load.

| Beacon pipeline | Mean fps | Slowest 60 frames, fps | GPU median / p95 ms | Host p95 ms | Late frames |
| --- | ---: | ---: | ---: | ---: | ---: |
| General | 54.43 | 40.62 | 15.51 / 24.19 | 24.55 | 528 |
| Specialized | 57.56 | 47.49 | 12.42 / 20.70 | 21.35 | 285 |

Rebuilding moving meshes every frame increased median GPU time in the 300-frame opening from 18.47 to 20.41 ms. The release keeps mesh refits. A separate experiment treating every shadow caster as opaque still took 18.02 ms at p95. Eliminating mirror continuations reduced GPU time substantially but removed visible reflections. Both experiments were discarded. The remaining work is concentrated in the reflected and transmitted paths through the moving glass.

#### Image checks and film

Seven of eight 1080p poses matched the original reference shader byte for byte. In the remaining pose, at 15 seconds, one color channel in one pixel differed by 1/255. Comparing the two pipelines in the new build reproduced this result. Switching to the live shader and back restored all eight images exactly. Separate tests covered colored shadows through both sides of a solid, nested media, internal reflection, refraction, volume scattering, projector caustics, alpha cutouts, deformation and the CPU-copy presentation path.

The stereo film lasts 24 seconds at 30 fps. It opens over Valley and switches to the moving lens at 14.67 seconds. Both shots use one-sample reference shading. The held comparisons of fog and glass use four samples. Six decoded frames above the captions scored 0.969 to 0.994 structural similarity against independent captures. The film was recorded offline.

All 58 previous captures matched the last release byte for byte. Compare `Reference/reference.png` with `live.png` and `reference-motion.png` with `live-motion.png` for matched one-sample views. The four-sample counterparts are `flutes.png` and `drift.png`. The new `valley.png` shows the wider route at one second.

Meridian passed 13 package checks. With Metal disabled all 41 portable captures and the restored frame matched. Tidelight matched the standalone release across 57 images and two WAV files. The audio tests covered reopening the device and moving a million stereo frames through the queue. Timing and camera tests passed with the compiler, interpreter and Ruby implementation.

This is an ad hoc signed local test kit for Apple silicon. It has no notarization or Steam certification. These tests measure one scene on one Mac and do not establish parity with Unreal.

## 0.77.0 verification notes

The saved release occupies 698 MiB in `releases/0.77.0/`, including the 284 MiB kit, 67 MiB film, app archives, extracted kit and evidence. The [pacing chart](releases/0.77.0/evidence/frame-pacing.png) uses the 300-frame sections in `evidence/packaged-flight.log` and `evidence/packaged-valley.log`. The [filmstrip](releases/0.77.0/evidence/filmstrip.png) includes both moving shots and the held comparisons.

The two extracted profile launchers independently averaged 57.43 fps on Beacon and 59.63 fps on Valley for one lap each, without audio underruns. The slowest 60 frames averaged 47.06 and 50.68 fps respectively. See `launcher.log` and `valley-launcher.log` in the evidence directory. The same-binary comparisons are in `general.log` and `optimized.log`. The opening experiments are separate in `experiments/`. Some of those runs deliberately removed lighting work to measure cost.

The [private toolchain recipe](#rebuilding-with-the-december-16-checkout) with matching exception helpers produced the same compiler and core hashes as 0.76.0. The shared toolchain stayed intact. See `toolchain.log` and `source.sha256`. Run `tools/check-metal-reference` to reproduce the general and specialized shader comparison in `parity.log`. It checks both pipeline selections and accepts fewer than 0.001% differing RGB values per pose with a maximum error of one level.

After `./clean` removed the 1.4 GiB build directory, `./check-release` passed with four SHA-256 checksums, both ad hoc signatures, all four flight and profile launchers, 61 matching Beacon views, exact restoration and a fresh editor profile. The build directory stayed absent. See `evidence/clean-release.log`.

## Metal close-up performance

- [x] Measure reflection and transmission costs in Beacon's opening.
- [x] Optimize native reference rendering and compare both shaders.
- [x] Profile three laps with audio, package the updated demo and verify it after cleanup.

### Beacon 0.78.0

Beacon reached **58.85 fps** over three laps of the original close flight on an Apple M3 Max. The slowest 60 consecutive frames averaged **52.76 fps**. The target of a sustained 60 fps remains open.

| Measurement | Inline | Batched |
|---|---:|---:|
| Three laps, 5,400 frames | 57.48 fps | 58.85 fps |
| Close sections, 1,800 frames | 53.03 fps | 57.17 fps |
| Middle sections, 3,600 frames | 60.00 fps | 59.73 fps |
| Slowest 60 consecutive frames | 46.66 fps | 52.76 fps |
| Host intervals over 18.5 ms | 927 | 325 |
| Longest run over 18.5 ms | 86 frames | 4 frames |
| Host p95 / p99 | 21.134 / 23.529 ms | 18.882 / 23.384 ms |
| Worst host interval | 56.465 ms | 74.793 ms |
| GPU median / p95 | 12.317 / 20.793 ms | 11.966 / 18.380 ms |
| GPU over 16.67 ms | 1,541 frames | 1,133 frames |
| Audio mix p95 | 0.140 ms | 0.140 ms |
| Nonzero stereo frames consumed | 4,509,120 | 4,404,480 |
| Audio underrun frames | 0 | 0 |

The same packaged release ran once per mode on macOS 27.0.1 with raylib 6.2.0. The batched run went first. Each used 30 warm-up frames and 5,400 measured poses in a hidden window with swaps and event polling. All measured images used native 1920 × 1080 reference shading, one primary sample, full secondary lighting, animated geometry, variable fog and caustics. The score, PCM queue and 48 kHz stereo device were active. Both runs used `TUREAL_QUIET_PROFILE=1`, which silences the monitor in the device callback after counting nonzero samples. Host intervals include presentation waits. Physical display timing and audible output were not measured.

The close sections cover 25–30 and 0–5 seconds of each lap. Their rates use elapsed times estimated from the rounded 300-frame sector rates. Batching raised the close rate by 7.8% and reduced late close frames from 913 to 245. The approach at the end of each lap still took the most GPU time. Those three return sections accounted for 645 of 1,133 GPU misses. In the middle sections the batched run had more late frames than the control. Sector 14 had the 74.793 ms host interval even though its slowest GPU frame took 16.664 ms. The cause of that stall remains unresolved. The comparison includes that stall, and system load can vary between runs.

The renderer batched 3,345,349,298 shadow rays. The busiest frame used 859,503 of 1,048,576 slots. No rays overflowed the queue during the three laps.

#### What changed

The camera traces the same reflection paths, refraction, internal reflection, fog and two projectors. At a closed glass interface it skips color, mip and texture work that the transmission code never reads. The ray that supplies the reflection on that glass still reads the material of the object it hits.

A shadow ray used to run inside the path that generated it. In an instrumented opening frame, shadow intersections occupied 1.658 of 4.867 available SIMD lane slots per pixel, about 34%. For a group with 19 or fewer participating lanes, the GPU now packs the shadow queries together and traces them in a second pass. A final pass adds visible light to each pixel before tone mapping. The GPU determines the work count without a CPU round trip. The default 1080p queue and pixel storage share 75.64 MiB between submissions. Overflow rays run immediately on their original path.

The 300-frame opening had a GPU p95 of 21.22 ms in one baseline run. Removing weaker reflections for diagnosis reduced it to 11.12 ms. Straightening glass in a separate trial reduced it to 14.83 ms. Disabling shadow queries brought it to 11.61 ms. These costs overlap. The release keeps all three effects. Deferring the last mirror bounce or batching every shadow did worse than batching sparse shadows in the trials.

#### How to compare

Open `Beacon.command` and press **H** for the frame timings and batched ray count. **Z** switches between inline and batched rendering during reference flight. **Profile Close-Up.command** measures 600 poses across the lap boundary. **Profile Sustained.command** measures three laps. To run the inline control from Terminal in the kit folder, use `TUREAL_INLINE_SHADOWS=1 "./Profile Sustained.command"`.

The 24-second stereo film opens on the moving Beacon approach. It compares fog density, animated fog, the thin sheet and the solid lens. At 14.67 seconds the camera moves along the fluted glass. Both moving reference shots use a single sample per pixel. Held shots use four samples. The film was recorded offline at 30 fps.

#### Image and audio checks

Across eight 1920 × 1080 poses, the general and specialized shaders differed in 11 RGB channel values in total. Each differed by one level out of 255. Returning from live shading restored all eight reference images exactly. One earlier experimental comparison showed a larger difference at a single pixel at the 15-second pose. Its cause is unknown. It did not recur in the release comparison, which used the original tolerance.

A one-ray queue forced 836,499 shadow rays back onto the inline path at the opening pose. That image and the default queue image both matched inline rendering exactly. The separate fixed lens inspection can exceed the default queue size. With mist and caustics on, 246,665 rays in that view ran inline after the queue filled. The three-lap timings cover the original moving flight.

Of the previous release's 61 views, 58 stayed byte-identical. Three single-sample views changed by six RGB channel values in total, each by one level. The 62nd view is the opening approach. Six frames from the encoded film scored 0.969–0.994 structural similarity against their stills above the captions. The audio queue also passed a concurrent ordering test over one million stereo frames.

## 0.78.0 verification notes

The [measurements](releases/0.78.0/Beacon-0.78.0/Measurements.md), [frame pacing chart](releases/0.78.0/evidence/frame-pacing.png) and [filmstrip](releases/0.78.0/evidence/filmstrip.png) accompany the Mac kit. From `releases/0.78.0/evidence` run `ruby summary.rb` to compare `packaged-inline.log` and `packaged-flight.log`. The extracted kit's profile launchers independently measured 59.22 fps over one full lap and 57.87 fps over the 600 closest poses, both with zero audio underruns. See `launcher.log` and `close-launcher.log`.

I used the [private toolchain recipe](#rebuilding-with-the-december-16-checkout) with the same compiler and five matching core files as 0.77.0. The shared toolchain stayed intact. The hashes are in `toolchain.log` and `source.sha256`. The shader comparison, overflow, transport and solid glass tests passed, as did Metal API validation and the copy path. The portable renderer reproduced 41 captures and the restored frame. Meridian passed 13 checks. Tidelight matched 57 PNGs and two WAVs.

The 732 MiB local release includes a 296 MiB kit, the extracted demo, a 75 MiB stereo film, the app archives and 2 MiB of evidence. After `./clean` removed 1.3 GiB of build output, `./check-release` verified all four checksums, both ad hoc signatures, six Beacon and Valley launchers, 62 matching Beacon views, exact restoration and the editor from an empty profile. The build directory stayed absent. See `evidence/clean-release.log`.

## Beacon host and GPU pacing

- [x] Profile the frame stages and isolate host delays.
- [x] Optimize close-up rendering at native reference quality and compare images.
- [x] Profile the packaged demo, verify the archive and remove build output.

### Beacon 0.79.0

**The final kit averaged 53.71 fps over three laps on an Apple M3 Max.** The slowest 60 consecutive frames averaged 41.60 fps. The close views remain GPU limited and some host intervals still spike. The sustained 60 fps target remains open.

#### Final kit measurements

I ran the three profile launchers from the extracted archive at native 1920 × 1080 with reference lighting, full secondary paths and the stereo device active. The window was hidden and audio monitoring was silenced in the callback. The separate one-lap run averaged 54.24 fps. The 600-pose close-up run averaged 45.77 fps. Both had zero audio underruns.

| Three-lap result | Full flight | At the glass | Middle sections |
|---|---:|---:|---:|
| Frames | 5,400 | 1,800 | 3,600 |
| Average fps | 53.71 | 45.77 | 58.81 |
| Median GPU time | 16.772 ms | 21.822 ms | 15.089 ms |
| GPU p95 | 23.559 ms | 24.993 ms | 18.813 ms |
| GPU over 16.67 ms | 2,754 | 1,800 | 954 |
| Host p95 | 24.162 ms | 25.758 ms | 19.518 ms |
| Host over 18.5 ms | 2,042 | 1,732 | 310 |
| Host over 33.33 ms | 3 | 2 | 1 |

The close GPU median needs to fall by 5.16 ms, about 24%, to fit one 60 Hz interval. The slowest host frame took 43.052 ms, including 15.408 ms waiting on Metal and 26.327 ms presenting and polling. All three stalls coincided with GPU times over budget. Of the 48 late frames whose GPU time was in budget, 42 spent more than 6.25 ms presenting and polling. The player consumed 4,825,920 nonzero stereo frames without underruns. The one-minute system load average fell from 48.92 to 32.46. The Mac reported no thermal warning.

#### Direct comparison with the previous Mac kit

Four additional 600-pose close-up runs used the signed 0.78.0 and 0.79.0 kits in the order shown. The one-minute load average stayed between 21.71 and 24.63. Both versions used native reference shading and 48 kHz stereo with quiet monitoring. Every measured GPU frame exceeded 16.67 ms. The audio device reported zero underruns.

| Run | Version | Rate | Host p95 | Worst host frame | GPU median | Over 18.5 ms |
|---|---|---:|---:|---:|---:|---:|
| 1 | 0.78.0 | 49.66 fps | 24.488 ms | 28.873 ms | 20.075 ms | 457 |
| 2 | 0.79.0 | 50.04 fps | 23.051 ms | 26.115 ms | 19.924 ms | 462 |
| 3 | 0.79.0 | 50.33 fps | 22.508 ms | 25.372 ms | 19.828 ms | 452 |
| 4 | 0.78.0 | 50.43 fps | 24.447 ms | 27.773 ms | 19.888 ms | 426 |

Both versions averaged about 50 fps across their two runs. The new version had shorter 95th-percentile and worst intervals in both comparisons. It also had 914 intervals over 18.5 ms across the two runs, compared with 883 on the older version. The earlier 0.78.0 close-up test had reached 57.87 fps on this Mac. The differences between sessions exceed the throughput difference between the two releases in this test.

#### Comparing the pacing schedules

The next two comparisons and their charts use the packaged release candidate. Both columns use the same Meridian executable, shader and scene. The control sets `TUREAL_078_PACING=1` to use the previous swap schedule. The default ran first.

| Measurement | Previous pacing | New pacing |
|---|---:|---:|
| Full flight, 5,400 frames | 56.56 fps | 55.13 fps |
| Close sections, 1,800 frames | 50.80 fps | 47.92 fps |
| Middle sections, 3,600 frames | 59.96 fps | 59.61 fps |
| Slowest 60 consecutive frames | 45.64 fps | 42.08 fps |
| Mean absolute change between successive host intervals | 2.368 ms | 1.511 ms |
| Same measure in the close sections | 5.062 ms | 1.731 ms |
| Host p95 / p99 | 23.923 / 28.978 ms | 23.120 / 25.833 ms |
| Host intervals over 18.5 ms | 1,211 | 1,879 |
| Longest run over 18.5 ms | 17 | 153 |
| Host intervals over 33.33 ms | 2 | 1 |
| Worst host interval | 35.932 ms | 46.628 ms |
| Swap return interval p95 / p99 | 24.576 / 29.370 ms | 25.964 / 29.392 ms |
| GPU median / p95 | 13.610 / 21.263 ms | 15.472 / 22.566 ms |
| GPU over 16.67 ms | 1,961 | 2,275 |
| Close section GPU median / p95 | 19.571 / 22.426 ms | 20.795 / 23.797 ms |
| Audio mix p95 | 0.153 ms | 0.176 ms |
| Nonzero stereo frames consumed | 4,582,560 | 4,701,600 |
| Audio underrun frames | 0 | 0 |

The machine ran macOS 27.0.1 with raylib 6.2.0 on AC power. Each run followed 30 warm-up frames. Every measured frame used native 1920 × 1080, one primary sample and reference shading. The tests used a hidden window with real buffer swaps and input polling. They measure software timing through the end of each frame, without a physical display measurement. The score, PCM queue and 48 kHz stereo output device ran throughout. `TUREAL_QUIET_PROFILE=1` silenced monitoring in the callback after counting nonzero stereo frames.

The one-minute system load average was 76.05 at the start, 142.30 between runs and 160.75 at the end. The 0.78.0 release measured 58.85 fps in an earlier session. This session recorded lower throughput even with the previous pacing. GPU times varied substantially between runs. These results preclude a claim of a throughput win. Close sections are the first and last five seconds of every lap. Section rates use total elapsed time estimated from the rounded 300-frame sector rates. Adjacent-interval comparisons exclude gaps between sections.

#### Where the time went

Every close frame in the default three-lap run took more than 16.67 ms on the GPU. The median close GPU time would need to fall by about 20% just to fit the budget. The close view includes two possible reflection continuations, curved glass, internal reflection, RGB absorption, animated meshes, two projectors and variable fog. The renderer keeps the 14-segment camera path limit, ten shadow interfaces and 16 primary and four reflected fog samples.

Of the 218 late intervals with reported GPU time in budget, 216 spent more than 6.25 ms in presentation and input polling. The worst host interval, frame 1,785, included 17.805 ms waiting on Metal and 27.553 ms presenting and polling. Its GPU time was 24.962 ms. GPU execution overlaps host work. Adding GPU duration to host duration would count time twice.

The player normally requests a swap 6.25 ms before the deadline. For a late Metal submission the new scheduler leaves at least 5 ms for presentation, splits the final sleep and resets after losing a complete period. This reduced long-short alternation in close views. The worst stall, swap-return tail and missed deadlines still warrant attention. Host time includes the final sleep. Swap-return intervals exclude that sleep at the end of the current frame.

#### Shadow work in reflections and through glass

The GPU now stores a partial color and pixel address only for paths with deferred shadow work. Pixels with no queued shadows finish in the camera pass. A single queued shadow can finish its pixel as soon as the visibility query returns. For longer lists, only the head adds contributions in their original order. The last pass now dispatches over the queued jobs instead of all 2,073,600 pixels. The default queue and partial colors use 60 MiB of shared scratch space at 1080p, down from 75.64 MiB.

In two short controls over the same 300 opening poses, GPU medians changed from 21.086 to 20.638 ms and from 21.345 to 21.251 ms. That difference is small relative to the variation across runs. The new three-lap run queued 3,345,345,054 rays with a peak of 859,503 out of 1,048,576 slots. No flight rays spilled. With queue capacities of 1, 65 and 1,048,576, every channel of the test image matched inline rendering. The one-slot case handled 836,499 rays inline.

#### Repeating the closest approach

To check for changes in machine load, four additional runs used 600 consecutive poses crossing the lap boundary. They ran in the order previous, new, new, previous and averaged 50.61, 50.11, 50.06 and 48.50 fps respectively. The one-minute load average fell from 132.26 to 103.08 during this test. All four runs consumed the score with zero underruns.

| Measurement across each pair of runs | Previous pacing | New pacing |
|---|---:|---:|
| 1,200 close frames | 49.53 fps | 50.09 fps |
| Median GPU time | 19.863 ms | 19.945 ms |
| Mean absolute change between adjacent host intervals | 4.526 ms | 1.017 ms |
| Host p95 / p99 | 26.313 / 30.685 ms | 22.934 / 24.422 ms |
| Swap return p95 / p99 | 26.313 / 30.685 ms | 24.541 / 26.328 ms |
| Intervals over 18.5 ms | 823 | 944 |
| Intervals over 33.33 ms | 7 | 2 |
| Worst interval | 58.885 ms | 39.450 ms |

The paired runs have similar median GPU times. The new schedule reduced the largest delays and spread the work more evenly. With the GPU taking about 20 ms per frame, that also moved more frames above the 18.5 ms threshold.

#### Demo and controls

The 24-second film now opens on the moving return through the glass. Compare the one-second mark with `Reference/return.png`. At 10 seconds the film shows a thin sheet. At 12.33 seconds it shows the solid lens. At 14.67 seconds the camera moves alongside the curved glass. The film was recorded offline at 30 fps. Six frames scored 0.969–0.994 structural similarity against the reference captures above the captions. All 62 views shared with 0.78.0 matched the prior PNGs byte for byte.

Open **Beacon.command** and press **H** to see frame time, swap time, Metal wait and GPU time. Press **Z** to switch shadow batching on and off. **Profile Close-Up.command** times the closest 600 poses and **Profile Sustained.command** covers three laps. In Terminal, from the extracted kit, run the two commands below to collect individual frames. The player prints the rows after closing the audio device.

```sh
TUREAL_QUIET_PROFILE=1 TUREAL_FRAME_LOG=1 "./Profile Sustained.command"
TUREAL_QUIET_PROFILE=1 TUREAL_FRAME_LOG=1 TUREAL_078_PACING=1 "./Profile Sustained.command"
```

#### Comparing shaders at a crossing

At 15 seconds, two overlapping pieces of glass meet on the ray through pixel (966, 631). Diagnostics found the same first world position (−18.823229, 16.657503, −14.944843) on instance 2644, triangle 953 and instance 2645, triangle 6006. Those faces have different normals. One path reached the water and the other hit the dial first. Independent runs of **each** shader produced both colors at this pixel. Three comparisons using separate processes failed the original one-level threshold. This can still occur across independent scene builds.

The comparison now runs both shader pipelines on each pose's same acceleration structure, checking the actual pipeline, sample count and exact restoration after switching to live shading. The limit remains one level out of 255 in fewer than 0.001% of RGB channels. Across all eight poses, 11 channel values differed by one level. This isolates the difference between shaders from the tie in surface selection.

The pacing trials used the packaged 0.79.0 candidate before enabling the diagnostic shader switch between frames. The final player uses the same shader, pacing, score and flight. The diagnostic switch now reads the general-shader override at the start of each frame and the still-image cache checks the selected pipeline.

## 0.79.0 verification notes

The extracted [Mac kit](releases/0.79.0/Beacon-0.79.0/Measurements.md) includes the [three-lap chart](releases/0.79.0/evidence/frame-pacing.png) and [four close-up traces](releases/0.79.0/evidence/close-up.png). The [filmstrip](releases/0.79.0/evidence/filmstrip.png) samples the new stereo preview. The [evidence index](releases/0.79.0/evidence/README.md) lists the logs, controls and reproduction commands. Run `ruby releases/0.79.0/evidence/launch.rb` to summarize the three laps from the final kit. The four comparisons between the signed releases are in `evidence/versions`.

I used the [private toolchain recipe](#rebuilding-with-the-december-16-checkout) and verified the compiler and five matching core files against the 0.78.0 hashes. The shared installation was unchanged. The frame clock and camera specs passed compiled, interpreted and via Ruby. The deadline test covered startup, late frames, recovery and 5,400 deadlines. The PCM test passed one million frames with concurrent reads and writes. The Metal checks exercised device validation, the copy path, solid glass, transport, moving meshes, direct and indirect shadow dispatch and exact preset restoration. See `reference.log` for the paired comparison and `edge-live.log` for the independent intersection traces.

The final apps passed Meridian's 13 checks and matched 57 Tidelight PNGs and two WAVs. The portable renderer reproduced all 41 fallback views and the restored frame. The local 731 MiB release includes the extracted demo, 296 MiB kit, 72 MiB film, app archives and evidence. After `./clean` reclaimed 2.3 GiB of working files, `./check-release` verified the four checksums, both ad hoc signatures, six Beacon and Valley launcher files, 63 matching views, restored state and the editor using an empty profile. See [the standalone check](releases/0.79.0/evidence/clean-release.log). The build directory stayed absent.

## Beacon 0.80.0

- [x] Reproduce the close-up bottleneck and compare reflection scheduling.
- [x] Optimize full-quality glass, lighting and presentation.
- [x] Update the demo and measure the signed native player with the audio device active.
- [x] Verify restoration, package and remove temporary build output.


### Flight results

Beacon 0.80.0 averaged **54.35 fps** over three laps on an Apple M3 Max. The closest views of the glass averaged **46.47 fps**. The middle of the flight averaged **59.39 fps**. Sustained 60 fps remains open. Every one of the 1,800 close-up command buffers took longer than 16.67 ms. Median GPU time there was 21.60 ms, about 4.94 ms over budget.

The same signed Meridian executable ran both trials. Both used Metal ray tracing at 1920 × 1080, 100% scale, reference shading and one primary sample per pixel. Each ran 30 warm-up poses and 5,400 measured poses. The first trial used direct Metal presentation after the title. The second kept OpenGL composition throughout. Both ran with a hidden window and processed input. These measurements cover host and GPU timing. Physical display scanout was unmeasured.

| Three-lap measurement | Direct Metal flight | OpenGL presentation |
| --- | ---: | ---: |
| Overall fps | 54.35 | 55.47 |
| Close-up fps | 46.47 | 48.49 |
| Middle fps | 59.39 | 59.77 |
| Slowest 60 consecutive frames, fps | 40.17 | 44.21 |
| GPU median across all frames, ms | 16.22 | 14.36 |
| Close-up GPU median, ms | 21.60 | 20.74 |
| Host p95, ms | 23.49 | 22.31 |
| Longest host interval, ms | 30.58 | 33.52 |
| Mean absolute change between host intervals, ms | 0.330 | 0.434 |
| Host intervals above 18.5 ms | 1,820 | 1,590 |
| Of those, frames with GPU time within budget | 1 | 10 |
| Host intervals above 33.33 ms | 0 | 1 |
| Stereo frames consumed at 48 kHz | 4,768,800 | 4,672,800 |
| Audio underrun frames | 0 | 0 |

The OpenGL control had higher overall throughput in this pair. The direct path reduced time in presentation and made adjacent host intervals more consistent. The computer was shared, and GPU load changed between trials. The rates alone cannot isolate the effect of changing presentation. Command-buffer durations can overlap across successive frames, so a long GPU duration need not produce an equally long gap between host iterations.

### Presentation and input

After the title, the unobstructed native flight writes into a Metal drawable and presents the completed image while the next trace runs. The GL path handles overlays, pause, scaling and fallback. When an overlay returns, the queued drawable is copied ahead of the next trace to avoid waiting behind a second frame. The drawable deadline allows about 0.52 ms for presentation and input. A late frame can present immediately.

For the same 5,201 frames following the title and queue transition, presentation and input took 0.106 ms at the 95th percentile on Metal and 3.644 ms on OpenGL. Calls longer than 5 ms fell from 106 to two. The longest direct call was 7.719 ms. In the one late frame with the GPU in budget, frame 1012, the pacing wait took 20.613 ms. A single flight without a host interval above 33.33 ms does not guarantee stall-free playback.

### Glass and reflections

The two animated solid lenses and winding ribbons keep their original vertices, materials and ray paths. The engine caches geometry descriptors and batches independent acceleration structure refits in a single Metal encoder. Each refit gets a disjoint scratch range. The batch closes before reusing memory or updating the instance tree. The extra scratch request is capped at 8 MiB with a serial fallback for larger meshes.

An instrumented close-up flight alternated separate and batched refits on nearby poses. Median time between the deformation and shading encoders fell from 0.778 to 0.450 ms. Across 149 pairs, that interval improved in 135 and median whole-buffer time fell by 0.352 ms. The effect came from updating the geometry used by the rays. Changes to the actual reflection and glass shading loops did not yield a reliable gain. The release keeps the full reflection and transmission work, atmospheric transport and caustics. Neither three-lap trial overflowed the shadow queue.

### Using the demo

Open `Beacon.command` to fly with the stereo score. Hold the fluted lens with **period** and use **O** to compare the closed glass with a sheet. Use **R** to toggle refraction, **C** to isolate caustics and **V** to stop the pressure waves. **H** brings up the OpenGL controls and timings. **I** switches between live and reference shading. The film opens 1.5 seconds before the camera crosses the lap boundary. Compare its one-second mark with `Reference/glint.png`. The 24-second film was rendered offline at 30 fps.

Use `Profile Close-Up.command` for 600 poses and `Profile Sustained.command` for three laps. Set `TUREAL_GL_PRESENT=1` to repeat the latter with OpenGL composition. Set `TUREAL_FRAME_LOG=1` to include individual intervals. The reported runs used `TUREAL_QUIET_PROFILE=1`. The device callback counted nonzero stereo samples before silencing the monitor. All launcher defaults play the score.

### Image checks

All 63 existing reference views matched the previous release byte for byte. The new view brings the total to 64. Replaying the eight reference poses on the same scene with the general and specialized pipelines changed 11 RGB channel values by one level in total. Returning to reference shading restored each image exactly. Ten captures across Metal and OpenGL presentation matched exactly under Metal validation.

Six frames of the 720-frame stereo preview were compared with their uncropped reference views above the captions. Structural similarity ranged from 0.969 to 0.994. The Mac apps passed Meridian's 13 checks and matched 57 Tidelight images and two audio files. The portable path reproduced all 41 of its views and the restored frame byte for byte.

## 0.80.0 verification notes

The [Mac kit measurements](releases/0.80.0/Beacon-0.80.0/Measurements.md) include [the three-lap comparison](releases/0.80.0/evidence/frame-pacing.png) and [all six close-up sections](releases/0.80.0/evidence/close-up.png). The [evidence guide](releases/0.80.0/evidence/README.md) explains the full logs and how to repeat the measurements. See the [interleaved measurements](releases/0.80.0/evidence/paired.txt) and [diagnostic controls](releases/0.80.0/evidence/lab/README.md) for the geometry and shading experiments.

The extracted kit's Meridian executable matched the timed binary byte for byte. Its one-lap launcher averaged 51.76 fps and its separate 600-frame close-up launcher averaged 42.09 fps. Neither had a host interval above 33.33 ms or an audio underrun. The close-up launcher had a median GPU duration of 23.963 ms. These repeats illustrate how performance varied on this shared machine.

The release used the [private toolchain recipe](#rebuilding-with-the-december-16-checkout). Both the timing and tour specs passed on the compiled, interpreted and Ruby implementations. The deadline and concurrent PCM queue tests passed. The local 744 MiB release includes the app archives, extracted kit, 302 MiB ZIP, 75 MiB stereo [preview](releases/0.80.0/Beacon-0.80.0.mp4) and evidence. The apps are ad hoc signed. After `./clean` removed 1.3 GiB of temporary output, [standalone verification](releases/0.80.0/evidence/clean-release.log) checked all four checksums, both app signatures, six launcher files, 64 matching views, restored state and the editor in an empty profile. The build directory stayed absent.

## Beacon 0.81.0

- [x] Profile the signed 0.80.0 close-up with native reference settings and stereo audio.
- [x] Isolate ray costs and optimize the most expensive traversal work.
- [x] Verify full reference images, update the demo and time the packaged player.
- [x] Check the saved kit and remove the disposable build tree.

### Performance

Beacon 0.81.0 averaged **58.05 fps** over three laps. The closest approaches to the glass averaged **54.52 fps**. Median close-up GPU time was **18.16 ms**, still 1.50 ms above the 60 Hz budget. 1,496 of 1,800 close-up frames exceeded that budget. The player did not sustain 60 fps or achieve a repeatable 5 ms reduction.

On an Apple M3 Max, the same signed Meridian player ran first with the new lighting path and then with `TUREAL_SERIAL_TRANSPORT=1`. Both used native 1920 × 1080 at 100% scale, one primary sample per pixel, reference shading, animated meshes, moving fog, two caustic projectors and stereo audio. The control keeps camera shading, shadow batching, thread group sizes and presentation fixed. It runs the general lighting kernels sequentially.

| Measurement | Default | Serial lighting |
| --- | ---: | ---: |
| All 5,400 poses, fps | 58.05 | 57.42 |
| Close-ups, fps | 54.52 | 52.89 |
| Middle of the flight, fps | 59.99 | 59.99 |
| Slowest 60 consecutive frames, fps | 45.31 | 45.60 |
| Close-up GPU median, ms | 18.16 | 18.88 |
| Close-up GPU p95, ms | 35.32 | 36.89 |
| Close-up frames over GPU budget | 1,496 | 1,666 |
| Host interval p95, ms | 19.85 | 20.63 |
| Longest host interval, ms | 26.06 | 24.54 |
| Mean absolute change between host intervals, ms | 0.230 | 0.257 |
| Host intervals above 18.5 ms | 743 | 1,034 |
| Of those, GPU within budget | 8 | 9 |
| Host intervals above 33.33 ms | 0 | 0 |
| Stereo frames consumed at 48 kHz | 4,464,960 | 4,513,920 |
| Audio underruns | 0 | 0 |

Each profile used a hidden window with presentation and input polling, 30 warm-up frames and three consecutive 1,800-frame laps. Close-ups are the first and last 300 poses of every lap. The title and its transition use OpenGL composition. The remaining 5,201 frames present via Metal drawables. GPU time measures the command buffer for the presented image. Durations can overlap and include scheduling gaps. Host time measures successive frame intervals. Physical display scanout was unmeasured.

All 735 late close-up frames in the default run also exceeded the GPU budget. The eight late frames with GPU time in budget were in the middle of the flight. The longest of those took 20.50 ms with 4.40 ms in presentation and input polling. Neither run overflowed the shadow queue.

### Glass and lighting

The Metal renderer can now trace projector photons through glass while injecting light into the fog. It resolves the caustics while computing the first scattering pass that reads the illuminated volume. Barriers protect the shared inputs to later passes. In scenes with opaque and closed glass casters the fog shader uses triangle winding to track the glass medium. The photon shader skips unused glass albedo while retaining normals, absorption, refraction and total internal reflection. Cutouts, refracting sheets and partially transparent shadow casters use general lighting kernels.

The two three-lap runs differed by 0.713 ms in close-up GPU median. The machine was shared and its load varied. An earlier instrumented run rotated eight lighting variants through the close-up. Within 74 complete groups of neighboring poses, the chosen combination was faster than sequential general lighting in 57 groups. The median paired saving was 0.586 ms. That experiment included the change to 4 × 8 photon thread groups. These estimates cover overlapping changes.

A diagnostic that removed the lenses saved several milliseconds, including all downstream paths that stopped hitting glass. Grouping secondary camera rays in a separate queue slowed them down in a direct comparison. The release keeps the original reflection and transmission paths, resolution, bounce limits and shadow quality.

### Same poses in the previous release

A second test timed identical close-up poses on signed players in the order 0.80.0, 0.81.0, 0.81.0, 0.80.0. Each run used 30 warm-up frames and 600 measured poses. The old player averaged 48.80 fps with a 20.544 ms GPU median. The new player averaged 49.10 fps with a 20.434 ms GPU median. GPU p95 rose from 38.627 to 39.634 ms.

Averaging the two differences at each pose yielded a median GPU saving of just **0.016 ms**. The new player was faster at 303 of 600 poses. Only six saved at least 5 ms. The earlier lighting results did not translate into a reliable improvement over the previous release in this comparison. For context, the same 0.80.0 player averaged 44.88 fps in the first close-up run of this session.

In a source checkout, `tools/compare-metal PLAYER BASELINE_PLAYER` runs the four trials. Give it the paths to the new and previous Meridian executables. With only the new player, it uses serial lighting for the control.

### Demo and checks

Open `Beacon.command` for the reference flight with music. Press **period** to hold the fluted lens. Use **O** to switch between a sheet and closed glass, **R** for refraction, **C** for caustics and **V** for animated deformation. **H** displays timing and **Z** compares batched and inline shadows.

The 24-second stereo film opens with a lower view of the two lenses. Compare the one-second mark with `Reference/crosslight.png`. The benchmark route still passes through `Reference/glint.png`. The film was rendered offline at 30 fps. Six frames measured between 0.969 and 0.994 structural similarity above the captions.

Use `Profile Close-Up.command` to time 600 poses across the lap boundary or `Profile Sustained.command` to time three laps. Set `TUREAL_FRAME_LOG=1` for individual frame times. All launchers play the score by default. For the reported measurements, `TUREAL_QUIET_PROFILE=1` silenced only the monitor after the audio device callback counted the nonzero samples.

Of 64 existing captures, 62 matched the previous kit byte for byte. The remaining views differed by one level in 32 RGB channel values in the returning close-up and one in the valley. The new view brings the total to 65. A separate check compared general and specialized lighting on eight poses. It recomputed both the fog and the caustics while keeping exactly the same acceleration structures. At most 61 of 6,220,800 channels changed in any pose, each by one level. Switching back to reference shading restored every view exactly. All ten captures across the presentation transitions matched under Metal validation.

Meridian passed all 13 checks. The Tidelight package matched 57 captures and two WAV files. All 41 portable views and the restored frame matched byte for byte with Metal disabled.

## 0.81.0 verification notes

The [kit measurements](releases/0.81.0/Beacon-0.81.0/Measurements.md) include [frame pacing](releases/0.81.0/evidence/frame-pacing.png) and [six close-up sections](releases/0.81.0/evidence/close-up.png). The [evidence guide](releases/0.81.0/evidence/README.md) covers the [comparison with 0.80.0](releases/0.81.0/evidence/compare.log), [lighting trials](releases/0.81.0/evidence/paired.txt), [rejected experiments](releases/0.81.0/evidence/lab/README.md) and how to repeat the tests. The [24-second film](releases/0.81.0/Beacon-0.81.0.mp4) opens with [Crosslight](releases/0.81.0/Beacon-0.81.0/Reference/crosslight.png).

The extracted kit contained the same Meridian executable, film, charts and 65 reference images as the tested files. Its one-lap launcher averaged 56.49 fps. Its 600-frame close-up launcher averaged 50.90 fps with a GPU median of 19.483 ms. Neither run had a host interval over 33.33 ms, a shadow queue spill or an audio underrun.

The release used the [private toolchain recipe](#rebuilding-with-the-december-16-checkout). Camera and frame timing specs passed with the compiler, interpreter and Ruby implementation. The 5,400-deadline test and the one-million-frame concurrent stereo queue test passed. The ad hoc signed local release occupies 757 MiB, including the 307 MiB ZIP, extracted kit, standalone apps, film and evidence. After `./clean` removed 1.2 GiB of temporary output, [standalone verification](releases/0.81.0/evidence/clean-release.log) checked all four checksums, both signatures, six launchers, 65 views, restored state and the editor. The build directory remained absent.

## Trail & Error • Platte Valley

- [x] Read the original expedition, loadout, frontier and market rules.
- [x] Add a reusable isometric hex map with raised terrain picking and weighted routes.
- [x] Build the seeded expedition, settlement economy, competing trade and replay.
- [x] Implement and play through the 3D map and interactive field journal.
- [x] Verify the standalone game, save round trips and cleanup.

[Platte Valley 0.1.0](trail/README.md) adapts the frontier expedition as a single-player settlement game on Tureal’s portable renderer. The 127-hex valley has an animated river, a working freight road, a competing company and three travelers who can lead a new expedition. The week-seven example is a journal of legal orders. It can be replayed from the packing screen.

The new hex picker projects the sightline into axial coordinates at ground level and at the maximum terrain height. In a local release comparison against a full scan, 10,000 rotating picks on 127 cells averaged 1.3 µs each, down from 4.5 µs. Another 1,000 picks on 3,169 cells averaged 1 µs, down from 85 µs. All selections matched. The terrain shader compares four packed shadow depths with a correction for the slope of the surface.

The hex and expedition specs passed on the compiler, interpreter and Ruby implementation. The campaign test won in week 24 and checked both loss conditions. Hidden playthroughs at 1440 × 900 and 1024 × 680 verified pointer orders, one-parcel rebuilding, shadow reuse during freight movement, bidding, saves, victory and a new expedition as Eli.

After cleanup, the standalone Mac ZIP passed checksum and signature checks. A fresh extraction reproduced the [opening](releases/Platte-0.1.0/Wagon.png) and [week-seven town](releases/Platte-0.1.0/Cottonwood.png) captures byte for byte. The app, ZIP, checksum and two views occupy 15 MiB. The build directory stayed absent.

## Platte Valley 0.2.0

- [x] Render the map, shadows and interface in Metal with the portable path available.
- [x] Add production choices, scheduled freight, market demand and a rival that responds to the player.
- [x] Verify both renderers, test saves and play through the revised campaign.
- [x] Package the new demo and check it after removing disposable build output.

The [Crossroads demo](releases/Platte-0.2.0/Crossroads.png) opens in week 15. Ada owes $10 for flour already on the road, Mara buys timber for cash and ore, and Hale is deciding whether to compete for the fort or a regional buyer. A staffed mill can produce exports or build an emergency food reserve. [The field guide](trail/README.md) covers route controls and rebuilding the demo.

[MetalMap](lib/metal_map.w) supports unsegmented, vertex-colored procedural triangle batches, the orbit camera, per-node placement and directional shadows. Its material entry point is `mapSurface` in [prairie.metal](assets/shaders/prairie.metal). The Metal renderer keeps unchanged mesh slots resident, reuses shadow depth while the camera or non-casting wagons move, clips scene shading to the map and composites the HUD in one ordered draw. On macOS it resolves to a CAMetalLayer drawable when available. Raylib handles input, fonts and window creation. The portable scene renderer remains selectable with `--portable`.

The local Apple Silicon release drew 38,382 triangles with 4× MSAA. Each profile used 90 rotating frames at 1440 × 900 after eight warm-up frames. The hidden tests exclude live display pacing. Wall times include the HUD, scene submission and synchronization.

| Measurement | Median | 95th percentile |
| --- | ---: | ---: |
| Metal frame | 1.518 ms | 1.971 ms |
| Metal GPU command buffer | 0.496 ms | 0.622 ms |
| Portable frame | 1.802 ms | 2.097 ms |

Both renderers passed pointer-driven checks at 1024 × 680 and 1440 × 900. The Crossroads captures scored 0.9874 SSIM against one another. The native Metal drawable, offscreen Metal and copy fallback returned identical pixels. The hex, campaign and trade suites passed on all three Tungsten implementations, including version-one journal migration, timed deliveries, reserves, hunger, a change in Hale’s buyer after a route pause and wins in weeks 23 and 24.

The ZIP checksum and app signature passed after a clean extraction with no build tree. The locally signed app, ZIP, checksum and two stills occupy 15 MiB.
