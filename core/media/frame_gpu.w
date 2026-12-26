# frame_gpu — the host side of the GPU video path: frame sources, the blurs'
# plans and the command buffers that run core/media/kernels.w. VideoEncoder and
# FrameEffects are the public faces; nothing here is meant to be called from a
# program.
#
# Every picture is a plain Metal buffer. Sources are the caller's own pages (a
# mapped file, a ByteArray, a Metal buffer) or a decoder's surface; targets
# are the planes of the encoder's own pixel buffers. The runtime
# (w_media_gpu_source, w_media_surface_buffers) wraps both without copying.

use core/metal
use core/mutex
use core/media/kernels_msl

MEDIA_GPU = [nil]            # nil: not tried; false: no Metal here; else {device:, pipes:, queues:}
MEDIA_GPU_LOCK = Mutex.new
MEDIA_KERNELS = ["frame_yuv", "frame_fx_reduce", "frame_fx_conv", "frame_fx_yuv", "frame_fx_rgb"]
MEDIA_MAX_EFFECTS = 64

# The device and compiled kernels, or false without Metal
# (TUNGSTEN_MEDIA_NO_METAL set to anything also says no). Strict floating
# point: a kernel's results do not depend on what the shader compiler reorders.
-> media_gpu
  return false if env("TUNGSTEN_MEDIA_NO_METAL") != nil
  g = MEDIA_GPU[0]
  return g if g != nil
  MEDIA_GPU_LOCK.lock
  if MEDIA_GPU[0] == nil
    made = false
    if ccall("w_media_available")
      dev = nil
      begin
        dev = metal_device()
      rescue e
        dev = nil
      if dev != nil
        lib = metal_compile_source(dev, media_kernels_msl(), true)
        pipes = {}
        MEDIA_KERNELS.each -> (k) pipes[k] = metal_pipeline(lib, k)
        made = {device: dev, pipes: pipes, queues: []}
    MEDIA_GPU[0] = made
  MEDIA_GPU_LOCK.unlock
  MEDIA_GPU[0]

# A command queue nobody else is using: a batch is open on one queue at a time,
# and encoders may run on several threads.
-> media_gpu_queue(g)
  MEDIA_GPU_LOCK.lock
  q = g[:queues].size > 0 ? g[:queues].pop : nil
  MEDIA_GPU_LOCK.unlock
  q == nil ? metal_queue(g[:device]) : q

-> media_gpu_queue_done(g, q)
  MEDIA_GPU_LOCK.lock
  g[:queues].push(q)
  MEDIA_GPU_LOCK.unlock
  nil

# Bit shifts of R, G and B in a little-endian 32-bit pixel, or nil.
-> media_shifts(input)
  return [0, 8, 16] if input == "rgba"
  return [16, 8, 0] if input == "bgra"
  return [8, 16, 24] if input == "argb"
  nil


# One frame as the kernels read it. kind: 0 packed 8-bit, 1 RGBA32F, 2 P010,
# 3 NV12; stride and cstride in pixels / samples. held: Metal buffers to
# release after the frame. settled: the pages may not be left to the GPU after
# the call that brought them returns.
+ FrameSource
  ro :kind, :main, :chroma, :stride, :cstride, :shifts, :held, :surface, :settled

  -> new(@kind, @main, @chroma, @stride, @cstride, @shifts, @held, @surface, @settled)

  # Pixels in the caller's memory: input is rgba, bgra, argb or rgba32f.
  # shared: the program's own Metal buffers are written on our queue.
  -> .pixels(pixels, offset, stride, width, height, input, shared)
    bpp = input == "rgba32f" ? 16 : 4
    s = ccall("w_media_gpu_source", pixels, offset, stride, width * bpp, height)
    raise "media: Metal is not available" if s == nil
    if s[1] % bpp != 0
      metal_buffer_release(s[0])
      raise "media: stride must be a multiple of [bpp] bytes for [input] frames"
    settled = s[2] == 1 || (s[2] == 3 && !shared)
    FrameSource.new(bpp == 16 ? 1 : 0, s[0], s[0], s[1] / bpp, 0, bpp == 16 ? [0, 0, 0] : media_shifts(input), [s[0]], nil, settled)

  # A decoded surface (a handle of the runtime's): BT.709 limited-range 4:2:0.
  -> .surface(handle, width, height)
    own = ccall("w_media_surface_retain", handle)
    b = ccall("w_media_surface_buffers", own)
    raise "media: this surface cannot be read by the GPU" if b == nil
    ten = b[0] == 0x78343230
    if (!ten && b[0] != 0x34323076) || b[1] != width || b[2] != height
      ccall("w_media_surface_release", own)
      raise "media: a surface must be a [width]x[height] 4:2:0 limited-range picture (nv12 or p010)"
    sz = ten ? 2 : 1
    FrameSource.new(ten ? 2 : 3, b[3], b[5], b[4] / sz, b[6] / sz, [0, 0, 0], [b[3], b[5]], own, false)

  -> release
    @held.each -> (b) metal_buffer_release(b)
    @held = []
    ccall("w_media_surface_release", @surface) if @surface != nil
    @surface = nil
    nil


