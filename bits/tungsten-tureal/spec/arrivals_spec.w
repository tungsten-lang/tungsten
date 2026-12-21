use ../game/voyage

-> voyage(name)
  text = File.read(File.join(__DIR__,"../assets/levels/[name].isle"))
  Tidelight:Voyage.new(Tidelight:Island.load_text(text))

v = voyage("drift")
events = []
[94,92,95,-1,99,100,100,-1,102,97].each ->(i)
  raise "route" if !v.command(i)
  raise "misaligned" if v.trail.size != v.arrivals.size
  v.arrivals.each_with_index ->(event,j)
    events.push([i,v.trail[j],event]) if event != nil
raise "delivery" if events != [[92,92,"crew"],[99,97,"home"],[102,102,"crew"],[97,97,"home"]]
raise "victory" if v.status != "won"

v = voyage("haven")
events = []
[143,142,127,112,111,96,81,66,-1,51,52,37,52,51,66,81,80,-1,79,78,79,80,95,96,111,112,-1,113,113,114,115,100,85,-1,70,71,72,73,72,71,86,85].each ->(i)
  raise "route" if !v.command(i)
  v.arrivals.each ->(event)
    events.push(event) if event != nil
raise "discovery [events]" if events != ["beacon","prism","timber","beacon"]
<< "PASS first visits, pickups and harbor delivery mid-route"
