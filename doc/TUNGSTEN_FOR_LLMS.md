# Tungsten Language Reference (for LLMs)

Tungsten is an indentation-based, object-oriented language with Ruby-like
semantics and Python-like syntax density.

Two ways to run code (see **Engines** at the bottom):

- `bin/tungsten file.w` — compile through WIRE and run from the build cache
- `bin/tungsten -o app file.w && ./app` — compile to a native binary

## Basics

```tungsten
# Print to stdout
<< "hello world"

# Variables (no keyword needed)
name = "Tungsten"
x = 42

# Multiple assignment: right side first, so this swaps; also
# `head, *rest = list`, `(a, b), c = v`, `@x, h[k] = 1, 2`
x, y = y, x

# `go`, `fn`, `on` are keywords only in `go -> …`, `fn name(…)` and an
# `on TARGET` guard; elsewhere they are ordinary names (`on = true`)

# String interpolation uses [ ]  (but a [ right after ESC is literal,
# so ANSI sequences like "\e[K" are safe; \[ escapes explicitly)
<< "hello [name], [x * 2]"
```

## Functions

```tungsten
# Method definition
-> greet(name)
  << "hello [name]"

# Anonymous reference (position)
-> greet/1
  << "hello [@1]"

# Anonymous lambda
double = ->(x) x * 2
<< double.call(21)

# Unary composition: construction does not invoke either operand.
inc = ->(x) x + 1
h = double ∘ inc
<< h.call(3)                 # 8, equivalent to double(inc(3))
# Named functions and receiver methods also work: f ∘ obj.normalize.

# Partial application: a bare `_` argument is a placeholder
inc = add(1, _)              # ->(x) add(1, x)
<< inc.call(41)              # 42
<< [1, 2, 3].map(add(10, _)) # [11, 12, 13]

# Method reference: `name/N` is the function as a closure of arity N
ref = add/2
<< ref.call(20, 22)          # 42
<< ref.arity                 # 2
<< (add/2).curry.call(1).call(2)   # 3  (parenthesize: `/` binds looser than `.`)

# Arity is checked at compile time where the callee is known:
# add(1) or add(1, 2, 3) is E_LOWER_ARITY, never nil-padded or truncated.
# Runtime builtins have fixed signatures too: [1, 2].push(3, 4) is
# E_LOWER_ARITY, and on an erased receiver a rescuable ArgumentError.

# Pure function, auto-memoized
fn fib(n)
  if n <= 1
    n
  else
    fib(n - 1) + fib(n - 2)

# Arity shorthand: args are @1, @2, …
-> add/2
  @1 + @2

# Anonymous reference (@1.x)
-> distance/1
  << "hello [x' - x]"

# Typed signature: parameter types in ( ) AFTER the arg list, then an
# optional return type. Positional — one type per parameter, in order.
# This is the ONLY way to type a signature (there is no inline `arg ## T`).
# It makes hot code run at machine speed — raw i64/f64 and raw typed-array
# access, no NaN-boxing.
-> add(a, b) (i64 i64) i64
  a + b

-> dot(xs, ys, n) (f64[] f64[] i64) f64   # typed-array + int params, f64 return
  ...

# Two typed-array parameters of a top-level function are never the same array,
# nor a slice next to its original, when it stores into one of them by index:
# --release code relies on it and does not check. A development build and the
# interpreter raise ArgumentError "'smooth' takes separate arrays, but 'out'
# and 'src' share memory". Arrays that are only read may be the same one:
# dot(xs, xs, n).
-> smooth(out, src, n) (f64[] f64[] i64) i64
  ...
# To allow it, store through a second name; nothing is assumed about that one.
-> xor_row(a, i, b, j, n) (i64[] i64 i64[] i64 i64) i64
  into = a                              # a may hold b in another row
  k = 0
  while k < n
    into[i + k] = into[i + k] ^ b[j + k]
    k += 1
  0

