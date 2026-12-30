# Only raw GPU buffers use append order. Every file exposed to sound,
# tracking and QC uses the same canonical flight IDs as Droplets.csv.
module Collisions
  NAMES = %w[none merge bounce breakup].freeze
  module_function

  def read(path)
    raw = File.binread(path)
    raise "partial collision" unless raw.size%128 == 0
    raw.unpack("e*").each_slice(32).to_a
  end

  def reindex(events,indices)
    events.map do |src|
      e = src.dup
      (2..6).each { |j| e[j] = indices.fetch(e[j].to_i).to_f unless e[j]==-1 }
      e
    end.sort_by { |e| e.values_at(0,2,3) }
  end

  def norm(v)
    Math.sqrt(v.sum { |x| x*x })
  end

  def validate(events,rows,films={},rebounds={})
    ended = {}
    products = {}
    events.each_with_index do |e,index|
      tick,mode = e
      raise "invalid encounter" unless e.all?(&:finite?) && [1,2,3].include?(mode) && mode==e[7]
      parents = e[2,2].map(&:to_i)
      children = e[4,3].reject { |k| k<0 }.map(&:to_i)
      raise "invalid product count" unless children.size==mode
      parents.each do |k|
        raise "multiple consumptions" if ended.key?(k)
        ended[k] = index
      end
      a,b = parents.map { |k| rows.fetch(k) }
      input = [a,b]
      raise "contact times" unless input.all? { |f| f[15]==-tick && f[3]<tick && f[24..31].all?(&:zero?) && f[34].zero? }
      raise "incoming state" unless e[24,3]==a[16,3] && e[28,3]==b[16,3] &&
        e.values_at(20,21,27,31)==[a[23],b[23],a[7],b[7]]
      output = children.each_with_index.map do |k,j|
        f = rows.fetch(k)
        raise "invalid product" unless f[32]==parents.first && f[33]==j && f[3]==tick &&
          f[2]==[a[2],b[2]].max && f.take(2)==a.take(2) && !products.key?(k)
        products[k] = index
        f
      end
      [7,11].each do |field|
        raise "lost mass or heat" unless input.sum { |f| f[field] } == output.sum { |f| f[field] }
      end
      if mode==2
        raise "material crossed air film" unless input.map { |f| f.values_at(7,11) } == output.map { |f| f.values_at(7,11) }
      end
      total = a[7]+b[7]
      avg = ->(group,k) { group.sum { |f| f[7]*f[k] } / total }
      vel = 3.times.map { |j| avg.call(input,16+j) }
      dv = 3.times.map { |j| b[16+j]-a[16+j] }
      gap = 3.times.map { |j| b[12+j]-a[12+j] }
      # The GPU solves the quadratic on relative displacements, then
      # stores two absolute float32 positions. Above y=2 one coordinate
      # already spans 14.3 nm per ulp. Bound roundoff on each endpoint.
      uncertainty = ->(x) { Math.ldexp(1.0,Math.frexp(x.abs).last-25) }
      minimum = gap.each_with_index.map do |delta,j|
        [0.0,delta.abs-uncertainty.call(a[12+j])-uncertainty.call(b[12+j])].max
      end
      raise "false contact" if norm(minimum)*0.06>a[23]+b[23]+1e-8
      3.times do |j|
        raise "momentum drift" if (vel[j]-avg.call(output,8+j)).abs>2e-6
        raise "centre drift" if (e[8+j]-avg.call(input,12+j)).abs>1e-6 || (e[8+j]-avg.call(output,4+j)).abs>1e-6
      end
      normal = 3.times.sum { |j| -dv[j]*e[12+j] }
      speed = norm(dv)
      impact = Math.sqrt([0,1-(normal/speed)**2].max)
      raise "invalid angle" unless normal>0 && (norm(e[12,3])-1).abs<1e-5 && (impact-e[15]).abs<0.001
      diameter = 2*e[20,2].min
      we = 1060*diameter*speed**2/0.05589
      mu = 0.00345+0.05255*(1+(3.313*speed/diameter)**2)**(-0.3216)
      oh = mu/Math.sqrt(1060*diameter*0.05589)
      raise "invalid incident velocity" if (speed-e[11]).abs>1e-5 || (we-e[16]).abs>1e-4 || (oh-e[17]).abs>1e-5
      energy = ->(f,k) { 0.5e-13*f[7]*3.times.sum { |j| (f[k+j]-vel[j])**2 } }
      surface = ->(f) { 4*Math::PI*0.05589*f[23]**2 }
      ke = input.sum { |f| energy.call(f,16) }
      before = ke + input.sum(&surface)
      after = output.sum { |f| surface.call(f)+energy.call(f,8) }
      raise "energy increase" if after>before*1.00001
      raise "bad energy record" if (ke-e[18]).abs>before*1e-5 || (before-after-e[19]).abs>before*1e-5
      output.combination(2) do |f,g|
        delta = 3.times.map { |j| g[4+j]-f[4+j] }
        raise "overlapping fragments" if norm(delta)*0.06+2e-8<f[23]+g[23]
        raise "inward products" if 3.times.sum { |j| delta[j]*(g[8+j]-f[8+j]) } < -1e-8
      end
    end
    raise "unmatched input" unless (ended.keys+films.select { |_,t| t.last[3]>=0 }.keys).sort == rows.each_index.select { |i| rows[i][15]<0 }
    raise "unmatched product" unless (products.keys+rebounds.keys).sort == rows.each_index.select { |i| rows[i][32]>=0 && rows[rows[i][32].to_i][15]<0 }
    [ended,products]
  end

  def export(events)
    File.binwrite(".build/collisions.bin",events.flatten.pack("e*"))
    puts "Midair contacts #{events.size}, #{events.map { |e| NAMES[e[1].to_i] }.tally}"
    File.open("release/Collisions.csv","w") do |out|
      out.puts %w[collision_id tick film_s outcome input_a input_b output_a output_b output_c
        x_mm y_mm z_mm radius_a_um radius_b_um speed_m_s angle_from_normal_deg
        impact_parameter Weber Ohnesorge relative_kinetic_nJ energy_loss_nJ].join(",")
      events.each_with_index do |e,i|
        row = [i,e[0],e[0]/180,NAMES[e[1].to_i]]+e[2,5].map { |id| id.to_i if id>=0 }
        row += e[8,3].map { |x| x*60 } + e[20,2].map { |r| r*1e6 }
        row += [e[11],Math.asin(e[15])*180/Math::PI]+e[15,3]+e[18,2].map { |x| x*1e9 }
        out.puts row.map { |v| v.is_a?(Float) ? v.round(8) : v }.join(",")
      end
    end
  end
end
