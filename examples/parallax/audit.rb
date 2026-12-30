# Treat the earlier timing runs as observations, independently of the edit.
# Abort on a mismatch so an updated capture cannot silently change a claim.
require "json"
require "digest"
Dir.chdir(__dir__)
def measured(name)
  JSON.parse(File.read("../temper/capture/#{name}.json"))
end

digits = File.read(".build/product").strip
reference = measured("products").fetch("8000000")
abort "Wrong BigInt value" unless digits.length == reference["digits"] &&
  Digest::SHA256.hexdigest(digits) == reference["sha256"]
raise "performance changed" unless File.foreach("music/out/escape.notes.csv").count == 1405
raise "proof failed" unless File.read("research/proof.txt").include?("✓ square")
raise "examples changed" unless File.readlines("research/run.txt", chomp: true) == ["299792.458 km", "1/1", "true"]
display = File.readlines("scene/edit.txt", chomp: true).filter_map do |l|
  a = l.split("|")
  next if l.start_with?("#")
  raise l unless a.size == 10 && 0 <= a[0].to_f && a[0].to_f < a[1].to_f && a[1].to_f <= 100
  a.last
end.join(" ")
claims = [JSON.parse(File.read("research/voice.json")).fetch("response")]
def commas(n)
  n.round.to_s.reverse.scan(/.{1,3}/).join(",").reverse
end

runs = measured("loops")
# Re-run the two changed kernels against both Blood release builds.
fresh = measured("nbody")
%w[nbody-500000 nbody-5000000].each do |key|
  row = fresh.fetch(key)
  abort "N-body output changed" unless row["sha256"] == runs.fetch(key)["sha256"]
  %w[w blood o3].each do |k|
    times = row["wall_ms"].fetch(k)
    abort "N-body timing mismatch" unless times.size==9 && times.sort[4]==row["median_ms"].fetch(k)
  end
  runs[key] = row
end
claims << "Four wins in four, including N-body."
[["nbody-500000", "spectral-norm-1000", "fannkuch-redux-9", "mandelbrot-1000"],
 ["nbody-5000000", "spectral-norm-2500", "fannkuch-redux-10", "mandelbrot-4000"]].each do |cases|
  ratios = cases.map do |k|
    v = runs.fetch(k).fetch("median_ms")
    [v["blood"], v["o3"]].min / v["w"]
  end
  abort "recheck the N-body result" unless ratios.all? { |r| r > 1 }
  claims << format("%.2f×", ratios.reduce(:*)**0.25)
end
m = measured("big").fetch("8000000").fetch("median_ms")
claims += m.values.map { |v| format("%.2f ms", v) }
claims << format("%.1f×", m["Blood"]/m["Tungsten"])
measured("http").each_value { |r| claims << commas(r["median"]) }
ports = measured("ports")
{"grep" => 1, "equal" => 2, "wc" => 2}.each do |key, places|
  pair = ports.fetch(key).fetch("median_ms")
  claims << format("%.#{places}f×", pair["system"]/pair["tungsten"])
end
%w[Tungsten FFmpeg-fast].each { |k| claims << measured("video").fetch(k).fetch("fps").to_s }
claims.each { |c| abort "Check the title containing #{c}" unless display.include?(c) }
puts "#{claims.length} captions agree with the recorded trials and interview"
puts "Proof, unit examples, performance length and all #{digits.length} product digits verified"
