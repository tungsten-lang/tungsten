require "cgi"
require_relative "study"

def table(headings, rows)
  labels = headings.map { |label| "<th>#{label}</th>" }.join
  body = rows.map do |row|
    cells = row.map { |v| "<td>#{v.is_a?(Float) ? format('%.2f', v) : v}</td>" }.join
    "<tr>#{cells}</tr>"
  end.join
  "<table><thead><tr>#{labels}</tr></thead><tbody>#{body}</tbody></table>"
end

def percentile(data, p = 0.5)
  data.sort[(p * data.size).ceil - 1]
end

def summarize(summary, heading, rows)
  summary << "" << heading.join("  ")
  rows.each { |row| summary << row.map { |x| x.is_a?(Float) ? format("%.3f", x) : x }.join("  ") }
  table(heading, rows)
end

# Recompute the two RMS scores from per-frame squared residuals. Motion
# measures the residual of the frame difference, excluding each cut.
def rms(sum, n)
  Math.sqrt(sum.fdiv(n * 1440 * 900 * 3))
end

def focus_quality(study, raw, summary, fixed: false)
  quality = File.readlines(study, chomp: true)
  abort "Incomplete quality study" unless quality.last == "PASS 48 spatial references, #{fixed ? 144 : 288} temporally resolved images"
  raw << "Color and motion against a 5 by 5 reference at 1440 x 900"
  raw << "Frame view percent mode frame_index color_squared_error motion_squared_error"
  raw << (fixed ? "Fixed camera. Modes 1, 2 and 3 use selective, weighted and aligned weighted history." :
    "Moving camera. Modes 1, 2 and 3 use cutoff, selective and weighted history.")
  raw.concat(quality)
  totals = Array.new(3) { [0,0] }
  scores = %w[Mill Pennant Harbor].product(fixed ? [100] : [100,67]).map do |view, percent|
    sums = [1,2,3].map do |mode|
      rows = quality.grep(/^Frame #{view} #{percent} #{mode} /)
      abort "Frame count" unless rows.size == 16
      rows.each_with_index.map do |line, i|
        index, color, motion = line.split.drop(4).map { |s| Integer(s) }
        abort "Frame sequence" unless index == i && color.positive? && (i.zero? ? motion.zero? : motion.positive?)
        [color, motion]
      end.transpose.map(&:sum)
    end
    if percent == 67
      abort "Scaler changed" unless sums.uniq.size == 1
    else
      sums.each_with_index { |pair, k| pair.each_with_index { |n, j| totals[k][j] += n } }
    end
    ["#{view} #{percent}%", *sums.transpose.flat_map.with_index { |pair, j| pair.map { |n| rms(n, 16 - j) } }]
  end
  scores.unshift(["Native total", *totals.transpose.flat_map.with_index { |pair, j| pair.map { |n| rms(n, 3 * (16 - j)) } }])
  summarize(summary, ["View", "RGB 1", "RGB 2", "RGB 3", "Δ 1", "Δ 2", "Δ 3"], scores)
end

def focus_panels
  [
    ["Sails", "build/focus-73", "The brackets follow the windmill hub. The left window shows a single jittered sample. The right uses the same area after temporal reconstruction."],
    ["Pennant", "build/focus-238", "On the left, coral marks fresh pixels, blue marks low reuse and mint marks high reuse. R toggles this display. Pause the tour with Space and drag over the grass or water to move both windows."],
    ["Harbor", "build/focus-422", "Roof tiles are thinner than one display pixel in the wide shot. The meter counts triangles that can skip the coverage tests."],
    ["Editor", "build/focus-editor-history", "The same overlay in the live chart editor at 67% scale. With Enhanced and Temporal AA enabled, press F3 and then Shift U."],
    ["Cutoff", "build/history-1440-Harbor-100-1-15", "Depth cutoff, frame 16. Turn on 2.5× detail and switch between the last four tabs. Watch the roof and fine flowers near the landing."],
    ["Surface", "build/history-1440-Harbor-100-2-15", "Surface history at the same instant. Near a depth change, the filter can recover the history of the visible surface from individual neighbors."],
    ["Weighted", "build/history-1440-Harbor-100-3-15", "Each nearby history sample must pass a depth check. The filter then limits the result using the current pixel and its four nearest neighbors."],
    ["Reference", "build/history-1440-Harbor-100-0-15", "The camera integrates 25 spatial samples with time held still. This expensive reference is used for scoring only."]
  ]
end

def focus_motion(quality_table)
  <<~HTML
    <section><article><small>01 &nbsp; / &nbsp; MOTION</small><h2>At a moving edge</h2>
    <p>1 uses a depth cutoff, 2 uses selective surface recovery and 3 uses the weighted filter. Lower is better. RGB measures color error against 25 samples per pixel. Δ measures error in the change from one frame to the next. Both use root mean square error on a 0–255 scale.</p>
    <p>Each shot has 16 matched frames after ten warmups. Native total pools the 100% shots. At 67% all three modes use the existing upscaler.</p></article>#{quality_table}</section>
  HTML
end
