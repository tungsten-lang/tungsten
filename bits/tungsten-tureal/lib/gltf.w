use core/json
in Tureal

+ GltfMaterial
  ro :factors, :color, :mode, :cutoff, :two_sided, :normal_scale, :occlusion, :maps

  -> new(entry)
    pbr = entry["pbrMetallicRoughness"] || {}
    glow = vector(entry,"emissiveFactor",[0,0,0])
    metal = unit(pbr,"metallicFactor")
    rough = unit(pbr,"roughnessFactor")
    @factors = [metal,rough,glow[0],glow[1],glow[2]]
    @color = vector(pbr,"baseColorFactor",[1,1,1,1])
    @mode = entry.has_key?("alphaMode") ? ["OPAQUE","MASK","BLEND"].index(entry["alphaMode"]) : 0
    raise "Invalid glTF alpha mode" if @mode == nil
    @cutoff = entry.has_key?("alphaCutoff") ? number(entry["alphaCutoff"]) : ~0.5
    raise "Invalid glTF cutoff" if @cutoff < 0 || (entry.has_key?("alphaCutoff") && !entry.has_key?("alphaMode"))
    @two_sided = entry.has_key?("doubleSided") ? entry["doubleSided"] : false
    raise "Invalid glTF doubleSided" if @two_sided != true && @two_sided != false
    normal = entry["normalTexture"] || {}
    @normal_scale = normal.has_key?("scale") ? number(normal["scale"]) : ~1.0
    @occlusion = unit(entry["occlusionTexture"] || {},"strength")
    # Map indices are in raylib channel order. Metallic and roughness
    # share an image and can also share it with occlusion.
    mr = pbr["metallicRoughnessTexture"]
    @maps = [pbr["baseColorTexture"],mr,entry["normalTexture"],mr,entry["occlusionTexture"],entry["emissiveTexture"]]

  -> number(value)
    raise "Expected numeric glTF factor" if !["Int","Float","Decimal"].include?(type(value))
    value.to_f

  -> unit(object,key)
    return ~1.0 if !object.has_key?(key)
    checked(object[key])

  -> checked(value)
    v = number(value)
    raise "Invalid glTF factor" if v < 0 || v > 1
    v

  -> vector(entry,key,default_values)
    array = entry.has_key?(key) ? entry[key] : default_values
    raise "Invalid glTF [key]" if !array.is_a?(Array) || array.size != default_values.size
    out = []
    array.each ->(v) out.push(checked(v))
    out

