# Compare both passes with an independent 17-tap reference. Use a
# non-square target with edges, one-pixel impulses and a constant field.
use ../lib/tureal
GC.enable

-> blur(h,id,w,height)
  ccall("w_tu_uniform",h,id,"axis",2,false,1,0,0,0)
  ccall("w_tu_target_begin",h,3,w,height)
  ccall("w_tu_blit",h,id,1,w,height)
  ccall("w_tu_target_end")
  ccall("w_tu_uniform",h,id,"axis",2,false,0,1,0,0)
  ccall("w_tu_target_begin",h,2,w,height)
  ccall("w_tu_blit",h,id,3,w,height)
  ccall("w_tu_target_end")

-> pixels(h,id,w,height)
  blur(h,id,w,height)
  # Draw the second pass on the window too for an 8-bit reference.
  ccall("w_tu_blit",h,id,3,w,height)
  out = u8[w*height*4]
  raise "Readback" if !ccall("w_tu_read_rgba",out)
  out

-> delta(a,b)
  peak = 0
  changed = 0
  i = 0
  while i < a.size
    d = (a[i]-b[i]).abs
    changed += 1 if d != 0
    peak = d if d > peak
    i += 1
  << "Bloom changed [changed] of [i] bytes, peak [peak]"
  raise "Blur error" if peak > 1 || a[0] < 80 || a[0] == a[4*30]

w = 481
height = 271
raise "Device" if !ccall("w_tu_open","Bloom",w,height,true)
begin
  h = ccall("w_tu_scene")
  [1,2,3].each ->(i)
    raise "Target" if !ccall("w_tu_target",h,i,w,height)
  raise "Reference" if !ccall("w_tu_screen_shader",h,125,"tests/bloom_reference.fs")
  raise "Shader" if !ccall("w_tu_screen_shader",h,126,"assets/shaders/bloom.fs")
  ccall("w_tu_begin",0x000000ff)
  ccall("w_tu_target_begin",h,1,w,height)
  ccall("w_tu_box",0,0,1,height,0xffffffff)
  ccall("w_tu_box",50,36,120,160,0x1089ffff)
  170.times ->(i)
    ccall("w_tu_box",(i*67) % w,(i*29) % height,1,1,0xff7239ff)
  ccall("w_tu_target_end")
  delta(pixels(h,125,w,height),pixels(h,126,w,height))
  if argv().include?("--profile")
    12.times ->(r)
      2.times ->(j)
        id = 125+(r+j)%2
        start = ccall("w_tu_fence_time")
        60.times -> blur(h,id,w,height)
        elapsed = (ccall("w_tu_fence_time")-start)*1000 / 60
        << "Blur [r] [id] [elapsed]"
  ccall("w_tu_end")
  ccall("w_tu_release",h)
  << "PASS separable bloom"
ensure
  ccall("w_tu_close")
