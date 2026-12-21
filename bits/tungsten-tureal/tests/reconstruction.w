# Compare moving silhouettes and the strip they uncover with the same
# scene rendered at fixed time on a 7 x 7 subpixel grid.
use ../lib/tureal
GC.enable

-> image(film,lens)
  data = u8[480*320*4]
  ccall("w_tu_begin",0x000000ff)
  film.render(~0.0,lens,0,0,~10.0)
  raise "Readback" if !ccall("w_tu_read_rgba",data)
  ccall("w_tu_end")
  data

# Return per-channel squared error in the chosen strip. Both quads
# have the same projected footprint in X, with a slope of 1 in 4.
-> errors(a,b,left,from,to,y0,y1) (u8[] u8[] f64 i64 i64 i64 i64) i64
  error = 0 ## i64
  y = y0
  while y < y1
    x = (left+(~159.5-y)*~0.25).floor
    start = 4*(y*480+x+from)
    stop = 4*(y*480+x+to)
    while start < stop
      k = 0 ## i64
      while k < 3
        diff = a[start+k]-b[start+k]
        error += diff*diff
        k += 1
      start += 4
    y += 1
  error

-> check_panel(mesh,pixel,lo,hi)
  x = lo*pixel / 4
  y = hi*pixel / 4
  w = 87*pixel
  mesh.quad([x,lo*pixel,0],[x+w,lo*pixel,0],[y+w,hi*pixel,0],[y,hi*pixel,0],0xffffffff)

raise "Window" if !ccall("w_tu_open","Supersampling",480,320,true)
begin
  scene = Tureal:Scene.new(480,320,"assets/shaders")
  scene.shadow_quality(512)
  scene.fragment_source(3,"#version 330\nin vec3 world; out vec4 c; void main(){float k=.5+.5*sin(72.*world.x+24.*world.y); c=vec4(.03+.07*k,.10+.14*k,.22+.33*k,1.);}")
  scene.fragment_source(4,"#version 330\nout vec4 c; void main(){c=vec4(1.4,.04,.015,1.);}")
  scene.fragment_source(5,"#version 330\nout vec4 c; void main(){c=vec4(1.4,.04,.015,.72);}")
  lens = Tureal:Lens.new(0,0,4,0,0,0,45)
  pixel = 4*Math.tan(~0.392699081698724) / 160
  m = scene.mesh
  m.quad([-4,-3,-1],[4,-3,-1],[4,3,-1],[-4,3,-1],0xffffffff)
  m.upload(0)
  scene.add(0,3)
  check_panel(m,pixel,8,150)
  m.upload(1)
  opaque = scene.add(1,4)
  check_panel(m,pixel,-150,-8)
  m.upload(2)
  pane = scene.add(2,5)
  pane.coverage("blend")
  film = scene.film("assets/shaders")
  film.bloom = false
  film.shafts = false
  film.shadows = false
  reference = []
  film.supersample(7)
  16.times ->(j)
    opaque.x = (~5.375*j-80)*pixel
    pane.x = opaque.x
    reference.push(image(film,lens))
  raise "Previous time leaked into still" if image(film,lens) != reference[15] || film.samples != 0
  film.supersample(1)
  raise "Missing coverage" if image(film,lens) == reference[15]
  film.antialias(true)
  zones = [[-2,2,20,140],[85,89,20,140],[-5,-1,20,140],[-2,2,180,300],[85,89,180,300],[-64,-48,20,140],[128,144,20,140]]
  names = ["Trailing","Leading","Exposed","Glass trail","Glass front","Swept","Background"]
  stats = []
  [false,true].each ->(rebuild)
    film.reconstruct(rebuild)
    film.reset_history
    row = Array.new(zones.size,0)
    32.times ->(i)
      t = ~5.375*(i-16)-80
      opaque.x = t*pixel
      pane.x = opaque.x
      actual = image(film,lens)
      if i >= 16
        zones.each_with_index ->(area,k)
          row[k] += errors(actual,reference[i-16],240+t,area[0],area[1],area[2],area[3])
    stats.push(row)
  zones.each_with_index ->(z,i)
    count = 16*3*(z[1]-z[0])*(z[3]-z[2])
    first = Math.sqrt(stats[0][i] / count.to_f)
    second = Math.sqrt(stats[1][i] / count.to_f)
    << "[names[i]] RGB RMSE [first] to [second]"
    raise "Edge error [names[i]]" if i < 5 && second >= first
    raise "Stationary surface error" if i >= 5 && second > first+~0.5
  film.supersample(7)
  raise "History leak" if image(film,lens) != reference[15] || film.samples != 0
  film.supersample(1)
  image(film,lens)
  raise "Did not restart" if film.samples != 1
  film.supersample(3)
  image(film,scene.camera)
  raise "History on chart" if film.samples != 0
  # A stripe repeats once per pixel in X and Y. Count the covered
  # subpixels independently, then compare with a solid of the exact
  # integrated radiance. A display-space average fails this comparison.
  pane.visible = false
  opaque.visible = false
  scene.fragment(3,"tests/coverage.fs")
  scene.uniform(3,"pitch",[pixel*~1.25])
  [3,5,7].each_with_index ->(side,k)
    film.supersample(side)
    scene.uniform(3,"constantLight",[-1])
    actual = image(film,lens)
    # Fractions (j+0.5)/side below 0.32 in X and 0.61 in Y.
    covered = [1,2,2][k]*[2,3,4][k]
    film.supersample(1)
    film.antialias(false)
    scene.uniform(3,"constantLight",[covered / (side*side).to_f])
    solid = image(film,lens)
    diff = 0
    48.times ->(y)
      64.times ->(x)
        i = 4*((80+3*y)*480+110+4*x)
        3.times ->(c) diff += (actual[i+c]-solid[i+c]).abs
    << "Grid [side] covers [covered] subpixels, mean absolute error [diff / ~9216.0]"
    raise "Incorrect HDR integration" if diff > 9216
  scene.close
  << "PASS fixed-time HDR integration, temporal restart and orthographic view"
ensure
  ccall("w_tu_close")
