#!/usr/bin/env ruby
# Turn paired Meridian benchmark logs into an offline report. Each run starts
# with "Run N / VERSION" followed by the player's --benchmark-rift output.
require "base64"
require "erb"
require "fileutils"

def flights(log, current)
  rows = Hash.new { |h, k| h[k] = {} }
  version = run = nil
  File.foreach(log) do |line|
    case line
    when %r{\ARun (\d+) / ([\d.]+)$}
      run, version = Integer($1), $2
    when /\A(Rift|Alpenglow) TAA true, (\d+) frames, median ([\d.]+) ms, p95 ([\d.]+) ms, (\d+) over 16\.67 ms$/
      key = [version, $1 == "Rift" ? "Midday" : "Alpenglow"]
      abort "Unpaired or duplicate run in #{log}" unless run && !rows[key].key?(run)
      rows[key][run] = [Integer($2), Float($3), Float($4), Integer($5)]
    end
  end
  versions = rows.keys.map(&:first).uniq.sort_by { |v| v.split(".").map(&:to_i) }
  ordered = rows.sort_by { |(v, name), _| [name == "Midday" ? 0 : 1, versions.index(v)] }
  # The 0.24.0 player predates Alpenglow.
  expected = versions.map { |v| [v, "Midday"] } + (versions - ["0.24.0"]).map { |v| [v, "Alpenglow"] }
  abort "Expected matched flights in #{log}" unless versions.size == 2 && versions.last == current && ordered.map(&:first) == expected &&
    ordered.all? { |_, samples| samples.keys.sort == [1, 2, 3] && samples.values.all? { |n, m, p, late| n == 180 && m > 0 && p >= m && late.between?(0, n) } }
  ordered
end

def sculpt(log)
  return {} unless File.file?(log)
  results = {}
  File.foreach(log) do |line|
    next unless line =~ /\A(Overview|Close) (whole chunks|changed cells) \((\d+) samples\) p50 ([\d.]+) ms\s+p95 ([\d.]+) ms/
    rows = results[$1] ||= {}
    mode, count, median, p95 = $2, Integer($3), Float($4), Float($5)
    abort "Invalid sculpt sample in #{log}" unless count == 84 && median > 0 && p95 >= median && !rows.key?(mode)
    rows[mode] = [median, p95]
  end
  abort "Incomplete sculpt benchmark" unless results.size == 2 && results.values.all? { |rows| rows.size == 2 }
  results
end

Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1]
stem = "build/Rift-#{version}"
image = Base64.strict_encode64(File.binread(File.join(ARGV.fetch(0), "alpenglow.png")))
sets = ["benchmark", "first-pass"].map { |suffix| flights("#{stem}-#{suffix}.txt", version) }
abort "Builds differ" unless sets.first.map(&:first) == sets.last.map(&:first)
summary = sets.first.to_h.keys.map do |key|
  rows = sets.flat_map { |series| series.to_h.fetch(key).values }
  medians = rows.map { |sample| sample[1] }.sort
  [*key, (medians[2]+medians[3])/2.0, rows.sum(&:last)]
end
terrain = sculpt("build/Terrain-#{version}-benchmark.txt")
profile = "#{stem}-profile.txt"
draws = nil
if File.file?(profile)
  sample = File.read(profile).match(/Rift (\d+) buffer bytes, (\d+) calls drawing pages individually, (\d+) with multi-draw/)
  if sample
    draws = sample.captures.map(&:to_i)
    abort "Different draw results" unless FileUtils.compare_file(File.join(ARGV[0], "rift.png"), File.join(ARGV[0], "rift-individual.png"))
  end
end
report = ERB.new(DATA.read, trim_mode: "-")
File.binwrite("#{stem}.html", report.result_with_hash(sets: sets, image: image,
  current: version, terrain: terrain, draws: draws, summary: summary))
puts "Verified six paired runs and wrote #{stem}.html"

