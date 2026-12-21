# Lockstep copies avoid storing an entire lap. Compare every display pixel
# and the exact chart membership before any legend or closing fade.
use ../game/app
use ../game/headlands
GC.enable

-> player
  game = Tidelight:App.new("assets","build/pixels-"+Random.uuid.to_s,true)
  [game,Tidelight:Headlands.new(game),ByteArray.new(1440*900*4)]

-> render(pair,frame)
  game = pair[0]
  demo = pair[1]
  game.daylight(demo.cue(frame))
  2.times ->
    game.advance(~1.0 / 60)
    game.animate(~1.0 / 60)
  t = (frame%270) / ~30.0
  game.scenery.animate(t)
  ccall("w_tu_begin",0x0d3444ff)
  game.coast.draw(t)
  raise "Fallback" if game.coast.film_error != ""
  demo.sample
  raise "Capture" if !ccall("w_tu_read_rgba",pair[2])
  ccall("w_tu_end")

raise "Window" if !ccall("w_tu_open","Headlands in lockstep",1440,900,true)
begin
  base = player()
  fine = player()
  base[0].coast.shore_lookup(false)
  270.times ->(i)
    render(base,i)
    render(fine,i+270)
    raise "Wrong path" if !base[1].full || fine[1].full
    raise "Changed pixels [i]" if base[2] != fine[2]
    a = base[1].trace
    b = fine[1].trace
    raise "Missing trace" if a == nil || b == nil || a.size != b.size
    a.size.times ->(j)
      raise "Added cell [i] [j]" if (a[j] & b[j]) != b[j]
    << "Matched [i+1] frames" if i%90 == 89
  base[0].coast.scene.close
  fine[0].coast.scene.close
  << "PASS all 270 pairs of Headlands images and cell subsets before controls and fade"
ensure
  ccall("w_tu_close")
