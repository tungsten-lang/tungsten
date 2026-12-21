# Optional serial checking of an edited file. Like the module cache, this
# lives in the user's trusted local build store. Only retain the last
# successful revision. A bad or missing record is a cache miss.
+ DeclarationCache
  ro :hits, :checked

  -> new(dir, path, source, toolchain, prelude)
    @path = dir + "/file-" + Digest.sha256(Dir.pwd + "/" + path) + ".satc"
    @lines = source.split("\n")
    @scope = Digest.sha256("decl-1:" + toolchain + ":" + prelude)
    @old = {}
    @rows = []
    @hits = 0
    @checked = 0
    begin
      if File.exist?(@path)
        File.read(@path).split("\n").each -> (line)
          fields = line.split("\t")
          if fields.size < 3 || fields[0] != "D1"
            next
          data = arr_sub(fields, 2, fields.size - 2)
          if fields[1] == Digest.sha256(data.join("\t"))
            tags = arr_sub(data, 1, data.size - 1)
            if auto_registration_error(tags) == nil
              @old[data[0]] = tags
    rescue unreadable
      @old = {}

  # Use parser boundaries, including the complete tactic block. Nested
  # command groups may themselves import modules. Bypass from there on.
  -> prepare(cmds, i)
    c = cmds[i]
    start = c.line - 1
    stop = i + 1 < cmds.size ? cmds[i + 1].line - 1 : @lines.size
    if start < 0 || stop <= start || stop > @lines.size || !c.sub_cmds.empty?()
      return false
    @source = Digest.sha256(arr_sub(@lines, start, stop - start).join("\n"))
    true

  -> command(sig)
    @scope = Digest.sha256(@scope + ":" + @source + ":" + sig)

  # Re-elaborate every statement. Include the full typed term as well as
  # source in the key, even if the same spelling resolves differently.
  -> lookup(k, c, statement, names)
    writer = SatcWriter.new
    writer.enc_tm(statement)
    writer.add_hyp_names(c.name, names)
    @interface = Digest.sha256(writer.serialize(c.text.to_s + ":" + c.is_private.to_s))
    @key = Digest.sha256(@scope + ":" + @interface + ":" + @source)
    tags = @old[@key]
    if tags == nil
      @checked += 1
      return nil
    @hits += 1
    k.restore_thm(statement, tags)

  # Subsequent declarations depend on the earlier statements and their
  # trust tags. Changing just a proof does not invalidate later proofs.
  -> record(th)
    tags = th.tags.map -> (tag) satc_esc(tag)
    @scope = Digest.sha256(@scope + ":" + @interface + ":" + tags.join("\t"))
    if auto_registration_error(th.tags) == nil
      data = ([@key] + tags).join("\t")
      @rows.push("D1\t" + Digest.sha256(data) + "\t" + data)

  -> save
    if @rows.empty?() || @checked == 0
      return
    begin
      File.mkdir_p(path_dirname(@path))
      File.atomic_write(@path, @rows.join("\n") + "\n")
    rescue unwritable
      0
