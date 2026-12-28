# Name hints — what an undefined-name error can say about the name: the closest
# one in scope, or the Tungsten spelling of a familiar name from another
# language, and where the source uses it. Lowering and the interpreter share
# them, so both say the same. A compiled program finds the closest method when
# it runs, by the same rule (core/runtime/near_match.w).

use naming

# Single-character edits that turn `a` into `b`: insert, delete, replace, or
# swap two neighbours. Anything above `limit` comes back as limit + 1.
-> name_edit_distance(a, b, limit)
  n = a.size()
  m = b.size()
  if n - m > limit || m - n > limit
    return limit + 1
  before = nil
  prev = []
  j = 0
  while j <= m
    prev.push(j)
    j += 1
  i = 1
  while i <= n
    ca = a.slice(i - 1, 1)
    row = [i]
    low = i
    j = 1
    while j <= m
      cb = b.slice(j - 1, 1)
      d = prev[j - 1]
      if ca != cb
        d += 1
      if prev[j] + 1 < d
        d = prev[j] + 1
      if row[j - 1] + 1 < d
        d = row[j - 1] + 1
      if i > 1 && j > 1 && ca == b.slice(j - 2, 1) && cb == a.slice(i - 2, 1)
        if before[j - 2] + 1 < d
          d = before[j - 2] + 1
      row.push(d)
      if d < low
        low = d
      j += 1
    if low > limit
      return limit + 1
    before = prev
    prev = row
    i += 1
  prev[m]

# The candidate nearest to `name`, or nil when none is close: one edit for a
# name of 3 to 5 characters, two up to 8, three beyond. Shorter names are never
# matched, since almost any other short name is one edit away. The first of
# equally close candidates wins, so list the nearest scope first.
-> closest_name(name, candidates)
  size = name.size()
  if size < 3
    return nil
  limit = 3
  if size < 9
    limit = 2
  if size < 6
    limit = 1
  best = nil
  best_distance = limit + 1
  n = candidates.size()
  i = 0
  while i < n
    candidate = candidates[i]
    # Compiler temporaries (`__self`) and globals (`$name`) are not suggestions.
    if candidate != name && !candidate.starts_with?("_") && !candidate.starts_with?("$")
      d = name_edit_distance(name, candidate, best_distance - 1)
      if d < best_distance
        best = candidate
        best_distance = d
        if d == 1
          return best
    i += 1
  best

# A class name has a small letter after its capital: `Tank`, not `TANK`.
-> class_like_name?(name)
  first = name.slice(0, 1)
  if first < "A" || first > "Z"
    return false
  i = 1
  while i < name.size()
    c = name.slice(i, 1)
    if c >= "a" && c <= "z"
      return true
    i += 1
  false

# The message for a name nothing defines. `candidates` are the names it could
# have been meant for.
-> undefined_name_message(name, candidates)
  message = "Undefined variable or method '[name]'"
  if class_like_name?(name)
    message = "Undefined class '[name]'"
  hint = foreign_name_hint(name)
  if hint != nil
    return message + " — " + hint
  message + closest_name_help(name, candidates)

# The message for a call to a function nothing defines.
-> unknown_function_message(name, functions)
  message = "unknown function '[name]'"
  hint = foreign_name_hint(name)
  if hint != nil
    return message + " — " + hint
  message + closest_name_help(name, functions)

# The end of an undefined-name message: empty when no candidate is close.
-> closest_name_help(name, candidates)
  best = closest_name(name, candidates)
  if best == nil
    return ""
  "\nhelp: did you mean '" + best + "'?"

# The core classes a program can name without loading them (`auto` lines in
# core/tungsten.w), noted by whoever reads them: the loader or the interpreter.
autoload_class_names = {registry: nil}

# The classes in `known` and those of core.
-> class_name_candidates(known)
  names = []
  known.keys().each -> (name)
    names.push("" + name.to_s()) if !name.to_s().include?("$")
  registry = autoload_class_names[:registry]
  if registry != nil
    registry.keys().each -> (name)
      names.push("" + name.to_s())
  names

