# Name hints — what an undefined-name error can say about the name: the closest
# one in scope, or the Tungsten spelling of a familiar name from another
# language. Lowering and the interpreter share them, so both say the same.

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
  best = closest_name(name, candidates)
  if best != nil
    return message + "\nhelp: did you mean '" + best + "'?"
  message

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
