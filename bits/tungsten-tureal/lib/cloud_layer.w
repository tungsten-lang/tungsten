in Tureal

# A horizontal cloud deck. The two velocity components are in world
# units per second. The shader wraps its noise every 128 cells.
+ CloudLayer
  ro :altitude, :span, :vx, :vz, :cover, :opacity

  -> new(@altitude,@span,@vx,@vz,@cover,@opacity)
    raise "Invalid cloud layer" if !(@altitude > 0 && @altitude <= 100000 && @span > 0 && @span <= 100000)
    raise "Invalid cloud velocity" if !(@vx.abs <= 10000 && @vz.abs <= 10000)
    raise "Invalid cloud cover" if !(@cover >= 0 && @cover <= 1 && @opacity >= 0 && @opacity <= 1)

  -> phase(speed,time)
    cells = speed*time / (@span*~1.0)
    cells-128*(cells / ~128.0).floor

  -> projection(time)
    [phase(@vx,time),phase(@vz,time),~1.0 / @span,@altitude]
