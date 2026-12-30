# Cross-engine divergences (parity ledger)

One row per `## parity xfail` spec in this directory. Outputs are the
transcripts of `scripts/parity.sh --verbose` on 2026-12-26 (interp =
`bin/tungsten run --interpret`, compiled = `bin/tungsten compile`). When a
row's engines start to agree the run reports XPASS: drop the spec's header
and its row here in the same change. "Where to look" names the two code
paths that implement the surface independently.

| Area | Spec | Interpreter | Compiled | Hypothesis | Where to look |
|---|---|---|---|---|---|
| Arity | `arity_extra_args_named_spec.w` | raises `'g' takes 1..2 arguments, got 3` at the call (after earlier lines) | compile error `E_LOWER_ARITY`, no output | Same contract on both engines; the compiled engine enforces it at compile time. By design. | `compiler/lib/lowering/signatures.w` check_static_call_arity; `compiler/lib/interpreter/dispatch.w` call_w_method |
| Arity | `arity_missing_args_spec.w` | raises `'add' takes 2 arguments, got 1` at the call | compile error `E_LOWER_ARITY`, no output | Same contract on both engines; compile-time vs call-time. By design. | same |
| Errors | `error_uncaught_format_spec.w` | `error: unhandled boom`, with blank lines around the place, as a compile error | `unhandled boom`, without them, then the calls on macOS with clang | Two top-level error printers with the same message, place and excerpt; `scripts/test-uncaught-errors.sh` holds them to that. | `compiler/lib/error_formatter.w`; `core/runtime/exceptions_io.w` ("Where an uncaught error happened") |
| Classes | `class_generics_spec.w` | `type(Box<Integer>.new(1))` → `Box` | `Box$Integer` | Monomorphization mangles the specialized class name and `type()` reports it; the interpreter never specializes (generics are compiled-only). | `compiler/lib/lowering/monomorphize.w` (`mangled_specialized_name`) |
| Arity | `arity_mixed_call_sites_spec.w` | prints `slash.exact h:1,2`, then raises `'h' takes 2 arguments, got 3` | compile error `E_LOWER_ARITY`, no output | Same contract on both engines. The extra call is rejected before a second WIRE signature is emitted. Compile-time vs call-time. By design. | `compiler/lib/lowering/signatures.w` check_static_call_arity; `compiler/lib/interpreter/dispatch.w` call_w_method |

## Known differences without a parity spec

- **A method's name beside `item` in a block without parameters.** In a class
  with a `width` method, `2.times -> out.push([width, item])` calls the method
  in compiled code, because `item` already names the element. The interpreter
  and Ruby bind the block's first free name, so `width` is the element and
  `item` is undefined. With `width` alone every engine binds the element.
  `spec/compiler/block_item_beside_method_spec.w` pins the compiled result.
  Which one is right is a language decision.
- **An inherited method with a block parameter.** A class's `g` overrides its
  parent's `g(&b)`. Called with a block, compiled code runs the parent's method;
  the interpreter and Ruby run the class's own.
- **`x()` on a variable that holds no block.** Compiled code and the interpreter
  answer the variable's value, because the parser reads a bare `ro` or `rw` as a
  call. Ruby raises "no block given".
- **A variable assigned only in a block, read after it.** Compiled code gives
  nil, the other two an error.
- **How a long quantity prints.** `5000000000.001 kg` is `5×10⁹ kg` in Ruby.

## Ruby tree-walker as a third column (survey, not a default lane)

`scripts/parity.sh --engines interp,compiled,ruby` on 2026-12-29 reported
**136 pass, 5 xfail, 28 fail, 0 xpass** over 169 specs. Interp and compiled agree
on all 28; the Ruby column is the odd one out. That is why `ruby` is off by
default: it would drown the interp-vs-compiled signal the suite exists to
protect. Run it on purpose when working on `implementations/ruby/`.

Earlier counts here are void. From 2026-10-19 until this survey the `ruby`
engine ran `bin/tungsten --interpret`, which had stopped meaning Ruby, so it
compared the native interpreter with itself. The suite now refuses to start
unless the engine is really Ruby.

