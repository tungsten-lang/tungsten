# Changelog

## Unreleased

- **A folder may have `.w` in its name** — in `foo.wx/` a GPU program got no
  `.metal` file, and no error, and a compile without `-o` failed. For a source
  without the ending, `compile --ll` wrote the LLVM IR over the source itself.
  `scripts/test-cli-contracts.sh`, `scripts/test-gpu-dialects.sh`.
- **An older checkout can be brought up to date** — `build` and `bootstrap`
  compiled the new Cinder with the old one, which stopped with "unhandled
  mnemonic" when the sources had moved on. The build makes a first Cinder with
  clang now, about 10 seconds more, and a failed build leaves the old one in
  place. `scripts/test-build-self-host.rb`.
- **`next v` ends a block with the value v** — the value, and a condition after
  it, were dropped: `next 0 if x < 0` ended the block for every x, with nil.
  `break 5` is an error now, and so is a `break` or `next` with no loop or block
  around it, which compiled code ignored. `spec/parity/next_with_value_spec.w`.
- **A block that a method keeps goes on working** — a handler stored for later
  read its variables from the stack of a call that was over.
  `spec/parity/kept_block_variables_spec.w`.
- **A block that ends in `begin` gives its value** — with a `rescue` or `ensure`
  as the last expression of a block compiled code gave nil.
  `spec/parity/block_ending_in_begin_spec.w`.
- **`super` passes blocks and works in class methods** — compiled code did
  nothing there, or when no such method was inherited, which is an error now. The
  interpreter dropped a block given to a constructor. A superclass that nothing
  defines is an error; a compiled program with one did not start.
  `spec/parity/block_to_constructor_and_super_spec.w`.
- **A class's own `<`, `<=`, `>` and `>=` answer** — compiled code never called
  them: `a < b` was false. `spec/parity/own_order_operators_spec.w`.
- **`5 <=> "x"` is nil** — compiled code gave 0, as if they were equal, for every
  number and anything that is no number, NaN included.
  `spec/parity/three_way_comparison_spec.w`.
- **Runtime errors have their class** — about 190 errors such as `ArgumentError:
  repeat count must be non-negative` were plain text in compiled code, so that
  `rescue e: ArgumentError` missed them.
- **Quantities and money add up** — `[5 kg, 2 kg].sum` raised an error. Stepping a
  range by 0 raises one instead of filling the memory, and `3.times` gives 3 in
  compiled code too. `spec/parity/small_values_spec.w`.
- **`b()` calls the block** — a parameter or variable called without arguments
  gave the block itself in compiled code, so `-> t(&b)` with the body `b()` never
  ran it. `spec/parity/call_block_without_arguments_spec.w`.
- **`ccall_nobox` results keep 64 bits** — stored straight in a field or list
  they were cut to 48. On ARM64 Linux, where addresses need all of those, a
  regex of plain text crashed. `spec/compiler/raw_call_result_spec.w`.
- **Quantities and money no longer wrap around** — `1e18 kg + 1 mg` was
  2003764205206.9 kg, `$92233720368547758.07 + $0.01` was negative,
  `$922337203685477580.0` printed -$0.80 and `3.14159265358979323846 rad` was
  0.0056 rad. Digits past 64 bits are rounded. Whole cents past them are an
  error: `E_LOWER_CURRENCY_TOO_LONG` in a literal, `RangeError` in a sum or
  product. BigInts and long Decimals can multiply and divide both.
  `spec/parity/long_quantities_spec.w`.
- **`respond_to?` answers for built-in values** — it was false for every text,
  number and collection in compiled code. In the interpreter `is_a?(Object)` was
  false for most values, `new(...)` failed in class methods, and an overriding
  method with a block parameter was passed over when no block was given.
  `spec/parity/respond_to_spec.w`.
- **A variable of a block belongs to the block in the Ruby engine** — closures
  made in a loop shared one variable, and it could be read after the block.
- **`break` in a block ends its call** — `xs.map`, `each_with_index`, `times`,
  `each_byte` or a method of your own went on with the next element in compiled
  code; only `each` stopped. The call is over now however deep below it the
  block runs, and its value is nil, or for `each` the receiver. In a lambda
  `break` ends the lambda. `spec/parity/break_ends_the_call_spec.w`.
- **`ensure` runs when a block returns** — a `return` or `break` in a block
  skipped the `ensure` bodies of every method between the block and the place it
  left to. `spec/parity/ensure_on_block_exit_spec.w`.
- **Operators reject what is no number** — `5 - nil` was 5, and `5 * [1, 2]`,
  `-"5"`, `nil / 2` or `"a" >> 1` were 0 or nil. They raise a `TypeError` that
  names both: `cannot multiply Int by Array`. The interpreter crashed on some of
  them. `spec/parity/operators_on_other_values_spec.w`.
- **A variable may change its type** — compiled code kept one type for a local
  variable, that of the assignment it had read last, so that a variable that is
  a text here and a list there gave wrong sizes or a memory fault. It also
  missed assignments to parameters in conditions, arguments, interpolations and
  `case` without a subject. `spec/parity/assigned_variable_types_spec.w`.
- **`with` and `rescue` variables keep their last value** — after the loop or
  the rescue they had their old value in compiled code, and a function did not
  see `a, b = b, a` at the top level.
  `spec/parity/loop_and_rescue_variables_spec.w`.
- **A cast converts the value of its whole expression** — `(x >> 64) ## i64`,
  `(x / y) ## i64` and `(x + 1) ## u64` cut `x` to 64 bits before they computed,
  and `2.9 ## i64` or `(3/4) ## i64` gave 0. A shift by a literal count of the
  word's width or more gives 0, or the sign.
  `spec/parity/machine_int_cast_spec.w`.
- **A float and an integer past 64 bits** — compiled code used the low 64 bits
  of the integer: `~1.0e20 < 200000000000000000000` was false.
  `spec/parity/float_and_large_integer_spec.w`.
- **Negative hexadecimal literals keep their sign** — `-0x1000000000000` was
  positive in compiled code, as were binary and octal ones past 47 bits.
- **Long integer literals are right on x86-64** — a literal or text of 77 digits
  or more kept only its lowest word there when Cinder compiled the runtime.
  `spec/numeric/long_integer_literals_spec.w`.
- **A `case` expression or a lambda ends with its body** — a next line that
  starts with `[`, `-` or `*` was read as an index, a subtraction or a product
  of it.
- **Text and list methods check what they are given** — a text as the start
  position of `index` was taken for 1, a lambda as the replacement of `gsub`
  was printed, `ljust`, `rjust` and `center` could cut a character of the fill
  in half, and a Symbol matched no pattern. `find_index` and `slice(range)` work
  in the interpreter, `step` with a block on a range in a variable in compiled
  code. `spec/parity/text_and_list_arguments_spec.w`.
- **The interpreter knows `&.` with arguments and blocks** and prints objects,
  classes, closures, ranges and durations below a millisecond as compiled code
  does.
- **Powers modulo a small even number are right** — `7.pow(2, 1000)` gave 0, or
  a different number at each run, or never ended: setting up the reduction
  overwrote a modulus below 2^47, and the first remainder was read from freed
  memory. A modulus of exactly 2^64 did not end either.
  `spec/numeric/integer_known_answers_spec.w`.
- **`fmod` and `cmod` stay inside their memory** — with a dividend shorter than
  the divisor they wrote past the end of the result, and the program crashed
  somewhere later. `fdiv` answered 1 instead of -1 when a negative quotient of
  two large integers rounds down from 0.
- **`next_prime` works outside a checkout** — past 2^47 it crashed when the
  program was not started in the source tree and `TUNGSTEN_ROOT` was not set,
  as did `prev_prime` and other tests of primes that size.
- **`size_in_base` is exact** — it was one too small for one random number in
  six, and for negative powers of two.
- **Numbers negate** — `negate` answered nil for every Int, Float and Decimal.
  `-x` of the float 0.0 is -0.0, so `~1.0 / -x` is minus infinity.
- **`chr` rejects what is no codepoint** — a negative number or one above
  0x10FFFF raises a `RangeError` instead of giving broken text. `0.chr` is a
  text of one zero byte, no longer empty.
- **Large floats become the integer they hold** — `to_i`, `floor`, `ceil` and
  `round` of a Float or Decimal past 64 bits are exact on every engine. NaN and
  the infinities raise a `RangeError`. A cast (`x ## i64`, `x ## u64`) stops at
  the limit of the type, and NaN gives 0. `spec/parity/float_to_integer_spec.w`.
- **NaN stays a float whatever its sign bits** — on x86-64, where the processor
  makes NaN with the sign set, `~0.0 / ~0.0` in an array or variable was taken
  for another kind of value.
- **Text methods take patterns, and reject the rest** — `index`, `rindex`,
  `count`, `include?`, `starts_with?`, `slice`, `s[...]`, `partition`,
  `rpartition`, `split_once` and `rsplit_once` accept a regex, as `gsub`, `sub`,
  `scan` and `split` do. An argument that is neither text nor a pattern raises
  `TypeError: no implicit conversion of Int into String`. Before, some of these
  calls crashed or did not return. `spec/parity/text_method_patterns_spec.w`.
- **Methods of numbers do not depend on the rest of the program** — in a small
  program 50 methods of Int, 55 of large integers and 11 each of Float and
  Decimal were undefined (`12.divmod(5)`, `2.5.sign`), because the compiler
  did not load the class that defines them. `rake check:dispatch_contracts`
  compares its list with the classes.
