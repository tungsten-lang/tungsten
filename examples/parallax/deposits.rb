# Convert GPU append slots to the same stable IDs as Droplets.csv.
require_relative "flakes"
module Deposits
  module_function

  def reindex(rows, indices)
    rows.map do |src|
      e=src.dup
      e[1]=indices.fetch(e[1].to_i).to_f
      e
    end.sort_by { |e| e.take(2) }
  end

  def read(name, films, indices)
    burn=Films.read(".build/#{name}.ash")
    coat=File.binread(".build/#{name}.coat").unpack("e*")
    raise "incomplete coating probes" unless coat.size==films.size*4
    probes=films.each_with_index.map { |f,i| [f[0],f[2]]+coat[i*4,4] }
    [reindex(burn,indices),reindex(probes,indices),*Flakes.read(name,burn,indices)]
  end

  def replay(name, actual, stop, indices)
    Flakes.replay(name,actual,stop,indices)
    burns=Films.read(".build/burns.bin")
    probes=File.binread(".build/coating.bin").unpack("e*").each_slice(6).to_a
    raise "#{name} residue mismatch" unless actual[0]==reindex(burns.take_while { |e| e[0]<=stop },indices)
    raise "#{name} coating mismatch" unless actual[1]==reindex(probes.take_while { |e| e[0]<stop },indices)
  end

  def bare_gap(e)
    r,u,wall=e.values_at(11,12,7)
    t=373.15+0.5*(wall-100)
    mu=1.23e-5*(t/373.15)**1.05
    kv=0.025*(t/373.15)**1.24
    p=2*0.05589/r+1060*u*u
    (1.5*mu*kv*(wall-100)*r*r/(p*2256400*(101325/(461.52*t))))**0.25
  end

  def validate(pair, films, paths)
    burns,probes,damage,flakes,mesh=pair
    chips=Flakes.audit(damage,flakes,burns,films,mesh)
    tracks=burns.group_by { |e| e[1].to_i }
    dry=paths.select { |_,t| t.last[23]==2 }
    raise "lost a dry patch" unless tracks.keys.sort==dry.keys.sort && !tracks.empty?
    tracks.each do |id,track|
      film=dry.fetch(id).last
      initial=film[18]*1e-4
      heat=film[19]*1e-3
      mineral=initial*0.045
      raw=initial*0.955
      char=0.0
      # Separate Metal kernels can fuse the world rotation differently.
      raise "incomplete oxidation history" unless track.last[0]==8994 &&
        track.first[4,3].zip(film[4,3]).all? { |x,y| (x-y).abs<3e-7 }
      track.each_with_index do |e,j|
        dp,dc,soot,gas=e[12,4]
        dr,dchar,ash,energy=chips.fetch(e.take(2),[0,0,0,0])
        mineral-=ash
        q,loss,carried,release=e[16,4]
        raise "invalid residue sample" unless e.all?(&:finite?) && e[0]==film[1]+j && e[27]==film[31] &&
          e[28,3]==track.first[28,3] && e[22].between?(0,1) && e[23].between?(0,1)
        raise "negative material" if (e[8,8]+e[20,2]).min< -1e-6
        raise "oxygen-free oxidation" if e[22].zero? && dc>0
        raise "missing phase" if (e[8]+dr-raw+dp).abs>0.00002 || (e[9]+dchar-char-0.31*dp+dc).abs>0.00002 ||
          (e[10]-mineral).abs>1e-5 || (gas+soot-0.69*dp-dc).abs>1e-6
        raise "reaction energy" if (release-22600*dc+670*dp).abs>0.001
        raise "heat ledger" if (e[11]+energy-heat-q+loss+carried-release).abs>0.025
        raise "heat capacity" if e[8,3].sum>0 && (e[2]-37-e[11]/(3.594*e[8,3].sum)).abs>0.002
        raw,char,heat=e.values_at(8,9,11)
      end
    end
    shots=[]
    pinned={}
    films.zip(probes).each do |f,e|
      tick,id,cover,temp,rough,resistance=e
      raise "wrong footprint" unless [tick,id]==f.values_at(0,2) && e.all?(&:finite?) && cover.between?(0,1)
      if cover==0
        pinned.delete(id)
        raise "coating without residue" unless temp==f[7] && rough==0 && resistance==0
        next
      end
      # At tiny grazing overlaps even a nonzero ash layer rounds to
      # zero in both fixed-point channels. Bound by the thinnest coating.
      live=tracks.values.filter_map { |t| t[tick.floor-t.first[0].to_i] if tick>=t.first[0] }
      floor=live.map { |b| b[20] }.min
      raise "missing insulation" unless floor && rough>=0 && resistance>=0 &&
        rough+live.size*0.5e-10>=cover*floor*0.11 && resistance+live.size*0.5e-9>=cover*floor/0.46
      gap=bare_gap(f)
      predicted=bare_gap(f.dup.tap { |row| row[7]=temp }) if temp>200
      supported=!pinned[id] && temp>200 && predicted>6e-6+rough
      pinned[id]=!supported
      raise "wrong film support" unless (f[10]>0)==supported
      shots << [tick,id.to_i,cover,f[7],temp,rough*1e6,resistance,gap*1e6,f[10]*1e6,gap>6e-6 && !supported]
    end
    raise "no coated contacts" if shots.empty?
    # Recover current phase masses and cumulative transfers at each gauge.
    flakes_by_tick=flakes.group_by(&:first)
    File.readlines(".build/stills.log").grep(/^ash /).each do |line|
      _,frame,*totals=line.split
      tick=frame.to_i*6
      present=tracks.values.filter_map { |t| t[tick.to_i-t.first[0].to_i] if tick>=t.first[0] }
      past=burns.take_while { |e| e[0]<=tick }
      expected=(8..11).map { |k| present.sum { |e| e[k] } }+
        [16,17,18,19,14,15].map { |k| past.sum { |e| e[k] } }+[present.sum { |e| e[31] }]
      air=flakes_by_tick.fetch(tick.to_f,[])
      expected+=(12..18).map { |k| air.sum { |f| f[k] } }+[air.sum { |f| f[19]>0 ? f[12,3].sum : 0 }]
      raise "missing flake gauges" unless totals.size==expected.size
      expected.zip(totals.map(&:to_f)).each_with_index do |(x,y),k|
        raise "residue gauge #{frame}/#{k}" if (x-y).abs>0.0002+x.abs*0.000005
      end
    end
    File.binwrite(".build/burns.bin",burns.flatten.pack("e*"))
    File.binwrite(".build/coating.bin",probes.flatten.pack("e*"))
    File.open("release/Deposits.csv","w") do |out|
      out.puts %w[drop_id dry_tick dry_ug peak_C peak_char_ug remaining_organic_ug remaining_char_ug
                  ash_ug particulate_ug gas_ug metal_heat_uJ oxidation_ug covered_steps].join(",")
      tracks.each do |id,t|
        row=[id,t.first[0].to_i,t.first[31],t.map { |e| e[2] }.max,t.map { |e| e[9] }.max]+t.last[8,3]+
          [14,15,16,13].map { |k| t.sum { |e| e[k] } }+[t.count { |e| e[23]>0 }]
        out.puts row.join(",")
      end
    end
    File.open("release/Coating.csv","w") do |out|
      out.puts %w[tick drop_id coverage metal_C exposed_C extra_roughness_um resistance_m2K_W bare_gap_um actual_gap_um film_disrupted].join(",")
      shots.each { |row| out.puts row.join(",") }
    end
    puts "#{tracks.size} deposits, #{burns.size} reaction steps, #{tracks.values.count { |t| t.last[8]+t.last[9]<t.first[31]*0.01 }} retained under 1% organic matter plus carbon."
    puts "#{shots.size} coated samples across #{shots.map { |e| e[1] }.uniq.size} drops, #{shots.select(&:last).map { |e| e[1] }.uniq.size} lost vapor support relative to clean metal."
    puts "Smoke %.5f µg, gas %.5f µg, oxidized char %.5f µg." % [14,15,13].map { |k| burns.sum { |e| e[k] } }
    tracks
  end
end
