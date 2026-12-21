use ../lib/lens
use constellation
use beacon
in Meridian

# Five continuous six-second shots. All paths are evaluated at absolute
# time so interactive scrubbing, GPU tests and recording use the same rig.
+ Tour
  ro :lens, :time, :automatic, :lighting, :paused, :gallery, :vault
  ro :rift, :silk, :beacon
  ro :orrery, :eclipse
  ro :constellation
  rw :muted, :filters, :valley

  -> new(@lens)
    @paused = false
    @muted = false
    @valley = false
    @filters = false
    @lighting = 0
    @gallery = false
    @vault = false
    @rift = false
    @silk = false
    @beacon = false
    @orrery = false
    @eclipse = false
    @constellation = false
    cue(~0.0)

  -> cue(seconds)
    @automatic = true
    @time = seconds-30*(seconds / ~30.0).floor
    position()

  -> position
    if @constellation
      Constellation.camera(@lens,@time)
      return
    if @beacon
      if @filters && @valley
        Beacon.valley_camera(@lens,@time)
      elsif @filters
        Beacon.glass_camera(@lens,@time)
      else
        Beacon.camera(@lens,@time)
      return
    if @silk
      a = @time*~0.20943951
      slide = Math.sin(a)
      near = slide*slide
      @lens.look(-14+~9.9*slide,~24.3+~2.6*Math.sin(2*a),-~2.1-~10.05*near,-14+~6.95*slide,~24.65+~0.62*Math.sin(2*a),-~18.0,~42.0)
      return
    if @eclipse
      a = @time*~0.20943951
      @lens.look(~1.31*Math.sin(2*a),~2.58+~0.87*Math.sin(a),~5.7-~1.32*Math.cos(a),0,~2.66,0,~34.0+~4.5*Math.sin(a))
      return
    if @orrery
      a = @time*~0.20943951
      @lens.look(~2.55*Math.sin(2*a),~2.67+~1.25*Math.sin(a),~6.48+~1.82*Math.cos(a),0,~2.51,0,~39.5)
      return
    if @rift
      a = @time*~0.20943951
      @lens.look(~3.0+~12.0*Math.cos(a)+~6.2*Math.sin(a),~34.0+~12.9*Math.cos(a),~30.0+~35.0*Math.cos(a),-~14.0,~19.4-~4.4*Math.cos(a),-20,~47.0)
      return
    if @vault
      a = @time*~0.41887902
      @lens.look(~1.72*Math.sin(a),~1.8+~0.68*Math.sin(a),~4.65+~0.3*Math.cos(a),0,~1.8,0,~37.0)
      return
    if @gallery
      a = @time*~0.20943951
      @lens.look(~0.78*Math.sin(a),~1.96+~0.61*Math.sin(a),~6.44+~0.71*Math.cos(a),0,~1.69,0,~31.0)
      return
    x = @time / ~6.0
    shot = x.floor
    u = x-shot
    case shot
    when 0
      @lens.look(-~2.85+u*~4.25,~1.39+u*~1.64,~21.7-~7.8*u,0,~4.54+~0.32*u,0,~41.0+~3.0*u)
    when 1
      a = ~1.19-~1.52*u
      @lens.look(~9.36*Math.sin(a),~3.64-~2.4*u,~9.36*Math.cos(a),0,~5.5-~1.04*u,0,~57.0+~5.0*u)
    when 2
      a = -~0.94+~1.18*u
      @lens.look(~5.54*Math.sin(a),~6.32+~2.87*u,~5.54*Math.cos(a),0,~5.48+~0.45*u,0,~40.0+~12.0*u)
    when 3
      a = ~0.43-~0.71*u
      r = ~5.3+~5.5*u
      @lens.look(r*Math.sin(a),~18.26-~9.4*u,r*Math.cos(a),0,~4.05+~0.46*u,0,~50.0)
    else
      @lens.look(~2.9-~1.52*u,~1.06+~1.54*u,~10.6+~9.8*u,0,~4.56-~0.55*u,0,~54.0-~12.0*u)

  -> darkness
    return ~1.0 if @lighting == 1
    return ~0.0 if @lighting == 2
    return ~0.5+~0.5*Math.cos(@time*~0.41887902) if @eclipse
    return ~0.97 if @beacon
    return ~0.0 if @gallery || @rift || @orrery
    u = [[(@time-~17.8) / ~5.75,~0.0].max,~1.0].min
    u*u*(3-2*u)

  -> relight
    @lighting = (@lighting+1) % 3

  -> room(@gallery,@vault = false,@rift = false,@orrery = false,@eclipse = false)
    @silk = false
    @beacon = false
    @constellation = false
    cue(~0.0)

  -> satellites
    raise "Constellation needs the Orrery" if !@orrery
    @constellation = true
    cue(~0.0)

  -> beacons
    raise "Beacon belongs to the Rift" if !@rift
    @silk = false
    @beacon = true
    @valley = false
    @filters = false
    cue(~0.0)

  -> standards
    raise "Silk belongs to the Rift" if !@rift
    @beacon = false
    @silk = true
    cue(~0.0)

  -> pause
    @paused = !@paused

  -> advance(dt)
    return if @paused
    @time += dt
    @time -= 30 if @time >= 30
    position() if @automatic

  -> fly(forward,right,up,pan,tilt,zoom)
    return if forward == 0 && right == 0 && up == 0 && pan == 0 && tilt == 0 && zoom == 0
    @automatic = false
    dx = @lens.tx-@lens.x
    dz = @lens.tz-@lens.z
    yaw = Math.atan2(dx,-dz)+pan
    pitch = Math.atan2(@lens.ty-@lens.y,Math.sqrt(dx*dx+dz*dz))+tilt
    pitch = [[pitch,-~1.5].max,~1.5].min
    si = Math.sin(yaw)
    co = Math.cos(yaw)
    x = @lens.x+forward*si+right*co
    y = [[@lens.y+up,~0.22].max,~47.0].min
    z = @lens.z-forward*co+right*si
    if @rift
      x = [[x,-~124.0].max,~124.0].min
      z = [[z,-~124.0].max,~124.0].min
      y = [y,~6.5].max
    else
      x = [[x,-~33.0].max,~33.0].min
      z = [[z,-~35.0].max,~39.0].min
    degrees = [[@lens.fov-zoom,~20.0].max,~88.0].min
    @lens.look(x,y,z,x+si*Math.cos(pitch),y+Math.sin(pitch),z-co*Math.cos(pitch),degrees)