- **Jacobi symbols of large integers are right on ARM64** — with a modulus of
  sixteen words or more `jacobi` and `kronecker` had the wrong sign for one
  pair in ten: a shift in place overwrote a word it had yet to read.
- **A method that calls its block, called without one, raises an error** —
  `[1, 2].map` ended a compiled program with a memory fault, as did a value
  that is no block, such as `"abc".each_byte("b")`.
  `spec/parity/missing_block_spec.w`.
- **128-bit variables at the top level link with Cinder** —
  `spec/parity/i128_top_level_spec.w`.
- **The interpreter keeps the width of a typed parameter** — a parameter
  declared `u64` lost its type in the body, and a shift by an `i64` count made
  it negative: `lcm` of two numbers between 2^47 and 2^64 was wrong there.
  `spec/numeric/typed_parameter_arithmetic_spec.w`.
- **Metaflip's benchmark meter runs on Linux** — it reads the CPU clock of the
  child there. Instructions and cycles are reported on macOS only.
- **Arithmetic on two large integers works in small programs** — a compiled
  program whose only use of big integers was `+`, `-`, `*`, `/`, `%`, `&`, `|`,
  `^`, `<<` or `>>` on two of them did not start (`Symbol not found:
  ___w_bigint_times_src` on macOS). The compiler left these names to weak
  definitions in the C runtime, which is gone. It now defines them itself.
  `spec/parity/bigint_operators_spec.w`.
- **`--release` programs start on Linux** — Cinder's link-time optimization
  inlined an allocator of the retired C runtime there, and programs that use
  big integers ended with `undefined symbol: w_bigint_alloc_hot_cold`.
- **Goroutines work on Linux x86-64** — switching to another goroutine wrote a
  whole `ucontext` into eight bytes and crashed. The switch is now written in
  assembly, as on ARM64. Cinder used to skip `asm` bodies for x86-64 without a
  word. It now assembles them, and stops at an instruction it does not know.
  `bits/tungsten-cinder/spec/x64_asm_spec.w`.
- **The compiler needs a third of the memory on Linux ARM64** — heap addresses
  have bit 47 set there, and where the runtime kept one in an ordinary variable
  it became a big integer that nobody freed, four for each comparison of two
  strings. Programs lost memory the same way with each method looked up by name
  and each longer string added to a buffer: a Satori proof passed 2 GB where it
  needs 0.5. Those variables are machine integers now.
  `spec/core/runtime_address_memory_spec.w`.
- **`GC.enable` does not crash on macOS 15** — a word that only looks like a
  pointer could make `malloc_size` read memory that is not there. Programs that
  use the compiler as a library, such as Satori, hit this.
  `spec/core/gc_pointer_like_words_spec.w`.
- **The collector on Linux knows the objects that were there before it** — an
  object, hash or closure that only a local variable referred to at
  `GC.enable` stayed unknown to it, and what was stored there later was
  collected. `spec/core/gc_adopted_locals_spec.w`.
- **Raising an error does not cost memory** — since the change that prints where
  an error was raised, each raise left a big integer and a string of 110 bytes
  together behind, and so did each `return` in interpreted code. Satori's
  `ranking` proof took 1.7 GB and takes 0.4 now.
  `spec/core/runtime_address_memory_spec.w`.
- **128-bit arguments arrive whole on x86-64** — Cinder passed the lower half
  of an `i128` or `u128` argument only, and every argument behind it one place
  off. On Linux x86-64 that made `gcd` and `lcm` of large integers, `Decimal`
  remainders, printed `i128` values and certified enclosures wrong. The x86-64
  code now follows the System V convention, and links with clang's.
  `spec/parity/i128_arguments_spec.w`.
- **A parameter may have the name of a method** — compiled code took
  `half / 2` for the method reference `half/2` when `half` was a parameter and
  a method of that name existed: a function object instead of a number, or
  `E_LOWER_ARITY`, also inside `core/`: a program with its own `root(n)` could
  not call `prime?`. `spec/parity/parameter_named_like_method_spec.w`.
- **A variable set in a `while` loop keeps its value behind the loop** — in
  compiled code it was nil when the loop body held its only assignment and the
  value was not a number: `while t < 3; r = f(t); t += 1; end; << r`. The same
  goes for a variable set in the loop condition, before `break` or `next`, and
  in a `begin` body whose `rescue` reads it.
  `spec/parity/loop_variable_after_spec.w`.
- **`"[x]"` no longer frees the text that `to_s` of an object answers** — when a
  class returned a field from `to_s`, or `x` was a caught error, the first
  interpolation freed that text and the next one printed whatever was in the
  memory by then, or crashed. `spec/parity/to_s_kept_text_spec.w`.
- **An object, closure or range used only in an `elsif` arm, a hash literal, an
  interpolation or a `with` range exists there** — compiled code removed it, as
  the count of its uses did not look into those places: after `p = Pt.new(1, 2)`
  and `h = {"a" => p}`, `h["a"]` was nil. Closures made there in an `each` body
  all saw the last element. In the interpreter, `break` in an `elsif` arm of an
  `each` body stopped the program. `spec/parity/nested_uses_spec.w`.
- **`to_i` keeps every digit in compiled code** — a local variable set by
  `x.to_i` was a 64-bit machine integer whenever the compiler did not know the
  type of `x`, so `n = line.to_i` cut a longer number without a word and
  `a.gcd(n)` answered 1. Only floats and machine integers give a machine
  integer now. A loop that calculates with such a variable takes up to 2.5 times
  as long, because it checks for overflow; `n = line.to_i ## i64` is as fast as
  before. `spec/parity/to_i_wide_local_spec.w`.
- **`sqrt` of an integer past 47 bits is right** — `(10 ** 18).sqrt` calculated
  with the address of the number and gave about 65,000 in compiled and
  interpreted programs. `spec/parity/bigint_gcd_sqrt_spec.w`.
- **`gcd` of two large integers works in the interpreter on ARM64** — its kernel
  for 128-bit numbers is assembly there (`undefined method 'asm' for BigInt`).
- **`gsub`, `replace` and `split` take a pattern** — `text.gsub(/[0-9]+/, "#")`
  and `text.split(/, */)` gave the text back unchanged in compiled and
  interpreted programs. The replacement is literal text on every engine, as in
  `sub`; the Ruby engine read `\1` in it as a reference. A replacement that is
  not text is converted, where `"abc".gsub("b", 5)` inserted a stray byte.
  `spec/parity/gsub_regex_spec.w`.
- **`\s` matches tabs and line breaks** — it only knew the Unicode separators.
  `scan`, `split` and `gsub` also lost the pieces between matches in texts with
  characters outside ASCII. `spec/parity/regex_whitespace_spans_spec.w`.
- **A range slice shares its elements on every engine, unless it is frozen** —
  `s = a[1..3]` was a copy in the Ruby engine and shared memory in the others.
  Now a write to `s` or `a` shows in the other everywhere, also for typed and
  byte arrays. `a[1..3].freeze` asks for a read-only slice: a write raises
  `FrozenError`, `a` stays writable, and the slice shows what is written
  there. `doc/specification/04_semantics.md` has the rules for a changing
  size. `spec/parity/array_slice_sharing_spec.w`.
- **A range in a variable slices like a literal in compiled code** — with
  `r = 1..3`, `a[r]` answered the first element, `"hello"[r]` nothing, and a
  typed array raised an `IndexError` or, with `--release`, read other memory.
  Now they answer what `a[1..3]` does, also when the range comes from a
  method, an instance variable or a parameter. What is left: an index that
  comes out of a collection or into a block, on an array that the compiler
  knows to be typed. There a range raises a `TypeError` where the bounds are
  checked; `--release` code and small fixed arrays that never leave their
  method do not check them. Integer indices are as fast as before. `compiler/lib/lowering/range_indices.w`,
  `spec/compiler/range_index_spec.w`.
- **No store slips past a frozen array** — `Array` had no `freeze` in compiled
  programs, and a typed parameter wrote into an array frozen as part of a
  hash. Now every store raises, `clear` too, and the error is a `FrozenError`
  object instead of a string. A program that freezes nothing compiles to the
  same code as before. In one that does, a function that fills its array
  parameters in a loop looks at them once, on entry, and any other loop once
  before it starts, unless it calls something that might freeze. A store
  elsewhere has a test of its own.
  `compiler/lib/lowering/frozen_arrays.w`, `scripts/test-frozen-arrays.sh`.
- **A slice stays with an array that grows** — `push` on a literal or a typed
  array that had to move its elements left the slices behind with the old
  ones.
- **One array for two parameters is an error** — `--release` code relies on it
  that a function which stores into an array parameter gets separate arrays,
  as in Fortran, and until now nothing said so when a call broke the rule.
  Development builds and the interpreter now raise `ArgumentError: 'copy'
  takes separate arrays, but 'dst' and 'src' share memory` at the call, also
  for a slice next to its original. Arrays that are only read may be the same
  one, and a function that is meant to work in place stores through a second
  name (`into = dst`). 36 functions of core, the bits and the benchmarks were
  called with one array twice, among them the X25519 field arithmetic, the
  comb filter of Opus and the buffers of TLS and WebSocket, and are written
  that way now. `--release` code is unchanged.
  `scripts/test-array-params.sh`.
- **Errors in top-level code show their place again** — a program that uses a
  core file with top-level code of its own got the message alone.
- **The bootstrap VM keeps quotes in strings** — it removed the quotes of a
  string like `"' and '"` twice.
- **An edited constant reaches every method again.** After an edit to a
  top-level constant in an imported file, a rebuild could compile the methods of
  that file with the old value. It happened when the file also makes a call at
  startup and another imported file was reused from the build cache.
