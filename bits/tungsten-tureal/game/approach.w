in Tidelight

# An upcoming cut admits the same chunks it would have without a hint.
# Build one mesh or one lighting batch at a time, after the live frame.
+ Approach
  ro :job, :ready, :frames, :built, :origin, :layers

  -> new(@coast,camera,@key,@origin)
    @field = @coast.scene.irradiance
    @history = @field.history
    @frames = 0
    @built = 0
    @layers = 0
    @ready = @history.request(@origin,@field.pitch)
    @job = nil
    if !@ready
      @job = @history.stage(@origin,@field.pitch,@field.extended)
      stream = @coast.stream
      demand = Tureal:DetailDemand.new(stream,camera,@coast.scene.lod_enabled,@coast.padding)
      @changes = demand.changes(@coast.stream_budget)
      @queue = []
      @changes.each ->(id,full)
        @queue.push(id) if full && !stream.reserve.includes?(id)

  -> matches(key)
    return false if key != @key || @history != @field.history
    return @history.lookup(@origin,@field.pitch) != nil if @ready
    @job != nil && @job == @history.staging

  -> step
    return if @ready || @job == nil || @field.voxels > 0
    @frames += 1
    if @queue.size > 0
      id = @queue.shift
      if @coast.stage_chunk(id)
        @built += 1
      else
        # A tight reserve can still prepare the overview and patch the
        # affected cells when the new detail arrives.
        @changes.delete(id)
      return
    if @job.batch == 8
      @ready = @field.prefetch(@coast.scene,@job)
      return
    begin
      @changes.each ->(id,full)
        sector = @coast.sectors[id]
        sector.predict(@job.record,!full) if @job.batch == 0
        sector.show(full)
        sector.predict(@job.record,!full) if @job.batch == 0
      @field.prefetch(@coast.scene,@job)
      @layers = @job.batch*3
    ensure
      @changes.each ->(id,full) @coast.sectors[id].show(!full)
