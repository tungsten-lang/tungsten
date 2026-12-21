# Measure synchronized stages. Use the normal frame clock separately.
use ../game/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Windward profile",1440,900,true)
begin
  tour = Tidelight:CoastalTour.new("assets","build/passes-"+Random.uuid.to_s,true,nil,"windward")
  tour.toggle(72)
  begin
    tour.step
    tour.step
    tour.draw(true)
    ccall("w_tu_end")
    coast = tour.study.game.coast
    scene = coast.scene
    film = coast.film
    field = scene.irradiance
    << "clip frame setup+sun volume paths transport reflection camera velocity temporal display lamps faces cells cpu"
    [224,391,593].each ->(cut)
      while tour.tick < (cut-10)*2
        tour.step
      34.times ->(j)
        film.timings = []
        field.timings = []
        film.motion_timings = []
        tour.step
        tour.step
        start = ccall("w_tu_fence_time")
        cpu = ccall("w_tu_thread_time")
        tour.draw(true)
        ccall("w_tu_end")
        finish = ccall("w_tu_time")
        active = (ccall("w_tu_thread_time")-cpu)*1000
        a = field.timings
        b = film.timings
        if j >= 10
          raise "Missing stages" if a.size != 5 || b.size != 5 || film.motion_timings.size != 1
          motion = film.motion_timings[0][2]
          parts = [start,a[0],a[2],a[3],a[4],b[1],b[2],b[4],finish]
          ms = []
          8.times ->(i)
            v = (parts[i+1]-parts[i])*1000
            if i == 6
              ms.push(motion)
              v -= motion
            ms.push(v)
          << "[cut] [cut+j-10] [ms.join(" ")] [scene.light_grid.count+scene.lights.size] [scene.local_shadows.faces] [field.voxels] [active]"
    << "PASS 72 profiled Windward frames"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
