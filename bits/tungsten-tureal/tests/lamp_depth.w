# Alternate the same light poses on a warm chart, then rebuild every
# editor lamp. Compare RGBA and the complete distance atlas separately
# from the timed frames. Build with ./compile --release.
use ../game/app
GC.enable

-> difference(a,b,n,w) (u8[] u8[] i64 i64) i64
  i = 0
  count = 0
  while i < n
    if a[i] != b[i]
      if count < 3
        << "pixel [(i / 4)%w], [i / (w*4)], byte [i%4], [a[i]] to [b[i]]"
      count += 1
    i += 1
  count

+ LampDepthTrial
  -> new(@game)
    @coast = @game.coast
    @scene = @coast.scene
    @atlas = @scene.local_shadows
    @modes = ["reference","range","index","both","pose","layers"]

  -> frame(i,k,editor,compare)
    @atlas.track_poses = k >= 4
    @atlas.auto_layers = k == 5
    @atlas.range_culling = k%2 == 1 || k >= 4
    @atlas.indexed = k >= 2
    t = ~1.75+i / ~30.0
    if editor
      @atlas.invalidate
    else
      @coast.keeper.move(t,i*~0.07,~0.75)
      if !@atlas.track_poses
        actor = @coast.courier
        @atlas.track(actor.x,actor.y+~0.46,actor.z,~0.83)
    @game.scenery.animate(t)
    @scene.depth_timings = [] if !compare
    ccall("w_tu_begin",0x082236ff)
    begin
      @coast.draw(t)
      raise "Fallback" if @coast.film_error != ""
      if compare
        pixels = ByteArray.new(1440*900*4)
        raise "Readback" if !ccall("w_tu_read_rgba",pixels)
        return [pixels,@atlas.snapshot]
      ticks = @scene.depth_timings
      raise "No lamp work" if ticks.size != 3 || @atlas.faces == 0
      return [(ticks[1]-ticks[0])*1000,@atlas.ms,@atlas.calls,@atlas.triangles,@atlas.indexed_calls,@atlas.shared_corners,@atlas.faces]
    ensure
      ccall("w_tu_end")
      @scene.depth_timings = nil

  -> run(editor)
    @game.act("edit") if editor
    @game.frame()
    @coast.settle
    label = editor ? "market" : "lantern"
    # Reset each comparison so no face can inherit a previous result.
    modes = editor ? [0,1,2,3] : [0,1,2,3,4,5]
    3.times ->(i)
      reference = nil
      modes.each ->(k)
        @atlas.invalidate
        image = frame(i,k,editor,true)
        raise "Empty atlas" if image[1] == nil
        reference = image if reference == nil
        << "[label] [i] [k] [@atlas.faces] [@atlas.calls] [@atlas.triangles] [@atlas.shared_corners] [@atlas.pixels]x[@atlas.columns]" if i == 0
        if image[1] != reference[1]
          d = difference(image[1],reference[1],image[1].size,@atlas.pixels*@atlas.columns)
          raise "Atlas mismatch [label] [i] [k] [d]"
        raise "Image mismatch [label] [i] [k]" if image[0] != reference[0]
        raise "Unexpected indexing" if k < 2 && @atlas.indexed_calls != 0
        raise "Missing indexing" if k >= 2 && editor && @atlas.shared_corners == 0
    << "PASS [label] distance atlas and scene pixels in [modes.size] modes"
    return if !argv().include?("--bench")
    @atlas.invalidate
    frame(0,0,editor,false)
    # Each mode sees the same animation samples and a changing hand light.
    # Repeat each pose from the previous time step before measuring it.
    n = editor ? 14 : 32
    n.times ->(i)
      order = i%2 == 0 ? modes : modes.reverse
      order.each ->(k)
        frame(2*i,k,editor,false) if !editor
        sample = frame(2*i+1,k,editor,false)
        << "[label] [i] [@modes[k]] [sample.join(" ")]" if i >= 2

raise "Window" if !ccall("w_tu_open","Lamp geometry",1440,900,true)
begin
  game = Tidelight:App.new("assets","build/lamp-depth-"+Random.uuid.to_s,true)
  game.act("map7")
  trial = LampDepthTrial.new(game)
  << "scene pose mode fenced_ms submit_ms calls triangles indexed shared faces"
  trial.run(false)
  trial.run(true)
  game.coast.scene.close
ensure
  ccall("w_tu_close")
