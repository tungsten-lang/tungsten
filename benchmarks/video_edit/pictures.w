# The P010 frames the encoder is given, before any compression:
#
#   pictures raw.rgba out.p010 plain|edit assets-dir
#
# Every fifth of 120 frames, for quality.sh.
use core/media/frame_gpu

W = 3840
H = 2160
frames = File.mmap(ARGV[0])
fx = nil
if ARGV[2] == "edit"
  fx = FrameEffects.new(W, H)
  fx.grade(contrast: 1.08, saturation: 1.15)
  fx.glow(24, opacity: 0.35)
  fx.image("[ARGV[3]]/logo.png", 3330, 90)
  fx.text("Tungsten 4K", 200, 330, size: 190, weight: "bold", fill: "#ffffff")
enc = VideoEncoder.new(W, H, codec: :hevc10, effects: fx)
pass = FramePass.new(W, H, fx, nil, 1)
out = File.open(ARGV[1], "w")
i = 0
while i < 120
  surface = ccall("w_media_encoder_surface", enc.handle)
  target = FrameTarget.surface(surface, 0)
  source = FrameSource.pixels(frames, i * W * H * 4, nil, W, H, "rgba", false)
  metal_command_buffer_wait(pass.run(source, target))
  out.write(ccall("w_media_surface_bytes", surface))
  source.release
  target.release
  ccall("w_media_surface_release", surface)
  i += 5
out.close
