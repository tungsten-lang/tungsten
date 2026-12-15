# Cover every possible first layer of a directed comparator network by
# smaller sets of required outputs. If a permutation of A is contained in
# B, a suffix sorting B would sort A in the same depth: route the input
# labels through that permutation, undoing reversed comparisons by swapping
# the two outgoing labels. Any residual output permutation fixes all sorted
# words (which occur in A), so it is the identity.
#
# This is exhaustive, including nonmaximal matchings. The width cap keeps
# enumeration to at most 35,696 matchings with at most 2,048 words each.
WASSAT_SORTING_COVER_WIDTH = 11

# Every adjacent pair of ranks must be connected by single-bit changes.
# This property survives wire permutations and matchings (monotone and
# weight preserving). Check it directly before encoding the suffix.
-> wassat_sorting_connected(words, n) (i8[] i64) bool
  return false if n < 2 || n > WASSAT_SORTING_COVER_WIDTH || words.size != 1<<n
  queue = i32[words.size]; seen = i32[words.size]
  k = 0
  while k < n
    root = words.size-(1<<(n-k))
    return false if words[root] == 0
    queue[0] = root; seen[root] = k+1
    head = 0; tail = 1
    while head < tail
      x = queue[head]; head += 1; b = 1
      while b < words.size
        y = x^b
        if words[y] != 0 && seen[y] != k+1 && (popcount(y) == k || popcount(y) == k+1)
          seen[y] = k+1; queue[tail] = y; tail += 1
        b <<= 1
    x = 0
    while x < words.size
      if words[x] != 0 && (popcount(x) == k || popcount(x) == k+1)
        return false if seen[x] != k+1
      x += 1
    k += 1
  words[words.size-1] != 0

