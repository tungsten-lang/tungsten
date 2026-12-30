# A second level below the exact LTO object cache. A snapshot holds the
# workers' unlinked functions for one module shape. All globals, reachability,
# order, addresses, relocation resolution and the final link are recomputed.
# The snapshot is only a hint. A concurrent writer can cost hits, never
# supply unchecked code. No per-function files or new runtime dependencies.
+ LLA64Reuse
  -> new
    @parts = []
    @count = 0

  -> configure(dir, flags)
    @dir = dir
    @flags = cinder_object_checksum(flags)

  # The emitter names internal functions by content. An edit changes the
  # spelling in both the header and hidden alias. Keep the definition slot
  # and ABI in the shared key and the exact spelling in the local digest.
  -> definition(start, finish, sid, line, at, lp)
    hdr = line
    if at >= 0 && lp == at + 14 && line.slice(at, 6) == "@__wy_"
      hdr = line.slice(0, at) + line.slice(lp, cinder_blen(line) - lp)
    @parts.push([start, finish, sid, hdr, nil])
    @count += 1

  -> alias_line(start, finish, name, target)
    @parts.push([start, finish, -1, name, target])

  # Recognize a nonempty decimal field followed by the exact delimiter.
  -> count_end(ctx, first, stop, delim)
    p = first
    while p < stop
      b = ll_load_u8_raw(ctx.src_ptr, p)
      break if b < 48 || b > 57
      p += 1
    n = cinder_blen(delim)
    return nil if p == first || p + n > stop || ctx.src.slice(p, n) != delim
    p

  # Return the variable byte range of a generated global and whether it
  # can affect instructions. Keep all other bytes (including alignment,
  # linkage, array element types and ordinary global data) in the shape.
  -> variable_field(ctx, start, stop)
    size = stop - start
    # Inspect only a bounded prefix, even for a megabyte-sized slab.
    line = ctx.src.slice(start, size < 160 ? size : 160)
    slab = "@__static_slab = private constant \["
    table = "@.ic = internal thread_local global \["
    private_array = " = private unnamed_addr constant \["
    if line.starts_with?(slab)
      first = start + cinder_blen(slab)
      delim = " x i8\] c\""
      p = count_end(ctx, first, stop, delim)
      return nil if p == nil
      suffix = "\", align 32"
      last = stop - cinder_blen(suffix)
      return nil if last < p + cinder_blen(delim) || ctx.src.slice(last, cinder_blen(suffix)) != suffix
      return [first, last, true]
    if line.starts_with?(table)
      # Code addresses .ic symbolically. The TLS allocator and linker
      # always see this build's table, even on a full function hit.
      first = start + cinder_blen(table)
      suffix = " x \[24 x i8\]\] zeroinitializer, align 8"
      p = count_end(ctx, first, stop, suffix)
      return nil if p == nil || p + cinder_blen(suffix) != stop
      return [first, p, false]
    if line.starts_with?("@.str.")
      first = start + 6
      p = count_end(ctx, first, stop, private_array)
      return nil if p == nil || count_end(ctx, p + cinder_blen(private_array), stop, " x i8\] c\"") == nil
      return [first, p, true]
    if line.starts_with?("@.arr_pool.")
      eq = line.index(private_array)
      return nil if eq == nil || ll_ident_end(ctx.src_ptr, start + 1, stop) != start + eq
      delim = " x i64\] \[i64 "
      p = count_end(ctx, start + eq + cinder_blen(private_array), stop, delim)
      suffix = "\], align 8"
      last = stop - cinder_blen(suffix)
      return nil if p == nil || p + cinder_blen(delim) >= last || ctx.src.slice(last, cinder_blen(suffix)) != suffix
      return [p + cinder_blen(delim), last, true]
    nil

  # Length-delimit each raw run and mark the last one. A change to the
  # literal digest invalidates only consumers and their reverse closure.
  -> shape_gap(ctx, shape, literals, start, stop)
    pos = start
    while pos < stop
      nl = ll_find_any3(ctx.src_ptr, pos, stop, 10, 10, 10)
      if ll_load_u8_raw(ctx.src_ptr, pos) == 64
        field = variable_field(ctx, pos, nl)
        if field != nil
          shape.put_u64_le(field[0] - start)
          shape.put_raw_ptr(ctx.src_ptr + start, field[0] - start)
          shape.put_u32_le(field[2] ? 1 : 2)
          if field[2]
            literals.put_u64_le(field[1] - field[0])
            literals.put_raw_ptr(ctx.src_ptr + field[0], field[1] - field[0])
          start = field[1]
      pos = nl + 1
    shape.put_u64_le(stop - start)
    shape.put_raw_ptr(ctx.src_ptr + start, stop - start)
    shape.put_u32_le(0)

  -> index_module(ctx)
    info = ctx.mod_info
    n = @count
    return false if n != info.fn_span_by_sym_id.size()
    shape = ByteBuf.new(65536)
    shape.put_buf(@flags)
    shape.put_u32_le(n)
    shape.put_u32_le(info.array_tbaa ? 1 : 0)
    shape.put_u32_le(info.slab_buf == nil ? 0 : 1)
    shape.put_u32_le(info.native_calls == nil ? 0 : 1)
    shape.put_u32_le(ctx.ascii_distance == nil ? 0 : 1)
    # Snapshot header: 32 bytes of module identity, followed in definition
    # order by a 32-byte content digest and a capped eight-byte call count,
    # then one 32-byte digest of the generated literal data.
    @keys = ByteBuf.new(n * 40 + 32)
    literals = ByteBuf.new(4096)
    state = u32[8]
    tail = u8[128]
    pos = 0
    shape.put_u32_le(@parts.size())
    cursor = 0
    while cursor < @parts.size()
      part = @parts[cursor]
      cursor += 1
      start = part[0]
      stop = part[1]
      return false if start < pos || stop > cinder_blen(ctx.src)
      shape_gap(ctx, shape, literals, pos, start)
      pos = stop
      sid = part[2]
      shape.put_u32_le(sid + 1)
      shape.put_u32_le(cinder_blen(part[3]))
      shape.put_ascii(part[3])
      if sid < 0
        target = info.sym_to_id[part[4]]
        return false if target == nil
        shape.put_u32_le(target)
      else
        # ll_box_wrapper? and the inliner test for one call and >8
        # calls. Above eight, even a shared runtime provider can keep
        # its key when an edit adds or removes a call.
        count = ctx.call_counts[sid]
        count = 9 if count != nil && count > 8
        at = @keys.len
        macho_sha256_chunk_into(@keys.raw_ptr() + at, ctx.src_ptr + start, stop - start, state, tail)
        @keys.len = at + 32
        @keys.put_u64_le(count == nil ? 0 : count)
        # The optimizer can introduce runtime calls absent from the input.
        # Treat these providers as shared dependencies of every function.
        name = info.sym_list[sid]
        if name.starts_with?("__cinder_") || name.starts_with?("__w_") || name.starts_with?("w_")
          shape.put_raw_ptr(@keys.raw_ptr() + at, 40)
    shape_gap(ctx, shape, literals, pos, cinder_blen(ctx.src))
    @keys.put_buf(cinder_object_checksum(literals))
    @context = cinder_object_checksum(shape)
    name = ""
    off = 0
    while off < 32
      name += cinder_u64_hex(@context.read_u64_le(off))
      off += 8
    @path = @dir + "/irshard-cinder-functions-v2-" + name + ".bin"
    true

  # Literal queries, buffer operations and the puts peephole can read
  # slots encoded as immediate WValues, with no @__static_slab in the IR.
  -> literal_user?(sym)
    sym == "__static_slab" || sym.starts_with?(".str.") || sym.starts_with?(".arr_pool.") ||
      sym == "w_string_byte_length" || sym == "w_string_count" || sym == "w_puts" ||
      sym == "w_strbuf_append" || sym == "w_strbuf_try_fill"

  # Scan symbol references, including address-taken functions and aliases.
  # An unchanged input can still have inlined a changed callee, used its
  # constant return or specialized on its range. Walk the reverse graph to
  # a fixed point, including recursive components. Extra edges are safe.
  -> invalidated(ctx, bb)
    dirty = {}
    work = []
    info = ctx.mod_info
    spans = info.fn_spans
    incoming = {}
    p = ctx.src_ptr
    literals_changed = false
    k = @keys.len - 32
    while k < @keys.len
      literals_changed = true if bb.read_u64_le(32 + k) != @keys.read_u64_le(k)
      k += 8
    i = 0
    while i < spans.size()
      k = i * 40
      while k < (i + 1) * 40
        if bb.read_u64_le(32 + k) != @keys.read_u64_le(k)
          dirty[i] = true
          work.push(i)
          break
        k += 8
      if !dirty[i]
        pos = spans[i][1]
        stop = spans[i][2]
        while pos < stop
          pos = ll_find_any3(p, pos, stop, 64, 64, 64) + 1
          break if pos >= stop
          if ll_load_u8_raw(p, pos) == 34
            last = ll_find_any3(p, pos + 1, stop, 34, 34, 34)
            return nil if last >= stop
            sym = ll_clean_sym(ctx.src.slice(pos, last + 1 - pos))
          else
            last = ll_ident_end(p, pos, stop)
            sym = ctx.src.slice(pos, last - pos)
          sid = info.sym_to_id[sym]
          # An old hashed symbol may have vanished under a stable caller.
          return nil if sid == nil && sym.starts_with?("__wy_")
          target = sid == nil ? nil : ctx.resolve_sym_id(sid)
          if literals_changed && (literal_user?(sym) || (target != nil && target != sid && literal_user?(info.sym_list[target])))
            dirty[i] = true
            work.push(i)
            break
          if target != nil
            dep = info.fn_span_by_sym_id[target]
            if dep != nil && dep != i
              list = incoming[dep]
              if list == nil
                list = []
                incoming[dep] = list
              list.push(i) if list.empty?() || list[list.size() - 1] != i
      i += 1
    while work.size() > 0
      callers = incoming[work.pop()]
      next if callers == nil
      callers.each ->(caller)
        if !dirty[caller]
          dirty[caller] = true
          work.push(caller)
    dirty

  -> load(ctx, macho)
    return nil if !index_module(ctx)
    bb = cinder_read_raw_file_buf(@path)
    return nil if bb == nil || bb.len < 72 + @keys.len
    bb.len -= 32
    check = cinder_object_checksum(bb)
    i = 0
    while i < 32
      return nil if bb.read_u64_le(i) != @context.read_u64_le(i) || check.read_u64_le(i) != bb.read_u64_le(bb.len + i)
      i += 8
    dirty = invalidated(ctx, bb)
    return nil if dirty == nil
    prev = LLA64ParResults.new()
    # The mappings here borrow one immutable ByteBuf, not worker mmaps.
    prev.backing = bb
    spans = ctx.mod_info.fn_spans
    p = 32 + @keys.len
    while p < bb.len
      return nil if p + 8 > bb.len
      n_names = bb.read_u32_le(p)
      n_rec = bb.read_u32_le(p + 4)
      p += 8
      return nil if n_rec < 1 || n_rec > spans.size()
      names = []
      stripped = []
      while names.size() < n_names
        return nil if p + 4 > bb.len
        len = bb.read_u32_le(p)
        return nil if p + 4 + len > bb.len
        s = bb.slice_ascii(p + 4, len)
        names.push(s)
        stripped.push((macho && s.starts_with?("_")) ? s.slice(1, len - 1) : nil)
        p = ((p + len + 11) >> 3) << 3
      group = prev.regions.size()
      prev.names.push(names)
      prev.stripped.push(stripped)
      prev.regions.push(bb.raw_ptr())
      while n_rec > 0
        return nil if p + 32 > bb.len
        size = bb.read_u32_le(p)
        idx = bb.read_u32_le(p + 4)
        name_len = bb.read_u32_le(p + 20)
        code_len = bb.read_u32_le(p + 24)
        rels = bb.read_u32_le(p + 28)
        return nil if idx >= spans.size() || p + size > bb.len
        return nil if size != 32 + ((name_len + 7) & -8) + ((code_len + 7) & -8) + rels * 24
        prev.by_key[spans[idx][1]] = [group, p] if !dirty[idx]
        p += size
        n_rec -= 1
    file_touch(@path)
    prev

  # Keep a worker's symbol dictionary with the records that still use it.
  # Replace byte offsets with stable definition ordinals across edits.
  -> append_groups(out, spans, results)
    groups = {}
    i = 0
    while i < spans.size()
      rec = results.by_key[spans[i][1]]
      if rec != nil
        group = rec[0]
        groups[group] = [] if groups[group] == nil
        groups[group].push([i, rec[1]])
      i += 1
    groups.keys().each ->(group)
      names = results.names[group]
      recs = groups[group]
      out.put_u32_le(names.size())
      out.put_u32_le(recs.size())
      names.each ->(name)
        out.put_u32_le(cinder_blen(name))
        out.put_ascii(name)
        out.align_to(8)
      region = results.regions[group]
      recs.each ->(rec)
        off = rec[1]
        at = out.len
        out.put_raw_ptr(region + off, cinder_load32(region, off))
        out.patch_u32_le(at + 4, rec[0])
        out.patch_u64_le(at + 8, 0)
    nil

  -> store(spans, par, prof)
    return nil if @path == nil
    prev = par.previous
    hits = prev == nil ? 0 : prev.by_key.size()
    if prof
      reused = prev == nil ? 0 : prev.n_used
      ccall("w_eputs", "\[cinder-profile\] function cache: reused=" + reused.to_s() + " available=" + hits.to_s() + " built=" + par.by_key.size().to_s())
    # An interrupted worker is handled by the serial fallback. Do not
    # publish a partial snapshot or rewrite a complete one on a full hit.
    return nil if hits + par.by_key.size() != spans.size() || hits == spans.size()
    out = ByteBuf.new(1048576)
    out.put_buf(@context)
    out.put_buf(@keys)
    append_groups(out, spans, prev) if prev != nil
    append_groups(out, spans, par)
    check = cinder_object_checksum(out)
    out.put_buf(check)
    ccall("__w_mkdir_p", @dir)
    tmp = file_temp_for(@path)
    return nil if tmp == nil
    file_rename(tmp, @path) if out.write_file(tmp)
    cinder_fast_unlink(tmp)
    nil
