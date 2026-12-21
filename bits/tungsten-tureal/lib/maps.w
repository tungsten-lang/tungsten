use texture_data
in Tureal

+ MapUpload
  ro :capabilities, :blocks
  rw :compressed

  -> new(@handle)
    @capabilities = ccall("w_tu_compression")
    @compressed = true
    @blocks = false

  -> stage(path, mask, mode)
    stage_bytes(File.read_bytes(path),mask,mode,path)

  -> stage_bytes(bytes,mask,mode,path,basis = false)
    layout = TextureLayout.recognize(bytes)
    raise "Expected a Basis KTX2" if basis && (layout == nil || layout.basis == nil)
    if layout == nil || layout.format == 0
      stage_image(tureal_decode_bytes(bytes,(mask & 33) != 0),mask,mode,path)
      return
    @blocks = true if layout.format <= 8 && mode != 2
    caps = @compressed && mode != 2 ? @capabilities : 0
    normal = (mask & 4) != 0
    chain = TextureData.new(layout,caps,normal,mode == 1)
    if mode == 2
      chain.levels.each ->(pixels) tureal_flip_green(pixels,pixels.size)
    6.times ->(i)
      if (mask & (1 << i)) != 0
        levels = chain.levels
        fmt = chain.format
        if mode == 1
          levels = chain.component(scalar_index(i))
          fmt = fmt == 4 ? 4 : 9
        ok = ccall("w_tu_levels",@handle,i,layout.width,layout.height,fmt,levels)
        raise "Could not upload mip chain [path]" if !ok

  -> scalar_index(i)
    # ORM packs occlusion, roughness and metalness into RGB.
    i == 1 ? 2 : (i == 3 ? 1 : 0)

  -> scalar(pixels,i)
    count = pixels.size / 4
    out = u8[count]
    tureal_extract(pixels,out,count,scalar_index(i))
    out

  -> stage_image(image,mask,mode,path)
    pixels = image.rgba
    count = image.width * image.height
    tureal_flip_green(pixels, count * 4) if mode == 2
    6.times ->(i)
      if (mask & (1 << i)) != 0
        data = mode == 1 ? scalar(pixels,i) : pixels
        ok = ccall("w_tu_stage",@handle,i,image.width,image.height,data,true)
        raise "Could not upload [path]" if !ok

  # Some raylib builds cannot read JPEGs even when embedded in a GLB.
  # Fill absent maps before the staged model replaces its live slot.
  -> missing_maps(source,material,loaded,slot,shared)
    masks = {}
    basis = {}
    material.maps.each_with_index ->(texture,i)
      if texture != nil && ((loaded & (1 << i)) == 0 || source.basis_image?(texture))
        key = source.image_index(texture)
        tag = "[key]/[i]"
        if shared[tag] != nil
          ccall("w_tu_share_map",@handle,slot,shared[tag],i)
        else
          shared[tag] = slot
          masks[key] = (masks[key] || 0) + (1 << i)
          basis[key] = true if source.basis_image?(texture)
    masks.keys.each ->(key)
      mask = masks[key]
      bytes = source.image_bytes(key)
      color = mask & 33
      packed = mask & 26
      stage_bytes(bytes,color,0,"glTF color",basis[key]) if color != 0
      stage_bytes(bytes,packed,1,"glTF ORM",basis[key]) if packed != 0
      stage_bytes(bytes,4,0,"glTF normals",basis[key]) if (mask & 4) != 0
