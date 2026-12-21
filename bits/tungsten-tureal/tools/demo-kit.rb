#!/usr/bin/env ruby
# Assemble a local Mac demo from the checked, versioned release artifacts.
require "fileutils"
require "json"
require "open3"
require "digest"
require "tmpdir"

# A manually supplied build output takes precedence. Packaged apps and
# versioned recordings also remain available after a clean build.
def release_input(version, name)
  local = File.join("build", name)
  File.file?(local) ? local : File.join("releases", version, name)
end

def verify_movie(path, seconds, size, chapters = nil)
  data = JSON.parse(IO.popen(["ffprobe", "-v", "error", "-show_streams", "-show_chapters",
    "-of", "json", path], &:read))
  video, audio = data.fetch("streams")
  abort "Unexpected preview #{path}" unless video.values_at("width", "height") == size &&
    video.fetch("nb_frames").to_i == seconds*30 && video.fetch("duration").to_f == seconds &&
    audio.fetch("duration").to_f == seconds && audio.fetch("channels") == 2 &&
    (!chapters || data.fetch("chapters").size == chapters)
end

def archive_kit(stage, kit, archive)
  zip = File.join(stage, "kit.zip")
  system("ditto", "-c", "-k", "--keepParent", kit, zip, exception: true)
  File.rename(zip, archive)
  File.write("#{archive}.sha256", "#{Digest::SHA256.file(archive).hexdigest}  #{File.basename(archive)}\n")
  system("tools/save-release", archive, exception: true)
  puts "Wrote #{archive}"
end

