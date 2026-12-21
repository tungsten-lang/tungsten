use affine
in Tureal

+ Track
  ro :joint, :channel, :duration

  -> new(@joint,path,@times,@values,@mode)
    @channel = ["translation","rotation","scale"].index(path)
    raise "Unknown channel" if @channel == nil
    raise "Unknown interpolation" if !["STEP","LINEAR","CUBICSPLINE"].include?(@mode)
    @cubic = @mode == "CUBICSPLINE"
    raise "Key count" if @times.size == 0 || @values.size != @times.size*(@cubic ? 3 : 1)
    previous = -1
    @times.each ->(t)
      raise "Invalid key time" if t < 0 || t <= previous
      previous = t
    @duration = @times.last
    @keys = []
    @values.each_with_index ->(value,i)
      raise "Key dimensions" if value.size != (@channel == 1 ? 4 : 3)
      if !@cubic || i%3 == 1
        @keys.push(@channel == 1 ? Affine.normalize(value) : value)

  -> at(t)
    return @keys.first if t <= @times.first
    return @keys.last if t >= @duration
    lo = 0
    hi = @times.size-1
    while hi > lo+1
      mid = (lo+hi) / 2
      if t < @times[mid]
        hi = mid
      else
        lo = mid
    a = @keys[lo]
    return a if @mode == "STEP"
    b = @keys[hi]
    dt = @times[hi]-@times[lo]
    u = (t-@times[lo]).to_f / dt
    return Affine.mix(a,b,u) if !@cubic
    # glTF tangents are derivatives per second, not per interval.
    out = @values[3*lo+2]
    inc = @values[3*hi]
    w = u*u*(3-2*u)
    k = u*(1-u)*dt
    result = []
    a.size.times ->(j)
      result.push(a[j]+(b[j]-a[j])*w+k*((1-u)*out[j]-u*inc[j]))
    @channel == 1 ? Affine.normalize(result) : result

+ Clip
  ro :name, :tracks, :duration

  -> new(@name)
    @tracks = []
    @channels = {}
    @duration = ~0.0

  -> track(joint,path,times,values,mode = "LINEAR")
    id = "[joint]/[path]"
    raise "Duplicate channel" if @channels[id]
    item = Track.new(joint,path,times,values,mode)
    @tracks.push(item)
    @duration = item.duration if item.duration > @duration
    @channels[id] = true
    self

  -> time(seconds,looping)
    return seconds unless looping && @duration > 0
    seconds-(seconds.to_f / @duration).floor*@duration

# The scene hierarchy may contain helper nodes outside the matrix palette.
# Parents precede children. Each actor owns a pose, clips and rig are shared.
+ Rig
  ro :parents, :rest, :fixed, :joints, :inverse, :clips

  -> new
    @parents = []
    @rest = []
    @fixed = []
    @clips = []
    @joints = []
    @inverse = []

  -> joint(parent,x,y,z,rotation = nil,scale = nil,matrix = nil)
    raise "Rig already bound" if @joints.size > 0
    raise "Unknown parent" if parent < -1 || parent >= @parents.size
    @parents.push(parent)
    q = rotation == nil ? [0,0,0,~1.0] : Affine.normalize(rotation)
    @rest.push([[x,y,z],q,scale || [~1.0,~1.0,~1.0]])
    @fixed.push(matrix)
    @parents.size-1

  -> bind(joints = nil,inverse = nil)
    ids = joints || (0...@parents.size).to_a
    raise "Expected 1 to 64 joints" if ids.size < 1 || ids.size > 64
    raise "Expected one inverse per joint" if inverse != nil && inverse.size != ids.size
    base = Pose.new(self).update
    seen = {}
    matrices = []
    ids.each_with_index ->(id,i)
      raise "Invalid joint" if id < 0 || id >= @parents.size || seen[id]
      seen[id] = true
      matrices.push(inverse == nil ? Affine.inverse(base.world[id]) : inverse[i])
    @inverse = matrices
    @joints = ids
    self

  -> sample(index,seconds,looping = true)
    raise "Invalid clip" if index < 0 || index >= @clips.size
    Pose.new(self).mix(@clips[index],seconds,~1.0,looping).update

+ Pose
  ro :rig, :world, :palette, :local

  -> new(@rig)
    @local = []
    @world = []
    @palette = []
    @rig.rest.each ->(trs) @local.push([trs[0],trs[1],trs[2]])

  -> mix(clip,seconds,weight = ~1.0,looping = true)
    raise "Invalid clip weight" if weight < 0 || weight > 1
    t = clip.time(seconds,looping)
    clip.tracks.each ->(track)
      id = track.joint
      raise "Invalid target" if id < 0 || id >= @local.size || @rig.fixed[id] != nil
      c = track.channel
      value = track.at(t)
      @local[id][c] = weight == 1 ? value : Affine.mix(@local[id][c],value,weight)
    self

  -> rotate(id,pitch,yaw = ~0.0,roll = ~0.0)
    @local[id][1] = Affine.angles(pitch,yaw,roll)

  -> update
    @world.clear
    @palette.clear
    @local.each_with_index ->(row,i)
      m = @rig.fixed[i]
      m = Affine.trs(row[0],row[1],row[2]) if m == nil
      parent = @rig.parents[i]
      @world.push(parent < 0 ? m : Affine.compose(@world[parent],m))
    @rig.joints.each_with_index ->(id,i)
      @palette.push(Affine.compose(@world[id],@rig.inverse[i]))
    self

  -> socket(id,x = 0,y = 0,z = 0)
    Affine.point(@world[id],x,y,z)
