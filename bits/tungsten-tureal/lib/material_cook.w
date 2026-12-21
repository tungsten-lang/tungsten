use material
use pixels
use texture_cook
in Tureal

# Cook the same set of winning channels that the renderer would load.
# Keep the source untouched and publish the complete output in one rename.
+ MaterialCook
  -> new
    @encoder = DdsEncoder.new
    @names = ["BaseColor","Metallic","NormalGL","Roughness","Occlusion","Emission"]

  -> build(source,dest)
    raise "Output already exists" if File.exist?(dest) || File.symlink?(dest)
    maps = MaterialSet.new(File.children(source))
    temp = dest + ".partial-" + Random.uuid.to_s
    File.mkdir_p(temp)
    total = 0
    begin
      maps.sources.each ->(name)
        path = source + "/" + name
        raise "Expected a regular image file" if !File.file?(path) || File.symlink?(path)
        bytes = File.read_bytes(path)
        raise "Cook from the original bitmap" if TextureLayout.recognize(bytes) != nil
        mode = maps.mode(name)
        mask = maps.mask(name)
        image = tureal_decode_bytes(bytes,(mask & 33) != 0)
        raise "Animated source" if image.animated?
        tureal_flip_green(image.rgba,image.rgba.size) if mode == 2
        @names.each_with_index ->(label,i)
          if (mask & (1 << i)) != 0
            fmt = [1,4,5,4,4,1][i]
            plane = mode == 1 ? [0,2,0,1,0,0][i] : 0
            data = @encoder.encode(image.rgba,image.width,image.height,fmt,plane)
            layout = TextureLayout.recognize(data)
            target = temp + "/map_[label].dds"
            File.write_bytes(target,data)
            raise "Incomplete output [label]" if File.size(target) != data.size
            total += data.size-128
            << "[label]   [image.width] x [image.height]   BC[layout.format]   [layout.levels.size] levels   [data.size-128] bytes"
      notice = source + "/CREDITS.txt"
      if File.file?(notice) && !File.symlink?(notice)
        File.write_bytes(temp + "/CREDITS.txt",File.read_bytes(notice))
      File.rename(temp,dest)
    ensure
      if File.directory?(temp)
        File.children(temp).each ->(entry) File.delete(temp+"/"+entry)
        File.rmdir(temp)
    total
