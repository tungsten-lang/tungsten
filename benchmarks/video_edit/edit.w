# One plain encode, or one edit (grade, glow, logo, title), of raw frames:
#
#   edit raw.rgba out.mp4 normal|speed|speedb plain|edit assets-dir frames [stats]
#
# 3840 x 2160 RGBA, 60 fps, HEVC Main10 at 100 Mbit/s, a closed GOP every 48 frames.
# normal: B-frames, as ffmpeg's -bf 2. speed: speed priority without B-frames, which is
# what ffmpeg's -prio_speed 1 encodes even with -bf 2. speedb: speed priority with B-frames.
# More than 120 frames start the file again.
W = 3840
H = 2160
DIR = ARGV[4]                                  # logo.png of assets.w
frames = File.mmap(ARGV[0])
fx = nil
if ARGV[3] == "edit"
  fx = FrameEffects.new(W, H)
  fx.grade(contrast: 1.08, saturation: 1.15)
  fx.glow(24, opacity: 0.35)
  fx.image("[DIR]/logo.png", 3330, 90)
  fx.text("Tungsten 4K", 200, 330, size: 190, weight: "bold", fill: "#ffffff")
enc = VideoEncoder.new(W, H, codec: :hevc10, rate: [60, 1], bitrate: 100_000_000, speed: ARGV[2] != "normal", reorder: ARGV[2] != "speed", effects: fx)
out = Mux.new(ARGV[1], rate: [60, 1])
ready = nil
n = ARGV[5].to_i
i = 0
while i < n
  enc.encode(frames, W * 4, i % 120 * W * H * 4)
  i += 1
  if i % 48 == 0 || i == n
    out.append(ready) if ready != nil          # the segment before this one: encoded by now
    ready.release if ready != nil
    ready = enc.segment
out.append(ready)
out.close
<< enc.stats if ARGV[6] == "stats"
enc.close