# Familiar names from other languages, mapped to the Tungsten idiom. Consulted
# only for names the program does not define. Keep entries to names that are
# overwhelmingly likely to be a translation slip (Ruby/Python/JS/Go/Java).
-> foreign_name_hint(name)
  case name
    "puts" => "Tungsten prints with `<<`: << expression"
    "print" => "Tungsten prints with `<<` (newline included): << expression"
    "println" => "Tungsten prints with `<<`: << expression"
    "printf" => "Tungsten prints with `<<` and \[..\] interpolation: << \"x = \[x\]\""
    "echo" => "Tungsten prints with `<<`: << expression"
    "console" => "Tungsten prints with `<<`: << expression"
    "fmt" => "Tungsten prints with `<<`: << expression"
    "System" => "Tungsten prints with `<<`: << expression"
    "std" => "Tungsten prints with `<<`: << expression"
    "len" => "length is a method: value.size()"
    "lambda" => "blocks are written with `->`: list.map -> item * 2"
    "require" => "Tungsten imports with `use`: use core/tensor"
    "require_relative" => "Tungsten imports with `use`: use core/tensor"
    "import" => "Tungsten imports with `use`: use core/tensor"
    "str" => "convert with .to_s(): value.to_s()"
    "input" => "read a line with gets()"
    "elif" => "Tungsten spells it `elsif`"
    "continue" => "Tungsten spells it `next`"
    "end" => "a Tungsten block ends where its indentation does"
    "null" => "Tungsten's missing value is `nil`"
    "None" => "Tungsten's missing value is `nil`"
    "True" => "Tungsten booleans are lowercase: true"
    "False" => "Tungsten booleans are lowercase: false"
    => nil

# A build-time define the toolchain documents (`--fast-math` sets FAST_MATH) is
# nil in a build that does not set it; any other unset name is undefined.
-> unset_build_define?(name)
  name == "FAST_MATH"

# -- Place --
#
# A name's node is shared by all its uses and carries no position, so the
# source is searched for the use an error is about: [row, col, length], or nil.

# The first bare use of `name` on or after line `row` of a file.
-> name_place_from(path, row, name)
  source = path == nil || row == nil ? nil : read_file(path)
  if source == nil
    return nil
  lines = source.split("\n")
  open = []
  i = row - 1
  while i >= 0 && i < lines.size()
    col = bare_name_col(lines[i], name, open)
    if col > 0
      return [i + 1, col, name.size()]
    i += 1
  nil

# The first bare use of `name` in the function that starts at line `first`, or
# in the top-level code when `first` is nil.
-> bare_name_place(lines, first, name, strings_span_lines)
  i = first == nil ? 0 : first - 1
  own_indent = first == nil ? -1 : line_indent(lines[i])
  # Top-level code skips the lines of definitions, which have their own names.
  skip_indent = nil
  open = []
  while i < lines.size()
    line = lines[i]
    indent = line_indent(line)
    if open.size() == 0 && indent < line.size()
      if first != nil && i >= first && indent <= own_indent
        return nil
      if skip_indent != nil && indent <= skip_indent
        skip_indent = nil
      if first == nil && skip_indent == nil && definition_line?(line, indent)
        skip_indent = indent
    col = bare_name_col(line, name, open)
    if col > 0 && skip_indent == nil
      return [i + 1, col, name.size()]
    if !strings_span_lines
      open = []
    i += 1
  nil

-> line_indent(line)
  i = 0
  while i < line.size() && line.slice(i, 1) in (" " "\t")
    i += 1
  i

-> definition_line?(line, indent)
  rest = line.slice(indent, line.size() - indent)
  rest.starts_with?("-> ") || rest.starts_with?("fn ") || rest.starts_with?("+ ") || rest.starts_with?("trait ")

# The 1-based column of the first use of `name` as a bare word on the line:
# in code or in the brackets of a string interpolation, and not a method
# (`.name`), a variable of another kind (`@name`, `$name`), a symbol (`:name`)
# or a hash key (`name:`). `open` holds the strings and interpolations open at
# the start of the line, innermost last, and is left as the line's end has it.
-> bare_name_col(line, name, open)
  n = line.size()
  m = name.size()
  col = 0
  i = 0
  while i < n
    c = line.slice(i, 1)
    inside = nil
    if open.size() > 0
      inside = open[open.size() - 1]
    if inside == :string
      if c == "\\"
        i += 1
      elsif c == "\""
        open.pop()
      elsif c == "\["
        open.push(:brackets)
    elsif c == "\""
      open.push(:string)
    elsif c == "#" && open.size() == 0
      return col
    elsif c == "\[" && inside == :brackets
      open.push(:brackets)
    elsif c == "]" && inside == :brackets
      open.pop()
    elsif col == 0 && i + m <= n && line.slice(i, m) == name && bare_name_edges?(line, i, i + m, n)
      col = line.slice(0, i).chars().size() + 1
    i += 1
  col

-> bare_name_edges?(line, from, to, n)
  if from > 0
    before = line.slice(from - 1, 1)
    if name_char?(before) || before in ("@" "$" ":")
      return false
    # `a.name` is a method; `1..name` is a use.
    if before == "." && !(from > 1 && line.slice(from - 2, 1) == ".")
      return false
  if to < n
    after = line.slice(to, 1)
    if name_char?(after) || after == "?"
      return false
    if after == ":"
      return false
  true

-> name_char?(c)
  if (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || c == "_"
    return true
  utf8_byte_length(c) > 1
