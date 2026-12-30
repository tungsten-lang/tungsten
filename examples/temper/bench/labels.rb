# Keep the input order explicit. A JSON reformatter must never change a label.
require "json"
Dir.chdir(File.expand_path("../capture", __dir__))

def capture(name)
  JSON.parse(File.read("#{name}.json"))
end

loops = capture("loops")
ratios = [[], []]
rows = []
{"nbody" => [500000, 5000000], "spectral-norm" => [1000, 2500],
 "fannkuch-redux" => [9, 10], "mandelbrot" => [1000, 4000]}.each do |name, sizes|
  sizes.each_with_index do |n, i|
    key = "#{name}-#{n}"
    row = loops.fetch(key).fetch("median_ms")
    best = [row.fetch("blood"), row.fetch("o3")].min
    ratios[i] << best / row.fetch("w")
    rows << [key, row.fetch("w"), best, "-"]
  end
end
ratios.each_with_index do |group, i|
  rows << ["geo#{i}", group.reduce(:*)**(1.0 / group.size), group.count { |r| r > 1 }, "-"]
end
m = capture("big").fetch("8000000").fetch("median_ms")
rows << ["mul8M", m.fetch("Tungsten"), m.fetch("Blood"), m.fetch("GMP")]
http = capture("http")
["Forge max / Hammer", "Forge max / wrk", "Forge routes / Hammer", "Rust std / Hammer",
 "Go / Hammer", "Bun / Hammer", "Deno / Hammer", "Node / Hammer"].each_with_index do |key, i|
  rows << ["web#{i}", http.fetch(key).fetch("median") / 1000.0, 0, "-"]
end
ports = capture("ports")
%w[grep equal wc].each do |key|
  p = ports.fetch(key).fetch("median_ms")
  rows << [key, p.fetch("tungsten"), p.fetch("system"), "-"]
end
File.write("bench.txt", rows.map { |row| row.join(" ") }.join("\n") + "\n")
video = capture("video")
rates = %w[Tungsten FFmpeg-fast].map do |name|
  v = video.fetch(name)
  [name.split("-").first.downcase, v.fetch("fps"), v.fetch("ms").sort[2] / 1000.0].join(" ")
end
File.write("encode.txt", rates.join("\n") + "\n")
