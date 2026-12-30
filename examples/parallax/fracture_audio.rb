require_relative "films"
require_relative "mesh"

module FractureAudio
  module_function
  def events(burns,mesh,flakes)
    events=[]
    at=burns.to_h { |e| [e.take(2),e] }
    shapes=Mesh.fragments(mesh)
    Mesh.each_break(mesh) do |f,e,tick,work|
      id=f[0]
      b=at.fetch([tick,id])
      r=b[7]>0 ? b[7] : at.fetch([tick-1,id])[7]
      length=Mesh.edge_length(f,e)*r
      # Distinct bond id and energy even when a front branches during
      # the same tick. Negative identifiers cannot collide with flake ids.
      events<<[tick,id,-1-3*f[1]-e,0,*b[4,3],length,work,b[8,3].sum,0,b[2],1]
    end
    flakes.group_by { |f| f[1,2] }.each do |key,path|
      compact=shapes.fetch(key).first[19]
      touching=false
      path.each do |f|
        tick=f[0]
        mass=f[12,3].sum
        kind=nil
        v=f[28]
        temp=37+f[15]/(3.594*mass)
        if tick==f[23]
          kind=1
          work=(f[20]+f[21])*Math::PI*f[7]**2*1e9
          v=Math.sqrt(f[8,3].sum { |x| x*x })
        elsif f[29]>0
          kind=3
          tick=f[19]
          v=f[29]
          temp=f[30]
        elsif v>0 && !touching
          kind=2
        end
        # A sustained contact force is not a series of new collisions.
        touching=f[28]>0
        next unless kind
        work=0.5*mass*v*v if kind!=1
        events<<[tick,*key,kind,*f[4,4],work,mass,v,temp,compact]
      end
    end
    events.sort_by { |f| f.take(4) }
  end
end