- **`compile-batch` needs less than half the memory** — a worker kept what it
  had allocated for every program of its share, and a share with many programs
  that use a large library grew to 12.5 GB. A worker past 1 GB now hands the
  rest to a fresh process. The 268 examples that the Ruby suite compiles peak
  at 7.8 GB instead of 17.4 with 8 workers, and at 3.6 GB instead of 19.4 with
  3, in about the same time. `scripts/test-parallel-compile-batch.sh`.
- **One search of the shared cache an hour, not one for every link** — to keep
  the age sweep away from entries in use, each link searched the whole of
  `~/.tungsten/cache/compile` in the background. With hundreds of thousands of
  entries a test suite started searches faster than they finished: 275 at once
  blocked the directory for every checkout. A stamp now limits the search to
  one an hour. `scripts/test-cache-renewal.sh`.
- **`lower_method_call` is split into families** — one function of 2,600 lines
  lowered every `receiver.method(...)`. Its guards now live in
  `compiler/lib/lowering/receiver_{facts,iteration,arrays,names,values}.w`, one
  function for each kind of receiver, tried in the same order; the function
  itself is 70 lines. The code was moved, not changed: 244 programs and specs
  compile to the same IR as before.
- **Small constant loops are written out** — in a `--release` build a loop of
  at most eight turns, with a counter that starts and ends at constants, is
  replaced by its turns in order, together with the loops inside it, also when
  those start at the outer counter (`j = i + 1`). clang mostly did this by
  itself. With Cinder a 4x4 matrix product is 2.9 times as fast, a 3x3 filter
  2.5 times, and a polynomial of degree 7 twice. Executables grow by about 1%.
  `compiler/lib/lowering/small_loops.w` lists the conditions;
  `TUNGSTEN_UNROLL_LOOPS=0` turns it off. `scripts/test-small-loops.sh`.
- **Float parameters are converted once per loop** — a parameter declared
  `f64` or `f32` may be passed any number, so a loop that computed with it
  converted it again in every turn, with a branch and a call that also kept
  the backend from vectorizing. A `--release` build now converts it on entry
  to the loop when the first turn certainly would have. A loop of no turns
  still accepts anything, and an argument that is no number raises at the same
  point as before. Of ten such loops in the codecs and the studio app, mixing
  a spot colour is 2.4 times as fast with clang, and an Opus rotation with a
  stride of 8 is 1.6 times as fast with Cinder. The same rotation with a
  stride of 1 is 7% slower with clang. Most others stay as they were.
  `compiler/lib/lowering/float_params.w` lists the conditions;
  `TUNGSTEN_FLOAT_PARAMS=0` turns it off. `scripts/test-float-params.sh`.
- **A variable may hold arrays of different types at different calls** — the
  compiler gives an unannotated parameter the type that every call passes, and
  judged every call by the last type assigned to the variable. After
  `a = i32[4]`, `show(a)`, `a = f64[4]`, `show(a)`, the first call read the
  `i32[]` as an `f64[]`: wrong numbers, and reads past the array's end. A
  variable's type now counts only if all its assignments agree, wherever they
  are, and a block parameter no longer passes for the outer variable of the
  same name. `spec/parity/argument_type_changes_spec.w`.
- **Loops that reverse a range swap in blocks** — a `--release` build with the
  clang backend recognises a loop that only swaps the two ends of a range of a
  typed array, written with two counters (`while lo < hi`) or a mirrored index
  (`a[n - 1 - i]`). From 24 elements on it swaps eight from each end at a time
  (about 1.7 times as fast for 1000 `i64`, 5 times for bytes), and shorter
  ranges with a mirrored index become a plain two-ended loop. The counters,
  the range and the number of turns are checked when the loop starts; if they
  do not describe a whole reversal inside the array, the loop runs as written.
  `compiler/lib/lowering/reverse_loops.w` lists the conditions;
  `TUNGSTEN_REVERSE_LOOPS=0` turns it off. `scripts/test-reverse-loops.sh`,
  `spec/compiler/reverse_loops_spec.w`.
- **Loop nests run several outer iterations in step** — a sum in an inner loop
  has to be added in order, so `--release` builds waited for one addition at a
  time in nests such as a matrix-vector product, a spectral norm or an
  escape-time fractal. When the outer iterations of a `while x < n` nest are
  independent, the compiler now runs 4, 8 or 16 of them together in vector
  registers for as long as all of them continue, then finishes each one with
  the source loop, in order. Every lane performs the source's operations in the
  source's order, so results do not change by a bit. With the clang backend
  only. `compiler/lib/lowering/loop_lanes.w` lists the conditions;
  `TUNGSTEN_LOOP_LANES=0` turns it off. `scripts/test-loop-lanes.sh`,
  `benchmarks/clbg/`.
- **Error messages say what is wrong and where** — an uncaught error shows the
  source around its place, with a caret, in compiled programs and in the
  interpreter, which used to name only the file. Errors the runtime raises
  itself (`nil + 1`, a unit mismatch, division by zero) have a place too: the
  compiler gives calls their source position and Cinder writes a table of
  return addresses (`bits/tungsten-cinder/lib/ll_sites.w`), read only when an
  error is raised. The clang backend has no such table, so there these errors
  print no place; its list of calls no longer leaves functions out. `--release`
  without `--debug` prints the message alone, as before. Code inside a string
  is reported where it stands; it was `<interp>:1:4`.
  `scripts/test-uncaught-errors.sh`.
- **Error messages use the same words on every engine** — they are complete
  and name types, not values: `"age: " + 41` is `no implicit conversion of Int
  into String`, `nil + 1` is `cannot add Nil and Int`, and a unit mismatch
  found while compiling is `cannot add m and s (dimension mismatch)`, as at run
  time. A misspelled method or function gets a suggestion as names do
  (`undefined method 'brak' for Dog`, `help: did you mean 'bark'?`,
  `core/runtime/near_match.w`), and a missing method raises a `NoMethodError`
  object when the program contains that class. The parser names tokens in words
  (``Expected an indented block after `if`, got `<<` ``), an unterminated
  string is reported where it opens, and `run --interpret` on a missing file
  says so. `spec/parity/undefined_methods_spec.w`,
  `spec/parity/plus_type_error_messages_spec.w`.
- **`tungsten debug` works again** — it builds with clang, since a Cinder
  executable has no symbols for the debugger, and makes the symbol bundle for
  programs of any size. `scripts/test-cli-contracts.sh`.
- **`ClassName(...)` constructs inside that class's own methods** — compiled,
  a bare constructor call in a method of the class itself was dispatched to
  the instance and failed (`undefined method 'Money' for Money`); in a
  namespaced class the interpreter did not find a sibling class.
  `spec/parity/bare_constructor_in_class_spec.w`.
- **FrameEffects: grade, blur, glow, images and text on the GPU** —
  `VideoEncoder.new(..., effects: fx)` applies them between the frame source (raw
  frames, an `Mmap`, Metal buffers, decoded surfaces) and the encoder's 10-bit
  planes in 32-bit floats, with no copy through the CPU and no 8-bit step.
  Blurs are true Gaussians of any sigma at a constant cost. Tungsten `@gpu`
  kernels; `doc/media.md`, `spec/core/media_effects_spec.w`.
- **VideoEncoder converts frames on the GPU** — RGBA, BGRA and ARGB frames
  become 8- or 10-bit BT.709 Y'CbCr in a Tungsten `@gpu` kernel that writes the
  encoder's own pixel buffers, with several frames in flight; the CPU touches
  no pixel. The kernel is exact; the CPU path, kept for other input and
  machines without Metal, differs by one luma code for 53 (10-bit) and 15
  (8-bit) of all RGB triples. `encode` also takes Metal buffers and decoded
  surfaces (`VideoDecoder#surface`), and with `queue:` it never waits for the
  program's own drawing. `convert:`, `in_flight:`, `stats[:converter]`,
  `stats[:gpu_s]`; `doc/media.md`, `spec/core/media_gpu_spec.w`.
- **`benchmarks/video_edit`** — the same 4K HEVC Main10 encode and the same edit
  in Tungsten and ffmpeg, with timings and PSNR, SSIM and VMAF against a
  double-precision reference. A plain encode ties on time; `doc/media.md`.
- **`VideoEncoder#encode` takes a `File.mmap`** — it read the mapping's
  fields at the wrong offsets and crashed.
- **`VideoDecoder#read` works again** — it refused its own default stride
  ("invalid plane stride") for every format.
- **`metal_command_buffer_wait` returns the GPU's milliseconds.**
- **Functions that call different memoized functions stay separate** — the
  compiler merges functions whose content hashes are equal, and the hash left
  out which `fn` a memoized call runs and with which arguments, so `-> f(x)
  a(x)` and `-> g(x) b(x)` both ran `a`. The encoder now covers every field of
  an instruction unless `content_hash_field_roles` lists it as irrelevant, so
  a new field cannot be missed the same way, and
  `scripts/check_content_hash_fields.rb` holds the hand-written arms to that.
  `spec/compiler/function_dedup_spec.w`.
- **The installer installs releases** — `scripts/install.sh` takes the newest
  `vYYYY.MM.DD` tag, `--version V`, or `--main`; while no release exists it
  says so and builds `main`. `--prebuilt` unpacks the release's package for
  this machine, and only if it matches the release's `SHA256SUMS`.
  `scripts/test-install.sh`.