def beacon(kit, reference, version)
  movie = File.join(kit, "Beacon.mp4")
  FileUtils.cp(release_input(version, "Beacon-#{version}.mp4"), movie)
  verify_movie(movie, 24, [1920, 1080])
  FileUtils.cp("demo/BEACON.txt", File.join(kit, "Start here.txt"))
  env = {"TUREAL_WINDOWED_CAPTURE" => nil, "TUREAL_ASSETS" => nil, "TUREAL_SHADER" => nil,
    "TUREAL_MATERIAL" => nil}
  system(env, File.join(kit, "Meridian.app/Contents/MacOS/meridian"), "--capture-beacon", reference, exception: true)
  FileUtils.rm(File.join(reference, "restored.png"))
  # The portable flight has different cuts. On Metal compare the image
  # above the captions, including both moving reference shots.
  if File.file?(File.join(reference, "reference-motion.png"))
    scenes = {30 => "crosslight", 142 => "uniform", 201 => "medium", 331 => "sheet",
      402 => "flutes", 485 => "reference-motion"}
    File.open(File.join(reference, "Preview.txt"), "w") do |file|
      scenes.each do |frame, name|
        score = frame_similarity(movie, frame, File.join(reference, "#{name}.png"), crop: "1920:940:0:0")
        file.puts "Frame #{frame} (#{name}) SSIM above captions #{score}"
      end
    end
  end
  game = File.join(kit, "Tidelight.app/Contents/MacOS/tidelight")
  Dir.mktmpdir("profile-", "build") do |dir|
    system(env.merge("TIDELIGHT_HOME" => File.expand_path(dir)), game,
      "--loom-editor", "--capture", File.join(reference, "editor.png"), exception: true)
  end
  section = File.read("ROADMAP.md")[/^## Beacon #{Regexp.escape(version)}\n(.*?)(?=^## |\z)/m, 1] or abort "Missing Beacon measurements"
  report = section.lines.reject { |line| line.start_with?("- [") }.join.strip
  {"frame-pacing.png" => "Host frame intervals and late frames across three laps",
    "close-up.png" => "Host and GPU intervals for all six close-up sections"}.each do |name, caption|
    chart = File.join("releases", version, "evidence", name)
    next unless File.file?(chart)
    FileUtils.cp(chart, kit)
    report << "\n\n![#{caption}](#{name})"
  end
  File.write(File.join(kit, "Measurements.md"), "# Beacon #{version} host and GPU pacing\n\n#{report}\n")
end

def constellation(kit, reference, version, study)
  movie = File.join(kit, "Constellation.mp4")
  FileUtils.cp(release_input(version, "Constellation-#{version}.mp4"), movie)
  verify_movie(movie, 18, [1920, 1080])
  system("ffmpeg", "-v", "error", "-xerror", "-i", movie, "-f", "null", "-", exception: true)
  FileUtils.cp("demo/CONSTELLATION.txt", File.join(kit, "Start here.txt"))
  FileUtils.cp("build/stars-476.png", File.join(kit, "Constellation.png"))
  FileUtils.cp("build/stars-panel.png", reference)
  FileUtils.cp("build/Constellation-#{version}-checks.txt", reference)
  FileUtils.cp(File.join(study, "summary.txt"), File.join(kit, "Measurements.txt"))
  %w[cost-0 cost-1 trial-1 trial-2 trial-3 trial-4 verify].each do |label|
    FileUtils.cp(File.join(study, "#{label}.log"), reference)
  end
  compare_shots(reference, movie, "stars", [74, 146, 222, 325, 476])
end

def chart_kit(kit, version, edition, chart)
  movie = File.join(kit, "#{edition}.mp4")
  FileUtils.cp(release_input(version, "#{edition}-#{version}.mp4"), movie)
  verify_movie(movie, 18, [1440, 900])
  system("ffmpeg", "-v", "error", "-xerror", "-i", movie, "-f", "null", "-", exception: true)
  FileUtils.cp("demo/#{edition.upcase}.txt", File.join(kit, "Start here.txt"))
  # Capture the cooked materials that ship in the archive.
  Dir.mktmpdir("fleet-player-", "build") do |player|
    env = {"TIDELIGHT_HOME" => File.expand_path(player), "TUREAL_ASSETS" => nil,
      "TUREAL_SHADER" => nil, "TUREAL_MATERIAL" => nil, "TUREAL_WINDOWED_CAPTURE" => nil}
    system(env, File.join(kit, "Tidelight.app/Contents/MacOS/tidelight"),
      "--#{edition.downcase}-editor", "--capture", File.join(kit, "Editor.png"), exception: true)
  end
  level = File.read(File.join(chart, "chart.isle"))
  rows = level.lines.grep(/^Q /).map(&:split)
  expected = {"Shipwright" => %w[208 72], "Flotilla" => %w[112], "Skylark" => %w[198 98], "Loom" => %w[198 98]}.fetch(edition)
  abort "Expected a portable fleet" unless level.start_with?("TIDELIGHT 14 ") && rows.map { |row| row[2] } == expected
  abort "Missing fleet solution" unless File.file?(File.join(chart, "solution.sav"))
  FileUtils.cp_r(chart, File.join(kit, edition))
  rows
end

def loom(kit, reference, version, chart, flight, visits)
  chart_kit(kit, version, "Loom", chart)
  app = File.join(kit, "Tidelight.app/Contents")
  source = File.join(app, "Resources/assets/shaders/Loom.glsl")
  FileUtils.cp(source, reference)
  baked = File.join(reference, "Baked.png")
  env = {"TUREAL_ASSETS" => nil, "TUREAL_WINDOWED_CAPTURE" => nil}
  system(env, File.join(app, "MacOS/tidelight"), "--bake-shader", source, "1024", "2.25", baked, exception: true)
  level = File.read(File.join(chart, "chart.isle"))
  key = level[/^M ([a-f0-9]{64}\.mat)$/, 1] or abort "Missing baked material"
  folder = File.join(chart, "library", key)
  abort "Unexpected shader in chart" unless Dir.children(folder).sort == %w[BaseColor.png name.txt]
  abort "Expected the live preview at 2.25 seconds" unless FileUtils.compare_file(File.join(folder, "BaseColor.png"), baked)
  abort "Missing flight" unless File.read(File.join(flight, "summary.txt")).include?("live frame 2160 ")
  abort "Missing launches" unless File.read(File.join(visits, "summary.txt")).include?("shortcut ")
  {"Flight" => flight, "Campaign loads" => visits}.each do |label, dir|
    target = File.join(reference, label)
    FileUtils.mkdir_p(target)
    FileUtils.cp(Dir[File.join(dir, "*.log")] + [File.join(dir, "summary.txt")], target)
  end
end

def skylark(kit, reference, version, chart, profile, flight, visits)
  chart_kit(kit, version, "Skylark", chart)
  target = File.join(reference, "Texture loads")
  FileUtils.mkdir_p(target)
  summary = File.read(File.join(profile, "summary.txt"))
  abort "Expected the Skylark texture benchmark" unless summary.include?("Triangles per model 18108 / 9054 / 4112\n")
  %w[summary.txt private-0.log shared-1.log shared-2.log private-3.log].each do |file|
    FileUtils.cp(File.join(profile, file), target)
  end
  timing = File.join(reference, "Flight")
  FileUtils.mkdir_p(timing)
  FileUtils.cp(File.join(flight, "summary.txt"), timing)
  labels = ["current"]
  labels << "prior" if File.read(File.join(flight, "summary.txt")).include?("prior all_frames ")
  labels.product((0..3).to_a).each do |label, trial|
    FileUtils.cp(File.join(flight, "#{label}-#{trial}.log"), timing)
  end
  campaign = File.join(reference, "Campaign loads")
  FileUtils.mkdir_p(campaign)
  FileUtils.cp(File.join(visits, "summary.txt"), campaign)
  %w[shortcut atlas].product(%w[shared private], (0..7).to_a).each do |route, mode, trial|
    FileUtils.cp(File.join(visits, "#{route}-#{mode}-#{trial}.log"), campaign)
  end
end

def fleet_kit(kit, reference, version, edition, chart, layouts, fleet, discovery = nil)
  rows = chart_kit(kit, version, edition, chart)
  if discovery
    timing = File.join(reference, "Discovery")
    FileUtils.mkdir_p(timing)
    %w[summary.txt trial-0.log trial-1.log trial-2.log].each { |file| FileUtils.cp(File.join(discovery, file), timing) }
    pairs = {"Subdivision" => layouts, "Flagship" => fleet}
  else
    generation = File.join(layouts, "generation.txt")
    abort "Wrong generated model" unless File.readlines(generation).include?("Model ID #{rows.first.last}\n")
    FileUtils.cp(generation, reference)
    pairs = {"Generated" => layouts, "Authored" => fleet}
  end
  pairs.each do |title, source|
    target = File.join(reference, title)
    FileUtils.mkdir_p(target)
    %w[summary.txt profile.log].each { |file| FileUtils.cp(File.join(source, file), target) }
    %w[full lod].product([4, 8, 16]).each do |mode, side|
      FileUtils.cp(File.join(source, "#{mode}-#{side}.png"), target)
    end
  end
end

def helm(kit, reference, version, history, layouts)
  FileUtils.cp("demo/HELM.txt", File.join(kit, "Start here.txt"))
  {"Helm" => [1280, 800], "Constellation" => [1920, 1080]}.each do |title, size|
    movie = File.join(kit, "#{title}.mp4")
    FileUtils.cp(release_input(version, "#{title}-#{version}.mp4"), movie)
    verify_movie(movie, 18, size)
    system("ffmpeg", "-v", "error", "-xerror", "-i", movie, "-f", "null", "-", exception: true)
  end
  timing = File.join(reference, "History")
  detail = File.join(reference, "Layouts")
  FileUtils.mkdir_p([timing, detail])
  %w[summary.txt trace.log].each { |file| FileUtils.cp(File.join(history, file), timing) }
  labels = ["current"]
  labels << "prior" if File.read(File.join(history, "summary.txt")).include?(" prior ")
  labels.product(%w[history_bench nudge_bench], (0..3).to_a).each do |label, test, trial|
    FileUtils.cp(File.join(history, "#{label}-#{test}-#{trial}.log"), timing)
  end
  %w[summary.txt profile.log].each { |file| FileUtils.cp(File.join(layouts, file), detail) }
  %w[full lod].product([4, 8, 16]).each do |mode, side|
    FileUtils.cp(File.join(layouts, "#{mode}-#{side}.png"), detail)
  end
end

def regatta(kit, reference, version, study, chart)
  movie = File.join(kit, "Regatta.mp4")
  FileUtils.cp(release_input(version, "Regatta-#{version}.mp4"), movie)
  verify_movie(movie, 18, [1440, 900])
  system("ffmpeg", "-v", "error", "-xerror", "-i", movie, "-f", "null", "-", exception: true)
  FileUtils.cp("demo/REGATTA.txt", File.join(kit, "Start here.txt"))
  FileUtils.cp("build/regatta-507.png", File.join(kit, "Regatta.png"))
  FileUtils.cp("build/Regatta-#{version}-checks.txt", reference)
  FileUtils.cp(File.join(study, "summary.txt"), File.join(kit, "Measurements.txt"))
  FileUtils.cp(File.join(study, "verify.log"), reference)
  3.times do |trial|
    %w[edits nudge-local nudge-scan].each do |sample|
      FileUtils.cp(File.join(study, "#{sample}-#{trial}.log"), reference)
    end
  end
  folder = File.join(kit, "Regatta")
  FileUtils.mkdir_p(folder)
  %w[chart.isle solution.sav].each { |file| FileUtils.cp(File.join(chart, file), folder) }
  compare_shots(reference, movie, "regatta", [62, 160, 265, 350, 507])
end

# Compare the actual encoded flight to independent captures.
def frame_similarity(movie, frame, shot, crop: nil)
  area = crop ? "crop=#{crop}," : ""
  filters = "[0:v]#{area}setpts=PTS-STARTPTS[clip];[1:v]#{area}format=yuv420p[ref];[clip][ref]ssim=shortest=1"
  log, status = Open3.capture2e("ffmpeg", "-hide_banner", "-nostats", "-ss", (frame / 30.0).to_s,
    "-i", movie, "-i", shot, "-lavfi", filters, "-frames:v", "1", "-f", "null", "-")
  score = log[/All:([0-9.]+)/, 1]
  abort "Check video frame #{frame} against #{shot}" unless status.success? && score && score.to_f >= 0.95
  score
end

def compare_shots(reference, movie, prefix, frames)
  File.open(File.join(reference, "Preview.txt"), "w") do |file|
    frames.each do |frame|
      shot = "build/#{prefix}-#{frame}.png"
      FileUtils.cp(shot, reference)
      score = frame_similarity(movie, frame, shot)
      file.puts "Frame #{frame} SSIM #{score}"
    end
  end
end

Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1] or abort "Missing version"
editions = %w[Profile Lighting Temporal Silk Clusters Scale Crossing Landfall Strata Wayfinder Headlands Sunlight Chartwork Passage Windward Breeze Lanterns Optics Focus Tides Breakers Sunbreak Pulse Stillwater Constellation Regatta Helm Flotilla Shipwright Skylark Loom Beacon]
studies = editions.select { |kind| ARGV.delete("--#{kind.downcase}") }
abort "Choose one study" if studies.size > 1
edition = studies.first || "Demo"
shots = ARGV.fetch(0, "build/meridian-shots")
name = "Tureal-#{version}"
movie = release_input(version, "#{name}.mp4")
archive = "build/#{name}-#{edition}-macOS.zip"

