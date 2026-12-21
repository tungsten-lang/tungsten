in Tureal

# The directory contains links, payload sizes, bounds and simplification
# error. Validate a single rooted binary tree before reading any payload.
+ ClusterTree
  ro :count, :triangles, :nodes, :path, :max_page

  -> bytes(id)
    p = @nodes[id]
    36*p[2]+6*p[3]

  -> uint(p)
    @bytes.byte_at(p)+256*@bytes.byte_at(p+1)+65536*@bytes.byte_at(p+2)+16777216*@bytes.byte_at(p+3)

  -> real(p)
    bits = uint(p)
    raise "Non-finite cluster bound" if (bits & 0x7f800000) == 0x7f800000
    raw_bits_to_f32(bits ## u32) ## f64

  -> new(@path)
    @nodes = [nil]
    @max_page = 0
    File.open(@path,"rb") ->(file)
      @bytes = file.read(12)
      raise "Invalid cluster header" if @bytes == nil || @bytes.size != 12 || @bytes.slice(0,4) != "TMG1"
      @count = uint(4)
      @triangles = uint(8)
      offset = 12+44*@count
      size = file.size
      raise "Invalid cluster count" if @count < 1 || @count > 1048575 || offset >= size
      @bytes = file.read(@count*44)
      raise "Short cluster directory" if @bytes.size != 44*@count
      used = {}
      @count.times ->(i)
        p = 44*i
        l = uint(p)
        r = uint(p+4)
        n = uint(p+8)
        t = uint(p+12)
        raise "Invalid mesh size" if n < 3 || n > 65535 || t < 1 || t > 65535
        center = []
        radius = ~0.0
        3.times ->(j)
          lo = real(p+16+4*j)
          hi = real(p+28+4*j)
          raise "Invalid cluster bounds" if hi < lo || lo < -~1.0e12 || hi > ~1.0e12
          center.push((lo+hi)*~0.5)
          radius += (hi-lo)*(hi-lo)
        error = real(p+40)
        raise "Invalid cluster error" if error < 0
        coverage = t
        if l != 0 || r != 0
          raise "Invalid child" if l < 1 || r < 1 || l > i || r > i || l == r || used[l] || used[r]
          used[l] = true
          used[r] = true
          coverage = @nodes[l][8]+@nodes[r][8]
        @nodes.push([l,r,n,t,offset,center,Math.sqrt(radius)*~0.5,error,coverage])
        amount = 36*n+6*t
        @max_page = amount if i+1 < @count && amount > @max_page
        offset += amount
      raise "Incomplete cluster tree" if offset != size || used.size != @count-1 || @nodes.last[8] != @triangles
    @bytes = nil
