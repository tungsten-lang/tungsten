# The old reconstruction option must also replay the 0.27.0 terrain
# frames. Pass both capture directories for an exact release comparison.
use ../lib/tureal
use ../demo/rift
use ../demo/tour
use quality
GC.enable

args = argv()
raise "Expected two capture directories or none" if args.size != 0 && args.size != 2
raise "Window" if !ccall("w_tu_open","Rift accuracy",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,true)
  rift = Meridian:Rift.new("assets","demo/shaders",lens)
  film = rift.film
  if args.size == 2
    ["rift","temporal","alpenglow"].each_with_index ->(name,i)
      rift.alpenglow(i == 2)
      tour.cue(i == 1 ? ~10.5 : ~6.0)
      rift.stream(321)
      args.each_with_index ->(dir,k)
        film.reconstruct(k == 1)
        film.reset_history
        9.times ->(j)
          ccall("w_tu_begin",0x020912ff)
          rift.draw(tour.time,tour.darkness)
          if j == 8
            dest = "build/check-[name]-[k].png"
            raise "Capture failed" if !ccall("w_tu_capture",dest)
            raise "Changed [dir]/[name]" if File.binread(dest) != File.binread(dir+"/"+name+".png")
          ccall("w_tu_end")
      << "PASS [name] matches both selected releases"
  accuracy(film,"rift",1920,1080) ->(k,t,i,index)
    rift.alpenglow(k == 1) if i == 0
    tour.cue(t+(k == 0 ? ~5.0 : ~3.0))
    rift.stream(321)
    ccall("w_tu_begin",0x020912ff)
    rift.render(tour.time,tour.darkness)
  rift.close
ensure
  ccall("w_tu_close")
