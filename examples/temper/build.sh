#!/bin/bash
# Run on macOS with a Metal device. Reuse the captured races on a re-edit.
set -euo pipefail
T=$(cd "$(dirname "$0")" && pwd)
cd "$T/../.."
ARRANGER="$PWD/../arranger"
export TUNGSTEN_BACKEND=clang
mkdir -p "$T/work" "$T/out"
unset FILM_SCALE FILM_FPS FILM_CODEC
build() {
  bin/tungsten --release -o "$T/work/$1" "$2"
}
if [[ "${1:-}" != --deliver ]]; then
  ruby "$T/bench/labels.rb"
  ruby "$T/score/compose.rb"
  "$ARRANGER/bin/render" "$T/score" cues.txt temper 2>&1 | tee "$T/capture/performance.log"
  bin/tungsten "$T/src/kernels.w"
  for name in level strip film check; do
    build "$name" "$T/src/$name.w"
  done
  build av-media bits/tungsten-av/lib/media_worker.w
  "$T/work/strip" "$T/score/temper.txt" "$T/score/bars.csv" "$T/score/notation.txt" "$T/capture/strip.png" "$T/capture/strip.txt"
  "$T/work/level" "$T/score/out/temper.wav" "$T/out/Temper.wav" 120 | tee "$T/capture/mix.log"
  if [[ ! -s "$T/capture/mersenne.txt" ]]; then
    build mersenne "$T/bench/mersenne.w"
    "$T/work/mersenne" > "$T/work/digits.txt"
    ruby -e 'abort "invalid digit count" unless File.size(ARGV[0]) == 41_024_321' "$T/work/digits.txt"
    mv "$T/work/digits.txt" "$T/capture/mersenne.txt"
  fi
fi
cd "$T"
work/film still 30.42 "$T/out/Quench.png"
FILM_MBPS=12 work/film render "$T/work/master.mp4" "$T/work" "$T/out/Temper.wav" | tee capture/render.log
work/check "$T/work/master.mp4" hevc10 1920 1080 7200
mv work/master.mp4 out/Tungsten.mp4
ruby deliver.rb
