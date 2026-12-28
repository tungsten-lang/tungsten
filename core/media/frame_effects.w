# FrameEffects — colour, blur, glow, images and text applied to video frames on
# the GPU, on their way into a VideoEncoder.
#
#   fx = FrameEffects.new(3840, 2160)
#   fx.grade(contrast: 1.1, saturation: 1.2)
#   fx.glow(24, opacity: 0.35)                          # a sigma-24 blur screened back
#   logo = fx.image("logo.png", 3420, 90, opacity: 0.9) # alpha honoured
#   fx.text("TUNGSTEN", 200, 1960, size: 160, weight: "bold", fill: "#fff")
#
#   enc = VideoEncoder.new(3840, 2160, codec: :hevc10, rate: [60, 1], effects: fx)
#   while px = next_frame()
#     logo.opacity = fade(enc.frames)                   # effects are live: change them between frames
#     enc.encode(px)
#
# Effects apply in the order they were added, each to the result of the ones
# before. They work on R'G'B' code values in 0..1 (what an editor's or ffmpeg's
# 8-bit filters work on; nothing is linearised), in 32-bit floats from the
# source pixel to the encoder's 10-bit (or 8-bit) Y'CbCr: a frame is never
# rounded to 8 bits on the way, and no full-size picture is stored in between.
# Each result is limited to 0..1. The source's alpha is ignored: a frame is
# opaque.
#
#   grade(contrast:, saturation:, brightness:)   about mid grey 0.5 and BT.709 luma
#   color_matrix([12 numbers])                   any 3 x 4 matrix on [r, g, b, 1]
#   blur(sigma)                                  the picture so far, blurred
#   glow(sigma, opacity:, mode: :screen)         the same, blended back over it
#   image(src, x, y, width:, height:, opacity:, mode:)   a path, Canvas or CanvasImage
#   text(string, x, y, size:, family:, fill:, ...)       Canvas#text's options; y is the baseline
#
# Blend modes: :normal, :screen, :add, :multiply, for layers with alpha and
# for glow. Positions may be fractions of a pixel (interpolated linearly).
# Every method returns the FrameEffect: opacity, x, y and mode may be set
# between frames; opacity 0 costs nothing.
#
# The blur is a true Gaussian of any sigma from 0.3 up, border pixels
# repeated, within 1e-4 of full scale (a tenth of a 10-bit step), and its
# cost does not grow with sigma (BlurPlan, core/media/frame_gpu.w).
#
# render(pixels) gives one frame back as RGBA bytes (stills, previews, tests).
#
# Needs Metal and macOS 15: FrameEffects.available? says whether this machine
# has it, and new raises when it does not. Give each encoder its own
# FrameEffects; two may not share one at the same time. The kernels are
# Tungsten `@gpu` functions (core/media/kernels.w).

use core/media/frame_gpu

FRAME_BLEND_MODES = {"normal" => 0, "screen" => 1, "add" => 2, "multiply" => 3}

# One effect. kind: 1 colour matrix, 2 blurred picture, 3 layer.
+ FrameEffect
  ro :kind, :sigma, :width, :height, :pixels, :plan, :offset
  rw :opacity, :x, :y, :mode, :matrix

  -> new(@kind, opts = {})
    @sigma = opts[:sigma]
    @matrix = opts[:matrix]
    @pixels = opts[:pixels]
    @width = opts[:width]
    @height = opts[:height]
    @x = opts[:x] == nil ? 0 : opts[:x]
    @y = opts[:y] == nil ? 0 : opts[:y]
    @dx = opts[:dx] == nil ? 0 : opts[:dx]
    @dy = opts[:dy] == nil ? 0 : opts[:dy]
    @opacity = opts[:opacity] == nil ? 1 : opts[:opacity]
    @mode = opts[:mode] == nil ? "normal" : opts[:mode].to_s
    @plan = nil
    @offset = 0
    raise "FrameEffects: unknown blend mode '[@mode]' (normal, screen, add, multiply)" if FRAME_BLEND_MODES[@mode] == nil

  -> place(@offset, @plan)
    self

  # This effect's words and reals (the table at the top of core/media/kernels.w).
  -> write(p, o, q, f)
    metal_buffer_write_i32(p, o, @kind)
    if @kind == 1
      i = 0
      while i < 12
        metal_buffer_write_f32(q, f + i, @matrix[i].to_f)
        i += 1
      return nil
    m = FRAME_BLEND_MODES[@mode.to_s]
    raise "FrameEffects: unknown blend mode '[@mode]' (normal, screen, add, multiply)" if m == nil
    metal_buffer_write_i32(p, o + 1, m)
    metal_buffer_write_i32(p, o + 2, @offset)
    metal_buffer_write_f32(q, f, @opacity.to_f > ~1.0 ? ~1.0 : @opacity.to_f)
    if @kind == 2
      metal_buffer_write_i32(p, o + 3, @plan.width)
      metal_buffer_write_i32(p, o + 4, @plan.height)
      metal_buffer_write_i32(p, o + 6, @plan.step)
      metal_buffer_write_i32(p, o + 7, @plan.margin)
    else
      metal_buffer_write_i32(p, o + 3, @width)
      metal_buffer_write_i32(p, o + 4, @height)
      metal_buffer_write_f32(q, f + 1, @x.to_f + @dx)
      metal_buffer_write_f32(q, f + 2, @y.to_f + @dy)
    nil

  -> release
    @plan.release if @plan != nil
    metal_buffer_release(@pixels) if @pixels != nil
    @plan = nil
    @pixels = nil
    nil


