# Isolate CPU submission and completion of an animated grid update. The
# animation is sampled before timing. No fog solve, shadows or presentation.
use ../lib/tureal
GC.enable

-> report(label,rows)
  a = rows.sort
  n = a.size
  << "[label] [n] median [a[(n-1)/2]] p95 [a[(95*n-1)/100]] max [a.last]"

raise "Window" if !ccall("w_tu_open","Air coverage",480,320,true)
begin
  scene = Tureal:Scene.new(480,320,"assets/shaders")
  film = scene.film("assets/shaders")
  scene.load_model(0,"build/imports/Fox.glb")
  actor = scene.batch(0,true)
  actor.coverage("opaque")
  actor.casts = false
  actor.animate(1,0,false)
  actor.instance(0,0,0)
  box = actor.bounds
  s = ~6.0 / [box[3]-box[0],box[4]-box[1],box[5]-box[2]].max
  actor.scale = s
  actor.place(-(box[0]+box[3])*s*~0.5,-(box[1]+box[4])*s*~0.5,-(box[2]+box[5])*s*~0.5)
  [1,16,64].each ->(n)
    actor.clear_instances
    n.times ->(i)
      if n == 1
        actor.instance(0,0,0)
      else
        spacing = n == 16 ? 7 : ~3.5
        width = n == 16 ? 4 : 8
        center = (width-1)*~0.5
        actor.instance((i % width-center)*spacing / s,0,(i / width-center)*spacing / s,spacing / ~7.0)
    film.world_volume(-16,-8,-16,~0.5,[],[actor])
    world = film.world_air
    totals = [[],[]]
    sends = [[],[]]
    counts = []
    [0,1,1,0].each ->(mode)
      world.gpu_skins = mode == 1
      108.times ->(i)
        t = actor.rig.clips[1].duration*i / ~108.0
        actor.animate(1,t,false)
        start = ccall("w_tu_fence_time")
        world.prepare_shadows(t)
        world.update(nil)
        submit = ccall("w_tu_time")
        done = ccall("w_tu_fence_time")
        if i >= 12
          totals[mode].push((done-start)*1000)
          sends[mode].push((submit-start)*1000)
      counts.push(world.blocked)
    << "Posed [scene.model_triangles(0)*n] triangles in [n] instances, ending counts [counts], cumulative batches [world.gpu_draws]"
    raise "GPU and CPU coverage disagree" if counts.min <= 0 || counts.min != counts.max
    ["CPU","GPU"].each_with_index ->(label,i)
      report(label+" submit",sends[i])
      report(label+" complete",totals[i])
  scene.close
ensure
  ccall("w_tu_close")
