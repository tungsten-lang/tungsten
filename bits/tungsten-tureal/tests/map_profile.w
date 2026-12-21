# Time a full mesh and its alternates. Read the actual device IDs after
# the GPU fence so querying texture dimensions is outside the load timer.
use ../lib/scene
GC.enable

args = argv()
raise "Expected a source and one or more alternates" if args.size < 2
raise "No window" if !ccall("w_tu_open","Resident textures",960,600,true)
begin
  scene = Tureal:Scene.new(960,600,"assets/shaders")
  scene.share_maps = Env.get("TUREAL_PRIVATE_MAPS") == nil
  6.times ->(trial)
    unique = {}
    total = 0
    bytes = 0
    args.each_with_index ->(path,i)
      start = ccall("w_tu_fence_time")
      scene.load_model(i,path)
      issue = ccall("w_tu_time")
      finish = ccall("w_tu_fence_time")
      maps = scene.texture_maps(i,true)
      raise "Missing maps" if maps.size == 0
      local = {}
      maps.each ->(row)
        t = row[1]
        if !local.has_key?(t.id)
          local[t.id] = t.bytes
          total += t.bytes
        if !unique.has_key?(t.id)
          unique[t.id] = t.bytes
          bytes += t.bytes
      << "Load [trial] [i] [(issue-start)*1000] [(finish-start)*1000] [scene.model_triangles(i)] [local.size] [unique.size] [total] [bytes]"
    args.size.times ->(i) scene.release_model(i)
  << "Hits [scene.resident_maps.hits]"
  scene.close
ensure
  ccall("w_tu_close")