# Machine types: i64 u64 i32 u8 f64 f32 bool ; typed arrays: i64[] f64[] u8[] …
# Low-precision float arrays store one rounding of each f64 (nearest, ties to
# even) and load exactly: f16[N] bf16[N], and the OCP 8-bit floats
# f8_e4m3[N] (max 448, overflow -> NaN) and f8_e5m2[N] (max 57344, -> inf).
# Return type may also be a class: -> build(cap) (i64) string_buffer
# Inside a body, type an accumulator with `## i64` / `## f64`; `~3.0` is a raw
# float literal. Untyped decimal integer literals already infer wrapping i64
# on the compiled path. `## int` / BigInt literals / `**` stay promoting.
# `## T` applies to the whole expression before it (`x = a * b ## i64`); a
# float expression is computed in floating point, then truncated once:
# `(a * ~48000.0) ## i64` == `(a * ~48000.0).to_i`. A cast used as an operand
# needs its own parens: `((a * ~2.5) ## i64) + 1` (`## T` runs to the `)`).
```

## Blocks

```tungsten
# Inline block
[1, 2, 3].each ->(x) << x

# Implicit #each
[1, 2, 3] ->(x) << x * 2

# Free arg binding
[1, 2, 3] -> << x
[1, 2, 3] -> << i

# Multiline block with ->
[1, 2, 3].each ->(x)
  << x * 2

# Multiline block - implicit each
[1, 2, 3] ->(x)
  << x * 2

# Multiline block - implicit each
[1, 2, 3] ->
  << x * 2
```

## Control Flow

```tungsten
x = 7

if x > 10
  << "big"
elsif x > 5
  << "medium"
else
  << "small"

# Suffix form
<< "positive" if x > 0

# While loop
while x > 0
  x -= 1

# Case with expression
value = 2
case value
  when 1
    << "one"
  when 2, 3
    << "two or three"
  else
    << "other"

# Case without expression (guard clauses)
y = 7
case
when y > 10
  << "big"
when y > 5
  << "medium"
else
  << "small"
```

## Classes

```tungsten
# + defines a class. The constructor binds @-args straight to fields;
# a trailing `ro` (read-only) or `rw` (read-write) generates accessors.
+ Dog
  -> new(@name, @breed) rw

  -> speak
    "woof from [@name]"

# Inheritance
+ Puppy < Dog
  -> speak
    "yip from [@name]"

d = Dog.new("Rex", "lab")
<< d.speak()
<< d.breed
d.name = "Max"

# Standalone declarations work anywhere in a class or trait body, on every
# engine, several names to a line:
+ Certificate
  ro :proof, :level
  rw :note

  -> new(@proof, @level)
    @note = ""
```

Never hand-write a trivial accessor. `-> proof` with the body `@proof` is
Ruby; in Tungsten it is `ro :proof` (and a getter plus `-> note=(v)` /
`@note = v` is `rw :note`). They expand to the identical methods.

Classes construct without `.new` too: `Dog("Rex", "lab")`.

## Deprecations

Put `@deprecated "Use Tools:Current.run instead."` on the line above a
module, class, method or `fn`. Give a literal message naming the replacement.
The declaration stays usable. See [Deprecation](specification/03_grammar.md#314-deprecation)
for warning behavior.

`OS` is deprecated. Omit `use core/os` when using its replacements.

| Old call | Replacement |
| --- | --- |
| `OS.capture(cmd)` | `capture(cmd)` returns stdout |
| `OS.system(cmd)` | `system(cmd)` returns success as a boolean |
| `OS.exists?(path)`, `OS.file?(path)` | `File.exist?(path)` includes directories |
| `OS.directory?(path)` | `File.directory?(path)` |
| `OS.file_size(path)`, `OS.file_mtime_ns(path)` | `File.size(path)`, `File.mtime_ns(path)` |
| `OS.read_file(path)`, `OS.read_file_bytes(path)` | `File.read(path)`, `File.read_bytes(path)` raise `FileNotFound` on failure |
| `OS.write_file(path, data)` | `File.write(path, data)` |
| `OS.read_dir(path)` | `Dir.entries(path)` |
| `OS.platform`, `OS.arch` | `System.platform`, `System.arch` report the target used by `on` guards |

Use `File.file?(path)` for a regular-file check. Use `read_file(path)` or
`read_file_bytes(path)` to keep the old `nil` result on a missing file.

## Traits

```tungsten
trait Greetable
  -> greet
    "Hello, I am [self.name]"

