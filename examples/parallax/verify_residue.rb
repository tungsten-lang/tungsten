require_relative "films"

trace=Films.read(".build/stain.bin")
all=Films.read(".build/burns.bin")
raise "mismatched stain source" unless trace==all.select { |e| e[1]==trace.first[1] }
raise "incomplete burn" unless trace.size>1032 && trace[0][9]==0 && trace[64][9]>trace[64][10] &&
  trace[1032][8]+trace[1032][9]<0.01*trace.first[31]
probe=Films.read(".build/restrike.bin")
coating=File.binread(".build/barrier.bin").unpack("e*").each_slice(4).to_a
clean,dirty=probe
raise "mismatched probe" unless probe.size==2 && clean.values_at(0,7,11,12,13,14,27)==dirty.values_at(0,7,11,12,13,14,27) &&
  clean[7]==trace[64][3] && clean[0]==trace[64][0]
raise "wrong patch" unless coating.first==[0,clean[7],0,0] && coating.last[0].between?(0.5,1) &&
  (coating.last[1]-(dirty[7]+(trace[64][2]-dirty[7])*coating.last[0])).abs<0.001 &&
  (coating.last[2]-trace[64][21]*coating.last[0]).abs<1e-9 && coating.last[3]>0
raise "wrong film response" unless clean[10]>0 && clean[15]>0 && clean[3]>=0 && dirty[10].zero? &&
  dirty[15].zero? && dirty[3]<0 && dirty[9]>1
probe.each do |f|
  m=(4e13*Math::PI*1060*f[11]**3/3).round
  raise "probe mass" unless f[16]+f[18]==m
  raise "probe energy" if (f[17]-f[16]*248.2822-f[19]).abs>1.1
end
lines=File.readlines("research/residue.txt").grep(/^audio /)
raise "missing sound" unless lines.size==3
[[0,72],[72,1032]].each_with_index do |(start,stop),part|
  active=trace[(start+1)..stop]
  tally=[active.count { |e| e[12]>1e-9 },active.count { |e| e[13]>1e-9 }]
  tally << 0
  raise "wrong burn pulse count #{part}" unless lines[part].split[3,3].map(&:to_i)==tally
end
raise "missing paired strike" unless lines[2].split[3,3].map(&:to_i)==[2,2,1]
puts "Matched deposit #{trace.first[1].to_i}, its reaction voices and the paired contacts."
puts "Clean and coated W at %.2f °C. Heat to drops %.3f and %.3f µJ. Release speed %.3f and %.3f m/s." %
  [clean[7],clean[17]*0.001,dirty[17]*0.001,clean[15],dirty[15]]
