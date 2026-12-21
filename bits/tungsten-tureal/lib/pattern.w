use pixels
in Tureal

# The image decoder stores the top row first. mainImage and its four
# input samplers use the bottom left as their common origin.
-> tureal_turn_rows(data,stride,height) (u8[] i64 i64) i64
  row = 0
  while row < height / 2
    i = row*stride
    j = (height-1-row)*stride
    end_row = i+stride
    while i < end_row
      t = data[i]
      data[i] = data[j]
      data[j] = t
      i += 1
      j += 1
    row += 1
  0

# Single-pass, display-referred GLSL. The scene owns the program, the
# mipmapped output texture and the four inputs until scene teardown.
+ Pattern
  ro :size, :slot, :channels, :time, :delta, :frame
  rw :mouse

  -> new(@scene,@handle,path,size,@id,@slot)
    raise "Invalid pattern slots" if type(@slot) != "Int" || type(@id) != "Int" || @id < 3 || @id > 121 || @slot < 0 || @slot > 126
    raise "Pattern needs unused slots" if !ccall("w_tu_pattern_free",@handle,@id,@slot)
    source = File.read(path)
    raise "Expected mainImage" if !source.include?("mainImage")
    lines = source.split("\n")
    lines[0] = "" if lines[0].strip.starts_with?("#version")
    prefix = "#version 330\nuniform vec3 iResolution;\nuniform float iTime,iTimeDelta,iFrameRate;\nuniform int iFrame;\nuniform vec4 iMouse;\nuniform sampler2D iChannel0,iChannel1,iChannel2,iChannel3;\nuniform vec3 iChannelResolution\[4\];\nout vec4 turealOutput;\n#line 1\n"
    suffix = "\nvoid main(){mainImage(turealOutput,vec2(gl_FragCoord.x,iResolution.y-gl_FragCoord.y));}\n"
    vertex = "#version 330\nvoid main(){vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);gl_Position=vec4(2.*p-1.,0.,1.);}"
    if !ccall("w_tu_fragment",@handle,@id,vertex,prefix+lines.join("\n")+suffix)
      raise "Could not compile mainImage in [path]"
    begin
      load_inputs(path)
      @mouse = [0,0,0,0]
      @time = ~0.0
      @delta = ~1.0 / 60
      @frame = 0
      resize(size)
    rescue error
      ccall("w_tu_release_pattern",@handle,@id,@slot)
      raise error

  -> load_inputs(path)
    stem = path.slice(0,path.size-File.extname(path).size)
    @channels = []
    4.times ->(i)
      input = stem+".[i].png"
      if File.file?(input)
        image = tureal_decode_bytes(File.read_bytes(input),true)
        rgba = image.rgba
        tureal_turn_rows(rgba,image.width*4,image.height)
        @scene.pixels(@slot+1,image.width,image.height,rgba,i)
        @channels.push("[image.width] x [image.height]")
      else
        black = u8[4]
        black[3] = 255
        @scene.pixels(@slot+1,1,1,black,i,false)
        @channels.push("")

  -> resize(size)
    raise "Expected 16 to 2048 pixels" if type(size) != "Int" || size < 16 || size > 2048
    @scene.pixels(@slot,size,size,u8[size*size*4])
    if @size != nil
      4.times ->(k) @mouse[k] = (@mouse[k]*size.to_f / @size).round
    @size = size
    render(@time,@delta,@frame)

  -> render(time,delta,frame)
    raise "Invalid pattern time" if !(time >= 0 && time <= 86400) || delta < 0 || frame < 0
    m = @mouse
    if !ccall("w_tu_pattern",@handle,@id,@slot,time,delta,frame,m[0],m[1],m[2],m[3])
      raise "Could not render procedural texture"
    @time = time
    @delta = delta
    @frame = frame

  -> draw(x,y,side)
    ccall("w_tu_swatch",@handle,@slot,x,y,side)

  -> bake(path)
    raise "Supply a new PNG path" if File.extname(path).downcase != ".png" || File.exist?(path) || File.symlink?(path)
    raise "Could not save [path]" if !ccall("w_tu_save_pattern",@handle,@slot,path)
