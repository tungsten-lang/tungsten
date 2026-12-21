# The three color channels encode three independent intersection results.
use ../lib/tureal
GC.enable
raise "Window" if !ccall("w_tu_open","Probe crossings",512,384,true)
begin
  scene = Tureal:Scene.new(512,384,"assets/shaders")
  scene.fragment(3,"tests/visibility.fs")
  scene.camera.reset(0,0,~3.0)
  scene.camera.tilt(~1.5706)
  scene.mesh.block(0,-1,0,12,1,12,0xffffffff)
  scene.mesh.upload(0)
  scene.add(0,3)
  rgba = u8[512*384*4]
  ccall("w_tu_begin",0x000000ff)
  scene.render(~0.0,0,0,~8.0)
  raise "Readback" if !ccall("w_tu_read_rgba",rgba)
  ccall("w_tu_end")
  hits = 0
  missed = 0
  wrong = 0
  (512*384).times ->(i)
    k = 4*i
    hits += 1 if rgba[k+2] == 255
    missed += 1 if rgba[k] < rgba[k+2]
    wrong += 1 if rgba[k+1] != rgba[k+2]
  << "[hits] analytic crossings, [missed] sample misses, [wrong] traversal errors"
  raise "Insufficient coverage" if hits < 1000 || missed < 200
  raise "Inexact visibility" if wrong != 0
  scene.close
  << "PASS air-to-probe segments against an analytic unit box"
ensure
  ccall("w_tu_close")
