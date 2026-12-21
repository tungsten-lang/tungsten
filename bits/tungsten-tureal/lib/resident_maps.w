use core/crypto/sha256
use gltf
use glb_writer
in Tureal

# Scene-local registry. With an exact match in every channel the loader
# can skip the image decoder entirely. Materials and their factors remain
# local to each model, and neither a path nor an editor label proves a hit.
+ ResidentMaps
  ro :hits

  -> new
    @keys = {}
    @hits = 0

  -> signature(source,compressed)
    return nil if source == nil || source.materials.size == 0
    doc = source.document
    return nil if (doc["images"] || []).size == 0
    return nil if (doc["skins"] || []).size > 0 || (doc["animations"] || []).size > 0
    (doc["extensionsUsed"] || []).each ->(name)
      return nil if !["KHR_texture_transform","KHR_texture_basisu","KHR_lights_punctual"].include?(name)
    (doc["accessors"] || []).each ->(item)
      return nil if item["sparse"] != nil || item["bufferView"] == nil
    images = {}
    channels = []
    source.materials.each ->(material)
      material.maps.each ->(binding)
        if binding == nil
          channels.push(nil)
        else
          index = source.image_index(binding)
          if images[index] == nil
            images[index] = Crypto:SHA256.hexdigest(source.image_bytes(index))
          texture = source.lookup("textures",binding["index"])
          sampler = texture["sampler"] == nil ? nil : source.lookup("samplers",texture["sampler"])
          channels.push([images[index],source.basis_image?(binding),sampler])
    return nil if images.size == 0
    Crypto:SHA256.hexdigest(JSON.encode([compressed,channels]))

  -> find(key)
    return nil if key == nil
    @keys.each ->(id,other)
      return id if other == key
    nil

  -> publish(slot,key,shared)
    @hits += 1 if shared
    @keys.delete(slot)
    @keys[slot] = key if key != nil

  -> release(slot)
    @keys.delete(slot)

  # raylib normally decodes and uploads embedded maps during LoadModel.
  # Pass only the accessors it needs to load the geometry. Keep complete
  # interleaved views, original material order and non-texture factors.
  -> write_geometry(source,path)
    doc = GlbWriter.numeric(source.document)
    ["images","textures","samplers"].each ->(key) doc.delete(key)
    ["extensionsUsed","extensionsRequired"].each ->(key)
      if doc[key] != nil
        doc[key] = doc[key].select ->(name) name == "KHR_lights_punctual"
        doc.delete(key) if doc[key].size == 0
    doc["materials"].each ->(item)
      ["normalTexture","occlusionTexture","emissiveTexture"].each ->(key) item.delete(key)
      pbr = item["pbrMetallicRoughness"]
      if pbr != nil
        pbr.delete("baseColorTexture")
        pbr.delete("metallicRoughnessTexture")
    views = []
    indices = {}
    blocks = []
    length = 0
    doc["accessors"].each ->(item)
      index = item["bufferView"]
      if indices[index] == nil
        bytes = source.view_bytes(index)
        view = doc["bufferViews"][index]
        view["buffer"] = 0
        view["byteOffset"] = length
        indices[index] = views.size
        views.push(view)
        blocks.push(bytes)
        pad = (4-bytes.size%4)%4
        blocks.push(u8[pad]) if pad > 0
        length += bytes.size+pad
      item["bufferView"] = indices[index]
    doc["bufferViews"] = views
    doc["buffers"] = [{"byteLength": length}]
    GlbWriter.new.write(path,doc,blocks,length)

  -> stage(handle,source,count)
    Tempfile.create("tureal-geometry") ->(tmp)
      path = tmp.path+".glb"
      write_geometry(source,tmp.path)
      File.rename(tmp.path,path)
      begin
        raise "Invalid geometry" if !ccall("w_tu_stage_model",handle,path,count,0)
      ensure
        File.delete(path) if File.file?(path)
