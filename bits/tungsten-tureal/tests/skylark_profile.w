# One complete flight. Reproduce the two simulation ticks per movie
# frame. Leave audio output, encoding and readback out.
use ../game/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Skylark frame profile",1440,900,true)
begin
  start = ccall("w_tu_fence_time")
  tour = Tidelight:CoastalTour.new("assets","build/flight-"+Random.uuid.to_s,true,nil,"skylark")
  setup = (ccall("w_tu_fence_time")-start)*1000
  rows = []
  begin
    Tidelight:Skylark.frames.times ->(i)
      start = ccall("w_tu_time")
      cpu = ccall("w_tu_thread_time")
      tour.step
      tour.step
      tick = ccall("w_tu_time")
      tour.draw(false)
      issued = ccall("w_tu_time")
      ccall("w_tu_end")
      finish = ccall("w_tu_fence_time")
      active = (ccall("w_tu_thread_time")-cpu)*1000
      state = tour.study.memory
      rows.push([i,state.count,(tick-start)*1000,(issued-tick)*1000,(finish-issued)*1000,active,(finish-start)*1000])
    # The clock is stopped. Interrupt the first switch, then finish
    # both directions. No simulation ticks should be needed.
    tour.toggle(32)
    [8,4,8,12,8,4].each_with_index ->(count,i)
      tour.toggle(258) if i != 3 && i != 5
      tour.draw(false)
      ccall("w_tu_end")
      raise "Interrupted transition [i]" if tour.study.memory.count != count
  ensure
    tour.close
  << "Setup [setup]"
  << "Frame index maps update_ms draw_ms finish_ms thread_ms total_ms"
  rows.each ->(row) << "Frame [row.join(" ")]"
ensure
  ccall("w_tu_close")
