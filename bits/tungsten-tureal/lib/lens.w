in Tureal

# Vertical field of view in degrees, right-handed coordinates with Y up.
+ Lens
  ro :x, :y, :z, :tx, :ty, :tz, :fov

  -> new(x,y,z,tx,ty,tz,fov)
    look(x,y,z,tx,ty,tz,fov)

  -> look(x,y,z,tx,ty,tz,fov)
    raise "Lens needs a horizontal bearing" if x == tx && z == tz
    raise "Invalid vertical field of view" if !(fov > 0 && fov < 180)
    @x = x
    @y = y
    @z = z
    @tx = tx
    @ty = ty
    @tz = tz
    @fov = fov
    self

  -> reflected(level)
    Lens.new(@x,2*level-@y,@z,@tx,2*level-@ty,@tz,@fov)

  -> apply
    ccall("w_tu_camera",@x,@y,@z,@tx,@ty,@tz,@fov,true)