- **Release packages can be built again** — `scripts/package-release.sh` still
  archived `services/`, which had moved to `apps/`. `tungsten build --target`
  also builds Cinder for the artifact's target and CPU, and the package takes
  that one instead of the building machine's own.
- **An undefined name is an error** — compiled code read a name nothing
  defines as nil, so `totl == nil` was true, `"[totl]"` could be blank, and
  `mass * velocty` made a quantity. It is now a compile error
  (`E_LOWER_UNDEFINED_NAME`) with file, line, column, excerpt and the closest
  name in scope (`help: did you mean 'velocity'?`), and `-c` reports it; the
  interpreter raises the same message when it reads the name. That includes
  class names no file defines. `2 * x` with no `x` is such an error too; write
  `2x` for the symbolic product. A name first assigned later in a loop body
  now holds the previous pass's value instead of nil.
- **`item` works everywhere in a block** — a block without parameters binds
  `item` inside a hash literal on all three engines, and compiled code also
  inside an array literal, a `case`, a loop and a `begin`:
  `rows.each -> out.push({id: item[0]})`. Compiled code read it as nil there.
- **`5 widgets` is a quantity everywhere** — a number, a space and a word no
  unit table knows make a unit of that name on the compiler, the interpreter
  and the Ruby implementation. Compiled code printed `5` and dropped the word.
  Spelled-out prefixes are the real units on all three: `5 kilometers` is
  `5 km`, and `1 gigabit` is a unit of its own because `Gb` is the gilbert.
  `scripts/gen_units.rb` generates the runtime's unit table again, so
  `--check` covers it.
- **A program can load one demuxer** — each file of `core/codec/container/`
  registers the kinds it reads. `demux_new` makes those, and answers nil for a
  container no loaded file reads instead of failing on nil.
- **A JavaScript module that throws is an error again** —
  `js_module_evaluate` checked for a class that no longer exists, so the
  exception a module raised while it was evaluated was lost.
- **Integer division by zero raises** — compiled `10 / 0` printed `0`: the
  machine division went to LLVM as it was, where a zero divisor is undefined.
  `/`, `%`, `/=`, `%=` and `divmod` now raise a `ZeroDivisionError` that names
  the place of the operator, for untyped, `i64`, `u64`, 128-bit and BigInt
  operands, on both backends and in every profile. `INT64_MIN / -1`, undefined
  in LLVM too, wraps like the other machine operators. A literal divisor is
  not checked. Errors the runtime raises arrive as their own class again
  (`rescue e: ZeroDivisionError` missed them; they came as plain `Error`), and
  `%` by zero raises the same error as `/` instead of a string.
  In the Ruby implementation `tdiv`, `fdiv`, `cdiv` and the rest of that
  family raise it too; they used to fail with a `NameError`.
- **The memory watch works again** — since the runtime moved from C to
  Tungsten, `TUNGSTEN_MEMORY_LIMIT` was read and never enforced, and a program
  that used up the machine's memory was not stopped: nothing sampled the
  footprint. `core/runtime/memory_watch.w` brings the watch thread back, in
  compiled programs, the compiler and the interpreter: status 137 past
  `TUNGSTEN_MEMORY_LIMIT` (none by default), or when the process holds 1 GiB or
  more and under 5% of the system's memory is available (on Linux, free swap
  counts, so a large build on a small machine is not stopped); `off` disables
  both. A bare number is MiB again (the port read bytes), a malformed value is reported
  again, `Process.memory_footprint` works on Linux again, and the interpreter
  knows it and `Process.memory_limit`. `scripts/test-memory-watchdog.sh` now
  also makes real programs grow past a limit.
- **The runtime can check its own memory handling** — the runtime written in
  Tungsten had no memory checking: sanitizers instrument C, and
  `scripts/ubsan_runtime_sweep.sh` had no source left to compile (removed).
  `TUNGSTEN_GC_GUARD=1` puts a guard zone after every heap block of a compiled
  program and fills released blocks, and stops with the block's address, size,
  kind and call stacks when one is damaged. `TUNGSTEN_GC_STRESS=N` collects on
  every Nth allocation, a minor and a full collection in turn. Both are read at
  startup, cost nothing measurable when they are off, and do not enter the build
  store's keys. `scripts/test-gc-stress.sh` runs specs under both; see "Finding
  memory bugs" in the README.
- **Collections with goroutines and killed threads no longer crash** — both were
  found by `TUNGSTEN_GC_STRESS`, and both also happened without it. A collection
  that started on a goroutine paired the goroutine's stack pointer with the end
  of its thread's stack: it read unmapped memory, and missed what only the
  thread's own frames held. `Thread#kill` and `Future#cancel` skipped the
  thread's epilogue, which the C runtime ran from a cancellation handler. The
  thread stayed registered with the collector, so the next collection scanned a
  stack that was gone, its mutexes stayed locked, and a channel went on counting
  it as a receiver.
- **The collector sees all of the runtime's own references again** — the C
  runtime kept them in static variables, which the collector scans, and in
  tables it was told about. The port moved the variables to allocated blocks and
  left out six tables, so what only they held was freed: the compiler's
  instructions, node facts and class layouts in a program that uses the compiler
  as a library, keyword arguments on their way to a method, names of instance
  variables, and the empty array that `ast_children` returns.
- **A string whose characters are in use is not collected** — runtime code often
  keeps only the address of a string's characters while it allocates more, and
  the collector recognised only the address of the string's block. A collection
  in between freed the string. The scan of stacks and globals now recognises
  both.
- **`Credentials.strong_password` always returns 20 characters** — one password
  in 25 was cut short: the port drew the upper-case letter from 25 characters,
  and there are 24 without I and O, so it could draw the end of the string.
- **Uncaught errors say where again** — since the runtime moved from C to
  Tungsten, a program that died of an uncaught error printed only the message.
  It prints the place (`  --> file:line:col`) and the calls that led there
  (`  at Class#method (file:line)`) again, from the tables the compiler never
  stopped emitting: `main` registers them with the runtime
  (`w_trace_tables`). A location belongs to the error it was raised with, so a
  later error does not show the place of one already rescued. Names need the
  executable's symbols, so on Linux and in Cinder executables only the place is
  printed, and `--release` without `--debug` has neither, as before.
  `scripts/test-uncaught-errors.sh`.
- **TLS=1 builds have TLS again, on OpenSSL 4** — the move to the
  pure-Tungsten runtime left only the "TLS: not compiled in" stubs, and a
  `TLS=1` program linked no OpenSSL and raised at its first HTTPS call.
  `core/runtime/tls_openssl.w` is the client and server transport again
  (verification always on, SNI, host-name or IP check, ALPN http/1.1,
  non-blocking handshakes under the socket timeout, the RSA entry points for
  ACME), compiled by `core/runtime/program_slice_tls.w` for a `TLS=1` build;
  other builds keep `tls_stub.w` and are byte-identical. Which OpenSSL is one
  rule, `openssl_lookup` in `compiler/lib/driver/ir.w` and
  `bin/commands/toolchain.sh openssl` for everything else: explicit
  `TUNGSTEN_TLS_LDFLAGS` or `TUNGSTEN_TLS_PREFIX`, else OpenSSL 4 (pkg-config,
  Homebrew `openssl@4`), else OpenSSL 3. A `TLS=1` build with no OpenSSL, or
  handed a runtime archive without TLS, fails at compile time.
  `core/crypto/openssl.w` uses the libcrypto a TLS build linked and otherwise
  prefers `libcrypto.4`, so one process never holds two OpenSSL majors. A
  refused certificate now says why (`TLS: certificate verification failed:
  self-signed certificate`), and the server offers ALPN http/1.1 only, since
  this runtime has no HTTP/2 server. `scripts/test-tls-openssl.sh` covers it
  against both majors.
- **One list of runtime sources** — `runtime/sources.txt` names every C
  translation unit of the runtime with the builds it belongs to (`program`,
  `compiler`, `tests`, `wasm`), the slot it fills (event backend, TLS or its
  stub, the zstd codec or its stub) and, for companions, the feature that
  links it. The compiler's links, `bin/commands/build.w`, `bootstrap.sh`,
  `runtime/Makefile`, the wasm runtime, the Ruby compile path and the UBSan
  sweep all read it (`runtime/sources.sh` for shell, make and Ruby); the ten
  hand-kept lists are gone, and `bootstrap.sh` now builds `unicode_tables.c`
  into the stage-1 runtime as `build.w` always did. The manifest is part of
  the runtime's content key. `scripts/test-runtime-sources.sh` fails when a
  runtime file is missing from it or a build path lists sources itself.
- **`TUNGSTEN_ROOT` decides `core/` as it decides `runtime/`** — a source
  inside another checkout, or under an older install's tree (a scratch file
  under `~/.tungsten` used to compile against the July install's core and
  the current runtime), is compiled against the core of the toolchain that
  links it, on the compiler, the interpreter and the Ruby implementation.
  With `TUNGSTEN_ROOT` unset the source's nearest checkout still wins (nested
  worktrees), and the compiler warns when that tree is not the one whose
  runtime it links.
- **One C compiler rule** — the compiler's own runtime archive (`build.w`,
  `bootstrap.sh`) used plain `clang` while programs linked with the newest
  LLVM clang found; both now use `TUNGSTEN_CC`, else the first LLVM clang of
  major 22 or newer among `clang-N` on `PATH` (any N, highest first),
  Homebrew's `llvm` and `llvm@N`, else `clang` (`bin/commands/toolchain.sh`;
  the version whitelist stopped at 24 and the PATH name at `clang-22`).
  `lld` is required only where it links (Linux, and `--target` Linux builds
  on macOS); doctor reports it as optional on macOS.
