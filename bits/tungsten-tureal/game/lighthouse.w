in Tidelight

+ Lighthouse
  -> .draw(mesh,x,y,z,lit,full = true)
    mesh.taper(x,y,z,~0.47,~0.42,~0.16,8,0x4c5266ff)
    mesh.taper(x,y + ~0.16,z,~0.33,~0.2,~1.26,12,0xffebc5ff)
    mesh.taper(x,y + ~0.69,z,~0.285,~0.25,~0.33,12,0xcb553aff)
    mesh.taper(x,y + ~1.39,z,~0.36,~0.35,~0.1,12,0x26364bff)
    mesh.taper(x,y + ~1.49,z,~0.23,~0.23,~0.32,8,lit ? 0xffeb72fa : 0x43637aff)
    4.times ->(k)
      a = k * ~1.5707963
      mesh.block(x + Math.cos(a) * ~0.23,y + ~1.49,z + Math.sin(a) * ~0.23,~0.045,~0.34,~0.045,0x26364bff)
    mesh.taper(x,y + ~1.81,z,~0.345,~0.06,~0.26,8,0xd64f34ff)
    mesh.taper(x,y + ~2.07,z,~0.033,~0.02,~0.18,6,0xffc254ff)
    return if !full
    iron = 0x1c3446ff
    brass = 0xdf9a45ff
    mesh.taper(x,y+~0.144,z,~0.465,~0.376,~0.097,16,0x787177ff)
    mesh.taper(x,y+~0.235,z,~0.357,~0.354,~0.061,16,iron)
    mesh.taper(x,y+~0.664,z,~0.294,~0.293,~0.036,16,0x993427ff)
    mesh.taper(x,y+~1.027,z,~0.259,~0.253,~0.033,16,0x993427ff)
    mesh.taper(x,y+~1.274,z,~0.219,~0.344,~0.118,16,0xab9e8aff)
    mesh.taper(x,y+~1.451,z,~0.377,~0.377,~0.029,16,brass)
    mesh.taper(x,y+~1.79,z,~0.294,~0.359,~0.053,16,iron)
    mesh.taper(x,y+~2.031,z,~0.121,~0.09,~0.049,12,iron)
    16.times ->(k)
      a = k*~0.392699082
      b = (k+1)*~0.392699082
      vx = Math.cos(a)
      vz = Math.sin(a)
      px = x+~0.348*vx
      pz = z+~0.348*vz
      mesh.taper(px,y+~1.476,pz,~0.014,~0.011,~0.158,5,iron)
      [~1.556,~1.62].each ->(h)
        u = x+~0.348*Math.cos(b)
        v = z+~0.348*Math.sin(b)
        p = [px,y+h,pz]
        q = [px,y+h+~0.015,pz]
        r = [u,y+h+~0.015,v]
        s = [u,y+h,v]
        mesh.quad(p,q,r,s,iron)
        mesh.quad(s,r,q,p,iron)
      if k%4 == 2
        mesh.block(x+~0.16*vx,y+~1.477,z+~0.16*vz,~0.029,~0.332,~0.029,iron)
      if k%4 == 0
        dx = vx.abs > ~0.5
        [~0.458,~1.094].each ->(h)
          d = h < ~1.0 ? ~0.297 : ~0.231
          mesh.block(x+vx*d,y+h,z+vz*d,dx ? ~0.042 : ~0.096,~0.145,dx ? ~0.096 : ~0.042,iron)
          mesh.block(x+vx*(d+~0.024),y+h+~0.021,z+vz*(d+~0.024),dx ? ~0.013 : ~0.057,~0.098,dx ? ~0.057 : ~0.013,lit ? 0xf9c468fe : 0x6ba5aeff)
