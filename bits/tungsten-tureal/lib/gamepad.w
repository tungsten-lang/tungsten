in Tureal

# One normalized sample per frame. Buttons use the mapped raylib layout.
# Tests and replay tools can supply the same six values without a window.
+ Gamepad
  ro :device, :active, :lost, :direction, :lx, :ly, :rx, :ry, :x, :y

  -> new
    @masks = {}
    ["","up","right","down","left","y","b","a","x","lb","lt","rb","rt","view","guide","menu","ls","rs"].each_with_index ->(name,i)
      @masks[name] = 1 << i
    @device = -1
    @active = false
    @armed = false
    @lost = false
    @x = ~0.0
    @y = ~0.0
    @w = 0
    @h = 0
    reset()

  -> reset
    @down = 0
    @edges = 0
    @direction = ""
    @repeat = ""
    @delay = ~0.0
    @lx = ~0.0
    @ly = ~0.0
    @rx = ~0.0
    @ry = ~0.0

  -> mask(name)
    @masks[name]

  -> held?(name)
    (@down & @masks[name]) != 0

  -> tap?(name)
    (@edges & @masks[name]) != 0

  # Radial response avoids separate blind strips along the two axes.
  -> gain(x,y)
    radius = Math.sqrt(x*x+y*y)
    return ~0.0 if radius <= ~0.19
    n = ([radius,~1.0].min-~0.19) / ~0.81
    n*(~0.32+~0.68*n) / radius

  -> point(x,y)
    @x = [[x,0].max,@w-1].min.to_f
    @y = [[y,0].max,@h-1].min.to_f

  -> sample(input,dt,w,h,desktop = false)
    id = input == nil || input.size == 0 ? -1 : input[0]
    @lost = @active && (id != @device || desktop)
    if id != @device || desktop
      reset()
      @active = false
      @armed = false
    @device = id
    if @w != w || @h != h
      @w = w
      @h = h
      point(@x,@y)
    return if id < 0 || desktop
    left = gain(input[2],input[3])
    right = gain(input[4],input[5])
    moving = left > 0 || right > 0
    bits = input[1]
    # A held button on connect, refocus or handoff is never a new click.
    if !@armed
      @armed = bits == 0 && !moving
      return
    if !@active && (moving || bits != 0)
      @active = true
      point(w / 2,h / 2)
    @edges = bits & (bits ^ @down)
    @down = bits
    @lx = input[2]*left
    @ly = input[3]*left
    @rx = input[4]*right
    @ry = input[5]*right
    delta = [[dt,~0.0].max,~0.05].min
    if left > 0
      speed = [w,h*~1.6].min*~0.92*delta
      point(@x+@lx*speed,@y+@ly*speed)
    repeat_dpad(delta)

  -> repeat_dpad(dt)
    key = ""
    if held?("up") != held?("down")
      key = held?("up") ? "up" : "down"
    elsif held?("left") != held?("right")
      key = held?("left") ? "left" : "right"
    @direction = ""
    if key != @repeat
      @direction = key
      @repeat = key
      @delay = ~0.32
    elsif key != ""
      @delay -= dt
      if @delay <= 0
        @direction = key
        @delay += ~0.085

  # Navigate centers recorded by the last presentation of this modal.
  # Prefer aligned rows, including when adjacent buttons differ in size.
  -> focus(controls)
    return if @direction == "" || controls == nil
    best = nil
    rank = ~0.0
    aligned = false
    horizontal = @direction == "left" || @direction == "right"
    sign = @direction == "left" || @direction == "up" ? -1 : 1
    controls.each ->(entry)
      dx = entry[0]-@x
      dy = entry[1]-@y
      along = (horizontal ? dx : dy)*sign
      across = (horizontal ? dy : dx).abs
      if along > 1
        # A wider button can lie directly in the path even when its
        # center is far enough away to favor a more distant row.
        half = entry.size < 8 ? 0 : entry[horizontal ? 7 : 6] / 2
        gap = [0,across-half].max
        score = along+gap*~2.0+gap*gap / along+across*~0.1
        straight = gap == 0
        if best == nil || (straight && !aligned) || (straight == aligned && score < rank)
          best = entry
          rank = score
          aligned = straight
    point(best[0],best[1]) if best != nil

  # Map a direction onto the two projected chart axes. One press always
  # visits one neighbor, even on a tall cliff or under a large mesh.
  -> step(grid,i,yaw)
    return i if @direction == "" || i < 0 || i >= grid.count
    dx = @direction == "right" ? 1 : (@direction == "left" ? -1 : 0)
    dz = @direction == "down" ? 1 : (@direction == "up" ? -1 : 0)
    turns = (yaw / ~1.5707963267948966+~0.25).floor
    ((turns%4+4)%4).times ->(j)
      temp = dx
      dx = dz
      dz = -temp
    next_cell = grid.index(i%grid.width+dx,i / grid.width+dz)
    next_cell < 0 ? i : next_cell
