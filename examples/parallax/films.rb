# FilmSample is eight float4s. IDs are flight slots until canonicalisation.
module Films
  module_function

  def read(path)
    raw = File.binread(path)
    raise "partial film sample" unless raw.size%128 == 0
    raw.unpack("e*").each_slice(32).to_a
  end

  def reindex(samples, indices)
    samples.map do |src|
      e = src.dup
      [2,3].each { |j| e[j] = indices.fetch(e[j].to_i).to_f if e[j]>=0 }
      e
    end.sort_by { |e| e.values_at(0,2) }
  end

  def validate(samples, rows)
    paths = samples.group_by { |e| e[2].to_i }
    products = {}
    paths.each do |id, track|
      f = rows.fetch(id)
      mass,heat = f.values_at(7,11)
      tick = track.first[0]
      raise "early contact" unless tick>=f[3]
      track.each_with_index do |e,i|
        raise "invalid film state" unless e.all?(&:finite?) && e[0]==tick && e[1]>=tick && e[1]-tick<=1 &&
          e[27]==track.first[0] && e[11]==f[23] && e[31]==f[35] && e[9]>=1 && e[10]>=0 && e[12]>0
        raise "partial release" unless e[3]<0 || i==track.size-1
        raise "bad film normal" unless (e[20,3].sum { |x| x*x }-1).abs<1e-5
        raise "bad impact We" if (e[13]-2*1060*e[11]*e[12]**2/0.05589).abs>0.001
        dm,q,m,h=e[16,4]
        raise "wet inventory" unless dm>=0 && q>=0 && mass==dm+m && m>0 && h>=0 && (dm.zero? || e[7]>100)
        raise "wrong film enthalpy" if (heat+q-h-dm*248.2822).abs>3
        raise "wrong film volume" if (e[8]**3/f[23]**3-m/f[7]).abs>1e-5
        raise "unphysical return" if e[15]>e[12] || (e[15]>0 && (e[10]==0 || e[3]<0))
        mass,heat,tick=m,h,e[1]
      end
      e = track.last
      if e[3]>=0
        child=e[3].to_i
        g=rows.fetch(child)
        raise "bad liftoff" unless g[32]==id && g.take(3)==f.take(3) && g[3]==-f[15] &&
          (g[3]-e[1]).between?(0,1) && g.values_at(7,11,23)==[mass,heat,e[8]] &&
          e[15]>0 && e[23]==1 && !products.key?(child)
        products[child]=id
      else
        raise "lost film" unless f[15].zero?
      end
    end
    [paths,products]
  end

  def export(samples, paths)
    File.binwrite(".build/films.bin",samples.flatten.pack("e*"))
    File.open("release/HotMetal.csv","w") do |out|
      out.puts %w[drop_id rebound_id start_tick end_tick surface_C x_mm y_mm z_mm
        incidence_m_s initial_radius_um peak_spread max_gap_um rebound_m_s
        heat_from_W_uJ evaporated_ug remaining_ug state].join(",")
      paths.each do |id,track|
        a,b=track.first,track.last
        status=b[3]>=0 ? "rebound" : %w[wet levitating residue].fetch(b[23].to_i)
        row=[id,(b[3].to_i if b[3]>=0),a[0],b[1],a[7]]+a[4,3].map { |x| x*60 }+
          [a[12],a[11]*1e6,track.map { |e| e[9] }.max,track.map { |e| e[10] }.max*1e6,b[15],
           track.sum { |e| e[17] }*0.001,track.sum { |e| e[16] }*0.0001,b[18]*0.0001,status]
        out.puts row.map { |v| v.is_a?(Float) ? v.round(8) : v }.join(",")
      end
    end
    puts "#{paths.size} W contacts, #{samples.count { |e| e[3]>=0 }} rebounds, #{samples.count { |e| e[23]==2 }} dry residues."
    puts "%.6f mg evaporated directly on the die using %.7f J." %
      [samples.sum { |e| e[16] }*1e-7,samples.sum { |e| e[17] }*1e-9]
  end
end
