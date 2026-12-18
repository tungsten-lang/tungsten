# File.fnmatch operates on characters. Keep alternative positions on a work
# list so repeated stars do not cause recursive exponential backtracking.
+ RbGlob
  -> new(flags)
    @escape = (flags & 1) == 0
    @pathname = (flags & 2) != 0
    @dot = (flags & 4) != 0
    @fold = (flags & 8) != 0
    @ext = (flags & 16) != 0

  -> matches?(pattern, value)
    text = (@fold ? value.downcase : value).chars
    todo = [(@fold ? pattern.downcase : pattern).chars]
    while todo.size > 0
      pat = todo.pop()
      next if @ext && expand(pat, todo)
      return true if match_chars(pat, text)
    false

  # Expand one balanced brace at a time. Commas inside a nested brace
  # (or following an escape) are part of the alternative.
  -> expand(pat, todo)
    depth = 0
    parts = []
    start = 0
    i = 0
    while i < pat.size
      c = pat[i]
      if @escape && c == "\\"
        i += 1
      elsif c == "{"
        start = i if depth == 0
        depth += 1
      elsif depth == 1 && (c == "," || c == "}")
        parts.push(i)
        if c == "}"
          first = start + 1
          prefix = pat.slice(0, start)
          suffix = pat.slice(i + 1, pat.size - i - 1)
          parts.each ->(last)
            todo.push(prefix + pat.slice(first, last - first) + suffix)
            first = last + 1
          return true
      elsif c == "}" && depth > 0
        depth -= 1
      i += 1
    false

  -> match_range(pat, pos, c)
    return nil if pos >= pat.size
    inverse = pat[pos] == "^" || pat[pos] == "!"
    pos += 1 if inverse
    found = false
    while pos < pat.size && pat[pos] != ']'
      pos += 1 if @escape && pat[pos] == "\\" && pos + 1 < pat.size
      low = pat[pos]
      pos += 1
      if pos + 1 < pat.size && pat[pos] == "-" && pat[pos + 1] != ']'
        pos += 1
        pos += 1 if @escape && pat[pos] == "\\" && pos + 1 < pat.size
        found = true if low <= c && c <= pat[pos]
        pos += 1
      elsif low == c
        found = true
    return nil if pos == pat.size || found == inverse
    pos + 1

  -> match_chars(pat, text)
    pending = [[0, 0]]
    seen = {}
    while pending.size > 0
      state = pending.pop()
      i = state[0]
      j = state[1]
      if i == pat.size
        return true if j == text.size
        next
      key = i * (text.size + 1) + j
      next if seen.has_key?(key)
      seen[key] = true
      token = pat[i]
      c = j < text.size ? text[j] : nil
      at_start = j == 0 || (@pathname && text[j - 1] == "/")
      hidden = !@dot && at_start && c == "."
      wildcard = c != nil && !hidden && (!@pathname || c != "/")
      if token == "*"
        if @pathname && (i == 0 || pat[i - 1] == "/") && i + 2 < pat.size && pat[i + 1] == "*" && pat[i + 2] == "/"
          pending.push([i + 3, j])
          if !hidden
            k = j
            while k < text.size && text[k] != "/"
              k += 1
            pending.push([i, k + 1]) if k < text.size
        elsif !hidden
          pending.push([i, j + 1]) if wildcard
          pending.push([i + 1, j])
      elsif token == "?"
        pending.push([i + 1, j + 1]) if wildcard
      elsif token == '['
        if wildcard
          after = match_range(pat, i + 1, c)
          pending.push([after, j + 1]) if after != nil
      else
        i += 1 if @escape && token == "\\" && i + 1 < pat.size
        pending.push([i + 1, j + 1]) if c == pat[i]
    false

# Dir.glob expands braces in source order and matches one component at a
# time. Keep the physical directory separate from the returned spelling
# so base:, leading ./ and repeated separators survive traversal.
+ RbPathGlob
  -> new(@vm, @files, @env, @flags, @sorted, base)
    @has_base = base != ""
    @base = @has_base ? base : "."
    @matcher = RbGlob.new(@flags & 7)
    @dot = (@flags & 4) != 0
    @escape = (@flags & 1) == 0
    @results = []

  -> collect(patterns, block, single_string)
    patterns.each ->(pattern)
      if single_string && pattern.is_a?(RbString) && pattern.data.include?(rb_byte_string(0))
        @vm.raise_exc("ArgumentError", "nul-separated glob pattern is deprecated")
      str = @files.path_string(pattern, @env)
      pending = [str.data.chars]
      while pending.size > 0
        chars = pending.pop()
        alternatives = []
        if @matcher.expand(chars, alternatives)
          while alternatives.size > 0
            pending.push(alternatives.pop())
        elsif chars.size > 0
          visit(chars.join(""), str.encoding)
    return @results if block == nil
    @results.each ->(entry) @vm.call_proc(block, [entry])
    nil

  -> visit(pattern, encoding)
    parts = []
    i = 0
    while i < pattern.size && pattern.byte_at(i) == 47
      i += 1
    prefix = pattern.slice(0, i)
    root = i > 0 ? "/" : @base
    while i < pattern.size
      start = i
      while i < pattern.size && pattern.byte_at(i) != 47
        i += 1
      token = pattern.slice(start, i - start)
      sep = i
      while i < pattern.size && pattern.byte_at(i) == 47
        i += 1
      parts.push([token, pattern.slice(sep, i - sep)])
    return nil if !File.directory?(root)
    partial = []
    seen = {}
    # A recursive component can consume zero or more directories. Visit
    # each (pattern position, path) once even with consecutive ** tokens.
    queue = [[root, prefix, 0, false]]
    while queue.size > 0
      state = queue.pop()
      dir = state[0]
      path = state[1]
      index = state[2]
      descended = state[3]
      key = index.to_s + ":" + path
      next if seen.has_key?(key)
      seen[key] = true
      if index == parts.size
        partial.push(path) if path.size > 0
        next
      part = parts[index][0]
      slash = parts[index][1]
      recursive = part == "**" && slash != ""
      queue.push([dir, path, index + 1, descended]) if recursive
      if recursive && @has_base && index + 1 == parts.size && path == ""
        partial.push(slash)
      # A literal path component needs search permission on the parent,
      # but no directory listing. lstat also admits dangling symlinks.
      if !part.include?("*") && !part.include?("?") && !part.include?('[') && (!@escape || !part.include?("\\"))
        actual = dir == "/" ? "/" + part : dir + "/" + part
        next if slash == "" ? File.lstat(actual) == nil : !File.directory?(actual)
        queue.push([actual, path + part + slash, index + 1, false])
        next
      names = File.entries(dir)
      next if names == nil
      after_star = index > 0 && parts[index - 1][0] == "**"
      names.unshift(".") if !recursive && !descended && (!after_star || @dot)
      names.each ->(entry)
        if recursive
          next if entry == "." || entry == ".." || (!@dot && entry.starts_with?("."))
        else
          next if !@matcher.matches?(part, entry)
        actual = dir == "/" ? "/" + entry : dir + "/" + entry
        if slash != ""
          if recursive
            info = File.lstat(actual)
            next if info == nil || info.symlink?() || !info.directory?()
          else
            next if !File.directory?(actual)
        queue.push([actual, path + entry + slash, recursive ? index : index + 1, recursive])
    partial = partial.sort() if @sorted
    partial.each ->(path) @results.push(RbString.new(path, encoding))
