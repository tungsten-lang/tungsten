#!/bin/bash
# Wall and CPU seconds of Tungsten and ffmpeg, interleaved:
#
#   RAW=frames.rgba OUT=/tmp/video_edit benchmarks/video_edit/run.sh [rounds] [frames] [job:setting ...]
#
# Jobs are plain and edit, settings normal, speed and speedb (Tungsten only:
# speed priority with B-frames). Prints medians and [minima] over the rounds
# (default 7, 120 frames each) and the file sizes. See common.sh.
set -eo pipefail
source "$(dirname "$0")/common.sh"
rounds="${1:-7}"; frames="${2:-120}"; shift $(($# < 2 ? $# : 2))
cases=("$@")
[ ${#cases[@]} -gt 0 ] || cases=(plain:speed plain:normal edit:speed edit:normal)
build
log="$OUT/times.tsv"; : > "$log"
TIMEFORMAT='%R %U %S'
one() { # program job setting
  local f="$OUT/$1_$2_$3.mp4" t
  t="$( { time "$1_run" "$2" "$3" "$frames" "$f" >/dev/null; } 2>&1 )"
  printf '%s\t%s\t%s\t%s\t%s\n' "$2" "$3" "$1" "$(echo "$t" | tail -1 | tr ' ' '\t')" "$(stat -f %z "$f")" >> "$log"
}
for ((k = 0; k < rounds; k++)); do
  for c in "${cases[@]}"; do
    job="${c%%:*}"; setting="${c##*:}"
    if [ "$setting" = speedb ]; then one tungsten "$job" "$setting"
    elif [ $((k % 2)) = 0 ]; then one ffmpeg "$job" "$setting"; one tungsten "$job" "$setting"
    else one tungsten "$job" "$setting"; one ffmpeg "$job" "$setting"; fi
  done
done
python3 - "$log" "$frames" <<'PY'
import sys, statistics as st
rows, n = {}, int(sys.argv[2])
for line in open(sys.argv[1]):
    job, setting, prog, wall, user, sys_, size = line.split('\t')
    rows.setdefault((job, setting, prog), []).append((float(wall), float(user) + float(sys_), int(size)))
print(f"{'job':6} {'setting':8} {'program':9} {'wall s':>14} {'fps':>5} {'CPU s':>14} {'MB':>6}  runs")
for (job, setting, prog), v in rows.items():
    w, c = [x[0] for x in v], [x[1] for x in v]
    print(f"{job:6} {setting:8} {prog:9} {st.median(w):6.2f} [{min(w):.2f}] {n / st.median(w):5.0f} {st.median(c):6.2f} [{min(c):.2f}] {v[-1][2] / 1e6:6.1f}  {len(v)}")
PY
