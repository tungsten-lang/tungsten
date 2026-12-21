in Tidelight

# A private editing session for the tour. Its readout holds the work
# reported by the first rendered frame of each operation.
+ LightingStudy
  ro :full

  -> .frames
    540

  -> new(@game)
    @ui = @game.hud.ui
    @game.act("map7")
    @game.act("edit")
    @editor = @game.session.editor
    @original = @editor.level.encode
    @cell = @editor.level.grid.index(10,9)
    @stage = 0
    @full = false
    @pending = true
    @labels = ["Night Market","Raise the square","Build a windmill","Move the windmill","Plant a grove","Dig a pond","Undo all six edits"]

  -> toggle
    @full = !@full

  -> paint(brush)
    @editor.use_tool("terrain")
    @editor.brush = brush
    @editor.start
    @editor.paint(@cell)
    @editor.finish

  -> cue(i)
    @frame = i
    return if i < 90 || (i-90)%75 != 0
    @stage += 1
    case @stage
    when 1
      2.times -> paint("+")
    when 2
      @editor.choose("mill")
      @editor.target(@cell)
    when 3
      @editor.use_tool("move")
      @editor.target(@cell+1)
    when 4
      paint("f")
    when 5
      paint(".")
    when 6
      6.times -> @editor.undo
      raise "Chart did not return to its original state" if @editor.level.encode != @original
    @game.coast.patches = !@full
    @game.rebuild
    @game.sound.click if @game.sound != nil
    scene = @game.coast.scene
    scene.local_shadows.batched = !@full
    scene.local_shadows.segment_culling = !@full
    scene.invalidate_geometry if @full
    @pending = true

  -> sample
    return if !@pending
    atlas = @game.coast.scene.local_shadows
    field = @game.coast.scene.irradiance
    @masks = atlas.pixels == 0 ? [] : atlas.masks.dup
    @faces = atlas.faces
    @triangles = @ui.grouped(atlas.triangles)
    @calls = @ui.grouped(atlas.calls)
    @generated = @ui.grouped(@game.coast.uploaded)
    @copied = @ui.grouped(@game.coast.copied)
    @layers = field.layer_mask
    @voxels = @ui.grouped(field.voxels)
    @enabled = field.strength > 0
    @pending = false

  # The edit point is easy to lose among the other stalls. Mark the
  # four corners on the new ground plane and fade before the next edit.
  -> marker
    return if @stage == 0 || @stage == 6
    age = (@frame-90)%75
    return if age >= 54
    alpha = [235,(54-age)*9].min
    at = @stage == 3 ? @cell+1 : @cell
    g = @editor.level.grid
    x = at%g.width
    z = at / g.width
    y = @game.coast.altitude(g,at)
    c = @game.camera
    r = ~0.51+~0.13*([12-age,0].max / ~12.0)
    [-1,1].each ->(a)
      [-1,1].each ->(b)
        u = x+r*a
        v = z+r*b
        sx = c.project_x(u,v)
        sy = c.project_y(u,y,v)
        [[u-a*~0.19,v],[u,v-b*~0.19]].each ->(p)
          tx = c.project_x(p[0],p[1])
          ty = c.project_y(p[0],y,p[1])
          @ui.line(sx,sy,tx,ty,6,0x09222e00+alpha / 2)
          @ui.line(sx,sy,tx,ty,3,0xffdf8b00+alpha)

  -> draw
    marker()
    h = @ui.h
    w = @ui.w
    @ui.path_panel(@game.coast.scene.irradiance,42,35) if w >= 1000 && h >= 625 && @game.profiler == nil
    # One column per lamp and one row per face. The second strip shows
    # the actual layers touched, even for disjoint vertical intervals.
    200.times ->(j)
      @ui.box(0,h-200+j,w,1,0x04152100+[238,j*2].min)
    @ui.cap(45,h-126,"TUREAL    /    LEVEL EDITOR     0[@stage+1]   OF   07",0xffca76ff)
    @ui.text(42,h-92,@labels[@stage],w < 1060 ? 32 : 46,0xfff4daff,2)
    @ui.text(45,h-37,"Terrain tris     [@generated] built   /   [@copied] copied",17,0x85e9dcff,1) if w >= 1100
    return if w < 880
    x = w-586
    y = h-132
    if w >= 1290 && @masks.size > 0
      @ui.cap(x-230,y,"SHADOW TRIANGLES")
      @ui.text(x-230,y+24,@triangles,27,0xfff4daff,1)
      @ui.text(x-230,y+67,"[@calls] draw calls",20,0xffcf81ff)
    @ui.cap(x,y,"SHADOW FACES REDRAWN")
    @ui.cap(x+304,y,"VOXELS UPDATED")
    faces = @masks.size == 0 ? "Off" : "[@faces] / [@masks.size*6]"
    voxels = @enabled ? "[@voxels] / 221,184" : "Off"
    @ui.text(x,y+24,faces,27,0xfff4daff,1)
    @ui.text(x+304,y+24,voxels,27,0xfff4daff,1)
    @masks.each_with_index ->(mask,k)
      6.times ->(j)
        color = (mask & (1 << j)) == 0 ? 0x2a4955ff : 0xffc168ff
        @ui.box(x+k*6,y+65+5*j,4,3,color)
    if @enabled
      24.times ->(k)
        color = (@layers & (1 << k)) == 0 ? 0x2a4955ff : 0x6ee4d1ff
        @ui.box(x+304+k*10,y+65,7,28,color)
