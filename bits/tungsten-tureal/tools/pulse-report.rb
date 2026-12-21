#!/usr/bin/env ruby
require "cgi"
require_relative "study"
require_relative "backdrop"

dir = ARGV.fetch(0)
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
out = "build/Pulse-#{version}"
machine = ENV.fetch("TUREAL_BENCH_MACHINE", "the test machine")
raw = ["Pulse / Tureal #{version}", machine, "Saltglass, release, 1440 x 900, ms",
       "Disk frame side camera mirror setup rest calls triangles solid faces moving",
       "bench replaces pass times with wall thread submission completion_wait",
       "pixels replaces pass times with -1. Side 0 per tap, 1 whole disk.",
       "Window frame day wall thread bytes simulation drawing end flush limiter swap pending scale",
       "end includes flush limiter and swap. pending counts prior frames still incomplete at swap.",
       "Window totals include startup in the raw data. Summary excludes frame zero from each run."]
pairs(dir,"pixels",raw,"Disk",warmups: true)
abort "Missing attachment checks" unless raw.include?("PASS Sun, mirror, HDR, motion and final color")
stages, bench = %w[stages bench].map do |key|
  [1,2].flat_map { |n| pairs(dir,"#{key}#{n}",raw,"Disk") }
end
names = {"native"=>"Native", "legacy"=>"Time", "adaptive"=>"Auto", "fast"=>"Fast"}
runs = {}
cold = {}
%w[native1 legacy1 adaptive1 fast1 fast2 adaptive2 legacy2 native2 fast3 native3 adaptive3 legacy3].each do |tag|
  rows = File.readlines("#{dir}/#{tag}.log",chomp: true)
  abort "Missing mission #{tag}" unless rows.last.start_with?("PASS Tides 23 orders, both crews home")
  raw.concat(["",tag]+rows)
  series = rows.grep(/^Window /).each_with_index.map do |line,i|
    f,day,wall,cpu,bytes,sim,draw,ending,flush,pace,swap,q,pct = line.split.drop(1).map { |n| Float(n) }
    abort "Invalid interval #{tag} #{i}" unless f == i && day.between?(1,7) &&
      [wall,cpu,bytes,sim,draw,ending,flush,pace,swap].all? { |t| t.finite? && t >= 0 } &&
      (wall-sim-draw-ending).abs < 0.01 && (ending-flush-pace-swap).between?(-0.01,wall) &&
      q.between?(-1,8) && [50,58,67,75,83,100].include?(pct) && (!tag.start_with?("native") || pct == 100)
    {wall:wall,cpu:cpu,sim:sim,draw:draw,flush:flush,pace:pace,swap:swap,q:q,pct:pct}
  end
  abort "Incomplete #{tag}" unless series.size == 900
  cold[tag] = series.shift[:wall]
  runs[tag] = series
end
pressure, live, tour = %w[pressure window tour].map do |key|
  File.readlines("#{dir}/#{key}.log",chomp:true).grep(/^(Frame |PASS )/)
end
abort "Missing delayed update test" unless pressure.size == 1 && pressure.first.start_with?("PASS 45 late intervals")
abort "Missing timeline" unless live.size == 1 && live.first.start_with?("PASS Window 120 ")
abort "Incomplete flight" unless tour.grep(/^Frame /).size == 12 && tour.grep(/^PASS /).size == 2
raw.concat([""]+pressure+live)
File.write("#{out}-benchmark.txt",raw.join("\n")+"\n")
File.write("#{out}-frames.txt",(tour+pressure+live).join("\n")+"\n")

def late(rows)
  rows.select { |r| r[:wall]*30 > 1000 }
end

def metric(label,rows)
  times = rows.map { |r| r[:wall] }
  [label,times.sum/times.size,percentile(times),percentile(times,0.95),late(rows).size]
end

groups = names.keys.to_h { |key| [key,[1,2,3].flat_map { |n| runs.fetch(key+n.to_s) }] }
summary = groups.map { |key,rows| metric(names[key],rows) }
quality = groups.map do |key,rows|
  [names[key]]+[100,83,75,67,58,50].map { |pct| rows.count { |r| r[:pct] == pct } }
