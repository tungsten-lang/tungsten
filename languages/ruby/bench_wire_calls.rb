# Additional guest workloads for bench_wire.rb --calls. Each result
# depends on the allocated object or the effect of the dispatched method.
class WirePoint
  attr_reader :x, :y

  def initialize(x, y)
    @x = x
    @y = y
  end
end

def points(n)
  i = s = 0
  while i < n
    point = WirePoint.new(i, i + 1)
    s += point.x + point.y
    i += 1
  end
  s
end

def pairs(n)
  i = s = 0
  while i < n
    pair = [i, i + 1]
    s += pair[0] + pair[1]
    i += 1
  end
  s
end

def tables(n)
  i = s = 0
  while i < n
    table = {0 => i, 1 => i + 1}
    s += table[0] + table[1]
    i += 1
  end
  s
end

def strings(n)
  i = s = 0
  while i < n
    str = "ab"
    str << "cd"
    s += str.size
    i += 1
  end
  s
end

def joined(n, left, right)
  i = s = 0
  while i < n
    str = left + right
    s += str.bytesize + str.length unless str.empty?
    i += 1
  end
  s
end

def escaping(n, klass)
  i = 0
  while i < n
    point = klass.new(i, i + 1)
    i += 1
  end
  point
end

def observe(i)
  $last_value = i
  i + 1
end

def last_value
  $last_value
end

def observe_loop(n, mask)
  i = s = 0
  while i < n
    if (i & mask) == 0
      s += observe(i)
    else
      s += i + 1
    end
    i += 1
  end
  s + last_value
end

class Increase
  def adjust(i)
    i + 1
  end
end

class Decrease
  def adjust(i)
    i - 1
  end
end

def alternating(n, a, b)
  i = s = 0
  while i < n
    obj = (i & 1) == 0 ? a : b
    s += obj.adjust(i)
    i += 1
  end
  s
end

# These two targets read a per-receiver field.
class Offset
  attr_reader :delta

  def initialize(delta)
    @delta = delta
  end
  def adjust(i)
    i + @delta
  end
end

class SubtractOffset < Offset
  def adjust(i)
    i - @delta
  end
end

def read_offsets(n, a, b)
  i = s = 0
  while i < n
    obj = (i & 1) == 0 ? a : b
    s += obj.delta
    i += 1
  end
  s
end

# These helpers change the field on every call. Each receiver sees an
# even number of calls so the next sample starts in the same state.
class Toggle < Offset
  def adjust(i)
    @delta = -@delta
    i + @delta
  end
end

class SubtractToggle < Toggle
  def adjust(i)
    @delta = -@delta
    i - @delta
  end
end

# These methods dispatch again on self through the generated reader.
class Delegate < Offset
  def adjust(i)
    i + delta
  end
end

class SubtractDelegate < Delegate
  def adjust(i)
    i - delta
  end
end

# Both receivers switch arms halfway through. Keep the original balanced
# workload for comparison. The join and early returns use unequal counts.
class Conditional < Offset
  def adjust(i)
    i < 2048 ? i + @delta : i - @delta
  end
end

class ConditionalChild < Conditional
end

class Join < Offset
  def adjust(i)
    step = (i & 6) == 0 ? @delta : -@delta
    i + step
  end
end

class JoinChild < Join
end

class Early < Offset
  def adjust(i)
    return i + @delta if i < 768
    return i - @delta if i >= 3072
    i
  end
end

class EarlyChild < Early
end

class Flip < Offset
  def adjust(i)
    @delta = -@delta if (i & 2) == 0
    i + @delta
  end
end

class FlipChild < Flip
end

# The original nested Ruby call executes on the second half of the loop.
class Indirect < Offset
  def step
    @delta
  end

  def adjust(i)
    i < 2048 ? i + @delta : i - step
  end
end

class IndirectChild < Indirect
end

# Two nested calls, one explicit on self. The innermost assignment
# must not change the other methods' copies of i.
class NestedRelay < Offset
  def adjust(i)
    relay(i) + @delta
  end

  def relay(i)
    self.shifted(i) - 1
  end

  def shifted(i)
    i += @delta
    i + 1
  end
