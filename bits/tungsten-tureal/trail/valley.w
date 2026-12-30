use ../lib/hex_grid
in Platte

# All randomness is addressed by cell or week, never by draw order.
# Exploring a different route cannot reroll next week's weather.
+ Valley
  ro :grid, :land, :height, :seed, :fort, :start, :rival, :sites, :banks, :origins

  -> new(@seed)
    raise "Seed out of range" if @seed < 1 || @seed > 999999
    @grid = Tureal:HexGrid.new(6)
    @land = []
    @height = []
    @banks = []
    @start = @grid.index(0,0)
    @fort = @grid.index(-3,-1)
    @rival = @grid.index(4,0)
    @origins = [@start,@grid.index(-3,2),@grid.index(1,-3),@grid.index(3,2)]
    @sites = {@origins[1] => "Axle", @origins[2] => "Smith", @origins[3] => "Coffee"}
    @grid.count.times ->(i)
      n = roll(i,3)
      @land.push(n < 28 ? "Pines" : (n < 44 ? "Bluff" : "Prairie"))
    # One uninterrupted river. The three bends follow hex edges.
    13.times ->(j)
      q = j-6
      r = q < -3 ? 1 : (q < -1 ? 0 : (q < 3 ? -1 : -2))
      @land[@grid.index(q,r)] = "River"
    [@start,@fort,@rival,@grid.index(1,0),@grid.index(0,1),@grid.index(1,1),@grid.index(-2,2),@grid.index(-2,1)].each ->(i) @land[i] = "Prairie"
    @sites.keys.each ->(i) @land[i] = "Prairie"
    @land[@grid.index(-1,0)] = "Pines"
    @land[@grid.index(-1,1)] = "Bluff"
    @land[@grid.index(2,0)] = "Pines"
    @land[@grid.index(0,-2)] = "Bluff"
    @grid.count.times ->(i)
      @banks.push(@grid.neighbors(i).any?(->(n) @land[n] == "River"))
      rise = @land[i] == "Bluff" ? ~0.34 : ~0.0
      @height.push(@land[i] == "River" ? ~0.12 : ~0.29+rise+roll(i,7)*~0.0012)

  -> roll(i,stream)
    k = (@seed*127+i*3623+stream*1277+17)%1000003
    k = (k*k*31+173)%1000003
    (k*k+43*k+stream)%100
