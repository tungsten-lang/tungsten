in Meridian

# The camera follows the outer brass cage through the close pass.
# Playback and stills use exactly the same orbital transforms.
+ Constellation
  -> .moon(t,i)
    a = t*(i+2)*~0.07+i*~2.09439510239
    [~2.18*Math.cos(a),~2.68+~2.18*Math.sin(a),~1.10+~0.16*Math.sin(2*a),a]

  -> .camera(lens,t)
    # Fold the return half of the thirty-second loop into a wide arc.
    az = ~0.20943951*t
    target = moon(t,2)
    k = [[(~6.0-(t-~8.5).abs) / ~4.5,0].max,1].min
    k = k*k*(3-2*k)
    x = target[0]*k
    y = ~2.57+(target[1]-~2.57)*k
    z = target[2]*k
    dx = (1-k)*~2.65*Math.sin(2*az)+k*~0.29*Math.cos(az)
    dy = (1-k)*~1.1*Math.sin(az)-k*~0.28
    dz = (1-k)*(~7.82+~0.58*Math.cos(az))+k*~1.95
    lens.look(x+dx,y+dy,z+dz,x,y,z,~39.0)

  -> .legend(ui,tower,phase,ranges)
    p = tower.pages
    x = 52
    y = ui.h-161
    w = 958
    gold = 0xffcb7dff
    mint = 0x90e9e4ff
    white = 0xfff5e0ff
    total = p.triangles*p.active_placements
    kept = p.placed_triangles
    if ranges
      total = tower.source_ranges
      kept = tower.index_ranges
    ratio = total > 0 ? (100*(total-kept) / total.to_f).round : 0
    ui.box(x,y,w,114,0x06131df5)
    ui.box(x,y,4,114,gold)
    ui.cap(x+24,y+22,"CONSTELLATION    /    [p.active_placements] COPIES",gold)
    ui.text(x+22,y+52,phase,31,white,2)
    ui.line(x+324,y+20,x+324,y+94,1,0x315061ff)
    ui.cap(x+352,y+20,ranges ? "PAGE RANGES" : "SHARED TRIS",gold)
    ui.cap(x+565,y+20,ranges ? "SUBMITTED" : "SELECTED TRIS",mint)
    ui.cap(x+794,y+20,"SAVED",mint)
    ui.text(x+352,y+47,ui.grouped(total),25,white,1)
    ui.text(x+565,y+47,ui.grouped(kept),25,white,1)
    ui.text(x+794,y+47,"[ratio]%",25,mint,1)
    ui.box(x+352,y+87,568,4,0x254356ff)
    ui.box(x+352,y+87,568*kept / total,4,mint) if total > 0
