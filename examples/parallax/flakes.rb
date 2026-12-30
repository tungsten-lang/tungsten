# Stable keys are the deposit flight and first facet in the detached component. The incident
# flight is independently re-indexed because the GPU appends in parallel.
require_relative "fracture_audio"
require_relative "mesh"
module Flakes
  module_function
  def index(rows, ids)
    rows.map do |r|
      e=r.dup
      [1,3].each { |i| e[i]=ids.fetch(e[i].to_i).to_f if e[i]>=0 }
      e
    end.sort_by { |r| r.take(3) }
  end

  def read(name, burns, ids)
    state=File.binread(".build/#{name}.crust").unpack("e*")
    raise "incomplete crack maps" unless state.size==4*burns.size
    damage=burns.each_with_index.map { |b,j| [b[0],b[1]]+state[4*j,4] }
    [Deposits.reindex(damage,ids),index(Films.read(".build/#{name}.flakes"),ids),Mesh.read(name,ids)]
  end

  def replay(name, actual, stop, ids)
    Mesh.replay(name,actual[2],actual[4],stop,ids)
    state=File.binread(".build/damage.bin").unpack("e*").each_slice(6).take_while { |r| r[0]<=stop }
    rows=Films.read(".build/flakes.bin").take_while { |r| r[0]<=stop }
    raise "#{name} different fracture history" unless actual[2]==Deposits.reindex(state,ids)
    raise "#{name} different flake trajectories" unless actual[3]==index(rows,ids)
    puts "#{name} matched #{rows.size} flake states"
  end

  def audit(damage, flakes, burns, films, mesh)
    pieces=Mesh.validate(mesh,damage,burns)
    impacts=films.group_by { |f| [f[0].floor+1.0,f[2]] }
    paths=flakes.group_by { |e| e[1,2] }
    starts={}
    paths.each do |key,track|
      f=track.first
      raise "lost flake" unless f[0]==f[23] && track.last[0]==8994 && f[7]>0 && f[11]>0
      raise "unfunded peel" unless f[20]+f[21]>f[22] && f[22]>0
      if f[3]>=0
        raise "no dislodging film" unless f[20]<=f[22] && f[21]>0 && impacts.key?([f[0],f[3]])
      else
        raise "missing load source" unless f[20]>f[22] && f[21]==0
      end
      starts[[f[0],*key]]=f
      landed=0
      track.each_with_index do |e,i|
        raise "bad flake" unless e.all?(&:finite?) && e[0]==f[0]+i && e[3]==f[3] &&
          e[11,4]==f[11,4] && e[20,4]==f[20,4] && (e[24,3].sum { |x| x*x }-1).abs<0.002
        raise "unbalanced flight" if (e[15]+e[17]+e[18]-f[15]).abs>0.012
        raise "backwards landing" if landed>0 && e[19]!=landed
        if e[19]>0 && landed==0
          raise "false landing" unless e[19].between?(e[0]-1,e[0]) && e[29]>0
          landed=e[19]
        end
      end
    end
    removed=Hash.new { |h,k| h[k]=[0.0]*4 }
    raise "unpaired releases" unless pieces.keys.sort==paths.keys.sort
    at=burns.to_h { |b| [b.take(2),b] }
    states=damage.to_h { |s| [s.take(2),s] }
    pieces.each do |key,cells|
      chip=paths.fetch(key).first
      tick,id=chip.take(2)
      share=cells.sum { |f| f[15] }
      raise "wrong time" unless tick==cells.first[3]
      prior=states.fetch([tick-1,id])
      raise "unfunded piece" unless prior[3]>=share-1e-6
      b=at.fetch([tick,id])
      if b[7]>0
        raise "wrong flake geometry" unless (chip[7]/b[7]-Math.sqrt(share)).abs<1e-5 &&
          (chip[11]-b[20]).abs<1e-9
      end
      # Each phase is carried out in proportion to the original material area.
      raise "missing ash" if (chip[14]-b[31]*0.045*share).abs>1e-5
      4.times { |k| removed[[tick,id]][k]+=chip[k+12] }
    end
    cracks=damage.group_by { |s| s[1] }.values.sum { |t| t.last[2].to_i }
    dropped=paths.values.count { |t| t.last[19]>0 }
    dislodged=paths.values.select { |t| t.first[3]>=0 }
    puts "#{cracks} broken bonds, #{paths.size} pieces, #{dislodged.size} freed by drops, #{dropped} reached blood (#{dislodged.count { |t| t.last[19]>0 }} drop-assisted)."
    # The camera may cut before touchdown. The continuation checks returns.
    raise "no fracture events" if cracks==0 || paths.empty?
    voices=FractureAudio.events(burns,mesh,flakes)
    File.binwrite(".build/fracture.bin",voices.flatten.pack("e*"))
    File.binwrite(".build/damage.bin",damage.flatten.pack("e*"))
    File.binwrite(".build/flakes.bin",flakes.flatten.pack("e*"))
    File.open("release/Flakes.csv","w") do |out|
      out.puts %w[deposit_id fragment_id drop_id release_tick radius_um thickness_um mass_ng elastic_J_m2 fluid_J_m2 adhesion_J_m2 landing_tick relative_m_s landing_C bath_uJ triangles area_um2 perimeter_ratio].join(",")
      paths.each_value do |t|
        f=t.first
        hit=t.find { |e| e[19]>0 }
        out.puts [f[1].to_i,f[2].to_i,f[3]<0 ? nil : f[3].to_i,f[0].to_i,f[7]*1e6,f[11]*1e6,
          f[12,3].sum*1000,*f[20,3],hit&.at(19),hit&.at(29),hit&.at(30),hit&.at(18),pieces.fetch(f[1,2]).size,Math::PI*(f[7]*1e6)**2,pieces.fetch(f[1,2]).first[19]].join(",")
      end
    end
    removed
  end
end