+ WassatSortingCover
  ro :size, :matchings

  -> new(@n, @deadline)
    @span = 1<<@n; @capacity = 256
    @input = i32[@span]; @total = 0
    @size = 0; @matchings = 0
    @choices = i64[35697]; @link = i32[35697]; @head = i32[@span+1]
    @weight = i32[@span]; @pos = i32[@span]
    x = 1
    while x < @span
      @weight[x] = @weight[x>>1]+(x&1)
      @pos[x] = @pos[x>>1]+1
      x += 1
    @member = i32[@span]; @generation = 0
    @words = i32[@span*@capacity]; @length = i32[@capacity]
    @levels = i32[@capacity*(@n+1)]
    @ones = i32[@capacity*(@n+1)*@n]
    @domain = i32[@n]; @order = i32[@n]; @image = i32[@span]
    @prefix = i32[@span*@n]; @stamp = 0
    @effort = 0

  # Enumerate by pairing the least remaining wire or leaving it idle.
  # Store just the matching, bucketed by the number of distinct outputs.
  -> enumerate(rest, pairs) (i64 i64) bool
    if rest == 0
      return false if (@matchings & 127) == 0 && clock_ms() >= @deadline
      count = self.apply_layer(pairs,false)
      @matchings += 1
      @choices[@matchings] = pairs
      @link[@matchings] = @head[count]; @head[count] = @matchings
      return true
    a = rest & -rest; rest -= a
    return false unless self.enumerate(rest,pairs)
    bits = rest
    while bits != 0
      b = bits & -bits
      pair = @pos[b]<<(4*(@pos[a]-1))
      return false unless self.enumerate(rest-b,pairs|pair)
      bits -= b
    true

  -> apply_layer(pairs, store) (i64 bool) i64
    @generation += 1; count = 0; i = 0
    while i < @total
      x = @input[i]; q = pairs; bit = 1
      while q != 0
        j = q&15
        if j != 0 && (x&bit) != 0
          other = 1<<(j-1)
          x ^= bit|other if (x&other) == 0
        q >>= 4; bit <<= 1
      if @member[x] != @generation
        @member[x] = @generation
        @words[@span*@size+count] = x if store
        count += 1
      i += 1
    count

  -> histogram
    first = @size*(@n+1); k = 0
    while k <= @n
      @levels[first+k] = 0
      i = 0
      while i < @n
        @ones[(first+k)*@n+i] = 0; i += 1
      k += 1
    j = 0
    while j < @length[@size]
      x = @words[@size*@span+j]; p = first+@weight[x]
      @levels[p] += 1
      while x != 0
        bit = x & -x
        @ones[p*@n+@pos[bit]-1] += 1
        x -= bit
      j += 1
    0

  # Word weight and the number of ones and zeros in each column at that
  # weight are necessary filters only. Check the actual images below.
  -> domains(a) (i64) bool
    left = a*(@n+1); right = @size*(@n+1)
    k = 0
    while k <= @n
      return false if @levels[left+k] > @levels[right+k]
      k += 1
    total = 0; j = 0
    while j < @n
      bits = 0; i = 0
      while i < @n
        k = 1
        while k < @n
          diff = @ones[(right+k)*@n+j]-@ones[(left+k)*@n+i]
          break if diff < 0 || diff > @levels[right+k]-@levels[left+k]
          k += 1
        bits |= 1<<i if k == @n
        i += 1
      return false if bits == 0
      @domain[j] = bits; total |= bits
      p = j
      while p > 0 && @weight[@domain[@order[p-1]]] > @weight[bits]
        @order[p] = @order[p-1]; p -= 1
      @order[p] = j
      j += 1
    total == @span-1

  -> embed(a, depth, rest) (i64 i64 i64) bool
    return true if depth == @n
    @effort += 1
    return false if @effort >= 10000000
    j = @order[depth]; bits = @domain[j]&rest
    while bits != 0
      bit = bits & -bits; bits -= bit
      i = @pos[bit]-1
      p = 0
      while p < @length[a]
        x = @words[a*@span+p]
        y = (@image[p] & ((1<<depth)-1)) | (((x>>i)&1)<<depth)
        break if @prefix[@span*depth+y] != @stamp
        @image[p] = y; p += 1
      if p == @length[a]
        return true if self.embed(a,depth+1,rest-bit)
    false

  -> covered(a) (i64) bool
    return false unless self.domains(a)
    @stamp += 1
    p = 0
    while p < @length[@size]
      x = @words[@size*@span+p]
      y = 0; k = 0
      while k < @n
        y |= ((x>>@order[k])&1)<<k
        @prefix[@span*k+y] = @stamp
        k += 1
      p += 1
    self.embed(a,0,@span-1)

  # Choose a chain of sorted words maximizing the total number of leading
  # zeros and trailing ones. Those wires need no signal variables.
  -> ordered(a)
    best = i32[@span]; via = i32[@span]
    result = i8[@span]; p = 0
    while p < @length[a]
      result[@words[a*@span+p]] = 1; p += 1
    x = 1
    while x < @span
      if result[x] != 0
        score = -1; choice = 0; bits = x
        while bits != 0
          b = bits & -bits; bits -= b
          if result[x-b] != 0 && best[x-b] >= score
            choice = b; score = best[x-b]
        return nil if choice == 0
        p = 0
        while p < @length[a]
          y = @words[a*@span+p]
          score += 1 if (x&y) == x || (x&y) == y
          p += 1
        best[x] = score; via[x] = choice
      x += 1
    x = @span-1; i = 0
    while x != 0
      @order[i] = @pos[via[x]]-1
      x -= via[x]; i += 1
    ordered = i8[@span]; p = 0
    while p < @length[a]
      x = @words[a*@span+p]; y = 0; i = 0
      while i < @n
        y |= ((x>>@order[i])&1)<<i; i += 1
      ordered[y] = 1; p += 1
    ordered

  -> build(words) (i8[]) bool
    return false if @total != 0 || @n < 2 || @n > WASSAT_SORTING_COVER_WIDTH || words.size != @span
    x = 0
    while x < @span
      # Add all sorted words for free. Every directed layer fixes them.
      if words[x] != 0 || (x | (x-1)) == @span-1 || x == 0
        @input[@total] = x; @total += 1
      x += 1
    return false unless self.enumerate(@span-1,0)
    count = 1
    while count <= @span
      id = @head[count]
      while id != 0
        return false if @size == @capacity || @effort >= 10000000
        return false if (id & 31) == 0 && clock_ms() >= @deadline
        @length[@size] = self.apply_layer(@choices[id],true)
        self.histogram
        a = 0
        while a < @size && !self.covered(a)
          a += 1
        @size += 1 if a == @size
        id = @link[id]
      count += 1
    @size > 0 && clock_ms() < @deadline
