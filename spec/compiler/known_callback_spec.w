# Each expression has the same meaning when invoked as a normal closure.
# Native allocation budgets are checked by scripts/budgets/check.rb.
-> apply_steps(count, initial, op)
  n = count ## i64
  x = initial ## i64
  i = 0 ## i64
  while i < n
    x = op.call(x) ## i64
    i += 1
  x

fn bump_word(x) (i64) i64
  x + 3

## allocations: none
## copies: none
-> closed_steps(n, seed) (i64 i64)
  step = -> (v) bump_word(v ## i64)
  apply_steps(n, seed, step)

## allocations: none
## copies: none
-> biased_steps(n, seed) (i64 i64)
  # Both x and i are also locals in the consumer.
  i = seed & 7
  step = -> (x) bump_word(x ## i64) ^ i
  apply_steps(n, seed, step)

-> invoke_pair(a, b, &)
  yield a, b

## allocations: none
-> pair_test
  invoke_pair(4, 9) -> (b, a) a - b

## allocations: none
-> repeat_direct(n) (i64)
  inc = -> (x) bump_word(x ## i64)
  i = 0 ## i64
  s = inc.call(1) ## i64
  while i < n
    s = inc(s) ## i64
    i += 1
  s

## allocations: none
-> param_steps(n, bias) (i64 i64)
  op = -> (v) bump_word(v ## i64) ^ bias
  apply_steps(n, 3, op)

-> call_direct(n)
  twice = -> (n) n + n
  twice.call(n)

fn require_positive(x) (i64) i64
  if x <= 0
    raise "nonpositive input"
  x

-> checked_steps(n, seed)
  check = -> (v) require_positive(v ## i64)
  apply_steps(n, seed, check)

-> consume_one(input, cb)
  cb(input.pop())

-> read_once(input)
  step = -> (v) v + v
  consume_one(input, step)

-> mutable_capture
  sum = 1
  step = -> (v)
    sum += v
    sum
  answer = apply_steps(3, 2, step)
  [answer, sum]

-> keep_callback(cb)
  cb

-> escaped_callback
  bias = 1
  cb = -> (v) v + bias
  stored = keep_callback(cb)
  bias = 5
  stored.call(7)

-> rebind_step(flag)
  cb = -> (v) v + 1
  if flag
    cb = -> (v) v - 1
  apply_steps(2, 10, cb)

+ CallbackOwner
  -> new(@delta)

  -> delta_plus(v)
    @delta + v

  -> independent(&)
    -> (v)
      doubled = v * 2
      doubled

  -> needs_self
    -> (v) delta_plus(v)

  -> needs_field
    -> (v) @delta + v

  -> forwards(&)
    cb = -> (v) yield v
    cb.call(9)

raise "closed" if closed_steps(5, 2) != 17
raise "zero trips" if biased_steps(0, 3) != 3
raise "captured scalar" if biased_steps(3, 3) != 13
raise "yield binding order" if pair_test() != 5
raise "repeated direct" if repeat_direct(3) != 13
raise "parameter capture" if param_steps(3, 3) != 13
raise "direct" if call_direct(8) != 16
raise "dynamic text" if call_direct("a") != "aa"
raise "dynamic integer" if call_direct(9223372036854775808) != 18446744073709551616
raise "skipped callback" if checked_steps(0, -1) != -1
failed = false
begin
  checked_steps(1, -1)
rescue err
  failed = true
raise "callback exception" if !failed
input = [2, 7]
raise "argument evaluation" if read_once(input) != 14 || input.size() != 1
raise "mutation" if mutable_capture() != [12, 12]
raise "escape" if escaped_callback() != 12
raise "reassignment" if rebind_step(true) != 8 || rebind_step(false) != 12
owner = CallbackOwner.new(7)
plain = owner.independent() -> (v) v + 3
raise "stateless" if plain.call(6) != 12
raise "implicit self" if owner.needs_self().call(6) != 13
raise "ivar" if owner.needs_field().call(6) != 13
forwarded = owner.forwards() -> (v) v + 2
raise "forwarded yield" if forwarded != 11
<< "PASS known callbacks and lexical captures"
