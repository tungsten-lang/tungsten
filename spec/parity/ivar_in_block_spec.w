# Fill a complete allocation bucket. A slot discovered after allocation
# can appear to work when the allocator happens to leave padding.
+ BlockLayout
  -> new
    @one = 1
    @two = 2
    @three = 3
    @four = 4
    @five = 5
    @six = 6
    @seven = 7
    @eight = 8
    [4,5].each ->(n)
      @chosen = n if n == 5
    raise "Block write lost" if @chosen != 5

BlockLayout.new
<< "PASS slot allocated for an instance variable first assigned inside a block"
