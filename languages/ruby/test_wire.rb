# Run under CRuby with a native languages/ruby/cli.w build as argv[0].
# Check both semantic parity and the actual execution path.
require "open3"
require "rbconfig"

RUNNER = ARGV.fetch(0)
def check(name, source, compiled: 1, calls: 1, misses: 0, rejected: 0, steps: 0, threshold: 3, **paths)
  out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-e", source)
  abort "#{name} reference: #{err}" unless status.success?
  %w[0 stats].each do |mode|
    # Pin the compile point for path assertions, including cold guard misses.
    env = {"TUNGSTEN_RUBY_WIRE" => mode, "TUNGSTEN_RUBY_MAX_STEPS" => steps.to_s,
           "TUNGSTEN_RUBY_WIRE_THRESHOLD" => threshold&.to_s}
    actual, log, result = Open3.capture3(env, RUNNER, "-W0", "-e", source)
    abort "#{name} #{mode}: #{actual.inspect} expected #{out.inspect}\n#{log}" unless result.success? && actual == out
    next if mode == "0"
    expected = "ruby-wire compiled=#{compiled} calls=#{calls} misses=#{misses} rejected=#{rejected} "
    abort "#{name}: #{log} expected #{expected}" unless log.include?(expected)
    paths.each do |path, n|
      abort "#{name}: #{log} expected #{path}=#{n}" unless log.match?(/\b#{path}=#{n}\b/)
    end
  end
  puts "PASS #{name}"
end

check("two private recursive methods with distinct arities", <<~'RUBY', compiled: 2, calls: 4, recursive: 2, threshold: 1)
  def seq(n)
    return n if n < 2
    seq(n-1) + seq(n-2)
  end
  def accum(n, total)
    return total if n <= 0
    accum(n-1, n+total)
  end
  p [seq(14), accum(21,33), seq(11), accum(5,-3)]
RUBY

check("recursive send honors alias, subclass, singleton and redefinition", <<~'RUBY', compiled: 2, calls: 2, misses: 4, recursive: 2, threshold: 1)
  class Parent
    def count(n)
      return 0 if n < 1
      count(n-1) + 1
    end
    alias saved count
  end
  class Child < Parent
    def count(n); n + 20; end
  end
  x = Parent.new
  p [x.count(7), Child.new.saved(5)]
  def x.count(n); n + 8; end
  p [x.saved(7), Parent.new.saved(6)]
  class Parent; def count(n); 31; end; end
  p Parent.new.saved(5)
RUBY

check("failed recursive arithmetic restores Ruby backtrace", <<~'RUBY', calls: 2, misses: 4, recursive: 1, threshold: 1)
  def divide(n, d)
    return 8 / d if n < 1
    divide(n-1, d) + n
  end
  p divide(5,1)
  begin
    divide(3,0)
  rescue ZeroDivisionError => e
    p [e.class, e.backtrace_locations.take(4).map(&:base_label)]
  end
  p divide(5,2)
RUBY

check("recursive comparison respects nonintegers and operator replacement", <<~'RUBY', calls: 3, misses: 7, recursive: 1, threshold: 1)
  def sum(n)
    return n if n < 1
    n + sum(n-1)
  end
  p [sum(3), sum(5.0), sum(0), sum(4)]
  class Integer
    def <(x); true; end
  end
  p sum(9)
RUBY

check("recursive product retries overflow in bytecode", <<~'RUBY', calls: 3, misses: 6, recursive: 1, threshold: 1)
  def product(n)
    return 1 if n <= 1
    n * product(n-1)
  end
  p [product(10), product(19), product(5)]
RUBY

check("recursive depth limit resumes in bytecode", <<~'RUBY', calls: 2, misses: 2, recursive: 1, threshold: 1)
  def staircase(n)
    return n if n < 1
    staircase(n - 1) + 1
  end
  p [staircase(130), staircase(4)]
RUBY

check("recursive caller inspection stays in bytecode", <<~'RUBY', compiled: 0, calls: 0, threshold: 1)
  def capture(n)
    return caller_locations(1, 3) if n == 0
    capture(n - 1)
  end
  p capture(6).map(&:base_label)
RUBY

check("inline conditional locals reset on each call", <<~'RUBY', calls: 4, inlined: 2)
  def fallback(a,b,assign)
    x = a + b if assign
    y = a - b if assign
    (x || 13) + (y || 19)
  end
  def calculate(n)
    total = 0
    i = 0
    while i < n
      total += fallback(i, 1, i % 3 == 0)
      total += fallback(i, 0, false)
      i += 1
    end
    total
  end
  [3, 30, 5, 1, 0, 100].each { |n| p calculate(n) }
RUBY

check("conditional zero is truthy and boxed flags can change", <<~'RUBY', calls: 6, regions: 0)
  def flag_sum(n, yes)
    i = 0
    total = 0
    while i < n
      val = i - 1 if yes
      total += val || 7
      i += 1
    end
    total
  end
  [true, false, true, nil, 0, 1, true, false].each { |b| p flag_sum(17, b) }
RUBY

check("an escaping raise restores the inlined helper and all earlier writes", <<~'RUBY', threshold: 1, calls: 2, misses: 1, inlined: 1)
  def check(i, limit)
    raise ArgumentError, "stop" if i == limit
    i
  end
  def scan(a, limit)
    i = total = 0
    while i < a.size
      a[i] = a[i] + 1
      total += check(i, limit)
      i += 1
    end
    total
  end
  a = [1,2,3,4]
  p scan(a, -1)
  begin
    scan(a, 2)
  rescue ArgumentError => e
    p [e.message, e.backtrace_locations.first(2).map(&:base_label), a]
  end
  p scan(a, 6), a
RUBY

check("nested raise edges preserve the pending assignment and branch in rescue", <<~'RUBY', calls: 3, protected_loops: 1, rescue_edges: 2, inlined: 2)
  def negative(i)
    raise ArgumentError, "negative" if i < 0
    fail "zero" if i == 0
    i
  end
  def check(i)
    negative(i) + 2
  end
  def total(i, n)
    s = 0
    while i < n
      begin
        s += check(i)
      rescue ArgumentError
        s -= i < -2 ? 3 : 1
      rescue
        s += 9
      else
        s += 1
      end
      i += 1
    end
    s
  end
  [-7, 0, 1, -9, 2].each { |i| p total(i, 5) }
RUBY

check("protected integer division and modulo retry with the original registers", <<~'RUBY', threshold: 1, calls: 3, protected_loops: 1, rescue_edges: 2)
  def ratio(i, d)
    i / d
  end
  def total(n)
    s = 0
    i = -n
    while i < n
      d = i
      begin
        s += ratio(11, d)
      rescue ZeroDivisionError
        d = 2
        retry
      end
      begin
        s += 13 % i
      rescue ZeroDivisionError
        s -= 1
      end
      i += 1
    end
    s
  end
  p total(0), total(3), total(12)
RUBY

check("native rescue revalidates constant identity, custom match and raise dispatch", <<~'RUBY', threshold: 1, calls: 2, misses: 3, protected_loops: 1, rescue_edges: 1)
  class Saved < StandardError; end
  Selected = Saved
  def scan(n)
    s = 0
    while n > 0
      begin
        raise Saved, "bad", [] if n < 3
        s += n
      rescue Selected
        s -= 1
      rescue StandardError
        s += 10
      end
      n -= 1
    end
    s
  end
  p scan(5)
  Selected = RuntimeError
  p scan(5)
  Selected = Saved
  p scan(5)
  def Saved.===(e)
    $matches += 1
    false
  end
  $matches = 0
  p scan(5), $matches
  def raise(k, msg, trace)
    $matches += 20
  end
  p scan(5), $matches
RUBY

check("a rescue guard checks the helper receiver, its lexical class and factory", <<~'RUBY', threshold: 1, calls: 2, misses: 3, protected_loops: 1, rescue_edges: 1)
  class Fault < StandardError; end
  class Input
    Error = Fault
    def read(i)
      fail Error, "bad" if i < 2
      i
    end
  end
  def scan(obj)
    s = i = 0
    while i < 4
      begin
        s += obj.read(i)
      rescue Fault
        s -= 1
      end
      i += 1
    end
    s
  end
  a = Input.new
  b = Input.new
  p scan(a)
  def a.fail(k, msg); 12; end
  p scan(a), scan(b)
  def Fault.exception(s)
    $hits += 1
    super(s)
  end
  $hits = 0
  p scan(b), $hits
  def b.read(i); 42; end
  p scan(b)
RUBY

check("an observable rescue retains a fresh exception, cause and original backtrace", <<~'RUBY', threshold: 1, calls: 0, compiled: 0, rejected: 1, rescue_edges: 0)
  def check(i)
    raise ArgumentError, "bad" if i < 2
    i
  end
  def save(out)
    i = 0
    while i < 3
      begin
        check(i)
      rescue ArgumentError => e
        out << [e, $!, e.cause, $@.first]
      end
      i += 1
    end
  end
  begin
    raise "outer"
  rescue => outer
    a = []
    save(a)
    p a[0][0].equal?(a[1][0]), a.map { |e, current, cause, first| [e.equal?(current), cause.equal?(outer), first == e.backtrace.first, e.backtrace_locations.first.base_label] }
    p $!.equal?(outer)
  end
RUBY

check("independent raises and modified copies preserve trace identities across GC", <<~'RUBY', compiled: 0, calls: 0)
  def saved
    raise ArgumentError, "oops"
  rescue => e
    e
  end
  a, b, c = Array.new(3) { saved }
  copy = a.dup
  changed = a.exception("changed")
  copy.set_backtrace(["replacement"])
  GC.start
  p a.backtrace.equal?(changed.backtrace), a.backtrace_locations.equal?(copy.backtrace_locations)
  p copy.backtrace, changed.message
  a.backtrace.first << "edited"
  a.backtrace_locations.first.instance_variable_set(:@tag, 1)
  b.backtrace.pop
  p b.backtrace.first == c.backtrace.first, a.backtrace.first == c.backtrace.first
  p b.backtrace_locations.first.instance_variables, b.backtrace.size + 1 == c.backtrace.size
  p a.backtrace_locations.first.to_s == c.backtrace.first
RUBY

check("trace readers honor singleton methods installed after the first read", <<~'RUBY', compiled: 0, calls: 0)
  def observe(error)
    [error.backtrace.first, error.backtrace.last, error.backtrace_locations.first.label]
  end
  begin
    raise "bad"
  rescue => e
    p observe(e)
    lines = e.backtrace
    loc = e.backtrace_locations.first
    def lines.first
      "top"
    end
    def lines.last
      "bottom"
    end
    def loc.label
      "location"
    end
    p observe(e)
    def e.backtrace
      ["rewritten"]
    end
    p observe(e)
  end
RUBY

check("alternating sites and eval keep their own lines and lexical labels", <<~'RUBY', compiled: 0, calls: 0)
  def fault_at(x)
    raise ArgumentError, "one" if x
    raise ArgumentError, "two"
  rescue => e
    e
  end
  def issue
    [true, false, true, false].map { |x| fault_at(x) }
  end
  list = issue
  GC.start
  p list.map { |e| [e.message, e.backtrace, e.backtrace_locations.map(&:lineno)] }
  def capture
    yield
  rescue => e
    e
  end
  errors = ["a", "b"].map { |file| capture { eval('raise "bad"', binding, file, 47) } }
  p errors.map { |e| [e.backtrace.first, e.backtrace_locations.first.absolute_path] }
RUBY

check("a protected side exit replays earlier handler writes exactly once", <<~'RUBY', threshold: 1, calls: 2, misses: 1, protected_loops: 1, rescue_edges: 1)
  class Accumulator
    attr_reader :s
    def initialize
      @s = 0
    end
    def add(n)
      i = 0
      while i < 5
        begin
          raise RangeError, "low" if i < 2
          @s += n
        rescue RangeError
          @s += 1
        end
        i += 1
      end
      @s
    end
  end
  a = Accumulator.new
  p a.add(3), a.add(3), a.add(1 << 46), a.s
RUBY


check("exception factory and match guards follow edits", <<~'RUBY', compiled: 0, calls: 0)
  class MyError < StandardError; end
  def test
    raise MyError, "wow"
  rescue MyError => e
    [1,e.message]
  rescue StandardError => e
    [2,e.message]
  end
  p test
  class MyError
    def initialize(text)
      super("new-" + text)
    end
  end
  p test
  class MyError
    def self.===(x); false; end
  end
  p test
  class MyError
    def self.new(text)
      RuntimeError.new("custom-" + text)
    end
  end
  p test
  class MyError
    def self.exception(text)
      TypeError.new("made-" + text)
    end
  end
  p test
  class Guard
    def act
      fail RuntimeError, "replaced"
    rescue StandardError
      3
    end
  end
  g = Guard.new
  p g.act
  def g.fail(k,m); 28; end
  p g.act
RUBY

check("ensure handles direct raises, handler raises and returns", <<~'RUBY', compiled: 0, calls: 0)
  def guarded(x, notes)
    begin
      notes << :body
      return 19 if x == 2
      raise ArgumentError, "bad" if x < 0
      17
    rescue ArgumentError => e
      notes << e.message
      raise if x < -1
      31
    else
      notes << :else
      raise TypeError, "else" if x == 1
      37
    ensure
      notes << $!.class
      return 41 if x == -3
      raise KeyError, "final" if x == -4
    end
  end
  [-4,-3,-2,-1,0,1,2].each do |i|
    a = []
    begin
      p [guarded(i,a), a, $!]
    rescue => e
      p [e.class, e.cause.class, a]
    end
  end
RUBY

check("fused math and a direct bytecode caller", <<~'RUBY', calls: 3)
  def series(n, key)
    i = 0
    s = 0
    while i < n
      s += ((i ^ key) & 31) | 1
      s += i * i + 2
      i += 1
    end
    s
  end
  def run(n)
    series(n, 5)
  end
  p [run(1), run(3), run(0), run(-2), run(1000)]
RUBY

check("caller arguments survive guard misses and local reassignment", <<~'RUBY', calls: 3, misses: 2)
  def add(x, n)
    while n > 0
      x += 2
      n -= 1
    end
    x
  end
  def caller_pair(n, seed)
    [add(seed, n), n, seed]
  end
  p [caller_pair(1, 2), caller_pair(2, 5), caller_pair(1, 7),
     caller_pair(0, -3), caller_pair(2, 1.5), caller_pair(1, 2**47-1), caller_pair(3, -2)]
RUBY

check("times captures and per-yield locals", <<~'RUBY', calls: 12, blocks: 2)
  def add(x)
    i = 0
    while i < 2
      x += 1
      i += 1
    end
    x
  end
  sum = 0
  value = 5
  p 7.times { sum += add(value) }
  p 7.times { |value| fresh = 100 if value < 4; sum += add(value); sum += fresh if fresh }
  p [sum, value]
RUBY

check("times promotes after the first warm call even if the second raises", <<~'RUBY', calls: 2, misses: 1, blocks: 1)
  def divide(d)
    i = 0
    while i < 8
      i += 1
    end
    i / d
  end
  3.times { divide(2) }
  total = 0
  begin
    8.times { |i| total += divide(1 - i) }
  rescue ZeroDivisionError
    p total
  end
RUBY

check("times exposes block locals after promotion", <<~'RUBY', calls: 4, blocks: 1)
  def add(n)
    i = 0
    while i < n
      i += 1
    end
    i
  end
  6.times do |i|
    x = add(i)
    p [local_variables.sort, i, x]
  end
RUBY

check("times guard failure restores the hash and the block backtrace", <<~'RUBY', calls: 4, misses: 1, blocks: 1, restored: 1)
  def change(h, d)
    i = 0
    while i < 2
      h[0] = h[0] + 1
      i += 1
    end
    h[0] / d
  end
  h = {0 => 0}
  begin
    8.times { |i| change(h, 5-i) }
  rescue ZeroDivisionError => e
    p [h[0], e.backtrace_locations.map(&:label).include?("block in <main>")]
  end
  p [change(h, 1), h]
RUBY

check("times rechecks a replaced method", <<~'RUBY', calls: 3, blocks: 1)
  class Counter
    def compute(n)
      i = 0
      while i < n
        i += 1
      end
      i
    end
    def replace
      def compute(n)
        n + 100
      end
    end
  end
  c = Counter.new
  sum = 0
  8.times do |i|
    c.replace if i == 5
    sum += c.compute(i)
  end
  p sum
RUBY

check("times preserves non-local exits and lambda calls", <<~'RUBY', calls: 8, blocks: 0)
  def run(n)
    i = 0
    while i < n
      i += 1
    end
    i
  end
  p(10.times { |i| break 17 if run(i) == 4 })
  sum = 0
  5.times(&->(i) { sum += run(i) })
  p sum
RUBY

check("times resumes ordinary yields when tracing starts", <<~'RUBY', calls: 4, blocks: 1)
  def run(n)
    i = 0
    while i < n
      i += 1
    end
    i
  end
  events = []
  trace = TracePoint.new(:call, :b_return) do |e|
    events << e.method_id if e.event == :call && e.method_id == :run
    events << [e.return_value, e.binding.local_variable_get(:i)] if e.event == :b_return
  end
  8.times do |i|
    trace.enable if i == 5
    run(i)
  end
  trace.disable
  p [events, run(42)]
RUBY

check("inline a fixed inner loop and copy its array reads", <<~'RUBY', compiled: 2, calls: 7, counted: 2, inlined: 1, indexed: 5)
  def inner(a, limit)
    i = 0
    s = 0
    while i < limit
      s += a[i]
      i += 1
    end
    s
  end
  def drive(a)
    total = 0
    i = 0
    while i < 3
      total += inner(a, 4)
      i += 1
    end
    total
  end
  5.times { |n| p drive([n, 2, 3, -1]) }
RUBY

check("early return rejoins the outer loop at each site", <<~'RUBY', compiled: 2, calls: 12, inlined: 2)
  def inner(n)
    i = 0
    while i < n
      return 17 if i == 2
      i += 1
    end
    i
  end
  def drive(limit)
    i = 0
    s = 0
    while i < limit
      s += inner(i) + inner(limit - i)
      i += 1
    end
    s
  end
  p [drive(3), drive(2), drive(7), drive(4), drive(0), drive(12)]
RUBY

check("loop limit from two control flow paths", <<~'RUBY', compiled: 2, calls: 9, inlined: 1, counted: 1)
  def inner(n)
    i = 0
    s = 0
    while i <= n
      s += i
      i += 2
    end
    s
  end
  def drive(k)
    i = 0
    total = 0
    while i < 4
      if i < k
        n = 6
      else
        n = 2
      end
      total += inner(n)
      i += 1
    end
    total
  end
  p [drive(0), drive(2), drive(3), drive(1), drive(5)]
RUBY

check("an inner loop can mutate its own limit", <<~'RUBY', compiled: 2, calls: 5, inlined: 1, counted: 0)
  def inner(n)
    i = 0
    while i < n
      i += 1
      n -= 1
    end
    i
  end
  def drive
    i = 0
    s = 0
    while i < 3
      s += inner(7)
      i += 1
    end
    s
  end
  p [drive, drive, drive]
RUBY

check("late nested exception rolls back both compiled regions", <<~'RUBY', compiled: 2, calls: 8, misses: 2, restored: 2, inlined: 1)
  def touch(h, d)
    k = 0
    while k < 2
      h[0] = h[0] + 1
      k += 1
    end
    h[0] / d
  end
  def drive(h, n)
    i = 0
    total = 0
    while i < 3
      total += touch(h, n - i)
      i += 1
    end
    total
  end
  h = {0 => 0}
  3.times { p drive(h, 6) }
  begin
    drive(h, 2)
  rescue ZeroDivisionError => e
    p [h, e.backtrace_locations.map(&:base_label).include?("drive")]
  end
  p [drive(h, 7), h]
RUBY

check("replace the inner loop after both methods compile", <<~'RUBY', compiled: 2, calls: 5, misses: 1, inlined: 1)
  class Scale
    def inner(n)
      i = 0
      while i < n
        i += 1
      end
      i
    end
  end
  def outer(obj)
    i = 0
    s = 0
    while i < 3
      s += obj.inner(4)
      i += 1
    end
    s
  end
  obj = Scale.new
  3.times { p outer(obj) }
  def obj.inner(n)
    100
  end
  p outer(obj)
RUBY

check("resume in bytecode with caller locals and an inlined loop", <<~'RUBY', compiled: 2, calls: 9, inlined: 1, regions: 1)
  def work(x, n)
    j = 0
    while j < n
      x += j
      j += 1
    end
    x
  end
  def drive(x, n, label)
    i = 0
    sum = 0
    while i < n
      sum += work(x, 4)
      i += 1
    end
    [sum, i, label]
  end
  def caller_pair(x, n)
    [drive(x, n, "ok"), x, n]
  end
  p [caller_pair(5, 4), caller_pair(2, 4), caller_pair(4, 7),
     caller_pair(9, 0), caller_pair(-9, 1)]
RUBY

check("a loop can break or skip before the bytecode suffix", <<~'RUBY', calls: 4, regions: 1)
  def collect(n)
    i = 0
    total = 0
    while i < n
      i += 1
      next if i == 2
      break if i == 5
      total += i
    end
    [i, total, total * i]
  end
  p [collect(2), collect(3), collect(4), collect(0), collect(9), collect(2)]
RUBY

check("a region returns signed zero, NaN and live numeric arguments", <<~'RUBY', calls: 4, regions: 1)
  def carry(x, factor, n)
    i = 0
    while i < n
      x *= factor
      i += 1
    end
    [x, i, factor, n]
  end
  p [carry(3.0, 1.5, 2), carry(1.0, 1.0, 1), carry(2.0, 0.25, 2)]
  p [carry(0.0, -1.0, 1), carry(-0.0, -1.0, 0), carry(0.0, Float::INFINITY, 1)[0].nan?]
RUBY

check("region misses preserve setup and roll back collections and fields", <<~'RUBY', calls: 2, misses: 1, regions: 1, restored: 1, fields: 1)
  class Ledger
    attr_reader :count
    def initialize
      @count = 0
    end
    def adjust(log, a, h, n)
      log << n
      i = 0
      while i < 3
        @count += 1
        h[0] = h[0] + 1
        a[i] = a[i] + 2
        i += 1
        10 / (n - i)
      end
      log << i
      [i, @count]
    end
  end
  l = Ledger.new
  a = [1, 2, 3]
  h = {0 => 5}
  log = []
  3.times { p l.adjust(log, a, h, 4) }
  begin
    l.adjust(log, a, h, 2)
  rescue ZeroDivisionError => e
    p [e.backtrace_locations.map(&:base_label).first(2), l.count, a, h, log]
  end
  p [l.adjust(log, a, h, 5), a, h, log]
RUBY

check("a failing continuation does not replay a native write", <<~'RUBY', calls: 2, regions: 1)
  def increment(a, d)
    i = 0
    while i < 3
      a[i] = a[i] + 1
      i += 1
    end
    [i, a[0] / d]
  end
  a = [1, 2, 3]
  3.times { p increment(a, 1) }
  begin
    increment(a, 0)
  rescue ZeroDivisionError => e
    p [a, e.backtrace_locations.map(&:base_label).first(2)]
  end
RUBY

check("a region retries after overflow without repeating setup", <<~'RUBY', calls: 2, misses: 1, regions: 1)
  def plus(log, seed)
    log << seed
    i = 0
    while i < 4
      seed += 1
      i += 1
    end
    [seed, i]
  end
  log = []
  p [plus(log, 1), plus(log, 2), plus(log, 3), plus(log, 2**47 - 3), plus(log, 0), log]
RUBY

check("a method return exits a native loop before the suffix", <<~'RUBY', calls: 2, regions: 1, early_exits: 1)
  def early(n)
    i = 0
    while i < n
      return i if i == 3
      i += 1
    end
    [i]
  end
  p [early(1), early(2), early(4), early(0)]
RUBY

check("a prefix can return instead of entering the loop", <<~'RUBY', regions: 1, region_calls: 1, early_exits: 0)
  def conditional(n)
    return [n, 1] if n < 0
    i = 0
    while i < n
      i += 1
    end
    [i, 0]
  end
  p [conditional(2), conditional(0), conditional(8), conditional(-4)]
RUBY

check("prefix returns cannot alias continuation addresses", <<~'RUBY', calls: 2, regions: 1)
  def guard(n, value)
    return value if n < 0
    i = 0
    while i < n
      i += 1
    end
    [i]
  end
  p [guard(1, 1), guard(2, 2), guard(-1, nil), guard(-1, false),
     guard(5, 0), guard(-1, 4), guard(-1, []), guard(0, 1)]
RUBY

check("alternate native arms and a third region after the join", <<~'RUBY', compiled: 3, calls: 8, regions: 3)
  def choose(n, add, log)
    log << :first
    if add
      i = 0
      x = 10
      while i < n
        x += 2
        i += 1
      end
    else
      i = 0
      x = 90
      while i < n
        x -= 5
        i += 1
      end
    end
    log << x
    j = 0
    while j < n
      x += j
      j += 1
    end
    [i, j, x, log]
  end
  [1, 2, 3, 4, 0, 7].each { |n| p choose(n, n < 4, []) }
RUBY

check("multiple incoming paths preserve conditional initializers", <<~'RUBY', calls: 4, regions: 1)
  def sum(n, flag)
    if flag
      i = 1
      s = 100
    else
      i = 3
      s = 200
    end
    while i < n
      s += i
      i += 1
    end
    [s, i, flag]
  end
  [1, 2, 3, 4, 0, 7].each { |n| p sum(n, n < 4) }
RUBY

check("distinct native exits return with committed collections", <<~'RUBY', calls: 5, regions: 1, early_exits: 3)
  def update(a, h, limit, stop)
    i = 0
    while i < limit
      a[0] = a[0] + 1
      h[0] = h[0] + i
      return [:first, a[0], h[0], i] if i == stop
      i += 1
      return nil if i == 4
      break if i == 2 && stop < 0
    end
    [:last, i]
  end
  a = [0]
  h = {0 => 2}
  [1, 1, 0, 3, 8, -1, 2].each { |k| p [update(a, h, k == 2 ? 0 : 8, k), a, h] }
RUBY

check("exit-specific local types and a raising return expression", <<~'RUBY', calls: 4, regions: 1, early_exits: 2)
  def finish(log, x, d)
    log << x
    [x, 8 / d]
  end
  def accumulate(log, stop, d)
    x = 10
    i = 0
    while i < 4
      x += i
      if i == stop
        x *= 0.5
        return finish(log, x, d)
      end
      i += 1
    end
    log << :done
    [i, x]
  end
  log = []
  3.times { p accumulate(log, 8, 1) }
  p accumulate(log, 1, 4)
  begin
    accumulate(log, 2, 0)
  rescue ZeroDivisionError => e
    p [e.backtrace_locations.map(&:base_label).first(3), log]
  end
  p [accumulate(log, 7, 1), log]
RUBY

check("a return expression can re-enter the same loop", <<~'RUBY', calls: 4, regions: 1, early_exits: 3)
  def descend(n, log)
    i = 0
    while i < n
      i += 1
      return [descend(n - 1, log), i, n] if i == 2
    end
    log << n
    [i]
  end
  log = []
  p [descend(0, log), descend(1, log), descend(4, log), log]
RUBY

check("tail loop returns nil, bare break or an arbitrary Ruby value", <<~'RUBY', calls: 6, value_loops: 1, break_exits: 4)
  def finish(n, value)
    i = 0
    while i < n
      i += 1
      break if i == 4
      break value if i == n && n < 3
    end
  end
  item = Object.new
  p [finish(1, 1), finish(2, 2), finish(0, 3), finish(1, false),
     finish(2, item).equal?(item), finish(3, 3), finish(5, 5), finish(1, [:ok])]
RUBY

check("two loop expressions keep their surrounding temporaries", <<~'RUBY', compiled: 2, calls: 8, value_loops: 2, break_exits: 5)
  def pair(n, log)
    i = 0
    first = while i < n
      i += 1
      break [i, log << i] if i == 2
    end
    j = 0
    [log << :middle, first, i, (until j >= n
      j += 1
      break j * 0.25 if j == 1
    end), j]
  end
  [3, 1, 2, 0, 1, 7].each { |n| p pair(n, []) }
RUBY

check("a break expression observes writes once and can raise", <<~'RUBY', calls: 3, value_loops: 1, break_exits: 2)
  def finish(log, i, divisor)
    log << i
    10 / divisor
  end
  def run(n, h, log, divisor)
    i = 0
    result = while i < n
      h[0] = h[0] + 1
      i += 1
      break finish(log, i, divisor) if i == 3
    end
    log << :finished
    [i, result]
  end
  log = []
  h = {0 => 0}
  3.times { p run(4, h, log, 2) }
  begin
    run(6, h, log, 0)
  rescue ZeroDivisionError => e
    p [h, log, e.backtrace_locations.map(&:base_label).first(3)]
  end
  p [run(2, h, log, 1), log, h]
RUBY

check("a value loop can return from the method or just break", <<~'RUBY', calls: 4, early_exits: 1, break_exits: 2)
  def step(n)
    i = 0
    value = while i < n
      i += 1
      return [:return, i] if i == 2 && n == 4
      break [:break, i] if i == 3
    end
    [value, i]
  end
  [1, 3, 0, 4, 5, 3].each { |n| p step(n) }
RUBY

check("Ruby truth, comparison booleans and symbol literals", <<~'RUBY', calls: 5, boxed_locals: 3)
  def select(n, gate)
    state = nil
    flag = false
    mark = :empty
    i = 0
    while i < n
      flag = i < 2
      state = gate ? flag : nil
      mark = state ? :yes : :no
      i += 1
    end
    [flag, state, mark]
  end
  [true, false, 0, nil, false, [], :truth].each_with_index { |v, i| p select(i % 4, v) }
RUBY

check("opaque inputs can change type and retain identity", <<~'RUBY', calls: 9, boxed_locals: 1, indexes: 0)
  def choose(n, item, prior)
    i = 0
    while i < n
      prior = item if i == 1
      i += 1
    end
    prior
  end
  obj = Object.new
  [1, 2, 0, false, nil, :sym, "str", [obj], {obj => 3}, obj, 2**70].each do |v|
    p [choose(3, v, :old).equal?(v), v.class]
  end
RUBY

check("boxed joins preserve floats, integers, true and nil", <<~'RUBY', calls: 6, boxed_locals: 2)
  def choose(n)
    x = nil
    seen = nil
    i = 0
    while i < n
      x = i < 2 ? i : i * 1.25
      seen = x if i < 4
      x = true if i == 4
      i += 1
    end
    [x, seen]
  end
  [0, 1, 0, 1, 2, 3, 4, 5].each { |n| p choose(n) }
RUBY

check("staged arrays and hash indexes never escape through locals", <<~'RUBY', calls: 4, boxed_locals: 2, break_exits: 2)
  def update(a, h, n)
    i = 0
    result = while i < n
      a[0] = a[0] + 1
      h[0] = h[0] + 2
      copy = a
      table = h
      i += 1
      break [copy, table] if i == 2
    end
    [result, copy.equal?(a), table.equal?(h), copy, table]
  end
  [3, 3, 1, 2, 0, 4].each { |n| p update([0], {0 => 0}, n) }
RUBY

check("copy-only aliases do not conflict with a collection writer", <<~'RUBY', calls: 3, boxed_locals: 2)
  def mutate(other, table, a, h)
    i = 0
    while i < 3
      saved = other
      copy = table
      a[0] = a[0] + 1
      h[0] = h[0] + i
      i += 1
    end
    [saved.equal?(a), copy.equal?(h), saved, copy, a, h]
  end
  a = [0]
  h = {0 => 0}
  3.times { p mutate(a, h, a, h) }
  p mutate("text", nil, a, h)
  p mutate(a, h, a, h)
RUBY

check("self and receiver field aliases survive native updates", <<~'RUBY', calls: 3, boxed_locals: 2)
  class Step
    def initialize(peer)
      @peer = peer
    end
    def inc(i)
      i + 1
    end
    def run(n)
      i = 0
      while i < n
        left = self
        right = @peer
        i = right.inc(i)
      end
      [left.equal?(self), right.equal?(@peer), i]
    end
  end
  [1, 3, 0, 2, 5].each { |n| p Step.new(Step.new(nil)).run(n) }
RUBY

check("self can change truth value between native calls", <<~'RUBY', calls: 4, regions: 1)
  class Object
    def truth(n)
      i = 0
      total = 0
      while i < n
        total += 1 if self
        i += 1
      end
      total
    end
  end
  p [true.truth(1), false.truth(2), true.truth(3), nil.truth(4), false.truth(5), 0.truth(6)]
RUBY

check("a reused arithmetic temporary does not specialize a later copy", <<~'RUBY', calls: 6, boxed_locals: 1)
  def carry(a, payload)
    i = 0
    while i < 2
      a[0] = a[0] + 1
      saved = i < 1 ? i : payload
      i += 1
    end
    [saved.equal?(payload), a]
  end
  a = [0]
  [1, 2, 3, :sym, false, nil, a, {}].each { |v| p carry(a, v) }
RUBY

check("type requirements reach locals above register 48", <<~RUBY, calls: 2, boxed_locals: 1)
  def wide(n)
    #{50.times.map { |i| "v#{i} = #{i}" }.join("\n    ")}
    limit = [n][0]
    i = 0
    while i < limit
      flag = i < 2
      i += 1
    end
    [i, flag]
  end
  p [wide(1), wide(3), wide(0), wide(4)]
RUBY

check("a guard miss discards boxed locals and retries once", <<~'RUBY', calls: 2, misses: 1, restored: 1, boxed_locals: 2)
  def apply(log, h, d)
    last = :seed
    i = 0
    result = while i < 5
      h[0] = h[0] + 1
      last = i < 2 ? :low : :high
      x = 10 / (d - i)
      i += 1
      break log << [last, i] if i == 4
    end
    [last, log, result, x]
  end
  log = []
  h = {0 => 0}
  3.times { p apply(log, h, 5) }
  begin
    apply(log, h, 2)
  rescue ZeroDivisionError
    p [h, log]
  end
  p [apply(log, h, 6), h, log]
RUBY

check("a failed second region does not replay the first", <<~'RUBY', compiled: 2, calls: 5, misses: 1, regions: 2, restored: 1)
  def apply(h, d, log)
    i = 0
    while i < 2
      h[0] = h[0] + 10
      i += 1
    end
    log << h[0]
    j = 0
    while j < 3
      h[0] = h[0] + 1
      9 / (d - j)
      j += 1
    end
    [i, j, h[0]]
  end
  h = {0 => 0}
  log = []
  3.times { p apply(h, 4, log) }
  begin
    apply(h, 1, log)
  rescue ZeroDivisionError => e
    p [h, log, e.backtrace_locations.map(&:base_label).first(2)]
  end
  p [apply(h, 5, log), log]
RUBY

check("callback and pure arms compile independently", <<~'RUBY', compiled: 2, calls: 4, regions: 2, call_loops: 1, callbacks: 3)
  def process(n, emit)
    i = 0
    if emit
      a = []
      while i < n
        a << i
        i += 1
      end
    else
      while i < n
        i += 1
      end
    end
    [a, i]
  end
  [1, 2, 1, 8, 2, 6].each { |n| p process(n, n < 4) }
RUBY

check("a constructor and setup each run once on a region miss", <<~'RUBY', calls: 2, misses: 1, regions: 1)
  class Marker
    def initialize(log)
      log << :new
    end
  end
  def residue(log, d)
    marker = Marker.new(log)
    log << :before
    i = 0
    value = 31
    while i < 3
      value %= d - i
      i += 1
    end
    log << :after
    [marker.class, value, i]
  end
  log = []
  3.times { p residue(log, 7) }
  begin
    residue(log, 2)
  rescue ZeroDivisionError => e
    p e.backtrace_locations.map(&:base_label).first(2)
  end
  p [residue(log, 4), log]
RUBY

check("only stage arrays used inside a region", <<~'RUBY', calls: 3, regions: 1, indexed: 2)
  def update(log, data, n)
    log << :start
    i = 0
    while i < n
      data[i] = data[i] + 1
      i += 1
    end
    log << i
    [data, log]
  end
  a = [1, 2, 3]
  log = []
  5.times { |n| p update(log, a, n % 4) }
RUBY

check("a setup call can replace the region's inlined helper", <<~'RUBY', calls: 1, misses: 1, regions: 1, inlined: 1)
  class Scale
    def apply(i)
      i * 2
    end
    def prepare(n)
      if n == 4
        def self.apply(i)
          i * 3
        end
      end
    end
  end
  def drive(scale, n)
    scale.prepare(n)
    i = 0
    total = 0
    while i < n
      total += scale.apply(i)
      i += 1
    end
    [total, i]
  end
  s = Scale.new
  p [drive(s, 1), drive(s, 2), drive(s, 3), drive(s, 4)]
RUBY

check("numeric returns preserve infinities, NaN and signed zero", <<~'RUBY', calls: 6, misses: 1)
  def product(x, y)
    i = 0
    while i < 1
      x *= y
      i += 1
    end
    x
  end
  p [product(1.0, 2.0), product(2.0, 3.0), product(0.0, -1.0), product(-0.0, -1.0)]
  p [product(0.0, Float::INFINITY).nan?, product(-Float::INFINITY, 2.0).infinite?]
  p [product(Float::NAN, 1.0).nan?, product(2, 3.0), product(3.0, 2.0)]
RUBY

check("signed division and remainder", <<~'RUBY', calls: 47)
  def parts(n, d)
    i = 0
    total = 0
    while i <= 2
      total += (n / d) * 100 + (n % d) + n % 5
      i += 1
    end
    total
  end
  [-13, -8, -1, 0, 1, 8, 13].each do |n|
    [-7, -4, -1, 1, 2, 3, 7].each { |d| p parts(n, d) }
  end
RUBY

check("division by zero restarts in Ruby", <<~'RUBY', misses: 1)
  def divide(x)
    i = 1
    total = 0
    while i < 5
      total += 11 / (x - i)
      i += 1
    end
    total
  end
  p [divide(10), divide(11), divide(12)]
  begin
    divide(3)
  rescue ZeroDivisionError
    puts "zero"
  end
RUBY

check("integer promotion and changing argument type", <<~'RUBY', calls: 2, misses: 5)
  def grow(x, y)
    i = 0
    while i < 2
      x = x * y + 1
      i += 1
    end
    x
  end
  [2, 3, 4, 1 << 30, 1 << 35, 1 << 90, 0.5, -10].each { |x| p grow(x, 3) }
  p grow(1 << 25, 1 << 20)
RUBY

check("overflow after a partial loop", <<~'RUBY', misses: 2)
  def add(n, delta)
    i = 0
    while i < 5
      n += delta
      i += 1
    end
    n
  end
  p [add(2, 3), add(4, -1), add(10, 0), add((1 << 47) - 2, 1), add(-(1 << 47), -1)]
RUBY

check("mixed Float arithmetic, special values and nested loops", <<~'RUBY', calls: 6)
  def scale(n, x)
    i = 0
    while i < n
      j = 0
      while j < 3 && x * x <= 100.0
        x = (x + i) / 2.0
        j += 1
      end
      i += 1
    end
    x
  end
  [0.25, 1.0, 2.0, -0.5, 10.5, Float::INFINITY, Float::NAN].each { |x| p scale(3, x) }
  p 1.0 / scale(0, -0.0)
RUBY

check("ordered Float comparisons including NaN", <<~'RUBY', calls: 6)
  def compare(x, y)
    mask = 0
    i = 0
    while i < 1
      mask += 1 if x < y
      mask += 2 if x <= y
      mask += 4 if x == y
      mask += 8 if x != y
      mask += 16 if x >= y
      mask += 32 if x > y
      i += 1
    end
    mask
  end
  [1.0, -1.0, -0.0, 0.0, 2.0, Float::NAN, Float::INFINITY, -Float::INFINITY].each do |v|
    p compare(v, 0.0)
  end
RUBY

check("branch joins, next and early return", <<~'RUBY', calls: 3)
  def branch(n)
    i = 0
    s = 0
    while i < n
      i += 1
      next if i % 2 == 0
      return s if i > 30
      s += i
    end
    s
  end
  [1, 2, 0, 29, 50].each { |n| p branch(n) }
RUBY

check("append through a callback", <<~'RUBY', calls: 3, call_loops: 1, callbacks: 9)
  def write(a)
    i = 0
    while i < 3
      a << i
      i += 1
    end
    i
  end
  a = []
  5.times { write(a) }
  p a
RUBY

check("a zero-trip loop preserves an initially nil local", <<~'RUBY', calls: 2, regions: 1, boxed_locals: 1)
  def conditional(n)
    i = 0
    while i < n
      result = i
      i += 1
    end
    result
  end
  p [conditional(1), conditional(1), conditional(1), conditional(0)]
RUBY

check("operator invalidation", <<~'RUBY', misses: 1)
  def product(x)
    i = 0
    while i < 3
      x *= 2
      i += 1
    end
    x
  end
  p [product(1), product(2), product(3)]
  class Integer
    def *(rhs)
      77
    end
  end
  p product(4)
RUBY

check("native loop budget restarts one call in the VM", <<~'RUBY', calls: 2, misses: 1)
  def count(n)
    i = 0
    while i < n
      i += 1
    end
    i
  end
  p [count(0), count(1), count(2), count((1 << 24) + 1), count(3)]
RUBY

check("step-limited execution", <<~'RUBY', compiled: 0, calls: 0, steps: 5000)
  def countdown(n)
    while n > 0
      n -= 1
    end
    n
  end
  p [countdown(1), countdown(2), countdown(3)]
RUBY

check("reopened Float and mixed signatures", <<~'RUBY', calls: 2, misses: 2)
  def series(x, count)
    i = 0
    while i < count
      x += 1.5
      i += 1
    end
    x
  end
  p [series(1.0, 2), series(2.0, 3), series(4.0, 3), series(1, 3), series(1.0, 1)]
  class Float
    def +(other)
      12.5
    end
  end
  p series(2.0, 4)
RUBY

check("tracing after compilation", <<~'RUBY', calls: 2)
  def hot(n)
    i = 0
    while i < n
      i += 1
    end
    i
  end
  p [hot(4), hot(5), hot(6)]
  events = []
  trace = TracePoint.new(:call, :return) { |e| events << e.event if e.method_id == :hot }
  trace.enable { hot(7) }
  p events
  p hot(8)
RUBY

check("loop-carried type change", <<~'RUBY', compiled: 0, calls: 0, rejected: 1)
  def change(n)
    i = 0
    x = 1
    while i < n
      x = x / 2.0
      i += 1
    end
    x
  end
  p [change(0), change(1), change(2), change(5), change(0)]
RUBY

check("integer equality, until and an initially false condition", <<~'RUBY', calls: 4)
  def until_equal(n)
    i = 0
    s = 0
    until i == n
      i += 1
      if i != 2
        s -= i
      end
    end
    s
  end
  p [until_equal(1), until_equal(2), until_equal(3), until_equal(0), until_equal(5), until_equal(700)]
RUBY

check("array length, slices, empty and negative index", <<~'RUBY', calls: 4, indexed: 1, counted: 1)
  def reverse_sum(a)
    i = 0
    total = 0
    while i < a.length
      total += a[-i - 1]
      i += 1
    end
    total
  end
  [[0], [1], [2, -3, 7], [], [9, 2, 3, 6][1, 2], [4, -2]].each { |a| p reverse_sum(a) }
RUBY

check("guard actual array elements and bounds", <<~'RUBY', calls: 2, misses: 5, indexed: 1)
  def read(a, j)
    i = 0
    v = 0
    while i < 1
      v = a[j]
      i += 1
    end
    v
  end
  a = [1, 2, 3]
  [0, 1, 2, -3, -4, 3].each { |j| p read(a, j) }
  [0.25, nil, 1 << 70].each do |v|
    a[1] = v
    p read(a, 1)
  end
RUBY

check("floating-point array reads and type changes", <<~'RUBY', calls: 4, misses: 1, indexed: 1)
  def dot(a)
    i = 0
    v = 0.0
    while i < a.size
      v += i * a[i]
      i += 1
    end
    v
  end
  [[1.0], [2.0], [1.0, -2.5], [0.5, 7], [1.0, Float::INFINITY], [Float::NAN], []].each { |a| p dot(a) }
RUBY

check("array class, singleton and builtin invalidation", <<~'RUBY', calls: 2, misses: 3, indexed: 1)
  def first(a)
    i = 0
    while i < 1
      i += 1
    end
    a[0]
  end
  class Seq < Array
    def [](i)
      88
    end
  end
  a = [2]
  p [first(a), first(a), first(a), first(Seq.new(1, 5))]
  def a.[](i)
    42
  end
  p [first(a), first([7])]
  class Array
    def [](i)
      19
    end
  end
  p first([8])
RUBY

check("array writes, bounds, aliasing, frozen and overflow", <<~'RUBY', calls: 2, misses: 4, indexed: 2)
  def update(a, b, n)
    i = 0
    while i < n
      a[i] = b[i] + 1
      i += 1
    end
    i
  end
  a = [0, 0]
  b = [2, 3]
  3.times { p update(a, b, 2) }
  p a
  p update(a, a, 2)
  p a
  p update(a, [3, 5, 10], 3)
  p a
  p update(a, [6, (1 << 47) - 1], 2)
  p a
  p update([1], [10], 1)
  begin
    update(b.freeze, [3, 4], 1)
  rescue FrozenError
    puts "frozen"
  end
RUBY

check("a failed writer restarts exactly once", <<~'RUBY', calls: 2, misses: 1, indexed: 2)
  def bump(a, n)
    i = 0
    while i < n
      a[i] = a[i] + 1
      i += 1
    end
    i
  end
  a = [2, 4, 6]
  3.times { bump(a, 3) }
  begin
    bump(a, 4)
  rescue NoMethodError
    p a
  end
  p bump(a, 2)
  p a
RUBY

check("floating-point writeback and negative indices", <<~'RUBY', calls: 3, indexed: 2)
  def shift(a)
    i = 0
    while i < a.size
      a[-i - 1] = a[-i - 1] * 0.5
      i += 1
    end
    i
  end
  a = [1.5, 2.5, -3.5]
  5.times { shift(a) }
  p a
RUBY

check("inline helper argument isolation and replacement", <<~'RUBY', calls: 2, misses: 1, inlined: 1)
  def combine(x, y)
    x += 1
    x * y
  end
  def score(n)
    i = 0
    s = 0
    while i < n
      s += combine(i, 3)
      i += 1
    end
    s
  end
  p [score(0), score(1), score(10), score(20)]
  def combine(x, y)
    x + y
  end
  p score(7)
RUBY

check("explicit self dispatch and inherited call site", <<~'RUBY', calls: 2, misses: 1, inlined: 1)
  class Base
    def scale(x)
      x * 2.0
    end
    def total(n)
      i = 0
      s = 0.0
      while i < n
        s += self.scale(i)
        i += 1
      end
      s
    end
  end
  class Child < Base
    def scale(x)
      x + 10.0
    end
  end
  b = Base.new
  p [b.total(1), b.total(2), b.total(5), Child.new.total(5), b.total(3)]
RUBY

check("inlined array helper and changed operator", <<~'RUBY', calls: 2, misses: 1, inlined: 1, indexed: 1)
  def at(a, i)
    a[i] * 2
  end
  def loop_sum(a)
    total = 0
    i = 0
    while i < a.size
      total += at(a, i)
      i += 1
    end
    total
  end
  4.times { p loop_sum([1, 2, 3]) }
  class Integer
    def *(x)
      11
    end
  end
  p loop_sum([1, 2, 3])
RUBY

check("inline a helper with a numeric field write", <<~'RUBY', calls: 2, inlined: 1, fields: 1)
  def note(i)
    @value = i
  end
  def record(n)
    i = 0
    while i < n
      note(i)
      i += 1
    end
    i
  end
  [1, 3, 4, 2].each { |i| record(i); p @value }
RUBY

check("signed division sharing and changing sign", <<~'RUBY', calls: 3)
  def pairs(n, d)
    total = 0
    i = -n
    while i < n
      total += i / d + i % d
      i += 1
    end
    total
  end
  [3, -3, 7, -7, 11].each { |d| p pairs(20, d) }
RUBY

check("exit range check for large reduction", <<~'RUBY', calls: 2, misses: 1, counted: 1)
  def add(seed, n)
    i = 0
    while i <= n
      seed += i
      i += 2
    end
    seed
  end
  p [add(1, 1), add(1, 3), add(2, 9), add((1 << 47) - 2, 11), add(-7, -5)]
RUBY

check("a changing limit keeps its per-iteration checks", <<~'RUBY', calls: 2, counted: 0)
  def towards(n)
    i = -5
    s = 0
    while i < n
      s += i
      n -= 1
      i += 3
    end
    s
  end
  p [towards(0), towards(10), towards(100), towards(-15)]
RUBY

check("access after increment still checks the upper bound", <<~'RUBY', calls: 1, misses: 2, indexed: 1, counted: 1)
  def after(a)
    i = 0
    v = 0
    while i < a.length
      i += 1
      v = a[i]
    end
    v
  end
  p [after([1]), after([2]), after([2, 3]), after([]), after([9])]
RUBY

check("array writer invalidation", <<~'RUBY', calls: 1, misses: 1, indexed: 1)
  def fill(a)
    i = 0
    while i < a.size
      a[i] = i
      i += 1
    end
    i
  end
  3.times { fill([3, 4]) }
  class Array
    def []=(i, value)
      42
    end
  end
  a = [99, 88]
  p fill(a)
  p a
RUBY

check("call a helper with observable side effects", <<~'RUBY', calls: 2, call_loops: 1, callbacks: 6)
  $log = []
  def note(i)
    $log << i
  end
  def record(n)
    i = 0
    while i < n
      note(i)
      i += 1
    end
    i
  end
  4.times { record(3) }
  p $log
RUBY

check("numeric fields across instances, changing type and frozen receiver", <<~'RUBY', calls: 2, misses: 2, fields: 2)
  class Meter
    attr_reader :value
    def initialize(step)
      @step = step
      @value = 1.0
    end
    def advance(n)
      i = 0
      while i < n
        @value += @step
        i += 1
      end
      @value
    end
  end
  a = Meter.new(1.5)
  3.times { p a.advance(2) }
  b = Meter.new(-0.25)
  p [b.advance(4), a.value, b.value, Meter.new(3).advance(2)]
  b.freeze
  begin
    b.advance(3)
  rescue FrozenError
    p b.value
  end
RUBY

check("accessor write, alias and overflow", <<~'RUBY', calls: 2, misses: 2, fields: 2, inlined: 4)
  class Box
    attr_accessor :x
    def initialize(x)
      @x = x
    end
  end
  def bump(a, b)
    i = 0
    while i < 4
      a.x = a.x + b.x
      i += 1
    end
    a.x
  end
  a, b = Box.new(1), Box.new(2)
  4.times { p [bump(a, b), a.x] }
  p [bump(a, a), a.x]
  a.x = (1 << 47) - 5
  p [bump(a, b), a.x]
RUBY

check("nested receiver, inherited target, singleton and redefinition", <<~'RUBY', calls: 2, misses: 3, fields: 2, inlined: 2)
  class Scale
    def initialize(factor)
      @factor = factor
    end
    def score(i)
      i * @factor
    end
  end
  class Other < Scale
    def score(i)
      i + 77
    end
  end
  class Child < Scale
  end
  class Wrapper
    def initialize(policy)
      @policy = policy
    end
    def call(i)
      @policy.score(i)
    end
  end
  def run(obj)
    i = 0
    s = 0
    while i < 5
      s += obj.call(i)
      i += 1
    end
    s
  end
  a = Scale.new(2)
  3.times { p run(Wrapper.new(a)) }
  p run(Wrapper.new(Child.new(7)))
  p run(Wrapper.new(Other.new(3)))
  def a.score(i)
    i - 2
  end
  p run(Wrapper.new(a))
  class Scale
    def score(i)
      -i
    end
  end
  p run(Wrapper.new(Scale.new(4)))
RUBY

check("cached helper on new instances, singleton and prepend", <<~'RUBY', calls: 4, misses: 2, inlined: 1)
  class Scale
    def initialize(factor)
      @factor = factor
    end
    def apply(x)
      @factor * x
    end
  end
  def run(scale)
    i = 0
    total = 0
    while i < 3
      total += scale.apply(i)
      i += 1
    end
    total
  end
  a = Scale.new(2)
  b = Scale.new(3)
  3.times { p run(a) }
  p run(b)
  def a.apply(x)
    10
  end
  p [run(b), run(a), run(b)]
  module Offset
    def apply(x)
      17
    end
  end
  Scale.prepend(Offset)
  p run(b)
RUBY

check("constructor is not replayed after a late side exit", <<~'RUBY', calls: 2, misses: 1, fields: 1, inlined: 1)
  $count = 0
  class Box
    attr_reader :x
    def initialize
      $count += 1
      $last = self
      @x = 0
    end
    def bump(i)
      @x += i
    end
  end
  def work(d)
    b = Box.new
    i = 0
    while i < 4
      b.bump(12 / (d - i))
      i += 1
    end
    i
  end
  4.times { p [work(5), $count, $last.x] }
  begin
    work(2)
  rescue ZeroDivisionError
    p [$count, $last.x]
  end
RUBY

check("dispatch to a receiver that changes at a join", <<~'RUBY', calls: 2, leaf_sends: 1, leaf_targets: 2, callbacks: 0)
  class Plus
    def f(i)
      i + 1
    end
  end
  class Minus
    def f(i)
      i - 1
    end
  end
  def work(a, b)
    i = 0
    s = 0
    while i < 6
      x = i < 2 ? a : b
      s += x.f(i)
      i += 1
    end
    s
  end
  4.times { p work(Plus.new, Minus.new) }
RUBY

check("hash collisions, negative keys, insertion order and defaults", <<~'RUBY', calls: 3, hashed: 4)
  def count(h, base)
    i = 0
    while i < 12
      k = base + (i % 4) * 4096
      h[k] = h[k] + i
      i += 1
    end
    h.size + h[base]
  end
  [0, 1, -3, 9, 0].each do |default|
    h = Hash.new(default)
    h[4095] = -5
    p [count(h, -1), h.to_a, h.default]
  end
RUBY

check("hash miss, value type, default proc, identity, singleton and subclass", <<~'RUBY', calls: 2, misses: 8, hashed: 1)
  def sum(h)
    i = 0
    s = 0
    while i < 2
      s += h[i]
      i += 1
    end
    s
  end
  3.times { p sum({0 => 1, 1 => 2}.freeze) }
  p sum(Hash.new(-7))
  begin
    sum({0 => 2})
  rescue TypeError
    puts "missing"
  end
  p sum({0 => 1.0, 1 => 3})
  p sum({0 => 1 << 80, 1 => 1})
  p sum({0 => 4, 1 => 5, :key => 7})
  p sum(Hash.new { |h, k| k + 8 })
  p sum(Hash.new(7).compare_by_identity)
  h = {}
  def h.[](key)
    42
  end
  p sum(h)
  class Table < Hash
    def [](key)
      key * 2
    end
  end
  p sum(Table.new)
RUBY

check("hash mutation, array and field writes restart together", <<~'RUBY', calls: 2, misses: 1, indexed: 2, hashed: 2, fields: 1)
  class Work
    attr_reader :x
    def initialize
      @x = 0
    end
    def run(h, a, divisor)
      i = 0
      while i < 3
        @x += 1
        h[i] = h[i] + @x
        a[i] = a[i] + 10 / (divisor - i)
        i += 1
      end
      @x
    end
  end
  w = Work.new
  h = Hash.new(2)
  a = [3, 4, 5]
  4.times { p [w.run(h, a, 5), h.to_a, a] }
  begin
    w.run(h, a, 2)
  rescue ZeroDivisionError
    p [w.x, h.to_a, a]
  end
RUBY

check("hash write alias, frozen and iteration", <<~'RUBY', misses: 3, hashed: 4)
  def add(a, b)
    i = 0
    while i < 3
      a[i] = a[i] + b[0]
      i += 1
    end
    a[0]
  end
  a, b = Hash.new(2), Hash.new(3)
  3.times { p add(a, b) }
  p [add(a, a), a.to_a]
  h = Hash.new(0)
  h[0] = 1
  begin
    h.each { add(h, b) }
  rescue RuntimeError
    p h.to_a
  end
  begin
    add(a.freeze, b)
  rescue FrozenError
    p a.to_a
  end
RUBY

check("hash growth changes loop limit", <<~'RUBY', calls: 2, counted: 0, hashed: 3)
  def fill(h)
    i = 0
    while i < h.length
      h[(i + 1) % 9] = i
      i += 1
    end
    h.size + i
  end
  4.times do
    h = {0 => 1}
    p [fill(h), h.to_a]
  end
RUBY

check("hash capacity and probe limit restart without partial writes", <<~'RUBY', calls: 3, misses: 3, hashed: 3, reused: 1)
  def fill(h, n, stride)
    i = 0
    while i < n
      k = i * stride
      h[k] = h[k] + 1
      i += 1
    end
    h.size
  end
  3.times { p fill(Hash.new(0), 4, 1) }
  a = Hash.new(0)
  b = Hash.new(0)
  p [fill(a, 2048, 1), fill(a, 2049, 1), fill(a, 2, 1), a[0], a[2048]]
  p [fill(b, 17, 4096), fill(b, 1, 4096), b[0], b[65536]]
RUBY

check("hash method invalidation", <<~'RUBY', misses: 1, hashed: 1)
  def total(h)
    i = 0
    s = 0
    while i < 3
      s += h[i]
      i += 1
    end
    s
  end
  3.times { p total(Hash.new(1)) }
  class Hash
    def [](key)
      11
    end
  end
  p total(Hash.new(1))
RUBY

check("initial write on a fresh receiver and class instance variable", <<~'RUBY', calls: 2, fields: 2, inlined: 1)
  class Rate
    @scale = 3
    def self.score(i)
      @scale * i
    end
  end
  class Fold
    attr_reader :sum
    def run(rate, n)
      @sum = 0
      i = 0
      while i < n
        @sum += rate.score(i)
        i += 1
      end
      @sum
    end
  end
  [2, 5, 7, 0].each do |n|
    obj = Fold.new
    p [obj.run(Rate, n), obj.sum]
  end
RUBY

check("do not create an uninitialized field on a skipped path", <<~'RUBY', calls: 1, misses: 1, fields: 1)
  class Box
    def run(n)
      i = 0
      while i < n
        @value = i
        i += 1
      end
      i
    end
  end
  obj = Box.new
  3.times { p obj.run(3) }
  b = Box.new
  p [b.run(0), b.instance_variables]
RUBY

check("accessor visibility is checked at entry", <<~'RUBY', calls: 1, misses: 1, fields: 1, inlined: 1)
  class Key
    attr_reader :x
    def initialize
      @x = 7
    end
  end
  def sum(k)
    i = 0
    s = 0
    while i < 3
      s += k.x
      i += 1
    end
    s
  end
  k = Key.new
  3.times { p sum(k) }
  class Key
    private :x
  end
  begin
    sum(k)
  rescue NoMethodError
    puts "private"
  end
RUBY

check("short and long hash writers both run natively", <<~'RUBY', calls: 3, hashed: 3, reused: 1)
  def update(h, n)
    i = 0
    while i < n
      k = i & 255
      h[k] = h[k] + 1
      i += 1
    end
    h[0]
  end
  h = {}
  256.times { |k| h[k] = 0 }
  [1, 1, 512, 2, 512].each { |n| p [update(h, n), h[1], h[255]] }
RUBY

check("hash index survives external value updates and tracks structural changes", <<~'RUBY', calls: 9, hashed: 2, indexes: 6)
  def read(h)
    i = 0
    total = 0
    while i < 3
      total += h[i]
      i += 1
    end
    total + h.size
  end
  h = Hash.new(-1)
  h[2] = 20
  h[0] = 10
  3.times { p read(h) }
  h[0] = -100
  p read(h)
  h.default = 7
  p read(h)
  h[1] = 11
  p read(h)
  h.delete(2)
  p read(h)
  h.rehash
  p read(h)
  h.clear
  h[1] = -6
  p read(h)
  h.replace({0 => 3, 1 => 1, 2 => 2})
  p read(h)
  p read(h.freeze)
RUBY

check("hash rollback restores each distinct pair once before a Ruby exception", <<~'RUBY', calls: 2, misses: 1, indexes: 1, restored: 2)
  def touch(h, n, d)
    i = 0
    total = 0
    while i < n
      k = i & 1
      h[k] = h[k] - i
      total += 15 / (d - i)
      i += 1
    end
    total
  end
  h = {1 => -2, 0 => 10}
  3.times { p touch(h, 10, 11) }
  begin
    touch(h, 11, 8)
  rescue ZeroDivisionError
    p h.to_a
  end
  p [touch(h, 7, 9), h.to_a]
RUBY

check("hash rollback discards insertions and restores multiple owners", <<~'RUBY', calls: 2, misses: 1, restored: 2)
  def bump(a, b, key, d)
    i = 0
    s = 0
    while i < 3
      a[0] = a[0] + 1
      a[key] = a[key] + 2
      b[9] = b[9] + 3
      s += 12 / (d - i)
      i += 1
    end
    s
  end
  a = Hash.new(0)
  a[0] = 9
  b = {9 => -4}
  3.times { p bump(a, b, 0, 4) }
  begin
    bump(a, b, -1, 1)
  rescue ZeroDivisionError
    p [a.to_a, b.to_a]
  end
  p [bump(a, b, 11, 9), a.to_a, b.to_a]
RUBY

check("hash dense negative origin, reordering, type change and overflow", <<~'RUBY', calls: 3, misses: 3, restored: 4)
  def step(h)
    i = -12
    while i < -8
      h[i] = h[i] + 1
      i += 1
    end
    h[-10]
  end
  h = {}
  32.times { |i| h[i - 12] = -i }
  3.times { p step(h) }
  h[-10] = 3.5
  p [step(h), h.values]
  h[-10] = (1 << 47) - 1
  p [step(h), h.values]
  h[-10] = -5
  p step(h)
  h[-12] = h.delete(-12)
  p [step(h), h.keys]
  h.replace({}.merge(h.sort.to_h))
  p [step(h), h.values]
RUBY

check("hash lookup reuse stops on key, receiver and control flow changes", <<~'RUBY', calls: 2, reused: 0)
  def update(a, b, flag)
    i = 0
    while i < 4
      k = i
      x = a[k]
      k += 1
      a[k] = x + 7
      b[k] = a[k] + 2
      t = b[k]
      t += 1 if i < flag
      b[k] = t
      i += 1
    end
    a[4] + b[4]
  end
  a, b = Hash.new(1), Hash.new(2)
  4.times { |i| p [update(a, b, i), a.to_a, b.to_a] }
RUBY

check("hash lookup reuse cannot cross insertion into a colliding bucket", <<~'RUBY', calls: 2, reused: 0)
  def store(h, key)
    i = 0
    while i < 2
      old = h[key]
      h[key + 4096] = i
      h[key] = old + i
      i += 1
    end
    h.size
  end
  4.times do
    h = Hash.new(9)
    h[-1] = -1
    p [store(h, 31), h.to_a]
  end
RUBY

check("hash read index upgrades to a journal and handles more than 2048 keys", <<~'RUBY', compiled: 2, calls: 5, indexes: 2)
  def scan(h)
    i = 0
    s = 0
    while i < 64
      s += h[i]
      i += 1
    end
    s
  end
  def inc(h)
    i = 0
    while i < 64
      h[i] = h[i] + 1
      i += 1
    end
    h[0]
  end
  h = {}
  8192.times { |k| h[k] = k - 13 }
  4.times { p scan(h) }
  4.times { p inc(h) }
  p [scan(h), h.size, h[8191]]
RUBY

check("hash range index handles holes, changed origins and missing writes", <<~'RUBY', calls: 2, misses: 2, restored: 2)
  def inc(h, start, step)
    i = 0
    while i < 4
      k = start + i * step
      h[k] = h[k] + 1
      i += 1
    end
    h[start]
  end
  h = Hash.new(9)
  24.times { |i| h[i * 3 - 37] = i }
  3.times { p inc(h, -37, 3) }
  p [inc(h, -37, 1), h.to_a]
  h.clear
  24.times { |i| h[64 - i * 2] = i }
  p [inc(h, 64, -2), h.to_a]
  p [inc(h, 64, 3), h.to_a]
RUBY

check("hash probe chains preserve colliding keys across deletion and insertion", <<~'RUBY', calls: 3, indexes: 2, reused: 1)
  def bump(h, n)
    i = 0
    while i < n
      k = i * 4096 - 1
      h[k] = h[k] + 1
      i += 1
    end
    h[-1]
  end
  h = Hash.new(3)
  16.times { |i| h[i * 4096 - 1] = i }
  3.times { p bump(h, 16) }
  p bump(h, 1)
  h.delete(4095)
  p [bump(h, 2), h.to_a]
RUBY

check("hash changing index layouts on a shared reader", <<~'RUBY', calls: 2, misses: 1)
  def sum(a, b)
    i = 0
    x = 0
    while i < 3
      x += a[i] + b[i]
      i += 1
    end
    x
  end
  a = {}
  b = {}
  20.times { |i| a[i] = i }
  20.times { |i| b[19 - i] = i * 3 }
  3.times { p sum(a, b) }
  p sum(a, a)
  p sum(a, b)
RUBY

check("hash single probe checks the key after a colliding replacement", <<~'RUBY', calls: 2, misses: 2, restored: 2, reused: 1)
  def bump(h, n)
    i = 0
    while i < n
      k = i * 4099 - 1
      h[k] = h[k] + 1
      i += 1
    end
    h[-1]
  end
  h = Hash.new(3)
  20.times { |i| h[i * 4099 - 1] = i }
  4.times { p bump(h, 20) }
  h.delete(4098)
  h[4098 + 64] = -100
  2.times { p [bump(h, 2), h.to_a] }
RUBY

check("fresh arrays, hashes and constructor results survive GC", <<~'RUBY', calls: 2, call_loops: 1)
  class Token
    attr_reader :id
    def initialize(id)
      @id = id
      GC.start if id == 1
    end
  end
  def allocate_items(n)
    i = 0
    items = []
    while i < n
      token = Token.new(i)
      key = "key"
      items << [token, {key => token}, key]
      i += 1
    end
    items
  end
  4.times do
    list = allocate_items(3)
    p list.map { |a, h, k| [a.id, a.equal?(h[k]), h.keys.first.frozen?] }
    p [list[0][1].equal?(list[1][1]), list[0][2].equal?(list[1][2])]
  end
RUBY

check("literal hashing follows evaluation of the pair operands", <<~'RUBY', calls: 2, call_loops: 1)
  class Key
    def hash
      $events << :hash
      17
    end
  end
  def pairs(n, a, b, events)
    i = 0
    while i < n
      h = {a => (events << i), b => (events << :value)}
      i += 1
    end
    h.size
  end
  $events = []
  4.times { p pairs(2, Key.new, Key.new, $events) }
  p $events
RUBY

check("a raised callback unwinds exactly once and the loop can run again", <<~'RUBY', calls: 1, call_loops: 1, callbacks: 5)
  def visit(i, bad)
    $events << i
    raise "stopped" if bad && i == 1
    i
  end
  def walk(n, bad)
    i = s = 0
    while i < n
      s += visit(i, bad)
      i += 1
    end
    s
  end
  $events = []
  walk(1, false)
  walk(2, false)
  begin
    walk(4, true)
  rescue => e
    p [e.message, e.backtrace_locations[0].base_label, e.backtrace_locations[1].base_label]
  end
  p [walk(3, false), $events]
RUBY

check("resume after a side effect on type change and overflow", <<~'RUBY', calls: 1, misses: 2, call_loops: 1, callbacks: 7)
  def step(i, x)
    $events << i
    i == 1 ? x : 1
  end
  def tally(n, x)
    i = s = 0
    while i < n
      s += step(i, x)
      i += 1
    end
    s
  end
  $events = []
  [1, 2, 0.25, 2**47-1, 5].each { |x| p tally(3, x) }
  p $events
RUBY

check("a callback may replace a method before the next iteration", <<~'RUBY', calls: 1, misses: 1, call_loops: 1)
  class Step
    def value(i)
      $events << i
      if $change && i == 1
        Step.class_eval { def value(i); $events << -i; 20; end }
      end
      10
    end
  end
  def collect_steps(obj)
    i = s = 0
    while i < 4
      s += obj.value(i)
      i += 1
    end
    s
  end
  $events = []
  $change = false
  2.times { collect_steps(Step.new) }
  $change = true
  p [collect_steps(Step.new), collect_steps(Step.new), $events]
RUBY

check("recursive callbacks have independent frames", <<~'RUBY', calls: 3, call_loops: 1, callbacks: 6)
  def recurse(depth)
    i = 0
    a = []
    while i < 2
      if depth > 0
        a << recurse(depth - 1)
      else
        a << i
      end
      i += 1
    end
    a
  end
  recurse(0)
  recurse(0)
  p recurse(1)
RUBY

check("break and return expressions see freshly allocated state", <<~'RUBY', calls: 3, callbacks: 0, allocations: 1, early_exits: 1, break_exits: 1)
  def choose(n, mode)
    i = 0
    value = while i < n
      entry = [i]
      return entry if mode == 1
      break entry if mode == 2
      i += 1
    end
    [value, entry]
  end
  [0, 1, 1, 2, 0].each { |m| p choose(2, m) }
RUBY

check("an inherited builtin can be made public inside a loop", <<~'RUBY', calls: 1, call_loops: 1)
  class Public
    public :Integer
  end
  def convert(obj, text)
    i = s = 0
    while i < 3
      s += obj.Integer(text)
      i += 1
    end
    s
  end
  3.times { p convert(Public.new, "5") }
  begin
    convert(Object.new, "5")
  rescue NoMethodError
    p :private
  end
RUBY

# Exercise the adaptive policy independently from the pinned path tests.
[[0, 80, 0, 0, 78], [1, 4, 0, 0, 2], [1, 40, 0, 0, 38], [1, 72, 0, 0, 70],
 [32, 10, 0, 0, 8], [128, 6, 0, 0, 4], [256, 4, 0, 0, 2]].each do |n, rounds, compiled, calls, delayed|
  check("adaptive #{rounds} calls of #{n} trips", <<~RUBY, threshold: nil, compiled:, calls:, delayed:)
    def sum(n)
      i = total = 0
      while i < n
        total += i
        i += 1
      end
      total
    end
    #{rounds}.times { p sum(#{n}) }
  RUBY
end

check("times notices a callee that warms up on call seventeen", <<~'RUBY', threshold: nil, delayed: 14, calls: 80, blocks: 1)
  def sum(n)
    i = s = 0
    while i < n
      s += i
      i += 1
    end
    s
  end
  total = 0
  96.times { total += sum(32) }
  p total
RUBY

check("work can arrive after many zero-trip invocations", <<~'RUBY', threshold: nil, delayed: 7)
  def countdown(n)
    until n == 0
      n -= 1
    end
    n
  end
  8.times { countdown(0) }
  p [countdown(512), countdown(2)]
RUBY

check("native arrays retain boxed elements, aliases and negative indices", <<~'RUBY', calls: 2, allocations: 2, array_reads: 4, callbacks: 0)
  def pack(n, value)
    i = 0
    while i < n
      a = [value, nil, false, i]
      b = a
      result = [b[0], b[-1], b[6], b.size]
      i += 1
    end
    [a, result]
  end
  token = Object.new
  4.times do
    a, b = pack(5, token)
    p [a[0].equal?(token), b[0].equal?(token), a[2], b[1..3]]
  end
RUBY

check("an empty literal can grow and escape", <<~'RUBY', calls: 1, allocations: 1)
  def build(n, results)
    i = 0
    while i < n
      a = []
      a << i
      results << a
      i += 1
    end
  end
  result = []
  3.times { build(3, result) }
  result[0] << :done
  p result
RUBY

check("array facts do not survive an intervening callback", <<~'RUBY', allocations: 1, array_reads: 0)
  def rewrite(array)
    array[0] = 99
  end
  def read(n)
    i = total = 0
    while i < n
      a = [i]
      rewrite(a)
      total += a[0]
      i += 1
    end
    total
  end
  3.times { p read(5) }
RUBY

check("array access is guarded against redefinition", <<~'RUBY', calls: 1, misses: 1, allocations: 1, array_reads: 1)
  def read(n)
    i = total = 0
    while i < n
      a = [i]
      total += a[0]
      i += 1
    end
    total
  end
  3.times { p read(5) }
  class Array
    def [](index)
      17
    end
  end
  p read(4)
RUBY

check("allocation tracing skips native array creation", <<~'RUBY', calls: 2, misses: 1, allocations: 1, callbacks: 0)
  require "objspace"
  def make_arrays(n)
    i = 0
    while i < n
      item = [i, i + 1]
      i += 1
    end
    item
  end
  3.times { make_arrays(8) }
  ObjectSpace.trace_object_allocations_start
  item = make_arrays(8)
  ObjectSpace.trace_object_allocations_stop
  p [ObjectSpace.allocation_sourceline(item), item, make_arrays(8)]
RUBY

check("a send can enable allocation tracing mid-loop", <<~'RUBY', calls: 2, misses: 1, allocations: 1, direct_sends: 9)
  require "objspace"
  def start_trace(i, start)
    ObjectSpace.trace_object_allocations_start if i == start
  end
  def pack_items(n, start)
    i = 0
    while i < n
      start_trace(i, start)
      item = [i, i + 1]
      i += 1
    end
    item
  end
  3.times { pack_items(4, -1) }
  item = pack_items(4, 2)
  ObjectSpace.trace_object_allocations_stop
  p [ObjectSpace.allocation_sourceline(item), item, pack_items(2, -1)]
RUBY

check("guard new, initialize and escapes", <<~'RUBY', calls: 2, misses: 2, callbacks: 0, native_new: 1)
  class Pair
    attr_reader :a, :b
    def initialize(a, b)
      @a = a
      @b = b
    end
  end
  def create(klass, x)
    i = 0
    while i < 2
      obj = klass.new(x, i)
      i += 1
    end
    obj
  end
  token = Object.new
  items = []
  4.times { items << create(Pair, token) }
  p [items[2].equal?(items[3]), items[2].a.equal?(token), items[3].b]
  class Pair
    def initialize(a, b)
      @a = a
      @b = b + 10
    end
  end
  p create(Pair, nil).b
  def Pair.new(a, b)
    [a, b]
  end
  p create(Pair, false)
RUBY

check("the VM selects the first allocator before specializing new", <<~'RUBY', threshold: 1, constructors: 3)
  class Item
    attr_reader :value
    def initialize(value)
      @value = value
    end
  end
  def last_item(klass)
    i = 0
    while i < 4
      item = klass.new(i)
      i += 1
    end
    item
  end
  p last_item(Item).value
RUBY

check("a callback can trigger global hooks and read the result", <<~'RUBY', calls: 2, direct_sends: 6)
  def write(value)
    $observed = value
    $observed
  end
  def count(n)
    i = total = 0
    while i < n
      total += write(i)
      i += 1
    end
    total
  end
  $events = []
  trace_var(:$observed) { |value| $events << value }
  4.times { p count(3) }
  untrace_var(:$observed)
  p $events
RUBY

check("two cached receivers and a singleton replacement", <<~'RUBY', calls: 2, direct_sends: 8)
  class Left
    def value(n)
      n
    end
  end
  class Right
    def value(n)
      -n
    end
  end
  def combine(a, b)
    i = total = 0
    while i < 4
      obj = (i & 1) == 0 ? a : b
      total += obj.value(i)
      i += 1
    end
    total
  end
  a, b = Left.new, Right.new
  3.times { p combine(a, b) }
  def a.value(n)
    n + 10
  end
  p combine(a, b)
RUBY

check("native object, two readers and a live escape across GC", <<~'RUBY', calls: 3, native_new: 1, native_readers: 2, callbacks: 0)
  class Node
    attr_reader :a, :b
    def initialize(a, b)
      @b = b
      @a = a
    end
  end
  def create(n, item)
    i = total = 0
    while i < n
      value = Node.new(item, i)
      total += value.b
      ref = value.a
      i += 1
    end
    [value, total, ref]
  end
  token = Object.new
  saved = []
  5.times do
    node, total, ref = create(32, token)
    saved << node
    GC.start
    p [node.a.equal?(token), ref.equal?(token), node.b, total]
  end
  p saved.map(&:object_id).uniq.length
RUBY

check("native readers observe replacement and constant rebinding", <<~'RUBY', calls: 1, misses: 2, native_new: 1, native_readers: 1, scalar: 1)
  class A
    attr_reader :n
    def initialize(n)
      @n = n
    end
  end
  class B
    def initialize(n)
      @n = n
    end
    def n
      100
    end
  end
  Target = A
  def read(n)
    i = total = 0
    while i < n
      total += Target.new(i).n
      i += 1
    end
    total
  end
  3.times { p read(4) }
  Object.send(:remove_const, :Target)
  Target = B
  p read(4)
  Object.send(:remove_const, :Target)
  Target = A
  class A
    def n
      @n + 7
    end
  end
  p read(4)
RUBY

check("receiver guard resumes at new after a class switch", <<~'RUBY', calls: 2, misses: 1, native_new: 1, callbacks: 0)
  class First
    attr_reader :id
    def initialize(id)
      @id = id
    end
  end
  class Second
    def self.new(i)
      $log << i
      First.new(i * 3)
    end
  end
  def construct(k)
    i = 0
    while i < 4
      last = k.new(i)
      i += 1
    end
    last.id
  end
  $log = []
  p [construct(First), construct(First), construct(First), construct(Second), construct(First), $log]
RUBY

check("fresh string append, identity, UTF-8 and byte lengths", <<~'RUBY', calls: 2, native_text: 4, callbacks: 0, memoized: 0)
  def letters(n)
    i = count = 0
    while i < n
      s = "é"
      ref = s
      s << "文"
      count += s.length + ref.bytesize
      i += 1
    end
    [s, ref, count]
  end
  values = []
  4.times do
    a, b, length = letters(5)
    values << a
    p [a, a.equal?(b), length]
  end
  values.last << "!"
  p values
RUBY

check("string append guard handles frozen and non-string operands", <<~'RUBY', calls: 2, misses: 2, native_text: 1, callbacks: 0)
  def write(s, piece)
    i = 0
    while i < 3
      s << piece
      i += 1
    end
    s
  end
  3.times { p write(+"", "ab") }
  p write(+"x", 122)
  begin
    write("x".freeze, "z")
  rescue FrozenError
    p :frozen
  end
  p write(+"y", "z")
RUBY

check("string addition and queries leave the input intact", <<~'RUBY', calls: 2, native_text: 4, callbacks: 0, memoized: 4)
  def combine(x, y)
    i = total = 0
    while i < 4
      str = x + y
      total += str.size + str.bytesize unless str.empty?
      i += 1
    end
    [x, y, str, total]
  end
  3.times { p combine("foo", "ü") }
  p combine("", "")
RUBY

check("string conversion guards subclasses and singleton methods", <<~'RUBY', calls: 2, misses: 2, native_text: 1, callbacks: 0, memoized: 1)
  def parse(s)
    i = total = 0
    while i < 3
      total += s.to_i
      i += 1
    end
    total
  end
  3.times { p parse("-1_203ms") }
  class Number < String
    def to_i
      42
    end
  end
  p parse(Number.new("1"))
  item = +"12"
  def item.to_i
    55
  end
  p parse(item)
  p parse("12")
RUBY

check("string override invalidates a folded append", <<~'RUBY', calls: 1, misses: 1, native_text: 2, callbacks: 0)
  def build
    i = 0
    while i < 4
      s = "a"
      s << "b"
      i += 1
    end
    s
  end
  3.times { p build }
  class String
    def <<(arg)
      replace("overridden")
    end
  end
  p build
RUBY

check("callback density distinguishes hot and rare sends", <<~'RUBY', threshold: nil, calls: 2, rejected: 1, avoided: 1, callbacks: 4)
  def note(i)
    $count = $count + 1
    i
  end
  def dense(n)
    i = total = 0
    while i < n
      total += note(i)
      i += 1
    end
    total
  end
  def rare(n)
    i = total = 0
    while i < n
      total += note(i) if (i & 63) == 0
      i += 1
    end
    total
  end
  $count = 0
  6.times { p [dense(128), rare(128), $count] }
RUBY

check("string append respects encoding errors and self append", <<~'RUBY', calls: 2, misses: 1, callbacks: 0, batched: 1)
  def cat(s, t)
    i = 0
    while i < 2
      s << t
      i += 1
    end
    s
  end
  3.times { p cat(+"a", "b") }
  value = +"é"
  begin
    cat(value, "文".b)
  rescue Encoding::CompatibilityError
    p [value, value.encoding.name]
  end
  same = +"s"
  p cat(same, same)
RUBY

check("frozen literal append raises on the correct iteration", <<~'RUBY', calls: 1, misses: 1, callbacks: 0)
  # frozen_string_literal: true
  def rub(limit)
    i = 0
    while i < limit
      if i == 2
        s = "a"
        s << "b"
      end
      i += 1
    end
    s
  end
  3.times { p rub(1) }
  begin
    rub(4)
  rescue FrozenError => e
    p e.class
  end
RUBY

check("allocation tracing handles native constructors and strings", <<~'RUBY', calls: 2, misses: 1, native_new: 1, callbacks: 0)
  require "objspace"
  class Wrapper
    attr_reader :value
    def initialize(value)
      @value = value
    end
  end
  def wrap
    i = 0
    while i < 2
      s = "first"
      s << " last"
      item = Wrapper.new(s)
      i += 1
    end
    item
  end
  3.times { p wrap.value }
  ObjectSpace.trace_object_allocations_start
  item = wrap
  ObjectSpace.trace_object_allocations_stop
  p [item.value, ObjectSpace.allocation_sourceline(item.value), !!ObjectSpace.allocation_sourceline(item)]
  p wrap.value
RUBY

check("native creation remains correct during guest GC", <<~'RUBY', calls: 2, native_new: 1, callbacks: 0, scalar: 0)
  class Chain
    attr_reader :value, :prev
    def initialize(value, prev)
      @value = value
      @prev = prev
    end
  end
  def make_chain(k)
    node = nil
    i = 0
    while i < 5
      node = k.new(i, node)
      i += 1
    end
    node
  end
  3.times { p make_chain(Chain).value }
  GC.stress = true
  node = make_chain(Chain)
  GC.stress = false
  p [node.value, node.prev.value, node.prev.prev.value]
RUBY

check("constant-key hash literals materialize once on exit", <<~'RUBY', threshold: nil, calls: 3, literal_buffers: 1, callbacks: 0)
  def hashes(n)
    i = 0
    while i < n
      t = {0 => i}
      i += 1
    end
    t
  end
  5.times { p hashes(256) }
RUBY

check("dynamic hash literal density avoids code generation", <<~'RUBY', threshold: nil, compiled: 0, rejected: 1, calls: 0, avoided: 1)
  def hashes(n)
    i = 0
    while i < n
      t = {i => i}
      i += 1
    end
    t
  end
  5.times { p hashes(256) }
RUBY

check("resume after a callback rebinds a constant", <<~'RUBY', calls: 1, misses: 1, native_new: 1)
  class Box
    def initialize(n)
      @n = n
    end
    attr_reader :n
  end
  class Change
    def self.new(n)
      Box.new(-n)
    end
  end
  Chosen = Box
  def retarget(i, replace)
    $events << i
    if replace && i == 1
      Object.send(:remove_const, :Chosen)
      Object.const_set(:Chosen, Change)
    end
  end
  def read_boxes(replace)
    i = sum = 0
    while i < 4
      retarget(i, replace)
      sum += Chosen.new(i).n
      i += 1
    end
    sum
  end
  $events = []
  3.times { p read_boxes(false) }
  p [read_boxes(true), $events]
RUBY

check("enabling warnings after native string folding", <<~'RUBY', calls: 1, misses: 1, native_text: 2, callbacks: 0)
  def build
    i = 0
    while i < 3
      s = "a"
      s << "b"
      i += 1
    end
    s
  end
  $warnings = []
  def Warning.warn(msg, **kw)
    $warnings << 1
  end
  3.times { p build }
  $VERBOSE = false
  Warning[:deprecated] = true
  p [build, $warnings.size]
RUBY

check("materialize only the final value, including on overflow", <<~'RUBY', calls: 3, misses: 1, scalar: 1, native_readers: 2)
  class Item
    attr_reader :n, :other, :absent
    def initialize(i, obj)
      @n = obj
      @n = i
      @other = obj
    end
  end
  def make(n, total, obj)
    i = 0
    while i < n
      item = Item.new(i, obj)
      missing = item.absent
      total += item.n
      i += 1
    end
    [item, missing, total]
  end
  token = Object.new
  2.times { make(2, 0, token) }
  a, b = make(4, 0, token), make(4, 0, token)
  p [a[0].equal?(b[0]), a[0].other.equal?(token), b[0].n, b[1], b[2]]
  p make(0, 3, token)
  item, missing, sum = make(3, 2**47 - 3, token)
  p [item.n, missing, sum, item.other.equal?(token)]
RUBY

check("preserve earlier objects stored in another local", <<~'RUBY', calls: 2, scalar: 0)
  class Cell
    attr_reader :n
    def initialize(i)
      @n = i
    end
  end
  def store(n)
    i = 0
    while i < n
      cell = Cell.new(i)
      saved = cell if i == 1
      i += 1
    end
    [cell.n, saved.n, cell.equal?(saved)]
  end
  4.times { p store(5) }
RUBY

check("GC controls disable scalar replacement at entry", <<~'RUBY', calls: 2, misses: 1, scalar: 1)
  class Entry
    attr_reader :n
    def initialize(i)
      @n = i
    end
  end
  def last(n)
    i = 0
    while i < n
      item = Entry.new(i)
      i += 1
    end
    item.n
  end
  3.times { p last(4) }
  GC.disable
  p last(5)
  GC.enable
  p last(6)
RUBY

check("literal memoization is per invocation, including a skipped loop", <<~'RUBY', calls: 3, memoized: 2)
  def build(n)
    i = total = 0
    while i < n
      part = "é"
      part << "x"
      total += part.length
      i += 1
    end
    [part, total]
  end
  2.times { build(5) }
  a = build(5)
  a[0] << "!"
  b = build(3)
  p [a, b, build(0), a[0].equal?(b[0])]
RUBY

check("a saved join and a later join have separate identities", <<~'RUBY', calls: 2, memoized: 0)
  def build(n, x, y)
    i = 0
    while i < n
      str = x + y
      saved = str if i == 1
      i += 1
    end
    saved << "!"
    [saved, str, str.equal?(saved)]
  end
  4.times { p build(3, "a", "b") }
RUBY

check("flush batched appends exactly once on a guard exit", <<~'RUBY', calls: 2, misses: 1, batched: 1)
  def concat(n, text, chunk, x)
    i = 0
    while i < n
      text << chunk
      x += 1
      i += 1
    end
    [text, x, i]
  end
  3.times { p concat(6, +"", "é", 3) }
  p concat(7, +"base", "文", 2**47 - 4)
  p concat(0, "untouched".freeze, nil, 0)
RUBY

check("queries through an alias observe each append", <<~'RUBY', calls: 2, memoized: 0, keyed: 0, batched: 0)
  def concat(s, alias_s)
    i = t = 0
    while i < 5
      s << "a"
      t += alias_s.bytesize
      i += 1
    end
    [t, s]
  end
  3.times { p concat(+"", "b") }
  a = +"x"
  p concat(a, a)
RUBY

check("conversion does not reuse results across calls or skipped trips", <<~'RUBY', calls: 3, memoized: 1)
  def parse(n, s)
    i = sum = 0
    while i < n
      sum += s.to_i
      i += 1
    end
    sum
  end
  2.times { parse(4, "1") }
  s = +"12"
  p parse(4, s)
  s.replace("-7xyz")
  p [parse(4, s), parse(0, Object.new)]
RUBY

check("changing receivers use identity and recheck misses", <<~'RUBY', calls: 3, misses: 1, memoized: 0, keyed: 1)
  def rotate(n, a, b, c)
    i = sum = 0
    while i < n
      sum += a.to_i
      tmp = a
      a = b
      b = c
      c = tmp
      i += 1
    end
    [sum, a, b, c]
  end
  3.times { p rotate(7, "1", "-2", "13") }
  x = +"10"
  p rotate(8, x, "-2", x)
  x.replace("3")
  p rotate(8, x, "4", nil)
  p rotate(4, x, x, x)
RUBY

check("publish the last ordinary global and skip zero trips", <<~'RUBY', calls: 3, callbacks: 0, leaf_sends: 1)
  def keep(n)
    $seen = n * 2
    n + 1
  end
  def fold(n)
    i = total = 0
    while i < n
      total += keep(i)
      i += 1
    end
    [total, $seen]
  end
  3.times { p fold(5) }
  $seen = :untouched
  p fold(0)
  p fold(2)
RUBY

check("install a trace after compiling an ordinary global", <<~'RUBY', calls: 1, misses: 1, callbacks: 0, leaf_sends: 1)
  def remember(i)
    $last = i
    i + 1
  end
  def walk(n)
    i = sum = 0
    while i < n
      sum += remember(i)
      i += 1
    end
    sum
  end
  3.times { p walk(4) }
  $log = []
  trace_var(:$last) { |n| $log << n }
  p [walk(3), $last, $log]
  untrace_var(:$last)
RUBY

check("a global alias invalidates a compiled store", <<~'RUBY', calls: 1, misses: 1, leaf_sends: 1)
  def keep(i)
    $saved = i
    i + 2
  end
  def visit(n)
    i = s = 0
    while i < n
      s += keep(i)
      i += 1
    end
    s
  end
  3.times { p visit(6) }
  $other = 0
  alias $saved $other
  p [visit(4), $saved, $other]
RUBY

check("integer helper exits commit only completed calls", <<~'RUBY', calls: 1, misses: 2, leaf_sends: 1)
  def publish(n)
    $step = n
    n + 1
  end
  def inc(n, count)
    i = 0
    while i < count
      n = publish(n)
      i += 1
    end
    [n, $step]
  end
  3.times { p inc(1, 4) }
  p inc(2**47 - 3, 5)
  p inc(1.25, 2)
RUBY

check("guard both arithmetic targets and their singleton methods", <<~'RUBY', calls: 2, misses: 1, leaf_targets: 2, callbacks: 0)
  class Forward
    def step(n)
      n * 2 + 1
    end
  end
  class Backward
    def step(n)
      n - 3
    end
  end
  def combine(n, a, b)
    i = sum = 0
    while i < n
      x = i < 2 ? a : b
      sum += x.step(i)
      i += 1
    end
    sum
  end
  a = Forward.new
  b = Backward.new
  3.times { p combine(5, a, b) }
  p combine(4, Forward.new, Backward.new)
  def b.step(n)
    n + 100
  end
  p combine(5, a, b)
RUBY

check("field helpers guard singleton replacements across a branch", <<~'RUBY', calls: 1, misses: 1, callbacks: 0, fields: 2, leaf_sends: 1)
  class Change
    def initialize(step)
      @step = step
    end
    def apply(i)
      i + @step
    end
  end
  def mixed(a, b)
    i = s = 0
    while i < 4
      receiver = (i & 1) == 0 ? a : b
      s += receiver.apply(i)
      i += 1
    end
    s
  end
  a, b = Change.new(7), Change.new(-3)
  3.times { p mixed(a, b) }
  def a.apply(i)
    i * 2
  end
  p mixed(a, b)
RUBY

check("reread both inputs and guard a replaced nested reader", <<~'RUBY', calls: 2, misses: 1, fields: 2, callbacks: 0)
  class Offset
    attr_accessor :delta
    def apply(i)
      delta + i
    end
  end
  def total(a, b)
    i = sum = 0
    while i < 6
      obj = (i & 1) == 0 ? a : b
      sum += obj.apply(i)
      i += 1
    end
    sum
  end
  a = Offset.new
  b = Offset.new
  a.delta = 4
  b.delta = 11
  3.times { p total(a, b) }
  a.delta = 15
  p total(b, a)
  def b.delta
    55
  end
  p total(a, b)
RUBY

check("generated readers reject a missing or noninteger field", <<~'RUBY', calls: 2, misses: 2, fields: 2, callbacks: 0)
  class Pair
    attr_accessor :delta
  end
  def read(a, b)
    i = sum = 0
    while i < 4
      obj = (i & 1) == 0 ? a : b
      sum += obj.delta
      i += 1
    end
    sum
  end
  a, b = Pair.new, Pair.new
  a.delta = 9
  b.delta = 3
  3.times { p read(a, b) }
  p read(a, a)
  b.delta = 3.25
  p read(a, b)
  begin
    read(a, Pair.new)
  rescue TypeError
    p :absent
  end
RUBY

check("commit field writes once and reject aliased or frozen receivers", <<~'RUBY', calls: 2, misses: 2, fields: 2, callbacks: 0)
  class Counter
    attr_accessor :value
    def step(n)
      @value += n
      @value + 2
    end
  end
  def advance(a, b, n)
    i = sum = 0
    while i < n
      target = (i & 1) == 0 ? a : b
      sum += target.step(i)
      i += 1
    end
    sum
  end
  a, b = Counter.new, Counter.new
  a.value = b.value = 2
  3.times { p [advance(a, b, 7), a.value, b.value] }
  p [advance(a, b, 0), a.value, b.value]
  p [advance(a, a, 7), a.value]
  b.freeze
  begin
    advance(a, b, 7)
  rescue FrozenError => e
    p [e.receiver == b, a.value, b.value]
  end
RUBY

check("overflow in a helper commits earlier writes and retries one send", <<~'RUBY', calls: 1, misses: 1, fields: 2, callbacks: 0)
  class Step
    attr_accessor :count
    def advance(i)
      @count += 1
      @count + i
    end
  end
  def walk(a, b)
    i = 0
    while i < 8
      x = (i & 1) == 0 ? a : b
      result = x.advance(i)
      i += 1
    end
    result
  end
  a, b = Step.new, Step.new
  a.count = b.count = 0
  3.times { p [walk(a, b), a.count, b.count] }
  a.count = 2**47 - 4
  p [walk(a, b), a.count, b.count]
RUBY

check("defer only the tail of one short batch", <<~'RUBY', threshold: nil, calls: 4, late: 2, blocks: 1)
  def sum(n)
    i = s = 0
    while i < n
      s += i
      i += 1
    end
    s
  end
  total = 0
  18.times { total += sum(32) }
  4.times { total += sum(32) }
  p total
RUBY

check("restore the remaining yield count after an inner break", <<~'RUBY', threshold: nil, calls: 2, late: 2)
  def sum(n)
    i = s = 0
    while i < n
      s += i
      i += 1
    end
    s
  end
  total = 0
  18.times do
    100.times { break }
    total += sum(32)
  end
  p [total, sum(32), sum(32)]
RUBY

check("a forced threshold bypasses the remaining work estimate", <<~'RUBY', calls: 2, late: 0)
  def sum(n)
    i = s = 0
    while i < n
      s += i
      i += 1
    end
    s
  end
  4.times { p sum(4) }
RUBY

check("two targets join or return early", <<~'RUBY', calls: 3, leaf_targets: 2, leaf_branches: 3, callbacks: 0)
  class Join
    def adjust(i)
      step = (i & 2) == 0 ? 7 : -3
      i + step
    end
  end
  class Early
    def adjust(i)
      return 9 if i <= 1
      return i * 2 if i >= 7
      i - 2
    end
  end
  def total(n, a, b)
    i = sum = 0
    while i < n
      obj = (i & 1) == 0 ? a : b
      sum += obj.adjust(i)
      i += 1
    end
    sum
  end
  a, b = Join.new, Early.new
  [1, 2, 3, 10, 17].each { |n| p total(n, a, b) }
RUBY

check("only the chosen arm can overflow", <<~'RUBY', calls: 2, misses: 1, leaf_branches: 2, callbacks: 0)
  class Counter
    attr_accessor :count, :limit
    def advance(i)
      @count += 1
      i == 4 ? @limit + i : @count
    end
  end
  def walk(n, a, b)
    i = 0
    while i < n
      x = (i & 1) == 0 ? a : b
      value = x.advance(i)
      i += 1
    end
    value
  end
  a, b = Counter.new, Counter.new
  a.count = b.count = 0
  a.limit = b.limit = 2**47 - 1
  [3, 3, 4, 5, 4].each { |n| p [walk(n, a, b), a.count, b.count] }
RUBY

check("conditional writes and zero trips", <<~'RUBY', calls: 3, fields: 2, leaf_branches: 2, callbacks: 0)
  class Step
    attr_accessor :count
    def advance(i)
      if i < 4
        @count += i
        $last = @count
      else
        @count -= i
        $last = i
      end
      @count + 1
    end
  end
  def total(n, a, b)
    i = sum = 0
    while i < n
      obj = (i & 1) == 0 ? a : b
      sum += obj.advance(i)
      i += 1
    end
    sum
  end
  a, b = Step.new, Step.new
  a.count = 1
  b.count = 9
  [2, 4, 3, 8, 0].each do |n|
    $last = :unchanged
    p [total(n, a, b), a.count, b.count, $last]
  end
RUBY

check("branch return values keep Ruby truthiness and boxing", <<~'RUBY', calls: 5, leaf_branches: 6, callbacks: 0)
  class Predicate
    def test(i)
      return nil if i == 2
      x = (i & 1) == 0 ? 0 : false
      x ? i <= 3 : x
    end
  end
  def last(n, a, b)
    i = 0
    while i < n
      obj = (i & 1) == 0 ? a : b
      result = obj.test(i)
      i += 1
    end
    result
  end
  a, b = Predicate.new, Predicate.new
  [1, 1, 1, 2, 3, 4, 5].each { |n| p last(n, a, b) }
RUBY

check("recheck readers on previously untaken arms", <<~'RUBY', calls: 2, misses: 1, leaf_branches: 2, callbacks: 0)
  class Offset
    attr_accessor :delta
    def shift(i)
      i < 3 ? i + 1 : i + delta
    end
  end
  def total(n, a, b)
    i = sum = 0
    while i < n
      obj = (i & 1) == 0 ? a : b
      sum += obj.shift(i)
      i += 1
    end
    sum
  end
  a, b = Offset.new, Offset.new
  a.delta = 5
  b.delta = 8
  [2, 2, 2, 7].each { |n| p total(n, a, b) }
  def b.delta
    100
  end
  p total(7, a, b)
RUBY

check("short circuits reuse comparisons across blocks", <<~'RUBY', calls: 2, leaf_targets: 2, callbacks: 0)
  class Both
    def step(i)
      if i < 5 && i > 1
        $last = i
        i * 2
      else
        i + 3
      end
    end
  end
  class Either
    def step(i)
      i > 4 || i < 2 ? i - 2 : i + 5
    end
  end
  def total(a, b)
    i = sum = 0
    while i < 8
      obj = (i & 1) == 0 ? a : b
      sum += obj.step(i)
      i += 1
    end
    sum
  end
  a, b = Both.new, Either.new
  4.times do
    $last = :empty
    p [total(a, b), $last]
  end
RUBY

check("uninitialized locals on one path stay in Ruby", <<~'RUBY', calls: 1, leaf_targets: 0, callbacks: 6)
  class Offset
    def shift(i)
      v = i - 1 if i > 2
      v || i + 10
    end
  end
  def total(a, b)
    i = sum = 0
    while i < 6
      obj = (i & 1) == 0 ? a : b
      sum += obj.shift(i)
      i += 1
    end
    sum
  end
  a, b = Offset.new, Offset.new
  3.times { p total(a, b) }
RUBY

check("a callee loop compiles separately", <<~'RUBY', compiled: 2, calls: 17, leaf_targets: 0, callbacks: 6)
  class Offset
    def shift(i)
      i -= 2 while i > 1
      i + 1
    end
  end
  def total(a, b)
    i = sum = 0
    while i < 6
      obj = (i & 1) == 0 ? a : b
      sum += obj.shift(i)
      i += 1
    end
    sum
  end
  a, b = Offset.new, Offset.new
  3.times { p total(a, b) }
RUBY

check("repeated diamonds have bounded expansion", <<~'RUBY', calls: 1, leaf_branches: 0, callbacks: 8)
  class Adjust
    def step(i)
      x = i + 1
      x += 1 if i < 1
      x += 2 if i < 2
      x += 4 if i < 3
      x += 8 if i < 4
      x += 16 if i < 5
      x
    end
  end
  def total(a, b)
    i = sum = 0
    while i < 8
      obj = (i & 1) == 0 ? a : b
      sum += obj.step(i)
      i += 1
    end
    sum
  end
  a, b = Adjust.new, Adjust.new
  3.times { p total(a, b) }
RUBY

# Two possible receivers force the loop-region dispatcher. Count nested
# expansions separately from the guarded targets of the outer send.
NESTED_LOOP = <<~'RUBY'
  def walk(a, b, n)
    i = sum = 0
    while i < n
      obj = (i & 1) == 0 ? a : b
      sum += obj.adjust(i)
      i += 1
    end
    sum
  end
RUBY

check("nested frames and early returns", NESTED_LOOP + <<~'RUBY', calls: 2, leaf_nested: 6, callbacks: 0)
  class Offset
    def adjust(i)
      one(i) + i
    end
    def one(i)
      self.two(i, 5) - i
    end
    def two(i, d)
      i += d
      three(i)
    end
    private
    def three(i)
      return i * 2 if i > 7
      i - 3
    end
  end
  a, b = Offset.new, Offset.new
  [1, 2, 12, 7].each { |n| p walk(a, b, n) }
RUBY

check("nested method replacement", NESTED_LOOP + <<~'RUBY', calls: 2, misses: 2, leaf_nested: 2, callbacks: 0)
  class Shift
    def adjust(i)
      i >= 3 ? i + offset : i
    end
    def offset
      5
    end
  end
  a, b = Shift.new, Shift.new
  [1, 2, 2, 7].each { |n| p walk(a, b, n) }
  def b.offset
    100
  end
  p walk(a, b, 7)
  class Shift
    def offset
      -10
    end
  end
  p walk(a, Shift.new, 7)
RUBY

check("guard a delegated writer", NESTED_LOOP + <<~'RUBY', calls: 2, misses: 3, leaf_nested: 2, callbacks: 0)
  class Policy
    attr_accessor :count
    def apply(i)
      @count += i + 1
    end
  end
  class Client
    attr_accessor :policy
    def adjust(i)
      policy.apply(i)
    end
  end
  a, b = Client.new, Client.new
  a.policy, b.policy = Policy.new, Policy.new
  a.policy.count = b.policy.count = 0
  3.times { p [walk(a, b, 6), a.policy.count, b.policy.count] }
  b.policy = Policy.new
  b.policy.count = 91
  p [walk(a, b, 6), b.policy.count]
  b.policy = a.policy
  p [walk(a, b, 6), b.policy.count]
  target = b.policy
  def target.apply(i)
    42
  end
  p walk(a, b, 6)
  b.policy = Policy.new
  b.policy.count = 0
  a.policy = Policy.new
  a.policy.count = 0
  b.policy.freeze
  begin
    walk(a, b, 6)
  rescue FrozenError => e
    p [e.receiver == b.policy, a.policy.count, b.policy.count]
  end
RUBY

check("nested and outer side exits", NESTED_LOOP + <<~'RUBY', calls: 1, misses: 2, leaf_nested: 2, callbacks: 0)
  class Step
    attr_accessor :count, :bias
    def adjust(i)
      @count += 1
      step(i) + @bias
    end
    def step(i)
      @count += i
      $last = @count
      @count + 1
    end
  end
  a, b = Step.new, Step.new
  a.count = b.count = 0
  a.bias = b.bias = 1
  3.times { p [walk(a, b, 6), a.count, b.count, $last] }
  a.bias = 2**47 - 1
  p [walk(a, b, 6), a.count, b.count, $last]
  a.bias = 0
  b.count = 2**47 - 5
  p [walk(a, b, 6), a.count, b.count, $last]
RUBY

check("nested visibility", NESTED_LOOP + <<~'RUBY', calls: 1, misses: 1, leaf_nested: 2, callbacks: 0)
  class Policy
    def apply(i)
      i + 2
    end
  end
  class Client
    attr_accessor :policy
    def adjust(i)
      @policy.apply(i)
    end
  end
  a, b = Client.new, Client.new
  a.policy, b.policy = Policy.new, Policy.new
  3.times { p walk(a, b, 6) }
  class Policy
    private :apply
  end
  begin
    walk(a, b, 6)
  rescue NoMethodError => e
    p [e.name, e.receiver == a.policy]
  end
RUBY

check("bounded mutual recursion", NESTED_LOOP + <<~'RUBY', leaf_nested: 0, callbacks: 6)
  class Recur
    def adjust(i)
      i == 0 ? 1 : step(i - 1)
    end
    def step(i)
      adjust(i) + 2
    end
  end
  a, b = Recur.new, Recur.new
  3.times { p walk(a, b, 6) }
RUBY

check("excessive inline depth", NESTED_LOOP + <<~'RUBY', leaf_nested: 0, callbacks: 6)
  class Deep
    def adjust(i) = one(i)
    def one(i) = two(i)
    def two(i) = three(i)
    def three(i) = four(i)
    def four(i) = i + 7
  end
  a, b = Deep.new, Deep.new
  3.times { p walk(a, b, 6) }
RUBY

check("sibling calls reuse slots", NESTED_LOOP + <<~'RUBY', calls: 2, leaf_nested: 4, callbacks: 0)
  class Offset
    def adjust(i)
      x = bump(i)
      y = bump(x)
      i + y
    end
    def bump(i)
      @count += 1
      i += @count
    end
    attr_accessor :count
  end
  a, b = Offset.new, Offset.new
  a.count = 0
  b.count = 10
  [1, 2, 6, 0].each { |n| p [walk(a, b, n), a.count, b.count] }
RUBY

check("nested return types", NESTED_LOOP + <<~'RUBY', calls: 2, leaf_nested: 2, callbacks: 0)
  class Predicate
    def adjust(i)
      test(i) ? i * 2 : i - 1
    end
    def test(i)
      return nil if i < 2
      return 0 if i > 4
      i == 2
    end
  end
  a, b = Predicate.new, Predicate.new
  [1, 2, 6, 10].each { |n| p walk(a, b, n) }
RUBY

check("nested integer primitives and redefinition", NESTED_LOOP + <<~'RUBY', calls: 2, misses: 1, integer_methods: 2, callbacks: 0)
  class Distance
    def adjust(i)
      step(i - 4)
    end
    def step(d)
      d.odd? ? d.abs : d
    end
  end
  a, b = Distance.new, Distance.new
  4.times { p walk(a, b, 7) }
  class Integer
    def abs = 100
  end
  p walk(a, b, 7)
RUBY

check("minimum inline integer exits before committing the failing send", NESTED_LOOP + <<~'RUBY', calls: 1, misses: 1, integer_methods: 1)
  class Step
    attr_accessor :x, :count
    def adjust(i)
      @count += 1
      (@x - i).magnitude
    end
  end
  a, b = Step.new, Step.new
  a.x = b.x = 5
  a.count = b.count = 0
  3.times { p walk(a, b, 4) }
  a.x = -(1 << 47) + 2
  p [walk(a, b, 4), a.count, b.count]
RUBY

check("integer predicates, successor and predecessor", NESTED_LOOP + <<~'RUBY', calls: 2, integer_methods: 4, callbacks: 0)
  class Rise
    def adjust(i)
      i.even? ? i.succ : i.pred
    end
  end
  class Sign
    def adjust(i)
      (i - 4).negative? ? i.pred : i.succ
    end
  end
  a, b = Rise.new, Sign.new
  4.times { p walk(a, b, 10) }
RUBY

check("cache a second pair of targets and return to the first", NESTED_LOOP + <<~'RUBY', compiled: 2, calls: 5, misses: 3, leaf_targets: 4, callbacks: 0)
  class Up
    def adjust(i) = i + 1
  end
  class Down
    def adjust(i) = i - 1
  end
  a, b, c, d = Up.new, Up.new, Down.new, Down.new
  3.times { p walk(a, b, 5) }
  5.times { p walk(c, d, 5) }
  p walk(a, b, 5)
  p walk(c, d, 5)
RUBY

check("project sizes with mutation, Unicode and custom receivers", <<~'RUBY', calls: 3, misses: 3, size_vectors: 1)
  def sizes(n, items)
    i = sum = 0
    while i < n
      sum += items[i % 3].size
      i += 1
    end
    sum
  end
  a = [[1], {a: 1}, "é"]
  3.times { p sizes(6, a) }
  a[0] << 3
  a[1][:b] = 2
  a[2] << "λ"
  p sizes(7, a)
  s = "abc"
  def s.size = 42
  p sizes(3, [s, [], {}])
  p sizes(3, [3, [], {}])
  p sizes(0, [])
  class String
    def size = 17
  end
  p sizes(3, a)
RUBY

check("preserve an item used after its length", <<~'RUBY', calls: 1, callbacks: 3, size_vectors: 0)
  def last(xs)
    i = sum = 0
    while i < 3
      x = xs[i]
      sum += x.length
      i += 1
    end
    [x, sum]
  end
  3.times { p last(["a", "bb", "ccc"]) }
RUBY

check("buffer a hash with repeated keys, absent reads and boxed values", <<~'RUBY', calls: 3, literal_buffers: 1, callbacks: 0)
  def tables(n, token)
    i = s = 0
    while i < n
      t = {2 => i, 1 => token, 2 => i + 1}
      s += t[2] + t.size
      absent = t[3]
      i += 1
    end
    [t, s, absent]
  end
  token = Object.new
  4.times do
    table, sum, missing = tables(6, token)
    p [table.keys, table[1].equal?(token), table[2], sum, missing]
  end
  p tables(0, token)
RUBY

check("buffered hash survives a later arithmetic side exit", <<~'RUBY', calls: 1, misses: 1, literal_buffers: 1)
  def carry(n, start)
    i = sum = 0
    while i < n
      t = {0 => start, 1 => i}
      start += 1
      sum += t[0] + t[1]
      i += 1
    end
    [t, sum]
  end
  3.times { p carry(3, 1) }
  p carry(3, (1 << 47) - 2)
RUBY

check("buffered arrays refresh on conditional visits only", <<~'RUBY', calls: 4, literal_buffers: 1)
  def sample(n)
    i = s = 0
    while i < n
      s += i
      point = [i, s] if (i & 3) == 2
      i += 1
    end
    point
  end
  [7, 8, 9, 2, 0, 5].each { |n| p sample(n) }
RUBY

check("changing Hash lookup invalidates a buffered read", <<~'RUBY', calls: 1, misses: 1, literal_buffers: 1)
  def work(n)
    i = s = 0
    while i < n
      t = {0 => i}
      s += t[0]
      i += 1
    end
    s
  end
  3.times { p work(6) }
  class Hash
    def [](key) = 49
  end
  p work(6)
RUBY

check("a live boolean survives the test and later reads", <<~'RUBY', calls: 2, callbacks: 0)
  class Adjust
    def adjust(i) = i + 2
  end
  def inspect_test(n, a, b)
    i = s = 0
    while i < n
      flag = (i & 1) == 0
      obj = flag ? a : b
      s += obj.adjust(i)
      s += 3 if flag
      i += 1
    end
    [s, flag]
  end
  a, b = Adjust.new, Adjust.new
  [3, 5, 7, 8].each { |n| p inspect_test(n, a, b) }
RUBY

check("a dynamic mask can exit before the conditional", <<~'RUBY', calls: 1, misses: 1, literal_buffers: 1)
  def choose(n, mask)
    i = 0
    while i < n
      pair = [i, i + 1] if (i & mask) == 2
      i += 1
    end
    pair
  end
  class Mask
    def coerce(i)
      [i, 3]
    end
  end
  3.times { p choose(8, 3) }
  p choose(8, Mask.new)
RUBY

check("table aliases keep distinct identities", <<~'RUBY', literal_buffers: 0)
  def retain(n)
    i = 0
    current = nil
    while i < n
      before = current
      current = {1 => i}
      i += 1
    end
    [before, current]
  end
  3.times { p retain(4) }
RUBY

check("bound the number of receiver specializations", NESTED_LOOP + <<~'RUBY', compiled: 4, calls: 6, misses: 13, leaf_targets: 8)
  class One
    def adjust(i) = i + 1
  end
  class Two
    def adjust(i) = i + 2
  end
  class Three
    def adjust(i) = i + 3
  end
  class Four
    def adjust(i) = i + 4
  end
  class Five
    def adjust(i) = i + 5
  end
  a = One.new
  3.times { p walk(a, One.new, 5) }
  [Two, Three, Four, Five].each do |klass|
    4.times { p walk(klass.new, klass.new, 5) }
  end
  2.times { p walk(a, One.new, 5) }
RUBY

check("observe byte counts before and after conditional appends", <<~'RUBY', calls: 3, misses: 1, native_text: 3, batched: 1)
  def counts(n, s, part)
    i = sum = 0
    while i < n
      sum += s.bytesize
      s << part if (i & 1) == 0
      sum += s.bytesize
      i += 1
    end
    [sum, s]
  end
  3.times { p counts(7, +"é", "🦊") }
  p counts(0, +"x", "ab")
  p counts(5, +"", "")
  s = +"x"
  p counts(5, s, s)
RUBY

check("flush observed appends on promotion and recheck bytesize", <<~'RUBY', calls: 1, misses: 2, batched: 1)
  def record(s, total)
    i = 0
    while i < 6
      s << "é"
      total += s.bytesize
      i += 1
    end
    [s, total]
  end
  3.times { p record(+"", 0) }
  p record(+"", (1 << 47) - 10)
  class String
    def bytesize = 90
  end
  p record(+"", 0)
RUBY

check("retained objects preserve field identity, order and references", <<~'RUBY', calls: 2, compact_new: 1, scalar: 0)
  class Link
    attr_reader :item, :prev, :unknown
    attr_writer :item
    def initialize(prev, unused, item)
      @item = item
      @prev = prev
    end
    def head = @item
  end
  def chain(items)
    i = 0
    node = nil
    while i < 4
      node = Link.new(node, false, items)
      i += 1
    end
    node
  end
  items = [Object.new]
  4.times do
    node = chain(items)
    GC.start
    p [node.head.equal?(items), node.prev.item.equal?(items), node.unknown, node.prev.prev.prev.prev]
    node.item = nil
    p [node.item, node.instance_variable_defined?(:@item), node.instance_variables.sort]
    other = node.prev.dup
    p [other.item.equal?(items), other.prev.equal?(node.prev.prev)]
    node.remove_instance_variable(:@item)
    p [node.instance_variable_defined?(:@item), node.head]
  end
RUBY

check("duplicate assignments to a compact field keep the final value", <<~'RUBY', calls: 1, compact_new: 1)
  class Item
    attr_reader :x
    def initialize(initial, last)
      @x = initial
      @x = last
    end
  end
  def make(n)
    i = 0
    while i < n
      item = Item.new(i, nil)
      i += 1
    end
    item
  end
  3.times do
    item = make(5)
    p [item.x, item.instance_variables, item.instance_variable_defined?(:@x)]
  end
RUBY

check("observe character and byte lengths across each append", <<~'RUBY', calls: 4, observed: 1, callbacks: 0)
  def append(n, s, part)
    i = sum = 0
    while i < n
      sum += 5 if s.empty?
      sum += s.size
      s << part
      sum += s.bytesize + s.length
      i += 1
    end
    [s, sum]
  end
  3.times { p append(5, +"", "abc") }
  p append(4, +"é", "文🐟")
  p append(3, +"a".b, "é".b)
  p append(0, +"", "")
RUBY

check("do not add character counts across broken UTF-8 boundaries", <<~'RUBY', calls: 1, misses: 1, observed: 1)
  def joined(s, part)
    i = sum = 0
    while i < 3
      s << part
      sum += s.length
      i += 1
    end
    [s.bytesize, sum]
  end
  3.times { p joined(+"", "x") }
  p joined(+"\xC3", "\xA9")
RUBY

check("conditional appends preserve skipped frozen writes and length overrides", <<~'RUBY', calls: 1, misses: 2, observed: 1)
  def letters(n, s)
    i = sum = 0
    while i < n
      s << "文" if i > 0
      sum += s.length
      i += 1
    end
    [s, sum]
  end
  3.times { p letters(5, +"a") }
  p letters(1, "x".freeze)
  class String
    def length = 11
  end
  p letters(3, +"a")
RUBY

check("unary plus respects identity, singleton methods and redefinition", <<~'RUBY', compiled: 0, calls: 0)
  def mutable(text)
    +text
  end
  a = +"a"
  p [mutable(a).equal?(a), mutable("".freeze).frozen?]
  def a.+@ = :singleton
  p [mutable(a), +a]
  class String
    def +@ = :changed
  end
  p [mutable("x"), +"y"]
RUBY

check("a conditional reader keeps the selected object on exit", <<~'RUBY', calls: 2, misses: 1, receiver_choices: 1)
  class A
    attr_reader :field
    def initialize(n)
      @field = n
    end
  end
  class B
    def initialize(n)
      @other = n
    end
    def field = @other
  end
  def visit(n, a, b, sum)
    i = 0
    while i < n
      item = (i & 1) == 0 ? b : a
      sum += item.field
      i += 1
    end
    [item.equal?(a), item.equal?(b), sum]
  end
  a = A.new(2)
  b = B.new(5)
  3.times { p visit(7, a, b, 0) }
  p visit(4, a, b, 1)
  p visit(4, a, b, (1 << 47) - 6)
RUBY

check("a third possible receiver must retain its send guard", <<~'RUBY', calls: 1, misses: 1, receiver_choices: 0)
  class Metric
    attr_reader :value
    def initialize(n)
      @value = n
    end
  end
  def total(n, a, b, fallback)
    i = s = 0
    while i < n
      obj = (i & 1) == 0 ? a : b
      obj = fallback if i == 3
      s += obj.value
      i += 1
    end
    s
  end
  a = Metric.new(5)
  b = Metric.new(7)
  3.times { p total(3, a, b, nil) }
  p total(5, a, b, Metric.new(99))
RUBY

check("character counts expire after mutation, snapshots and encoding changes", <<~'RUBY', calls: 2, observed: 1)
  def build(n, s, chunk)
    i = sum = 0
    while i < n
      s << chunk
      sum += s.length
      i += 1
    end
    sum + s.length
  end
  4.times do
    text = +""
    p build(5, text, "λ")
    p [text.length, text.bytesize]
    text.force_encoding("ASCII-8BIT")
    p text.size
    text.force_encoding("UTF-8")
    text << "🎵"
    copy = text.dup
    text.replace("ok")
    p [copy.size, copy.bytesize, text.size]
  end
RUBY

check("character counts flush at the last committed append on overflow", <<~'RUBY', calls: 1, misses: 1, observed: 1)
  def grow(s, sum)
    i = 0
    while i < 5
      s << "λ"
      sum += s.length
      i += 1
    end
    [s.length, s, sum]
  end
  3.times { p grow(+"", 1) }
  p grow(+"", (1 << 47) - 2)
RUBY

check("invariant times calls share an integer result", <<~'RUBY', calls: 7, blocks: 1, folded: 5)
  def total(n)
    i = s = 0
    while i < n
      s += i
      i += 1
    end
    s
  end
  sum = 5
  n = 4
  p 9.times { sum += total(n) }
  p [sum, n]
RUBY

check("changing captures and promoted sums do not fold", <<~'RUBY', calls: 10, folded: 0)
  def bump(x)
    i = 0
    while i < 1
      x += 1
      i += 1
    end
    x
  end
  s = 0
  6.times { s += bump(s) }
  p s
  s = (1 << 47) - 4
  6.times { s += bump(1) }
  p s
RUBY

check("times never reuses a field writer", <<~'RUBY', calls: 6, folded: 0)
  class Counter
    def advance(n)
      i = 0
      while i < n
        @x += 1
        i += 1
      end
      @x
    end
    def run
      @x = s = 0
      8.times { s += advance(2) }
      [s, @x]
    end
  end
  p Counter.new.run
RUBY

check("promoted yields keep locals and fall back on argument changes", <<~'RUBY', calls: 6, yields: 3)
  def step(n)
    i = 0
    while i < 1
      n += 1
      i += 1
    end
    n
  end
  def feed
    6.times { |i| yield(i) }
    yield(10, 20)
    yield
  end
  out = []
  feed { |i| a = step(i || 0); out << [a, i] }
  p out
RUBY

check("a zero-argument yield can leave native code on a guard", <<~'RUBY', calls: 2, misses: 1, yields: 2)
  def adjust(x)
    i = 0
    while i < 1
      x += 2
      i += 1
    end
    x
  end
  def feed
    p yield
    p yield
    p yield
  end
  x = 1
  2.times { adjust(x) }
  feed { x = adjust(x); x = 0.5 if x == 5; x }
RUBY

check("sparse leaf branches preserve overflow and the last effect", <<~'RUBY', calls: 2, misses: 1, leaf_sends: 1, bounded: 1)
  def visit(x)
    $last = x
    x + 1
  end
  def run(n, mask, s)
    i = 0
    while i < n
      if (i & mask) == 0
        s += visit(i)
      else
        s += i + 1
      end
      i += 1
    end
    s
  end
  p [run(3, 1, 0), run(3, 1, 0), run(37, 7, 0), $last]
  p [run(9, 3, (1 << 47) - 3), $last, run(-1, 0, 8), $last]
RUBY

check("a changing loop bound keeps backedge guards", <<~'RUBY', leaf_sends: 1, bounded: 0)
  def visit(x)
    $last = x
    x + 1
  end
  def run(n)
    s = i = 0
    while i < n
      if (i & 3) == 0
        s += visit(i)
        n -= 1
      end
      i += 1
    end
    s
  end
  3.times { p [run(32), $last] }
RUBY

check("guest GC follows retained links across collections", <<~'RUBY', calls: 3, compact_new: 1, scalar: 0)
  class Link
    attr_reader :prev, :n
    def initialize(n, prev)
      @prev = prev
      @n = n
    end
  end
  def chain(n)
    last = nil
    i = 0
    while i < n
      last = Link.new(i, last)
      i += 1
    end
    last
  end
  2.times { chain(5) }
  GC.disable
  a = chain(20)
  GC.enable
  GC.start
  b = chain(8)
  GC.start
  GC.start
  p [a.prev.n, b.prev.prev.n, chain(5).n, a.prev.prev.n]
RUBY

check("promoted iterator relays a lexical yield with the right frame", <<~'RUBY', calls: 5, misses: 1, blocks: 1, yields: 5)
  def divide(n)
    i = 0
    while i < 1
      i += 1
    end
    60 / n
  end
  def total
    result = 0
    9.times { |n| result += yield(n) }
    result
  rescue ZeroDivisionError => error
    [result, error.backtrace_locations.map(&:label).include?("block in total")]
  end
  p total { |n| divide(7 - n) }
RUBY

check("ordinary times shares instructions but starts with fresh captures", <<~'RUBY', compiled: 0, calls: 0, block_kernels: 1, block_iterations: 768, block_hits: 2)
  def accumulate(start)
    256.times { |i| start += (i * 3 - 5) & 31 }
    start
  end
  p [accumulate(12), accumulate(-8), accumulate(0)]
RUBY

check("array block retries a mixed element from the original sum", <<~'RUBY', compiled: 0, calls: 0, block_iterations: 512, block_misses: 1)
  def collect_values(xs)
    total = 3
    value = xs.each { |x| total += x * 2 }
    [total, value.equal?(xs)]
  end
  xs = (0...256).to_a
  p collect_values(xs)
  xs[189] = 0.25
  p collect_values(xs)
  xs[189] = -7
  p collect_values(xs)
RUBY

check("a native block retries promoted products without double writes", <<~'RUBY', compiled: 0, calls: 0, block_misses: 1)
  sum = (1 << 47) - 100
  p 256.times { |i| sum += i * 2 }
  p sum
RUBY

check("a block divide failure exposes only completed iterations", <<~'RUBY', compiled: 0, calls: 0, block_misses: 1)
  sum = 15
  begin
    300.times { |i| sum += 100 / (117 - i) }
  rescue ZeroDivisionError => error
    p [sum, error.backtrace_locations.map(&:label).include?("block in <main>")]
  end
RUBY

check("inline a simple lexical yield and guard a different body", <<~'RUBY', compiled: 0, calls: 0, block_iterations: 512)
  def accumulate
    s = 10
    256.times { |i| s += yield(i) }
    s
  end
  def run
    accumulate { |i| i * 2 - 1 }
  end
  p [run, accumulate { |i| i + 77 }, run]
RUBY

check("guard Proc call lookup including a singleton replacement", <<~'RUBY', compiled: 0, calls: 0, block_iterations: 256)
  def accumulate(fn)
    s = 0
    256.times { |i| s += fn.call(i) }
    s
  end
  fn = proc { |i| i + 2 }
  p accumulate(fn)
  def fn.call(i)
    i + 123
  end
  p accumulate(fn)
RUBY

check("a changing nested capture cannot be hoisted", <<~'RUBY', compiled: 0, calls: 0, block_iterations: 0)
  def accumulate
    total = 0
    256.times { |i| total += yield(i) }
    total
  end
  weight = 1
  value = accumulate { |i| weight += 1; i * weight }
  p [weight, value]
RUBY

check("yielding methods keep their block separate from blockless calls", <<~'RUBY', compiled: 0, calls: 0, yield_methods: 2)
  def feed(n)
    i = sum = 0
    while i < n
      sum += yield(i)
      i += 1
    end
    [i, sum]
  end
  p feed(25) { |i| i * 2 }
  begin
    feed(1)
  rescue LocalJumpError
    p :no_block
  end
  p feed(30) { |i| break :stop if i == 17; i }
RUBY

check("ordinary Proc promotion preserves arity and captured assignments", <<~'RUBY', compiled: 0, calls: 0, block_entries: 13)
  total = 0
  increment = proc { |i| total += i || 1 }
  n = 0
  while n < 20
    increment.call(n)
    n += 1
  end
  p [total, increment.call, increment.call(2, 3), total]
RUBY

check("array iteration observes mutation, fresh locals and break", <<~'RUBY', compiled: 0, calls: 0, block_iterations: 0)
  xs = (0...40).to_a
  out = []
  xs.each do |x|
    a = 3 if x == 0
    xs << 40 if x == 39
    out << [x, a] if x == 0 || x > 38
  end
  p [out, xs.each { |x| break x if x == 21 }]
RUBY

check("reentrant proc activations share offsets but keep separate locals", <<~'RUBY', compiled: 0, calls: 0)
  walk = nil
  walk = proc do |n|
    local = n * 2
    next_value = n > 0 ? walk.call(n - 1) : 0
    local + next_value
  end
  p [walk.call(16), walk.call(20)]
RUBY

check("scalar yields recheck integer operators after method changes", <<~'RUBY', compiled: 0, calls: 0)
  def apply(n)
    i = 0
    out = []
    while i < n
      out << yield(i)
      i += 1
    end
    out.last
  end
  def run
    apply(18) { |i| i * 3 }
  end
  p run
  class Integer
    def *(other)
      99
    end
  end
  p run
RUBY

check("a map guard discards its entire private output", <<~'RUBY', compiled: 0, calls: 0, block_iterations: 600, block_misses: 1)
  def transform(xs)
    ys = xs.map { |i| (i - 2) * 9 }
    [ys.size, ys.first, ys[211], ys.last, xs[211]]
  end
  xs = (1..300).to_a
  p transform(xs)
  xs[211] = 0.25
  p transform(xs)
  xs[211] = -5
  p transform(xs)
RUBY

check("inlined block helpers cannot conceal a replacement", <<~'RUBY', calls: 258, block_iterations: 256, folded: 255)
  def total(n)
    i = s = 0
    while i < n
      s += i
      i += 1
    end
    s
  end
  def run
    sum = 0
    256.times { |i| sum += yield(i) }
    sum
  end
  def work
    run { |i| total(3) + i }
  end
  4.times { total(3) }
  p work
  def total(n)
    99
  end
  p work
RUBY

check("lambda arity, destructuring and nonlocal exits stay observable", <<~'RUBY', compiled: 0, calls: 0, block_kernels: 0)
  sum = 0
  Array.new(300, [3, 2]).each { |x, y| sum += x - y }
  p sum
  p 100.times { |i| next if i < 50; break :done }
  fn = ->(i) { i * 4 }
  p 100.times(&fn)
  begin
    fn.call
  rescue ArgumentError
    p :wrong_arity
  end
RUBY

check("scalar guard exits restore the operator, block and yield site", <<~'RUBY', compiled: 0, calls: 0, yield_methods: 2)
  def apply(n)
    i = total = 0
    while i < n
      total += yield(i)
      i += 1
    end
    total
  end
  def labels
    apply(24) { |x| 10 / (16 - x) }
  rescue ZeroDivisionError => e
    e.backtrace_locations.first(4).map { |loc| [loc.label, loc.base_label, loc.lineno] }
  end
  p [labels, labels]
RUBY

check("nested branches join live locals and preserve both accumulators", <<~'RUBY', compiled: 0, calls: 0, block_branches: 600, block_multi: 600)
  def work(xs, weight)
    a = b = 0
    xs.each do |i|
      term = i < 17 ? i * weight : i - 3
      if (i & 3) == 0
        a += term
      elsif i > 129
        b += a
      else
        b -= term
      end
    end
    [a, b, weight]
  end
  xs = (0...300).to_a
  p [work(xs, 2), work(xs.reverse, -3)]
RUBY

check("a branch skips the failing arm and treats integer zero as true", <<~'RUBY', compiled: 0, calls: 0, block_branches: 300)
  sum = 0
  300.times do |i|
    v = i == 9 ? 0 : 27 / (i - 9)
    sum += v if (i & 7)
  end
  p sum
RUBY

check("a conditional local cannot carry a stale value between iterations", <<~'RUBY', compiled: 0, calls: 0, block_iterations: 0)
  sum = 0
  300.times do |i|
    part = i if i < 5
    sum += part || 2
  end
  p sum
RUBY

check("conditional nested yields use the current inner body", <<~'RUBY', compiled: 0, calls: 0, block_branches: 300)
  def reduce
    sum = 0
    300.times { |i| sum += yield(i) }
    sum
  end
  p reduce { |i| i < 100 ? i * 3 : i - 1 }
  p reduce { |i| i * 4 }
RUBY

check("conditional array append and two locals commit together", <<~'RUBY', compiled: 0, calls: 0, block_branches: 300, block_multi: 300, block_writes: 150)
  out = [10, 20, 30]
  out.shift
  same = out
  sum = count = 0
  300.times do |i|
    if (i & 1) == 0
      sum += i
      count += 1
      out << sum
    end
  end
  p [sum, count, out.equal?(same), same.length, same.first, same[5], same.last]
RUBY

check("a mixed element retries all captured writes and appends exactly once", <<~'RUBY', compiled: 0, calls: 0, block_misses: 1, block_writes: 300)
  def collect_values(xs, out)
    sum = count = 0
    xs.each do |i|
      sum += i
      count += 1
      out.push(sum)
    end
    [sum, count, out.size, out[175], out.last]
  end
  xs = (0...300).to_a
  p collect_values(xs, [])
  xs[172] = 0.5
  p collect_values(xs, [9])
RUBY

check("a late exception publishes the precise Ruby prefix", <<~'RUBY', compiled: 0, calls: 0, block_misses: 1, block_writes: 0)
  a = b = 0
  out = [3]
  begin
    300.times do |i|
      a += i
      out.append(a)
      b += 100 / (201 - i)
    end
  rescue ZeroDivisionError
    p [a, b, out.length, out[1], out.last]
  end
RUBY

check("overflow in a second accumulator retries from both original values", <<~'RUBY', compiled: 0, calls: 0, block_misses: 1, block_multi: 0)
  x = 0
  y = (1 << 47) - 8000
  300.times do |i|
    x += i
    y += x
  end
  p [x, y]
RUBY

check("repeated negative indexed stores keep untouched references", <<~'RUBY', compiled: 0, calls: 0, block_writes: 300)
  marker = Object.new
  out = Array.new(26, marker)
  out.shift
  xs = (0...300).to_a
  xs.each { |x| out[-1 - (x % 13)] = x * 3 }
  p [out.length, out.first.equal?(marker), out[11].equal?(marker), out[12], out[-1]]
RUBY

check("an indexed store requiring growth falls back before any changes", <<~'RUBY', compiled: 0, calls: 0, block_misses: 1, block_writes: 0)
  out = Array.new(220, -1)
  sum = 0
  300.times do |i|
    sum += i
    out[i] = sum
  end
  p [out.length, out[100], out[220], out.last, sum]
RUBY

check("an aliased iterator reads its own writes in Ruby order", <<~'RUBY', compiled: 0, calls: 0, block_iterations: 0)
  xs = (0...300).to_a
  xs.each { |i| xs[-1] = i * 2 }
  p [xs.size, xs[-1]]
RUBY

check("a singleton override invalidates an already compiled array writer", <<~'RUBY', compiled: 0, calls: 0, block_writes: 600)
  def fill(out)
    300.times { |i| out << i * 2 }
    [out.length, out.first, out.last]
  end
  out = []
  p fill(out)
  def out.<<(x)
    push(x + 1)
  end
  p fill(out)
  p fill([7])
RUBY

check("frozen and subclassed arrays run their actual writer", <<~'RUBY', compiled: 0, calls: 0, block_writes: 0)
  class Special < Array
    def push(x)
      super(x + 7)
    end
  end
  def fill(out)
    300.times { |i| out.push(i) if i > 15 }
    [out.size, out.first, out.last]
  end
  p fill(Special.new)
  begin
    fill([1].freeze)
  rescue FrozenError
    p :frozen
  end
RUBY

check("in-place map preserves identity and retries a bad element once", <<~'RUBY', compiled: 0, calls: 0, block_writes: 300, block_misses: 1)
  def change(xs)
    same = xs.map! { |i| i < 200 ? i + 3 : i * 2 }
    [xs.equal?(same), xs.first, xs[192], xs.last]
  end
  xs = (0...300).to_a
  p change(xs)
  xs[192] = 2.5
  p change(xs)
RUBY

check("map! exposes completed elements on a divide error", <<~'RUBY', compiled: 0, calls: 0, block_misses: 1, block_writes: 0)
  xs = (0...300).to_a
  begin
    xs.collect! { |i| 40 / (180 - i) }
  rescue ZeroDivisionError
    p [xs[0], xs[179], xs[180], xs[181], xs.size]
  end
RUBY

check("a float in a bitwise guard raises after exactly the completed writes", <<~'RUBY', compiled: 0, calls: 0, block_misses: 1)
  xs = (0...300).to_a
  xs[191] = 0.5
  out = []
  begin
    xs.each { |x| out << x if (x & 1) == 0 }
  rescue NoMethodError => error
    p [error.name, out.size, out.first, out.last]
  end
  [:&, :|, :^].each do |op|
    begin
      p 1.5.send(op, 3)
    rescue NoMethodError => e
      p e.name
    end
  end
RUBY

check("bulk array initialization retains aliases and Ruby block semantics", <<~'RUBY', compiled: 0, calls: 0)
  marker = []
  out = Array.new(300, marker)
  out[10] << 7
  p [out.size, out[0].equal?(marker), out.last]
  out.send(:initialize, 135, false)
  p [out.size, out[41], out[-1]]
  out.send(:initialize, 199)
  p [out.size, out[0], out.last]
  p Array.new(128) { |i| i + 2 }[-1]
RUBY

check("yielding while specializes by block and reloads each invocation", <<~'RUBY', compiled: 0, calls: 0, yield_kernels: 2, yield_hits: 5)
  def walk(n)
    i = s = 0
    while i < n
      s += yield(i)
      i += 1
    end
    s
  end
  def run(n, bias)
    count = 0
    r = walk(n) { |i| count += 1; i < 80 ? bias + i : i - 1 }
    [count, r, walk(n) { |i| i * 2 }]
  end
  p [run(300, 7), run(400, 5), run(0, 11)]
RUBY

check("two yield sites share captures across branches", <<~'RUBY', compiled: 0, calls: 0, yield_hits: 2)
  def walk(n)
    i = s = 0
    while i < n
      s += i < 10 ? yield(i) : yield(i - 2)
      i += 1
    end
    s
  end
  def run(n)
    total = count = 0
    r = walk(n) { |i| total += i; count += 1; total - count }
    [total, count, r]
  end
  p [run(300), run(330), run(8)]
RUBY

check("tail while returns nil and accepts a zero argument yield", <<~'RUBY', compiled: 0, calls: 0, yield_hits: 2)
  def tick(n)
    i = 0
    while i < n
      yield
      i += 1
    end
  end
  def run(n)
    s = 12
    r = tick(n) { s += 2 }
    [r, s]
  end
  p [run(256), run(0), run(301)]
RUBY

check("floating point yielding loop with an early method return", <<~'RUBY', compiled: 0, calls: 0, yield_hits: 2)
  def walk(n, x)
    i = 0
    while i < n
      return x if i == 280
      x = yield(x)
      i += 1
    end
    x
  end
  def run(n, start)
    walk(n, start) { |x| x + 0.5 }
  end
  p [run(300, 1.25), run(301, 2.0), run(5, -1.0)]
RUBY

check("a failing yield restores both captures before replay and preserves the stack", <<~'RUBY', compiled: 0, calls: 0, yield_hits: 1, yield_misses: 1)
  def walk(n)
    i = s = 0
    while i < n
      s += yield(i)
      i += 1
    end
    s
  end
  def run(d)
    sum = calls = 0
    r = walk(300) { |i| sum += i; calls += 1; 100 / (d - i) }
    [sum, calls, r]
  rescue ZeroDivisionError => e
    [sum, calls, e.backtrace_locations.first(3).map { |x| [x.label, x.lineno] }]
  end
  p [run(400), run(117), run(405)]
RUBY

check("capture overflow and changed types side exit once", <<~'RUBY', compiled: 0, calls: 0, yield_hits: 1, yield_misses: 2)
  def walk(n)
    i = 0
    while i < n
      yield(i)
      i += 1
    end
    i
  end
  def run(x)
    walk(300) { |i| x += i }
    x
  end
  p [run(1), run(2), run((1 << 47) - 20), run(1.5)]
RUBY

check("a short yielding loop waits for actual work", <<~'RUBY', compiled: 0, calls: 0, yield_hits: 1)
  def walk(n)
    i = s = 0
    while i < n
      s += yield(i)
      i += 1
    end
    s
  end
  def run(n)
    walk(n) { 1 }
  end
  p [run(0), run(128), run(128), run(10)]
  begin
    walk(10)
  rescue LocalJumpError
    p :missing
  end
RUBY

check("observable yield blocks and break stay in Ruby", <<~'RUBY', compiled: 0, calls: 0, yield_kernels: 0)
  def walk(n)
    i = 0
    while i < n
      yield(i)
      i += 1
    end
    i
  end
  def run(xs)
    walk(300) { |i| xs << i }
  end
  xs = []
  p [run(xs), run(xs), xs.length, xs[300], walk(300) { |i| break :enough if i == 20 }]
RUBY

check("direct entry respects new receiver methods and captures", <<~'RUBY', compiled: 0, calls: 0, block_direct: 1)
  def run(xs, start)
    xs.each { |i| start += i }
    start
  end
  xs = (0...300).to_a
  p [run(xs, 2), run(xs, 3)]
  def xs.each
    yield 9
  end
  p run(xs, 4)
RUBY

check("direct entry yields to tracing after warmup", <<~'RUBY', compiled: 0, calls: 0, block_direct: 1)
  def run(n)
    s = 0
    n.times { |i| s += i }
    s
  end
  p [run(300), run(300)]
  events = 0
  trace = TracePoint.new(:b_call) { events += 1 }
  trace.enable
  result = run(32)
  trace.disable
  p [events, result]
RUBY

check("reused integer scratch does not escape through append or map!", <<~'RUBY', compiled: 0, calls: 0, buffer_hits: 3, block_direct: 2)
  def collect_values(n)
    out = [99]
    n.times { |i| out << i + 2 if i > 2 }
    out
  end
  def update(a)
    a.map! { |x| x + 42 }
  end
  a = collect_values(600)
  b = update((0...300).to_a)
  c = collect_values(80)
  d = update((0...270).to_a)
  p [a.length, a.first, a.last, b.first, b.last, c.length, c.last, d.first, d.last]
RUBY

check("indexed snapshots and shifted shallow copies retain object identity", <<~'RUBY', compiled: 0, calls: 0, bulk_copies: 1, storage_transfers: 1, shared_copies: 2, detachments: 1)
  a = Array.new(330, [])
  a.shift(10)
  a.instance_variable_set(:@x, 17)
  b = a.dup
  c = a.freeze.clone
  300.times { |i| b[i] = i * 2 if i > 10 }
  b << :tail
  GC.start
  b[0] << 17
  p [a.size, b.size, b[0].equal?(a[0]), b[11], a[11], c[-1], c.frozen?, b.instance_variable_get(:@x)]
RUBY

check("Array.new continues to honor an overridden initializer", <<~'RUBY', compiled: 0, calls: 0)
  p Array.new(300, false).last
  class Array
    def initialize(n, marker)
      self << marker << n
    end
  end
  p Array.new(300, :custom)
RUBY

check("direct times folds a warmed helper from the first term and rechecks lookup", <<~'RUBY', calls: 126, folded: 123, block_direct: 1)
  def total(n)
    i = s = 0
    while i < n
      s += i
      i += 1
    end
    s
  end
  def run(n)
    sum = 5
    count = 64.times { sum += total(n) }
    [count, sum]
  end
  p [run(4), run(7)]
  def total(n)
    n - 1
  end
  p run(9)
RUBY

check("shared copies isolate the source, siblings and shallow elements", <<~'RUBY', compiled: 0, calls: 0, shared_copies: 4, bulk_copies: 0, storage_transfers: 2, detachments: 3)
  x = []
  a = Array.new(300, x)
  a.instance_variable_set(:@tag, 21)
  b = a.dup
  c = b.dup
  d = a.freeze.clone
  b[12] = 90
  c[0] << 15
  c << 17
  p [b[12], a[12], c[12], d[12], c.size, d.size, d.frozen?, b.instance_variable_get(:@tag)]
  GC.start
  e = b.dup
  b[0] = 42
  p [e[0].equal?(x), e[12], d[0].equal?(x)]
RUBY

check("shared backing preserves identity and handles shifted arrays", <<~'RUBY', compiled: 0, calls: 0, shared_copies: 3, bulk_copies: 0, storage_transfers: 2, detachments: 2)
  a = (0...320).to_a
  a.shift
  a[72] = x = []
  b = a.dup
  a[72] = y = []
  c = a.dup
  d = c.dup
  c[72] = 5
  p [a[0], b[0], c[0], d[0], b[72].equal?(x), d[72].equal?(y), c[72], d[-1]]
RUBY

check("copies made during a mutating map preserve each intermediate state", <<~'RUBY', compiled: 0, calls: 0, shared_copies: 4)
  a = (0...300).to_a
  b = a.dup
  seen = []
  b.map! do |i|
    seen << b.dup if i == 0 || i == 5 || i == 299
    i + 33
  end
  seen[1].fill(-7, 1, 3)
  p [a, b, *seen].map { |v| [v.size, v[0], v[2], v[5], v[299]] }
RUBY

check("shared copies detach before native map, index and append commits", <<~'RUBY', compiled: 0, calls: 0, shared_copies: 3, detachments: 3, block_writes: 900)
  a = (0...300).to_a
  b = a.dup
  c = b.dup
  d = b.dup
  b.map! { |x| x + 7 }
  300.times { |i| c[i] = 2 * i }
  300.times { |i| d << i + 1 }
  p [a, b, c, d].map { |v| [v.size, v[0], v[33], v.last] }
RUBY

check("a compiled while writer detaches only the updated copy", <<~'RUBY', shared_copies: 2, detachments: 1)
  def change(a)
    i = 0
    while i < a.size
      a[i] = i + 7
      i += 1
    end
    i
  end
  a = (0...300).to_a
  b = a.dup
  c = a.dup
  2.times { change([1,2]) }
  p [change(b), a.last, b.last, c.last]
RUBY

check("dup handles changed method lookup and subclasses", <<~'RUBY', compiled: 0, calls: 0, shared_copies: 1)
  class Special < Array; end
  a = (0...300).to_a
  b = a.dup
  def a.dup
    :changed
  end
  p [a.dup, b.last, Special.new(300, 9).dup.class]
RUBY

check("nested iterators isolate shadowed parameters and snapshot bounds", <<~'RUBY', compiled: 0, calls: 0, iterator_kernels: 1, iterator_sites: 3, iterator_calls: 5)
  def run(n, xs)
    total = 0
    4.times do |i|
      n.times { |i| total += i + 1 }
      xs.each { |x| total += x + i }
      n -= 1
    end
    total
  end
  12.times { |i| p run(i - 2, [i, 2, 3]) }
RUBY

check("inlined wrappers revalidate lookup across definitions and replacements", <<~'RUBY', compiled: 0, calls: 0, iterator_wrappers: 1, iterator_misses: 1)
  def inner(n)
    t = 0
    n.times { |i| t += i + 1 }
    t
  end
  def repeat(n)
    s = 0
    5.times { |j| s += inner(n + j) }
    s
  end
  9.times { |i| p repeat(i) }
  def unrelated; 0; end
  p repeat(5)
  def inner(n); 7; end
  p repeat(5)
RUBY

check("compiled caller checks receiver class and overridden each", <<~'RUBY', compiled: 0, calls: 0, iterator_wrappers: 1, iterator_misses: 2)
  class A
    def subtotal(n)
      t = 0
      n.times { |i| t += i }
      t
    end
    def run(xs)
      s = 0
      xs.each { |i| s += subtotal(i) }
      s
    end
  end
  class B < A
    def subtotal(n); n + 5; end
  end
  a = A.new
  xs = [4,6,8]
  8.times { p a.run(xs) }
  p B.new.run(xs)
  def xs.each; yield 7; end
  p a.run(xs)
RUBY

check("caller inlines a yielding while without retaining old captures", <<~'RUBY', compiled: 0, calls: 0, iterator_wrappers: 1, iterator_calls: 4)
  def walk(n)
    i = s = 0
    while i < n
      s += yield(i)
      i += 1
    end
    s
  end
  def run(n, b)
    s = 0
    3.times { |j| s += walk(n) { |i| i + b + j } }
    s
  end
  11.times { |i| p run(i, i + 3) }
RUBY

check("while caller inlines two different iterator helpers", <<~'RUBY', calls: 3, iterator_sites: 4, iterator_wrappers: 2, iterator_misses: 0)
  def sum(n)
    t = 0
    n.times { |i| t += i }
    t
  end
  def product(a)
    t = 1
    a.each { |x| t *= x }
    t
  end
  def caller(n, xs)
    i = s = 0
    while i < n
      s += sum(i) + product(xs)
      i += 1
    end
    s
  end
  5.times { |i| p caller(12 + i, [1,2,3]) }
RUBY

check("a failed second iterator restarts with fresh locals and Ruby frames", <<~'RUBY', compiled: 0, calls: 0, iterator_calls: 2, iterator_misses: 2)
  def run(xs)
    sum = 0
    12.times { |i| sum += i }
    xs.each { |x| sum += 60 / x }
    sum
  end
  8.times { p run([1,2,3]) }
  p run([1,2,3.0])
  begin
    run([2,3,0])
  rescue ZeroDivisionError => e
    p e.backtrace_locations.first(4).map { |loc| [loc.label, loc.lineno] }
  end
  p run([4,5,6])
RUBY

check("caller compilation leaves side effects and nonlocal exits in Ruby", <<~'RUBY', compiled: 0, calls: 0, iterator_kernels: 0)
  def run(xs)
    total = 0
    3.times { |i| xs << i }
    xs.each { |i| break if i > 1; total += i }
    total
  end
  items = []
  10.times { p run(items) }
  p items
RUBY

check("warmed iterator callers yield to tracing", <<~'RUBY', compiled: 0, calls: 0, iterator_calls: 1)
  def run(n)
    sum = 0
    n.times { |i| sum += i + 1 }
    sum
  end
  8.times { run(12) }
  events = 0
  trace = TracePoint.new(:b_call) { events += 1 }
  trace.enable
  result = run(5)
  trace.disable
  p [result, events]
RUBY

check("copy policy probes sharing again after a burst of writes", <<~'RUBY', compiled: 0, calls: 0, shared_copies: 66, detachments: 64, eager_copies: 256)
  a = (0...300).to_a
  64.times do |i|
    b = a.dup
    b[0] = i
  end
  256.times { a.dup }
  c = a.dup
  d = a.dup
  p [a[0], c[0], c.equal?(d), d[-1]]
RUBY

check("array and integer iterator frame owners preserve the base label", <<~'RUBY', compiled: 0, calls: 0)
  1.times do
    [1].each do
      p caller_locations(1, 3).map { |loc| [loc.label, loc.base_label] }
    end
  end
RUBY

check("large copies transfer storage even after a range read", <<~'RUBY', compiled: 0, calls: 0, storage_transfers: 1, bulk_copies: 0, shared_copies: 3, detachments: 2)
  a = Array.new(70_000, 3)
  a[1] = 4
  a[-1] = 8
  head = a.first(2)
  tail = a.last(2)
  part = a[1, 2]
  b = a.dup
  c = b.dup
  a[1] = 5
  b[-1] = 9
  GC.start
  d = c.dup
  p [head, tail, part, a[1], b[1], c[-1], d[1], d[-1], d.size]
RUBY

check("evicted owners stay live through sibling views and collection", <<~'RUBY', compiled: 0, calls: 0, storage_transfers: 5, shared_copies: 10, bulk_copies: 0, detachments: 5)
  copies = []
  5.times do |i|
    a = Array.new(303, [i])
    a.shift
    copies << a.dup
  end
  a = nil
  GC.start
  copies.each do |b|
    c = b.dup
    b[0] = :changed
    p [c[0], c[-1].equal?(b[-1]), c.size]
  end
RUBY

check("inline storage is promoted once and detaches on either side", <<~'RUBY', compiled: 0, calls: 0, bulk_copies: 2, storage_transfers: 0, shared_copies: 3, detachments: 2)
  a = Array[*(0...301).to_a]
  a.shift
  b = a.dup
  c = b.clone
  d = a.dup
  a[1] = -1
  b[2] = -2
  p [a[1], b[1], c[2], d[2], c.size, d.last]
RUBY

check("index coercion can share storage immediately before a write", <<~'RUBY', compiled: 0, calls: 0, storage_transfers: 2, shared_copies: 2, detachments: 2)
  a = (0...303).to_a
  copies = []
  key = Object.new
  key.define_singleton_method(:to_int) { copies << a.dup; 1 }
  a[key] = 12
  a.slice!(key)
  p [a[1], copies[0][1], copies[1][1], copies[1].size]
RUBY

check("compaction detaches after a filter block publishes a copy", <<~'RUBY', compiled: 0, calls: 0, shared_copies: 1, detachments: 1)
  a = (0...300).to_a
  saved = nil
  a.delete_if do |i|
    saved = a.dup if i == 1
    i == 0
  end
  p [a.first, saved.first, saved.last, saved.size]
RUBY

check("a shuffle generator can write to a dup during the first draw", <<~'RUBY', compiled: 0, calls: 0, shared_copies: 1, detachments: 2)
  a = (0...300).to_a
  saved = nil
  rng = Object.new
  rng.define_singleton_method(:rand) do |n|
    if n == 300
      saved = a.dup
      saved[1] = :changed
    end
    0
  end
  a.shuffle!(random: rng)
  p [a.first, a.last, saved.first, saved[1], saved.last]
RUBY

check("dup lookup is invalidated when Array changes under a warm caller", <<~'RUBY', compiled: 0, calls: 0, shared_copies: 2, storage_transfers: 1)
  def copy(a)
    a.dup
  end
  a = Array.new(300, 5)
  p [copy(a).length, copy(a).last]
  class Array
    def dup
      :changed
    end
  end
  p copy(a)
RUBY

check("a read-only block can discard the dup header", <<~'RUBY', compiled: 0, calls: 0, virtual_copies: 96, shared_copies: 0)
  def total(source)
    sum = 2
    48.times do
      copy = source.dup
      sum += copy[1] + copy.length + copy[-1]
    end
    sum
  end
  a = (0...320).to_a
  a.shift
  p total(a)
  a[1] = -12
  a << 4096
  p total(a.freeze)
RUBY

check("a dup assigned into a capture must materialize", <<~'RUBY', compiled: 0, calls: 0, virtual_copies: 0, shared_copies: 32)
  a = Array.new(300, 7)
  copy = nil
  sum = 0
  32.times do
    copy = a.dup
    sum += copy[-1]
  end
  copy[0] = 5
  p [sum, a.first, copy.first, a.equal?(copy)]
RUBY

check("guarded reads retry without publishing a partial sum", <<~'RUBY', compiled: 0, calls: 0, row_reads: 32, block_misses: 3)
  def read(rows)
    total = 0
    rows.each { |a| total += a[0] + a[-1] }
    total
  end
  rows = Array.new(32, [2, 3])
  p read(rows)
  rows[21] = [2, 0.5]
  p read(rows)
  rows[21] = [2**60, 1]
  p read(rows)
  rows[21] = {0 => 5, -1 => 7}
  p read(rows)
RUBY

check("a nested array reader respects per-row dispatch and shifted starts", <<~'RUBY', compiled: 0, calls: 0, row_reads: 32)
  def read(rows)
    total = 0
    rows.each { |a| total += a.length + a[0] }
    total
  end
  a = [7, 9, 12]
  a.shift
  rows = Array.new(32, a)
  p read(rows)
  def a.length
    10
  end
  p read(rows)
  class Row < Array
    def [](i)
      17
    end
  end
  p read(Array.new(32, Row.new(4)))
RUBY

check("retained copies have independent headers in insertion order", <<~'RUBY', compiled: 0, calls: 0, batch_copies: 128, copy_batches: 2)
  def interleave(left, right)
    result = [:start]
    32.times do
      result << left.dup
      result << right.dup
    end
    result
  end
  a = Array.new(300, [])
  b = Array.new(300, 9)
  z = interleave(a, b)
  z[1][0] << :x
  z[2][0] = :written
  z[3].shift
  p [z.first, z.size, a[0], b[0], z[1].size, z[3].size, z[4][0], z[1].equal?(z[3])]
  z = interleave(b, a)
  p [z[1][0], z[2][0], z[-1].equal?(a)]
RUBY

check("a late override rejects a copy batch before the first append", <<~'RUBY', compiled: 0, calls: 0, batch_copies: 32)
  def duplicate(rows)
    out = []
    rows.each { |row| out << row.dup }
    out
  end
  rows = Array.new(32, Array.new(300, 1))
  p duplicate(rows).size
  last = Array.new(300, 3)
  def last.dup
    :changed
  end
  rows[31] = last
  out = duplicate(rows)
  p [out.size, out.last]
RUBY

check("an aliased append target grows between duplicates", <<~'RUBY', compiled: 0, calls: 0, batch_copies: 0)
  a = Array.new(256, nil)
  32.times { a << a.dup }
  p [a.size, a[256].size, a[-1].size, a[-1][256].equal?(a[256])]
RUBY

check("copy batches recheck receiver methods and ivars", <<~'RUBY', compiled: 0, calls: 0, batch_copies: 32)
  def collect(a)
    out = []
    32.times { out << a.dup }
    out
  end
  a = Array.new(256, 0)
  p collect(a).length
  a.instance_variable_set(:@x, 9)
  p collect(a).last.instance_variable_get(:@x)
  class Array
    def dup
      12
    end
  end
  p collect(a).first
RUBY

check("column writes detach shared rows and preserve repeated receiver order", <<~'RUBY', compiled: 0, calls: 0, row_writes: 64, batch_copies: 32)
  def write(rows)
    32.times { |i| rows[i][1] = i + 5 }
  end
  a = Array.new(300, 8)
  rows = []
  32.times { rows << a.dup }
  p [write(rows), a[1], rows[0][1], rows[-1][1]]
  write(Array.new(32, a))
  p [a[1], rows[0][1]]
RUBY

check("late frozen rows and overrides preserve Ruby write order", <<~'RUBY', compiled: 0, calls: 0, row_writes: 32)
  def write(rows)
    32.times { |i| rows[i][0] = i + 1 }
  end
  rows = Array.new(32) { [0] }
  write(rows)
  rows[14] = [0].freeze
  rows[15] = [-1]
  begin
    write(rows)
  rescue FrozenError
    p [rows[13], rows[14], rows[15]]
  end
  a = [0]
  def a.[]=(k, v)
    self << v
  end
  rows[14] = a
  write(rows)
  p [rows[14], rows[15]]
RUBY

check("a warmed read-only copy caller rechecks count, types and lookup", <<~'RUBY', compiled: 0, calls: 0, iterator_calls: 3, virtual_copies: 320)
  def read(xs, count)
    sum = 7
    count.times do
      copy = xs.dup
      sum += copy[-1] + copy.size
    end
    sum
  end
  xs = Array.new(256, 4)
  10.times { p read(xs, 32) }
  p read(xs, -1)
  xs[-1] = 1.5
  p read(xs, 3)
  def xs.dup
    [5]
  end
  p read(xs, 2)
RUBY

check("a warmed copy producer preserves fresh arrays and overridden append", <<~'RUBY', compiled: 0, calls: 0, iterator_calls: 3, batch_copies: 320)
  def produce(xs, n)
    out = []
    n.times { out << xs.dup }
    out
  end
  xs = Array.new(320, 8)
  10.times { p produce(xs, 32).length }
  class Array
    def <<(x)
      push(:intercepted)
    end
  end
  p produce(xs, 3)
RUBY

check("a warmed column writer preserves a partial prefix on error", <<~'RUBY', compiled: 0, calls: 0, row_writes: 32)
  def store(rows, width)
    32.times { |i| rows[i][1] = 120 / (width - i) }
  end
  rows = Array.new(32) { [0, 0] }
  store(rows, 50)
  begin
    store(rows, 18)
  rescue ZeroDivisionError
    p [rows[17][1], rows[18][1], rows[19][1]]
  end
RUBY

check("native view batches preserve identity, shifted starts and sibling isolation", <<~'RUBY', compiled: 0, calls: 0, header_batches: 2, native_headers: 64)
  a = (0..300).to_a
  b = (300..600).to_a
  a.shift
  b.shift
  out = [:prefix]
  32.times { out << a.dup; out << b.dup }
  out[1][0] = -42
  a[0] = 73
  b.shift
  p [out[0], out.size, out[1][0], out[2][0], out[3][0], out[-1][-1], out[2].equal?(out[4])]
RUBY

check("a compiled copy caller specializes the written prefix", <<~'RUBY', compiled: 2, calls: 0, copy_loops: 2, copy_runs: 7, private_copies: 58)
  def siblings(src, n)
    result = []
    n.times { result << src.dup }
    result
  end
  def total(xs, n, changes)
    rows = siblings(xs, n)
    changes.times { |i| rows[i][1] = 2 * i + 5 }
    s = xs[1]
    rows.each { |row| s += row[1] + row[-1] }
    s
  end
  a = (0..300).to_a
  a.shift
  7.times { p total(a, 32, 8) }
  [0, 8, 1, 17, 32, 0, 0].each { |k| p total(a, 32, k) }
  p [a[0], a[1], a[-1]]
RUBY

check("a compiled producer rechecks a replaced helper and array dispatch", <<~'RUBY', compiled: 1, calls: 0, copy_runs: 3)
  def siblings(src)
    result = []
    32.times { result.push(src.dup) }
    result
  end
  def read(src)
    rows = siblings(src)
    s = 5
    rows.each { |v| s += v[0] + v[-1] }
    s
  end
  a = Array.new(300, 2)
  10.times { p read(a) }
  def a.dup
    [8, 5]
  end
  p read(a)
  def siblings(src)
    [[54, 4]]
  end
  p read(a)
RUBY

check("compiled copies from multiple sources respect guards on every input", <<~'RUBY', compiled: 1, calls: 0, copy_runs: 4)
  def sum(left, right)
    rows = []
    16.times { rows << left.dup; rows << right.dup }
    s = 5
    rows.each { |row| s += row.length + row[-1] }
    s
  end
  a = Array.new(300, 3)
  b = Array.new(301, 4)
  10.times { p sum(a, b) }
  p sum(a, a)
  p sum(a, [6])
  b[-1] = 0.5
  p sum(a, b)
  b[-1] = 2 ** 50
  p sum(a, b)
  def b.dup
    [42]
  end
  p sum(a, b)
RUBY

check("a compiled row producer resolves owners again after a late override", <<~'RUBY', compiled: 1, calls: 0, copy_runs: 3)
  def read(inputs)
    rows = []
    inputs.each { |x| rows << x.dup }
    total = 0
    rows.each { |row| total += row[1] }
    total
  end
  a = Array.new(16) { |i| Array.new(300, i) }
  10.times { p read(a) }
  def a.last_override
    42
  end
  p read(a)
  b = a.dup
  last = b.last
  def last.dup
    [42, -5]
  end
  p read(b)
RUBY

check("a failed private write can replay a raising block", <<~'RUBY', compiled: 1, calls: 0, copy_runs: 3)
  def sum(src, changes)
    rows = []
    32.times { rows << src.dup }
    changes.times { |i| rows[i][1] = 100 / (11 - i) }
    s = 0
    rows.each { |row| s += row[1] }
    s
  end
  a = Array.new(300, 9).freeze
  10.times { p sum(a, 8) }
  begin
    sum(a, 16)
  rescue ZeroDivisionError
    p [:failed, a[1]]
  end
RUBY


check("lookup cache tracks class and module changes across call sites", <<~'RUBY', compiled: 0, calls: 0)
  class Parent
    def initialize; @n = 2; end
    def original; @n; end
    def method_missing(name, *args); :missing; end
  end
  class Child < Parent; end
  x = Child.new
  p [x.original, x.original, x.extra, x.extra, x.respond_to?(:extra)]
  class Parent
    def initialize; @n = 4; end
    def extra; 10; end
    alias old original
    def original; @n + 1; end
  end
  p [x.original, x.old, x.extra, x.respond_to?(:extra), Child.new.original]
  module Added
    def extra; 11; end
  end
  class Child
    include Added
    def extra; 12; end
  end
  p x.extra
  class Child; remove_method :extra; end
  p x.extra
  module First
    def extra; 13; end
  end
  class Child; prepend First; end
  p [x.extra, x.is_a?(Added), x.is_a?(First), x.is_a?(Parent)]
  def x.extra; 14; end
  p [x.extra, Child.new.extra]
  class Child; undef_method :original; end
  p [x.original, x.respond_to?(:original)]
  class Parent
    def live; 17; end
  end
  p [x.respond_to?(:live), x.live]
  class Parent; private :live; end
  p [x.respond_to?(:live), x.respond_to?(:live,true), x.send(:live)]
  class Parent; public :live; end
  p [x.respond_to?(:live), x.live]
  class Parent; def self.live; 19; end; end
  p [Child.live, Child.new.live]
  class Parent; def self.live; 20; end; end
  p [Child.live, Child.new.live]
  module Ext; def more; 35; end; end
  p x.more
  x.extend Ext
  p [x.more, Child.new.more, x.is_a?(Ext)]
  class Child; define_method(:live) { 44 }; end
  p [x.live, x.send("live")]
  module Ref
    refine Parent do
      def old; 52; end
    end
  end
  def before_ref(o); o.old; end
  p before_ref(x)
  using Ref
  p [x.old, before_ref(x)]
RUBY
