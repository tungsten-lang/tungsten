#!/bin/bash
# Cross-check every export in a second decoder after the AV worker checks.
set -euo pipefail
cd "$(dirname "$0")"
for f in out/Tungsten.mp4 out/Tungsten-share.mp4 out/Tungsten-intro.mp4; do
  echo "$f"
  ffmpeg -v error -xerror -i "$f" -map 0:v:0 -map 0:a:0 -f null -
  ffprobe -v error -show_entries stream=codec_name,width,height,r_frame_rate,nb_frames,duration,channels,sample_rate,pix_fmt -of compact "$f"
  ffmpeg -nostats -loglevel info -i "$f" -vn -af ebur128=peak=true:framelog=verbose -f null - 2>&1 |
    grep -E 'I: +|LRA: +|Peak: +'
done | tee capture/decode.log
shasum -a 256 out/Quench.png out/Temper.wav out/Tungsten{,-intro,-share}.mp4 score/out/temper.wav > capture/SHA256SUMS
