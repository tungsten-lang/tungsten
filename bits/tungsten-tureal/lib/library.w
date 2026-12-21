use core/crypto/sha256
use gltf
use material
use wave_clip
in Tureal

# Content IDs cover the exact set of files used by the loader. Labels are
# presentation metadata and never change the ID.
+ AssetFiles
  ro :key, :files

  -> prepare(@root, @ext)
    raise "Linked asset directory" if File.symlink?(@root)
    @files = {}
    @total = 0

  -> fingerprint
    hashes = []
    @files.keys.sort.each ->(name)
      hashes.push(name + " " + Crypto:SHA256.hexdigest(@files[name]))
    @key = Crypto:SHA256.hexdigest(hashes.join("\n")) + @ext

  -> collect(relative, dest, root = nil)
    raise "Invalid asset path" if relative == "" || relative.starts_with?("/") || relative.include?(":") || relative.include?("\\") || relative.include?("%")
    raise "Invalid asset name" if relative.include?("\n") || relative.include?("\r") || relative.include?("\0")
    path = root == nil ? @root : root
    raise "Linked asset directory" if File.symlink?(path)
    relative.split("/").each ->(part)
      raise "Asset outside model folder" if part == ".." || part == "" || part == "."
      path += "/" + part
      raise "Linked asset" if File.symlink?(path)
    raise "Missing asset file [relative]" if !File.file?(path)
    if @files[dest] == nil
      @total += File.size(path)
      raise "Asset exceeds file or size limit" if @total > 268435456 || @files.size >= 256
      @files[dest] = File.read_bytes(path)
    path

  -> publish(root, label)
    target = root + "/" + @key
    if File.directory?(target)
      verify(target)
      return
    temp = root + "/draft-" + Random.uuid.to_s
    File.mkdir_p(temp)
    @files.keys.each ->(name)
      path = temp + "/" + name
      File.mkdir_p(File.dirname(path))
      File.write_bytes(path,@files[name])
    File.write(temp + "/name.txt",label)
    verify(temp)
    File.rename(temp,target)

  -> verify(folder)
    raise "Linked asset directory" if File.symlink?(folder)
    if @ext == ".mat"
      File.children(folder).each ->(name)
        raise "Unexpected material file" if name != "name.txt" && !@files.has_key?(name)
    @files.keys.each ->(name)
      path = folder + "/" + name
      raise "Incomplete asset" if !File.file?(path) || File.symlink?(path)
      raise "Asset data changed" if Crypto:SHA256.hexdigest(File.read_bytes(path)) != Crypto:SHA256.hexdigest(@files[name])

+ MaterialFiles < AssetFiles
  -> new(path,effect = nil)
    if File.directory?(path)
      prepare(path,".mat")
      maps = MaterialSet.new(File.children(path))
      maps.sources.each ->(name) collect(name,name)
    else
      prepare(File.dirname(path),".mat")
      name = "BaseColor" + File.extname(path).downcase
      MaterialSet.new([name])
      collect(File.basename(path),name)
    if effect != nil
      raise "Expected a fragment shader" if ![".fs",".frag"].include?(File.extname(effect).downcase)
      collect(File.basename(effect),"surface.fs",File.dirname(effect))
    fingerprint()

# Resolve explicit dependencies inside the model's own source tree.
+ ModelFiles < AssetFiles
  ro :skinned

  -> new(path)
    @skinned = false
    prepare(File.dirname(path),File.extname(path).downcase)
    raise "Unsupported model" if ![".obj",".glb",".gltf"].include?(@ext)
    collect(File.basename(path),"model" + @ext)
    if @ext == ".obj"
      wavefront(path)
    else
      gltf(path)
    fingerprint()

  -> dependency(name)
    relative = name
    while relative.starts_with?("./")
      relative = relative.slice(2,relative.size-2)
    raise "Reserved model filename" if relative == "model" + @ext || relative == "name.txt"
    collect(relative,relative)

  -> gltf(path)
    doc = Gltf.new(path).document
    @skinned = (doc["skins"] || []).size > 0
    ["buffers","images"].each ->(section)
      entries = doc[section] || []
      entries.each ->(entry)
        uri = entry["uri"]
        dependency(uri) if uri != nil && !uri.starts_with?("data:")

  -> wavefront(path)
    File.read(path).split("\n").each ->(line)
      words = line.strip.replace("\t"," ").split(" ")
      if words.size > 1 && words[0].downcase == "mtllib"
        name = line.strip.slice(6,line.strip.size-6).strip
        mtl = dependency(name)
        folder = File.dirname(name)
        File.read(mtl).split("\n").each ->(field)
          parts = field.strip.replace("\t"," ").split(" ")
          if parts.size > 1
            tag = parts[0].downcase
            if tag.starts_with?("map_") || ["bump","norm","disp","refl","decal"].include?(tag)
              ref = field.strip.slice(tag.size,field.strip.size-tag.size).strip
              ref = parts.last if ref.starts_with?("-")
              dependency(folder == "." ? ref : folder + "/" + ref)