+ Person
  is Greetable
  -> new(@name) rw

<< Person.new("Alice").greet()
```

## Collections

```tungsten
# Arrays — lambdas attach without parens
arr = [1, 2, 3, 4, 5]
<< arr.map ->(x) x * 2
<< arr.select ->(x) x > 3
<< arr.sum
<< arr.reduce(0, ->(a, b) a + b)

# Blocks also bind `item` implicitly
<< arr.map -> item ** 2

# Hashes
h = {name: "Alice", age: 30}
<< h.keys
<< h.values

# Ranges
(1..10).each ->(i)
  << i
```


## Error Handling

```tungsten
-> risky_operation
  raise "boom"

begin
  risky_operation()
rescue e
  << "Error: [e]"
ensure
  << "cleanup"
```

## Built-in Types

Mathematical operators:

```tungsten
<< (0 <= x < 10)            # short circuits; evaluates x once
<< (2 ↑↑ 4)                 # 65536; finite tetration, height zero gives 1
a = Set.of([1, 2, 3])
b = Set.of([3, 4])
<< (2 ∈ a)                  # membership
<< (4 ∉ a)                  # nonmembership
<< (a ∪ b).to_a.sort        # [1, 2, 3, 4], union
<< (a ∩ b).to_a.sort        # [3], intersection
<< (Set.of([1, 2]) ⊆ a)     # subset, including equality
```

`↑↑` accepts nonnegative integer bases and heights and promotes to BigInt.
It shares power precedence and associates to the right. `∩` binds more
tightly than `∪`. Set operations produce new sets.

- **Decimal**: `3.14` — bare fractional literals are **exact decimals**
  (`0.1 + 0.2 == 0.3` is `true`)
- **Float**: `~3.14` — machine floats are opt-in with `~`
- **Integer**: generic, representation-independent exact-integer family
- **Int**: `42`, `0xFF`, `0b1010` — the default exact, auto-promoting
  implementation; values report `Int` inline and `BigInt` on the heap
  (`n.popcount` / `n.bit_count` count the 1 bits of the magnitude, exact for
  BigInt; `popcount(x)` is the raw-machine-word intrinsic, with `clz(x)`,
  `ctz(x)` and the 32-bit `clz32`/`ctz32`/`popcount32`)
- **String**: `"hello"`, with `[expr]` interpolation
- **Bool**: `true`, `false`
- **Nil**: `nil` — reading a name nothing defines is a compile error, not nil
- **Symbol**: `:name`
- **Array**: `[1, 2, 3]`. A range slice shares its elements with the array:
  after `s = a[1..3]`, `s[0] = 9` changes `a[1]`, and a write to `a` shows in
  `s` (typed arrays too). A slice that grows (`push`, `unshift`, `insert`)
  gets elements of its own. `a[1..3].dup` is a copy. `a[1..3].freeze` is
  read-only: a write raises `FrozenError`, while `a` stays writable and the
  slice shows its changes. `freeze` also freezes the arrays and hashes inside,
  which the original holds too. Never pass a slice and its original as two
  typed array parameters of a function that stores into one of them.
- **Hash**: `{key: value}`
- **Range**: `1..10`, `1...10`
- **ByteArray**: `« ff 00 a5 »` (hex bytes)
- **StringBuffer**: `StringBuffer()` (mutable UTF-8 builder, `.append`, `.to_s`)
- **Currency**: `$3.50`, `25¢` — and percent literals: `price - 15%`
- **Quantity**: `5 kg`, `100 mph`, compound `9.8 m/s²`, `1 J·s` — scientific
  notation with digit grouping works too: `6.626_070_15e-34 J·s`. A word no
  unit table knows is a unit of its own: `5 widgets`
- **Products**: if `x` is bound, `3x` means `3 * x`. With `x` and `y` bound,
  `xy²` means `x * (y ** 2)` and `(xy)²` squares the product. Bind `xy`
  to use it as a single name. A space preserves a unit, so `3 m` stays a
  length even with `m` in scope. See [algebra.md](algebra.md#products-of-bound-variables).
- **Unit conversion pipe**: `1 acre | sqft`, `5 m/s | km/h`, `1 J | eV(3)`
  (bare compound/mixed-case spellings; `(N)` = rounding digits) — also inside
  interpolation: `"[speed | km/h(1)]"`. Bare numbers attach the unit
  (`2.5 | km` → `2.5 km`); piped onto an array it maps elementwise.
- **Identifiers are snake_case** — uppercase ASCII is not valid inside an
  identifier (`myVar` is a lexical error; write `my_var`). PascalCase is
  class references, SCREAMING_SNAKE is constants.
- **Decimal array**: `%d[1.0 2.5 3.75]` — array of exact Decimals; pairs
  with the pipe for measurement series: `%d[1.0 2.5] | m/s`. Array stats
  `mean` / `variance` / `stdev` / `median` are quantity-aware.
- **Typed float arrays**: `%f64[1.5 2.5]`, `%f32[…]` — real typed f64/f32
  buffers (elementwise `.+ .- .* ./` ready), not boxed arrays.
- **Date/Time**: `2024-01-15`, `14:30:00` — `d.strftime("%Y/%m/%d")` /
  `d.to_s(fmt)` format
- **Duration**: `5m30s`
- **Math constants**: `π`, `τ`, with superscript powers (`π²`, `π⁴`);
  `Math.exp/log/expm1/log1p/cbrt/hypot/atan2` and the hyperbolics are native

## Key Differences from Ruby/Python

1. `<<` prints (not `puts` or `print`)
2. `+` defines classes (not `class`)
3. `->` defines methods (not `def`)
4. `[ ]` for interpolation (not `#{ }`)
5. No `end` keywords — indentation-based. A long expression continues onto the
   next line inside open brackets, or after a line that ends with a binary
   operator (`+ - * / % ** == != < > <= >= && || & ^`); the continuation line's
   indentation is free
