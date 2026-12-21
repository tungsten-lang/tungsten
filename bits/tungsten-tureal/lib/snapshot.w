use glb_writer
in Tureal

# A static, untextured geometry reference for comparison with another
# renderer. Record before upload and place after posing. Instances point
# at shared meshes. The game-specific material programs are not exported.
+ Snapshot
  ro :triangles, :placements

  -> new
    @drafts = {}
    @slots = {}
    @data = []
    @views = []
    @access = []
    @meshes = []
    @nodes = []
    @roots = []
    @cameras = []
    @length = 0
    @triangles = 0
    @placements = 0

  -> store(slot,stream)
    raise "Cannot replace frozen geometry" if @slots.has_key?(slot)
    @drafts[slot] = stream

  -> index(slot)
    return @slots[slot] if @slots.has_key?(slot)
    info = @drafts[slot]
    raise "Missing mesh stream" if info == nil
    bytes = info[0]
    size = bytes.size
    n = size / 36
    raise "Incomplete triangle" if size == 0 || size % 108 != 0
    attributes = {}
    ["POSITION","NORMAL","COLOR_0"].each_with_index ->(key,j)
      attributes[key] = @access.size
      desc = {"bufferView": @views.size,"byteOffset": j*12,"componentType": 5126,"count": n,"type": "VEC3"}
      if j == 0
        desc["min"] = [info[1],info[2],info[3]]
        desc["max"] = [info[4],info[5],info[6]]
      @access.push(desc)
    @views.push({"buffer": 0,"byteOffset": @length,"byteLength": size,"byteStride": 36,"target": 34962})
    @data.push(bytes)
    @length += size
    @slots[slot] = @meshes.size
    @meshes.push({"name": "Batch [slot]","primitives": [{"attributes": attributes,"material": 0}]})
    @slots[slot]

  -> place(slot,matrix)
    id = index(slot)
    @roots.push(@nodes.size)
    @nodes.push({"name": "Batch [slot] - [@placements]","mesh": id,"matrix": matrix})
    @placements += 1
    @triangles += @data[id].size / 108

  -> camera(lens,ratio)
    lens.apply
    fov = lens.fov*~0.017453292519943295
    projection = {"yfov": fov,"aspectRatio": ratio,"znear": ~0.08,"zfar": 1000}
    @roots.push(@nodes.size)
    @nodes.push({"name": "Study camera","camera": @cameras.size,"matrix": ccall("w_tu_camera_pose")})
    @cameras.push({"type": "perspective","perspective": projection})

  -> write(path)
    raise "Nothing to export" if @placements == 0
    material = {"doubleSided": true,"pbrMetallicRoughness": {"metallicFactor": 0,"roughnessFactor": ~0.72}}
    doc = {"asset": {"version": "2.0","generator": "Tureal"},"scene": 0,"scenes": [{"nodes": @roots}],"nodes": @nodes,"meshes": @meshes,"materials": [material],"buffers": [{"byteLength": @length}],"bufferViews": @views,"accessors": @access}
    doc["cameras"] = @cameras if @cameras.size > 0
    GlbWriter.new.write(path,doc,@data,@length)