# Where a frame goes: Y'CbCr planes (bits 8 or 10, vsub 2 for 4:2:0 or 1 for
# 4:2:2) or packed RGB (vsub 0; bits 8 or 32). Strides in samples.
+ FrameTarget
  ro :bits, :vsub, :siting, :main, :chroma, :stride, :cstride

  -> new(@bits, @vsub, @siting, @main, @chroma, @stride, @cstride)

  # The planes of a pixel buffer of the encoder's pool, or nil when Metal
  # cannot map them. siting: 0 left, 1 centre, 2 top left.
  -> .surface(handle, siting)
    b = ccall("w_media_surface_buffers", handle)
    return nil if b == nil
    ten = b[0] != 0x34323076
    sz = ten ? 2 : 1
    FrameTarget.new(ten ? 10 : 8, b[0] == 0x78343232 ? 1 : 2, siting, b[3], b[5], b[4] / sz, b[6] / sz)

  -> release
    metal_buffer_release(@main)
    metal_buffer_release(@chroma)
    nil


# How one blur runs. The Gaussian is applied to a copy decimated by d (a power
# of two, at least two source pixels a standard deviation), so its cost does
# not grow with sigma:
#
#   1. low-pass by a Gaussian of 0.75 d and take every d-th sample, x then y;
#   2. a Gaussian on that small picture, x then y;
#   3. the final kernel interpolates it with cubic B-splines.
#
# The three spreads (0.75 d, the small Gaussian's and the B-spline's own
# d^2 / 3) add up to sigma^2; the result is within 1.4e-4 of full scale of the
# true Gaussian. Below sigma 4 the convolution runs at full size and is exact.
# Edges repeat the picture's border pixels.
+ BlurPlan
  ro :step, :margin, :width, :height, :offset, :first, :count, :taps, :passes

  -> new(device, sigma, w, h, @offset)
    d = 1
    while sigma / (d * 2) >= ~2.0
      d = d * 2
    @step = d
    @margin = d == 1 ? 0 : 4
    @width = (w + d - 1) / d + 2 * @margin
    @height = (h + d - 1) / d + 2 * @margin
    if d == 1
      t = BlurPlan.gaussian(sigma, ~0.0)
      @count = t.size
      @first = 0 - t.size / 2
      @taps = BlurPlan.floats(device, t)
      # [pipeline source, destination, taps, constants, output size]
      @passes = [[:a, :work, @taps, BlurPlan.ints(device, [@width, @height, h, @width, 1, 0, @first, @count, 1, @offset]), @width, @height]]
    else
      t = BlurPlan.decimator(d)
      @count = t.size
      @first = d / 2 - 3 * d
      @taps = BlurPlan.floats(device, t)
      small = Math.sqrt((sigma * sigma - ~0.5625 * d * d - d * d / ~3.0) / (d * d))
      g = BlurPlan.gaussian(small, ~0.0)
      gt = BlurPlan.floats(device, g)
      r = g.size / 2
      @passes = [[:a, :b, @taps, BlurPlan.ints(device, [@width, @height, h, @width, d, @margin, @first, @count, 1, 0]), @width, @height],
                 [:b, :a, gt, BlurPlan.ints(device, [@width, @height, @width, @width, 1, 0, 0 - r, g.size, 0, 0]), @width, @height],
                 [:a, :work, gt, BlurPlan.ints(device, [@width, @height, @height, @width, 1, 0, 0 - r, g.size, 1, @offset]), @width, @height]]

  # Weights of a Gaussian of `sigma` samples out to four of them, summing to 1.
  -> .gaussian(sigma, shift)
    r = (sigma * ~4.0).ceil.to_i
    BlurPlan.normalized((0..2 * r).map -> (i) Math.exp(~0.0 - (i - r + shift) * (i - r + shift) / (~2.0 * sigma * sigma)))

  # The 6 d weights of the decimating Gaussian, centred between two samples.
  -> .decimator(d)
    s = ~0.75 * d
    BlurPlan.normalized((0..6 * d - 1).map -> (i) Math.exp(~0.0 - (i - 3 * d + ~0.5) * (i - 3 * d + ~0.5) / (~2.0 * s * s)))

  -> .normalized(t)
    sum = ~0.0
    t.each -> (v) sum += v
    t.map -> (v) v / sum

  -> .floats(device, t)
    b = metal_buffer(device, t.size * 4)
    t.each_with_index -> (v, i) metal_buffer_write_f32(b, i, v)
    b

  -> .ints(device, t)
    b = metal_buffer(device, t.size * 4)
    t.each_with_index -> (v, i) metal_buffer_write_i32(b, i, v)
    b

  -> release
    metal_buffer_release(@taps)
    @passes.each_with_index -> (p, i)
      metal_buffer_release(p[3])
      metal_buffer_release(p[2]) if i == 1
    nil


