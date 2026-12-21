in Tureal

# Linear RGB intensity at one world unit. A cone is specified with inner
# and outer half-angles in degrees. Omitting both creates a point light.
+ Light
  ro :x, :y, :z, :range, :color, :direction, :inner, :outer, :radius, :spread

  -> new(@range,@color,inner = nil,outer = nil)
    raise "Expected positive light radius" if @range <= 0
    raise "Expected RGB light intensity" if @color.size != 3 || @color.min < 0
    @inner = -~1.5
    @outer = -~2.0
    if inner != nil || outer != nil
      raise "Invalid light cone" if inner == nil || outer == nil || inner < 0 || inner >= outer || outer > 90
      @inner = Math.cos(inner * ~0.017453292519943295)
      @outer = Math.cos(outer * ~0.017453292519943295)
    @direction = [~0.0,-~1.0,~0.0]
    @radius = ~0.0
    @spread = ~1.0
    place(~0.0,~0.0,~0.0)

  # Ignore the casing of the emitter when drawing its own shadow map.
  -> emitter(radius)
    raise "Invalid emitter radius" if !(radius >= 0 && radius < @range)
    @radius = radius
    self

  # Scale the apparent source radius independently of light reach and
  # caster exclusion. A zero multiplier gives this lamp a sharp shadow.
  -> source_size(factor)
    raise "Invalid light source size" if !(factor >= 0 && factor <= 16)
    @spread = factor.to_f
    self

  -> volume
    [@x,@y,@z,@range,@radius]

  -> place(@x,@y,@z)
    self

  -> aim(x,y,z)
    n = Math.sqrt(x*x+y*y+z*z)
    raise "Expected light direction" if n < ~0.000001
    @direction = [x / n,y / n,z / n]
    self

  -> upload(handle,id)
    d = @direction
    ccall("w_tu_light",handle,id,@x,@y,@z,@range,d[0],d[1],d[2],@outer,@color[0],@color[1],@color[2],@inner,@spread)