# Both the asset collector and the renderer need the glTF 2 document.
# Read only the JSON chunk of a binary container, leaving mesh and image
# payloads to the native loader.
+ Gltf
  ro :document, :factors, :materials

  -> new(path)
    @path = path
    @binary = nil
    if File.extname(path).downcase == ".glb"
      text = File.open(path,"rb") ->(file)
        header = file.read(20)
        raise "Invalid GLB" if header == nil || header.size != 20 || header.slice(0,4) != "glTF" || header.slice(16,4) != "JSON"
        raise "Invalid GLB header" if uint(header,4) != 2 || uint(header,8) != file.size
        n = uint(header,12)
        raise "Invalid GLB metadata" if n < 2 || n > file.size-20 || n % 4 != 0
        @binary = n + 20
        file.read(n)
    else
      text = File.read(path)
    @document = JSON.parse(text)
    raise "Expected glTF 2" if @document["asset"]["version"] != "2.0"
    @factors = []
    @materials = []
    entries = @document["materials"] || []
    entries.each ->(entry)
      item = GltfMaterial.new(entry)
      @materials.push(item)
      @factors.push(item.factors)

  -> lookup(section,i)
    list = @document[section]
    raise "Invalid [section] index" if list == nil || type(i) != "Int" || i < 0 || i >= list.size
    list[i]

  -> basis_image?(texture)
    info = lookup("textures",texture["index"])
    info["extensions"] != nil && info["extensions"].has_key?("KHR_texture_basisu")

  -> image_index(texture)
    info = lookup("textures",texture["index"])
    index = basis_image?(texture) ? info["extensions"]["KHR_texture_basisu"]["source"] : info["source"]
    lookup("images",index)
    index

  -> bytes(uri)
    if uri.starts_with?("data:")
      comma = uri.index(",")
      raise "Expected base64 image or buffer" if comma == nil || !uri.slice(0,comma).ends_with?(";base64")
      return base64_decode(uri.slice(comma+1,uri.size-comma-1))
    raise "Expected a local glTF resource" if uri.starts_with?("/") || uri.include?(":") || uri.split("/").include?("..")
    File.read_bytes(File.join(File.dirname(@path),uri))

  -> image_bytes(i)
    source = lookup("images",i)
    return bytes(source["uri"]) if source.has_key?("uri")
    view_bytes(source["bufferView"])

  -> view_bytes(i)
    view = lookup("bufferViews",i)
    buffer = lookup("buffers",view["buffer"])
    offset = view["byteOffset"] || 0
    n = view["byteLength"]
    raise "Invalid glTF buffer range" if type(n) != "Int" || type(offset) != "Int" || offset < 0 || n < 1 || offset+n > buffer["byteLength"]
    if buffer.has_key?("uri")
      data = bytes(buffer["uri"])
      raise "Truncated glTF view" if offset+n > data.size
      return data.slice(offset,n)
    raise "Missing GLB buffer" if @binary == nil || view["buffer"] != 0
    raw = File.open(@path,"rb") ->(file)
      file.seek(@binary)
      header = file.read(8)
      raise "Invalid GLB buffer" if header == nil || header.size != 8 || header.slice(4,4) != "BIN\0"
      raise "Truncated GLB view" if offset+n > uint(header,0) || @binary+8+offset+n > file.size
      file.seek(@binary+8+offset)
      file.read(n)
    ccall("w_string_bytes_view",raw) ## u8[]

  -> uint(bytes,i)
    bytes.byte_at(i) + bytes.byte_at(i+1)*256 + bytes.byte_at(i+2)*65536 + bytes.byte_at(i+3)*16777216

# Shared decoder for animation channels and static triangle primitives.
+ GltfData
  -> new(@source)
    @views = {}
    @accessors = {}

  -> accessor(index,shape,width)
    item = @source.lookup("accessors",index)
    raise "Expected float [shape] accessor" if item["type"] != shape || item["componentType"] != 5126 || item["sparse"] != nil
    return @accessors[index] if @accessors[index] != nil
    id = item["bufferView"]
    view = @source.lookup("bufferViews",id)
    @views[id] = @source.view_bytes(id) if @views[id] == nil
    bytes = @views[id]
    pos = item["byteOffset"] || 0
    stride = view["byteStride"] || 4*width
    count = item["count"]
    raise "Invalid accessor" if type(pos) != "Int" || type(stride) != "Int" || type(count) != "Int"
    raise "Invalid accessor range" if pos < 0 || count < 1 || stride < 4*width || pos+(count-1)*stride+4*width > bytes.size
    rows = []
    count.times ->
      row = []
      j = pos
      while j < pos+4*width
        bits = bytes[j]+256*bytes[j+1]+65536*bytes[j+2]+16777216*bytes[j+3]
        raise "Non-finite accessor value" if (bits & 0x7f800000) == 0x7f800000
        row.push(raw_bits_to_f32(bits ## u32) ## f64)
        j += 4
      rows.push(width == 1 ? row.first : row)
      pos += stride
    @accessors[index] = rows
    rows

  -> indices(index)
    item = @source.lookup("accessors",index)
    kind = item["componentType"]
    width = kind == 5121 ? 1 : (kind == 5123 ? 2 : (kind == 5125 ? 4 : nil))
    raise "Expected unsigned indices" if width == nil || item["type"] != "SCALAR" || item["sparse"] != nil
    bytes = @source.view_bytes(item["bufferView"])
    pos = item["byteOffset"] || 0
    count = item["count"]
    raise "Invalid index buffer" if type(count) != "Int" || type(pos) != "Int" || count < 3 || pos < 0 || pos+count*width > bytes.size
    result = []
    count.times ->
      i = bytes[pos]
      i += 256*bytes[pos+1] if width > 1
      i += 65536*bytes[pos+2]+16777216*bytes[pos+3] if width == 4
      result.push(i)
      pos += width
    result
