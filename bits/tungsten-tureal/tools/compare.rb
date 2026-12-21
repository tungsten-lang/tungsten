#!/usr/bin/env ruby
# Assemble a portable, script-free comparison of fixed-camera renders.
require "base64"
require "erb"
require "fileutils"

Dir.chdir(File.expand_path("..", __dir__))
hall = ARGV.fetch(0, "build/meridian-shots")
output = ARGV.fetch(1, "build/Tureal.html")
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1]

def frame(dir, name, size)
  data = File.binread(File.join(dir, "#{name}.png"))
  abort "Unexpected frame #{name}" unless data.start_with?("\x89PNG\r\n\x1a\n".b) && data[16, 8].unpack("NN") == size
  "data:image/png;base64,#{Base64.strict_encode64(data)}"
end

def check_silver(hall)
  read = ->(name) { File.binread(File.join(hall, "#{name}.png")) }
  base = read.call("silver")
  %w[restored reused].each do |state|
    abort "Silver #{state} differs" unless base == read.call("silver-#{state}")
  end
  abort "Rear light visible to camera" unless read.call("silver-sky") == read.call("silver-control")
  %w[sky dark satin floor].each do |variant|
    abort "No change in silver-#{variant}" if base == read.call("silver-#{variant}")
  end
end

scenes = [
  ["Gallery", "Meridian", "00.00 s", hall, [1920, 1080], "four", "Four bounces", [
    ["one", "One bounce", "Watch the inside of the lower loop and the shaded walls behind the columns. The first pass sends light from the walls to the room. Further passes let the lit surfaces illuminate one another."],
    ["two", "Two bounces", "Compare the underside of the knot and the colored edges of the arches. The camera, lights, probe grid and exposure are fixed."],
    ["none", "Direct light only", "Two white spotlights face the colored walls. Watch the porcelain pick up warm light on the left and cool light on the right. The overhead light stays fixed."]
  ]],
  ["Courtyard", "Meridian", "03.80 s", hall, [1920, 1080], "baseline", "Full render", [
    ["normals", "Surface normals", "The colors show which way each surface faces. Follow the grooves around the pillars and the edges of the rings."],
    ["direct", "Indirect light off", "Look into the shade below the leaves and along the stone steps. The same surface grid supplies light to the pool’s mirrored view."],
    ["plain", "Plain materials", "Compare the plinth and columns. The surface maps come from Poly Haven’s Rocky Terrain 02 material."],
    ["matte", "Reflection off", "Watch the strip of water below the lamps. The mirrored camera renders at half resolution."],
    ["clear", "Sun shafts off", "Look between the branches and the columns. Sunlight scatters through the haze where the leaves let it through."],
    ["unshadowed", "Shadows off", "Inspect the bases of the columns. This also disables the shafts that sample the sun shadow map."],
    ["unbloomed", "Bloom off", "Look along the brass rings. The glow from the hottest highlights spreads across nearby edges."]
  ]],
  ["After dark", "Meridian", "26.00 s", hall, [1920, 1080], "local", "Local shadows on", [
    ["direct-night", "Indirect light off", "Compare the colored light around the bases of the columns. The lamps and the rotating mechanism still cast direct shadows."],
    ["without-local", "Local shadows off", "Look at the columns behind the rings. All eleven lights stay on as the rotating mechanism casts shadows across the courtyard."]
  ]],
  ["Night Market", "Tidelight", "01.75 s", "build", [1440, 900], "harbor-40", "40 harbor lights", [
    ["harbor-direct", "Indirect light off", "Look at the stall awnings, planks and nearby tree trunks. The market has the same 40 stationary lights on both sides."],
    ["harbor-0", "No stationary lights", "Watch the colored pools on the quay. The beacons still sweep the water and the lamp fixtures stay in place."],
    ["harbor-256", "256 stationary lights", "The stress test adds 216 lights to the same chart. The engine reduces shadow faces from 128 to 64 pixels to fit them all."]
  ]]
]
%w[baseline local gallery].zip(%w[restored local-restored gallery-restored]).each do |original, restored|
  abort "Failed to restore #{original}" unless File.binread("#{hall}/#{original}.png") == File.binread("#{hall}/#{restored}.png")
