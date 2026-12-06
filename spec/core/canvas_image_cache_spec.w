# spec: compiled -- Canvas draws through the runtime's CoreGraphics bridge, linked only into compiled programs
# spec: interpreter-rejects -- Canvas is compiled-only
# The native image cache behind Canvas.load_image keeps path images within bounds, as the C runtime
# did before the port to Tungsten: a program that loads image after image and never releases them
# (studio's render workers draw every frame of a long call this way) must not fail with
# "Canvas: image cache full (4096)". The least recently used path image is dropped (its handle goes
# stale; loading the file again decodes it again), and an image that is drawn all along (a still on
# every frame) is kept. The 4 GiB byte budget is the same rule by size; it needs 4 GiB of images to
# exercise, so this spec checks the slot limit, which uses the same least-recently-used choice.
#
# Run:
#   bin/tungsten spec/core/canvas_image_cache_spec.w

passed = Atomic.new(0)

-> check(name, condition)
  raise "FAIL " + name if !condition
  passed.increment()
  << "PASS " + name

if !Canvas.available?
  << "ALL PASS canvas_image_cache_spec (0 checks, stub build)"
  exit(0)

TMP = "/tmp/tungsten_canvas_image_cache_spec_" + OS.capture("echo $PPID").strip()
Dir.mkdir_p(TMP)

# 4,200 distinct 2x2 PNGs: more files than the table's 4,096 slots.
N = 4200
src = Canvas.new(2, 2)
i = 0
while i < N
  src.clear(i)
  src.write_png(TMP + "/" + i.to_s + ".png")
  i += 1
src.close

dst = Canvas.new(2, 2)
still = Canvas.load_image(TMP + "/0.png")
first = Canvas.load_image(TMP + "/1.png")
failed = nil
i = 2
begin
  while i < N
    img = Canvas.load_image(TMP + "/" + i.to_s + ".png")
    dst.image(img, 0, 0)
    dst.image(still, 0, 0)
    i += 1
rescue e
  failed = e.to_s
check("4,200 path images load without releasing any (no 'image cache full')", failed == nil)
check("the table stays within its 4,096 slots", Canvas.stats[:images] <= 4096)

msg = nil
begin
  dst.image(still, 0, 0)
rescue e
  msg = e.to_s
check("an image drawn after every load is kept", msg == nil)

msg = nil
begin
  dst.image(first, 0, 0)
rescue e
  msg = e.to_s
check("the least recently used image was dropped, and its handle is stale", msg != nil && msg.index("released") != nil)

again = Canvas.load_image(TMP + "/1.png")
check("loading a dropped image's file again decodes it again", again.width == 2 && again.height == 2)

Canvas.purge_images
dst.close
i = 0
while i < N
  File.delete(TMP + "/" + i.to_s + ".png")
  i += 1
Dir.rmdir(TMP)

<< "ALL PASS canvas_image_cache_spec ([passed.load()] checks)"
