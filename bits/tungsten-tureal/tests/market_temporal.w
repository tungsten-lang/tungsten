# Repeat the two rotating Night Market views with the same wind,
# lanterns and water animation, including a close editor camera.
use ../game/app
use quality
GC.enable
raise "Window" if !ccall("w_tu_open","Market accuracy",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/quality-"+Random.uuid.to_s,true)
  app.act("map7")
  app.act("edit")
  app.frame()
  coast = app.coast
  lens = app.camera
  accuracy(coast.film,"market",1440,900) ->(k,t,i,index)
    if i == 0
      lens.reset(10,9,k == 0 ? ~13.8 : ~6.0)
      lens.tilt(~0.58)
      coast.graphics.change(8) if coast.graphics.temporal != (index >= 2)
    a = ~0.72+(t-(k == 0 ? ~1.0 : ~7.5))*(k == 0 ? ~0.12 : ~0.28)
    lens.turn(a-lens.yaw)
    coast.settle if i == 0
    app.scenery.animate(t)
    ccall("w_tu_begin",0x082236ff)
    coast.draw(t,coast.film.grid)
    raise "Graphics fallback" if coast.film_error != ""
  coast.scene.close
ensure
  ccall("w_tu_close")
