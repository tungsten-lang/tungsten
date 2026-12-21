in Tureal

# An HDR cube captured from one point inside a room. The box, in world
# metres, supplies the first intersection used to correct parallax.
+ Reflection
  ro :pixels, :origin, :bounds, :faces, :calls, :triangles, :ms
  rw :enabled, :cached

  -> new(@handle)
    @enabled = false
    @cached = false
    @active = false
    @dirty = true
    @pixels = 256
    @origin = [0,0,0]
    @bounds = [-1,-1,-1,1,1,1]
    reset_stats()

  -> reset_stats
    @faces = 0
    @calls = 0
    @triangles = 0
    @ms = ~0.0

  -> room(eye,box,size = 256)
    raise "Invalid cube resolution" if ![32,64,128,256,512,1024].include?(size)
    raise "Expected a position and box" if eye.size != 3 || box.size != 6
    3.times ->(i)
      raise "Probe must be inside the room" if !(box[i] < eye[i] && eye[i] < box[i+3])
    @dirty = true if @pixels != size || @origin != eye || @bounds != box
    @origin = [eye[0],eye[1],eye[2]]
    @bounds = [box[0],box[1],box[2],box[3],box[4],box[5]]
    @pixels = size
    @enabled = true

  -> invalidate
    @dirty = true

  -> apply
    ccall("w_tu_reflection_camera",@handle,@faces)

  -> render(scene,time)
    reset_stats()
    if !@enabled || scene.channel_view != 0
      ccall("w_tu_reflection_enabled",@handle,false) if @active
      @active = false
      return
    # Enabling offscreen refraction removes the glass from the probe.
    # A cube from the opposite mode can contain the lens itself.
    if @cached && !@dirty && @omit_glass == scene.offscreen_refraction
      ccall("w_tu_reflection_enabled",@handle,true) if !@active
      @active = true
      return
    start = ccall("w_tu_time")
    @dirty = true
    p = @origin
    b = @bounds
    raise "Cannot allocate HDR cube" if !ccall("w_tu_reflection",@handle,@pixels,p[0],p[1],p[2],b[0],b[1],b[2],b[3],b[4],b[5])
    @active = true
    while @faces < 6
      ccall("w_tu_reflection_begin",@handle,@faces)
      begin
        scene.view(time,self)
        @calls += scene.calls
        @triangles += scene.submitted
      ensure
        ccall("w_tu_reflection_end",@handle)
      @faces += 1
    ccall("w_tu_reflection_publish",@handle)
    @ms = (ccall("w_tu_time")-start)*1000
    @omit_glass = scene.offscreen_refraction
    @dirty = false
