# Same packed RGBA loop, Main10, BT.709, 60 Hz, GOP 48. Time the whole process.
w = ARGV[1].to_i
h = ARGV[2].to_i
bytes = 4 * w * h
m = File.mmap(ARGV[0])
count = m.size / bytes
raise "partial frame" if count == 0 || count * bytes != m.size
video = VideoEncoder.new(w, h, codec: :hevc10, rate: [60, 1], bitrate: ARGV[4].to_i, gop: 48)
src = m
n = ARGV[3].to_i
i = 0
while i < n
  video.encode(src, w * 4, (i % count) * bytes)
  i += 1
mux = Mux.new(ARGV[5], rate: [60, 1])
seg = video.segment
mux.append(seg)
mux.close
seg.release
video.close
m.close