end
orders = runs.map do |tag,rows|
  [names[tag.chop]+" "+tag[-1],cold[tag],*metric(nil,rows).values_at(1,3,4)]
end
phases = {sim:"Simulation",draw:"Draw",flush:"Flush",pace:"Limiter",swap:"Swap + events"}
native = groups.fetch("native")
misses = late(native)
active = misses.count { |r| r[:q] > 0 }
split = phases.map do |key,name|
  times = native.map { |r| r[key] }
  [name,percentile(times),percentile(times,0.95),misses.count { |r| phases.keys.max_by { |k| r[k] } == key }]
end
filter = [clocks("Camera",stages),clocks("Mirror",stages,3),clocks("Offscreen",bench),
          clocks("Camera p95",stages,2,0.95),clocks("Offscreen p95",bench,2,0.95)]
rounds = [["Camera",stages],["Offscreen",bench]].flat_map do |label,pairs|
  pairs.each_slice(120).with_index.map { |rows,n| clocks("#{label} #{n+1}",rows) }
end
panels = [
  ["Last light","build/pulse-623","Pulse over Sunbreak. The camera draws 1195 × 747 pixels, then resolves the image at 1440 × 900. The interface stays at full size."],
  ["Windmill","build/pulse-267","Follow a moving blade at 67%. Both 4× views show the same rectangle before bloom and display grading. The lower inset uses temporal history."],
  ["Beacon","build/pulse-449","The lighthouse at 75%. In the live flight, drag to move both magnifiers and use Tab to hide them."],
  ["Motion","build/pulse-flow","The overlay on the left shows projected object motion. The right side keeps the normal display. V toggles this view while paused."],
  ["Window","build/pulse-window","A separate live pass with Fast and F12 active. Each column shows one measured interval. Orange marks below the graph flag earlier frames still pending. The white line selects the peak."],
  ["Editor","build/pulse-editor","The same inspector in the level editor during an offscreen test. The purple band here measures the final GPU wait. Shift F12 holds the trace while editing."]
]
# One output column per frame. Keep the time axis common to every run.
def plot(label,rows)
  bars = ["",""]
  levels = +""
  scale = nil
  rows.each_with_index do |row,i|
    h = [row[:wall]*2,140].min.round(1)
    bars[row[:wall]*30 > 1000 ? 1 : 0] << "M#{i}.5 140v-#{h}"
    y = 158+(100-row[:pct]).to_i
    if scale != y
      levels << (scale ? "H#{i}V#{y}" : "M0 #{y}")
      scale = y
    end
  end
  <<~SVG
    <div><b>#{label}</b> &nbsp; · &nbsp; #{late(rows).size} late
    <svg role="img" aria-label="#{label}, #{late(rows).size} late out of 899 intervals" viewBox="0 0 899 214" width="100%" style="display:block;background:#061114;margin:8px 0 18px">
      <path d="#{bars.first}" stroke="#68caba"/>
      <path d="#{bars.last}" stroke="#ff9b73"/>
      <path d="M0 106.67h899M0 73.33h899" stroke="#d9f0ee" stroke-dasharray="5 6"/>
      <path d="M0 158h899M0 208h899" stroke="#38565d"/>
      <path d="#{levels}H899" stroke="#f3c773" stroke-width="3" fill="none"/>
    </svg></div>
  SVG
end
charts = [1,2,3].map do |n|
  data = names.map { |key,label| plot(label,runs.fetch(key+n.to_s)) }.join
  <<~HTML
    <details #{n == 1 ? "open" : ""} style="padding:12px 0">
      <summary style="cursor:pointer;color:#f4bf6d">Round #{n} &nbsp; / &nbsp; #{["Forward","Reverse","Mixed"][n-1]} order</summary>
      <div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(min(440px,100%),1fr));gap:1em;padding-top:16px">#{data}</div>
    </details>
  HTML