- **IR scratch is per user and does not pile up** — a compile's LLVM IR goes
  to a private directory under `$TMPDIR/tungsten` (`/tmp/tungsten-<uid>`
  without `TMPDIR`) instead of the shared `/tmp/tungsten`, and is deleted
  after a successful link instead of being kept as `/tmp/tungsten/<name>.ll`
  forever (16 GB of it on one development machine). `--emit-ll` and a failed
  link keep it (the path is printed); `TUNGSTEN_LL_DIR=DIR` keeps every
  program's IR as `DIR/<name>.ll`. A batch's private runtime objects are
  removed after its links.
- **Build failures say why** — `bin/tungsten build` printed only "failed to
  compile bin/commands/build.w"; it now shows the compiler's output, and
  bootstrap's stage-1 and build-driver logs are per run instead of fixed
  `/tmp` names that concurrent bootstraps overwrote.
- **Compiler images no longer leak their mark** — an image read
  `TUNGSTEN_COMPILER_IMAGE` and left it in its environment, so a script run
  by the interpreter image that started `tungsten run --interpret` did not
  delegate to the interpreter image and failed with "undefined method 'new'
  for nil". The image now takes the mark out after reading it
  (`scripts/test-compiler-image-env.sh`).
- **One shared build store** — build artifacts no longer live in each
  checkout's `build/cache`. Every checkout, worktree and installed toolchain
  reads and writes one store, `~/.tungsten/build` (`TUNGSTEN_HOME/build`;
  `TUNGSTEN_BUILD_STORE` moves it): `compile/` for the compiler's artifacts,
  `stages/` for bootstrap and stage compilers, `compilers/` for finished
  compilers and their images, `bits/` for bit executables. `TUNGSTEN_CACHE_DIR`
  still replaces the compiler's directory for an isolated run. Sharing is by
  fingerprint, not by location, and the keys were audited for it:
  - runtime archives, LTO objects and companion objects are keyed by the
    content of every file under `runtime/` (the old mtime check over a
    hand-kept list missed `prime_lut.inc` and `ast_schema_generated.h`) and
    compiled with `-ffile-prefix-map` for both the source names and the
    compilation directory, so one checkout's objects are right for any
    checkout with the same runtime;
  - stage compilers, compiler images and a toolchain's own bits are compiled
    from the checkout root by relative path with `TUNGSTEN_ROOT` unset, so
    their bytes no longer name the checkout that built them (the compiler
    used to embed 175 absolute source paths); a binary that still does is
    kept out of the shared name. The stage-0 VM's fast loader named the files
    of the `use` closure by realpath whatever the entry's spelling, which
    made stage 1 differ from stage 2 for a relative entry; it now names them
    as the entry was spelled. The stage key now hashes
    `compiler/tungsten_driver.w`, which neither `build.w` nor `bootstrap.sh`
    covered;
  - the stage identity hashed the lexer table's absolute path (the checkout
    again) and only a handful of the compiler's `TUNGSTEN_*` switches, the bit
    stamp none: the path is gone, and every switch set in the environment
    (`TUNGSTEN_FREE=0`, `TUNGSTEN_DEFINES`, ...) is now part of the stage,
    image and bit keys, so a build made under one is never served to a plain
    build;
  - per-program artifacts, which embed absolute source paths by design, stay
    keyed by those paths, and the root they resolve against (previously
    implied by the cache directory) is now part of the incremental-binary,
    snapshot and Ruby-host AST identities.
  `bin/tungsten-compiler` is a copy of a store entry (a clone on APFS), with
  its record in `build/compiler-build.profile` and its images in
  `build/compiler-images/`. A new worktree gets the compiler the store holds
  for exactly its sources, or none: the post-checkout hook no longer links
  another worktree's compiler. Bit executables are stored under the compiler
  binary, runtime, flags and a manifest of every source file the compiler
  read (`TUNGSTEN_DEPFILE`), so worktrees with the same sources share one
  build and an edited `core/` file can never be served another's;
  `bin/bit`, `bin/rung` and `tungsten bit|rung|flame` run the store's
  executable. Writers publish by rename; a complete bit or image entry is
  kept rather than replaced by a second builder (two builds of one key can
  differ in code layout, and an executable must keep the sidemap of its own
  build); readers renew what they use; and the sweep (`tungsten cleanup`)
  removes only entries unused for 7 days or, above
  `TUNGSTEN_CACHE_MAX_SIZE_MB` (20000), the least recently used, taking an
  LTO object bundle only whole (the old size sweep could leave `.ready` over
  a partial set of objects). Release packages carry their compiler images in
  `build/compiler-images/`, and release-artifact images are compiled by
  relative path like the artifact compiler.
  `--clear-cache` now covers every snapshot kind and, in the shared store,
  only the calling toolchain's incremental binaries; `cleanup --all` empties
  the store. Old `build/cache` directories are neither read nor removed:
  delete them by hand. `scripts/test-build-store.sh`,
  `test-compiler-cache-location.sh`, `test-worktree-compiler-hook.sh`,
  `test-cache-gc.sh`, `test-build-bit-driver.rb`.
- **Arity contracts reach runtime builtins** — methods the runtime implements
  natively through its inline-cache rows (Array#push, String#slice,
  Hash#keys, Int#times, StringBuffer#append, Socket#read, … 121 rows in 11
  tables) now carry `[min, max]` argument contracts, populated from what each
  C handler consumes (a trailing block counts as one argument). A call that
  misses the contract is `E_LOWER_ARITY` at compile time when the receiver's
  static type names the class (`[1, 2, 3].push(4, 5)`, `s.slice(1, 2, 3)`),
  and on an erased receiver a rescuable `ArgumentError` with the same message
  at the call — checked once per call site on the inline-cache miss path, so
  a cache hit costs nothing. Core source methods reached through type-class
  dispatch (`arr.size(5)`, `arr.first(10)`, `n.abs(1)`, `f.to_i(1)`) are
  checked the same way against their registered signatures, and the universal
  dispatcher arms (`to_s`, `hash`, `nil?`, `respond_to?`, `<=>`, `is_a?`, the
  file builtins) reject surplus arguments they used to ignore. The interpreter
  applies the same table on primitive receivers and states a contract for each
  of its builtin arms. `compiler/lib/builtin_arity.w` mirrors the runtime
  rows; `scripts/check-core-dispatch-contracts.rb` fails when a runtime row,
  its compiler mirror, or a Core `.w` declaration of the same method disagree.
  `TUNGSTEN_ARITY=off` still disables every check. Parity spec:
  `spec/parity/builtin_arity_spec.w`.
- **Release packages carry their compiler images and are linked and run
  before they are published** — the compiler execs prebuilt images for the
  REPL, `--interpret` and `@gpu` programs and never builds one on launch, but
  `scripts/package-release.sh` shipped only the compiler, so a packaged
  `tungsten console` failed and `scripts/validate-release-package.sh` would
  have failed the next tag at its REPL check. `tungsten build --target` /
  `--portable` now builds each artifact's `repl` and `metal` images for the
  artifact's target and CPU, beside it in
  `build/releases/<triple>/<cpu>/compiler-images/`; the package installs them
  as `build/compiler-images/`; the validator requires them, starts the
  Metal image, and compiles, links and runs a program through the packaged
  launcher from outside any checkout. An image also could not find `core/`,
  `data/` or `runtime/` when the caller set no `TUNGSTEN_ROOT` (it sits in
  `build/compiler-images`, not `bin/`): `tungsten-compiler --repl` then
  died on the unit registry even with the image present. The compiler now
  hands the image the root that owns it. The release workflow's smoke step now
  runs a program on the default profile and builds and runs one with
  `--release` (it only type-checked before). Linux CI and the release matrix
  install LLVM 22 from apt.llvm.org through
  `scripts/install-linux-toolchain.sh` (the distribution package is LLVM 18),
  with compiler-rt for the sanitizer and PGO jobs. The `Dockerfile` uses that
  script on plain Ubuntu 24.04 (the Ruby base image is gone: the bootstrap
  needs no Ruby), and a new allowlist `.dockerignore` keeps a checkout's host
  binaries out of the image, where a macOS `bin/commands/build` newer than its
  source would be reused and fail to exec. `scripts/test-build-self-host.rb`
  covers the artifact images (3 checks) and
  `scripts/test-unit-release-package.rb` (rake `test:release_package`)
  packages this checkout and validates it in full. The build prints VERIFIED
  stage1==stage2. The Linux toolchain script, the workflows and the Docker
  build have not been run: no Linux host or Docker daemon was available.
- **A stage-identity mismatch fails strict builds** — `tungsten build` printed
  WARNING, installed stage 2 and exited 0 whenever stage 1 and stage 2 emitted
  different LLVM IR, so nothing that ran unattended could notice. It now
  prints ERROR, installs nothing and exits 1 when `CI` is set (to anything but
  empty, `0` or `false`) or the build was given `--strict` (new; `bootstrap`
  forwards it), `--install`, `--pgo`, `--target` or `--portable`. A plain
  local build keeps the warning and the installed compiler, since a two-step
  bootstrap change needs one. `scripts/install.sh`, the `Dockerfile` and the
  release workflow pass `--strict`. Both messages now print the two `.ll`
  paths. `scripts/test-build-self-host.rb` (rake `test:build_self_host`)
  drives the real build driver over a fake checkout: 13 checks, of which the
  previous driver fails the first strict one; the same was confirmed in a
  real checkout by altering the cached stage-2 module.