end

class NestedBranch < Offset
  def adjust(i)
    step(i) * 2 + 1
  end

  def step(i)
    return i + @delta if (i & 6) == 0
    i - @delta
  end
end

class NestedBranchChild < NestedBranch
end

class ForwardOffset
  def initialize(policy)
    @policy = policy
  end

  def adjust(i)
    @policy.adjust(i)
  end
end

class ForwardOffsetChild < ForwardOffset
end

class NestedWrite < Offset
  def adjust(i)
    change
    i + @delta
  end

  def change
    @delta = -@delta
  end
end

# Integer#abs has no Ruby bytecode body. Exercise the guarded primitive
# on the second arm while retaining the original workload name.
class AbsoluteStep < Indirect
  def step
    @delta.abs
  end
end

class AbsoluteStepChild < AbsoluteStep
end

def checkpoints(n)
  i = s = 0
  while i < n
    s += (i * 3 + 7) & 255
    point = [i, s] if (i & 255) == 0
    i += 1
  end
  s + point[0] + point[1]
end

measure("points", 1_000_000) { points(1_000) }
measure("pairs", 16_777_216) { pairs(4_096) }
measure("tables", 1_048_576) { tables(1_024) }
measure("strings", 8_192) { strings(2_048) }
measure("frequent", 8_394_751) { observe_loop(4_096, 0) }
measure("sparse", 536_919_808) { observe_loop(32_768, 255) }
up = Increase.new
down = Decrease.new
measure("alternating", 8_386_560) { alternating(4_096, up, down) }
if ARGV.include?("dynamic")
  left = Offset.new(3)
  right = SubtractOffset.new(3)
  measure("dynamic", 8_386_560) { alternating(4_096, left, right) }
end
if ARGV.include?("readers")
  left = Offset.new(3)
  right = SubtractOffset.new(5)
  measure("readers", 16_384) { read_offsets(4_096, left, right) }
end
if ARGV.include?("mutating")
  left = Toggle.new(3)
  right = SubtractToggle.new(5)
  measure("mutating", 8_386_560) { alternating(4_096, left, right) }
end
if ARGV.include?("delegating")
  left = Delegate.new(3)
  right = SubtractDelegate.new(3)
  measure("delegating", 8_386_560) { alternating(4_096, left, right) }
end
if ARGV.include?("conditional")
  left = Conditional.new(3)
  right = ConditionalChild.new(5)
  measure("conditional", 8_386_560) { alternating(4_096, left, right) }
end
if ARGV.include?("joined_branch")
  left = Join.new(3)
  right = JoinChild.new(5)
  measure("joined_branch", 8_378_368) { alternating(4_096, left, right) }
end
if ARGV.include?("early")
  left = Early.new(3)
  right = EarlyChild.new(5)
  measure("early", 8_385_536) { alternating(4_096, left, right) }
end
if ARGV.include?("flip")
  left = Flip.new(3)
  right = FlipChild.new(5)
  measure("flip", 8_386_568) { alternating(4_096, left, right) + left.delta + right.delta }
end
if ARGV.include?("indirect")
  left = Indirect.new(3)
  right = IndirectChild.new(5)
  measure("indirect", 8_386_560) { alternating(4_096, left, right) }
end
if ARGV.include?("relay")
  left = NestedRelay.new(3)
  right = NestedRelay.new(5)
  measure("relay", 8_419_328) { alternating(4_096, left, right) }
end
if ARGV.include?("nested_branch")
  left = NestedBranch.new(3)
  right = NestedBranchChild.new(5)
  measure("nested_branch", 16_760_832) { alternating(4_096, left, right) }
end
if ARGV.include?("policy")
  left = ForwardOffset.new(Offset.new(3))
  right = ForwardOffsetChild.new(SubtractOffset.new(5))
  measure("policy", 8_382_464) { alternating(4_096, left, right) }
end
if ARGV.include?("nested_write")
  left = NestedWrite.new(3)
  right = NestedWrite.new(5)
  measure("nested_write", 8_386_568) { alternating(4_096, left, right) + left.delta + right.delta }
