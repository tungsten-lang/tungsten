-> residual(image,ideal,last,prior,n,change) (u8[] u8[] u8[] u8[] i64 i64) i64
  sum = 0 ## i64
  i = 0 ## i64
  while i < n
    c = 0 ## i64
    while c < 3
      delta = image[i+c]-ideal[i+c]
      if change != 0
        delta -= last[i+c]-prior[i+c]
      sum += delta*delta
      c += 1
    i += 4
  sum

-> accuracy(film,scene,w,h,&)
  total = w*h*3
  labels = ["Reference","Spatial","Previous","Reconstructed"]
  errors = [0,0,0,0]
  change = [0,0,0,0]
  # Cover the full jitter cycle twice, at two different camera speeds.
  [~1.0,~7.5].each_with_index ->(t,k)
    ideal = []
    labels.each_with_index ->(mode,index)
      film.antialias(index >= 2)
      film.reconstruct(index == 3)
      film.supersample(index == 0 ? 5 : 1)
      film.reset_history
      last = nil
      20.times ->(i)
        j = i-12
        yield k,t+j / ~30.0,i,index
        if j >= 0
          pixels = u8[w*h*4]
          raise "Readback" if !ccall("w_tu_read_rgba",pixels)
          if index == 0
            ideal.push(pixels)
          else
            errors[index] += residual(pixels,ideal[j],pixels,ideal[j],w*h*4,0)
            if j > 0
              change[index] += residual(pixels,ideal[j],last,ideal[j-1],w*h*4,1)
          last = pixels
          if j == 0 || j == 7
            raise "Snapshot" if !ccall("w_tu_capture","build/[scene]-[k]-[j]-[mode].png")
        ccall("w_tu_end")
  labels.each_with_index ->(name,i)
    if i > 0
      color = Math.sqrt(errors[i] / (16*total).to_f)
      motion = Math.sqrt(change[i] / (14*total).to_f)
      << "[scene] [name] [w]x[h] 16 frames RGB RMSE [color], frame difference RMSE [motion]"
  raise "Reconstruction error" if errors[3] >= errors[2] || change[3] >= change[2]
