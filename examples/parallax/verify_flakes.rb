# Check the sound event schedule against material events and every movie cut.
module FlakeChecks
  module_function
  def voices(path)
    File.binread(".build/#{path}.bin").unpack("e*").each_slice(13).to_a
  end
  def check(rows, speed, origin, frames, source, fragment, heard)
    counts=[0]*4
    rows.each do |tick,id,part,kind,*rest|
      next if source>=0 && source!=id || fragment>=0 && fragment!=part
      sample=((tick-origin)*speed*80/3.0+0.5).to_i
      counts[kind.to_i]+=1 if sample.between?(0,frames-1)
    end
    raise "missed flake sound #{speed}× #{heard} vs #{counts}" unless heard==counts
    counts
  end
  def tracks(file, number)
    rows=voices("fracture")
    lines=File.readlines(file).grep(/^flakes /)
    raise "missing flake audio" unless lines.size==number
    lines.each do |line|
      speed,origin,frames,source,*heard=line.split.drop(1).map(&:to_i)
      check(rows,speed,origin,frames,source,-1,heard)
      puts "#{speed}× verified #{heard[0]} broken bonds, #{heard[1]} releases, #{heard[2]} metal taps and #{heard[3]} landings."
    end
  end
  def main
    rows=voices("fracture")
    chips=Films.read(".build/flakes.bin")
    damage=File.binread(".build/damage.bin").unpack("e*").each_slice(6).to_a
    cracks=damage.group_by { |e| e[1] }.values.sum { |t| t.last[2].to_i }
    raise "crack voice count" unless rows.count { |e| e[3]==0 }==cracks
    raise "release voice count" unless rows.count { |e| e[3]==1 }==chips.count { |f| f[0]==f[23] }
    sounds=rows.select { |e| e[3]==3 }.map { |e| e.take(3) }
    arrivals=chips.select { |f| f[29]>0 }.map { |f| f.values_at(19,1,2) }
    raise "return mismatch" unless sounds==arrivals.sort
    tracks("research/level.txt",4)
  end
  def closeup
    tracks("research/residue.txt",2)
    takes=File.readlines("research/flakes.txt").grep(/^take /)
    cues=File.binread(".build/flake_cues.bin").unpack("e*").each_slice(4).to_a
    raise "missing close-up" unless takes.size==5 && cues.size==5
    rows=voices("peel")
    counts=takes.each_with_index.map do |line,i|
      j,start,speed,source,part,*v=line.split.drop(1).map(&:to_f)
      raise "bad cut" unless [start,speed,source,part]==cues[i] && j==i && v.last>0
      check(rows,speed,start,288000,source,part,v.take(4))
    end
    raise "missing fracture" unless counts[0][0]>0 && counts[1][1]>0 && counts[3][3]==1 && counts[4][1]>8
    fall=Films.read(".build/fall.bin")
    raise "unrelated follow" unless fall.first[3]>=0 && fall.first[1]==cues[1][2] &&
      fall.first[0]==cues[2][0] && fall.first[2]==cues[3][3] && fall.last[19]>0
    # Green's theorem checks every exterior loop and hole against the
    # independently integrated area of the original connected component.
    segments=File.binread(".build/segments.bin").unpack("e*").each_slice(4).to_a
    shapes=File.binread(".build/shapes.bin").unpack("e*").each_slice(8).to_a
    raise "partial breakup" unless shapes.count { |s| s[7]==cues.last[2] }==counts[4][1]
    plates=[0,1].flat_map do |index|
      File.binread(".build/plate#{index}.bin").unpack("e*").each_slice(28).to_a
    end
    pieces=plates.select { |f| f[3]>0 }.group_by { |f| f.values_at(0,2) }
    raise "wrong set of outlines" unless pieces.keys.sort==shapes.map { |s| s.values_at(7,3) }.sort
    shapes.each do |first,n,reach,root,cx,cy,area,id|
      ring=segments[first.to_i,n.to_i]
      signed=ring.sum { |ax,ay,bx,by| (ax*by-ay*bx)*0.5 }
      cells=pieces.fetch([id,root])
      total=cells.sum do |f|
        a,b,c,d,e,g=f[4,6]
        ((c-a)*(g-b)-(d-b)*(e-a))*0.5
      end
      raise "incorrect centroid" unless (cells.sum { |f| f[10]*f[15] }/area-cx).abs<1e-6 &&
        (cells.sum { |f| f[11]*f[15] }/area-cy).abs<1e-6
      raise "incorrect contour" unless (signed*area-total).abs<total*1e-5 && ring.size==n &&
        ring.map { |e| e.take(2) }.tally==ring.map { |e| e.last(2) }.tally &&
        ring.all? { |x,y,_,_| Math.hypot(x,y)<reach }
    end
    puts "All five shots match, including the #{fall.last[30].round(2)} °C return and #{shapes.size} flake outlines."
  end
end
