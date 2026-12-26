# VideoEncoder — VideoToolbox H.264 / HEVC / ProRes from RGBA frames, emitted
# as closed-GOP segments that a Mux appends without re-encoding.
#
#   enc = VideoEncoder.new(1920, 1080, codec: :h264, rate: [24, 1], quality: 0.6)
#   48.times ->
#     draw(canvas, f)
#     enc.encode(canvas)                 # a Canvas, or pixels + stride
#   seg = enc.segment                    # closes the GOP: one IDR, then 47 P-frames
#   seg.save("build/segments/c41b.h264") # compressed samples + format description
#   enc.close
#
# Codecs: :h264 (High), :hevc (Main), :hevc10 (Main10), :prores422,
# :prores422hq, :prores422lt, :prores422proxy. VideoEncoder.codecs lists the
# ones this machine's VideoToolbox can open.
#
# Frames: a Canvas (its premultiplied RGBA, taken as composited over black);
# pixels given as an address (Canvas#data_pointer), a ByteArray / u8[], an Mmap
# or a Metal buffer (core/metal), with stride (bytes per row, default width x
# bytes per pixel) and a byte offset; or a decoded VideoSurface
# (VideoDecoder#surface). input: :rgba (default), :bgra, :argb, :rgb24,
# :bgr24 or :rgba32f (GPU only).
#
# Colour: R'G'B' code values are converted to Y'CbCr here, not inside
# VideoToolbox, with the BT.709 matrix, limited range and chroma siting
# :left (H.264/HEVC chroma_sample_loc_type 0; also :center, :topleft),
# correctly rounded: chroma always, luma but for the colours whose exact value
# is halfway between two codes (see doc/media.md), where the CPU path may take
# the lower one, as YuvFrame.from_rgba does. The stream and container are tagged
# BT.709 primaries / transfer / matrix (1/1/1), limited range, the siting.
# H.264/HEVC are 4:2:0 (8-bit; 10-bit for :hevc10), ProRes 4:2:2 10-bit.
#
# Rate control: quality: 0..1 (VideoToolbox constant quality, default 0.75)
# or bitrate: bits per second. gop: the keyframe backstop for segments longer
# than gop frames (default 48). speed: true asks VideoToolbox to favour speed.
# reorder: true (default) lets H.264/HEVC use B-frames inside a segment: at
# equal VMAF they are 13% (H.264) to 19% (HEVC) smaller; false keeps decode
# order equal to presentation order.
#
# The GPU path (convert: :auto, the default; :metal insists, :cpu refuses).
# With Metal on macOS 15, a compute kernel reads the frame where it is and
# writes the encoder's own pixel buffers, so the CPU touches no pixel; small
# frames (under 640 x 360), 24-bit input and machines without Metal take the
# CPU path. in_flight: (default 3) frames may be on the GPU at a time. #encode
# still returns only when the frame's memory may be reused, except that
#   - an Mmap must stay open, its file unchanged, until #segment or #close;
#   - with queue: q, frames in Metal buffers that the program fills with
#     commands on its own queue q are read in turn on that queue, so nothing
#     waits: draw the next frame into the same buffer at once. Without queue:
#     #encode waits for the GPU to have read the buffer.
#
# Effects: effects: a FrameEffects applies grades, blurs, glows, images and
# text in that same GPU pass.
#
# Scaling: source: [w, h] takes frames of that size (RGBA or BGRA) and
# scales each one to the encoder's size before conversion (Scaler: filter:
# :lanczos3, fit: :stretch / :contain / :cover, crop:, rect:, fill:,
# scale_backend: :auto), e.g. a 4K master from 1080p renders:
#   VideoEncoder.new(3840, 2160, codec: :hevc, source: [1920, 1080])
#
# Segments: every #segment call closes the open GOP. Its first frame is a
# forced IDR and no frame of a segment refers outside it (B-frames only
# reorder within it), so each segment is self-contained. Parameter sets live
# in the format description, not the samples, and VideoToolbox derives them
# from the settings alone: segments encoded by separate encoders with the same
# width, height, codec, quality, reorder and rate concatenate under one
# sample description.
# Frames are encoded asynchronously: #segment returns at once and the first
# use of the segment (frames, save, a Mux append) waits for its samples, so
# keep encoding the next segment before saving the last one.

use core/media/frame_gpu

