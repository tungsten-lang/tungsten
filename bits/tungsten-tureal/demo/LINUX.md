# Tidelight on Linux

The archive is a local QA build of the game, its chart editor and the coastal tours. Use an X11 or XWayland session with OpenGL 3.3, the system graphics driver and the GNU C and C++ runtimes. Keep the executable next to its assets. The compiler, raylib development kit and source checkout are unnecessary on the player machine.

## Play

Choose the archive matching the machine. Run these commands from the folder containing the archive and its checksum. Substitute `aarch64` on ARM64.

```sh
sha256sum -c Tidelight-0.62.0-linux-x86_64.tar.gz.sha256
tar -xzf Tidelight-0.62.0-linux-x86_64.tar.gz
./Tidelight/tidelight --crown-inlet
```

Use `./Tidelight/tidelight` to start at Lantern Bay. Press Menu on a neutral, mapped gamepad for the [controller guide](../README.md#play-with-a-controller). The game stores local data in `~/.tidelight`. Set `TIDELIGHT_HOME` to a separate writable directory for a fresh campaign or an independent playtest.

* **Explore** `--crown-inlet` starts expedition fourteen. Light the west tower before high water, then bridge the shoal to the northern camp.
* **Animate** `--loom` shows live fabric on all sixteen balloons. Space pauses and Tab swaps fabrics. Use `--loom-editor` to [preview a shader and bake it onto the harbor balloon](../README.md#pattern-studio).
* **Compare** `--skylark` flies over the chart. Press Tab to switch between private and shared textures. Use `--skylark-editor` to edit the two alternate meshes and see the texture storage they share.
* **Watch** `--helm` runs the guided controller sequence. Open `--regatta-editor` to try its windmill layout.
* **Play** `--lagoon` starts the seven-day Stillwater rescue. Use the market to supply the north passage before the tide changes.
* **Edit** `--water-editor` opens the same island with Tides → Waves active. Adjust the finish, undo the change and playtest your draft.
* **Inspect** `--stillwater` flies over the island. Space pauses. Tab compares finishes, V shows the reflection camera, R changes its resolution and 1–4 select the finish. Press 0 to restore the automatic sequence.
* **Capture** `--water-editor --capture editor.png` writes a single frame and exits.

## Build and verify

From the checkout root, use a current compiler built with Linux global root support. Run `bin/tungsten build --no-bits` if it needs rebuilding. The host needs LLVM with the requested target, curl, shasum and a running Podman or Docker engine. Run from `bits/tungsten-tureal` and choose one target.

```sh
./package-linux x86_64
./package-linux aarch64
```

Set `CONTAINER_ENGINE=docker` for Docker. The first build downloads checksum-pinned raylib 6.2 and Basis Universal sources. The host emits position-independent release objects from the Tungsten game, checks and runtime. An isolated Ubuntu 22.04 x86-64 or Ubuntu 24.04 ARM64 container builds the graphics adapters, links the player and tests the extracted archive. Cross-architecture containers need emulation support. On an ARM host the x86-64 check uses a second ARM container for Mesa over a private virgl socket.

The script saves the verified archive and checksum in `releases/VERSION/`. The temporary directory under `build/linux-*` holds everything needed to repeat the Linux build without the host compiler. Use `./package-linux x86_64 --prepare` to stop after preparing the inputs, then run `tools/linux-container /absolute/path/to/prepared-directory` on the build machine. The optional `TUREAL_TOOLCHAIN` variable names an alternate Tungsten checkout with its own installed compiler. After verification, `./clean` removes the prepared files and leaves the release and verified downloads intact.

The archive contains the game, cooked DDS maps, shaders, models, charts, fonts and notices. The QA process checks shared-library resolution and launches the extracted game from an unrelated working directory. Separate test binaries run against the extracted assets to check camera coverage, gamepad movement, planning, menus, the Stillwater and Crown Inlet victories, saved replay, undo, redo, recovery and playtest. The texture checks compare eight rendered views, validate the shared memory counts, then move a save and winning replay to a fresh player library. The checks stay outside the archive.

## Profile

With the development dependencies installed, run these commands in the bit directory. The short route skips the flight and the 31 intermediate renders. The normal quick flight still checks the reflection controls and the four finishes.

```sh
./compile --release -o build/water-check tests/stillwater.w
./build/water-check --portable --profile --fence
./build/water-check --quick
./compile --release -o build/bloom-check tests/bloom.w
./build/bloom-check --profile
```

The water check reports 12 frames with GPU completion waits. The optional internal fences split shadow, reflection, camera color, atmospheric, temporal and final processing. Disabled passes have only timing overhead. Fences deliberately serialize work. Use the release game on real hardware for frame pacing.

The blur check compares the original 17-tap Gaussian with a nine-fetch equivalent on the same half-float targets. It checks the maximum channel difference after conversion to 8-bit color, then times 12 alternating pairs of 60 two-pass blurs. Shader 125 is the reference and 126 is the shipping shader.

Physical GPU, audio and controller playthroughs, Steam runtime and depot testing, and a complete redistribution review are still outstanding.
