use gltf
use glb_writer
use mesh_reduction
in Tureal

# Preserve the source vertex formats, including packed colors and tangent
# handedness. Repack each channel on a four-byte boundary in the new GLB.
+ VertexChannel
  ro :shape, :kind, :normalized, :stride, :count

  -> new(source,index,cache)
    item = source.lookup("accessors",index)
    raise "Sparse vertex channels are unsupported" if item["sparse"] != nil
    @shape = item["type"]
    @kind = item["componentType"]
    @normalized = item["normalized"] || false
    @count = item["count"]
    widths = {"SCALAR": 1,"VEC2": 2,"VEC3": 3,"VEC4": 4}
    sizes = {5120: 1,5121: 1,5122: 2,5123: 2,5126: 4}
    raise "Unsupported vertex format" if widths[@shape] == nil || sizes[@kind] == nil
    @length = widths[@shape]*sizes[@kind]
    @stride = ((@length+3) / 4)*4
    id = item["bufferView"]
    view = source.lookup("bufferViews",id)
    cache[id] = source.view_bytes(id) if cache[id] == nil
    @bytes = cache[id]
    @offset = item["byteOffset"] || 0
    @step = view["byteStride"] || @length
    raise "Invalid vertex buffer" if type(@offset) != "Int" || type(@step) != "Int" || type(@count) != "Int"
    raise "Invalid vertex buffer range" if @offset < 0 || @step < @length || @count < 1 || @offset+(@count-1)*@step+@length > @bytes.size

  -> packed(ids)
    out = u8[ids.size*@stride]
    ids.each_with_index ->(id,i)
      p = @offset+id*@step
      j = 0
      while j < @length
        out[i*@stride+j] = @bytes[p+j]
        j += 1
    out

  -> signature(i)
    p = @offset+i*@step
    value = 0
    @length.times ->(j) value = (value << 8)+@bytes[p+j]
    value

  -> coordinates(i)
    raise "Unsupported UV format" if @shape != "VEC2" || !@normalized || ![5121,5123].include?(@kind)
    p = @offset+i*@step
    if @kind == 5121
      return [@bytes[p] / ~255.0,@bytes[p+1] / ~255.0]
    [(@bytes[p]+256*@bytes[p+1]) / ~65535.0,(@bytes[p+2]+256*@bytes[p+3]) / ~65535.0]