+ VideoEncoder
  ro :width, :height, :codec, :rate, :input, :handle, :source, :effects

  # VideoEncoder.new(width, height, codec: :h264, rate: [24, 1], quality: nil,
  # bitrate: nil, gop: 48, input: :rgba, siting: :left, reorder: true,
  # speed: false, source: nil, filter: :lanczos3, fit: :stretch,
  # convert: :auto, in_flight: 3, queue: nil, effects: nil)
  -> new(@width, @height, opts = {})
    @codec = VideoEncoder.opt(opts, :codec, "h264").to_s
    @rate = Timecode.rate(VideoEncoder.opt(opts, :rate, [24, 1]))
    @input = VideoEncoder.opt(opts, :input, "rgba").to_s
    siting = VideoEncoder.opt(opts, :siting, "left").to_s
    @closed = false
    @effects = VideoEncoder.opt(opts, :effects, nil)
    @pass = nil
    @waiting = []
    @prepare_s = ~0.0
    @gpu_ms = ~0.0
    @handle = ccall("w_media_encoder_new", @width, @height, @codec, @rate[0], @rate[1], opts[:quality], opts[:bitrate],
                    VideoEncoder.opt(opts, :gop, 48), @input == "rgba32f" ? "rgba" : @input, siting, VideoEncoder.opt(opts, :reorder, true),
                    VideoEncoder.opt(opts, :speed, false))
    @source = nil
    src = VideoEncoder.opt(opts, :source, nil)
    if src != nil
      sw = src[0]
      sh = src[1]
      g = Scaler.fit(sw, sh, @width, @height, VideoEncoder.opt(opts, :fit, "stretch"))
      spec = [sw, sh, VideoEncoder.opt(opts, :filter, "lanczos3").to_s, VideoEncoder.opt(opts, :crop, g[:crop]),
              VideoEncoder.opt(opts, :rect, g[:rect]), VideoEncoder.opt(opts, :fill, [0, 0, 0, 255]),
              VideoEncoder.opt(opts, :scale_backend, "auto").to_s]
      ccall("w_media_encoder_set", @handle, "source", spec)
      @source = [sw, sh]
    @siting = siting == "center" ? 1 : (siting == "topleft" ? 2 : 0)
    @depth = VideoEncoder.opt(opts, :in_flight, 3)
    @shared = VideoEncoder.opt(opts, :queue, nil) != nil
    begin
      open_gpu(VideoEncoder.opt(opts, :convert, "auto").to_s, VideoEncoder.opt(opts, :queue, nil))
    rescue e
      ccall("w_media_encoder_close", @handle)
      raise e

  # Choose the converter: @pass is the GPU's, nil the CPU's.
  -> open_gpu(convert, queue)
    raise "VideoEncoder: convert must be auto, metal or cpu" if convert != "auto" && convert != "metal" && convert != "cpu"
    raise "VideoEncoder: in_flight must be from 1 to 16" if @depth < 1 || @depth > 16
    if @effects != nil && (@effects.width != @width || @effects.height != @height)
      raise "VideoEncoder: the effects are for [@effects.width]x[@effects.height] frames, the encoder for [@width]x[@height]"
    raise "VideoEncoder: source: scales 8-bit frames, not rgba32f" if @source != nil && @input == "rgba32f"
    needed = convert == "metal" || @effects != nil || @input == "rgba32f" || queue != nil
    return nil if convert == "cpu" && !needed
    return nil if !needed && @width * @height < 230400
    why = nil
    if convert == "cpu"
      why = "effects, queue and rgba32f input need the GPU path, not convert: :cpu"
    elsif @input != "rgba32f" && media_shifts(@input) == nil
      why = "the GPU path takes rgba, bgra, argb and rgba32f frames, not [@input]"
    elsif media_gpu() == false
      why = "the GPU path needs Metal, which this machine (or TUNGSTEN_MEDIA_NO_METAL) does not offer"
    else
      probe = ccall("w_media_encoder_surface", @handle)
      target = FrameTarget.surface(probe, @siting)
      target.release if target != nil
      ccall("w_media_surface_release", probe)
      why = "Metal cannot write this encoder's pixel buffers (macOS 15 can)" if target == nil
    if why != nil
      raise "VideoEncoder: [why]" if needed
      return nil
    @pass = FramePass.new(@width, @height, @effects, queue, @depth)
    nil

  -> .opt(opts, key, fallback)
    if opts == nil || !opts.has_key?(key) || opts[key] == nil
      return fallback
    opts[key]

  # True when this build has the native bridge (macOS).
  -> .available?
    ccall("w_media_available")

  # Codec names VideoToolbox can open here (probed once).
  -> .codecs
    ccall("w_media_codecs")

  # Native objects alive: {encoders:, segments:, segment_bytes:, muxes:}.
  -> .stats
    s = ccall("w_media_stats")
    {encoders: s[0], segments: s[1], segment_bytes: s[2], muxes: s[3]}

  # Encode one frame. Returns the number of frames in the open segment.
  -> encode(pixels, stride = nil, offset = 0)
    # A Canvas hands over its buffer (checked by name, so media programs do
    # not load Canvas; File.mmap's object is not is_a?(Mmap), hence no
    # positive type test for the raw kinds, which the runtime checks).
    kind = type(pixels)
    if kind == "Canvas"
      return encode(pixels.data_pointer, pixels.stride)
    if @pass != nil
      return encode_gpu(pixels, stride, offset, kind)
    if kind == "VideoSurface" || kind == "VideoFrame"
      raise "VideoEncoder#encode: decoded surfaces need the GPU path (convert: :metal)"
    ccall("w_media_encoder_encode", @handle, pixels, offset, stride)

  # Start the frame's kernels and hand finished frames to VideoToolbox, in order.
  -> encode_gpu(pixels, stride, offset, kind)
    t0 = clock()
    from = nil
    if kind == "VideoSurface" || kind == "VideoFrame"
      raise "VideoEncoder#encode: source: does not scale decoded surfaces" if @source != nil
      raise "VideoEncoder#encode: this VideoFrame has no surface" if kind == "VideoFrame" && pixels.surface == nil
      from = FrameSource.surface(kind == "VideoFrame" ? pixels.surface : pixels.handle, @width, @height)
    elsif @source != nil
      from = FrameSource.pixels(ccall("w_media_encoder_scale", @handle, pixels, offset, stride), 0, nil, @width, @height, @input, false)
    else
      from = FrameSource.pixels(pixels, offset, stride, @width, @height, @input, @shared)
    surface = ccall("w_media_encoder_surface", @handle)
    target = FrameTarget.surface(surface, @siting)
    @waiting.push([@pass.run(from, target), surface, from, target])
    @prepare_s += clock() - t0
    settle(from.settled ? 0 : @depth - 1)
    ccall("w_media_encoder_info", @handle, "pending") + @waiting.size

  # Wait for the oldest frames on the GPU and submit them until `left` remain.
  -> settle(left)
    while @waiting.size > left
      f = @waiting.shift
      begin
        @gpu_ms += metal_command_buffer_wait(f[0])
      ensure
        f[2].release
        f[3].release
      ccall("w_media_encoder_submit", @handle, f[1])
    nil

  # Close the open GOP and return it as a VideoSegment.
  -> segment
    settle(0)
    VideoSegment.new(ccall("w_media_encoder_segment", @handle))

  -> frames
    ccall("w_media_encoder_info", @handle, "frames") + @waiting.size

  -> segments
    ccall("w_media_encoder_info", @handle, "segments")

  # {frames:, segments:, pixel_format:, bits:, convert_s:, submit_s:, wait_s:,
  # scale_s:, scale_backend:, converter:, gpu_s:}. converter is "metal" or
  # "cpu"; on the GPU path convert_s is the time spent preparing its work and
  # gpu_s the time the GPU ran.
  -> stats
    {frames: frames, segments: segments, pixel_format: ccall("w_media_encoder_info", @handle, "pixel_format"),
     scale_s: ccall("w_media_encoder_info", @handle, "scale_s"), scale_backend: ccall("w_media_encoder_info", @handle, "scale_backend"),
     bits: ccall("w_media_encoder_info", @handle, "bits"),
     convert_s: ccall("w_media_encoder_info", @handle, "convert_s") + @prepare_s,
     submit_s: ccall("w_media_encoder_info", @handle, "submit_s"),
     wait_s: ccall("w_media_encoder_info", @handle, "wait_s"),
     converter: @pass == nil ? "cpu" : "metal", gpu_s: @gpu_ms / ~1000.0}

  # Finish every frame in flight and free the session. Frames encoded since
  # the last #segment are discarded; returns how many.
  -> close
    if @pass != nil
      settle(0)
      @pass.close
      @pass = nil
    @closed = true
    ccall("w_media_encoder_close", @handle)

  -> closed?
    @closed