- **`--release` is whole-program LTO again** — since 2026-10-25 `--release`
  linked the cached native runtime archive unless `--lto` was also given (only
  compiler images kept LTO), while the help text, `AGENTS.md` and the manual
  all said "full LTO". `--release` again passes `-flto=full` and links the
  cached runtime bitcode bundle; `--no-lto` opts out. `compile-batch --release`
  compiled runtime bitcode into a scratch directory for every batch and then
  linked it without `-flto`; it now takes the same cached bundle (resolved
  once, before the parallel link workers) and every link carries the flag.
  The bundle is compiled without the value-changing FP flags `--fast` adds to
  the module, so `--release --fast` shares it and the C runtime stays IEEE.
  Instructions retired, apple-m5, clang 23.1.5, same emitted `.ll`: a hello
  binary 2,040,864 → 54,336 bytes and 21.5M → 15.9M per run; a 25-line
  array/hash/string loop 441M → 387M per run (−12%), 4,879,056 → 5,042,832
  bytes. The link costs more: 1.6e9 → 11.6e9 for hello, 77e9 → 240e9 for the
  loop. `scripts/test-compile-profiles.sh` pins the clang flags of the default
  profile, `--dev`, `--release`, `--release --no-lto`, `--lto`,
  `--release --fast` and the batch forms; against the previous compiler it
  fails on the batch link. The build prints VERIFIED stage1==stage2.
- **BLAS keeps its non-finite results in fast builds** — both the package
  runtime archive and standalone compiler companion add
  `-fno-finite-math-only` to `blas_bridge.c`. Other fast optimizations remain
  enabled. This preserves `LinAlg.slogdet`'s `[0, -Inf]` singular result and
  removes Clang23's `-Wnan-infinity-disabled` warnings. The archive cache keys
  the per-bridge flags. `runtime/tests/test_blas_slogdet.c`: eight cases in both
  precise and fast builds; LU/Cholesky19 checks pass with that warning as an
  error. Clean-HEAD baseline and final compiler both print VERIFIED stage1==stage2.
- **Native file drops** — `GFX_DROP_FILES` registers an editor window for file
  URL pasteboard drops. Real `NSDraggingDestination` callbacks queue `GFX_EV_OPEN`
  on the destination window, independently of previous focus. Synthetic drops
  use the same callbacks via `gfx_post_event(..., GFX_EV_OPEN, ..., a=1, ..., path)`.
  Non-file URLs and non-opted-in windows reject the drop. Graphics events93 pass.
- **Native menu labels retain concatenated strings** — graphics.m's shared
  string conversion flattens ropes before reading UTF-8. Long Unicode Recent
  filenames/directories and concatenated submenu paths no longer become blank.
  graphics_rope_menu_spec.w exercises runtime-built strings (constant-folded
  strings would miss this bug); native graphics events still pass87 checks.
- **Native resize preserves cached-frame scale** — CAMetalLayer uses a corner
  gravity selected for contentsAreFlipped, with implicit bounds/position/contents
  animations disabled. The old frame keeps its pixel scale while AppKit tracks
  a resize; Retina drawable dimensions continue to follow the backing scale.
  Arranger's native resize regression checks fixed sidebar pixels at five sizes.
  A live mouse-drag visual check remains unverified. No compiler/core change.
- **`(float expression) ## i64` converts the value, not the operands** — the
  compiled engine pushed a machine-int ascription into the operands of float
  arithmetic, so `(a * ~48000.0) ## i64` computed `trunc(a) * 48000` (0 for
  `a = ~0.279`; 48000 for 1.484 s instead of 71232) while the interpreter
  printed 13392. Float arithmetic under `## i64`/`## u64`/`## i32`/... now runs
  in floating point and is truncated once, like `.to_i`; integer arithmetic
  still wraps at the machine width. Expression-level `## i32`/`## u8`/...
  now convert like their assignment form (they passed a float through), the
  interpreter and the Ruby implementation truncate a float under every
  machine-int hint, and `<< e ## T` converts the printed value instead of
  ascribing the print statement (which crashed compiled code). The grammar
  chapter (§3.7, §3.9) now documents where `##` binds.
- **Compiled programs free far more of what they allocate** — with no GC, the
  compiler freed only known constructors' results that never left a scope,
  plus a few BigInt loop shapes. Everything else lived until exit: the inner
  `x * x` of `x * x + 1`, both sides of `a * 3 < a * 2`, the result of a
  helper like `sq(x)`, every value a loop variable held, every array a helper
  such as `zeros(n)` built, and every value of a top-level script loop. One
  research sweep leaked about 10 GB/s per process and took a 128 GB Mac down
  three times in a night. The ownership pass (`compiler/lib/ownership.w`)
  now releases:
  - integer temporaries after their last read (`int_temp_releases`), when
    they and the operands that produced and consumed them are integers at run
    time -- core integer arithmetic never keeps an operand;
  - results of functions that return a fresh integer or a fresh
    Array/String/Hash (`int_fresh_returns`, `fresh_heap_returns`), and
    arguments a callee provably does not keep (escape summaries now record
    what a parameter keeps when it is an Integer or a core container);
  - a variable's old value on each assignment and its last value on return
    (`owned_slot_releases`), with integers held by several variables
    reference-counted through the BigInt shared count;
  - top-level script variables, whose module-global copy nothing reads
    (`write_only_globals`).
  A program that redefines a core Integer or container method the releases
  rely on keeps the old behaviour for that kind. On the crash-era sweep one
  search went from 8.6 GB to 0.2 GB and ran three times faster; the
  `bench bignum` native lane is unchanged within noise. `TUNGSTEN_INT_TEMP_RELEASE=0`,
  `TUNGSTEN_SLOT_RELEASE=0` and `TUNGSTEN_FRESH_HEAP=0` turn the new releases
  off for diagnosis. Pinned in `spec/compiler/int_temp_release_spec.w`,
  `int_contract_reopen_spec.w`, `top_level_release_spec.w` and
  `fresh_heap_release_spec.w`.
- **Compiled programs have a memory ceiling** — with no GC, a leak in a
  compiled program grew until the machine ran out of memory; on macOS that
  ended in a watchdog kernel panic, not an OOM kill. Parallel sweeps leaking
  BigInt temporaries at about 10 GB/s took a 128 GB Mac down three times in one
  night. A runtime thread now samples the process's physical footprint every
  100 ms and exits with status 137 past `TUNGSTEN_MEMORY_LIMIT` (`off` disables
  the watch). The limit was `8G` by default at first; since 2026-11-18 there is
  none unless it is set. A process holding 1 GiB or more also exits when the
  system is down to its last 5% of memory, so many processes that each stay
  under the limit cannot exhaust the machine together. The allocation paths
  are untouched; startup cost is one thread.
- **A parameter named `t0` compiles** — WIRE emitted each parameter as
  `%<name>`, in the one LLVM namespace per function that the compiler's own
  `%t<N>` temporaries share, so `-> run(k, t0, t1)` died in clang with
  "multiple definition of local value named 't0'". Parameters now live under
  a leading dot (`%.t0`, `llvm_param_reg` in `compiler/lib/naming.w`), which
  no compiler-minted name and no Tungsten identifier starts with. The same
  change fixes two bugs of that kind: escape analysis found a parameter by
  its stripped register spelling, so a unicode parameter such as `α` was never
  recorded as escaping and the caller freed a string the callee had stored
  (a use-after-free), and the content hash seeded parameters under their raw
  names, so bodies differing only in which unicode parameter they used could
  hash alike and be merged. Pinned in
  `spec/compiler/param_register_namespace_spec.w`.
- **Dynamic method dispatch reaches any arity** — a method with more than
  eight parameters, reached through runtime dispatch (an untyped receiver,
  a parent's self-call a subclass overrides, a class held in a variable, a
  primitive receiver), died with "unsupported method dispatch ... (runtime
  supports up to 8)"; primitive-receiver methods already failed at eight as
  "undefined method". Such a method now registers a compiler-emitted argv
  entry (`name__argv(self, argv)`) in place of its native one, and every
  runtime dispatcher (instance, class method, constructor, primitive type
  class) binds arguments through one generic path, `w_method_invoke`.
  Signatures of up to eight parameters keep their direct native calls and
  inline caches. Found in robolab (RunKnotsSkill running RunNaturalSkill's
  nine-argument `step_chunk`). Pinned in
  `spec/compiler/wide_arity_dispatch_spec.w`.