Every row below is "interp == compiled, ruby differs".
Since 2026-12-29 Ruby prints Decimals, Floats and nil as the other two do.

| Area | Spec | interp + compiled | ruby | Note |
|---|---|---|---|---|
| Numbers | `integer_i64_wrap_spec.w`, `integer_literal_i64_overflow_spec.w`, `integer_i128_ascription_spec.w`, `integer_division_by_zero_spec.w`, `integer_boundaries_spec.w` | wrap at 64 bits: `max.i64.plus -9223372036854775808` | promotes: `9223372036854775808` | **Semantic**: Ruby has one unbounded Integer. |
| Numbers | `int_overflow_modes_spec.w`, `int_overflow_trap_spec.w`, `int_overflow_wrap_compound_spec.w`, `go_overflow_mode_spec.w` | `Math.wrap` and `Math.trap` | undefined | Not implemented. |
| Numbers | `typed_slot_rejects_float_spec.w` | storing 1.5, a text or nil in an `i64` slot raises | stored | Ruby checks the range only. |
| Numbers | `block_param_shadowing_spec.w` | an element of `f64[]` picks the `f64` overload | picks the `u8` one | Overloads by machine type. |
| Order | `sort_order_of_mixed_values_spec.w` | nil and booleans before numbers, NaN behind them, texts last | `comparison failed for 3 and nil` | |
| Hashes | `hash_identity_keys_spec.w` | equal arrays are different keys, and one is found again after it changed | equal arrays are one key | Ruby keys arrays and hashes by content. |
| Calls | `builtin_arity_spec.w` | a wrong number of arguments for a builtin raises | padded or dropped | |
| Syntax | `object_comparison_spec.w` | runs | syntax error in `core/blank_slate.w` | `alias :a, :b`. |
| Types | `numeric_scaffold_object_spec.w` | `Instant` | `BigInt` | |
| Numbers | `decimal_arithmetic_spec.w` | `1/3` → 12 significant digits | 32 digits | Different default Decimal precision. |
| Numbers | `currency_decimal_string_ops_spec.w` | `-5.5 % 2` → `-1.5` | `0.5` | **Semantic**: the remainder takes the sign of the divisor in Ruby and of the dividend in the native engines. |
| Types | `cidr_ipv4_spec.w` | `10.0.0.1:8080` interpolates | syntax error in the interpolation | |
| Units | `duration_display_spec.w`, `units_printing_spec.w` | `1y2mo72h`, `210 d`, a full decimal expansion | `1y2mo3d`, `210 days`, `6.626×10⁻³⁴ J·s` | Duration normalization, unit pluralization and scientific notation. |
| Blocks | `block_passthrough_spec.w` | a block handed on with `&` runs | it never runs: `0` | **Semantic.** |
| Calls | `autoload_toplevel_fn_spec.w` | runs | `undefined method 'ccall'` | |
| Syntax | `typed_rescue_spec.w`, `range_closed_form_sums_spec.w`, `units_conversion_spec.w` | run | syntax error | `rescue e: Type`, and calls inside `[...]` interpolation that Ruby's parser does not accept. |
| Calls | none in this suite (`spec/compiler/array_params_spec.w`) | one array for two parameters raises `ArgumentError` (`compiler/lib/array_params.w`) | accepted | Nothing in Ruby relies on the rule. |
| Concurrency | `go_concurrency_spec.w`, `go_rescue_park_spec.w` | run | `undefined method 'go'` | Not implemented. |

### What the third column caught that the default pair cannot

- The two arity specs (`arity_extra_args_named`, `arity_missing_args`) used
  to pass on the default pair only because both native engines were lax;
  extra/missing arity is now rejected (compiled at compile time, interp at
  the call). Remaining xfail is transcript shape, not the contract.
- `(2.345).round(2)` / `(~2.567).round(2)` used to drop the digit count on
  both native engines.

## Shared bugs (not parity — both engines fail the same way)

Kept out of the specs because a divergence spec needs at least one engine
to run to completion: `e.message` on a builtin `TypeError`. (Fixed:
`$5.00 < $6.00`, `5.5 % 2`, `"banana".count("a")` — covered by
`currency_decimal_string_ops_spec.w`.)
