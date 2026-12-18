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

# Integer#abs has no Ruby bytecode body. Keep a callback control.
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
