# Only the process and toolchain digest survive between jobs. A theorem
# from a previous import must never become a premise of the next one.
# Bound the lifetime even for programs running with the GC disabled.
SATC_BATCH_SIZE = 16

-> satc_build_one(root, cur_dir, name, mode)
  s = Session.new(root)
  s.in_subbuild = true
  s.suppress_stdout = true
  s.load_prelude
  if s.failures > 0
    return false
  s.prelude_mode = mode.slice(0, 1) == "P"
  s.quiet = mode.slice(1, 1) == "Q"
  s.current_dir = cur_dir
  s.run_import(name)
  s.failures == 0

# One outstanding request per worker in a private directory. Publish
# requests and completions atomically. No paths enter a shell command.
-> satc_worker(root, prefix)
  seq = 0
  while seq < SATC_BATCH_SIZE
    path = prefix + "." + seq.to_s
    idle = 0
    while !File.exist?(path)
      if idle >= 6000 || File.exist?(prefix + ".stop")
        return 0
      sleep(~0.005)
      idle += 1
    fields = File.read(path).split("\t")
    if fields.size != 3
      return 1
    ok = satc_build_one(root, satc_unesc(fields[0]), satc_unesc(fields[1]), fields[2])
    File.atomic_write(path + ".done", ok ? "ok" : "failed")
    if !ok
      return 1
    seq += 1
  0

+ SatcWorker
  ro :prefix
  -> new(@prefix, argv)
    @seq = 0
    @process = Process.spawn(argv)
    @path = nil

  -> submit(item)
    @path = @prefix + "." + @seq.to_s
    File.atomic_write(@path, satc_esc(item[0]) + "\t" + satc_esc(item[1]) + "\t" + item[2])
    @seq += 1

  -> poll
    done = @path + ".done"
    if !File.exist?(done) && @process.poll == nil
      return nil
    ok = File.exist?(done) && File.read(done) == "ok"
    File.rm(done)
    File.rm(@path)
    @path = nil
    ok

  -> available?
    @seq < SATC_BATCH_SIZE && @process.poll == nil

  -> close
    if @path != nil && @process.poll == nil
      @process.kill
    if @process.poll == nil
      File.atomic_write(@prefix + ".stop", "stop")
    @process.wait
    if @path != nil
      File.rm(@path + ".done")
      File.rm(@path)
    File.rm(@prefix + ".stop")

# Use the same scheduler for a single lane, parallel lanes and the
# one-shot fallback for interpreted and externally selected checkers.
+ SatcQueue
  ro :starts

  -> new(@session, @nodes, deps)
    @ready = []
    @parents = {}
    @remaining = {}
    @starts = 0
    @idle = []
    @running = []
    @dir = nil
    @built = 0
    @nodes.keys.sort.each -> (key)
      ds = deps[key] || []
      @remaining[key] = ds.size
      if ds.empty?()
        @ready.push(key)
      ds.each -> (child)
        if @parents[child] == nil
          @parents[child] = []
        @parents[child].push(key)

  -> finish(key, ok)
    if !ok || !File.exist?(@nodes[key][3])
      return
    @built += 1
    ps = @parents[key]
    if ps != nil
      ps.each -> (p)
        @remaining[p] -= 1
        if @remaining[p] == 0
          @ready.push(p)

  -> start(key)
    item = @nodes[key]
    if File.exist?(item[3])
      finish(key, true)
      return
    if @dir == nil
      argv = @session.satc_builder_argv(item[0], item[1], item[2])
      if argv == nil
        finish(key, false)
        return
      @running.push([key, Process.spawn(argv)])
      @starts += 1
      return
    worker = nil
    while !@idle.empty?() && worker == nil
      w = @idle.pop
      if w.available?
        worker = w
      else
        w.close
    if worker == nil
      prefix = @dir + "/lane" + @starts.to_s
      @starts += 1
      worker = SatcWorker.new(prefix, [System.executable_path, "--satc-worker", @session.root, prefix])
    @running.push([key, worker])
    worker.submit(item)

  -> run(jobs)
    exe = System.executable_path
    custom = Env.get("SATORI_BIN")
    if @nodes.size > 1 && exe != nil && exe != "" && !satc_runs_from_source?(exe) && (custom == nil || custom == "")
      File.mkdir_p(@session.satc_mod_dir)
      @dir = ccall("__w_mkdtemp_in", @session.satc_mod_dir, "workers")
    head = 0
    begin
      while head < @ready.size || !@running.empty?()
        while @running.size < jobs && head < @ready.size
          start(@ready[head])
          head += 1
        pending = []
        @running.each -> (entry)
          key, worker = entry
          status = worker.poll
          if status == nil
            pending.push(entry)
          elsif @dir == nil
            finish(key, status == 0)
          else
            finish(key, status)
            if status && worker.available?
              @idle.push(worker)
            else
              worker.close
        if pending.size == @running.size && !pending.empty?()
          sleep(~0.005)
        @running = pending
    ensure
      @running.each -> (entry)
        if @dir == nil
          entry[1].kill
          entry[1].wait
        else
          entry[1].close
      @idle.each -> (worker) worker.close
      if @dir != nil
        File.rmdir(@dir)
    # Dependants blocked by a failed prerequisite are also unfinished.
    [@built, @nodes.size - @built, jobs]
