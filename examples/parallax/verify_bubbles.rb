# Canonical order eliminates dependence on Metal's thread scheduling. An
# attachment site can produce at most one new pocket per solver tick.
require "digest"

def lifetimes(name)
  raw = File.binread(".build/#{name}.raw")
  raise "partial bubble record" unless raw.size % 96 == 0
  raw.unpack("e*").each_slice(24).sort_by { |e| e.values_at(3, 6, 0) }
end

path = ".build/lifetimes.bin"
if ARGV.any?
  canonical = File.binread(path).unpack("e*").each_slice(24).to_a
  ARGV.each do |name|
    # End ticks of the last video frames, inclusive.
    stop = {"print"=>8994, "seal"=>8394, "study"=>8158, "return"=>8189,"cascade"=>8723,"prefix"=>8994, "cold"=>0}.fetch(name)
    observed = lifetimes(name)
    raise "different #{name} bubble histories" unless observed == canonical.take_while { |e| e[3] <= stop }
    puts "#{name} matched all #{observed.length} completed bubble histories"
  end
  exit
end

rows = lifetimes("inspect")
raise "missing lifetimes" if rows.empty?
raise "duplicate bubble" unless rows.uniq { |e| e.values_at(6,0) }.size == rows.size
rows.each do |e|
  birth, detach, cap, last = e
  raise "invalid event" unless e.all?(&:finite?) && birth.between?(6301,detach) && detach<=last &&
    last<=8994 && e[11]>0 && e[15]>=e[11] && e[6].between?(0,26879) && e[7]>=0
  if e[16]>0
    raise "invalid vent" unless cap.between?(detach,last) && e[17..19].all?(&:positive?) &&
      (e[20..22].sum { |v| v*v }-1).abs<1e-5 && e[23]>=0
  else
    raise "spurious burst" unless [cap,e[16],e[17],e[18],e[19],e[23]].all?(&:zero?)
  end
end
measurements = File.readlines(".build/stills.log").grep(/^heat [0-9]/)
raise "missing thermal samples" unless measurements.size==31
flash = File.readlines(".build/stills.log").grep(/^wall /).to_h { |l| [l.split[1],l.split[2].to_f] }
measurements.each do |line|
  _, frame, *vals = line.split
  tick = frame.to_i * 6
  completed = rows.take_while { |e| e[3] <= tick }
  vents = completed.select { |e| e[16]>0 }
  totals = [rows.count { |e| e[0]<=tick }, rows.count { |e| e[1]<=tick }, completed.size-vents.size, vents.size]
  raise "count mismatch on frame #{frame}" unless totals == vals[8..11].map(&:to_f)
  raise "vent mass mismatch on frame #{frame}" unless (vents.sum { |e| e[16] } + flash.fetch(frame) - vals[6].to_f).abs < 0.1
end
File.binwrite(path,rows.flatten.pack("e*"))
puts "SHA256 #{Digest::SHA256.file(path).hexdigest}"
puts "#{rows.size} unique bubbles. Counts and vented mass matched all #{measurements.size} solver snapshots."
vents = rows.select { |e| e[16]>0 }
puts "#{vents.size} surface vents, #{rows.size-vents.size} collapses, #{vents.count { |e| e[23]>0 }} focused jets."
puts "#{vents.count { |e| e[2]<e[3] }} caps drained across multiple ticks."
puts "Peak radius range %.4f to %.4f mm." % rows.map { |e| e[15]*1000 }.minmax
puts "First birth tick %.0f, last termination tick %.0f." % [rows.map(&:first).min,rows.last[3]]