6. Bare decimals are exact; floats are opt-in with `~`
7. `fn` for pure, memoized functions
8. Built-in currency, units, dates, quantities
9. `ro :field` / `rw :field` (or a trailing `ro`/`rw` on the constructor) for
   accessors — not `attr_reader`/`attr_accessor`, and never a hand-written
   `-> field` / `@field` getter

## Engines

Product execution has one semantic path:

| Path | Command |
| ---- | ------- |
| Cached WIRE run | `bin/tungsten file.w` or `bin/tungsten -e '…'` |
| Native compile | `bin/tungsten -o out file.w && ./out` |
| Native tree-walk | `bin/tungsten run --interpret` (same semantics; AST eval) |
| Ruby | `bin/tungsten --ruby file.w` (full second implementation) |

Because quick run and native compile both consume WIRE, they are the same
language. The self-hosted interpreter matches that semantics. `@gpu fn` is a
kernel dialect on the side.

`implementations/c` bootstraps the self-hosted compiler; it is not a full
language implementation. `implementations/ruby` is a second full implementation
and is not the product runtime.

## Tooling for agents

```bash
bin/tungsten start --agent          # this primer + absolute doc paths
bin/tungsten -c file.w              # syntax / lower check (exit code)
bin/tungsten --ast file.w           # AST dump
bin/tungsten --canonical-ast file.w # stable AST for machine comparison
bin/tungsten --lex file.w           # tokens
bin/tungsten --ll file.w            # LLVM IR
TUNGSTEN_ERROR_FORMAT=json bin/tungsten -c file.w   # structured errors
bin/tungsten explain E_PARSE_…      # lesson from doc/explain.md
```

Structured compile errors (internal hash and JSON export) include:
`code`, `message`, `file`, `row`, `col`, `span_length`.

**MCP / LSP:** `bits/tungsten-lsp/` — symbols, hover, definition, references,
completions, and `tungsten_diagnose`. Build with the monorepo bit build.

**Packages:** `bit install` vendors deps into `vendor/bits/`; `use` resolves
`vendor/bits` → `$BIT_HOME` → `bits/` automatically.

**Gotchas:** `doc/getting-started/06-gotchas.md` · **stdlib index:** `doc/CORE.md`
