#!/bin/bash
# Compile, perform, animate, mux, transcode and verify.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../.."
export TUNGSTEN_BACKEND=clang
mkdir -p "$here"/{.build,music/out,release}
if [[ "${1:-}" != --edit ]]; then
  bin/tungsten --release -o "$here/.build/director" "$here/parallax.w"
  bin/tungsten --release -o "$here/.build/sound" "$here/music/foley.w"
  bin/tungsten --release -o "$here/.build/decimal" "$here/research/decimal.w"
  bin/tungsten --release -o "$here/.build/av" bits/tungsten-av/lib/media_worker.w
  bin/tungsten "$here/research/second.w" > "$here/research/run.txt"
  ruby "$here/music/orbit.rb"
  "${ARRANGER:-$HOME/arranger}/bin/render" "$here/music" cues.txt escape > "$here/research/performance.txt" 2>&1
  cd "$here"
  ../../bits/tungsten-satori/bin/satori research/growth.sat > research/proof.txt 2>&1
  .build/decimal > .build/product
fi
cd "$here"
ruby audit.rb
# Replay first to score every individual bubble on the same clock as the cameras.
.build/director inspect 7.25 39.85 40.9 41.58 41.77 42.1 43.7 49.97 > .build/stills.log
ruby verify_heat.rb .build/stills.log
.build/director follow > research/follow.txt
ruby verify_bubbles.rb | tee research/bubbles.txt
ruby verify_rain.rb | tee research/rain.txt
ruby verify_bubbles.rb prefix
ruby verify_rain.rb prefix
.build/director cold 41.770 49.9667 > research/cold.txt
mv .build/s41.770.png release/Control.png
ruby verify_heat.rb research/cold.txt cold
.build/sound music/out/escape.wav .build/final.wav .build/sting.wav .build/seal.wav 0.60 | tee research/level.txt
.build/director print 3000 "$PWD/release/Parallax.mp4" "$PWD/.build/final.wav" | tee research/timing.txt
ruby verify_flow.rb | tee research/flow.txt
ruby verify_heat.rb | tee research/heat.txt
.build/director seal 350 "$PWD/release/Quench.mp4" "$PWD/.build/seal.wav" > research/bumper.txt
mv .build/s40.9.png release/Nucleation.png
mv .build/s41.58.png release/Jet.png
mv .build/s41.77.png release/Macro.png
mv .build/s43.7.png release/Steam.png
mv .build/s42.1.png release/Break.png

mv .build/s7.25.png release/Orbit.png
mv .build/s39.85.png release/Impact.png
ruby verify_heat.rb research/timing.txt research/bumper.txt > research/heat.txt
ruby verify_bubbles.rb print seal cold | tee -a research/bubbles.txt
ruby verify_rain.rb print seal cold | tee -a research/rain.txt
ruby verify_sound.rb | tee research/voices.txt
ruby exports.rb