end

# Optional editor study. Accept only numeric counters from the verified
# render log. The labels and image paths come from this fixed sequence.
if ARGV[2]
  report = File.read(ARGV[2])
  abort "Incomplete editor run" unless report.include?("PASS cold, local, warm and forced renders")
  steps = { 0 => "Original square", 90 => "Raised square", 165 => "New windmill", 240 => "Moved windmill",
    315 => "Grove", 390 => "Pond", 465 => "Undo" }
  stats = {}
  steps.each_key do |index|
    match = report.match(/^Frame #{index}, (\d+) faces, (\d+) shadow triangles, (\d+) draws, (\d+) voxels on (\d+) layers(?:, (\d+) of (\d+) paths)?$/)
    abort "Missing counters for frame #{index}" unless match
    stats[index] = match.captures.compact.map { |n| n.reverse.scan(/.{1,3}/).join(",").reverse }
    local = File.binread("build/study-#{index}.png")
    abort "Lighting mismatch at #{index}" unless local == File.binread("build/study-full-#{index}.png")
  end
  abort "Undo mismatch" unless File.binread("build/study-0.png") == File.binread("build/study-465.png")
  variants = steps.to_a[1...-1].map do |index, label|
    faces, triangles, draws, voxels, layers, changed, total = stats.fetch(index)
    paths = changed ? "The renderer refreshed #{changed} of #{total} light paths. " : ""
    detail = "This step redrew #{faces} of #{stats[0][0]} lamp faces and #{voxels} of #{stats[0][3]} surface " \
      "voxels on #{layers} layers. It submitted #{triangles} shadow triangles in #{draws} calls. " \
      "#{paths}The image matched a full rebuild. A always shows the original square."
    ["study-#{index}", label, detail]
  end
  scenes.insert(-2, ["Editing", "Tidelight", "Night Market", "build", [1440, 900], "study-0", steps.fetch(0), variants])
end

check_silver(hall)
scenes.unshift(["Silver", "Meridian", "00.00 s", hall, [1920, 1080], "silver", "Polished silver", [
  ["silver-sky", "Sky only", "The same sculpture with the room capture switched off. Look for the bright ceiling strips, cyan windows and gold arches reflected in the curved metal."],
  ["silver-satin", "Satin finish", "Only the silver roughness changes, from 0.082 to 0.49. The broad reflections soften while the gold trim stays polished."],
  ["silver-dark", "Rear light off", "Watch the orange arcs on the knot. Three moving rings are behind the camera. Hiding them with room reflections off produces an identical image."],
  ["silver-floor", "Floor mirror off", "Compare the black stone floor. A separate mirrored camera catches the columns while the sculpture still reflects the room."]
]])
scenes.insert(1, ["Rings", "Meridian", "13.50 s", hall, [1920, 1080], "rings", "Room capture", [
  ["rings-sky", "Sky only", "This capture looks out from the solar core. The turning brass rings sample the surrounding trees and masonry. Both images keep the water mirror active."]
]])
%w[alpenglow eclipse orrery detail objects rift temporal four].each do |name|
  abort "Failed to restore #{name}" unless FileUtils.compare_file("#{hall}/#{name}.png", "#{hall}/#{name}-restored.png")
end
abort "Path cache changed Eclipse" unless FileUtils.compare_file("#{hall}/eclipse.png", "#{hall}/retrace.png")
scenes.unshift(
  ["Alpenglow", "Meridian", "06.00 s", hall, [1920, 1080], "alpenglow", "Open valley", [
    ["mist-off", "Mist off", "Follow the sunbeams across the left arches. The renderer samples the sun shadow map along each camera ray. Mountains block the light, while the low mist scatters it. Both frames keep the same trees, exposure and sun angle."],
    ["no-contacts", "Contact shading off", "At 3×, look under the bridge ledges and around the bases of the trees. The renderer reconstructs positions from camera depth and samples a 1.65 metre neighborhood. Temporal AA combines the rotated samples."],
    ["rift", "Midday", "Compare the branch silhouettes and the direction of the shadows. The midday preset uses the original simpler tree crowns. Both scenes group the active forest into one instanced draw for each camera and the sun."]
  ]],
  ["Eclipse", "Meridian", "01.00 s", hall, [1920, 1080], "eclipse", "Reactive AA", [
    ["reactive", "Transparency mask", "Gold marks pixels where the luminous rings changed the scene color. The filter reduces their reliance on past frames. Watch the mask disappear where the planet blocks the far side of each orbit."],
    ["unmasked", "Mask off", "Both versions follow the same nine frames of motion. Switch between A and B at 3× detail to inspect the narrow arcs over the planet. The planet has its own velocity. The blended light moves independently."],
    ["bare", "Rings hidden", "The discs sit in two inclined orbital planes. Hiding them reveals the atmospheric rim and the blue bands on the planet. The sky changes with time. The cached ray hits produced the same pixels here as fresh tracing."]
  ]],
  ["Orrery", "Meridian", "00.00 s", hall, [1920, 1080], "orrery", "Open sky", [
    ["short", "Short rays", "Watch the marble between the orange and blue windows. A traces 64 directions per probe up to 48 voxels, samples unobstructed sky and tests visibility during interpolation. B uses 32 directions, a 16-voxel range and no sky. Both use two diffuse bounces."],
    ["closed", "Roof closed", "A shutter above the camera blocks the opening. The sun and the sky both respond. Light still reaches the columns from the colored glass on either side. Look for its reflection in the metal too."]
  ]],
  ["Clusters", "Meridian", "14.50 s", hall, [1920, 1080], "detail", "Streamed", [
    ["clusters", "Cluster colors", "Each color identifies one independently drawable piece of the braided orbit. The renderer selects at most 383 of 1,023 pages, including parents held in reserve until both children are ready."],
    ["root", "Coarse mesh", "Look for fluting and enamel along the twisted gold tubes. B uses a single 3,680-triangle mesh. The original surface contains 196,608 triangles. The surrounding dial is a separate object."]
  ]],
  ["Motion", "Meridian", "02.00 s", hall, [1920, 1080], "objects", "Object motion", [
    ["vectors", "Motion vectors", "Hue shows the direction of motion and brightness shows speed. The overlay isolates moving geometry. Static surfaces use camera reprojection. The gold dial, the small planets and the orbit all move independently."],
    ["camera-only", "Camera only", "Both images use the same nine moving frames and the same camera. B ignores object motion. Switch between A only and B only at 3× detail to compare fine edges on the dial and the planet’s bands."]
  ]],
  ["Rift", "Meridian", "06.00 s", hall, [1920, 1080], "rift", "Streamed", [
    ["rift-root", "Coarse terrain", "Compare the mountain silhouettes and river banks. The coarse view uses one terrain page. The full surface represents 8,388,608 triangles on disk. Tureal keeps up to 321 of its 5,461 pages resident."],
    ["rift-pages", "Page colors", "Each outlined patch is one mesh page. The color changes with the level of detail. Small patches carry the finest geometry. The bridge is a separate mesh."]
  ]],
  ["Edges", "Meridian", "10.50 s", hall, [1920, 1080], "temporal", "Temporal AA", [
    ["spatial", "Spatial AA", "Use 3× detail to inspect the thin rails and diagonal stone ledges. A accumulates nine samples with a fixed camera. B uses only the current frame. The film repeats one camera move to show the effect in motion."]
  ]]
)
viewer = ERB.new(DATA.read, trim_mode: "-")
File.binwrite(output, viewer.result_with_hash(version: version, scenes: scenes))
puts "Wrote #{scenes.size} scenes and #{scenes.sum { |s| s.last.size }} comparisons to #{output}"

__END__
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
<title>Tureal · Render study</title>
<style>
* {box-sizing:border-box}
body {margin:0; background:#091316; color:#fff5df; font:15px/1.5 system-ui,sans-serif; --gold:#ffd18c; --dim:#9cb8b9; --line:#2b4044}
main {max-width:1850px; padding:0 clamp(16px,3vw,64px); margin:auto}
header,footer,nav,.modes,.brand,.stamp {display:flex; align-items:center; gap:18px}
header {justify-content:space-between; border-bottom:1px solid var(--line); margin-bottom:4vh}
.brand {font-weight:600; letter-spacing:.28em; gap:12px}
svg {color:var(--gold)}
small,.stamp,legend,.badge,footer {font:12px/1.5 ui-monospace,Menlo,monospace; text-transform:uppercase; letter-spacing:.09em; color:var(--dim)}
fieldset {min-width:0; border:none; margin:0; padding:0}
label {display:flex; align-items:center; gap:10px; cursor:pointer; color:#b3c8c9; position:relative}
input {position:absolute; width:1px; height:1px; opacity:0}
label:has(:focus-visible) {outline:2px solid #7be5ef; outline-offset:3px}
label:hover,label:has(:checked) {color:var(--gold)}
nav label {padding:24px 3px; border-bottom:2px solid transparent}
nav label:has(:checked) {border-color:currentColor}
nav small {color:inherit}
section {display:none; grid-template-columns:minmax(0,1fr) clamp(248px,22vw,340px); gap:3vw; align-items:start}
.stage {width:100%; max-width:calc(137vh - 160px); margin:auto}
figure {position:relative; margin:0; background:#020707; overflow:hidden}
img {display:block; width:100%; height:auto}
img.alt {position:absolute; inset:0}
.alt,.note {display:none}
.badge {position:absolute; z-index:1; bottom:14px; left:14px; padding:5px 11px; background:#051015e6; color:white}
.stage:has(.zoom:checked) img {transform:scale(3)}
.detail {justify-content:center; margin-top:12px; font-size:14px}
.detail:before {content:"+"; border:1px solid; width:15px; line-height:15px; text-align:center}
.detail:has(:checked):before {content:"−"}
.badge.alt {left:auto; right:14px}
section:has([value="split"]:checked) img.alt {clip-path:inset(0 0 0 50%)}
section:has([value="split"]:checked) figure::after {position:absolute; content:""; top:0; bottom:0; left:50%; border-left:1px solid var(--gold)}
section:has([value="b"]:checked) .badge.base {display:none}
.modes {justify-content:center; gap:0; margin:18px 0 0}
.modes label {font-size:14px; padding:8px 21px; border:1px solid var(--line); justify-content:center}
.modes label:has(:checked) {background:var(--gold); color:#132023; border-color:var(--gold)}
.stamp {justify-content:space-between; color:var(--gold)}
h1 {margin:8px 0 6px; font:normal clamp(34px,3.2vw,52px)/1.1 Georgia,serif; letter-spacing:-.035em}
legend {padding:0; margin-bottom:8px}
.choices {margin-top:26px}
.choices label {padding:9px 4px; border-top:1px solid var(--line)}
.choices label::before {content:""; width:9px; height:9px; border:1px solid currentColor; transform:rotate(45deg); margin:0 5px}
.choices label:has(:checked)::before {background:currentColor}
p {color:#b6cdcd; line-height:1.6; margin:18px 0}
footer {margin:4vh 0 20px; padding-top:14px; border-top:1px solid var(--line); justify-content:space-between; flex-wrap:wrap}
<% scenes.each_with_index do |scene, i| -%>
main:has(#scene<%= i %>:checked) #view<%= i %> {display:grid}
<% scene.last.each_index do |j| -%>
section:has(#pass<%= i %>-<%= j %>:checked) .note.variant<%= j %>,
section:has(#pass<%= i %>-<%= j %>:checked):not(:has([value="a"]:checked)) .alt.variant<%= j %> {display:block}
<% end -%>
<% end -%>
@media(max-width:1850px) {
  nav small {display:none}
  nav {gap:12px}
  nav label {font-size:14px}
}
@media(max-width:1430px) {
  header {flex-wrap:wrap; padding-top:16px; gap:6px; margin-bottom:18px}
  nav {order:3; width:100%; justify-content:space-between; flex-wrap:wrap; gap:0 10px}
  nav label {padding:14px 0; font-size:14px}
  section {grid-template-columns:1fr}
  .stage {max-width:none}
  .choices {display:flex; flex-wrap:wrap; gap:0 18px; margin-top:14px}
  .choices label {border:0; padding:6px 0; font-size:14px}
  .badge {font-size:10px; letter-spacing:0; bottom:5px; left:5px; padding:3px 5px}
  .badge.alt {right:5px}
  .modes label {padding:8px 14px}
  nav small {display:none}
  footer {gap:6px}
}
@media(max-width:1000px) {
  nav {display:grid; grid-template-columns:1fr 1fr}
  nav label {padding:8px 0}
  nav small {display:inline}
}
</style>
<main>
<header>
  <div class="brand">
    <svg width="34" height="34" viewBox="0 0 40 40" fill="none" stroke="currentColor" aria-hidden="true">
      <circle cx="20" cy="20" r="15"/><ellipse cx="20" cy="20" rx="8" ry="19" transform="rotate(36 20 20)"/>
      <path d="M0 20h40M20 0v40"/><circle cx="20" cy="20" r="4" fill="currentColor"/>
    </svg>TUREAL
  </div>
  <nav aria-label="Scene">
  <% scenes.each_with_index do |scene, i| -%>
    <label><input type="radio" name="scene" id="scene<%= i %>" <%= "checked" if i.zero? %>><small><%= "%02d" % (i+1) %></small><%= scene.first %></label>
  <% end -%>
  </nav>
  <small>Render study</small>
</header>
<% scenes.each_with_index do |(title, game, time, dir, size, base, caption, variants), i| -%>
<section id="view<%= i %>" aria-label="<%= title %>">
  <div class="stage">
    <figure>
      <img alt="<%= title %> · <%= caption %>" src="<%= frame(dir, base, size) %>">
      <div class="badge base">A · <%= caption %></div>
      <% variants.each_with_index do |(file, label), j| -%>
      <img class="alt variant<%= j %>" alt="<%= title %> · <%= label %>" src="<%= frame(dir, file, size) %>">
      <div class="badge alt variant<%= j %>">B · <%= label %></div>
      <% end -%>
    </figure>
    <fieldset class="modes" aria-label="Comparison layout">
      <% {"a"=>"A only", "split"=>"Split view", "b"=>"B only"}.each do |value, label| -%>
      <label><input type="radio" name="layout<%= i %>" value="<%= value %>" <%= "checked" if value=="split" %>><%= label %></label>
      <% end -%>
    </fieldset>
    <label class="detail"><input type="checkbox" class="zoom">3× detail</label>
  </div>
  <aside>
    <div class="stamp"><%= game %><span><%= time %></span></div>
    <h1><%= title %></h1>
    <small><%= size.join(" × ") %> · fixed camera</small>
    <fieldset class="choices">
      <legend>Compare <%= caption.downcase %> with</legend>
      <% variants.each_with_index do |(_, label), j| -%>
      <label><input type="radio" name="pass<%= i %>" id="pass<%= i %>-<%= j %>" <%= "checked" if j.zero? %>><%= label %></label>
      <% end -%>
    </fieldset>
    <% variants.each_with_index do |(_, _, detail), j| -%>
    <p class="note variant<%= j %>"><%= detail %></p>
    <% end -%>
  </aside>
</section>
<% end -%>
<footer><span>Tureal <%= version %> · Tungsten</span><span>Both views use native Tureal captures</span></footer>
</main>
</html>
