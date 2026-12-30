# Verify independent PCM reads, along with synthesis coverage and timing.
data = File.binread(".build/lifetimes.bin").unpack("e*").each_slice(24).to_a
levels = File.read("research/level.txt")
[["Quench-Sound", 10, 6300, 720000], ["Boiling-Sound", 30, 6960, 960000],
 ["Real-Time", 1, 6300, 72000]].each do |name, speed, origin, frames|
  raise "missing voices" unless levels.lines.include?("#{speed}x #{data.size} complete voices from #{data.size} events\n")
  file = File.binread("release/#{name}.wav")
  raise "invalid waveform" unless file.bytesize == 44+frames*6 &&
    file[20,8].unpack("vvV")==[1,2,48000] && file[34,2].unpack1("v")==24
  sample = ->(tick) { ((tick.to_i-origin)*80*speed+1)/3 }
  # The earliest possible sound is the beginning of the first birth step.
  first = data.map(&:first).min
  last = data.last[3]
  heard = (file.index(/[^\x00]/n,44)-44)/6
  raise "unrelated leading sound" unless heard.between?(sample.call(first-1), sample.call(first)+2)
  raise "short track" unless sample.call(last) < frames
  peak = side = power = a = b = 0.0
  # Measure coherence with the step clock. A pool of oscillators all
  # starting in phase used to produce strong artificial lines here.
  step = 2*Math::PI*1800/(speed*48000)
  frames.times do |i|
    pos = 44+i*6
    left = (file[pos-1,4].unpack1("l<") >> 8)/8388608.0
    right = (file[pos+2,4].unpack1("l<") >> 8)/8388608.0
    peak = [peak,left.abs,right.abs].max
    side += (left-right)**2
    mid = (left+right)*0.5
    power += mid*mid
    a += mid*Math.cos(i*step)
    b += mid*Math.sin(i*step)
  end
  db = 10*Math.log10(2*(a*a+b*b)/(frames*power))
  raise "clipped or silent audio" unless peak.between?(0.1,0.99) && side>0
  raise "audible step clock #{db}" unless db < -28
  puts "%s, %d stereo frames. Onset %d, peak %.2f dBFS, clock line %.1f dB below mean power." %
    [name, frames, heard, 20*Math.log10(peak), db]
end

records = File.binread(".build/flights.bin").unpack("e*").each_slice(40).to_a
rain = levels.lines.grep(/^rain /)
raise "missing impact tracks" unless rain.size==4
rain.each do |line|
  speed, origin, frames, *actual = line.split.drop(1).map(&:to_i)
  plays = ->(tick) { tick > 0 && ((tick-origin)*speed*80/3.0+0.5).to_i.between?(0,frames-2) }
  hits = records.select { |r| plays.call(r[15]) }
  expected = [hits.size,hits.count { |r| r[2]>0 },records.count { |r| plays.call(r[25]) },records.count { |r| plays.call(r[31]) }]
  raise "wrong #{speed}x impact coverage #{actual} vs #{expected}" unless actual == expected && actual.min>0
  puts "#{speed}× audio verified #{actual[0]} impacts including #{actual[1]} descendants, #{actual[2]} air oscillations, #{actual[3]} air releases."
end

require_relative "collisions"
contacts = Collisions.read(".build/collisions.bin")
tracks = levels.lines.grep(/^midair /)
raise "missing collision tracks" unless tracks.size==4
tracks.each do |line|
  speed, origin, frames, *actual = line.split.drop(1).map(&:to_i)
  active = contacts.select { |e| ((e[0]-origin)*speed*80/3.0+0.5).to_i.between?(0,frames-2) }
  expected = (1..3).map { |mode| active.count { |e| e[1]==mode } }
  raise "wrong #{speed}x collision voices #{actual} vs #{expected}" unless actual==expected
  puts "#{speed}× audio verified #{active.size} midair contacts, #{actual[0]} mergers, #{actual[1]} rebounds and #{actual[2]} breakups."
end

require_relative "films"
samples = Films.read(".build/films.bin")
tracks = levels.lines.grep(/^wall /)
raise "missing metal tracks" unless tracks.size==4
tracks.each do |line|
  speed, origin, frames, *actual = line.split.drop(1).map(&:to_i)
  at = ->(tick) { ((tick-origin)*speed*80/3.0+0.5).to_i }
  expected = [samples.count { |e| e[0]==e[27] && at.call(e[0]).between?(0,frames-2) },
              samples.count { |e| e[16]>0 && at.call(e[0])<frames && at.call(e[1])>0 },
              samples.count { |e| e[15]>0 && at.call(e[1]).between?(0,frames-2) }]
  raise "wrong #{speed}x wall voices #{actual} vs #{expected}" unless actual==expected
  puts "#{speed}× verified #{actual[0]} W strikes, #{actual[1]} vapor intervals and #{actual[2]} releases."
end

burns = Films.read(".build/burns.bin")
tracks = levels.lines.grep(/^residue /)
raise "missing residue tracks" unless tracks.size==4
tracks.each do |line|
  speed, origin, frames, *actual = line.split.drop(1).map(&:to_i)
  expected=[0,0,0]
  burns.each do |e|
    next unless e[0]>origin && (e[0]-origin-1)*speed*80/3.0<frames
    dp,dc=e[12,2]
    next unless dp+dc>1e-9
    expected[0]+=1 if dp>1e-9
    expected[1]+=1 if dc>1e-9
  end
  raise "residue coverage #{speed}x #{actual} vs #{expected}" unless actual==expected
  puts "#{speed}× verified #{actual[0]} decomposition pulses, #{actual[1]} oxidation pulses."
end

require_relative "verify_flakes"
FlakeChecks.main