- **Float division by zero is IEEE** — `~1.0 / ~0.0` is `inf`, `-~1.0 / ~0.0` is `-inf`, and `~0.0 / ~0.0` is `nan` on both engines. A unary minus of a float stays a float, so the negated form takes the same `fdiv`.
- **Currency and quantity division** — `$10.00 / 3` stays currency, `10 m / 2` stays a quantity, and `$10.00 / $2.00` is a decimal ratio.
- **Date ordering** — `<`, `>`, `<=`, `>=`, and `<=>` compare the packed civil word. `Date` includes `BitOrdered`, whose bit order is that same word.
- **Interpreter `super`** calls the superclass method of the same name and returns its value, so `super + "!"` in an override is the parent's text plus `"!"`.
- **Prefix `Σ(expr, range)` compiles** — `Σ(2x⁷ + 3x², 1..10)` lowers as the same ranged sum as `(1..10)/Σ(2x⁷ + 3x²)`, including the closed form. A call without bounds is still an error. Pinned in `spec/parity/range_closed_form_sums_spec.w`.
- **`type` of a range is `Range` on both engines** — the interpreter still stores `1..2` as a tagged hash, and `type()` now reports `Range` for that record, the same name the runtime already returns. Pinned in `spec/parity/range_type_name_spec.w`.
- **`String#to_i` past i64 stays a BigInt under arithmetic** — a receiver known to be a String infers `:int`, and the direct conversion returns that boxed value, so `s.to_i * 3` promotes instead of unboxing the heap pointer as a machine int. `to_i` on an unknown receiver is still a name-based `:i64` guess. Pinned in `spec/parity/integer_to_i_bignum_spec.w`.
- **One date scene for every host** — the `? date` inspection (header,
  season rail, calendar grid, holiday names and artwork, history panels)
  now lives in `compiler/lib/wit/scenes/date.w` as `DateScene`, a pure function of civil
  fields. The compiled REPL calls it natively and the Ruby REPL evaluates it
  through its interpreter, so the two renderers can no longer drift. New
  names: Christmas Eve, Leap Day, US Independence Day (also Tungsten's
  birthday, with fireworks bursting as a 7 and a 4), Martin Luther King
  Jr. Day, Memorial Day, Labor Day, and the equinoxes and solstices (Meeus
  Table 27.B in scaled integer arithmetic). The compiled REPL gains the
  Valentine's, St. Patrick's, Halloween, Easter, and Thanksgiving art the
  Ruby inspector already had. The current day renders bright white, the
  grid keeps a gutter so `[21]` never shifts the number, and month/year
  scrubs remember the day they started on (Mar 30 → Feb 29 → Jan 30, and
  back). The scene is not on the global autoload manifest: the REPL image
  `use`s it and the Ruby REPL loads the file on first inspection. Two Ruby
  host fixes made that possible: class-body constants now resolve against
  the class that defines the method (previously the caller's scope, which
  broke `Date.in` and any cross-class call into `Calendar`), and a `[]` on
  the line after a control-flow statement is an empty array literal, not an
  index call on the statement's value.
- **`bin/wit` never compiles on launch** — the REPL and Metal compiler
  images are built by `bin/tungsten build` (new `build-image KIND` compiler
  command, same incremental link cache as any compile) and `--repl` only
  execs the last built image, failing fast with "run bin/tungsten build"
  when none exists. Previously every launch after a compiler, core, or REPL
  edit blocked on a ~30s native build. The delegate now `exec`s the image
  (new `Process.exec`) instead of spawning it into its own process group,
  which had left the interactive REPL stopped by the terminal before its
  first prompt. The REPL image no longer links the Metal GPU emitter;
  `@gpu` programs delegate to the metal image as usual. Date scrubbing in
  `wit` (blank Enter after `? date`, then arrows) works again: the nudge
  passed boxed integers to a raw-int leaf, whose tag bits tripped the
  "exceeded the representable year range" guard and killed the REPL.
- **Dates remember civil history without extra bits** — packed `Date` stays a
  Y-M-D-h-m-s tuple. `Date.parse` / `Date.new` accept Sweden's 1712-02-30 and
  Julian century leaps; `23:59:60` only on IERS leap-second dates. Ordinals
  and `+` are proleptic Gregorian; skips/repeats/extra days belong on
  `Date.in`. Packed years are −1024…3071 (unsigned 12-bit `year+1024`). Amsterdam
  `+00:20` packs as a spare tz code; explicit `Z` is not overwritten.
  Constructors reject out-of-range years and oversized day values instead of
  wrapping. Bare `1712-02-30 + 1` raises until `Date.in("Sweden")`.
  Native `?` / `w_value_fields` and Ruby inspection both decode year and tz
  through the unpack helpers. Skip/repeat/extra days are one list on
  `Calendar`; local year length is derived from that list, and both
  inspectors call `Calendar.history_title` / `history_art`. On the Ruby
  engine, `Date.ordinal` no longer dies at `is_a?(Int)`, `Date.parse`
  keeps datetime clocks and rejects non-packed offsets such as `+00:10`,
  catch-up `1712-02-30 + 1` raises instead of clamping to Feb 29, and
  `Date.new(y, m, d)` runs the core class method through a date `ccall`
  allowlist instead of dying with `undefined method ccall`. Clock
  arithmetic wraps ordinary days at 86400 (`23:59:59Z + 1s` is the next
  midnight) and leap-second days at 86401. Ruby `Date.in` autoloads
  calendar constants in the interpreter root env so they survive the
  caller method frame.
- **`Integer#modpow` recognizes two exact Fermat identities** — for the
  BN254 and secp256k1 base-field primes with exponent `p - 1`, it returns
  zero for divisible bases and one otherwise. All modulus/exponent limbs
  are checked; signed and oversized bases retain their existing semantics.
  Added guard-miss regressions and an independent Python-pow oracle. See
  [the MODEXP transfer audit](design/montgomery-entry.md).
- **`Integer#modpow` enters Montgomery form by one division** — the runtime's
  Montgomery ladder (odd moduli of 3 limbs and up) used to compute
  R² = B^2k mod n by a 2k-by-k division and then pay two Montgomery
  multiplies of setup (base·R² and R mod n). It now converts the base with a
  single division of base·B^k (the limb-shift-and-reduce entry from the
  EIP-8200 MODEXP work), and the odd-power window table only builds the prefix
  through the largest row selected by the exponent — a fixed exponent such as
  65537 = 2^16 + 1 builds no additional powers. RSA-shaped 32-limb calls: e=3 3.4 → 1.7 µs,
  e=65537 10.3 → 7.8 µs, full-width exponents unchanged (runtime
  `bench_powmod`, `make bench-powmod`). Prime testing keeps its full context.
  Spec: `spec/numeric/bigint_powmod_entry_spec.w`.
- **Worktrees inherit the host compiler** — `git worktree add` no longer
  leaves you without `bin/tungsten-compiler`. A post-checkout hook (installed
  by `bin/tungsten doctor`) and a `bin/tungsten` fallback symlink the primary
  checkout's compiler into the new tree. An existing local compiler is never
  replaced.
- **Typed rescue and an error hierarchy** — `rescue e: Class` binds only an
  instance of `Class` or a subclass, `rescue Class` matches without binding,
  and a `begin` may carry several rescue clauses tried in source order; an
  unmatched error propagates unchanged (ensure still runs). `Error` now
  descends from the abstract `Exception` and carries `code`, `cause`, `data`
  and `backtrace` alongside `message`, with `with_cause` / `with_code` /
  `with_data` builders and `full_message` (the cause chain, one line each).
  New core classes: `NameError > NoMethodError`, `KeyError`, `IndexError`,
  `ZeroDivisionError`, `OverflowError`, `FrozenError`, `NotImplementedError`,
  `StopIteration`, `IOError > FileNotFound / PermissionDenied / EndOfFile`,
  `NetworkError > ConnectionRefused / TimeoutError / TLSError`, `ParseError`,
  `CancelledError`, `AssertionError`, and `SystemExit` / `Interrupt` directly
  under `Exception`. Runtime failures start mapping onto the hierarchy:
  integer division by zero raises `ZeroDivisionError`, a missing method
  `NoMethodError`, mutation of a frozen AST body `FrozenError`, and the
  string/number coercion failures `TypeError`. Any program containing a
  `begin`/`rescue` or postfix `rescue` links the whole hierarchy, so the typed
  object is always available to a handler; programs with no handler at all
  keep the historical plain-string raise (and die fatally as before). These
  typed runtime failures are rescuable in ordinary programs (plain `die`
  sites stay fatal outside the REPL). The interpreter builds the same typed
  objects for its own undefined-name errors and for tagged runtime messages.
  Typed clauses are a parser desugar, so both engines share one
  implementation. A raise inside a rescue body now runs the begin's `ensure`
  on the compiled engine before propagating, as the interpreter already did.
- **Objects are freed at scope close** — `Cls.new(...)` on a class name now
  lowers to the guarded construct arm (allocate, then call the plain
  initializer worker directly) that `class.new` inside methods already used,
  and the ownership pass treats that fresh object as an owned producer when
  the initializer provably never stores `self`. A devirtualized method call
  on such an object consults the method's escape summary instead of pinning
  the receiver, so `p = Pt.new(i, i + 1); total += p.sum` in a loop no longer
  leaks one WObject per iteration (163 MB → constant at two million
  iterations). Ivar values are not recursed into. Escape summaries
  (`compiler/lib/escape.w`) now cover every retention shape the ownership
  pass knows, distinguish "stored" from "returned", and treat any unknown
  call-shaped instruction as retaining its operands; the ownership pass runs
  after them and uses them for every direct call to a source function.
- **Compile-time arity contracts** — a call that passes more arguments than
  the callee declares, or fewer than its required leading parameters, is a
  compile error (`E_LOWER_ARITY`, `tungsten explain E_LOWER_ARITY`) wherever
  the callee is resolved at compile time: source functions, constructors
  (too many as well as too few), class statics, and instance methods on a
  receiver whose class is exactly known (a local bound from a constructor,
  an exactly typed ivar, `Cls.new(...)`). The interpreter raises the same
  message when it binds parameters. Previously extra arguments were silently
  dropped and missing ones nil-padded (`arr.first(10)` returned `arr.first`).
  Dynamic dispatch on an unknown receiver is not checked, so compiled code
  pays nothing at runtime (runtime builtins and Core methods on erased
  receivers are covered by the follow-up entry above). `TUNGSTEN_ARITY=off`
  disables the check for triage.
- **Explicit partial application** — a bare `_` argument is a placeholder:
  `add(1, _)` is `->(x) add(1, x)`, one parameter per placeholder in argument
  order (`[1, 2, 3].map(add(10, _))`). A name `_` assigned in the enclosing
  function is an ordinary variable.
