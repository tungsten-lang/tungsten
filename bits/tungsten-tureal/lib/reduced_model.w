use library
use obj_reduction
use gltf_reduction
in Tureal

# Publish a regular, self-contained model using the same fingerprint
# rules as a manual import. A generated OBJ reuses all original sidecars.
+ ReducedModel < Tureal:AssetFiles
  ro :before, :after

  -> new(source,asset,percent,root)
    raise "Expected a static model" if asset.skinned
    raise "Expected 1 to 99 percent" if type(percent) != "Int" || percent < 1 || percent > 99
    obj = File.extname(source).downcase == ".obj"
    prepare(root,obj ? ".obj" : ".glb")
    model = obj ? ObjReduction.new(source,percent) : GltfReduction.new(source,percent)
    @before = model.before
    @after = model.after
    return if @after >= @before
    File.mkdir_p(root)
    name = "reduce-"+Random.uuid.to_s+@ext
    path = root+"/"+name
    begin
      model.write(path)
      collect(name,"model"+@ext)
    ensure
      File.delete(path) if File.file?(path)
    if obj
      asset.files.keys.each ->(file)
        if file != "model.obj"
          @total += asset.files[file].size
          raise "Generated model too large" if @total > 268435456
          @files[file] = asset.files[file]
    fingerprint()
    publish(root,"LOD[percent]-"+asset.key.slice(0,7)+@ext)

  -> .from_library(library,key,percent)
    asset = library.checked(key,true)
    ReducedModel.new(library.path(key),asset,percent,library.root)

  -> .cook(path,percent,root)
    result = ReducedModel.new(path,ModelFiles.new(path),percent,root)
    << "[result.before] to [result.after] triangles"
    raise "No safe reduction available" if result.key == nil
    library = Library.new(root)
    library.checked(result.key,true)
    << library.path(result.key)

# Use the same release executable as a headless worker. It owns no scene
# state and writes no charts. Only the editor may commit a selection.
+ ReductionJob
  ro :source, :percent

  -> .receipt(folder,id)
    raise "Invalid job identifier" if id.size != 36
    id.size.times ->(i)
      raise "Invalid job identifier" if !"0123456789abcdef-".include?(id[i])
    folder+"/detail-"+id+".txt"

  -> .worker(args)
    return false if args.size == 0 || args[0] != "--reduce-brush"
    raise "Expected a brush job" if args.size != 5
    library = Library.new(args[1])
    path = ReductionJob.receipt(library.root,args[4])
    result = ReducedModel.from_library(library,args[2],args[3].to_i)
    key = result.key || "unchanged"
    File.atomic_write(path,"[key] [result.before] [result.after]\n")
    true

  -> new(library,@source,@percent)
    id = Random.uuid.to_s
    @path = ReductionJob.receipt(library.root,id)
    @process = Process.spawn([System.executable_path,"--reduce-brush",library.root,@source,@percent.to_s,id])

  -> result(wait = false)
    status = wait ? @process.wait : @process.poll
    return nil if status == nil
    begin
      raise "Mesh generation failed" if status != 0 || !File.file?(@path)
      words = File.read(@path).strip.split(" ")
      raise "Invalid result" if words.size != 3 || (words[0] != "unchanged" && !Library.portable?(words[0]))
      [words[0],words[1].to_i,words[2].to_i]
    ensure
      File.delete(@path) if File.file?(@path)
