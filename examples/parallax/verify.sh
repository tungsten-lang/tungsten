#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ruby audit.rb
ruby verify_flow.rb research/timing.txt research/bumper.txt
ruby verify_heat.rb research/timing.txt research/bumper.txt
ruby verify_heat.rb research/cold.txt cold
ruby verify_bubbles.rb print seal cold prefix
ruby verify_rain.rb print seal cold prefix
ruby verify_sound.rb
shasum -a 256 -c research/checksums.txt
for file in release/Parallax.mp4 release/Trailer.mp4 release/Intro.mp4 release/Quench.mp4; do
  echo "$file"
  ffprobe -v error -show_entries stream=codec_name,width,height,duration,r_frame_rate,sample_rate,channels,pix_fmt,nb_frames -of compact "$file"
  ffmpeg -nostats -xerror -hide_banner -i "$file" -map 0:v:0 -map 0:a:0 -af ebur128=peak=true:framelog=verbose -f null - 2>&1 |
      grep -E 'I: +|Peak: +|frame=|error'
done | tee research/decode.txt

ruby verify_sync.rb Parallax Trailer Quench | tee research/sync.txt
