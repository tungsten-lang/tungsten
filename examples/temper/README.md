# Temper

A two-minute introduction to Tungsten, cut at 60 fps. A filament becomes the
T, the T goes into blood, and the heat of the metal traces the paths of a
million nearby particles. The five-note theme returns in D major as the
camera reaches the page the musicians are playing.

| Local export | Contents |
| --- | --- |
| [Master](out/Tungsten.mp4) | 2:00 · 1920 × 1080 · HEVC Main 10 · BT.709 |
| [Share copy](out/Tungsten-share.mp4) | 2:00 · H.264 · 1280 × 720 · 14 chapters |
| [Intro](out/Tungsten-intro.mp4) | 0:08 · H.264 · 1920 × 1080 · separate audio fade |
| [Music](score/out/temper.wav) | Original Arranger performance with its full hall tail |
| [Film mix](out/Temper.wav) | 2:00 · stereo 48 kHz, 24-bit · score, impacts and steam |
| [Quench](out/Quench.png) | Full-size frame at 30.42 seconds |

## In the cut

| Time | Scene |
| --- | --- |
| 00:00 | A cold filament heats to white. What if the equation were the code? |
| 00:08 | Energy in joules, a trip in kilometres and an impossible sum |
| 00:20 | Two opinions on the language |
| 00:28 | The hot brand hits the blood. Four loops race at two sizes. |
| 00:40 | BigInt multiplication and a pullback across 41,024,320 digits |
| 00:54 | Two triangular arrays become a rectangle. Satori checks the identity. |
| 01:02 | UnstableMaths and a nine-dimensional set that needs eleven pieces |
| 01:08 | A smaller matrix multiplication circuit and the MetaFlip search |
| 01:14 | Hammer measures two Forge paths, Bun, Deno, Rust, Go and Node |
| 01:22 | Three single-purpose Unix ports |
| 01:28 | Mandelbrot, Lorenz, quaternion Julia, double slit, reaction–diffusion and galaxy simulations |
| 01:44 | Arranger plays the written score. Tungsten AV races FFmpeg. |
| 01:52 | The mark cools. Even the compiler is written in Tungsten. |

[Measurements and sources](EVIDENCE.md) gives the test conditions, slower
cases, tradeoffs, proof status and research references. The results belong to
the recorded machine and programs. Recheck the captions when refreshing them.

## How it was made

This is a new edit of the local *Heat* trailer project in
`~/videos/tungsten/trailer`. It reuses the original filament, logo,
linear-light compositor, digit wall, mathematical simulations, proof
illustration, captures and parts of the audio tools. The original project is
untouched. New material includes the quench, the research and model scenes,
the benchmark displays, the timed edit, the music and the sound design.

- [film.w](src/film.w) directs the shots, draws type and notation with Canvas,
  controls the camera, composites the layers and drives VideoEncoder and Mux.
  [kernels.w](src/kernels.w) contains the Tungsten GPU code, including the hot
  die, liquid surface, ripples, droplets, bubbles, steam and reflected light.
  The boiling shot is a stylized procedural effect. The mathematical montage
  runs the simulations on the GPU. The sphere and matrix grid in the research
  scenes illustrate the results.
- [compose.rb](score/compose.rb) writes a new 58-bar score in 4/4 at 120 bpm.
  [Arranger](../../../arranger) performed 1,308 notes with its built-in
  orchestra and synth voices. Strings, horns, trumpet, woodwinds, timpani,
  low synth and plucks share a simulated hall. The network sample volume was
  offline. The performance uses no external sample packs. [strip.w](src/strip.w)
  engraves bars 53–56, where D minor opens into D major. The on-screen playhead
  follows the trumpet and four string staves.
- [level.w](src/level.w) adds the ring of the metal, a hit at 29.68 s,
  filtered steam and droplets before true-peak limiting. The [performance
  log](capture/performance.log) and [mix log](capture/mix.log) document the run.
- [deliver.rb](deliver.rb) calls the [Tungsten AV native worker](../../bits/tungsten-av/lib/media_worker.w)
  directly for verification and both H.264 exports. The final [master render](capture/render.log)
  took 45.9 s including the mux on the M3 Max. That excludes compiling, scoring,
  preparing the decimal digits and exporting the other copies.
- [Master](capture/full-check.json), [intro](capture/intro-check.json) and
  [share](capture/share-check.json) passed AV verification. An [independent
  decode](capture/decode.log) checked every file. The master measures −14.0 LUFS
  and −1.7 dB true peak after AAC. Both full-length deliveries use the
  original WAV and decode to 5,760,000 samples per channel.

One AV issue remains in a separate export mode. Two tests copying the
compressed AAC track came up 1,088 and 2,112 samples short. Promising the
exact video frame count at mux time did not resolve the discrepancy. The
second [diagnostic](capture/aac-copy-diagnostic.json) used the master as input,
320 × 180 H.264 at 500 kb/s, 7,200 frames at 60 fps and `audio: "copy"`.
None of the delivered movies uses audio passthrough.

## Render

Use a Mac with Metal and VideoToolbox, Avenir Next, Menlo and Bravura.
The script expects an installed Tungsten compiler, Ruby and a built Arranger
checkout next to the Tungsten checkout. The project keeps generated movies,
WAVs, shader output, the 41 MB decimal capture and working binaries out of Git.

```sh
# From the Tungsten checkout
examples/temper/build.sh
# Re-render from existing binaries, mix, strip, measurements and digits
examples/temper/build.sh --deliver
# Optional second decoder, loudness measurements and delivery checksums
examples/temper/verify.sh
```

The first build in a fresh checkout computes the digits with
[bench/mersenne.w](bench/mersenne.w). This can take longer than the movie.
The rest of the data is in [capture](capture). The build reuses recorded
observations, so a re-edit does not rerun the races or query a model.

```sh
cd examples/temper
work/film still 30.42 "$PWD/out/Quench.png" 72.8 "$PWD/work/matmul.png"
work/film render "$PWD/work/quench.mp4" "$PWD/work" - 28 34
```

A range takes an audio file starting at the beginning of that range. A dash
gives a silent preview. For delivery, leave the frame rate at 60.
