#!/bin/bash
# Render the slow-motion instrument views and the solo comparison after the main build.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../.."
export TUNGSTEN_BACKEND=clang
if [[ "${1:-}" != --edit ]]; then
  bin/tungsten --release -o "$here/.build/voices" "$here/voices.w"
  bin/tungsten --release -o "$here/.build/flakes" "$here/flakes.w"
  bin/tungsten --release -o "$here/.build/residue" "$here/residue.w"
  bin/tungsten --release -o "$here/.build/metal" "$here/metal.w"
  bin/tungsten --release -o "$here/.build/midair" "$here/midair.w"
  bin/tungsten --release -o "$here/.build/study" "$here/study.w"
fi
cd "$here"
ruby select_flake.rb | tee research/fracture.txt
.build/flakes | tee research/flakes.txt
cp .build/peel4-78.png release/Flakes.png
cp .build/peel0-135.png release/Cracks.png
ruby select_residue.rb | tee research/deposit.txt
.build/residue | tee research/residue.txt
cp .build/ash0-96.png release/Residue.png
ruby verify_metal.rb | tee research/metal.txt
.build/metal | tee research/hotmetal.txt
cp .build/hot2-65.png release/HotMetal.png
.build/study fixture
ruby verify_fixture.rb | tee research/fixture.txt
.build/midair | tee research/midair.txt
cp .build/macro3-98.png release/Midair.png
.build/study > research/study.txt
.build/study return > research/return.txt
.build/study cascade > research/cascade.txt
cp .build/cascade410.png release/Splash.png
ruby verify_bubbles.rb study return cascade | tee research/study-voices.txt
ruby verify_rain.rb study return cascade | tee research/study-rain.txt
.build/voices | tee research/solos.txt
ruby verify_study.rb
shasum -a 256 -c research/study.sha256
for file in release/Boiling.mp4 release/Return.mp4 release/Cascade.mp4 release/Midair.mp4 release/HotMetal.mp4 release/Residue.mp4 release/Flakes.mp4 release/Solos.mp4; do
  ffprobe -v error -show_entries stream=codec_name,width,height,duration,r_frame_rate,sample_rate,channels,pix_fmt,nb_frames -of compact "$file"
  ffmpeg -nostats -xerror -hide_banner -i "$file" -map 0:v:0 -map 0:a:0 -af ebur128=peak=true:framelog=verbose -f null - 2>&1 |
  grep -E 'I: +|Peak: +|frame=|error'
done | tee research/study-decode.txt

ruby verify_sync.rb Boiling Return Cascade Midair HotMetal Residue Flakes Solos | tee research/study-sync.txt
