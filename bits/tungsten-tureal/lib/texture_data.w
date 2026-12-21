use texture_layout
use pixels
in Tureal

+ TextureInfo
  ro :width, :height, :count, :format, :bytes, :id

  -> new(data)
    @width = data[0]
    @height = data[1]
    @count = data[2]
    names = ["RGBA8","BC1","BC2","BC3","BC4","BC5","","BC7","BC1","R8"]
    @format = data[3] < 0 ? "RGB" : names[data[3]]
    @bytes = data[4]
    @id = data[5]

# Decode only if the target can't use the source blocks or if the map
# requires a channel operation such as splitting a packed ORM texture.
+ TextureData
  ro :levels, :format

  -> new(@layout,capabilities,normal,split = false)
    @format = 0
    @levels = []
    if @layout.basis == "UASTC" && split && (capabilities & (1 << 4)) != 0
      @format = 4
      @blocks = []
      @layout.levels.each ->(m) @blocks.push(payload(m))
      return
    if split
      capabilities = 0
    if @layout.basis == "UASTC" && normal && (capabilities & (1 << 5)) != 0
      @format = 5
      @layout.levels.each ->(m) @levels.push(plane(payload(m),-1))
    elsif @layout.basis != nil
      if (capabilities & (1 << 7)) != 0
        @format = 7
      elsif (capabilities & (1 << 3)) != 0 && !normal
        @format = 3
      @layout.levels.each ->(m)
        n = TextureLayout.size_for(@format,m[0],m[1])
        @levels.push(u8[n])
      ok = ccall("w_tu_transcode",@layout.bytes,@layout.width,@layout.height,@format,@levels)
      raise "Could not transcode [@layout.basis]" if !ok
    else
      fmt = @layout.format
      @format = fmt if fmt <= 8 && (capabilities & (1 << fmt)) != 0
      @layout.levels.each ->(m)
        data = payload(m)
        if @format == 0
          data = unpack(data,fmt,m[0],m[1])
          tureal_normal_z(data,data.size) if normal && (fmt == 5 || fmt == 15)
        @levels.push(data)

  -> plane(block,channel)
    n = channel < 0 ? block.size : block.size / 2
    out = u8[n]
    raise "Bad UASTC data" if !ccall("w_tu_planes",block,out,channel)
    out

  -> component(channel)
    result = []
    if @format == 4
      @blocks.each ->(block) result.push(plane(block,channel))
    else
      @levels.each ->(pixels)
        out = u8[pixels.size / 4]
        tureal_extract(pixels,out,out.size,channel)
        result.push(out)
    result

  -> payload(m)
    block = @layout.bytes.slice(m[2],m[3])
    if @layout.compression == 2
      raw = u8[m[4]]
      raise "Bad Zstandard mip" if !ccall("w_tu_inflate",block,raw)
      return raw
    if @layout.compression == 3
      raw = img_bytes(Gzip.inflate_zlib(block,0,m[4],true,m[4]))
      raise "Bad zlib mip" if raw.size != m[4]
      return raw
    block

  -> unpack(data,fmt,w,h)
    return data if fmt == 10
    pixels = u8[w*h*4]
    if fmt == 7
      raise "Bad BC7 mip" if !ccall("w_tu_bc7",data,pixels,w,h)
    else
      gtex_decode(data,0,data.size,fmt == 8 ? 1 : fmt,w,h,0,[0,0,0,0],pixels)
      tureal_opaque(pixels,pixels.size) if fmt == 8
    pixels
