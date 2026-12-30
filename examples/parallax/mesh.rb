# One Facet contains 24 persistent floats, then four transient solver
# scratch values. Material-space indices never depend on GPU slot order.
module Mesh
  module_function
  def read(name,indices)
    raw=File.binread(".build/#{name}.mesh")
    raise "partial material mesh" unless raw.size%112==0
    id_map(raw.unpack("e*").each_slice(28).map { |f| f.take(24) },indices)
  end

  def id_map(rows,indices)
    rows.map do |f|
      f.dup.tap { |g| g[0]=indices.fetch(f[0].to_i).to_f }
    end.sort_by { |g| g.take(2) }
  end

  def load
    File.binread(".build/mesh.bin").unpack("e*").each_slice(24).to_a
  end

  def replay(name,states,actual,stop,ids)
    # Only the prefix is visible in a shorter edit. Future cuts and
    # departures must be absent, including the as-yet unknown outline.
    born=states.map { |s| s[1].to_i }.uniq.to_h { |j| [j,true] }
    expected=id_map(load.select { |f| ids.key?(f[0].to_i) },ids).select { |f| born[f[0].to_i] }
    expected.each do |f|
      if f[3]>stop
        f[2]=-1.0
        f[3]=f[19]=0.0
      end
      3.times { |e| f[16+e]=f[20+e]=0.0 if f[16+e]>stop }
    end
    raise "#{name} different bond or fragment geometry" unless expected==actual
  end

  def vertices(f)
    [f[4,2],f[6,2],f[8,2]]
  end

  def edge_length(f,e)
    a,b=vertices(f).rotate(e)
    Math.hypot(a[0]-b[0],a[1]-b[1])
  end

  def each_break(rows)
    rows.each do |f|
      3.times do |e|
        next unless f[16+e]>0 && f[12+e]>f[1]
        yield f,e,f[16+e],f[20+e]
      end
    end
  end

  def fragments(rows)
    rows.select { |f| f[3]>0 }.group_by { |f| [f[0],f[2]] }
  end

  # Endpoints in the undeformed material disk (unit radius). Keep the
  # original direction so even non-convex loops and holes can be recovered.
  def boundary(cells,piece)
    piece.each do |f|
      3.times do |e|
        j=f[12+e].to_i
        next if j>=0 && cells.fetch(j)[2]==f[2]
        a,b=vertices(f).rotate(e)
        yield a,b
      end
    end
  end

  def export(rows)
    by_drop=rows.group_by(&:first)
    File.open("release/Cracks.csv","w") do |out|
      out.puts "tick,deposit_id,triangle_a,triangle_b,ax,ay,bx,by,work_nJ"
      each_break(rows) do |f,e,tick,work|
        a,b=vertices(f).rotate(e)
        out.puts [tick.to_i,f[0].to_i,f[1].to_i,f[12+e].to_i,*a,*b,work].join(",")
      end
    end
    File.open("release/Outlines.csv","w") do |out|
      out.puts "deposit_id,fragment_id,release_tick,ax,ay,bx,by"
      fragments(rows).each do |(id,root),piece|
        boundary(by_drop.fetch(id),piece) do |a,b|
          out.puts [id.to_i,root.to_i,piece.first[3].to_i,*a,*b].join(",")
        end
      end
    end
  end

  def validate(rows,damage,burns)
    by_drop=rows.group_by(&:first)
    released=fragments(rows)
    raise "absent mesh" unless by_drop.keys.sort==burns.map { |e| e[1] }.uniq.sort
    by_drop.each_value do |cells|
      raise "bad mesh area" if (cells.sum { |f| f[15] }-1).abs>2e-6
      areas=cells.each_with_index.map do |f,i|
        raise "bad facet" unless f.all?(&:finite?) && f[1]==i && f[15]>0 && (f[3]>0)==(f[2]>=0)
        a,b,c=vertices(f)
        3.times do |e|
          j=f[12+e].to_i
          tick=f[16+e]
          raise "late crack" if f[3]>0 && tick>f[3]
          raise "missing work" unless (tick>0)==(f[20+e]>0)
          if j<0
            raise "fractured open rim" if tick>0
            next
          end
          g=cells.fetch(j)
          k=g[12,3].index(f[1])
          raise "asymmetric bond" unless k && g[16+k]==tick && g[20+k]==f[20+e] &&
            vertices(g).rotate(k).take(2).reverse==vertices(f).rotate(e).take(2)
          raise "intact bond across pieces" if tick==0 && f[2]!=g[2]
        end
        ((b[0]-a[0])*(c[1]-a[1])-(c[0]-a[0])*(b[1]-a[1]))/2
      end
      total=areas.sum
      raise "area mismatch" unless areas.each_with_index.all? { |a,i| a>0 && (a/total-cells[i][15]).abs<1e-6 }
    end
    shed=Hash.new(0.0)
    released.each do |(id,root),piece|
      cells=by_drop.fetch(id)
      todo=[root.to_i]
      connected={}
      while (j=todo.pop)
        next if connected.key?(j)
        f=cells.fetch(j)
        connected[j]=true
        3.times { |e| todo<<f[12+e].to_i if f[12+e]>=0 && f[16+e]==0 }
      end
      raise "disconnected flake" unless piece.size==connected.size && piece.first[1]==root &&
        piece.all? { |f| connected.key?(f[1].to_i) && f[3]==piece.first[3] && f[19]==piece.first[19] }
      shed[[piece.first[3],id]]+=piece.sum { |f| f[15] }
    end
    events=Hash.new { |h,k| h[k]=[0,0.0] }
    each_break(rows) do |f,e,tick,work|
      pair=events[[tick,f[0]]]
      pair[0]+=1
      pair[1]+=work
    end
    count=Hash.new(0)
    left=Hash.new(1.0)
    damage.zip(burns).each do |s,b|
      tick,id,number,fraction,g,work=s
      changes=events.delete([tick,id]) || [0,0.0]
      count[id]+=changes.first
      left[id]-=shed.delete([tick,id]) || 0
      raise "damage history" unless s.take(2)==b.take(2) && number==count[id] && g>=0 &&
        (fraction-left[id]).abs<3e-6 && (work-changes.last).abs<1e-5+work*1e-5
    end
    raise "events outside history" unless events.empty? && shed.empty?
    sizes=released.values.map(&:size)
    puts "#{rows.size} triangles, #{count.values.sum} broken bonds. #{sizes.min}–#{sizes.max} triangles per flake, up to #{released.keys.map(&:first).tally.values.max} flakes on one deposit."
    export(rows)
    File.binwrite(".build/mesh.bin",rows.flatten.pack("e*"))
    released
  end
end
