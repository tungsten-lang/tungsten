require_relative "films"
rows=File.binread(".build/flights.bin").unpack("e*").each_slice(40).to_a
samples=Films.read(".build/films.bin")
paths,products=Films.validate(samples,rows)
wet=paths.values.select { |t| t.first[10].zero? && t.last[23]==2 && t.size.between?(45,57) }
lift=paths.values.select { |t| t.last[3]>=0 && t.size>=4 && t.last[1]-t.first[0]<2.6 }
raise "missing close-up" if wet.empty? || lift.empty?
[wet,lift].each_with_index do |pool,i|
  t=pool.max_by { |z| z.first[12] }
  id=t.first[2].to_i
  name=i==0 ? "boil" : "lift"
  raise "bad residue" if i.zero? && (t.last[18]/rows[id][7]-0.23).abs>0.001
  raise "missing rebound" if i==1 && !products.value?(id)
  puts "%s, flight %d, %.3f µm, %.4f m/s at %.1f °C, %.4f ms, %.4f µg evaporated, %.4f µm peak gap" %
    [name,id,t.first[11]*1e6,t.first[12],t.first[7],(t.last[1]-t.first[0])/1.8,
     t.sum { |e| e[16] }*1e-4,t.map { |e| e[10] }.max*1e6]
  File.binwrite(".build/#{name}.bin",t.flatten.pack("e*"))
end

# Resolve intermittent steam escape at twelve roughness sites in the
# microscope. Assign 0.25% of the *already measured* gas to this mode.
# It is a display and sound subdivision, never a second vapor source.
track=wet.max_by { |t| t.first[12] }
rng=Random.new(track.first[31].to_i)
volume=track.sum { |e| e[16] }*1e-13*0.0025/0.598
per_site=volume/12
clock=lambda do |v|
  remaining=v*12*0.598/0.0025*1e13
  track.each do |e|
    return e[0]+(e[1]-e[0])*remaining/e[16] if remaining<=e[16] && e[16]>0
    remaining-=e[16]
  end
  track.last[1]
end
caps=[]
12.times do |i|
  used=0.0
  while used<per_site
    r=track.first[11]*(0.09+0.17*rng.rand)
    demand=4*Math::PI*r**3/3
    break if used+demand>per_site
    angle=(i+0.42*rng.rand)*Math::PI/6
    caps << [clock.call(used),clock.call(used+demand),r,angle]
    used+=demand
  end
end
caps.sort_by! { |a| a[1] }
allocated=caps.sum { |a| 4*Math::PI*a[2]**3/3 }
raise "wrong vapor allocation" unless (allocated/volume).between?(0.90,1.0)
File.binwrite(".build/caps.bin",caps.flatten.pack("e*"))
puts "#{caps.size} local vent pulses, #{(100*allocated/volume).round(2)}% of the intermittent vapor budget."
