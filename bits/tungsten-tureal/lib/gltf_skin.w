use gltf
use rig
in Tureal

# Decode source keyframes once. Joint IDs in a glTF primitive index the
# skin's joint list, which need not be sorted in parent order.
+ GltfSkin
  ro :rig

  -> .read(source)
    return nil if source == nil
    skins = source.document["skins"] || []
    return nil if skins.size == 0
    if skins.size != 1 || skins.first["joints"].size > 64
      << "Tureal: showing static geometry for multiple skins or more than 64 joints"
      return nil
    GltfSkin.new(source).rig

  -> new(@source)
    doc = @source.document
    @rig = Rig.new
    @data = GltfData.new(@source)
    @nodes = doc["nodes"]
    @parents = {}
    @ids = {}
    @visiting = {}
    mesh = nil
    @nodes.each_with_index ->(node,i)
      children = node["children"] || []
      children.each ->(child)
        @source.lookup("nodes",child)
        raise "Multiple joint parents" if @parents[child] != nil
        @parents[child] = i
      if node["skin"] != nil
        raise "Expected one skinned mesh node" if mesh != nil || node["skin"] != 0
        mesh = i
    raise "Missing skinned mesh" if mesh == nil
    skin = doc["skins"][0]
    joints = []
    skin["joints"].each ->(id) joints.push(visit(id))
    # raylib bakes the mesh node's rest matrix into the vertices at
    # import. Strip it once, after applying the file's inverse bind.
    target = visit(mesh)
    correction = Affine.inverse(Pose.new(@rig).update.world[target])
    bind = []
    if skin["inverseBindMatrices"] != nil
      matrices = @data.accessor(skin["inverseBindMatrices"],"MAT4",16)
      raise "Missing inverse bind matrices" if matrices.size < joints.size
      joints.size.times ->(i) bind.push(Affine.compose(matrix(matrices[i]),correction))
    else
      joints.size.times -> bind.push(correction)
    @rig.bind(joints,bind)
    animations = doc["animations"] || []
    animations.each_with_index ->(data,i)
      clip = Clip.new(data["name"] || "Clip [i+1]")
      data["channels"].each ->(channel)
        target = channel["target"]
        id = @ids[target["node"]]
        path = target["path"]
        if id != nil && path != "weights"
          j = channel["sampler"]
          raise "Invalid animation sampler" if type(j) != "Int" || j < 0 || j >= data["samplers"].size
          sampler = data["samplers"][j]
          raise "Matrix target" if @rig.fixed[id] != nil
          times = @data.accessor(sampler["input"],"SCALAR",1)
          n = path == "rotation" ? 4 : 3
          values = @data.accessor(sampler["output"],"VEC[n]",n)
          clip.track(id,path,times,values,sampler["interpolation"] || "LINEAR")
      @rig.clips.push(clip) if clip.tracks.size > 0

  -> visit(id)
    return @ids[id] if @ids[id] != nil
    node = @source.lookup("nodes",id)
    raise "Cyclic or deep glTF skeleton" if @visiting[id] || @visiting.size >= 256
    @visiting[id] = true
    parent = @parents[id] == nil ? -1 : visit(@parents[id])
    p = vector(node["translation"] || [0,0,0],3)
    q = vector(node["rotation"] || [0,0,0,1],4)
    s = vector(node["scale"] || [1,1,1],3)
    fixed = node["matrix"] == nil ? nil : matrix(vector(node["matrix"],16))
    @ids[id] = @rig.joint(parent,p[0],p[1],p[2],q,s,fixed)
    @visiting.delete(id)
    @ids[id]

  -> vector(v,n)
    raise "Invalid transform dimensions" if v.size != n
    values = []
    v.each ->(x)
      raise "Invalid transform" if !["Int","Float","Decimal"].include?(type(x))
      values.push(x.to_f)
    values

  -> matrix(v)
    raise "Non-affine matrix" if v[3] != 0 || v[7] != 0 || v[11] != 0 || v[15] != 1
    [v[0],v[4],v[8],v[12],v[1],v[5],v[9],v[13],v[2],v[6],v[10],v[14]]
