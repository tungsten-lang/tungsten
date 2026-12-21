# Identical programs in independent scenes must keep their own uniforms.
use ../lib/tureal
GC.enable

-> scene(source,r,g)
  s = Tureal:Scene.new(256,160,"assets/shaders")
  s.shadow_quality(512)
  s.camera.reset(0,0,~3.0)
  s.mesh.block(0,-~0.5,0,~1.0,~1.0,~1.0,0xffffffff)
  s.mesh.upload(0,false,65536)
  s.fragment_source(3,source)
  s.add(0,3)
  s.uniform(3,"pigment",[r,g,0])
  s

-> check(s,r,g)
  ccall("w_tu_begin",0x000000ff)
  s.render(~0.0,0,0,~5.0)
  pixels = u8[256*160*4]
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  i = (80*256+128)*4
  raise "Uniform [pixels[i]] [pixels[i+1]]" if pixels[i] != r || pixels[i+1] != g || pixels[i+2] != 0

-> reject(s,source)
  begin
    s.fragment_source(3,source)
  rescue error
    return
  raise "Accepted broken shader"

raise "Context" if !ccall("w_tu_open","Stage retention",256,160,true)
begin
  source = "#version 330\nuniform vec3 pigment; out vec4 ink; void main(){ ink=vec4(pigment,1.); }\n"
  a = scene(source,1,0)
  first = Tureal:ShaderStages.new
  b = scene(source,0,1)
  second = Tureal:ShaderStages.new
  raise "Initial cache" if first.hits < 1 || first.resident != first.compiled || first.bytes == 0 || first.links < 4
  raise "Stage reuse" if second.hits != first.hits+first.links*2 || second.compiled != first.compiled || second.links != first.links*2
  check(a,255,0)
  check(b,0,255)
  reject(a,"#version 330\nmalformed")
  raise "Cached invalid shader" if Tureal:ShaderStages.new.compiled != second.compiled
  reject(a,"#version 330\nin vec2 world; out vec4 ink; void main(){ ink=vec4(world,0.,1.); }")
  raise "Linked invalid shader" if Tureal:ShaderStages.new.links != second.links
  check(a,255,0)
  Tureal:ShaderStages.clear
  check(b,0,255)
  20.times ->(i)
    b.fragment_source(4,source+"// revision [i]\n")
  full = Tureal:ShaderStages.new
  raise "Eviction" if full.resident != 17 || full.evicted != 4 || full.compiled != 21 || full.hits != 19
  b.fragment_source(4,source+"// revision 4\n")
  b.fragment_source(4,source+"// revision 0\n")
  b.fragment_source(4,source+"// revision 4\n")
  recent = Tureal:ShaderStages.new
  raise "Recency" if recent.evicted != 5 || recent.hits != 24
  long = source
  800.times ->
    long += "// ........................................................................................\n"
  2.times ->
    b.fragment_source(4,long)
  after = Tureal:ShaderStages.new
  raise "Unbounded retention" if after.bytes != recent.bytes || after.compiled != recent.compiled+2 || after.evicted != recent.evicted
  check(a,255,0)
  b.close
  check(a,255,0)
  a.close
ensure
  ccall("w_tu_close")
last = Tureal:ShaderStages.new
raise "Context teardown" if last.bytes != 0 || last.resident != 0 || last.links != 0
<< "PASS stage reuse, failed compile and link, private uniforms, LRU, oversized sources and context lifetime"
