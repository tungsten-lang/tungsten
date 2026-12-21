#!/usr/bin/env ruby
# Time released app binaries serially, in balanced order across two sets.
# Pass extracted Meridian.app directories, older release first.
require "fileutils"

abort "Usage: ruby tools/benchmark-rift.rb OLD.app NEW.app" unless ARGV.length == 2
players = ARGV.map do |app|
  path = File.expand_path("Contents/MacOS/meridian", app)
  version = File.read(File.join(app, "Contents/Info.plist"))[%r{<key>CFBundleShortVersionString</key>\s*<string>([\d.]+)</string>}, 1]
  abort "Invalid Meridian application #{app}" unless version && File.executable?(path)
  [version, path]
end
Dir.chdir(File.expand_path("..", __dir__))
version = File.read("Bitfile")[/^version "([\d.]+)"/, 1]
abort "Pass the previous and current releases" unless players.last.first == version &&
  (players.first.first.split(".").map(&:to_i) <=> version.split(".").map(&:to_i)) == -1
FileUtils.mkdir_p("build")
%w[first-pass benchmark].each_with_index do |suffix, set|
  log = "build/Rift-#{version}-#{suffix}.txt"
  File.open("#{log}.partial", "w") do |io|
    3.times do |i|
      order = (set+i).even? ? players : players.reverse
      order.each do |v, binary|
        puts "#{suffix} run #{i+1} / #{v}"
        io.puts "Run #{i+1} / #{v}"
        io.flush
        system(binary, "--benchmark-rift", out: io, err: io, exception: true)
      end
    end
  end
  File.rename("#{log}.partial", log)
end