# VideoSegment — one closed GOP: compressed samples in decode order plus the
# format description (codec, size, colour tags, parameter sets).
#
# Files (#save / VideoSegment.load) hold exactly that: a 64-byte header, the
# format description extensions, a sample table and the sample data (see
# doc/media.md). Loading does not decode anything.
+ VideoSegment
  ro :handle

  -> new(@handle)

  -> .load(path)
    VideoSegment.new(ccall("w_media_segment_load", path))

  -> frames
    ccall("w_media_segment_info", @handle, "frames")

  # Compressed bytes (sample data only).
  -> bytes
    ccall("w_media_segment_info", @handle, "bytes")

  # Codec fourcc: "avc1", "hvc1", "apcn", "apch", ...
  -> codec
    ccall("w_media_segment_info", @handle, "codec")

  -> width
    ccall("w_media_segment_info", @handle, "width")

  -> height
    ccall("w_media_segment_info", @handle, "height")

  -> rate
    ccall("w_media_segment_info", @handle, "rate")

  -> keyframes
    ccall("w_media_segment_info", @handle, "keyframes")

  # Per sample, decode order: 1 for a sync sample.
  -> sync
    ccall("w_media_segment_info", @handle, "sync")

  -> sizes
    ccall("w_media_segment_info", @handle, "sizes")

  # Per sample, decode order: the frame index within the segment.
  -> pts
    ccall("w_media_segment_info", @handle, "pts")

  # The avcC / hvcC record (SPS/PPS/VPS), or nil for ProRes.
  -> param_sets
    ccall("w_media_segment_info", @handle, "param_sets")

  # The serialized format description extensions.
  -> format
    ccall("w_media_segment_info", @handle, "format")

  # One sample's bytes (length-prefixed NAL units for H.264/HEVC).
  -> sample(i)
    ccall("w_media_segment_sample", @handle, i)

  # Write the segment file; returns its size in bytes.
  -> save(path)
    ccall("w_media_segment_save", @handle, path)

  # Free the native samples now (there are no finalizers).
  -> release
    ccall("w_media_segment_release", @handle)