end
if ARGV.include?("opaque")
  left = AbsoluteStep.new(3)
  right = AbsoluteStepChild.new(5)
  measure("opaque", 8_386_560) { alternating(4_096, left, right) }
end
measure("checkpoints", 8_355_719) { checkpoints(32_768) }
measure("joined", 18_432) { joined(2_048, "é", "abc") }
measure("escaping", 1_999) do
  point = escaping(1_000, WirePoint)
  point.x + point.y
end

# Controls where objects remain live, receivers change or the next
# operation observes the effect of each append.
def linked(n)
  i = 0
  node = nil
  while i < n
    node = WirePoint.new(i, node)
    i += 1
  end
  node.y.x + node.x
end

def changing(n, field, other)
  i = total = 0
  while i < n
    total += field.to_i
    tmp = field
    field = other
    other = tmp
    i += 1
  end
  total
end

def observed(n, text, chunk)
  i = total = 0
  while i < n
    text << chunk
    total += text.bytesize
    i += 1
  end
  total
end

measure("linked", 1_997) { linked(1_000) }
measure("changing", 55_000) { changing(10_000, "14", "-3") }
measure("observed", 65_792) { observed(256, +"", "ab") }

# Observe both sides of a multibyte append. A byte and character count
# have different increments. Returning the final length also checks the
# materialized string after the last iteration.
def growing(n, text, chunk)
  i = total = 0
  while i < n
    total += text.length
    text << chunk
    total += text.bytesize
    i += 1
  end
  total + text.length
end

measure("growing", 197_376) { growing(256, +"", "éλ") }

# Additional controls for direct runs with bench_runtime.rb. The
# standard --calls comparison keeps its original list of workloads.
def tiny_sum(n)
  i = s = 0
  while i < n
    s += i
    i += 1
  end
  s
end

def small_batch(n)
  s = 0
  256.times { s += tiny_sum(n) }
  s
end

def small_yields
  s = 0
  128.times { |i| s += yield(i) }
  s
end

def short_driver(obj, n)
  total = i = 0
  while i < n
    total += obj.adjust(i)
    i += 1
  end
  total
end

def short_batch(obj)
  s = 0
  128.times { s += short_driver(obj, 4) }
  s
end

measure("short_times", 1536) { small_batch(4) }
measure("short_yields", 8896) { small_yields { |i| tiny_sum(4) + i } }
measure("short_fields", 2304) { short_batch(Offset.new(3)) }

def transient(n)
  i = 0
  last = nil
  while i < n
    last = WirePoint.new(i, last)
    last = nil if (i & 15) == 15
    i += 1
  end
  last.x
end

measure("transient", 2046) { transient(2047) }

# A short run rarely includes a sweep. Keep the entire
# allocation and an explicit full guest collection inside the timer.
measure("collect_links", 31_997) do
  sum = linked(16_000)
  GC.start
  sum
end

# No calls to hot numeric methods. Each block receives a changing value.
def times_capture
  sum = 0
  1024.times { |i| sum += i + 1 }
  sum
end

def each_capture(xs)
  sum = 0
  xs.each { |i| sum += i + 1 }
  sum
end

def via_times
  sum = 0
  1024.times { |i| sum += yield(i) }
  sum
end

def via_while(n)
  i = sum = 0
  while i < n
    sum += yield(i)
    i += 1
  end
  sum
end

def via_proc(fn)
  sum = 0
  1024.times { |i| sum += fn.call(i) }
  sum
end

def mapped(xs)
  ys = xs.map { |i| i + 1 }
  ys[0] + ys[64] + ys[1023]
end

xs = (0...1024).to_a
bump = proc { |i| i + 1 }
measure("times_capture", 524_800) { times_capture }
measure("each_capture", 524_800) { each_capture(xs) }
measure("yield_times", 524_800) { via_times { |i| i + 1 } }
measure("yield_while", 524_800) { via_while(1024) { |i| i + 1 } }
measure("proc_call", 524_800) { via_proc(bump) }
measure("mapped", 1090) { mapped(xs) }

