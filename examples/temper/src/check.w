# check.w: is a delivery right? Container, codec, frames, audio length and colour through core/media.
# usage: check <film.mp4> <hevc10|h264> <width> <height> <frames>
a = ARGV
r = MediaVerify.check(a[0], codec: a[1], width: a[2].to_i, height: a[3].to_i, rate: [60, 1], frames: a[4].to_i, tc_start: nil)
<< MediaVerify.format(r)
exit(r[:ok] ? 0 : 1)
