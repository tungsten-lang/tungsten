# Descriptor numbers are local to the Ruby VM. A descriptor owns a real
# Tungsten FileHandle. Multiple IO wrappers can refer to the same open file.
+ RbFiles
  ro :flags

  -> new(@vm)
    @native = rb_native_posix?()
    @linux = rb_host_platform().include?("linux")
    @descriptors = RbDescriptorOps.new(@vm, self)
    @ids = nil
    @open = {}
    @next_fd = 3
    # File, StringIO, fcntl and spawn must agree on the host flag values.
    flags = {"RDONLY" => 0, "WRONLY" => 1, "RDWR" => 2, "APPEND" => 8, "CREAT" => 512, "TRUNC" => 1024, "EXCL" => 2048, "BINARY" => 0, "SEEK_SET" => 0, "SEEK_CUR" => 1, "SEEK_END" => 2}
    flags.merge!({"FNM_NOESCAPE" => 1, "FNM_PATHNAME" => 2, "FNM_DOTMATCH" => 4, "FNM_CASEFOLD" => 8, "FNM_SYSCASE" => 0, "FNM_EXTGLOB" => 16})
    flags.merge!({"READABLE" => 1, "WRITABLE" => 4, "PRIORITY" => 2})
    flags.merge!({"LOCK_SH" => 1, "LOCK_EX" => 2, "LOCK_NB" => 4, "LOCK_UN" => 8, "NONBLOCK" => 4, "NOCTTY" => 131072, "SHARE_DELETE" => 0, "SYNC" => 128})
    if @linux
      flags.merge!({"APPEND" => 1024, "CREAT" => 64, "TRUNC" => 512, "EXCL" => 128,
                    "NONBLOCK" => 2048, "NOCTTY" => 256, "SYNC" => 0x101000})
      # O_TMPFILE includes O_DIRECTORY, whose value differs on AArch64.
      if @native
        flags["TMPFILE"] = 0x400000 | (rb_process_abi(0) == 2 ? 0x4000 : 0x10000)
    @flags = flags
    constants = RbModule.new("File::Constants")
    @vm.c_file.constants["Constants"] = constants
    @vm.c_io.includes.push(constants)
    flags.each ->(name, value)
      constants.constants[name] = value
      @vm.c_file.constants[name] = value
      @vm.c_io.constants[name] = value

  -> mode_flags(mode)
    access = writable?(mode) ? (readable?(mode) ? 2 : 1) : 0
    access |= @flags["APPEND"] | @flags["CREAT"] if mode.starts_with?("a")
    access |= @flags["TRUNC"] | @flags["CREAT"] if mode.starts_with?("w")
    access |= @flags["EXCL"] if mode.include?("x")
    access

  -> mode_string(mode, env)
    return "r" if mode == nil
    if mode.is_a?(Integer)
      access = mode & 3
      @vm.raise_exc("Errno::EINVAL", "Invalid argument") if access == 3
      return "r" if access == 0
      prefix = (mode & @flags["APPEND"]) != 0 ? "a" : ((mode & @flags["TRUNC"]) != 0 ? "w" : "r")
      return prefix + (access == 2 ? "+" : (access == 1 && prefix == "r" ? "!" : ""))
    text = @vm.require_string(mode, env).data
    return text.split(":")[0] if text.size > 0
    @vm.raise_exc("ArgumentError", "invalid access mode")

  -> join(parts, env, seen)
    id = wvalue_bits(parts) ## int
    @vm.raise_exc("ArgumentError", "recursive array") if seen.has_key?(id)
    seen[id] = true
    result = ""
    enc = RB_ENC_ASCII
    i = 0
    while i < parts.size
      part = parts[i]
      text = part.is_a?(Array) ? join(part, env, seen) : path_string(part, env)
      enc = text.encoding if i == 0 || result.ascii?()
      if i > 0
        if text.data.starts_with?("/")
          while result.ends_with?("/")
            result = result.slice(0, result.size - 1)
        elsif !result.ends_with?("/")
          result += "/"
      result += text.data
      i += 1
    seen.delete(id)
    RbString.new(result, enc)

  -> trim_path(p)
    n = p.size
    while n > 1 && p.byte_at(n - 1) == 47
      n -= 1
    p.slice(0, n)

  -> parent_path(p)
    p = trim_path(p)
    slash = p.rindex("/")
    return "." if slash == nil
    return "/" if slash == 0
    trim_path(p.slice(0, slash))

  -> last_path(p)
    p = trim_path(p)
    slash = p.rindex("/")
    return p if slash == nil || p == "/"
    p.slice(slash + 1, p.size - slash - 1)

  -> extension(base)
    pos = base.rindex(".")
    return "" if pos == nil
    i = 0
    while i < pos && base.byte_at(i) == 46
      i += 1
    return "" if i == pos
    base.slice(pos, base.size - pos)

  -> expand_home(p, env)
    return p if !p.starts_with?("~")
    stop = p.index("/")
    stop = p.size if stop == nil
    names = []
    names.push(RbString.new(p.slice(1, stop - 1))) if stop > 1
    home = @vm.directories.home(names, env).data
    @vm.raise_exc("ArgumentError", "non-absolute home") if !home.starts_with?("/")
    return home if stop == p.size
    (home == "/" ? "" : trim_path(home)) + p.slice(stop, p.size - stop)

  -> expand_path(p, base, tilde, env)
    p = expand_home(p, env) if tilde
    if !p.starts_with?("/")
      if !@vm.encodings.external.ascii_compatible?()
        @vm.raise_exc("Encoding::CompatibilityError", "incompatible character encodings")
      base = expand_home(base, env) if tilde
      base = File.expand_path(".") + "/" + base if !base.starts_with?("/")
      p = (base.ends_with?("/") ? base : base + "/") + p
    # Ruby preserves the leading separators when normalizing Unix paths.
    count = 1
    while count < p.size && p.byte_at(count) == 47
      count += 1
    prefix = count > 1 ? p.slice(0, count - 1) : ""
    prefix + File.expand_path(p)

  -> path_method(nm, args, env)
    return join(args, env, {}) if nm == "join"
    max = nm == "fnmatch" || nm == "fnmatch?" ? 3 : 2
    max = 1 if nm == "path" || nm == "split" || nm == "extname" || nm == "absolute_path?"
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < (max == 3 ? 2 : 1) || args.size > max
    if max == 3
      pat = @vm.require_string(args[0], env)
      value = path_string(args[1], env)
      flags = args.size == 3 ? @vm.rb_to_int(args[2], env) : 0
      return RbGlob.new(flags).matches?(pat.data, value.data)
    original = path_string(args[0], env)
    p = original.data
    enc = original.encoding
    case nm
    when "path" then return original
    when "absolute_path?" then return p.starts_with?("/")
    when "split"
      return [RbString.new(parent_path(p), enc), RbString.new(last_path(p), enc)]
    when "dirname"
      level = args.size == 2 ? @vm.rb_to_int(args[1], env) : 1
      @vm.raise_exc("ArgumentError", "negative level: " + level.to_s) if level < 0
      while level > 0 && p != "/" && p != "."
        p = parent_path(p)
        level -= 1
      return RbString.new(p, enc)
    when "basename", "extname"
      name = last_path(p)
      return RbString.new(extension(name), enc) if nm == "extname"
      if args.size > 1
        suffix = @vm.require_string(args[1], env).data
        suffix = extension(name) if suffix == ".*"
        name = name.slice(0, name.size - suffix.size) if name.ends_with?(suffix)
      return RbString.new(name, enc)
    base = args.size > 1 && args[1] != nil ? path(args[1], env) : File.expand_path(".")
    if nm == "expand_path" || nm == "absolute_path"
      return RbString.new(expand_path(p, base, nm == "expand_path", env), enc)
    base = File.expand_path(".") + "/" + base if !base.starts_with?("/")
    p = base + "/" + p if !p.starts_with?("/")
    resolved = File.realpath(p)
    if resolved == nil && (p.include?("/../") || p.ends_with?("/.."))
      # libc can reject file/.. with ENOTDIR. Resolve each prefix before
      # taking its parent, including symlinks, and preserve missing paths.
      parts = p.split("/")
      prefix = "/"
      parts.each ->(part)
        if prefix != nil && part.size > 0 && part != "."
          prefix = part == ".." ? parent_path(prefix) : File.realpath(File.join(prefix, part))
      resolved = prefix
    if resolved == nil
      raw = File.lstat(p)
      if raw != nil && raw.symlink?() && File.stat(p) == nil
        target = File.readlink(p)
        if target == last_path(p) || target == p
          @vm.raise_exc("Errno::ELOOP", "Too many levels of symbolic links - " + p)
        if nm == "realdirpath"
          p = target.starts_with?("/") ? target : File.join(parent_path(p), target)
          raw = File.lstat(p)
      if nm == "realdirpath" && raw == nil
        parent = File.realpath(parent_path(p))
        resolved = File.join(parent, last_path(p)) if parent != nil
    @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + p) if resolved == nil
    RbString.new(resolved, enc)

  -> path_string(value, env)
    if value.is_a?(RbObject) && value.klass.subclass_of?(@vm.c_file) && value.ivars.has_key?("__file__")
      return RbString.new(value.ivars["__file__"].path)
    if !value.is_a?(RbString) && @vm.lookup_method_on(value, "to_path") != nil
      value = @vm.call_method(value, "to_path", [], RB_EMPTY_KW, nil, env)
    str = @vm.require_string(value, env)
    @vm.raise_exc("Encoding::CompatibilityError", "path name must be ASCII-compatible") if !str.encoding.ascii_compatible?()
    @vm.raise_exc("ArgumentError", "string contains null byte") if str.data.index(rb_byte_string(0)) != nil
    str

  -> path(value, env, io = false)
    if io && !value.is_a?(RbString)
      if !value.is_a?(RbObject) || !value.klass.subclass_of?(@vm.c_io)
        if @vm.lookup_method_on(value, "to_io") != nil
          converted = @vm.call_method(value, "to_io", [], RB_EMPTY_KW, nil, env)
          if converted != nil
            if !converted.is_a?(RbObject) || !converted.klass.subclass_of?(@vm.c_io)
              @vm.raise_exc("TypeError", "to_io did not return IO")
            value = converted
      return "/dev/fd/0" if value == @vm.globals["$stdin"]
      return "/dev/fd/1" if value == @vm.globals["$stdout"]
      return "/dev/fd/2" if value == @vm.globals["$stderr"]
      if value.is_a?(RbObject) && value.ivars.has_key?("__file__")
        @vm.raise_exc("IOError", "closed stream") if value.ivars["__fd__"] == nil
        fh = value.ivars["__file__"]
        @vm.raise_exc("Errno::EBADF", "Bad file descriptor") if fh.closed?()
        return fh.path if fh.is_a?(RbPipeEnd)
        if @native
          # fdescfs keeps a live reference even after rename or unlink.
          return "/dev/fd/" + rb_stream_fd(fh.stream()).to_s
        return fh.path
    if value.is_a?(RbObject) && value.klass.subclass_of?(@vm.c_file) && value.ivars.has_key?("__file__")
      return value.ivars["__file__"].path
    path_string(value, env).data

  -> identity(name)
    if @native
      return rb_supplementary_groups(@vm) if name == "groups"
      return rb_identity(RB_ID_INDEX[name])
    if @ids == nil
      @ids = {"uid" => capture("id -ru").strip.to_i, "gid" => capture("id -rg").strip.to_i, "euid" => capture("id -u").strip.to_i, "egid" => capture("id -g").strip.to_i}
      groups = []
      capture("id -G").strip.split(" ").each ->(g) groups.push(g.to_i)
      @ids["groups"] = groups
    return @ids["groups"].dup() if name == "groups"
    @ids[name]

  -> access?(st, nm)
    real = nm.ends_with?("_real?")
    uid = identity(real ? "uid" : "euid")
    gid = identity(real ? "gid" : "egid")
    mask = nm.starts_with?("read") ? 4 : (nm.starts_with?("writ") ? 2 : 1)
    if uid == 0
      return mask != 1 || st.directory?() || (st.mode & 0o111) != 0
    if st.uid == uid
      mask = mask << 6
    elsif st.gid == gid || identity("groups").include?(st.gid)
      mask = mask << 3
    (st.mode & mask) != 0

  -> metadata(st, nm, env)
    case nm
    when "stat", "lstat"
      obj = RbObject.new(@vm.c_file_stat)
      obj.ivars["__data__"] = st
      return [true, obj]
    when "atime", "mtime", "ctime", "birthtime"
      stamp = st.atime_ns
      stamp = st.mtime_ns if nm == "mtime"
      stamp = st.ctime_ns if nm == "ctime"
      stamp = st.birthtime_ns if nm == "birthtime"
      @vm.raise_exc("NotImplementedError", "birthtime is unimplemented on this machine") if stamp == nil
      return [true, @vm.clock.make(@vm.c_time, RbRational.new(stamp, 1000000000), @vm.clock.zone_info(nil, env, RbRational.new(stamp, 1000000000)))]
    when "mode" then return [true, st.mode]
    when "size" then return [true, st.size]
    when "size?" then return [true, st.size == 0 ? nil : st.size]
    when "zero?", "empty?" then return [true, st.size == 0]
    when "blksize" then return [true, st.blksize]
    when "blocks" then return [true, st.blocks]
    when "inspect" then return [true, inspect_stat(st, env)]
    when "dev_major", "rdev_major", "dev_minor", "rdev_minor"
      device = nm.starts_with?("r") ? st.rdev : st.dev
      if rb_host_platform().include?("darwin")
        return [true, nm.ends_with?("major") ? (device >> 24) : (device & 0xffffff)]
      if nm.ends_with?("major")
        return [true, ((device >> 8) & 0xfff) | ((device >> 32) & 0xfffff000)]
      return [true, (device & 0xff) | ((device >> 12) & 0xffffff00)]
    when "dev" then return [true, st.dev]
    when "ino" then return [true, st.ino]
    when "rdev" then return [true, st.rdev]
    when "nlink" then return [true, st.nlink]
    when "uid" then return [true, st.uid]
    when "gid" then return [true, st.gid]
    when "ftype"
      kind = st.type
      kind = "characterSpecial" if kind == "character"
      kind = "blockSpecial" if kind == "block"
      kind = "link" if kind == "symlink"
      return [true, RbString.new(kind)]
    when "exist?", "exists?" then return [true, true]
    when "file?" then return [true, st.file?()]
    when "directory?" then return [true, st.directory?()]
    when "symlink?" then return [true, st.symlink?()]
    when "chardev?" then return [true, st.type == "character"]
    when "blockdev?" then return [true, st.type == "block"]
    when "pipe?" then return [true, st.type == "fifo"]
    when "socket?" then return [true, st.type == "socket"]
    when "world_writable?" then return [true, (st.mode & 2) == 0 ? nil : (st.mode & 0o777)]
    when "world_readable?" then return [true, (st.mode & 4) == 0 ? nil : (st.mode & 0o777)]
    when "sticky?" then return [true, (st.mode & 0o1000) != 0]
    when "setuid?" then return [true, (st.mode & 0o4000) != 0]
    when "setgid?" then return [true, (st.mode & 0o2000) != 0]
    when "owned?" then return [true, st.uid == identity("euid")]
    when "grpowned?" then return [true, st.gid == identity("egid") || identity("groups").include?(st.gid)]
    when "executable?", "executable_real?", "readable?", "readable_real?", "writable?", "writable_real?"
      return [true, access?(st, nm)]
    else
      return [false, nil]

  -> stat_data(value, p)
    if @native && value.is_a?(RbObject) && value.klass.subclass_of?(@vm.c_io)
      fh = value.ivars["__file__"]
      if fh != nil
        return fh.stat() if fh.is_a?(RbPipeEnd)
        return rb_descriptor_stat(p, rb_stream_fd(fh.stream()))
      fd = value.ivars["__fileno__"]
      return rb_descriptor_stat(p, fd) if fd == 0 || fd == 1 || fd == 2
    File.stat(p)

  -> test(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0
    op = args[0]
    if op.is_a?(RbString)
      op = op.data.size > 0 ? op.data.slice(0, 1) : ""
    else
      op = rb_byte_string(@vm.rb_to_int(op, env) & 255)
    pair = op == "-" || op == "=" || op == ">" || op == "<"
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != (pair ? 3 : 2)
    if pair
      return query("identical?", [args[1], args[2]], env)[1] if op == "-"
      left = stat_data(args[1], path(args[1], env, true))
      right = stat_data(args[2], path(args[2], env, true))
      return false if left == nil || right == nil
      return left.mtime_ns == right.mtime_ns if op == "="
      return op == ">" ? left.mtime_ns > right.mtime_ns : left.mtime_ns < right.mtime_ns
    tests = {"A" => "atime", "C" => "ctime", "M" => "mtime", "b" => "blockdev?", "c" => "chardev?",
             "d" => "directory?", "e" => "exist?", "f" => "file?", "g" => "setgid?", "G" => "grpowned?",
             "k" => "sticky?", "l" => "symlink?", "o" => "owned?", "O" => "owned?", "p" => "pipe?",
             "r" => "readable?", "R" => "readable_real?", "s" => "size?", "S" => "socket?", "u" => "setuid?",
             "w" => "writable?", "W" => "writable_real?", "x" => "executable?", "X" => "executable_real?", "z" => "zero?"}
    @vm.raise_exc("ArgumentError", "unknown command " + op) if !tests.has_key?(op)
    query(tests[op], [args[1]], env)[1]

  -> query(nm, args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != (nm == "identical?" ? 2 : 1)
    link = nm == "symlink?" || nm == "ftype" || nm == "lstat"
    p = path(args[0], env, !link)
    st = link ? File.lstat(p) : stat_data(args[0], p)
    if nm == "identical?"
      other = stat_data(args[1], path(args[1], env, true))
      return [true, st != nil && other != nil && st.dev == other.dev && st.ino == other.ino]
    if st == nil
      if nm.ends_with?("?")
        return [true, nil] if nm == "size?" || nm.starts_with?("world_")
        return [true, false]
      enc = args[0].is_a?(RbString) ? args[0].encoding : RB_ENC_UTF8
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + p, enc)
    metadata(st, nm, env)

  -> stat_method(obj, nm, args, env)
    st = obj.ivars["__data__"]
    if nm == "initialize"
      obj.ivars["__data__"] = query("stat", args, env)[1].ivars["__data__"]
      return [true, nil]
    if nm == "<=>" || nm == "==" || nm == "<" || nm == ">" || nm == "<=" || nm == ">="
      other = args[0]
      if !other.is_a?(RbObject) || other.klass != @vm.c_file_stat
        return [true, nil] if nm == "<=>"
        return [true, false] if nm == "=="
        @vm.raise_exc("ArgumentError", "comparison of File::Stat failed")
      return [true, @vm.call_method(st.mtime_ns, nm, [other.ivars["__data__"].mtime_ns], RB_EMPTY_KW, nil, env)]
    return [false, nil] if nm == "stat" || nm == "lstat" || nm == "exist?" || nm == "exists?" || nm == "empty?"
    @vm.raise_exc("TypeError", "uninitialized File::Stat") if st == nil
    metadata(st, nm, env)

  -> inspect_stat(st, env)
    mode = st.mode.to_s(8)
    mode = "0" + mode while mode.size < 7
    text = "#<File::Stat dev=0x" + st.dev.to_s(16) + ", ino=" + st.ino.to_s + ", mode=" + mode
    text += ", nlink=" + st.nlink.to_s + ", uid=" + st.uid.to_s + ", gid=" + st.gid.to_s
    text += ", rdev=0x" + st.rdev.to_s(16) + ", size=" + st.size.to_s
    text += ", blksize=" + st.blksize.to_s + ", blocks=" + st.blocks.to_s
    names = ["atime", "mtime", "ctime"]
    names.push("birthtime") if st.birthtime_ns != nil
    names.each ->(key)
      value = metadata(st, key, env)[1]
      text += ", " + key + "=" + rb_inspect(value)
    RbString.new(text + ">")

  -> split_stamp(value, now, env)
    return now if value == nil
    if value.is_a?(RbObject) && value.time_value != nil
      return [value.time_value.whole, value.time_value.nanos / 1000]
    ratio = @vm.clock.exact(value, env)
    whole = rb_int_div(ratio.num, ratio.den)
    usec = (ratio.num - whole * ratio.den) * 1000000 / ratio.den
    [whole, usec]

  -> update_metadata(nm, args, env)
    @vm.raise_exc("NotImplementedError", "native file operations unavailable") if !@native
    if nm == "mkfifo"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
      p = path(args[0], env)
      mode = args.size > 1 ? @vm.rb_to_int(args[1], env) : 0o666
      @vm.raise_exc("Errno::EEXIST", "File exists - " + p) if File.lstat(p) != nil
      cpath = p + rb_byte_string(0)
      rc = rb_make_fifo(wvalue_bits(cpath), mode)
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + p) if rc != 0
      return 0
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 2
    owner = nm.ends_with?("chown")
    link = nm.starts_with?("l") ? 1 : 0
    if owner
      uid = args[0] == nil ? -1 : @vm.rb_to_int(args[0], env)
      gid = args[1] == nil ? -1 : @vm.rb_to_int(args[1], env)
    else
      t = rb_wall_clock_ns(0)
      now = [t / 1000000000, t % 1000000000 / 1000]
      atime = split_stamp(args[0], now, env)
      mtime = split_stamp(args[1], now, env)
    i = 2
    while i < args.size
      p = path(args[i], env)
      st = link == 1 ? File.lstat(p) : File.stat(p)
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + p) if st == nil
      cpath = p + rb_byte_string(0)
      if owner
        rc = rb_change_owner(wvalue_bits(cpath), uid, gid, link)
      else
        rc = rb_change_times(wvalue_bits(cpath), atime[0], atime[1], mtime[0], mtime[1], link)
      @vm.raise_exc("Errno::EPERM", "Operation not permitted - " + p) if rc != 0
      i += 1
    args.size - 2

  -> try_io(value, env)
    return value if value.is_a?(RbObject) && value.klass.subclass_of?(@vm.c_io)
    return nil if @vm.lookup_method_on(value, "to_io") == nil
    io = @vm.call_method(value, "to_io", [], RB_EMPTY_KW, nil, env)
    return nil if io == nil
    if !io.is_a?(RbObject) || !io.klass.subclass_of?(@vm.c_io)
      type = @vm.class_of(value).name
      @vm.raise_exc("TypeError", "can't convert " + type + " to IO (" + type + "#to_io gives " + @vm.class_of(io).name + ")")
    io

  -> file_lines(klass, name, args, kw, blk, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0
    each_line = name == "foreach"
    return RbEnumerator.new(nil, klass, name, args) if each_line && blk == nil
    str = path_string(args[0], env)
    io = attach(@vm.c_file, "new", [str], kw, nil, env)
    begin
      input = RbInput.new(@vm, self, io, env)
      options = input.line_options(args.slice(1, args.size - 1), true)
      @vm.raise_exc("IOError", "not opened for reading") if !readable?(io.ivars["__mode__"])
      value = []
      while true
        line = input.line(options, kw)
        break if line == nil
        if each_line
          @vm.call_proc(blk, [line])
        else
          value.push(line)
    ensure
      close(io)
    @vm.globals["$_"] = nil if each_line
    each_line ? nil : value

  -> transfer(name, args, kw, env)
    writing = name == "write" || name == "binwrite"
    if args.size < (writing ? 2 : 1) || args.size > 3
      range = writing ? "2..3" : "1..3"
      @vm.raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected " + range + ")")
    str = path_string(args[0], env)
    offset = args.size > 2 && args[2] != nil ? @vm.rb_to_int(args[2], env) : nil
    @vm.raise_exc("ArgumentError", "negative offset") if name == "read" && offset != nil && offset < 0
    if kw["open_args"] != nil
      extra = @vm.rb_to_ary(kw["open_args"], env).dup()
      kw = {}
      if extra.size > 0 && extra.last.is_a?(RbHash)
        options = extra.pop()
        options.keys().each ->(key) kw[rb_to_s(key)] = options.get(key)
      kw["mode"] = RbString.new("r") if extra.size == 0 && kw["mode"] == nil
      kw["mode"] = extra[0] if extra.size > 0
      kw["perm"] = extra[1] if extra.size > 1
    raw = kw["mode"]
    if raw == nil
      if writing
        # With an offset, preserve the existing bytes outside the written region.
        raw = @flags["WRONLY"] | @flags["CREAT"]
        raw |= @flags["TRUNC"] if offset == nil
      else
        raw = RbString.new(name == "binread" ? "rb" : "r")
    options = kw.dup()
    options["mode"] = raw
    io = attach(@vm.c_file, "new", [str], options, nil, env)
    begin
      dispatch(io, "seek", [offset], env) if offset != nil
      value = dispatch(io, writing ? "write" : "read", args.size > 1 ? [args[1]] : [], env)[1]
    ensure
      close(io)
    value

  -> modify(nm, args, env)
    if nm == "lchmod"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1
      mode = checked_mode(args[0], env)
      i = 1
      while i < args.size
        p = path(args[i], env)
        cpath = p + rb_byte_string(0)
        @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + p) if File.lstat(p) == nil
        if !@native || rb_link_mode(wvalue_bits(cpath), mode) != 0
          @vm.raise_exc("NotImplementedError", "lchmod unavailable")
        i += 1
      return args.size - 1
    if nm == "delete" || nm == "unlink" || nm == "chmod"
      i = 0
      if nm == "chmod"
        @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1
        mode = checked_mode(args[0], env)
        i = 1
      while i < args.size
        p = path(args[i], env)
        st = File.lstat(p)
        @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + p) if st == nil
        if nm != "chmod" && st.directory?()
          @vm.raise_exc("Errno::EPERM", "Operation not permitted - " + p)
        begin
          if nm == "chmod"
            File.chmod(p, mode & 0o7777)
          else
            File.unlink(p)
        rescue e
          @vm.raise_exc("Errno::EACCES", "Permission denied - " + p)
        i += 1
      return args.size - (nm == "chmod" ? 1 : 0)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != (nm == "readlink" ? 1 : 2)
    source = path(args[0], env)
    if nm != "symlink" && File.lstat(source) == nil
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + source)
    if nm == "readlink"
      @vm.raise_exc("Errno::EINVAL", "Invalid argument - " + source) if !File.symlink?(source)
      return RbString.new(File.readlink(source))
    dest = path(args[1], env)
    if nm != "rename" && File.lstat(dest) != nil
      @vm.raise_exc("Errno::EEXIST", "File exists - " + dest)
    begin
      case nm
      when "symlink" then done = File.symlink(source, dest)
      when "link" then done = File.link(source, dest)
      when "rename" then done = File.rename(source, dest)
    rescue e
      done = false
    @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + dest) if !done
    0

  -> checked_mode(v, env)
    n = @vm.rb_to_int(v, env)
    @vm.raise_exc("RangeError", "integer out of range") if n < -2147483648 || n > 4294967295
    n

  -> umask(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 1
    return rb_parse_int(capture("umask").strip, 8) if args.size == 0
    @vm.raise_exc("NotImplementedError", "native umask unavailable") if !@native
    rb_set_umask(checked_mode(args[0], env))

  -> mkdir(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 1 || args.size > 2
    p = path(args[0], env)
    mode = args.size == 2 ? checked_mode(args[1], env) : 0o777
    @vm.raise_exc("Errno::EEXIST", "File exists - " + p) if File.lstat(p) != nil
    if @native
      cpath = p + rb_byte_string(0)
      if rb_mkdir(wvalue_bits(cpath), mode & 0o7777) != 0
        @vm.raise_exc("Errno::EEXIST", "File exists - " + p) if File.lstat(p) != nil
        @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + p) if !File.exists?(parent_path(p))
        @vm.raise_exc("Errno::EACCES", "Permission denied - " + p)
    else
      File.mkdir(p)
      File.chmod(p, mode & (0o7777 ^ umask([], env)))
    0

  -> truncate_file(obj, args, env)
    @vm.raise_exc("NotImplementedError", "native truncate unavailable") if !@native
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != (obj == nil ? 2 : 1)
    length = @vm.rb_to_int(args.last, env)
    @vm.raise_exc("RangeError", "integer too big to convert to long") if length < -(1 << 63) || length >= (1 << 63)
    @vm.raise_exc("Errno::EINVAL", "Invalid argument") if length < 0
    if obj == nil
      p = path(args[0], env)
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + p) if !File.exists?(p)
      cpath = p + rb_byte_string(0)
      rc = rb_truncate(wvalue_bits(cpath), length)
    else
      mode = obj.ivars["__mode__"]
      @vm.raise_exc("IOError", "not opened for writing") if !writable?(mode)
      fh = obj.ivars["__file__"]
      fh.flush()
      rc = rb_ftruncate(fh.stream(), length)
    @vm.raise_exc("Errno::EACCES", "Permission denied") if rc != 0
    0

  -> readable?(mode)
    (mode.starts_with?("r") && mode != "r!") || mode.include?("+")

  -> writable?(mode)
    !mode.starts_with?("r") || mode.include?("+") || mode == "r!"

  # A FIFO open can wait for the opposite endpoint. Keep only the host
  # stream operation on a worker while other Ruby threads run in the VM.
  -> wait_for_io(worker)
    while worker.pending?()
      @vm.tasks.pause(~0.001)
    worker.value()

  -> open_path(value, mode, flags, permission, env)
    original_path = path_string(value, env)
    path = original_path.data
    access = mode.slice(0, 1)
    if access != "r" && access != "a" && access != "w"
      @vm.raise_exc("ArgumentError", "invalid access mode " + mode)
    if mode.include?("x") && access != "w"
      @vm.raise_exc("ArgumentError", "invalid access mode " + mode)
    tmpfile = @flags["TMPFILE"]
    if tmpfile != nil && flags.is_a?(Integer) && (flags & tmpfile) == tmpfile
      # O_TMPFILE opens an anonymous inode in the supplied directory.
      # Keep the original path for IO#path, without creating a directory entry.
      perm = permission == nil ? 0o666 : permission
      cpath = path + rb_byte_string(0)
      fd = rb_open_anonymous(wvalue_bits(cpath), flags, perm)
      rb_process_error(@vm, -fd, path) if fd < 0
      stream = (readable?(mode) ? "r+b" : "wb") + rb_byte_string(0)
      fp = rb_fdopen(fd, wvalue_bits(stream))
      if fp == 0
        err = rb_posix_errno(0)
        rb_close_fd(fd)
        rb_process_error(@vm, err, path)
      id = @open.has_key?(fd) ? @next_fd : fd
      @next_fd = id + 1 if id >= @next_fd
      @open[id] = [RbCopiedFile.new(path, mode, fp), mode, original_path.encoding, false]
      return id
    if File.directory?(path) && writable?(mode)
      @vm.raise_exc("Errno::EISDIR", "Is a directory - " + path)
    exists = File.exists?(path)
    plus = mode.index("+") != nil || mode == "r!"
    exclusive = mode.include?("x")
    if flags.is_a?(Integer)
      create = (flags & @flags["CREAT"]) != 0
      @vm.raise_exc("Errno::ENOENT", "No such file or directory - " + path) if !exists && !create
      exclusive = exclusive || (create && (flags & @flags["EXCL"]) != 0)
      if (!exists && access == "r") || (flags & @flags["TRUNC"]) != 0
        access = "w"
        plus = true if readable?(mode)
    @vm.raise_exc("Errno::EEXIST", "File exists - " + path) if exclusive && exists
    host_mode = access + (plus ? "+" : "") + "b"
    host_mode += "x" if exclusive
    fifo = exists && File.type(path) == "fifo"
    begin
      if fifo && @vm.scheduling
        worker = Future.async -> File.open(path, host_mode)
        handle = wait_for_io(worker)
      else
        handle = File.open(path, host_mode)
    rescue e
      err = File.exists?(path) ? "Errno::EACCES" : "Errno::ENOENT"
      err = "Errno::ENXIO" if path == "/dev/tty"
      @vm.raise_exc(err, "cannot open " + path)
    @descriptors.close_on_exec(handle, true)
    handle.seek(0) if access == "a" && plus && !fifo
    if permission != nil && !exists
      File.chmod(path, permission & (0o7777 ^ umask([], env)) & 0o7777)
    fd = @native ? rb_stream_fd(handle.stream()) : @next_fd
    fd = @next_fd if @open.has_key?(fd)
    @next_fd = fd + 1 if fd >= @next_fd
    @open[fd] = [handle, mode, original_path.encoding, fifo]
    fd

  -> encodings(raw, mode, kw, env, transcode = true)
    binary = mode.include?("b") || rb_truthy?(kw["binmode"])
    if binary && kw.has_key?("newline")
      @vm.raise_exc("ArgumentError", "newline decorator with binary mode")
    if (mode.include?("b") || mode.include?("t")) && (kw.has_key?("binmode") || kw.has_key?("textmode"))
      @vm.raise_exc("ArgumentError", "textmode or binmode specified twice")
    if rb_truthy?(kw["binmode"]) && rb_truthy?(kw["textmode"])
      @vm.raise_exc("ArgumentError", "both textmode and binmode specified")
    settings = kw["encoding"]
    explicit = kw["external_encoding"] != nil || kw["internal_encoding"] != nil
    if explicit && settings != nil
      @vm.builtin_warning("Ignoring encoding parameter because external_encoding or internal_encoding is used", env)
      settings = nil
    if raw.is_a?(RbString) && raw.data.include?(":")
      @vm.raise_exc("ArgumentError", "encoding specified twice") if settings != nil || explicit
      sep = raw.data.index(":")
      settings = RbString.new(raw.data.slice(sep + 1, raw.data.size - sep - 1))
    use_binary = binary && settings == nil && !explicit
    ext = use_binary ? RB_ENC_BINARY : nil
    internal = use_binary || !transcode ? nil : @vm.encodings.internal
    if settings != nil
      text = settings.is_a?(RbEncoding) ? settings.name : @vm.require_string(settings, env).data
      text = text.slice(4, text.size - 4) if text.upcase.starts_with?("BOM|")
      pieces = text.split(":")
      ext = @vm.encodings.find(RbString.new(pieces[0]), env)
      if pieces.size > 1
        internal = pieces[1] == "-" ? nil : @vm.encodings.find(RbString.new(pieces[1]), env)
    ext = @vm.encodings.find(kw["external_encoding"], env) if kw["external_encoding"] != nil
    second = kw["internal_encoding"]
    if second != nil
      internal = second.is_a?(RbString) && second.data == "-" ? nil : @vm.encodings.find(second, env)
    # Without transcoding an implicit external encoding follows the default
    # for readers. A writer has no implicit output conversion.
    ext = @vm.encodings.external if ext == nil && internal != nil
    [ext, internal == ext || ext == RB_ENC_BINARY ? nil : internal, binary]

  -> encoding_args(args, kw, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2
    opts = kw.dup()
    if args.size > 1 && args[1] != nil
      opts["external_encoding"] = args[0]
      opts["internal_encoding"] = args[1]
    elsif args.size > 0
      opts["encoding"] = args[0]
    encodings(nil, "r", opts, env)

  -> stream_encoding(obj, name, args, kw, env)
    fields = obj.ivars
    enc = fields["__encodings__"]
    if enc == nil
      enc = [nil, nil, false]
      fields["__encodings__"] = enc
    if name == "internal_encoding"
      return enc[1]
    if name == "external_encoding"
      mode = fields["__mode__"]
      reader = mode != nil ? !writable?(mode) : fields["__fileno__"] == 0
      return enc[0] == nil && reader ? @vm.encodings.external : enc[0]
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0
    replacement = encoding_args(args, kw, env)
    replacement[2] = enc[2]
    fields["__encodings__"] = replacement
    fields["__encoding_opts__"] = kw
    fields["__universal__"] = rb_truthy?(kw["universal_newline"])
    obj

  # A C extension uses a real descriptor even when an IO wrapper has
  # a guest-only number (e.g. a duplicate or a child process stream).
  -> native_descriptor(io)
    @vm.raise_exc("TypeError", "expected IO") if !io.is_a?(RbObject) || !io.klass.subclass_of?(@vm.c_io)
    fields = io.ivars
    if fields["__file__"] != nil
      @vm.raise_exc("IOError", "closed stream") if fields["__fd__"] == nil
      return @descriptors.descriptor(fields["__file__"])
    fd = fields["__fileno__"]
    @vm.raise_exc("IOError", "uninitialized stream") if fd == nil
    fd

  -> native_mode(io)
    fd = native_descriptor(io)
    mode = io.ivars["__mode__"]
    mode = fd == 0 ? "r" : "w" if mode == nil
    flags = readable?(mode) ? 1 : 0
    flags |= 2 if writable?(mode)
    enc = io.ivars["__encodings__"]
    flags |= 4 if enc != nil && enc[2]
    flags |= 8 if io.ivars["__sync__"]
    flags |= 4096 if mode.include?("t")
    flags

  -> open_descriptor(klass, fd, flags, path, timeout, internal, external, env)
    inherit_file(fd, true) if !@open.has_key?(fd)
    obj = attach(klass, "for_fd", [fd], RB_EMPTY_KW, nil, env)
    fields = obj.ivars
    fields["__io_path__"] = @vm.require_string(path, env) if path != nil
    fields["__io_timeout__"] = timeout
    fields["__sync__"] = (flags & 8) != 0
    access = flags & 3
    fields["__mode__"] = access == 3 ? "r+" : (access == 2 ? "w" : "r") if access != 0
    fields["__mode__"] += "t" if (flags & 4096) != 0
    binary = (flags & 4) != 0
    if external != nil
      fields["__encodings__"] = [external, internal, binary]
    elsif internal != nil || binary
      fields["__encodings__"] = [internal == nil ? RB_ENC_BINARY : internal, nil, binary]
    obj

  -> pipe(klass, args, kw, blk, env)
    encoding = encoding_args(args, kw, env)
    pair = @native ? rb_pipe_pair(0) : 0
    @vm.raise_exc("Errno::EMFILE", "Too many open files") if pair < 0
    reader = RbPipeEnd.new(@vm, @native ? (pair >> 24) : -1)
    writer = RbPipeEnd.new(@vm, @native ? (pair & 0xffffff) : -1)
    reader.peer = writer
    writer.peer = reader
    fd = @native && !@open.has_key?(reader.fd) ? reader.fd : @next_fd
    @next_fd = fd + 1 if fd >= @next_fd
    write_fd = @native && writer.fd != fd && !@open.has_key?(writer.fd) ? writer.fd : @next_fd
    @next_fd = write_fd + 1 if write_fd >= @next_fd
    @open[fd] = [reader, "r", RB_ENC_UTF8, false]
    @open[write_fd] = [writer, "w", RB_ENC_UTF8, false]
    ends = []
    begin
      [fd, write_fd].each ->(id)
        obj = RbObject.new(klass)
        if @vm.lookup_method_on(obj, "initialize") != nil
          @vm.call_method(obj, "initialize", [id], RB_EMPTY_KW, nil, env)
        else
          initialize_io(obj, [id], RB_EMPTY_KW, env)
        obj.ivars["__encodings__"] = id == fd ? encoding : [nil, nil, false]
        obj.ivars["__sync__"] = id != fd
        ends.push(obj)
    rescue e
      reader.close()
      writer.close()
      @open.delete(fd)
      @open.delete(write_fd)
      raise e
    return ends if blk == nil
    begin
      result = @vm.call_proc(blk, ends)
    ensure
      ends.each ->(io) close(io)
    result

  -> initialize_io(obj, args, kw, env)
    replacement = attach(obj.klass, "for_fd", args, kw, nil, env)
    close(obj) if obj.ivars["__fd__"] != replacement.ivars["__fd__"]
    replacement.ivars.each ->(key, value) obj.ivars[key] = value
    obj

  # Only the native CLI can adopt a file or pipe passed across exec.
  # Check the live descriptor and access mode before creating a FILE.
  -> inherit_file(fd, native_open = false)
    return nil if !@vm.stream_output || fd < 0 || fd > 0x7fffffff
    return nil if !native_open && rb_get_fd_flags(fd, 1) != 0
    st = rb_descriptor_stat("/dev/fd/" + fd.to_s, fd)
    return nil if st == nil
    pipe = (st.mode & 0o170000) == 0o010000
    return nil if fd >= 3 && !st.file?() && !pipe
    access = rb_get_fd_flags(fd, 3) & 3
    mode = access == 0 ? "r" : (access == 1 ? "w" : "r+")
    if pipe
      @open[fd] = [RbPipeEnd.new(@vm, fd), mode, RB_ENC_UTF8, true]
      @next_fd = fd + 1 if fd >= @next_fd
      return nil
    text = mode + rb_byte_string(0)
    fp = rb_fdopen(fd, wvalue_bits(text))
    return nil if fp == 0
    handle = RbCopiedFile.new("/dev/fd/" + fd.to_s, mode, fp)
    @open[fd] = [handle, mode, RB_ENC_UTF8, false]
    @next_fd = fd + 1 if fd >= @next_fd
    nil

  -> live_descriptor(value, env)
    fd = value.is_a?(Integer) ? value : @vm.call_method(value, "fileno", [], RB_EMPTY_KW, nil, env)
    @vm.raise_exc("Errno::EBADF", "Bad file descriptor") if !@open.has_key?(fd)
    handle = @open[fd][0]
    handle.flush()
    @descriptors.descriptor(handle)

  -> received_file(fd, klass, raw, env)
    access = rb_get_fd_flags(fd, 3) & 3
    mode = access == 0 ? "r" : (access == 1 ? "w" : "r+")
    text = mode + rb_byte_string(0)
    fp = rb_fdopen(fd, wvalue_bits(text))
    if fp == 0
      rb_close_fd(fd)
      @vm.raise_exc("Errno::EBADF", "invalid descriptor")
    handle = RbCopiedFile.new("/dev/fd/" + fd.to_s, mode, fp)
    id = @next_fd
    @next_fd += 1
    @open[id] = [handle, mode, RB_ENC_UTF8, false]
    return id if klass == nil
    begin
      result = attach(klass, "for_fd", [id, raw], RB_EMPTY_KW, nil, env)
    rescue error
      @open.delete(id)
      handle.close()
      raise error
    result

  # Guest descriptors are VM-local. Remap inheritable handles to their
  # advertised numbers in the child, even when the OS chose another fd.
  -> inherited_descriptors
    keep = {}
    @open.each ->(number, entry)
      if number >= 3
        fd = @descriptors.descriptor(entry[0])
        keep[number] = fd if rb_get_fd_flags(fd, 1) == 0
    keep

  -> spawn_descriptor(number)
    return number if number >= 0 && number <= 2 && rb_get_fd_flags(number, 1) >= 0
    @vm.raise_exc("Errno::EBADF", "Bad file descriptor") if !@open.has_key?(number)
    handle = @open[number][0]
    handle.flush() if writable?(@open[number][1])
    @descriptors.descriptor(handle)

  -> exec_redirect(fd, value, env)
    src = value.is_a?(Integer) ? value : @vm.call_method(value, "fileno", [], RB_EMPTY_KW, nil, env)
    if !@open.has_key?(fd) || !@open.has_key?(src) || @descriptors.descriptor(@open[fd][0]) != fd
      @vm.raise_exc("Errno::EBADF", "Bad file descriptor")
    handle = @open[src][0]
    handle.flush()
    if fd != src && rb_dup_into(@descriptors.descriptor(handle), fd) != fd
      @vm.raise_exc("Errno::EBADF", "Bad file descriptor")
    @descriptors.close_on_exec(@open[fd][0], false)

  -> attach(klass, name, args, kw, blk, env, obj = nil)
    max = klass.subclass_of?(@vm.c_file) || name == "sysopen" ? 3 : 2
    if args.size == 0 || args.size > max
      @vm.raise_exc("ArgumentError", "wrong number of arguments (given " + args.size.to_s + ", expected 1.." + max.to_s + ")")
    if name == "new" && blk != nil
      @vm.builtin_warning(klass.name + "::new() does not take block; use " + klass.name + "::open() instead", env)
    raw = args.size > 1 ? args[1] : nil
    @vm.raise_exc("ArgumentError", "mode specified twice") if raw != nil && kw["mode"] != nil
    raw = kw["mode"] if raw == nil
    if raw != nil && !raw.is_a?(Integer) && !raw.is_a?(RbString)
      raw = @vm.lookup_method_on(raw, "to_str") != nil ? @vm.require_string(raw, env) : @vm.rb_to_int(raw, env)
    mode = mode_string(raw, env)
    flags = raw
    if kw["flags"] != nil
      extra = @vm.rb_to_int(kw["flags"], env)
      if raw.is_a?(Integer)
        flags = raw | extra
        mode = mode_string(flags, env)
      else
        flags = extra | mode_flags(mode)
    encoding = encodings(raw, mode, kw, env)
    if name == "sysopen" || (!args[0].is_a?(Integer) && klass.subclass_of?(@vm.c_file) && name != "for_fd")
      perm = args.size > 2 ? args[2] : kw["perm"]
      permission = perm != nil ? checked_mode(perm, env) : nil
      fd = open_path(args[0], mode, flags, permission, env)
      return fd if name == "sysopen"
    else
      fd = @vm.rb_to_int(args[0], env)
      inherit_file(fd) if !@open.has_key?(fd)
      @vm.raise_exc("Errno::EBADF", "Bad file descriptor") if !@open.has_key?(fd)
      original = @open[fd][1]
      mode = original if raw == nil
      if (readable?(mode) && !readable?(original)) || (writable?(mode) && !writable?(original))
        @vm.raise_exc("Errno::EINVAL", "Invalid argument")
    obj = RbObject.new(klass) if obj == nil
    obj.ivars["__pending_write__"] = ""
    obj.ivars["__encoding_opts__"] = kw
    obj.ivars["__newline__"] = rb_to_s(kw["newline"])
    obj.ivars["__buffer__"] = ""
    obj.ivars["__nonblock__"] = @open[fd][0].is_a?(RbPipeEnd)
    obj.ivars["__fd__"] = fd
    obj.ivars["__file__"] = @open[fd][0]
    obj.ivars["__path_encoding__"] = @open[fd][2]
    obj.ivars["__fifo__"] = @open[fd][3]
    obj.ivars["__mode__"] = mode
    obj.ivars["__encodings__"] = encoding
    handle = @open[fd][0]
    if handle.is_a?(RbPipeEnd) && handle.socket_info != nil
      info = handle.socket_info
      obj.ivars["__socket__"] = true
      obj.ivars["__encodings__"] = [RB_ENC_BINARY, nil, true]
      obj.ivars["__sync__"] = true
      obj.ivars["@family"] = info[0]
      obj.ivars["@type"] = info[1]
      obj.ivars["@protocol"] = info[2]
    obj.ivars["__lineno__"] = 0
    obj.ivars["__autoclose__"] = !kw.has_key?("autoclose") || rb_truthy?(kw["autoclose"])
    if raw.is_a?(RbString) && raw.data.upcase.include?(":BOM|")
      detect_bom(obj)
    return obj if blk == nil || name != "open"
    begin
      result = @vm.call_proc(blk, [obj])
    ensure
      begin
        @vm.call_method(obj, "close", [], RB_EMPTY_KW, nil, env)
      rescue e
        if !e.is_a?(RbSignal) || e.exc == nil || e.exc.exc_class != "IOError" || e.exc.message != "closed stream"
          raise e
    result

  -> detect_bom(obj)
    return nil if !readable?(obj.ivars["__mode__"])
    fh = obj.ivars["__file__"]
    if fh.is_a?(RbPipeEnd)
      bytes = fh.read_some(4, false)
    else
      bytes = fh.read(4)
    return nil if bytes == nil
    detected = nil
    [RB_ENC_UTF32LE, RB_ENC_UTF32BE, RB_ENC_UTF16LE, RB_ENC_UTF16BE, RB_ENC_UTF8].each ->(enc)
      marker = rb_encoded_scalar(0xfeff, enc)
      if detected == nil && bytes.starts_with?(marker)
        detected = enc
        bytes = bytes.slice(marker.size, bytes.size - marker.size)
    obj.ivars["__buffer__"] = bytes + obj.ivars["__buffer__"]
    obj.ivars["__encodings__"][0] = detected if detected != nil
    detected

  -> attach_directory(stream)
    fd = @open.has_key?(stream.fd) ? @next_fd : stream.fd
    @next_fd = fd + 1 if fd >= @next_fd
    @open[fd] = [stream, "r", stream.encoding, false]
    fd

  -> detach_directory(stream)
    entry = @open[stream.number]
    @open.delete(stream.number) if entry != nil && entry[0] == stream

  -> attach_child(klass, pid, reader, writer, mode, encoding, env)
    fd = @next_fd
    @next_fd += 1
    @open[fd] = [reader == nil ? writer : reader, mode, RB_ENC_UTF8, false]
    obj = attach(klass, "for_fd", [fd], RB_EMPTY_KW, nil, env)
    obj.ivars["__pid__"] = pid
    obj.ivars["__writer__"] = writer
    obj.ivars["__encodings__"] = encoding
    obj.ivars["__sync__"] = true
    obj

  -> flush_pending(obj)
    pending = obj.ivars["__pending_write__"]
    if pending != nil && pending.size > 0
      fh = obj.ivars["__writer__"]
      fh = obj.ivars["__file__"] if fh == nil
      fh.write(pending)
      obj.ivars["__pending_write__"] = ""
    nil

  # dup shares the open file description, not the FILE buffer. Restore the
  # underlying position to the first unread byte before duplicating it.
  -> duplicate_handle(handle, buffered)
    if handle.is_a?(RbPipeEnd)
      return handle if !@native
      fd = rb_dup_fd(handle.fd)
      @vm.raise_exc("Errno::EMFILE", "Too many open files") if fd < 0
      copy = RbPipeEnd.new(@vm, fd)
      copy.socket_info = handle.socket_info
      copy.listener = handle.listener
      return copy
    handle.flush()
    handle.seek(-buffered, 1) if buffered != 0
    return handle if !@native
    mode = handle.mode.gsub("x", "") + rb_byte_string(0)
    fp = rb_dup_stream(handle.stream(), wvalue_bits(mode))
    @vm.raise_exc("Errno::EMFILE", "Too many open files") if fp == 0
    RbCopiedFile.new(handle.path, handle.mode, fp)

  -> duplicate(obj, copy)
    fields = obj.ivars
    fd = fields["__fd__"]
    @vm.raise_exc("IOError", "closed stream") if fd == nil
    @vm.raise_exc("Errno::EBADF", "Bad file descriptor") if !@open.has_key?(fd)
    flush_pending(obj)
    original = @open[fd]
    handle = duplicate_handle(original[0], fields["__buffer__"].size)
    fields["__buffer__"] = "" if !handle.is_a?(RbPipeEnd)
    copy.ivars["__writer__"] = duplicate_handle(fields["__writer__"], 0) if fields["__writer__"] != nil
    @open[@next_fd] = [handle, original[1], original[2], original[3]]
    copy.ivars["__file__"] = handle
    copy.ivars["__fd__"] = @next_fd
    copy.ivars["__pending_write__"] = ""
    copy.ivars["__buffer__"] = ""
    copy.ivars["__encodings__"] = fields["__encodings__"].dup()
    copy.ivars["__autoclose__"] = true
    copy.ivars["__cloexec__"] = true
    @next_fd += 1
    copy

  # Only the standalone runner may change the host's standard descriptors.
  # Copies use independent handles just like other duplicate streams.
  -> duplicate_standard(obj, copy, env)
    number = obj.ivars["__fileno__"]
    @vm.raise_exc("IOError", "closed stream") if obj.ivars["__closed__"]
    real_fd = rb_dup_fd(number)
    @vm.raise_exc("Errno::EMFILE", "Too many open files") if real_fd < 0
    mode = number == 0 ? "r" : "w"
    @open[@next_fd] = [RbPipeEnd.new(@vm, real_fd), mode, RB_ENC_UTF8, false]
    @next_fd += 1
    attach(@vm.c_io, "for_fd", [@next_fd - 1], RB_EMPTY_KW, nil, env, copy)
    copy.ivars.delete("__fileno__")
    copy.ivars["__sync__"] = true
    copy

  -> reopen_standard(obj, args, kw, env)
    number = obj.ivars["__fileno__"]
    source = try_io(args[0], env)
    opened = source == nil
    if opened
      if args.size == 1 && kw["mode"] == nil
        args = [args[0], RbString.new(number == 0 ? "r" : "w")]
      source = attach(@vm.c_file, "new", args, kw, nil, env)
    if !@vm.stream_output
      obj.ivars["__redirect__"] = source.ivars.has_key?("__file__") ? source : source.ivars["__redirect__"]
      return obj
    begin
      if source.ivars.has_key?("__file__")
        @vm.raise_exc("IOError", "closed stream") if source.ivars["__fd__"] == nil
        flush_pending(source)
        handle = source.ivars["__file__"]
        handle.flush()
        real_fd = @descriptors.descriptor(handle)
      else
        @vm.raise_exc("IOError", "closed stream") if source.ivars["__closed__"]
        real_fd = source.ivars["__fileno__"]
      if real_fd == nil || rb_redirect_standard(real_fd, number) != number
        @vm.raise_exc("Errno::EBADF", "Bad file descriptor")
      obj.ivars["__closed__"] = false
    ensure
      close(source) if opened
    obj

  -> reopen(obj, args, kw, env)
    fd = obj.ivars["__fd__"]
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0 || args.size > 2
    source = args.size == 1 ? try_io(args[0], env) : nil
    if source != nil
      @vm.raise_exc("IOError", "closed stream") if fd == nil
      return obj if source == obj
      replacement = RbObject.new(source.klass)
      source.ivars.each ->(key, value) replacement.ivars[key] = value if key.starts_with?("__")
      duplicate(source, replacement)
      obj.klass = source.klass
      obj.singleton_cls = source.singleton_cls
    else
      mode = obj.ivars["__mode__"]
      if args.size == 1 && kw["mode"] == nil && mode != nil
        args = [args[0], RbString.new(mode.gsub("x", ""))]
      replacement = attach(@vm.c_file, "new", args, kw, nil, env)
    close(obj)
    obj.ivars.keys().each ->(key) obj.ivars.delete(key) if key.starts_with?("__")
    replacement.ivars.each ->(key, value) obj.ivars[key] = value
    if fd != nil
      new_fd = obj.ivars["__fd__"]
      @open[fd] = @open[new_fd]
      @open.delete(new_fd)
      obj.ivars["__fd__"] = fd
    obj

  -> close(obj)
    fd = obj.ivars["__fd__"]
    return nil if fd == nil
    error = nil
    begin
      flush_pending(obj)
    rescue e
      error = e
    obj.ivars["__fd__"] = nil
    if @open.has_key?(fd) && obj.ivars["__autoclose__"]
      handle = @open[fd][0]
      @open.delete(fd)
      shared = false
      if !@native
        @open.each ->(other, info) shared = true if info[0] == handle
      handle.close() if !shared
      writer = obj.ivars["__writer__"]
      writer.close() if writer != nil
    if obj.ivars["__pid__"] != nil
      @vm.processes.wait(obj.ivars["__pid__"])
      obj.ivars["__pid__"] = nil
    raise error if error != nil
    nil

  -> dispatch(obj, name, args, env, kw = RB_EMPTY_KW, blk = nil)
    fd = obj.ivars["__fd__"]
    fh = obj.ivars["__file__"]
    mode = obj.ivars["__mode__"]
    if blk == nil && (name == "each" || name == "each_byte" || name == "each_char" || name == "each_codepoint" || name == "each_line")
      return [true, RbEnumerator.new(nil, obj, name, args)]
    if fd == nil && (name == "autoclose?" || name == "autoclose=")
      @vm.raise_exc("IOError", "closed stream")
    case name
    when "initialize" then return [true, initialize_io(obj, args, kw, env)]
    when "external_encoding", "internal_encoding" then return [true, stream_encoding(obj, name, args, kw, env)]
    when "inspect"
      id = obj.klass.subclass_of?(@vm.c_file) ? fh.path : "fd " + fd.to_s
      id = "(closed)" if fd == nil
      return [true, RbString.new("#<" + obj.klass.name + ":" + id + ">")]
    when "stat", "lstat", "atime", "mtime", "ctime", "birthtime"
      @vm.raise_exc("IOError", "closed stream") if fd == nil
      return query(name, [obj], env)
    when "chown"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 2
      update_metadata("chown", [args[0], args[1], RbString.new(fh.path)], env)
      return [true, 0]
    when "reopen" then return [true, reopen(obj, args, kw, env)]
    when "chmod"
      modify("chmod", [args[0], RbString.new(fh.path)], env)
      return [true, 0]
    when "puts", "print", "putc"
      @vm.raise_exc("IOError", "closed stream") if fd == nil
      return [true, output(obj, name, args, env)]
    when "pid"
      @vm.raise_exc("IOError", "closed stream") if fd == nil
      return [true, obj.ivars["__pid__"]]
    when "close_read", "close_write"
      return [true, nil] if fd == nil
      return [true, nil] if obj.ivars["__closed_half__"] == name
      if obj.ivars["__pid__"] != nil && readable?(mode) && writable?(mode)
        obj.ivars["__closed_half__"] = name
        if name == "close_read"
          fh.close()
          obj.ivars["__file__"] = obj.ivars["__writer__"]
          @open[fd][0] = obj.ivars["__writer__"]
          obj.ivars["__mode__"] = "w"
        else
          obj.ivars["__writer__"].close()
          obj.ivars["__mode__"] = "r"
        return [true, nil]
      if (name == "close_read" && writable?(mode)) || (name == "close_write" && readable?(mode))
        @vm.raise_exc("IOError", "closing non-duplex IO for " + (name == "close_read" ? "reading" : "writing"))
      return [true, close(obj)]
    when "closed?" then return [true, fd == nil]
    when "close" then return [true, close(obj)]
    when "path", "to_path"
      path = obj.ivars["__io_path__"]
      return [true, RbString.new(path.data, path.encoding)] if path != nil
      return [true, RbString.new(fh.path, obj.ivars["__path_encoding__"])]
    when "timeout" then return [true, obj.ivars["__io_timeout__"]]
    when "timeout="
      obj.ivars["__io_timeout__"] = args[0]
      return [true, args[0]]
    when "to_io" then return [true, obj]
    when "autoclose?" then return [true, obj.ivars["__autoclose__"]]
    when "autoclose="
      obj.ivars["__autoclose__"] = rb_truthy?(args[0])
      return [true, args[0]]
    case name
    when "advise", "fcntl", "ioctl", "close_on_exec?", "close_on_exec=", "pread", "pwrite", "wait", "wait_readable", "wait_writable", "wait_priority", "set_encoding_by_bom", "fsync", "fdatasync", "each", "each_line", "each_char", "each_byte", "each_codepoint", "getbyte", "getc", "readchar", "readbyte", "ungetbyte", "ungetc", "readlines", "sysseek", "set_encoding", "nonblock?", "nonblock=", "nonblock", "readpartial", "read_nonblock", "write_nonblock", "truncate", "flock", "binmode", "binmode?", "write", "syswrite", "<<", "read", "sysread", "flush", "sync", "sync=", "tell", "pos", "pos=", "seek", "rewind", "eof", "eof?", "fileno", "to_i", "size", "tty?", "isatty", "gets", "readline", "lineno", "lineno="
      @vm.raise_exc("IOError", "closed stream") if fd == nil
      @vm.raise_exc("Errno::EBADF", "Bad file descriptor") if fh.closed?()
    else
      return [false, nil]
    if obj.ivars["__socket__"]
      writing = ["write", "syswrite", "<<", "write_nonblock"].include?(name)
      reading = ["read", "sysread", "read_nonblock", "readpartial", "gets", "readline", "getbyte", "getc"].include?(name)
      @vm.raise_exc("IOError", "not opened for writing") if writing && obj.ivars["@write_closed"]
      @vm.raise_exc("IOError", "not opened for reading") if reading && obj.ivars["@read_closed"]
    if fh.is_a?(RbPipeEnd) && ["pos", "pos=", "tell", "seek", "sysseek", "rewind", "truncate", "flock"].include?(name)
      @vm.raise_exc("Errno::ESPIPE", "Illegal seek")
    case name
    when "advise" then return [true, @descriptors.advise(fh, args, env)]
    when "pread", "pwrite" then return [true, @descriptors.positional(obj, name, args, env)]
    when "close_on_exec?", "close_on_exec=", "fcntl", "ioctl" then return [true, @descriptors.flags(obj, name, args, env)]
    when "wait", "wait_readable", "wait_writable", "wait_priority"
      return [true, RbIOWait.new(@vm, self, env).wait(obj, name, args)]
    when "fsync", "fdatasync"
      fh.flush()
      @vm.raise_exc("Errno::EINVAL", "Invalid argument") if fh.is_a?(RbPipeEnd) || (@native && rb_fsync(fh.stream()) != 0)
      return [true, 0]
    when "set_encoding_by_bom"
      enc = obj.ivars["__encodings__"]
      @vm.raise_exc("ArgumentError", "ASCII incompatible encoding needs binmode") if !enc[2]
      @vm.raise_exc("ArgumentError", "encoding conversion is set") if enc[1] != nil
      @vm.raise_exc("ArgumentError", "encoding is set to " + enc[0].name + " already") if enc[0] != RB_ENC_BINARY
      return [true, detect_bom(obj)]
    when "set_encoding" then return [true, stream_encoding(obj, name, args, kw, env)]
    when "nonblock?" then return [true, obj.ivars["__nonblock__"]]
    when "nonblock=", "nonblock"
      old = obj.ivars["__nonblock__"]
      obj.ivars["__nonblock__"] = args.size == 0 || rb_truthy?(args[0])
      return [true, args[0]] if name == "nonblock="
      begin
        value = @vm.call_proc(blk, [obj])
      ensure
        obj.ivars["__nonblock__"] = old
      return [true, value]
    when "truncate" then return [true, truncate_file(obj, args, env)]
    when "flock"
      @vm.raise_exc("NotImplementedError", "native flock unavailable") if !@native
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      flags = @vm.rb_to_int(args[0], env)
      fh.flush()
      if (flags & 4) == 0 && @vm.scheduling
        @vm.raise_exc("Errno::EINVAL", "Invalid argument") if flags != 1 && flags != 2 && flags != 8
        while rb_flock(fh.stream(), flags | 4) != 0
          @vm.tasks.pause(~0.005)
        return [true, 0]
      return [true, rb_flock(fh.stream(), flags) == 0 ? 0 : false]
    when "binmode"
      obj.ivars["__encodings__"] = [RB_ENC_BINARY, nil, true]
      return [true, obj]
    when "binmode?" then return [true, obj.ivars["__encodings__"][2]]
    when "fileno", "to_i" then return [true, fd]
    when "tty?", "isatty" then return [true, @native && rb_is_tty(@descriptors.descriptor(fh)) != 0]
    when "sync" then return [true, obj.ivars["__sync__"] == true]
    when "sync="
      obj.ivars["__sync__"] = rb_truthy?(args[0])
      return [true, args[0]]
    when "flush"
      flush_pending(obj)
      fh.flush()
      obj.ivars["__writing__"] = false
      return [true, obj]
    when "pos", "tell" then return [true, fh.tell - obj.ivars["__buffer__"].size]
    when "lineno", "lineno="
      @vm.raise_exc("IOError", "not opened for reading") if !readable?(mode)
      if name == "lineno="
        @vm.raise_exc("TypeError", "no implicit conversion from nil to integer") if args[0] == nil
        number = @vm.rb_to_int(args[0], env)
        @vm.raise_exc("RangeError", "integer out of range") if number < -2147483648 || number > 2147483647
        obj.ivars["__lineno__"] = number
        return [true, args[0]]
      return [true, obj.ivars["__lineno__"]]
    when "size"
      fh.flush()
      return query("size", [obj], env)
    when "pos=", "seek", "rewind", "sysseek"
      if name == "seek" || name == "sysseek"
        @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size == 0 || args.size > 2
      pos = name == "rewind" ? 0 : @vm.rb_to_int(args[0], env)
      @vm.raise_exc("RangeError", "integer too big to convert to long") if pos < -(1 << 63) || pos >= (1 << 63)
      whence = 0
      if args.size > 1
        if args[1].is_a?(RbSym)
          whence = {"SET" => 0, "CUR" => 1, "END" => 2}[args[1].name]
          @vm.raise_exc("ArgumentError", "invalid whence") if whence == nil
        else
          whence = @vm.rb_to_int(args[1], env)
      if name == "sysseek" && obj.ivars["__buffer__"].size > 0
        @vm.raise_exc("IOError", "sysseek for buffered IO")
      pos -= obj.ivars["__buffer__"].size if whence == 1
      obj.ivars["__buffer__"] = ""
      @vm.raise_exc("Errno::EINVAL", "Invalid argument") if (pos < 0 && whence == 0) || whence < 0 || whence > 2
      fh.seek(pos, whence)
      obj.ivars["__writing__"] = false
      return [true, fh.tell] if name == "sysseek"
      obj.ivars["__lineno__"] = 0 if name == "rewind"
      return [true, name == "pos=" ? pos : 0]
    when "write", "syswrite", "<<", "write_nonblock"
      return write_bytes(obj, name, args, kw, env)
    else
      if !readable?(mode)
        @vm.raise_exc("IOError", "not opened for reading")
      @vm.raise_exc("Errno::EISDIR", "Is a directory - " + fh.path) if File.directory?(fh.path)
      if obj.ivars["__writing__"] == true
        fh.flush()
        obj.ivars["__writing__"] = false
      if name == "eof" || name == "eof?"
        return [true, false] if obj.ivars["__buffer__"].size > 0
        if fh.is_a?(RbPipeEnd)
          chunk = fh.read_some(8192, false)
          obj.ivars["__buffer__"] = chunk if chunk != nil
          return [true, chunk == nil]
        return [true, fh.tell >= fh.size]
      if name != "read" && name != "sysread" && name != "read_nonblock" && name != "readpartial"
        return [true, RbInput.new(@vm, self, obj, env).dispatch(name, args, kw, blk)]
      return [true, read_bytes(obj, name, args, kw, env)]

  # Linux sockets use MSG_DONTWAIT semantics for a single operation.
  # The guest-visible file status flags stay unchanged on those sockets.
  -> mark_nonblock(obj)
    obj.ivars["__nonblock__"] = true if !@linux || !obj.ivars["__socket__"]

  -> read_bytes(obj, name, args, kw, env)
    fh = obj.ivars["__file__"]
    memory = obj.ivars["__string_io__"]
    partial = name != "read" && (memory == nil || (args.size > 0 && args[0] != nil))
    nonblock = name == "read_nonblock"
    mark_nonblock(obj) if nonblock
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size > 2 || (partial && args.size == 0)
    length = !partial && (args.size == 0 || args[0] == nil) ? nil : @vm.rb_to_int(args[0], env)
    @vm.raise_exc("ArgumentError", "negative length " + length.to_s + " given") if length != nil && length < 0
    dest = nil
    if args.size > 1 && args[1] != nil
      dest = @vm.require_string(args[1], env)
      return dest if name == "sysread" && length == 0 && memory == nil
      dest.check_mut!
      dest.data = ""
    if memory != nil
      data = memory.read(length)
    else
      buffer = obj.ivars["__buffer__"]
      if buffer.size > 0 && (name == "sysread" || (partial && obj.ivars["__universal__"] == true))
        @vm.raise_exc("IOError", name + " for buffered IO")
      n = length == nil || length > buffer.size ? buffer.size : length
      data = buffer.slice(0, n)
      obj.ivars["__buffer__"] = buffer.slice(n, buffer.size - n)
      while length == nil || data.size < length
        break if partial && data.size > 0
        limit = length == nil ? 65536 : length - data.size
        limit = 65536 if limit > 65536
        if fh.is_a?(RbPipeEnd)
          chunk = fh.read_some(limit, nonblock)
          if chunk == :wait_readable
            @vm.raise_exc("IO::EAGAINWaitReadable", "Resource temporarily unavailable") if kw["exception"] != false
            return RbSym.new("wait_readable")
        elsif obj.ivars["__fifo__"] && @vm.scheduling
          worker = Future.async -> fh.read(limit)
          chunk = wait_for_io(worker)
        else
          chunk = fh.read(limit)
        break if chunk == nil || chunk.size == 0
        data += chunk
    if length != nil && length > 0 && data.size == 0
      @vm.raise_exc("EOFError", "end of file reached") if partial && (!nonblock || kw["exception"] != false)
      return nil
    encoding = memory == nil ? obj.ivars["__encodings__"] : [memory.encoding, nil]
    enc = length != nil ? RB_ENC_BINARY : encoding[0]
    enc = @vm.encodings.external if enc == nil
    if length == nil && encoding[1] != nil
      data = rb_transcode(@vm, data, enc, encoding[1], obj.ivars["__encoding_opts__"] || RB_EMPTY_KW)
      enc = encoding[1]
    return RbString.new(data, enc) if dest == nil
    dest.data = data
    dest.encoding = enc if length == nil
    dest

  -> as_string(part, env)
    return part if part.is_a?(RbString)
    if @vm.lookup_method_on(part, "to_s") != nil || @vm.class_of(part) == @vm.c_basic_object
      text = @vm.call_method(part, "to_s", [], RB_EMPTY_KW, nil, env)
      return text if text.is_a?(RbString)
    RbString.new(rb_to_s(part))

  -> put_line(obj, item, active, env)
    items = item.is_a?(RbString) ? nil : @vm.try_array(item, env)
    if items != nil
      key = wvalue_bits(items) ## int
      if !active.has_key?(key)
        active[key] = true
        items.each ->(value) put_line(obj, value, active, env)
        active.delete(key)
        return nil
      item = RbString.new('[...]')
    str = as_string(item, env)
    str = RbString.new(str.data + "\n", str.encoding) if !str.data.ends_with?("\n")
    @vm.call_method(obj, "write", [str], RB_EMPTY_KW, nil, env)

  -> output(obj, name, args, env)
    if name == "putc"
      @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != 1
      first = args[0]
      if first.is_a?(RbString)
        data = first.data
        data = data.slice(0, rb_char_width(data, 0, first.encoding)) if data.size > 0
      else
        data = rb_byte_string(@vm.rb_to_int(first, env) & 255)
      @vm.call_method(obj, "write", [RbString.new(data)], RB_EMPTY_KW, nil, env)
      return first
    if name == "puts"
      args = [nil] if args.size == 0
      active = {}
      args.each ->(item) put_line(obj, item, active, env)
    else
      args = [@vm.globals["$_"]] if args.size == 0
      i = 0
      while i < args.size
        if i > 0 && @vm.globals["$,"] != nil
          @vm.call_method(obj, "write", [@vm.globals["$,"]], RB_EMPTY_KW, nil, env)
        @vm.call_method(obj, "write", [args[i]], RB_EMPTY_KW, nil, env)
        i += 1
      if @vm.globals["$\\"] != nil
        @vm.call_method(obj, "write", [@vm.globals["$\\"]], RB_EMPTY_KW, nil, env)
    nil

  -> write_bytes(obj, name, args, kw, env)
    fh = obj.ivars["__writer__"]
    fh = obj.ivars["__file__"] if fh == nil
    mode = obj.ivars["__mode__"]
    count = 0
    if name == "syswrite" && obj.ivars["__writing__"] == true
      @vm.builtin_warning("syswrite for buffered IO", env)
    mark_nonblock(obj) if name == "write_nonblock"
    i = 0
    while i < args.size
      text = as_string(args[i], env)
      i += 1
      data = text.data
      next if data.size == 0 && name == "write"
      @vm.raise_exc("IOError", "not opened for writing") if !writable?(mode)
      if name == "write" || name == "<<"
        newline = obj.ivars["__newline__"]
        data = data.gsub("\n", newline == "cr" ? "\r" : "\r\n") if newline == "cr" || newline == "crlf"
        enc = obj.ivars["__encodings__"][0]
        if enc != nil && enc != RB_ENC_BINARY && (enc != @vm.encodings.external || obj.ivars["__encodings__"][1] != nil)
          data = rb_transcode(@vm, data, text.encoding, enc, obj.ivars["__encoding_opts__"] || RB_EMPTY_KW)
      if fh.is_a?(RbPipeEnd)
        if obj.ivars["__sync__"] != true && (name == "write" || name == "<<")
          obj.ivars["__pending_write__"] += data
          count += data.size
          flush_pending(obj) if obj.ivars["__pending_write__"].size >= 8192
          next
        flush_pending(obj)
        amount = fh.write(data, name == "write_nonblock" || (name == "syswrite" && obj.ivars["__nonblock__"]))
        if amount == :wait_writable
          @vm.raise_exc("IO::EAGAINWaitWritable", "Resource temporarily unavailable") if kw["exception"] != false
          return [true, RbSym.new("wait_writable")]
        count += amount
      else
        if readable?(mode) && !obj.ivars["__fifo__"] && obj.ivars["__writing__"] != true
          fh.seek(fh.tell - obj.ivars["__buffer__"].size, 0)
          obj.ivars["__buffer__"] = ""
        obj.ivars["__writing__"] = true
        count += fh.write(data)
    if obj.ivars["__sync__"] == true || name == "syswrite" || name == "write_nonblock"
      fh.flush()
      obj.ivars["__writing__"] = false
    return [true, name == "<<" ? obj : count]

  -> copy_target(value, writing, opened, env)
    converted = try_io(value, env)
    return converted if converted != nil
    if value.is_a?(RbString) || @vm.lookup_method_on(value, "to_path") != nil
      stream = attach(@vm.c_file, "new", [value, RbString.new(writing ? "wb" : "rb")], RB_EMPTY_KW, nil, env)
      opened.push(stream)
      return stream
    value

  -> copy_stream(args, env)
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size < 2 || args.size > 4
    limit = args.size > 2 && args[2] != nil ? @vm.rb_to_int(args[2], env) : nil
    offset = args.size > 3 && args[3] != nil ? @vm.rb_to_int(args[3], env) : nil
    opened = []
    restore = nil
    total = 0
    begin
      src = copy_target(args[0], false, opened, env)
      dest = copy_target(args[1], true, opened, env)
      if offset != nil
        if !src.is_a?(RbObject) || !src.klass.subclass_of?(@vm.c_io)
          @vm.raise_exc("ArgumentError", "cannot specify src_offset for non-IO")
        restore = dispatch(src, "tell", [], env)[1]
        dispatch(src, "seek", [offset], env)
      stdin = src == @vm.constants["STDIN"] && @native
      method = @vm.lookup_method_on(src, "readpartial") != nil || (src.is_a?(RbObject) && src.klass.subclass_of?(@vm.c_io)) ? "readpartial" : "read"
      buffer = RbString.new("", RB_ENC_BINARY)
      while limit == nil || total < limit
        n = limit == nil ? 16384 : limit - total
        n = 16384 if n > 16384
        if stdin
          bits = rb_read_fd(0, n)
          break if bits == 0
          part = RbString.new(wvalue_from_bits(bits), RB_ENC_BINARY)
        else
          begin
            part = @vm.call_method(src, method, [n, buffer], RB_EMPTY_KW, nil, env)
          rescue sig
            break if sig.is_a?(RbSignal) && sig.exc != nil && sig.exc.exc_class == "EOFError"
            raise sig
        break if part == nil || part.data.size == 0
        @vm.call_method(dest, "write", [part], RB_EMPTY_KW, nil, env)
        total += part.data.size
      if dest.is_a?(RbObject) && dest.klass.subclass_of?(@vm.c_io)
        @vm.call_method(dest, "flush", [], RB_EMPTY_KW, nil, env)
    ensure
      dispatch(src, "seek", [restore], env) if restore != nil
      opened.each ->(io) close(io)
    total
