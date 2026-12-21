use ../lib/gamepad
use ../lib/grid

p = Tureal:Gamepad.new
-> tick(p,keys = 0,lx = 0,ly = 0,id = 0,mouse = false)
  p.sample([id,keys,lx,ly,0,0],~0.05,1200,800,mouse)

tick(p,128)
raise "Connect click" if p.active || p.tap?("a")
tick(p)
tick(p,0,~0.10,-~0.14)
raise "Drift" if p.active
tick(p,128,1,1)
raise "Pointer" if !p.active || !p.tap?("a") || p.x < 630 || (p.x-600-(p.y-400)).abs > ~0.001
tick(p,128)
raise "Held" if !p.held?("a") || p.tap?("a")
tick(p,128,0,0,0,true)
raise "Mouse takeover" if !p.lost || p.active || p.held?("a")
tick(p,128)
raise "Unarmed" if p.active
tick(p)
tick(p,4)
raise "First step" if p.direction != "right"
6.times ->(i)
  tick(p,4)
  raise "Early repeat" if p.direction != ""
tick(p,4)
raise "Repeat" if p.direction != "right"
tick(p,4+16)
raise "Opposing directions" if p.direction != ""
tick(p,4)
grid = Tureal:Grid.new(5,5)
[13,7,11,17].each_with_index ->(expected,i)
  raise "Quarter turn" if p.step(grid,12,~0.7853981634+i*~1.570796327) != expected
raise "Left turn" if p.step(grid,12,-~0.7853981634) != 17
raise "Boundary" if p.step(grid,14,0) != 14
p.point(200,80)
p.focus([[250,280],[360,80],[90,80]])
raise "Focus" if p.x != 360 || p.y != 80
tick(p,2)
p.point(595,570)
p.focus([[508,518,"Save",false,380,498,256,40],[508,464,"New",false,380,444,256,40]])
raise "Skipped wide button" if p.x != 508 || p.y != 518
tick(p,4)
p.focus([[595,570,"Graphics",false,516,550,158,40],[772,518,"Load",false,644,498,256,40]])
raise "Wrong row" if p.x != 772 || p.y != 518
tick(p,128,0,0,2)
raise "Changed pad" if p.active || !p.lost
tick(p,0,0,0,2)
tick(p,32,0,0,2)
raise "Handoff" if !p.tap?("y")
p.sample(nil,~0.01,1200,800)
raise "Disconnect" if p.device >= 0 || !p.lost || p.active || p.tap?("y")
<< "PASS dead zone, diagonals, edge and repeat, rotation, focus, mouse takeover and hot-plug"
