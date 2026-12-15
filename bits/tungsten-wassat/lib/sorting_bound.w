# Opt-in refutation of comparator networks. In an interval padded with
# leading zeros and trailing ones, the external wires never change. Any
# model would therefore induce a network on that interval alone.
use sorting_projection
use sorting_suffix

-> wassat_sorting_interval(vectors, count, n, width, work) (i32[] i64 i64 i64 i64[]) i8[]
  inputs = i8[1<<width]
  work[7] = 0
  largest = 0; offset = 0
  while offset+width <= n
    prefix = (1<<offset)-1; suffix = (1<<(n-width-offset))-1
    size = 0; i = 0
    while i < count
      x = vectors[i]
      size += 1 if (x&prefix) == 0 && (x>>(offset+width)) == suffix
      i += 1
    if size > largest
      largest = size; work[7] = offset
    offset += 1
  offset = work[7]
  prefix = (1<<offset)-1; suffix = (1<<(n-width-offset))-1
  i = 0
  while i < count
    x = vectors[i]
    if (x&prefix) == 0 && (x>>(offset+width)) == suffix
      mask = (x>>offset) & ((1<<width)-1)
      inputs[mask] = 1 if mask != 0 && (mask | (mask-1)) != (1<<width)-1
    i += 1
  inputs

-> wassat_sorting_prepare(f, deadline, work)
  return nil if work.size < 9 || !f.has_key?("flat_ncl") || f["flat_lits_bits"] == 32
  i = 0
  while i < 9
    work[i] = 0; i += 1
  nv = f["nvars"]
  return nil if nv < 16 || nv > 250000
  owners = i32[nv+1]; m = i64[32]
  decoded = wassat_sorting_decode(f,m,i64[2],deadline,owners)
  return nil if decoded == nil || m[1] < 3
  width = m[0] < WASSAT_SORTING_COVER_WIDTH ? m[0] : WASSAT_SORTING_COVER_WIDTH
  work[0] = width
  inputs = wassat_sorting_interval(decoded["vectors"],m[4],m[0],width,work)
  proof = WassatSortingProjection.new(f,m,deadline,work)
  return nil unless proof.check(f,decoded["allowed"],owners,inputs,work[7],width)
  return nil if work[1] == 0
  cover = WassatSortingCover.new(width,deadline)
  return nil unless cover.build(inputs)
  work[3] = cover.size
  { "cover": cover, "depth": m[1]-1, "inputs": inputs, "selectors": decoded["allowed"],
    "owners": owners, "width": m[0] }

# Build each arena on the coordinator thread. A worker writes only its
# private slab and telemetry. A satisfying assignment to a suffix has no
# meaning for the original CNF and never leaves this job.
+ WassatSortingCase
  -> new(core, @deadline, threaded)
    n = core["nvars"]
    @solver = Wassat.from_flat_kissat(n,wassat_raw_artifact(core,n))
    @solver.enable_chrono
    @solver.enable_shrink
    @solver.enable_target_stable_only
    @solver.enable_fixed_caps if threaded
    @slab = i64[n+8]; @stats = i64[7]

  -> run
    limit = 0
    while clock_ms() < @deadline
      @solver.solve_slab(@slab,0,10000,false)
      @solver.export_telemetry(@stats,0)
      limit += 10000
      break if @slab[0] != 0 || @stats[0] != limit
    0

  -> collect(work)
    @solver.release_arenas
    work[4] += @stats[0]; work[5] += @stats[1]; work[6] += @stats[2]
    work[8] += 1 if @slab[0] == -1
    @slab[0] == -1

-> wassat_sorting_case(words, width, depth, deadline, workers)
  return nil if clock_ms() >= deadline || width < 3 || width > WASSAT_SORTING_COVER_WIDTH
  return nil if depth < 2 || depth > 9
  encoder = WassatSortingSuffix.new(width,depth)
  core = encoder.encode(words,deadline)
  return nil if core == nil || clock_ms() >= deadline
  return nil if workers > 1 && !wassat_race_memory_fits?(core,workers,0)
  WassatSortingCase.new(core,deadline,workers > 1)

-> wassat_sorting_batch(jobs, work)
  handles = []
  ok = jobs.size > 0
  begin
    jobs.each -> (job)
      if jobs.size == 1
        job.run
      else
        handles.push(Thread.new -> job.run)
  ensure
    handles.each -> (h)
      z = h.join
    jobs.each -> (job)
      ok = false unless job.collect(work)
  ok

-> wassat_sorting_bound(f, deadline, work, workers = 1)
  return false if workers < 1 || workers > 4
  workers = 1 if wassat_sequential?
  task = wassat_sorting_prepare(f,deadline,work)
  return false if task == nil
  cover = task["cover"]
  i = 0
  while i < cover.size
    count = workers.min(cover.size-i)
    jobs = []
    while jobs.size < count
      words = cover.ordered(i)
      job = words == nil ? nil : wassat_sorting_case(words,work[0],task["depth"],deadline,count)
      if job == nil
        jobs.each -> (pending)
          z = pending.collect(work)
        return false
      jobs.push(job)
      i += 1
    return false unless wassat_sorting_batch(jobs,work)
    wassat_prof_note("sorting_bound refuted=[i] total=[cover.size] conflicts=[work[4]]") if env("WASSAT_PROFILE") == "1"
  i > 0 && work[8] == cover.size
