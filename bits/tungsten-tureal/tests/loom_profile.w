# Use the same simulator and flight as the recorder. Suppress the HUD
# so the cost of drawing its texture inset is absent in both runs.
use ../game/tour
GC.enable

args = argv()
raise "Expected assets and live or original" if args.size != 2 || !["live","original"].include?(args[1])
live = args[1] == "live"
raise "Context" if !ccall("w_tu_open","Flight profile",1440,900,true)
begin
  start = ccall("w_tu_fence_time")
  tour = Tidelight:CoastalTour.new(args[0],"build/flight-"+Random.uuid.to_s,true,nil,"loom")
  setup = (ccall("w_tu_fence_time")-start)*1000
  tour.toggle(72)
  tour.toggle(258)
  tour.toggle(258) if !live
  rows = []
  begin
    Tidelight:Loom.frames.times ->(i)
      start = ccall("w_tu_time")
      cpu = ccall("w_tu_thread_time")
      tour.step
      tour.step
      update = ccall("w_tu_time")
      tour.draw(true)
      issued = ccall("w_tu_time")
      ccall("w_tu_end")
      finish = ccall("w_tu_fence_time")
      active = (ccall("w_tu_thread_time")-cpu)*1000
      study = tour.study
      raise "Unexpected source" if study.live != live || study.count != 16 || study.map.frame != (live ? i : 0)
      rows.push([i,study.map.frame,(update-start)*1000,(issued-update)*1000,(finish-issued)*1000,active,(finish-start)*1000])
  ensure
    tour.close
  << "Setup [setup]"
  << "Frame index texture_frame update_ms draw_ms finish_ms thread_ms total_ms"
  rows.each ->(row) << "Frame [row.join(" ")]"
ensure
  ccall("w_tu_close")