+ WaveFiles < AssetFiles
  ro :clip

  -> new(path)
    prepare(File.dirname(path),".wav")
    raise "Expected WAV file" if File.extname(path).downcase != ".wav" || !File.file?(path)
    raise "WAV exceeds 4 MiB" if File.size(path) > WaveClip.limit
    collect(File.basename(path),"loop.wav")
    @clip = WaveClip.new(@files["loop.wav"])
    fingerprint()

+ Library
  ro :root

  -> new(@root)

  -> .portable?(key, material = false)
    return false if key.size < 68 || key.size > 69
    ext = key.slice(64,key.size-64)
    return false if material ? ext != ".mat" : ![".glb",".gltf",".obj"].include?(ext)
    Library.hex?(key)

  -> .wave?(key)
    key.size == 68 && key.slice(64,4) == ".wav" && Library.hex?(key)

  -> .hex?(key)
    i = 0
    while i < 64
      return false if !"0123456789abcdef".include?(key[i])
      i += 1
    true

  -> folder(key)
    raise "Invalid material ID" if !Library.portable?(key,true)
    @root + "/" + key

  -> path(key)
    raise "Invalid asset ID" if !Library.portable?(key)
    @root + "/" + key + "/model" + File.extname(key)

  -> label(key)
    raise "Invalid asset ID" if !Library.portable?(key) && !Library.portable?(key,true) && !Library.wave?(key)
    name = @root + "/" + key + "/name.txt"
    return key.slice(0,10) if !File.file?(name) || File.symlink?(name) || File.size(name) > 256
    text = File.read(name).strip
    return key.slice(0,10) if text == "" || text.include?("\0")
    text.replace("\n"," ").replace("\r"," ").replace("\t"," ")

  -> keys(material = false)
    result = []
    if File.directory?(@root)
      File.children(@root).sort.each ->(key)
        if Library.portable?(key,material)
          if material
            result.push(key) if File.directory?(folder(key)) && !File.symlink?(folder(key))
          else
            result.push(key) if File.file?(path(key))
    result

  -> add(source)
    model = ModelFiles.new(source)
    model.publish(@root,File.basename(source))
    model.key

  -> waves
    result = []
    if File.directory?(@root)
      File.children(@root).sort.each ->(key)
        if Library.wave?(key) && !File.symlink?(@root + "/" + key) && File.file?(@root + "/" + key + "/loop.wav")
          result.push(key)
    result

  -> add_wave(path)
    wave = WaveFiles.new(path)
    wave.publish(@root,File.basename(path))
    wave.key

  -> add_material(source,effect = nil,preview = nil)
    asset = MaterialFiles.new(source,effect)
    if preview != nil && Crypto:SHA256.hexdigest(preview) != Crypto:SHA256.hexdigest(asset.files["surface.fs"])
      raise "Shader changed. Reload it first."
    asset.publish(@root,File.basename(source))
    asset.key

  -> checked(key,static_model = false)
    if Library.wave?(key)
      asset = WaveFiles.new(@root + "/" + key + "/loop.wav")
    elsif Library.portable?(key,true)
      dir = folder(key)
      raise "Missing material" if !File.directory?(dir) || File.symlink?(dir)
      shader = dir + "/surface.fs"
      asset = MaterialFiles.new(dir,File.file?(shader) ? shader : nil)
    else
      asset = ModelFiles.new(path(key))
    raise "Asset fingerprint mismatch" if asset.key != key
    raise "Use static models for detail" if static_model && asset.skinned
    asset

  -> transfer(keys, destination, static_keys = {})
    keys.each ->(key)
      asset = checked(key,static_keys.has_key?(key))
      asset.publish(destination,label(key))
