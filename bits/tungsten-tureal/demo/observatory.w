use ../lib/scene
use ../lib/snapshot
use foundry
in Meridian

+ Observatory
  ro :scene, :film, :lens

  -> new(assets,dir,record_meshes = false)
    @scene = Tureal:Scene.new(ccall("w_tu_width"),ccall("w_tu_height"),assets+"/shaders")
    @scene.shadow_quality(4096)
    @scene.local_shadows.resolution(256)
    @scene.local_shadows.cached = true
    @scene.local_shadows.layered = true
    @scene.irradiance.region(0,~3.75,0,~0.46)
    @scene.irradiance.cached = true
    @scene.irradiance.gain(~1.0)
    @scene.reflection.room([0,~5.65,0],[-12,0,-12,12,14,12],256)
    @scene.reflection.enabled = false
    @scene.sea_level = ~0.0
    @scene.fragment(3,dir+"/temple.fs")
    @scene.fragment(4,dir+"/vault.fs")
    @scene.fragment(5,dir+"/basin.fs")
    @scene.shader(6,dir+"/pollen.vs",dir+"/pollen.fs")
    @scene.material(1,assets+"/materials/rocky_terrain_02")
    @film = @scene.film(assets+"/shaders")
    @film.reflections = true
    @lens = Tureal:Lens.new(0,~2.6,~19.2,0,~4.75,0,~45.0)
    @scene.mesh.recorder = Tureal:Snapshot.new if record_meshes
    @world = Foundry.new(@scene)
    @world.arcade
    @world.paving
    @world.orrery
    @world.horizon
    @world.woodland
    @world.sky_water
    @world.pollen

  -> export(path,time)
    target = @scene.mesh.recorder
    raise "Capture must start before building the scene" if target == nil
    @world.animate(time)
    @scene.nodes.each ->(n)
      n.snapshot(target) if n.shader == 3 || n.shader == 5
    target.camera(@lens,~16.0 / 9)
    target.write(path)
    << "[target.placements] placements, [target.triangles] triangles including instances"

  -> draw(t,dark)
    @scene.night = dark
    @scene.sun = [-~0.87,~0.71-~0.22*dark,-~0.31-~0.28*Math.sin(~0.25*t)]
    # Outgoing diffuse radiance of a white Lambert surface, in linear RGB.
    @scene.irradiance.sunlight = [~2.101-~2.044*dark,~1.197-~1.073*dark,~0.522-~0.283*dark]
    @scene.irradiance.lamp_gain = (~1.0+~0.57*dark) / ~3.14159
    @film.exposure = ~0.76+~0.24*dark
    @world.animate(t)
    # All five rotating parts and their gear teeth fit inside this sphere.
    @scene.local_shadows.track(0,~5.65,0,~4.4)
    @scene.uniform(5,"resolution",@film.viewport)
    @scene.uniform(5,"mirrored",[@film.reflections ? 1 : 0],true)
    @film.render(t,@lens,0,0,~54.0)

  -> close
    @scene.close
