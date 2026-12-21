use ../game/session
use ../game/soundscape
use ../lib/camera

-> peak(pcm,n) (f64[] i64) f64
  high = ~0.0
  i = 0 ## i64
  while i < n
    x = pcm[i]
    if !(x >= -1 && x <= 1)
      return -~1.0
    high = x if x > high
    high = -x if -x > high
    i += 1
  high

GC.enable
folder = "build/score-" + Random.uuid.to_s
s = Tidelight:Session.new("assets",folder)
c = Tureal:Orbit.new(1280,800)
c.reset(7,6,12)
levels = Tidelight:AudioSettings.new(folder)

# Replay the same arrangement with a fixed capture step and with an
# irregular simulated device pull. check-audio compares every PCM byte.
["video","device"].each ->(mode)
  player = Tidelight:Soundscape.new(levels)
  file = Tureal:WaveWriter.new("build/score-[mode].wav")
  block_pcm = nil
  i = 0
  while file.frames < 288000
    block = mode == "video" ? 800 : [257,1024,1440,379,3840][i%5]
    n = [block,288000-file.frames].min
    block_pcm = player.render(n,s,c,~0.0,false,block_pcm)
    file.push(block_pcm)
    i += 1
  file.close
  raise "transport" if player.score.beat != 20 || player.mix.clock != 288000

player = Tidelight:Soundscape.new(levels)
loud = ~0.0
pcm = nil
start = Time.now
36000.times ->(i)
  if i%1200 == 0
    s.embark(3)
    s.order(-1) if i%2400 == 0
    s.edit if i%3600 == 1200
  player.click if i%113 == 0
  player.build if i%217 == 0
  night = (i%1800) / ~1800.0
  pcm = player.render(800,s,c,night,i%600 < 60,pcm)
  value = peak(pcm,1600)
  raise "invalid PCM" if value < 0
  loud = value if value > loud
  raise "voice leak" if player.mix.voices.size > 32
elapsed = Time.now-start
raise "score stopped" if player.score.beat != 1920 || player.mix.dropped > 0 || loud < ~0.1
levels.toggle
player.render(480,s,c,~0.0,false)
raise "mute" if peak(player.render(800,s,c,~0.0,false),1600) != ~0.0
<< "PASS 600s mix in [elapsed], peak [loud], no dropped voices, mute after 10 ms"
