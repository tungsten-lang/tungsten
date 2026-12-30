# A second take continues the live fluid after the camera leaves the tank.
# Check the complete shared prefix before joining by original flight slot.
require_relative "films"
require_relative "deposits"
require "csv"

raw=File.binread(".build/prefix.rain").unpack("e*").each_slice(40).to_a
paths=[]
raw.each do |f|
  paths << (f[32]<0 ? f.take(2) : paths.fetch(f[32].to_i)+[f[33]])
end
ids=paths.each_index.sort_by { |j| paths[j] }.each_with_index.to_h
before=Films.read(".build/flakes.bin")
raise "different initial flight" unless Flakes.index(Films.read(".build/prefix.flakes"),ids)==before
# Keep identities stable across the edit. New sources after the cut have
# no ID in the trailer and are outside the selected cohort.
tail=Films.read(".build/tail.flakes").select { |f| f[23]<=8994 }
after=Flakes.index(tail,ids)
all=(before+after).group_by { |e| e[1,2].map(&:to_i) }
returned=[]
all.each do |key,t|
  f=t.first
  raise "broken flight" unless t.size==9955-f[0] && t.last[0]==9954
  t.each_with_index do |s,i|
    raise "flight continuity" unless s.all?(&:finite?) && s[0]==f[0]+i && f[1,3]==s[1,3] &&
      f[11,4]==s[11,4] && (s[15]+s[17]+s[18]-f[15]).abs<0.012
    next if i==0
    prev=t[i-1]
    raise "lost bath contact" if prev[19]>0 && prev[19]!=s[19]
    if prev[19]==0 && s[19]>0
      raise "missing landing" unless s[29]>0 && s[19].between?(prev[0],s[0])
      returned<<s
    end
  end
end
assisted=returned.select { |s| s[3]>=0 }
puts "Following #{all.size} original flakes through tick 9954. #{returned.size} returned, including #{assisted.size} freed by droplets."
CSV.open("release/FlakeReturns.csv","w") do |out|
  out<<%w[deposit_id fragment_id dislodged_by release_tick landing_tick flight_ms mass_ng speed_m_s air_loss_uJ bath_heat_uJ landing_C]
  returned.sort_by { |f| f[19] }.each do |f|
    out<<[f[1].to_i,f[2].to_i,f[3]<0 ? nil : f[3].to_i,f[23].to_i,f[19],(f[19]-f[23])/1.8,
          f[12,3].sum*1000,f[29],f[17],f[18],f[30]]
  end
end
raise "no complete assisted trajectory" if assisted.empty?
star=assisted.min_by { |s| s[19] }
source=star[1].to_i
actor=star[3].to_i
other=all.keys.map(&:first).reject { |n| n==source }.tally.max_by(&:last).first
film=Films.read(".build/films.bin").select { |e| e[2]==actor }.to_h { |e| [e[1].to_i,e] }
raise "no dislodgement" unless star[20]<star[22] && star[20]+star[21]>star[22] && star[21]>0
puts "Deposit #{source}, fragment #{star[2].to_i}, droplet #{actor}, release #{star[23]}, contact #{star[19]}."
puts "Flight %.3f ms, mass %.4f ng. Stored %.5f plus fluid %.5f, adhesion %.5f J/m²." %
  [(star[19]-star[23])/1.8,star[12,3].sum*1000,*star[20,3]]
def pack_trace(name, trace)
  File.binwrite(".build/#{name}.bin",trace.flatten.pack("e*"))
end
ids=[source,other]
burns=Films.read(".build/burns.bin").select { |e| ids.include?(e[1]) }
damage=File.binread(".build/damage.bin").unpack("e*").each_slice(6).to_h { |e| [e.take(2),e] }
mesh=Mesh.load.select { |e| ids.include?(e[0]) }
pieces=Mesh.fragments(mesh)
paths=all.select { |k,_| ids.include?(k.first) }.values
macro=[]
parts=[]
shapes=[]
segments=[]
offsets=[]
ids.each_with_index do |id,index|
  cells=mesh.select { |f| f[0]==id }
  pack_trace("plate#{index}",cells.map { |f| f+[0]*4 })
  timeline=burns.select { |b| b[1]==id }
  tracks=paths.select { |t| t.first[1]==id }.sort_by { |t| t.first.values_at(23,2) }
  # Every tick carries a range into the packed particle array. New pieces
  # append in birth order so adjacent frames can interpolate by index.
  offsets<<macro.size
  timeline.each do |b|
    tick=b[0].to_i
    d=damage.fetch(b.take(2))
    current=tracks.filter_map { |t| t.fetch(tick-t.first[0].to_i) if t.first[0]<=tick }
    drop=film[tick] if index==0
    macro<<[b,d[2,4],[d[2],current.size,parts.size,shapes.size],drop || Array.new(32,0)]
    parts.concat(current)
  end
  tracks.each do |path|
    key=path.first[1,2]
    piece=pieces.fetch(key)
    area=piece.sum { |f| f[15] }
    radius=Math.sqrt(area)
    cx,cy=[10,11].map { |i| piece.sum { |f| f[i]*f[15] }/area }
    first=segments.size
    reach=0
    Mesh.boundary(cells,piece) do |a,b|
      segments<<[a,b].flat_map do |x,y|
        u,v=(x-cx)/radius,(y-cy)/radius
        reach=[reach,Math.hypot(u,v)].max
        [u,v]
      end
    end
    shapes<<[first,segments.size-first,reach+0.14,key.last,cx,cy,area,id]
  end
  puts "Plate #{id} has #{cells.size} triangles, #{tracks.size} flakes and #{timeline.last[0].to_i-timeline.first[0].to_i+1} ticks."
end
tile=shapes.index { |s| s[7]==source && s[3]==star[2] }
raise "incomplete camera" unless tile && (star[23].to_i-7..star[23].to_i+8).all? { |t| film.key?(t) }
pack_trace("selection",[offsets.last,tile])
pack_trace("rim",macro)
pack_trace("parts",parts)
pack_trace("shapes",shapes)
pack_trace("segments",segments)
track=all.fetch(star[1,2].map(&:to_i))
pack_trace("fall",track)
# Each shot lasts six seconds. Frame the second deposit from first failure
# through last release and keep the first flight within its landing time.
start=damage.values.find { |d| d[1]==other && d[2]>0 }[0]-5
finish=pieces.select { |k,_| k.first==other }.values.map { |p| p.first[3] }.max+10
speed=(10800.0/(star[19]-star[23])).ceil
cues=[[star[23]-52,240,source,-1],[star[23]-7,720,source,-1],[star[23],speed,source,star[2]],
      [star[19]-2.4,1800,source,star[2]],[start,(10800.0/(finish-start)).floor,other,-1]]
cues.each do |origin,rate,id,root|
  samples=root<0 ? burns.select { |s| s[1]==id } : track
  raise "short take" unless rate>0 && samples.first[0]<=origin && samples.last[0]>origin+10800.0/rate
end
pack_trace("flake_cues",cues)
pack_trace("peel",FractureAudio.events(burns,mesh,paths.flatten(1)))
File.write("research/flake_cues.txt",cues.map { |e| e.join(" ") }.join("\n")+"\n")
