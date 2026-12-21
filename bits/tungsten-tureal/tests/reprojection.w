# Compare the same camera samples and wind phases against spatial
# integration. Only the temporal history decision changes between trials.
use ../game/tour
use quality
GC.enable

+ MotionStudy
  -> new(@w,@h,@quick)
    @game = Tidelight:App.new("assets","build/reproject-"+Random.uuid.to_s,true)
    @field = Tidelight:Focus.new(@game,"assets")
    @coast = @game.coast
    @game.daylight(~0.92)
    @coast.settle
    @grid = @quick ? 3 : 5
    @n = @quick ? 8 : 16
    @pixels = @w*@h
    @labels = ["Mill","Pennant","Harbor"]
    @fixed = argv().include?("--fixed")
    @native = @fixed || argv().include?("--native")
    @tag = @fixed ? "build/aligned-[@w]" : "build/history-[@w]"

  -> shot(k,i)
    t = i / ~30.0
    @field.shot(k,@fixed ? ~0.0 : t)
    @game.scenery.animate(~5.0+t)
    ccall("w_tu_begin",0x0d3444ff)
    @coast.draw(~5.0+t,@coast.film.grid)
    raise "Fallback" if @coast.film_error != ""

  -> trial(k,mode,percent,reference,scaled)
    film = @coast.film
    # Moving camera compares cutoff, selective and weighted history.
    # Fixed camera compares selective, weighted and aligned weighted.
    film.history_filter(@fixed || mode>=2,@fixed ? mode>=2 : mode==3)
    film.aligned_history = mode==3
    film.supersample(mode == 0 ? @grid : 1)
    @coast.graphics.change(10,percent == 100 ? 3 : -3) if @coast.graphics.percent != percent
    film.reset_history
    n = @pixels*4
    last = nil
    error = 0
    motion = 0
    label = @labels[k]
    warmups = mode == 0 ? 0 : 10
    (@n+warmups).times ->(index)
      i = index-warmups
      shot(k,i)
      if i >= 0
        image = u8[n]
        raise "Readback" if !ccall("w_tu_read_rgba",image)
        if i == 0 || i == @n-1
          raise "Capture" if !ccall("w_tu_capture","[@tag]-[label]-[percent]-[mode]-[i].png")
        if mode == 0
          reference.push(image)
        else
          if percent == 67
            if mode == 1
              scaled.push(image)
            else
              raise "Scaled image changed at [label] [i]" if scaled[i] != image
          raise "Missing history" if film.samples < 8 || film.percent != percent || film.surface_history != (@fixed || mode>=2)
          a = residual(image,reference[i],image,reference[i],n,0)
          b = i == 0 ? 0 : residual(image,reference[i],last,reference[i-1],n,1)
          error += a
          motion += b
          << "Frame [label] [percent] [mode] [i] [a] [b]"
        last = image
      ccall("w_tu_end")
    if mode != 0
      color_rms = Math.sqrt(error / (@n*@pixels*3).to_f)
      motion_rms = Math.sqrt(motion / ((@n-1)*@pixels*3).to_f)
      << "RMS [label] [percent] [mode] [color_rms] [motion_rms]"
    [error,motion]

  -> run
    ccall("w_tu_begin",0x0d3444ff)
    @coast.draw(~5.0)
    ccall("w_tu_end")
    raise "Temporal disabled" if !@coast.graphics.temporal
    totals = [[0,0],[0,0],[0,0]]
    @labels.each_with_index ->(label,k)
      reference = []
      scaled = []
      trial(k,0,100,reference,scaled)
      scales = @native ? [100] : [100,67]
      scales.each ->(percent)
        [1,2,3].each ->(mode)
          e = trial(k,mode,percent,reference,scaled)
          2.times ->(j) totals[mode-1][j] += e[j]
    << "Total [@w] [@h] [@grid] [@n] [totals[0].join(" ")] [totals[1].join(" ")] [totals[2].join(" ")]"
    if argv().include?("--verify")
      if @fixed
        2.times ->(j)
          raise "Stationary camera error" if totals[2][j] > totals[1][j]*~1.002
      else
        raise "Temporal error increased" if totals[1][0] >= totals[0][0] || totals[1][1] >= totals[0][1]
        raise "Weighted history increased error" if totals[2][0] >= totals[1][0] || totals[2][1] >= totals[1][1]
    << "PASS [@labels.size*@n] spatial references, [@labels.size*@n*3*(@native ? 1 : 2)] temporally resolved images"

  -> close
    @coast.scene.close

quick = argv().include?("--quick")
w = quick ? 720 : 1440
h = quick ? 450 : 900
raise "Device" if !ccall("w_tu_open","Surface history",w,h,true)
begin
  test = MotionStudy.new(w,h,quick)
  begin
    test.run
  ensure
    test.close
ensure
  ccall("w_tu_close")
