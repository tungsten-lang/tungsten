in Tureal

# A strict 2D view of a DDS or KTX2 file. Resolve dimensions and bound
# every read and allocation before entering a transcoder or the driver.
# Formats 1..5 and 7 are BCn, 8 is opaque BC1. The unpacked formats match
# core/codec/image/gputex. Basis data needs transcoding before upload.
+ TextureLayout
  ro :width, :height, :format, :compression, :levels, :basis, :bytes

  -> .recognize(bytes)
    return nil if bytes.size < 4
    head = bytes[0]+bytes[1]*256+bytes[2]*65536+bytes[3]*16777216
    return TextureLayout.new(bytes,true) if head == 0x20534444
    return TextureLayout.new(bytes,false) if head == 0x58544bab
    nil

  -> new(@bytes,dds)
    @levels = []
    @ranges = []
    @compression = 0
    @basis = nil
    if dds
      read_dds()
    else
      read_ktx()

  -> u32(i)
    raise "Short texture header" if i+4 > @bytes.size
    @bytes[i]+@bytes[i+1]*256+@bytes[i+2]*65536+@bytes[i+3]*16777216

  -> size64(i)
    raise "Texture offset exceeds 32 bits" if u32(i+4) != 0
    u32(i)

  -> reserve(offset,n)
    raise "Truncated texture" if offset < 0 || n < 1 || n > @bytes.size-offset
    @ranges.each ->(span)
      raise "Overlapping texture data" if offset < span[1] && offset+n > span[0]
    @ranges.push([offset,offset+n])

  -> dimensions(@width,@height,count)
    raise "Invalid texture size" if @width < 1 || @height < 1 || @width > 16384 || @height > 16384 || @width*@height > 67108864
    raise "Invalid mip count" if count > 15 || (count > 1 && (1 << (count-1)) > [@width,@height].max)
    [count,1].max

  -> .size_for(format,w,h)
    if format > 0 && format <= 8
      unit = (format == 1 || format == 4 || format == 8) ? 8 : 16
      return ((w+3) / 4)*((h+3) / 4)*unit
    unit = 4
    unit = 3 if format == 13
    unit = 1 if format == 14
    unit = 2 if format == 15
    unit = 8 if format == 20
    unit = 16 if format == 21
    w*h*unit

  -> read_dds
    reserve(0,128)
    raise "Malformed DDS" if u32(4) != 124 || u32(76) != 32
    raise "Expected a 2D DDS" if (u32(112) & 0x20fe00) != 0 || u32(24) > 1
    count = dimensions(u32(16),u32(12),u32(28))
    @format = 0
    return if (u32(80) & 4) == 0
    cc = u32(84)
    offset = 128
    if cc == 0x30315844
      reserve(128,20)
      offset = 148
      raise "Expected a 2D DDS" if u32(132) != 3 || (u32(136) & 4) != 0 || u32(140) != 1
      dx = u32(128)
      @format = 1 if [70,71,72].include?(dx)
      @format = 2 if [73,74,75].include?(dx)
      @format = 3 if [76,77,78].include?(dx)
      @format = 4 if [79,80].include?(dx)
      @format = 5 if [82,83].include?(dx)
      @format = 7 if [97,98,99].include?(dx)
      raise "BC6H and signed BC textures are unsupported" if [81,84,94,95,96].include?(dx)
    else
      @format = 1 if cc == 0x31545844
      @format = 2 if cc == 0x33545844 || cc == 0x32545844
      @format = 3 if cc == 0x35545844 || cc == 0x34545844
      @format = 4 if cc == 0x31495441 || cc == 0x55344342
      @format = 5 if cc == 0x32495441 || cc == 0x55354342
    return if @format == 0
    count.times ->(i)
      w = [1,@width >> i].max
      h = [1,@height >> i].max
      n = TextureLayout.size_for(@format,w,h)
      reserve(offset,n)
      @levels.push([w,h,offset,n,n])
      offset += n

  -> vk_format(v)
    return 8 if v == 131 || v == 132
    return 1 if v == 133 || v == 134
    return 2 if v == 135 || v == 136
    return 3 if v == 137 || v == 138
    return 4 if v == 139
    return 5 if v == 141
    return 7 if v == 145 || v == 146
    return 10 if v == 37 || v == 43
    return 11 if v == 44 || v == 50
    return 13 if v == 23 || v == 29
    return 14 if v == 9 || v == 15
    return 15 if v == 16 || v == 22
    return 20 if v == 97
    return 21 if v == 109
    raise "Unsupported KTX2 Vulkan format [v]"

  -> read_ktx
    raise "Malformed KTX2" if u32(4) != 0xbb303220 || u32(8) != 0x0a1a0a0d
    raise "Expected a 2D KTX2" if u32(28) != 0 || u32(32) != 0 || u32(36) != 1
    count = dimensions(u32(20),u32(24),u32(40))
    reserve(0,80+24*count)
    dfd = u32(48)
    reserve(dfd,u32(52)) if u32(52) > 0
    reserve(u32(56),u32(60)) if u32(60) > 0
    reserve(size64(64),size64(72)) if size64(72) > 0
    @compression = u32(44)
    vk = u32(12)
    if vk == 0
      raise "Missing Basis descriptor" if u32(52) < 28
      model = @bytes[dfd+12]
      if model == 163 && @compression == 1 && size64(72) > 0
        @basis = "ETC1S"
      elsif model == 166 && [0,2].include?(@compression)
        @basis = "UASTC"
      else
        raise "Unsupported Basis encoding"
      @format = -1
    else
      raise "Unsupported KTX2 compression" if ![0,2,3].include?(@compression)
      @format = vk_format(vk)
    count.times ->(i)
      w = [1,@width >> i].max
      h = [1,@height >> i].max
      entry = 80+24*i
      offset = size64(entry)
      n = size64(entry+8)
      raw = size64(entry+16)
      reserve(offset,n)
      expected = TextureLayout.size_for(@basis == nil ? @format : 7,w,h)
      expected = 0 if @basis == "ETC1S"
      raise "Invalid KTX2 mip size" if raw != expected || (@compression == 0 && n != expected)
      @levels.push([w,h,offset,n,raw])
