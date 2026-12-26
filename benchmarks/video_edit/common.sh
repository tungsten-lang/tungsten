# Shared by run.sh and quality.sh: the frames, the settings and ffmpeg's command.
#
#   RAW     3840 x 2160 RGBA frames, at least 120 of them (required)
#   OUT     scratch directory for programs, images and videos (required)
#
# Both programs read the same raw file from the page cache and write HEVC
# Main10 in MP4 at 100 Mbit/s with a key frame every 48 frames.
#
# ffmpeg's speed priority (-prio_speed 1) encodes no B-frames whatever -bf
# says, so Tungsten's "speed" runs without them too (reorder: false).
#
# ffmpeg's edit is the fastest graph found that keeps the picture (ffmpeg 9.1,
# M6; ms a frame, filters only):
#
#   13.2  this one: 8-bit RGB planes, the blur at 1/8 size, swscale's new
#         ("unstable") code, a graph a stage so that stages overlap
#   14.1  the same, enlarging the blur with bicubic; 15.4 with scale_vt
#   16.5  the same in one graph; 26.3 with the old swscale
#   15.6  the blur by Core Image (coreimage=CIGaussianBlur), another picture
#   28.8  the grade by eq in Y'CbCr, 44 dB from the reference
#   64.2  gblur=sigma=24:steps=3 at full size
#
# This build has no drawtext and no GPU blend, blur or overlay; the title is a
# PNG, drawn once by the same text engine. ffmpeg's plain conversion is the one
# with the least CPU that keeps the picture: fast_bilinear, four threads.

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
: "${RAW:?set RAW to a file of 3840x2160 RGBA frames}"
: "${OUT:?set OUT to a scratch directory}"

contrast='clip((val-127.5)*1.08+127.5\,0\,255)'
saturation='1.118110:-0.107280:-0.010830:0:-0.031890:1.042720:-0.010830:0:-0.031890:-0.107280:1.139170:0'
tv=':out_color_matrix=bt709:out_range=tv:out_chroma_loc=left'
raw_in=(-f rawvideo -pix_fmt rgba -s 3840x2160 -r 60)
plain_in=(-filter_threads 4 "${raw_in[@]}")
plain_graph="scale=flags=fast_bilinear$tv,format=p010le"
edit_graphs=(
  "[0:v]format=gbrp,lutrgb=r=$contrast:g=$contrast:b=$contrast,colorchannelmixer=$saturation,split[a][b];[b]scale=480:270:flags=area+unstable,gblur=sigma=2.93:steps=3[d]"
  "[d]scale=3840:2160:flags=bilinear+unstable[c]"
  "[a][c]blend=all_mode=screen:all_opacity=0.35[g];[g][1:v]overlay=3330:90:format=gbrp[h];[h][2:v]overlay=199:189:format=gbrp[z]"
  "[z]scale=flags=bilinear+unstable$tv,format=p010le"
)
encoder=(-c:v hevc_videotoolbox -profile:v main10 -b:v 100M -g 48 -bf 2
         -color_primaries bt709 -color_trc bt709 -colorspace bt709 -tag:v hvc1)

# ffmpeg_run plain|edit normal|speed frames out.mp4
ffmpeg_run() {
  local speed=() loop=() graphs=() g
  [ "$2" = normal ] || speed=(-prio_speed 1)
  [ "$3" -le 120 ] || loop=(-stream_loop $((($3 + 119) / 120 - 1)))
  if [ "$1" = plain ]; then
    ffmpeg -v error -y "${plain_in[@]}" "${loop[@]}" -i "$RAW" -vf "$plain_graph" "${encoder[@]}" "${speed[@]}" -frames:v "$3" "$4"
  else
    for g in "${edit_graphs[@]}"; do graphs+=(-filter_complex "$g"); done
    ffmpeg -v error -y "${raw_in[@]}" "${loop[@]}" -i "$RAW" -i "$OUT/logo.png" -i "$OUT/title.png" "${graphs[@]}" "${encoder[@]}" "${speed[@]}" -frames:v "$3" "$4"
  fi
}

# tungsten_run plain|edit normal|speed|speedb frames out.mp4
tungsten_run() { "$OUT/edit" "$RAW" "$4" "$2" "$1" "$OUT" "$3"; }

build() {
  mkdir -p "$OUT"
  "$root/bin/tungsten" -o "$OUT/edit" --release "$here/edit.w" >/dev/null
  "$root/bin/tungsten" "$here/assets.w" "$OUT"
}