# Runs frames on one queue: `depth` of them may be unfinished at a time.
+ FramePass
  ro :queue

  -> new(@width, @height, @effects, queue, depth)
    @gpu = media_gpu()
    raise "media: Metal is not available" if @gpu == false
    @own = queue == nil
    @queue = @own ? media_gpu_queue(@gpu) : queue
    @depth = depth + 1
    @slots = (0..@depth - 1).map -> (i) []
    @turn = 0
    @empty = metal_buffer(@gpu[:device], 16)

  # The u32 and f32 parameter buffers of one kernel run, reused every
  # `depth + 1` frames, when the GPU has finished with them.
  -> params(slot, k)
    list = @slots[slot]
    while list.size <= k
      words = 32 + (@effects == nil ? 0 : 32 * MEDIA_MAX_EFFECTS)
      list.push([metal_buffer(@gpu[:device], words * 4), metal_buffer(@gpu[:device], words * 4)])
    list[k]

  # Encode one frame and commit it. Returns the command buffer: whoever gets
  # it waits for it (metal_command_buffer_wait) before touching the target.
  -> run(source, target)
    slot = @turn % @depth
    @turn += 1
    active = @effects == nil ? [] : @effects.prepare
    pipes = @gpu[:pipes]
    exact = target.vsub != 0 && source.kind == 0 && active.size == 0
    metal_batch_begin(@queue)
    unless exact
      n = 0
      active.each_with_index -> (e, i)
        if e.kind == 2
          n += 1
          blur(params(slot, n), source, target, active, e.plan, i)
    pq = params(slot, 0)
    write(pq, source, target, active, active.size)
    if exact
      bufs = [source.main, target.main, target.chroma, target.main, target.chroma, pq[0]]
      dispatch(pipes["frame_yuv"], bufs, (@width + 1) / 2, (@height + target.vsub - 1) / target.vsub)
    elsif target.vsub == 0
      dispatch(pipes["frame_fx_rgb"], inputs(source, pq) + [target.main, target.main], @width, @height)
    else
      bufs = inputs(source, pq) + [target.main, target.chroma, target.main, target.chroma]
      dispatch(pipes["frame_fx_yuv"], bufs, (@width + 1) / 2, (@height + target.vsub - 1) / target.vsub)
    metal_batch_commit_async(@queue)

  -> inputs(source, pq)
    atlas = @effects == nil || @effects.atlas == nil ? @empty : @effects.atlas
    work = @effects == nil || @effects.work == nil ? @empty : @effects.work
    [source.main, source.main, source.main, source.chroma, source.main, source.chroma, atlas, work, pq[0], pq[1]]

  -> blur(pq, source, target, active, plan, n)
    write(pq, source, target, active, n)
    p = pq[0]
    metal_buffer_write_i32(p, 14, plan.step)
    metal_buffer_write_i32(p, 15, plan.margin)
    metal_buffer_write_i32(p, 16, plan.first)
    metal_buffer_write_i32(p, 17, plan.count)
    metal_buffer_write_i32(p, 18, plan.width)
    temp = {a: @effects.temp_a, b: @effects.temp_b, work: @effects.work}
    dispatch(@gpu[:pipes]["frame_fx_reduce"], inputs(source, pq) + [plan.taps, temp[:a]], plan.width, @height)
    plan.passes.each -> (s)
      dispatch(@gpu[:pipes]["frame_fx_conv"], [temp[s[0]], temp[s[1]], s[2], s[3]], s[4], s[5])
    nil

  -> dispatch(pipeline, bufs, w, h)
    metal_dispatch_3d(@queue, pipeline, bufs, (w + 15) / 16, (h + 15) / 16, 1, 16, 16, 1)

  -> write(pq, source, target, active, count)
    p = pq[0]
    s = source.shifts
    words = [@width, @height, source.stride, s[0], s[1], s[2], target.bits, target.siting, target.vsub == 0 ? 1 : target.vsub,
             target.stride, target.cstride, source.kind, source.cstride, count]
    i = 0
    while i < words.size
      metal_buffer_write_i32(p, i, words[i])
      i += 1
    active.each_with_index -> (e, k) e.write(p, 32 + 32 * k, pq[1], 32 * k)
    nil

  -> close
    media_gpu_queue_done(@gpu, @queue) if @own
    @own = false
    @slots.each -> (list) list.each -> (pq)
      metal_buffer_release(pq[0])
      metal_buffer_release(pq[1])
    @slots = []
    metal_buffer_release(@empty) if @empty != nil
    @empty = nil
    nil