end.join
measurements = <<~HTML
  <section><article><small>01 &nbsp; PLAYBACK</small><h2>Twelve crossings of Saltglass</h2>
  <p>The film shows Sunbreak. For timing, a separate player completed the same 23 orders at 1440 × 900 on #{CGI.escapeHTML(machine)}. Each row combines three runs of 899 frames after startup. Late means over 33.33 ms.</p>
  <p>Native holds 100%. Time uses the previous Auto policy. Auto uses both elapsed time and earlier GPU work still pending. Fast can respond sooner and reduce resolution further. All modes include the same timing probes. These wall times include simulation, audio mixing, drawing, the frame limiter, swap and events.</p>
  <p>The load varied substantially. Native had #{late(runs["native1"]).size}, #{late(runs["native2"]).size} and #{late(runs["native3"]).size} late frames across the three runs. The individual plots and run table show why pooled results alone cannot isolate a speedup.</p></article>
  #{table(["Mode","Mean ms","p50","p95","Late"],summary)}</section>
  <div style="padding:2em 0;border-top:1px solid #304649"><small>01B &nbsp; INDIVIDUAL FRAMES</small>
  <h2>The same 899 frames in each run</h2>
  <p>Select a round to expand its plots. Each bar shows one interval, capped at 70 ms. Dashed lines mark 16.67 and 33.33 ms. Coral indicates frames over 33.33 ms. The gold trace below each plot shows scene resolution, from 100% at the upper rule to 50% at the lower one.</p>
  #{charts}</div>
  <section><article><small>02 &nbsp; RESOLUTION</small><h2>Where the pixels went</h2>
  <p>Counts show the number of frames at each scale. Temporal history stays at display resolution. Fewer raster pixels can reduce fine detail. Compare the two insets in the windmill view.</p>
  <p>A separate test delayed each update by 25 ms and drew only a clear. #{CGI.escapeHTML(pressure.first.delete_prefix("PASS "))}. This isolates slow updates with little graphics work.</p></article>
  #{table(["Frames","100%","83%","75%","67%","58%","50%"],quality)}</section>
  <section><article><small>03 &nbsp; STALLS</small><h2>Inside native frames</h2>
  <p>Largest counts the late intervals where each phase took the most wall time. #{active} of #{misses.size} late intervals had prior graphics work pending at the pre-swap check. Driver calls can stall during drawing, flush or swap.</p>
  <p>Markers are sampled with a zero timeout. These clocks show where a stall was observed. GPU execution can overlap several phases.</p></article>
  #{table(["Phase","p50 ms","p95","Largest"],split)}</section>
  <section><article><small>04 &nbsp; SHADOWS</small><h2>One check for the disk</h2>
  <p>Per tap checks every blocker coordinate and each filtered footprint. Disk tests a conservative margin once per receiver. We kept Per tap in the game because whole frames slowed with Disk. Both players matched shadow, mirror, HDR, available motion and output pixels over 150 frames, with identical audio.</p>
  <p>Each timing row uses 240 pairs. Camera and mirror use GPU completion waits at pass boundaries. Offscreen measures whole frames with one final wait. Paired Δ is the percentile of individual differences in milliseconds.</p></article>
  #{table(["ms","Per tap","Disk","Paired Δ"],filter)}</section>
  <section><article><small>05 &nbsp; VARIATION</small><h2>Changing the starting order</h2>
  <p>Two players alternated which drew first at each tick. The second round reversed the order. Each round covers five clips with six warm-up pairs and 24 measured pairs per clip. Rows show median times and median paired differences.</p></article>
  #{table(["ms","Per tap","Disk","Paired Δ"],rounds)}</section>
  <section><article><small>06 &nbsp; COLD START</small><h2>Every window run</h2>
  <p>First gives the initial frame in milliseconds. The other columns cover the remaining 899. The release tests ran on one machine with shared load. They exclude physical input and hardware audio output. The film plays at a fixed 30 fps.</p></article>
  #{table(["Order","First","Mean","p95","Late"],orders)}</section>
  <footer>Pulse &nbsp; / &nbsp; Tureal #{version} &nbsp; · &nbsp; Raw timings, frame details and tests are in the Reference folder.</footer>
HTML
write_study(out,version,"Pulse &nbsp; / &nbsp; Frame by frame",panels,measurements,zoom:true)
[summary,quality,split,filter,rounds,orders].flatten(1).each do |row|
  puts row.map { |n| n.is_a?(Float) ? format("%.3f", n) : n }.join(" ")
end