+ FrameEffects
  ro :width, :height, :effects, :atlas, :work, :temp_a, :temp_b

  -> .available?
    media_gpu() != false

  -> new(@width, @height)
    @gpu = media_gpu()
    raise "FrameEffects needs Metal, which this machine (or TUNGSTEN_MEDIA_NO_METAL) does not offer" if @gpu == false
    raise "FrameEffects: width and height must be positive" if @width < 1 || @height < 1
    @effects = []
    @stale = false
    @atlas = nil
    @work = nil
    @temp_a = nil
    @temp_b = nil

  # Contrast and saturation multiply the distance from mid grey and from the
  # pixel's BT.709 luma; brightness adds.
  -> grade(opts = {})
    c = opts[:contrast] == nil ? ~1.0 : opts[:contrast].to_f
    s = opts[:saturation] == nil ? ~1.0 : opts[:saturation].to_f
    b = opts[:brightness] == nil ? ~0.0 : opts[:brightness].to_f
    r = c * (~1.0 - s)
    t = ~0.5 - ~0.5 * c + b
    color_matrix([r * ~0.2126 + c * s, r * ~0.7152, r * ~0.0722, t,
                  r * ~0.2126, r * ~0.7152 + c * s, r * ~0.0722, t,
                  r * ~0.2126, r * ~0.7152, r * ~0.0722 + c * s, t])

  # rows of [r, g, b, 1] coefficients for R, G and B.
  -> color_matrix(m)
    raise "FrameEffects: color_matrix takes 12 numbers" if m.size != 12
    add(FrameEffect.new(1, matrix: m))

  -> blur(sigma, opts = {})
    raise "FrameEffects: blur sigma must be from 0.3 to 1000" if sigma < 0.3 || sigma > 1000
    @stale = true
    add(FrameEffect.new(2, sigma: sigma.to_f, opacity: opts[:opacity], mode: opts[:mode]))

  -> glow(sigma, opts = {})
    blur(sigma, opacity: opts[:opacity] == nil ? 0.5 : opts[:opacity], mode: opts[:mode] == nil ? "screen" : opts[:mode])

  # Draw src (a file path, a Canvas or a CanvasImage) with its top left corner
  # at (x, y), at its own size or width x height. Drawn once, here.
  -> image(src, x, y, opts = {})
    img = type(src) == "String" ? Canvas.load_image(src) : src
    w = opts[:width]
    h = opts[:height]
    iw = type(img) == "Canvas" ? img.pixel_width : img.width
    ih = type(img) == "Canvas" ? img.pixel_height : img.height
    if w == nil
      w = h == nil ? iw : FrameEffects.scaled(iw, h, ih)
    h = FrameEffects.scaled(ih, w, iw) if h == nil
    c = Canvas.new(w, h)
    c.image(img, 0, 0, w, h, quality: (w == iw && h == ih) ? nil : :high)
    layer(c, x, y, 0, 0, opts)

  # size * to / from, to the nearest whole pixel.
  -> .scaled(size, to, from)
    (size * to * 2 + from) / (from * 2)

  # One line of text, its baseline starting at (x, y). Options as Canvas#text
  # (size, family, weight, fill, stroke, anchor, spacing, ...).
  -> text(string, x, y, opts = {})
    style = {}
    opts.each -> (k, v) style[k] = v if k != :opacity && k != :mode
    probe = Canvas.new(1, 1)
    m = probe.measure_text(string, style)
    probe.close
    size = style[:size] == nil ? 16 : style[:size]
    edge = (style[:stroke] == nil ? 0 : (style[:width] == nil ? 1 : style[:width])) + 2 + size.to_f / 8
    # Other baselines than the alphabetic one shift the line by less than its size.
    rise = edge + (style[:baseline] == nil ? 0 : size)
    a = style[:anchor].to_s
    ax = a == "middle" ? m[:width] / ~2.0 : (a == "end" ? m[:width] : ~0.0)
    left = (m[:left] - ax - edge).floor.to_i
    top = (m[:top] - rise).floor.to_i
    w = (m[:right] - ax + edge).ceil.to_i - left
    h = (m[:bottom] + rise).ceil.to_i - top
    c = Canvas.new(w, h)
    c.text(0 - left, 0 - top, string, style)
    layer(c, x, y, left, top, opts)

  # The pixels of a canvas as a layer; closes the canvas.
  -> layer(canvas, x, y, dx, dy, opts)
    w = canvas.pixel_width
    h = canvas.pixel_height
    b = metal_buffer(@gpu[:device], w * h * 4)
    ccall("w_media_copy_rows", b, 0, w * 4, canvas.data_pointer, 0, canvas.stride, w * 4, h)
    canvas.close
    @stale = true
    add(FrameEffect.new(3, pixels: b, width: w, height: h, x: x, y: y, dx: dx, dy: dy, opacity: opts[:opacity], mode: opts[:mode]))

  -> add(effect)
    raise "FrameEffects: at most [MEDIA_MAX_EFFECTS] effects" if @effects.size >= MEDIA_MAX_EFFECTS
    @effects.push(effect)
    effect

  # The effects a frame needs, their buffers built. FramePass calls it for every frame.
  -> prepare
    if @stale
      build
      @stale = false
    @effects.select -> (e) e.kind == 1 || e.opacity > 0

  -> build
    dev = @gpu[:device]
    release_buffers
    pixels = 0
    texels = 0
    a = 0
    b = 0
    @effects.each -> (e)
      if e.kind == 3
        e.place(texels, nil)
        texels += e.width * e.height
      elsif e.kind == 2
        plan = BlurPlan.new(dev, e.sigma, @width, @height, pixels)
        e.place(pixels, plan)
        n = plan.width * plan.height
        pixels += n
        a = plan.width * @height if plan.width * @height > a
        a = n if n > a
        b = n if n > b && plan.step > 1
    if texels > 0
      @atlas = metal_buffer(dev, texels * 4)
      @effects.each -> (e)
        if e.kind == 3
          ccall("w_media_copy_rows", @atlas, e.offset * 4, e.width * 4, e.pixels, 0, e.width * 4, e.width * 4, e.height)
    if pixels > 0
      @work = metal_buffer(dev, pixels * 16)
      @temp_a = metal_buffer(dev, a * 16)
      @temp_b = metal_buffer(dev, b * 16) if b > 0
    nil

  # A frame of width x height pixels with the effects applied: an RGBA
  # ByteArray, or, into: a Metal buffer (format: :rgba, or :rgba32f for the
  # unrounded values). input: as VideoEncoder's; stride and offset in bytes.
  -> render(pixels, opts = {})
    input = opts[:input] == nil ? "rgba" : opts[:input].to_s
    format = opts[:format] == nil ? "rgba" : opts[:format].to_s
    raise "FrameEffects#render: input must be rgba, bgra, argb or rgba32f" if input != "rgba32f" && media_shifts(input) == nil
    raise "FrameEffects#render: format must be rgba or rgba32f" if format != "rgba" && format != "rgba32f"
    raise "FrameEffects#render: format: :rgba32f needs into: a Metal buffer" if format == "rgba32f" && opts[:into] == nil
    px = pixels
    stride = opts[:stride]
    if type(pixels) == "Canvas"
      px = pixels.data_pointer
      stride = pixels.stride
    offset = opts[:offset] == nil ? 0 : opts[:offset]
    source = FrameSource.pixels(px, offset, stride, @width, @height, input, false)
    out = opts[:into]
    need = @width * @height * (format == "rgba" ? 4 : 16)
    out = metal_buffer(@gpu[:device], need) if out == nil
    raise "FrameEffects#render: into: holds less than [need] bytes" if metal_buffer_length(out) < need
    pass = FramePass.new(@width, @height, self, nil, 1)
    target = FrameTarget.new(format == "rgba" ? 8 : 32, 0, 0, out, out, @width, 0)
    metal_command_buffer_wait(pass.run(source, target))
    pass.close
    source.release
    return opts[:into] if opts[:into] != nil
    bytes = ByteArray.new(need)
    ccall("w_media_copy_rows", bytes, 0, need, out, 0, need, need, 1)
    metal_buffer_release(out)
    bytes

  -> release_buffers
    [@atlas, @work, @temp_a, @temp_b].each -> (b) metal_buffer_release(b) if b != nil
    @atlas = nil
    @work = nil
    @temp_a = nil
    @temp_b = nil
    @effects.each -> (e)
      if e.plan != nil
        e.plan.release
        e.place(0, nil)
    nil

  # Free the Metal memory. Close the encoder that uses the effects first.
  -> close
    release_buffers
    @effects.each -> (e) e.release
    @effects = []
    nil
