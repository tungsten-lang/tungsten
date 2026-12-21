use ../lib/frame_trace
in Tidelight

# Keep drawing and recording independent. Holding a sample never stops
# play, delays input or suspends the adaptive resolution controller.
+ Timeline
  ro :trace

  -> new(@ui)
    @trace = Tureal:FrameTrace.new
    @colors = [0x65dcccff,0xffbd69ff,0x426686ff,0xda91f7ff]
    @white = 0xfff7dfff
    @muted = 0x99c4c6ff

  -> sample(percent)
    @trace.record(ccall("w_tu_interval_ms"),ccall("w_tu_flush_ms"),ccall("w_tu_throttle_ms"),ccall("w_tu_present_ms"),ccall("w_tu_backlog"),percent,ccall("w_tu_last_wait"))

  -> ms(value)
    n = (value*10).round
    "[n / 10].[n%10]"

  -> bar(x,y,f)
    level = 0
    total = ~0.0
    [f.work,f.flush,f.sleep_ms,f.present].each_with_index ->(amount,i)
      total += amount
      h = [(total*3).round,150].min
      @ui.box(x,y-h,2,h-level,@colors[i]) if h > level
      level = h
    @ui.box(x,y-150,2,3,@white) if f.total > 50
    @ui.box(x,y+4,2,5,0xff835dff) if f.pending > 0

  -> panel(x,y)
    @ui.panel(x,y,307,495)
    @ui.cap(x+16,y+16,"FRAME TIME   /   MS",0xffcf70ff)
    @ui.text(x+241,y+14,@trace.held ? "Held" : "Live",17,@colors[0],1)
    @ui.box(x+16,y+46,275,166,0x061b25ff)
    @trace.frames.each_with_index ->(f,i) bar(x+18+i*2,y+198,f)
    [50,100,150].each_with_index ->(h,i)
      @ui.box(x+18,y+198-h,240,1,0xedfcff60)
      @ui.text(x+261,y+196-h,["16.7","33.3","50"][i],12,@muted)
    if @trace.frames.size == 0
      @ui.text(x+46,y+111,"Waiting for the next frame",16,@white)
      return
    index = @ui.inside(x+18,y+46,240,166) ? (@ui.mx-x-18) / 2 : -1
    f = @trace.select(index)
    offset = f.index-@trace.frames.first.index
    @ui.box(x+18+offset*2,y+46,2,166,0xfff8dbb0)
    @ui.text(x+16,y+224,"p50  [ms(@trace.median)]     p95  [ms(@trace.p95)]",17,@white,1)
    @ui.text(x+16,y+249,"Over 33.33 ms    [@trace.misses] / [@trace.frames.size]",16,@muted)
    @ui.text(x+16,y+273,f.pending < 0 ? "GPU queue unavailable" : "Prior frames pending    [@trace.queued] / [@trace.frames.size]",16,0xff9975ff)
    @ui.box(x+16,y+302,275,1,0x42616cff)
    @ui.text(x+16,y+315,f == @trace.peak ? "Peak  #[f.index]" : "Frame  #[f.index]",18,@white,1)
    @ui.text(x+171,y+315,"[ms(f.total)] ms",18,0xffcf70ff,1)
    names = ["Work","Flush","Limiter",f.offscreen ? "GPU wait" : "Swap + events"]
    [f.work,f.flush,f.sleep_ms,f.present].each_with_index ->(v,i)
      dy = y+346+21*i
      @ui.box(x+17,dy+4,9,9,@colors[i])
      @ui.text(x+34,dy,names[i],16,@muted)
      @ui.text(x+171,dy,ms(v),16,@white,1)
    @ui.text(x+16,y+436,"[f.percent]% raster    [f.pending >= 0 ? "[f.pending] pending" : ""]",16,@colors[0],1)
    @ui.text(x+16,y+464,"Shift F12  [@trace.held ? "Resume" : "Hold"]      F12  Close",16,@white)
