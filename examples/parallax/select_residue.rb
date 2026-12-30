require_relative "films"
require_relative "mesh"
# The two takes join at 40 ms. Pick the largest complete trajectory
# with a porous char phase and a primarily mineral endpoint.
runs = Films.read(".build/burns.bin").group_by { |e| e[1].to_i }
eligible = runs.values.select do |t|
  t.size>1032 && t[64][21]>11e-6 && t[1032][8]+t[1032][9]<0.01*t.first[31]
end
track = eligible.max_by { |t| t.first[31] }
abort "No complete burn history" unless track
File.binwrite(".build/stain.bin",track.flatten.pack("e*"))
damage=File.binread(".build/damage.bin").unpack("e*").each_slice(6).select { |e| e[1]==track.first[1] }
raise "missing fractures" unless damage.map(&:first)==track.map(&:first)
cells=Mesh.load.select { |f| f[0]==track.first[1] }.map { |f| f+[0,0,0,0] }
File.binwrite(".build/stain_mesh.bin",cells.flatten.pack("e*"))
cells.each { |f| f[3]=0 if f[3]>track[64][0] }
File.binwrite(".build/stain_probe.bin",cells.flatten.pack("e*"))
File.binwrite(".build/stain_damage.bin",damage.flat_map { |e| e.drop(2) }.pack("e*"))
puts "Drop #{track.first[1].to_i}, #{track.size} samples from tick #{track.first[0].to_i}"
puts "Dry %.6f µg, peak carbon %.6f µg, final mineral %.6f µg." %
  [track.first[31],track.map { |e| e[9] }.max,track.last[10]]
puts "Peak smoke rate %.5f µg/s, total %.5f µg." % [track.map { |e| e[14] }.max*1800,track.sum { |e|e[14] }]