# Each primitive keeps its material, node transforms and authored channels.
# Geometry is compacted independently so shared inputs and interleaved
# accessors can be read without modifying offsets under another primitive.
+ GltfReduction
  ro :before, :after

  -> new(path,@percent)
    @source = Gltf.new(path)
    @input = GltfData.new(@source)
    @doc = GlbWriter.numeric(@source.document)
    @before = 0
    @after = 0
    @length = 0
    @access = []
    @views = []
    @blocks = []
    @cache = {}
    ["skins","animations"].each ->(name)
      raise "Expected a static mesh" if (@doc[name] || []).size > 0
    (@doc["extensionsUsed"] || []).each ->(name)
      allowed = ["KHR_texture_transform","KHR_texture_basisu","KHR_lights_punctual","EXT_texture_webp"]
      raise "Unsupported glTF extension [name]" if !allowed.include?(name) && !name.starts_with?("KHR_materials_")
    (@doc["meshes"] || []).each ->(mesh)
      mesh["primitives"].each ->(item) primitive(item)
    raise "No triangles to reduce" if @before == 0
    (@doc["images"] || []).each_with_index ->(image,i)
      bytes = @source.image_bytes(i)
      mime = image["mimeType"]
      if mime == nil
        uri = image["uri"] || ""
        if uri.starts_with?("data:")
          mime = uri.split(";")[0].slice(5,uri.index(";")-5)
        else
          types = {".jpg": "image/jpeg",".jpeg": "image/jpeg",".png": "image/png",".ktx2": "image/ktx2",".webp": "image/webp"}
          mime = types[File.extname(uri).downcase]
      raise "Missing image type" if mime == nil
      image.delete("uri")
      image["mimeType"] = mime
      image["bufferView"] = store(bytes)
    @doc["accessors"] = @access
    @doc["bufferViews"] = @views
    @doc["buffers"] = [{"byteLength": @length}]

  -> store(bytes,target = nil,stride = nil)
    raise "Empty GLB stream" if bytes.size == 0
    desc = {"buffer": 0,"byteOffset": @length,"byteLength": bytes.size}
    desc["target"] = target if target != nil
    desc["byteStride"] = stride if stride != nil
    @views.push(desc)
    @blocks.push(bytes)
    @length += bytes.size
    pad = (4-@length%4)%4
    @blocks.push(u8[pad]) if pad > 0
    @length += pad
    @views.size-1

  -> primitive(item)
    attrs = item["attributes"]
    raise "Expected static triangle lists" if (item["mode"] || 4) != 4 || item["targets"] != nil || item["extensions"] != nil
    positions = @input.accessor(attrs["POSITION"],"VEC3",3)
    normals = attrs["NORMAL"] == nil ? nil : @input.accessor(attrs["NORMAL"],"VEC3",3)
    channels = {}
    attrs.keys.each ->(name)
      raise "Expected static triangles" if name.starts_with?("JOINTS_") || name.starts_with?("WEIGHTS_")
      stream = VertexChannel.new(@source,attrs[name],@cache)
      raise "Mismatched vertex streams" if stream.count != positions.size
      channels[name] = stream
    uv = channels["TEXCOORD_0"]
    tex = nil
    tex = @input.accessor(attrs["TEXCOORD_0"],"VEC2",2) if uv != nil && uv.kind == 5126
    colors = channels["COLOR_0"]
    tangents = attrs["TANGENT"] == nil ? nil : @input.accessor(attrs["TANGENT"],"VEC4",4)
    vertices = []
    for_id = []
    weld = {}
    indices = item["indices"] == nil ? nil : @input.indices(item["indices"])
    count = indices == nil ? positions.size : indices.size
    raise "Incomplete triangle list" if count%3 != 0
    positions.each_with_index ->(p,i)
      n = normals == nil ? [~0.0,~0.0,~0.0] : normals[i]
      coord = uv == nil ? [~0.0,~0.0] : (tex == nil ? uv.coordinates(i) : tex[i])
      color = colors == nil ? 0 : colors.signature(i)
      color = color*2+(tangents[i][3] < 0 ? 1 : 0) if tangents != nil
      vertices.push([p[0],p[1],p[2],n[0],n[1],n[2],coord[0],coord[1],color])
      if indices == nil
        # Unindexed triangle soup needs connectivity. A weld is allowed
        # only for an exact match across all source attribute bytes.
        parts = channels.values.map ->(channel) channel.signature(i)
        key = parts.join("/")
        weld[key] = i if weld[key] == nil
        for_id.push(weld[key])
    indices = for_id if indices == nil
    faces = []
    (count / 3).times ->(i)
      faces.push([indices[3*i],indices[3*i+1],indices[3*i+2]])
    result = MeshReduction.new(vertices,faces,@percent)
    @before += faces.size
    @after += result.faces.size
    used = {}
    order = []
    bytes = u8[6*result.faces.size]
    k = 0
    result.faces.each ->(f)
      f.each ->(id)
        if used[id] == nil
          raise "Split primitive into smaller meshes" if order.size >= 65535
          used[id] = order.size
          order.push(id)
        j = used[id]
        bytes[k] = j & 255
        bytes[k+1] = j >> 8
        k += 2
    item["indices"] = @access.size
    @access.push({"bufferView": store(bytes,34963),"componentType": 5123,"count": 3*result.faces.size,"type": "SCALAR"})
    channels.keys.each ->(name)
      stream = channels[name]
      view = store(stream.packed(order),34962,stream.stride)
      info = {"bufferView": view,"componentType": stream.kind,"count": order.size,"type": stream.shape}
      info["normalized"] = true if stream.normalized
      if name == "POSITION"
        low = positions[order[0]].dup
        high = low.dup
        order.each ->(id)
          p = positions[id]
          3.times ->(axis)
            low[axis] = p[axis] if p[axis] < low[axis]
            high[axis] = p[axis] if p[axis] > high[axis]
        info["min"] = low
        info["max"] = high
      attrs[name] = @access.size
      @access.push(info)

  -> write(path)
    GlbWriter.new.write(path,@doc,@blocks,@length)