- **Method references and currying** — `add/2` denotes the source function
  `add` as a closure of arity 2 (the value form of the `-> add/2` declaration
  spelling; the arity must be one the definition accepts). `Closure#arity`
  and `Closure#curry` (`(add/2).curry.call(1).call(2)`; `curry(n)` for a
  closure of unknown arity; arities 1..4) work on both engines. `x/2` on a
  variable is still division; write `(add/2).curry`, since `/` binds looser
  than `.`.
- **Loop temporaries are freed at scope close** — `s = "payload-[i]-" + "x" * 200`
  and `a = [i, i + 1, i + 2, i + 3]` inside a loop body no longer leak one
  allocation per iteration (1.1 GB → 3 MB and 131 MB → 2 MB peak RSS at two
  million iterations). `String * Int` is typed and lowered as a direct
  repeat, integer interpolation parts stringify through a fresh producer, and
  a concat whose operands are anonymous fresh temporaries takes ownership of
  them (`w_str_concat_own`), flattening instead of building a rope that would
  retain both leaves. Array literals are recognized as owned producers. A
  temporary stored in a top-level (global) variable is still retained: it may
  be read from anywhere.
- **Exact `Decimal#round(digits)`** — `(2.345).round(2)` is `2.35` on both
  engines (rounding on the significand, half away from zero); the digits
  argument was silently ignored. `Float#round(digits)` rounds to that many
  places.
- **Inference evidence policy** — `compiler/lib/lowering/inference.w` now
  documents which arms rest on declared, literal, or closed-form evidence,
  and `TUNGSTEN_INFER=boxed` is a reference oracle that routes all untyped
  integer arithmetic through the guarded, promoting runtime path so a
  program's output can be diffed against the default lowering. Unknown-receiver
  `to_i` remains a name-based `:i64` guess. A receiver known to be a String is
  typed `:int`, so a value past i64 stays a BigInt.
- **Cross-engine parity suite** — `spec/parity/` runs each spec through the
  native interpreter and the compiled path and diffs the transcripts
  (`make parity`, `scripts/parity.sh`, `doc/PARITY.md`; a default stage of
  `scripts/test-specs.sh`). Divergences carry a `## parity xfail` header and a
  row in `spec/parity/DIVERGENCES.md`; an unexpected agreement is reported so
  the ledger cannot go stale.
- **Fixed** — `"abcdef"[1..3]` SIGSEGV compiled; `super(name)` in a subclass
  constructor leaving the field empty compiled; `~5` / `~1e10` emitting
  invalid IR; `Hash#count` dying compiled; a raise from a constructor with a
  default or keyword parameter, or from a zero-argument function called
  without parentheses, escaping `begin`/`rescue` compiled; a symbol literal
  passed to a user class's own `select`/`map`/`reject`/`count` being rewritten
  into a block; bracketed prose in core validation messages (`[x, y]`)
  interpolating as code; `BitOrdered`/`BitEqual` missing from the autoload
  manifest; `make specs` running nothing because one spec was unclassified;
  twelve default-lane spec failures (WIRE-record specs, a Range pipeline
  SIGSEGV, an i128 shift miscompile, a postfix-rescue lowering crash, a
  no-raise summary eliding a landing pad, `Tempfile.create`, `Atomic.new`, and
  the S-class relation search bound).
- **Performance** — `bigint_fib` 476 ms → 38 ms (the bigint arena walked every
  chunk on each freelist miss; the drain is now gated on a cross-thread
  release epoch) and `array_fill` 170 ms → 16 ms (a typed-array size was
  treated as an escape, pinning the loop bound boxed). Cross-language suite:
  1.43x vs C, 1.23x vs Rust on the head-to-head geomean.
- **Removed from the tree** — 416 flip-graph result text files (223 MB) under
  `benchmarks/matmul/metaflip/`; see `TODO.md` for the history purge.

### Earlier unreleased notes
- **Machine-int annotated params materialize as raw entry slots** — a
  parameter reassigned anywhere in its body with `## i64/u64` now gets a
  raw machine slot at function ENTRY (the representation a local gets from
  `y = x ## u64`): full-width reads, native 2^64 wrap on UNANNOTATED
  arithmetic reassigns in the same chain (previously those promoted to
  bignums while identical local chains wrapped), and no mid-branch
  retype. Captured and signature-typed params are unaffected.
- **`size`/`length` reachable through dynamic dispatch on String/Symbol** —
  untyped receivers (`f(s).size()`, chained `.to_s().size()` in
  interpolation) previously died with "undefined method 'size' for
  String": the type-class cascade misses core String/Symbol source
  methods (pre-existing gap; other source methods like `reverse` remain
  dynamically unreachable — documented in runtime.c).
- **Annotated reassign of a boxed variable is full-width correct** — a
  `## i64/u64` reassign of an existing parameter or boxed local (e.g.
  inside one branch of an `if`, or an unconditional chain like
  xorshift64* through a parameter) no longer retypes it to a raw machine
  slot; the RHS keeps wrapping semantics but the result is boxed back and
  the variable is classified `:bigint` so subsequent machine-context reads
  take the full-width unbox. Previously post-merge reads mixed NaN-boxed
  and raw bits (silent wrong values at call boundaries), and — even
  unconditionally — values past 2^48 read back through the 48-bit nanunbox
  shortcut were truncated to garbage.
- **begin/rescue is a value expression in compiled code** — in value
  position (method tail, case/if arm, assignment rhs) it now produces the
  taken arm's last expression; both arms previously reached callers as
  nil. `ensure` still runs for effect only. Matches the interpreter.
- **Fused machine-int subscript reads AND writes** — `x = arr[i] ## u64`
  and `arr[i] = x` (machine-int x) on untyped `:var` receivers lower to
  raw runtime reads/writes for typed integer arrays: zero heap boxing
  (previously one dead bignum box per read AND per write past 2^48 — the
  chessbot 1 GB/s leak). Every other receiver keeps byte-identical
  dynamic dispatch.
- **u64×u64 multiply confirmed raw** — annotated u64 multiplies lower to a
  raw wrapping `mul` in all positions; pinned by spec with xorshift64*
  reference vectors.
- Wide-arity (16-param) direct functions with in-body calls pinned by
  spec; dynamic method dispatch keeps its documented 8-argument limit
  (loud error, never corruption).
- **`sleep()` works in compiled binaries** — bare `sleep(duration)` lowers
  to `__w_sleep`, which now exists in the runtime (Int/Float/Decimal
  seconds; `nil` blocks forever; returns the duration). Previously every
  program calling `sleep()` failed at link time with `___w_sleep` undefined.
- **`System` registered in the core auto table** — `System.cpu_count`,
  `System.executable_path`, etc. resolve in compiled programs instead of
  dying with "undefined method for nil".
- **`String#to_i` promotes past i64** — decimals outside the i64 range parse
  to bignums instead of silently saturating at `LLONG_MAX`/`LLONG_MIN`.
  Non-decimal bases keep the fixed-width parse; `String#to_i` still stops at
  underscores (unchanged).
- **Interpolation ruling: ESC-`[` never interpolates** — inside a string, a
  `[` immediately preceded by ESC (0x1B) is literal no matter how the ESC
  was produced (`\e`, `\u001b`, concatenation), so ANSI CSI sequences like `"\e[K"` can
  never be misread as interpolation. Brackets after any other character
  interpolate as before; `\[` remains the escaped-literal form. New specs:
  `spec/compiler/string_interp_esc_bracket_spec.w`,
  `spec/compiler/string_escape_backslash_spec.w`,
  `spec/core/{global_sleep,system_cpu_count,string_to_i_bignum}_spec.w`.

## 2026.07.04 — Public Preview

The first public release of Tungsten: an object-oriented language that reads
like pseudocode — no `end`, braces, or `return`; blocks close by dedent — and
compiles, through its own self-hosted compiler, to native binaries via LLVM
and to Metal GPU kernels via `@gpu fn`.

Highlights of this preview:

- **Self-hosted compiler** — `compiler/tungsten.w` compiles itself; every
  build proves the fixed point (stage 1 and stage 2 emit byte-identical
  LLVM IR).
- **Exact decimals by default** — `3.14` is a Decimal; floats are opt-in
  with `~3.14`. `0.1 + 0.2 == 0.3` is `true`.
- **Currency, units, and percentages as literals** — `$3.50 - 25¢`,
  `299_792_458 m/s`, `price - 15%` (units pipeline in active development on
  the compiled path).
- **Generics, monomorphized** — `Complex<f64>` stamps out a specialized
  class with native arithmetic; powers a hypercomplex numeric tower
  (Complex → Quaternion → Octonion → Sedenion → 256-dimensional algebras).
- **GPU in the language** — `@gpu fn` lowers to Metal Shading Language;
  Tensors share one allocation with Metal 4 `MTLTensor`s (zero-copy);
  single-head attention runs end-to-end on-device.
- **Floating-point math modes** — strict / precise / fast, with scoped
  `@strictmath` / `@fastmath` blocks and explicit `fma()`.
- **Pattern dispatch** — `case`/`when` plus the `recase` re-dispatch
  keyword; interned scrutinees compile to real LLVM switches.
- **REPL that plots** — braille-rendered curves in the terminal with live
  coefficient scrubbing.

Platforms: macOS (Apple silicon) and Linux, x86_64 + arm64.
Requires clang/LLVM; GPU features need macOS 26+.

## 0.1.0

## 0.0.1
