in Tureal

# TVG1. Breadth-first quadtree. Each fixed-size page holds a 33x33 grid
# with a one-sample halo for normals. Only the directory stays in RAM.
# Samples are normalized unsigned 16-bit elevations in little-endian order.
+ PageCook
  -> new(@depth,@heights)
    raise "Invalid page depth" if @depth < 0 || @depth > 8
    @side = (32 << @depth)+1
    raise "Invalid height samples" if @heights.size != @side*@side*2
    @count = ((1 << (2*@depth+2))-1) / 3
    @directory = u8[@count*6]

  -> sample(x,z)
    i = (z*@side+x)*2
    @heights[i]+256*@heights[i+1]

  -> store(data,i,n)
    data[i] = n%256
    data[i+1] = n / 256

  -> entry(i)
    @directory[i]+256*@directory[i+1]

  # Compare the actual midpoint against the coarser triangle it lies
  # on, using the same diagonal as the device index buffer. Summing the
  # largest errors down the chain gives a conservative displacement.
  -> deviation(x,z,k)
    worst = 0
    65.times ->(j)
      65.times ->(i)
        a = i%2
        b = j%2
        if a+b > 0
          u = x+i*k
          v = z+j*k
          delta = (2*sample(u,v)-sample(u-a*k,v+b*k)-sample(u+a*k,v-b*k)).abs
          worst = delta if delta > worst
    (worst+1) / 2

  -> emit(file,page,id,x,z,step)
    low = 65535
    high = 0
    error = 0
    if step > 1
      4.times ->(j)
        r = 6*(4*id+j+1)
        low = [low,entry(r)].min
        high = [high,entry(r+2)].max
        error = [error,entry(r+4)].max
      error = [65535,error+deviation(x,z,step / 2)].min
    35.times ->(j)
      v = z+(j-1)*step
      v = 0 if v < 0
      v = @side-1 if v >= @side
      35.times ->(i)
        u = x+(i-1)*step
        u = 0 if u < 0
        u = @side-1 if u >= @side
        h = sample(u,v)
        if step == 1 && i > 0 && i < 34 && j > 0 && j < 34
          low = h if h < low
          high = h if h > high
        store(page,2*(j*35+i),h)
    store(@directory,6*id,low)
    store(@directory,6*id+2,high)
    store(@directory,6*id+4,error)
    file.seek(8+@count*6+id*2450)
    raise "Short page write" if file.write(page) != 2450

  -> write(path)
    file = File.open(path,"wb")
    begin
      file.write("TVG1")
      file.write(@depth.to_s+"000")
      page = u8[2450]
      id = @count-1
      while id >= 0
        x = 0
        z = 0
        side = 1
        parent = id
        while parent > 0
          child = (parent-1)%4
          x += side*(child%2)
          z += side*(child / 2)
          side *= 2
          parent = (parent-1) / 4
        step = (1 << @depth) / side
        emit(file,page,id,x*32*step,z*32*step,step)
        id -= 1
      file.seek(8)
      raise "Short directory write" if file.write(@directory) != @directory.size
    ensure
      file.close
