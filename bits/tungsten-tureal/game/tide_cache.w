use ../lib/stream
in Tidelight

# One inactive ground upload per sector and detail level. Other geometry
# shares the same active slots at both tides. The mesh pool accounts for
# CPU mirrors separately and can discard them without retiring a version.
+ TideCache
  ro :reserve, :hits, :misses, :restored

  -> new(@mesh)
    @reserve = Tureal:DetailReserve.new(8*1024*1024)
    @versions = {}
    reset()

  -> reset
    @hits = 0
    @misses = 0
    @restored = 0

  -> release(slot)
    prior = @versions.delete(slot)
    @mesh.upload(prior[0]) if prior != nil

  -> discard(slot)
    release(slot) if @reserve.take(slot)

  -> resize(bytes)
    @reserve.resize(bytes).each ->(slot) release(slot)

  -> clear
    limit = @reserve.limit
    resize(0)
    resize(limit)

  -> lookup(slot)
    @versions[slot]

  # Swap the ready upload into the live slot. A change in tide can
  # change the number of vertices and whether a shadow index exists.
  -> activate(slot,spare,count,boxes)
    bytes = count*108+@mesh.sun_index_bytes(slot)
    @mesh.exchange(slot,spare)
    if @reserve.take(slot)
      @hits += 1
      @restored += @versions[slot][1]
    else
      @misses += 1
    @versions[slot] = [spare,count,boxes]
    @reserve.keep(slot,bytes).each ->(old) release(old)
