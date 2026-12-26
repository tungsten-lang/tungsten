#!/bin/bash
# How close the videos run.sh left in OUT are to reference.c, and to each other:
#
#   RAW=frames.rgba OUT=/tmp/video_edit benchmarks/video_edit/quality.sh [job:setting ...]
#
# First the pictures each program gives the encoder, then the decoded videos:
# PSNR of Y', Cb and Cr, SSIM (luma, all) and VMAF over every fifth frame. Two
# traps in ffmpeg's comparisons, both met here:
#   - an untagged raw file against a BT.709 video gets a conversion inserted
#     silently (3 dB and more of error), so every input is tagged and the
#     script stops if ffmpeg converts anything but P010's layout;
#   - setpts=N/12/TB truncates in a movie's own time base and pairs frames with
#     their neighbours, so settb comes first.
# Needs about 2 GB in OUT, removed afterwards.
set -eo pipefail
source "$(dirname "$0")/common.sh"
cases=("$@")
[ ${#cases[@]} -gt 0 ] || cases=(plain:speed plain:normal edit:speed edit:normal)
[ "$OUT/reference" -nt "$here/reference.c" ] || clang -O3 -ffp-contract=fast -o "$OUT/reference" "$here/reference.c"
for l in logo title; do ffmpeg -v error -y -i "$OUT/$l.png" -f rawvideo -pix_fmt rgba "$OUT/$l.rgba"; done
trap 'rm -f "${OUT:?}/ref_plain.yuv" "${OUT:?}/ref_edit.yuv" "${OUT:?}/given.p010" "${OUT:?}/log.txt"' EXIT

tags=(-color_range tv -colorspace bt709 -s 3840x2160 -r 12)
fifth='select=not(mod(n\,5)),settb=1/12,setpts=N,format=yuv420p10le'
all='settb=1/12,setpts=N,format=yuv420p10le'
report() { # name, filters of the first and the second input; inputs in $inputs
  ffmpeg -hide_banner -v verbose "${inputs[@]}" -filter_complex "[0:v]$2,split=3[a][b][c];[1:v]$3,split=3[x][y][z];[a][x]psnr;[b][y]ssim;[c][z]libvmaf=n_threads=8" -fps_mode passthrough -f null - 2> "$OUT/log.txt"
  if grep -q "color matrix differs" "$OUT/log.txt"; then
    echo "quality.sh: ffmpeg converted an input's colours:" >&2; grep "auto_scale" "$OUT/log.txt" >&2; exit 1
  fi
  awk -v name="$1" '
    /PSNR y:/ { for (i = 1; i <= NF; i++) if ($i ~ /^(y|u|v):/) p = p " " substr($i, 1, 7) }
    /SSIM Y:/ { for (i = 1; i <= NF; i++) if ($i ~ /^(Y|All):/) s = s " " $i }
    /VMAF score/ { v = $NF }
    END { printf "%-38s PSNR%-27s SSIM%s  VMAF %.2f\n", name, p, s, v }' "$OUT/log.txt"
}
reference=(-f rawvideo -pix_fmt yuv420p10le "${tags[@]}" -i)
given=(-f rawvideo -pix_fmt p010le "${tags[@]}" -i "$OUT/given.p010")

"$OUT/reference" plain "$RAW" 3840 2160 0 5 24 "$OUT/ref_plain.yuv"
"$OUT/reference" edit "$RAW" 3840 2160 0 5 24 "$OUT/ref_edit.yuv" "$OUT/logo.rgba" 3330 90 420 420 "$OUT/title.rgba" 199 189 1140 188 1.08 1.15 24 0.35
for job in plain edit; do
  inputs=("${given[@]}" "${reference[@]}" "$OUT/ref_$job.yuv")
  if [ $job = plain ]; then
    ffmpeg -v error -y "${plain_in[@]}" -i "$RAW" -vf "select=not(mod(n\,5)),$plain_graph" -fps_mode passthrough -frames:v 24 -f rawvideo "$OUT/given.p010"
  else
    graphs=()
    for g in "${edit_graphs[@]}"; do
      case "$g" in "[0:v]"*) g="[0:v]select=not(mod(n\,5)),${g#"[0:v]"}" ;; esac
      graphs+=(-filter_complex "$g")
    done
    ffmpeg -v error -y "${raw_in[@]}" -i "$RAW" -i "$OUT/logo.png" -i "$OUT/title.png" "${graphs[@]}" -fps_mode passthrough -frames:v 24 -f rawvideo "$OUT/given.p010"
  fi
  report "$job, before encoding: ffmpeg" "$all" "$all"
  "$root/bin/tungsten" "$here/pictures.w" "$RAW" "$OUT/given.p010" $job "$OUT"
  report "$job, before encoding: tungsten" "$all" "$all"
done
for c in "${cases[@]}"; do
  job="${c%%:*}"; setting="${c##*:}"
  for prog in ffmpeg tungsten; do
    [ -f "$OUT/${prog}_${job}_$setting.mp4" ] || continue
    inputs=(-i "$OUT/${prog}_${job}_$setting.mp4" "${reference[@]}" "$OUT/ref_$job.yuv")
    report "$job $setting: $prog" "$fifth" "$all"
  done
  if [ "$setting" != speedb ]; then
    inputs=(-i "$OUT/tungsten_${job}_$setting.mp4" -i "$OUT/ffmpeg_${job}_$setting.mp4")
    report "$job $setting: tungsten against ffmpeg" "$fifth" "$fifth"
  fi
done