Dir.mkdir("build") unless Dir.exist?("build")
Dir.mktmpdir("demo-kit-", "build") do |stage|
  kit = File.join(stage, %w[Constellation Regatta Helm Flotilla Shipwright Skylark Loom Beacon].include?(edition) ? "#{name}-macOS" : name)
  reference = File.join(kit, "Reference")
  FileUtils.mkdir_p(reference)
  %w[Meridian Tidelight].each do |app|
    zip = "#{app}-#{version}-macOS.zip"
    path = release_input(version, zip)
    system("ditto", "-x", "-k", path, kit, exception: true)
    path = File.join(kit, "#{app}.app")
    system("codesign", "--verify", "--strict", "--deep", path, exception: true)
    info = File.join(path, "Contents/Info.plist")
    found = IO.popen(["plutil", "-extract", "CFBundleShortVersionString", "raw", info], &:read).strip
    abort "Expected #{app} #{version}, found #{found}" unless found == version
    build = IO.popen(["plutil", "-extract", "CFBundleVersion", "raw", info], &:read).strip
    abort "Stale #{app} build number #{build}" unless build == version.delete_prefix("0.")
  end
  shortcuts = {"Level editor" => ["Tidelight", "--editor"], "Lighting tour" => ["Tidelight", "--edits"],
    "Silver" => ["Meridian", "--silver"], "Rift" => ["Meridian", "--rift"],
    "Orrery" => ["Meridian", "--orrery"], "Eclipse" => ["Meridian", "--eclipse"]}
  # Each game study also includes the earlier tours.
  included = edition == "Demo" ? [] : editions.take(editions.index(edition) + 1)
  if edition == "Beacon"
    shortcuts["Profile Beacon"] = ["Meridian", "--benchmark-beacon"]
    shortcuts["Profile Close-Up"] = ["Meridian", "--benchmark-beacon --close-up"]
    shortcuts["Profile Sustained"] = ["Meridian", "--benchmark-beacon --sustain"]
    shortcuts["Profile Valley"] = ["Meridian", "--benchmark-valley"]
    shortcuts["Valley"] = ["Meridian", "--valley"]
    shortcuts.merge!("Beacon" => ["Meridian", "--beacon"], "Silk" => ["Meridian", "--silk"],
      "Constellation" => ["Meridian", "--constellation"], "Loom" => ["Tidelight", "--loom"],
      "Edit Loom" => ["Tidelight", "--loom-editor"], "Play Crown Inlet" => ["Tidelight", "--crown-inlet"])
  elsif %w[Flotilla Shipwright Skylark Loom].include?(edition)
    shortcuts[edition] = ["Tidelight", "--#{edition.downcase}"]
    shortcuts["Edit #{edition}"] = ["Tidelight", "--#{edition.downcase}-editor"]
    if %w[Skylark Loom].include?(edition)
      shortcuts["Play Crown Inlet"] = ["Tidelight", "--crown-inlet"]
      shortcuts["Play portable chart"] = ["Tidelight", "--play #{edition}/chart.isle"]
      shortcuts["Skylark"] = ["Tidelight", "--skylark"] if edition == "Loom"
    else
      shortcuts["Play #{edition}"] = ["Tidelight", "--play #{edition}/chart.isle"]
    end
    shortcuts["Helm"] = ["Tidelight", "--helm"]
    shortcuts["Constellation"] = ["Meridian", "--constellation"]
  elsif edition == "Helm"
    shortcuts["Helm"] = ["Tidelight", "--helm"]
    shortcuts["Edit Windward"] = ["Tidelight", "--regatta-editor"]
    shortcuts["Regatta"] = ["Tidelight", "--regatta"]
    shortcuts["Constellation"] = ["Meridian", "--constellation"]
  elsif edition == "Regatta"
    shortcuts["Regatta"] = ["Tidelight", "--regatta"]
    shortcuts["Edit Windward"] = ["Tidelight", "--regatta-editor"]
    shortcuts["Play Regatta"] = ["Tidelight", "--play Regatta/chart.isle"]
    shortcuts["Constellation"] = ["Meridian", "--constellation"]
  elsif edition == "Constellation"
    shortcuts["Constellation"] = ["Meridian", "--constellation"]
    shortcuts["Focus"] = ["Tidelight", "--focus"]
    shortcuts["Plant a meadow"] = ["Tidelight", "--garden"]
    shortcuts["Sail Windward"] = ["Tidelight", "--play Windward.isle"]
    FileUtils.cp("assets/levels/windward.isle", File.join(kit, "Windward.isle"))
  elsif included.include?("Silk")
    if included.include?("Stillwater")
      shortcuts["Sail the lagoon"] = ["Tidelight", "--lagoon"]
      shortcuts["Shape the water"] = ["Tidelight", "--water-editor"]
      FileUtils.cp("assets/levels/stillwater.isle", File.join(kit, "Stillwater.isle"))
    end
    if included.include?("Sunbreak")
      shortcuts["Sail the pass"] = ["Tidelight", "--high-pass"]
      shortcuts["Shape the sky"] = ["Tidelight", "--sky-editor"]
      FileUtils.cp("assets/levels/sunbreak.isle", File.join(kit, "Sunbreak.isle"))
    end
    if included.include?("Breakers")
      shortcuts["Sail the reef"] = ["Tidelight", "--outer-reef"]
      shortcuts["Shape the waves"] = ["Tidelight", "--breakers-editor"]
      FileUtils.cp("assets/levels/breakers.isle", File.join(kit, "Breakers.isle"))
    end
    if included.include?("Tides")
      shortcuts["Sail Saltglass"] = ["Tidelight", "--saltglass"]
      shortcuts["Edit the tides"] = ["Tidelight", "--tides-editor"]
      FileUtils.cp("assets/levels/saltglass.isle", File.join(kit, "Saltglass.isle"))
    end
    if included.include?("Optics")
      shortcuts["Edit the causeway"] = ["Tidelight", "--optics-editor"]
      shortcuts["Sail the causeway"] = ["Tidelight", "--play Causeway.isle"]
      FileUtils.cp("assets/levels/causeway.isle", File.join(kit, "Causeway.isle"))
    end
    if included.include?("Windward")
      shortcuts["Plant a meadow"] = ["Tidelight", "--garden"]
      shortcuts["Sail Windward"] = ["Tidelight", "--play Windward.isle"]
      FileUtils.cp("assets/levels/windward.isle", File.join(kit, "Windward.isle"))
    end
    if included.include?("Passage")
      shortcuts["Bell Shoal"] = ["Tidelight", "--bell"]
    end
    %w[Stillwater Pulse Sunbreak Breakers Tides Focus Optics Lanterns Breeze Windward Passage Chartwork Sunlight Headlands Wayfinder Strata Landfall Crossing].each do |tour|
      shortcuts[tour] = ["Tidelight", "--#{tour.downcase}"] if included.include?(tour)
    end
    if included.include?("Wayfinder")
      shortcuts["Glass Strait"] = ["Tidelight", "--play Strait.isle"]
      FileUtils.cp("assets/levels/strait.isle", File.join(kit,"Strait.isle"))
    end
    shortcuts["Silk"] = ["Meridian", "--silk"]
    shortcuts["Festival"] = ["Tidelight", "--play Festival.isle"]
    FileUtils.cp("demo/Festival.isle", kit)
  end
  shortcuts.each do |label, (app, flag)|
    shortcut = File.join(kit, "#{label}.command")
    File.write(shortcut, <<~SHELL)
      #!/bin/sh
      set -eu
      cd "$(dirname "$0")"
      exec ./#{app}.app/Contents/MacOS/#{app.downcase} #{flag}
    SHELL
    File.chmod(0o755, shortcut)
  end
  if edition == "Beacon"
    beacon(kit, reference, version)
    archive_kit(stage, kit, archive)
    next
  end
  if edition == "Loom"
    abort "Supply the exported chart, flight and launch benchmarks" unless ARGV.size == 3
    loom(kit, reference, version, *ARGV)
    archive_kit(stage, kit, archive)
    next
  end
  if edition == "Skylark"
    abort "Supply the exported chart, texture, flight and campaign benchmark directories" unless ARGV.size == 4
    skylark(kit, reference, version, *ARGV)
    archive_kit(stage, kit, archive)
    next
  end
  if %w[Flotilla Shipwright].include?(edition)
    if edition == "Flotilla"
      abort "Supply the exported chart, discovery, subdivision and flagship benchmark directories" unless ARGV.size == 4
      chart, discovery, layouts, fleet = ARGV
    else
      abort "Supply the exported chart, generated and authored benchmark directories" unless ARGV.size == 3
      chart, layouts, fleet = ARGV
    end
    fleet_kit(kit, reference, version, edition, chart, layouts, fleet, discovery)
    archive_kit(stage, kit, archive)
    next
  end
  if edition == "Helm"
    abort "Supply directories from tools/bench-history and tools/bench-layout" unless ARGV.size == 2
    helm(kit, reference, version, *ARGV)
    archive_kit(stage, kit, archive)
    next
  end
  if edition == "Regatta"
    study = ARGV.fetch(0) { abort "Supply the log directory from tools/bench-district" }
    chart = ARGV.fetch(1) { abort "Supply the exported chart directory from tests/regatta.w" }
    regatta(kit, reference, version, study, chart)
    archive_kit(stage, kit, archive)
    next
  end
  if edition == "Constellation"
    study = ARGV.fetch(0) { abort "Supply the log directory from tools/bench-indices" }
    constellation(kit, reference, version, study)
    archive_kit(stage, kit, archive)
    next
  end
  FileUtils.cp("build/#{name}.html", File.join(kit, "Compare.html")) if edition == "Demo"
  timings = "build/Rift-#{version}.html"
  if edition == "Profile" || (edition == "Demo" && File.file?(timings))
    FileUtils.cp(timings, File.join(kit, "Frame times.html"))
  end
  FileUtils.cp(File.join(shots, "baseline.png"), reference)
  FileUtils.cp(File.join(shots, "alpenglow.png"), reference)
  FileUtils.cp("build/Meridian-#{version}.glb", reference)
  tests = {"Profile" => %w[Edits Terrain Rift], "Demo" => %w[Edits Harbor Silver Rift Orrery]}.fetch(edition, [edition])
  tests.each do |test|
    FileUtils.cp("build/#{test}-#{version}-benchmark.txt", reference)
  end
  %w[first-pass profile pixels].each do |study|
    file = "build/Rift-#{version}-#{study}.txt"
    FileUtils.cp(file, reference) if edition == "Profile" || File.file?(file)
  end
  if included.include?("Lighting")
    FileUtils.cp("build/#{edition}-#{version}.html", File.join(kit, "#{edition}.html"))
    FileUtils.cp("build/#{edition}-#{version}-checks.txt", reference)
    FileUtils.cp(File.join(shots, %w[Silk Scale].include?(edition) ? "#{edition.downcase}-controls.png" : "roof-update.png"), reference)
  end
  if %w[Chartwork Passage Windward Breeze Lanterns Optics Focus Tides Breakers Sunbreak Pulse Stillwater].include?(edition)
    FileUtils.cp("build/#{edition}-#{version}-frames.txt", reference)
  end
  if edition == "Stillwater"
    FileUtils.cp("build/stillwater-editor.png", File.join(reference, "Water editor.png"))
    FileUtils.cp("build/stillwater-atlas.png", File.join(reference, "Lagoon.png"))
  end
  if edition == "Pulse"
    FileUtils.cp("build/pulse-editor.png", File.join(reference, "Frame timeline.png"))
  end
  if edition == "Sunbreak"
    FileUtils.cp("build/sunbreak-editor.png", File.join(reference, "Cloud editor.png"))
  end
  if edition == "Breakers"
    FileUtils.cp("build/breakers-editor.png", File.join(reference, "Wave editor.png"))
  end
  if edition == "Tides"
    FileUtils.cp("build/tide-calendar.png", File.join(reference, "Tide table.png"))
  end
  if edition == "Focus"
    FileUtils.cp("build/focus-editor.png", File.join(reference, "Camera inspector.png"))
    FileUtils.cp("build/focus-editor-history.png", File.join(reference, "History inspector.png"))
  end
  if edition == "Sunlight"
    %w[shading soft water fenced].each { |mode| FileUtils.cp("build/Sunlight-#{version}-#{mode}.txt", reference) }
    %w[contact raised].each { |test| FileUtils.cp("build/sun-#{test}.png", reference) }
  end
  if edition == "Headlands"
    FileUtils.cp("build/Headlands-#{version}-frames.txt", reference)
    FileUtils.cp("build/views-packed.png", File.join(reference, "Packed terrain.png"))
    FileUtils.cp("build/views-detail.png", File.join(reference, "Cell culling.png"))
  end
  if edition == "Wayfinder"
    %w[day sky].each { |preset| FileUtils.cp("build/Wayfinder-#{version}-#{preset}.txt", reference) }
    FileUtils.cp("build/chart-ready.png", File.join(reference, "Editor chart.png"))
  end
  if edition == "Strata"
    FileUtils.cp("build/Strata-#{version}-arrivals.txt", reference)
    FileUtils.cp("build/Strata-#{version}-cuts.txt", reference)
    FileUtils.cp("build/grid-0.png", File.join(reference, "Editor grid.png"))
  end
  if edition == "Landfall"
    FileUtils.cp("build/Landfall-#{version}-cuts.txt", reference)
    FileUtils.cp("build/Landfall-#{version}-arrivals.txt", reference)
    FileUtils.cp("build/residency-profile.png", File.join(reference, "Editor detail.png"))
    FileUtils.cp("build/landfall-450.png", File.join(reference, "Return west.png"))
  end
  if edition == "Crossing"
    FileUtils.cp(File.join(shots, "scale-controls.png"), reference)
    FileUtils.cp("build/crossing-controls-270.png", File.join(reference, "Moving grid.png"))
    FileUtils.cp("build/crossing-controls-498.png", File.join(reference, "Harbor lights.png"))
  end
  if edition == "Scale"
    FileUtils.cp("build/render-scale-panel.png", reference)
    FileUtils.cp("build/Scale-#{version}-window.txt", reference)
  end
  if edition == "Clusters"
    %w[individual-controls eclipse-controls clusters vectors].each do |name|
      FileUtils.cp(File.join(shots, "#{name}.png"), reference)
    end
  end
  if edition == "Temporal"
    FileUtils.cp("build/Postcard-#{version}.png", File.join(reference, "Night Market.png"))
    FileUtils.cp(File.join(shots, "eclipse-controls.png"), reference)
  end
  if edition != "Demo"
    film = included.include?("Scale") ? "Scale" : {"Profile" => "Rift", "Silk" => "Silk"}.fetch(edition, "Orrery")
    duration = %w[Silk Scale].include?(film) ? 18 : 30
    clips = [[film, duration, [1920, 1080]], ["Edits", 18, [1440, 900]]]
    clips << [edition, {"Stillwater" => 24, "Pulse" => 24, "Sunbreak" => 24, "Breakers" => 24, "Tides" => 30, "Passage" => 40, "Windward" => 24}.fetch(edition, 18), [1440, 900]] if included.include?("Crossing")
    clips.each do |clip, seconds, size|
      path = File.join(kit, "#{clip}.mp4")
      FileUtils.cp(release_input(version, "#{clip}-#{version}.mp4"), path)
      verify_movie(path, seconds, size)
    end
    FileUtils.cp(File.join(shots, "rift-controls.png"), reference)
    controls = File.read("demo/START.txt")[/^PLAY ON MAC.*?(?=^REFERENCE FILES)/m]
    abort "Missing Mac instructions" unless controls
    File.write(File.join(kit, "START.txt"), File.read("demo/#{edition.upcase}.txt") + "\n" + controls)
  else
    FileUtils.cp("demo/START.txt", kit)
    preview = File.join(kit, "Watch.mp4")
    system("ffmpeg", "-v", "error", "-xerror", "-i", movie, "-map", "0:v", "-map", "0:a",
      "-map_chapters", "0", "-vf", "scale=960:540:flags=lanczos", "-c:v", "libx264", "-crf", "22",
      "-threads", "5", "-preset", "veryfast", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "160k",
      "-movflags", "+faststart", preview, exception: true)
    verify_movie(preview, 175, [960, 540], 37)
  end
  archive_kit(stage, kit, archive)
end
