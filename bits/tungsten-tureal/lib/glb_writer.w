use core/json
in Tureal

+ GlbWriter
  # Exact Decimal values would become strings in the general JSON
  # encoder. Factors and transforms in glTF are JSON numbers. Copy the
  # tree so repacking cannot change the caller's buffer and image views.
  -> .numeric(value)
    case type(value)
    when "Decimal"
      return value.to_f
    when "Array"
      return value.map ->(item) GlbWriter.numeric(item)
    when "Hash"
      copy = {}
      value.keys.each ->(key) copy[key] = GlbWriter.numeric(value[key])
      return copy
    value

  -> word(file,value)
    bytes = u8[4]
    4.times ->(i) bytes[i] = (value >> (8*i)) & 255
    raise "Cannot write GLB header" if file.write(bytes) != 4

  -> write(path,doc,data,length)
    header = JSON.encode(doc)
    while header.size % 4 != 0
      header += " "
    total = 28+header.size+length
    raise "Scene too large for a GLB" if total > 4294967295
    File.open(path,"wb") ->(file)
      file.write("glTF")
      word(file,2)
      word(file,total)
      word(file,header.size)
      file.write("JSON")
      raise "Cannot write GLB manifest" if file.write(header) != header.size
      word(file,length)
      word(file,0x004e4942)
      data.each ->(bytes)
        raise "Cannot write mesh" if file.write(bytes) != bytes.size
