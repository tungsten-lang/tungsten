require_relative "collisions"
rows = File.binread(".build/fixture.rain").unpack("e*").each_slice(40).to_a
events = Collisions.read(".build/fixture.air")
Collisions.validate(events,rows)
expected = {[0,1]=>1, [2,3]=>2, [4,5]=>3, [10,11]=>3, [12,13]=>1}
actual = events.to_h { |e| [e[2,2].map(&:to_i),e[1].to_i] }
raise "wrong contacts #{actual}" unless expected==actual
events.sort_by { |e| e[2] }.each do |e|
  raise "missed fractional contact" unless e[0].between?(7800.43,7800.48)
  puts "%s + %s   %.4f m/s   B %.4f   We %.3f   %s   %d product(s)" %
    [e[2].to_i,e[3].to_i,e[11],e[15],e[16],Collisions::NAMES[e[1].to_i],e[7]]
end
puts "No false contacts for a near miss or a separating overlap. Earliest mutual pair won the competing encounter."

# Two unobstructed free flights from the film, plus the controlled
# high-speed pair. Keep complete incoming and outgoing state together.
tank = File.binread(".build/flights.bin").unpack("e*").each_slice(40).to_a
catalog = Collisions.read(".build/collisions.bin")
[1,2,3].each do |mode|
  if mode==3
    e = events.find { |c| c[2]==4 }
    source = rows
    label = "controlled test 4 + 5"
  else
    eligible = catalog.select do |c|
      c[1]==mode && c[0]%1>0.01 && c[11].between?(0.44,1.2) &&
        c[2,2].all? { |id| c[0]-tank[id.to_i][3]>8 } &&
        c[4,mode].all? { |id| tank[id.to_i][15].abs-c[0]>12 }
    end
    e = eligible.max_by { |c| c[20,2].min-c[15]*0.0001 }
    raise "missing isolated #{mode} example" unless e
    source = tank
    label = "quench contact #{catalog.index(e)}"
  end
  bodies = e[2,5].map { |id| id<0 ? Array.new(40,0) : source.fetch(id.to_i) }
  local = e.dup
  (2..6).each { |j| local[j]=j-2 if e[j]>=0 }
  File.binwrite(".build/macro#{mode}.bin", (local+bodies.flatten).pack("e*"))
  puts "Macro #{mode} from #{label} at tick #{e[0]}, #{(Math.asin(e[15])*180/Math::PI).round(2)} degrees from normal."
end