def conditional_capture(xs)
  sum = 0
  xs.each do |x|
    part = x + 1
    sum += part if (x & 3) == 0
  end
  sum
end

def mutating_block(xs)
  result = []
  xs.each { |x| result << x + 1 }
  result[0] + result[64] + result[1023]
end

def two_captures(n)
  sum = count = 0
  n.times do |i|
    sum += i
    count += 1
  end
  sum + count
end

measure("branch_capture", 130_816) { conditional_capture(xs) }
measure("block_push", 1090) { mutating_block(xs) }
measure("two_captures", 524_800) { two_captures(1024) }

# Exercise branch joins and array writeback together, including views
# of the result held by the caller. Each entry processes 1,024 elements.
def split_sum(xs)
  a = b = 0
  xs.each do |i|
    value = i < 100 ? i * 3 : i - 10
    if (i & 1) == 0
      a += value
    else
      b += value
    end
  end
  a * 2 + b
end

def selected_push(xs)
  out = [7]
  sum = count = 0
  xs.each do |x|
    if (x & 3) == 0
      sum += x
      count += 1
      out << sum
    end
  end
  out[64] + out[-1] + count + sum
end

def reverse_writes(xs)
  out = Array.new(1024, 0)
  xs.each { |i| out[-1 - i] = i * 2 + 1 }
  out[0] + out[100] + out[1023]
end

def branch_map_inplace(xs)
  result = xs.dup
  result.map! { |i| i < 256 ? i * 3 : i + 2 }
  result[0] + result[125] + result[1023]
end

measure("split_sum", 786348) { split_sum(xs) }
measure("selected_push", 269440) { selected_push(xs) }
measure("reverse_writes", 3895) { reverse_writes(xs) }
measure("branch_map_inplace", 1400) { branch_map_inplace(xs) }

# Reuse one block body across calls, forcing entry and setup to matter.
def batch_sum(n)
  total = 0
  n.times { |i| total += i + 1 }
  total
end

def batch_each(values)
  total = 0
  values.each { |x| total += x + 1 }
  total
end

def batch_push(values, dest)
  values.each { |x| dest << x + 1 }
  dest[-1]
end

def repeated_entries(n)
  sum = 0
  32.times { sum += batch_sum(n) }
  sum
end

def repeated_each(values)
  sum = 0
  32.times { sum += batch_each(values) }
  sum
end

def repeated_yields(n)
  sum = 0
  32.times { sum += via_while(n) { |i| i + 1 } }
  sum
end

def weighted_loop(n, bias)
  via_while(n) { |i| i < 512 ? i + bias : i - 1 }
end

# Keep even a fast bulk copy above the process clock resolution.
def fill_buffers
  total = 0
  16.times do
    a = Array.new(1024, 3)
    total += a.length + a[-1]
  end
  total
end

def copy_buffers(values)
  total = 0
  128.times do
    a = values.dup
    total += a.length + a[-1]
  end
  total
end

small = (0...32).to_a
measure("enter_times", 16_896) { repeated_entries(32) }
measure("enter_each", 16_896) { repeated_each(small) }
measure("enter_yield", 16_896) { repeated_yields(32) }
measure("weighted_yield", 525_824) { weighted_loop(1024, 5) }
measure("fill_buffer", 16_432) { fill_buffers }
measure("dup_buffer", 262_016) { copy_buffers(xs) }
measure("append_buffer", 1024) { batch_push(xs, []) }

# Two iterator sites per trip, using literal blocks or calls to wrappers.
# Keep the same arithmetic in each pair of for-each and while callers.
def mixed_direct(n, values, repeats)
  sum = 0
  repeats.times do |j|
    n.times { |i| sum += i + j }
    values.each { |x| sum += x + 1 }
  end
  sum
end

def mixed_wrappers(n, values, repeats)
  sum = 0
  repeats.times do |j|
    sum += batch_sum(n)
    sum += batch_each(values)
    sum += j
  end
  sum
end

def mixed_while(n, values, repeats)
  sum = 0
  i = 0
  while i < repeats
    sum += batch_sum(n)
    sum += batch_each(values)
    sum += i
    i += 1
  end
  sum
end