__END__
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Rift · Frame times</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#091316;color:#fff4df;font:16px/1.5 system-ui,sans-serif}
main{max-width:1060px;margin:auto;padding:30px clamp(15px,4vw,48px)}
header,summary,.line,.legend{display:flex;align-items:center;justify-content:space-between;gap:10px}
header,small,.legend,.name{font:13px/1.5 ui-monospace,monospace;font-variant-numeric:tabular-nums}
header,summary{color:#ffd18c}header{letter-spacing:.14em;margin-bottom:20px}
.hero{position:relative;background:#102126;overflow:hidden}
.hero img{display:block;width:100%;height:clamp(200px,25vw,270px);object-fit:cover;object-position:50% 39%}
h1{position:absolute;bottom:0;margin:0;width:100%;padding:55px 24px 15px;background:linear-gradient(transparent,#061115ed);font:42px/1.2 Georgia,serif}
p,small,.legend{color:#b9cecd}summary{cursor:pointer;font-weight:600;padding:14px 0}
summary::after{content:"+";font-size:22px}details[open] summary::after{content:"−"}
details{border-top:1px solid #395153}details:last-of-type{border-bottom:1px solid #395153}
.set{--ink:#91dbd6;margin:18px 0 25px}.set.old{--ink:#ecac79}.set.new{--ink:#ffd47f}
.line{margin-bottom:6px}.line small{color:var(--ink)}strong{font-weight:600}
.row{display:grid;grid-template-columns:50px 1fr 140px;align-items:center;gap:10px;margin:3px 0}
.track{position:relative;background:#14272b;height:13px}
.track:after{content:"";position:absolute;inset:-2px auto -2px var(--budget);border-left:1px dashed white}
i{display:block;position:absolute;height:100%;background:var(--ink)}.tail{opacity:.36}
.name{color:#bad0d0}.num{text-align:right;color:#fff4df;font:14px ui-monospace,monospace}
.legend{margin-top:5px}.legend span:last-child{text-align:right}
@media(max-width:580px){main{padding-top:16px}h1{font-size:30px;padding-left:12px}.row{grid-template-columns:36px 1fr 110px;gap:6px}
.name,.num,small,.legend,header{font-size:11px}body{font-size:14px}.line{flex-wrap:wrap;gap:0 8px}}
h2{font:30px/1.2 Georgia,serif;margin:34px 0 8px}
.metrics{display:grid;grid-template-columns:repeat(3,1fr);gap:14px;margin:24px 0}
.metrics div{border-top:1px solid #395153;padding-top:12px}
.metrics b{display:block;font:clamp(20px,4vw,36px) Georgia,serif;color:#91dbd6}
.metrics small{display:block;margin:6px 0}
table{width:100%;border-collapse:collapse;font-variant-numeric:tabular-nums}
td,th{padding:8px 4px;border-bottom:1px solid #274047;text-align:right}
th{font-size:13px;color:#b9cecd}th:first-child,td:first-child{text-align:left}
tr.current{color:#91dbd6}
.sculpt .row{grid-template-columns:minmax(90px,160px) 1fr clamp(106px,23vw,140px)}
.sculpt .track:after{display:none}
</style>
<main>
<header><b>TUREAL &nbsp;/&nbsp; RIFT</b><span>1920 × 1080 · TAA</span></header>
<div class="hero"><img alt="Alpenglow over the causeway" src="data:image/png;base64,<%= image %>"><h1>Frame times over the valley</h1></div>
<p>Both builds fly the same route through Rift. Alpenglow adds branching firs, contact shading and sunlit mist. Shorter bars mean faster frames.</p>
<% if draws -%>
<div class="metrics">
<div><b><%= draws[1] %></b><small>Calls with individual pages</small></div>
<div><b><%= draws[2] %></b><small>Calls with multi-draw</small></div>
<div><b><%= format("%.1f", draws[0] / 1048576.0) %> MiB</b><small>Shared terrain buffers</small></div>
</div>
<p>At six seconds in Midday, both modes produced the same pixels. The totals count geometry submissions for the sun, reflection and camera. Each multi-draw still processes all visible page ranges. In Rift, press H, pause with Space and toggle Z to try this comparison.</p>
<% end -%>
<h2>Six flights per build</h2>
<table>
<thead><tr><th>Preset</th><th>Build</th><th>Median, ms</th><th>Over 16.67 ms</th></tr></thead>
<tbody>
<% summary.each do |release, label, median, late| -%>
<tr class="<%= "current" if release == current %>">
<td><%= label %></td><td><%= release %></td><td><%= format("%.2f", median) %></td><td><%= late %> / 1,080</td></tr>
<% end -%>
</tbody>
</table>
<p>Each row shows the median of six flight medians and the count of slow frames across both sets. Expand each set for individual runs.</p>
<% sets.each_with_index do |series, index| -%>
<% scale = [20, (series.flat_map { |_, samples| samples.values.map { |s| s[2] } }.max / 5.0).ceil * 5].max -%>
<details <%= "open" if index.zero? %> style="--budget:<%= 1666.667 / scale %>%">
<summary><%= index.zero? ? "Second set of trials" : "First set of trials" %></summary>
<div class="legend"><span>0–<%= scale %> ms · dashed line at 16.67 ms</span><span>Median / p95 ms</span></div>
<% series.each do |(version, name), samples| -%>
<div class="set <%= version == current ? "current" : "old" %>">
<div class="line"><strong><%= name %> · <%= version %></strong><small><%= samples.values.sum(&:last) %> / 540 frames over budget</small></div>
<% samples.sort.each do |run, (_, median, p95, _)| -%>
<div class="row"><span class="name">Run <%= run %></span>
<div class="track"><i class="tail" style="width:<%= p95 * 100 / scale %>%"></i><i style="width:<%= median * 100 / scale %>%"></i></div>
<span class="num"><%= format("%.2f / %.2f", median, p95) %></span></div>
<% end -%>
</div>
<% end -%>
</details>
<% end -%>
<p>The solid bar ends at the median. The lighter segment extends to the 95th percentile. Each set uses its own scale. Over-budget counts include every measured frame, even those beyond the end of the bar.</p>
<p>One Apple M3 Max Mac, offscreen, with GPU completion. Each flight measures 180 frames after 12 warmup frames. The second pair reverses release order. Alpenglow runs after midday. These timings exclude presentation, audio, input and controls.</p>
<% unless terrain.empty? -%>
<h2>Sculpting an island</h2>
<p>The same brush crosses a 64 × 64 chart and returns along its path. At close range the editor also updates the detailed meshes. Each mode uses 84 samples. Timings cover generation and submission up to the graphics driver. They exclude drawing and GPU completion.</p>
<% limit = terrain.values.flat_map(&:values).map(&:last).max.ceil -%>
<div class="legend"><span>0–<%= limit %> ms</span><span>Median / p95 ms</span></div>
<% terrain.each do |label, rows| -%>
<strong><%= label %></strong>
<% rows.each do |mode, (median, p95)| -%>
<div class="sculpt set <%= "old" if mode == "whole chunks" %>"><div class="row"><span class="name"><%= mode.capitalize %></span>
<div class="track"><i class="tail" style="width:<%= p95 * 100 / limit %>%"></i><i style="width:<%= median * 100 / limit %>%"></i></div>
<span class="num"><%= format("%.2f / %.2f", median, p95) %></span></div></div>
<% end -%>
<% end -%>
<% end -%>
</main>
</html>