def changing_iters(n, values, repeats)
  s = 0
  j = 0
  while j < repeats
    n.times { |i| s += i + j }
    values.each { |x| s += x + 1 }
    j += 1
  end
  s
end

measure("mixed_direct", 48_640) { mixed_direct(32, small, 32) }
measure("mixed_wrappers", 34_288) { mixed_wrappers(32, small, 32) }
measure("mixed_while", 34_288) { mixed_while(32, small, 32) }
measure("changing_iters", 48_640) { changing_iters(32, small, 32) }

def retained_copies(values, count)
  copies = []
  count.times { copies << values.dup }
  copies
end

# Keep the siblings live across both copy and mutation. Distinguish
# read-only sharing from sparse and universal first writes.
def fork_buffers(values, count, changes)
  copies = retained_copies(values, count)
  changes.times { |i| copies[i][0] = i + 1 }
  total = values[0]
  copies.each { |a| total += a[0] + a[-1] }
  total
end

measure("retain_buffers", 65_472) { fork_buffers(xs, 64, 0) }
measure("sparse_buffers", 65_508) { fork_buffers(xs, 64, 8) }
measure("write_buffers", 67_552) { fork_buffers(xs, 64, 64) }

# The source arrays are allocated before timing. Retain every copy and
# read both ends. Alternating sources expose single-snapshot reuse.
def alternate_copies(left, right)
  siblings = []
  16.times do
    siblings << left.dup
    siblings << right.dup
  end
  sum = 0
  siblings.each { |a| sum += a.length + a[0] + a[-1] }
  sum
end

[256, 4096, 65_536].each do |size|
  left = Array.new(size, 3)
  right = Array.new(size, 5)
  measure("retain_#{size}", 195) { fork_buffers(left, 32, 0) }
  measure("alternate_#{size}", 32 * (size + 8)) { alternate_copies(left, right) }
end

# Each invocation visits 16 previously unduplicated sources. Build them
# outside the timer and vary the first element across adjacent arrays.
def first_copies(inputs)
  siblings = []
  inputs.each { |a| siblings << a.dup }
  total = 0
  siblings.each { |a| total += a[0] + a[-1] }
  total
end

[256, 4096].each do |size|
  name = "first_#{size}"
  next unless ARGV.empty? || ARGV.include?(name)
  batches = Array.new(WARMUP + ROUNDS) { Array.new(16) { |i| Array.new(size, i) } }
  measure(name, 240) { first_copies(batches.pop) }
end

# Longer samples separate timer resolution from CRuby dispatch.
def repeat_copy_measurement(values, retain, repeat)
  total = 0
  if retain
    repeat.times { total += fork_buffers(values, 64, 0) }
  else
    repeat.times { total += copy_buffers(values) }
  end
  total
end
measure("long_dup", 262_016 * 32) { repeat_copy_measurement(xs, false, 32) }
measure("long_retain", 65_472 * 32) { repeat_copy_measurement(xs, true, 32) }

# Observe the producer's return value after timing. This also exercises
# the independent method entry when no outer reduction can be fused.
def returned_copies(values, repeat)
  rows = nil
  repeat.times { rows = retained_copies(values, 64) }
  rows
end

if ARGV.empty? || ARGV.include?("long_return")
  (WARMUP + ROUNDS).times do |i|
    start = now_ns
    rows = returned_copies(xs, 32)
    elapsed = now_ns - start
    raise "headers" if rows[0].equal?(rows[-1]) || rows[1].equal?(xs)
    rows[0][0] = -1
    result = rows.length + rows[0][0] + rows[1][0] + rows[-1][-1] + xs[0]
    raise "long_return" unless result == 1086 && elapsed > 0
    puts ["long_return", result, elapsed].join("\t") if i >= WARMUP
  end
end

def repeat_copy_writes(values, changes, repeat)
  sum = 0
  repeat.times { sum += fork_buffers(values, 64, changes) }
  sum
end

measure("long_sparse", 65_508 * 16) { repeat_copy_writes(xs, 8, 16) }
measure("long_write", 67_552 * 8) { repeat_copy_writes(xs, 64, 8) }
