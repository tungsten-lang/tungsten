# Run with a release build of languages/ruby/cli.w or CRuby.
# Arguments are sample count, warmup count and optional workload names. Each row
# contains the workload, its checked result, and elapsed nanoseconds.
# Prefix the arguments with --cpu to measure process CPU time on a busy host.
class Counter
  def initialize
    @value = 0
  end

  def add(n)
    @value += n
  end

  def value
    @value
  end
end

def calls(n)
  counter = Counter.new
  i = 0
  while i < n
    counter.add(i)
    i += 1
  end
  counter.value
end

class Relay
  def forward(target, n)
    target.combine(n, 1, 2)
  end

  def combine(x, y, z)
    x + y + z
  end
end

def forward(n)
  relay = Relay.new
  total = 0
  i = 0
  while i < n
    total += relay.forward(relay, i)
    i += 1
  end
  total
end

class WireMeter
  attr_reader :value

  def initialize(step)
    @step = step
    @value = 0
  end

  def advance(n)
    @value = 0
    i = 0
    while i < n
      @value += @step
      i += 1
    end
    @value
  end

  def score(i)
    i * @step + 1
  end
end

def receiver_sum(meter, n)
  i = 0
  s = 0
  while i < n
    s += meter.score(i)
    i += 1
  end
  s
end

def hash_read(table, n)
  i = 0
  s = 0
  while i < n
    s += table[i & 255]
    i += 1
  end
  s
end

def fib(n)
  return n if n < 2
  fib(n - 1) + fib(n - 2)
end

def sum_loop(n)
  sum = 0
  i = 0
  while i < n
    sum += i
    i += 1
  end
  sum
end

def affine(n)
  total = 0
  i = 0
  while i < n
    total += i * 3 + 7
    i += 1
  end
  total
end

def squares(n)
  total = 0
  i = 0
  while i < n
    total += i * i
    i += 1
  end
  total
end

def float_sum(n, scale)
  total = 0.0
  i = 0
  while i < n
    total += i * scale
    i += 1
  end
  total
end

def quotients(n, divisor)
  total = 0
  i = -n
  while i < n
    total += i / divisor + i % divisor
    i += 1
  end
  total
end

def masks(n, key)
  total = 0
  i = 0
  while i < n
    total += ((i ^ key) & 255) | 1
    i += 1
  end
  total
end

def stride(n)
  i = -5
  while i <= n
    i += 3
  end
  i
end

def histogram(n)
  counts = Hash.new(0)
  i = 0
  while i < n
    key = i % 100
    counts[key] = counts[key] + 1
    i += 1
  end
  counts[25]
end

def append(n)
  text = +""
  i = 0
  while i < n
    text << "ab"
    i += 1
  end
  text.size
end

def append_value(n, chunk)
  text = +""
  i = 0
  while i < n
    text << chunk
    i += 1
  end
  text.size
end

def array_sum(values)
  total = 0
  i = 0
  while i < values.length
    total += values[i]
    i += 1
  end
  total
end

def array_dot(x, y)
  total = 0.0
  i = 0
  while i < x.size
    total += x[i] * y[i]
    i += 1
  end
  total
end

def array_update(counts, n)
  total = 0
  i = 0
  while i < n
    key = i & 63
    counts[key] = (counts[key] + 1) & 255
    total += counts[key]
    i += 1
  end
  total
end

def weighted(x, scale)
  x * scale + 7
end

def inline_sum(n)
  total = 0
  i = 0
  while i < n
    total += weighted(i, 3)
    i += 1
  end
  total
end

def inline_array(values)
  total = 0
  i = 0
  while i < values.length
    total += weighted(values[i], 3)
    i += 1
  end
  total
end

def index_loop(n)
  counts = Array.new(100, 0)
  i = 0
  while i < n
    key = i % 100
    counts[key] = counts[key] + 1
    i += 1
  end
  counts[25]
end

def sizes(n, values)
  total = 0
  i = 0
  while i < n
    total += values[i % 3].size
    i += 1
  end
  total
end

def parse_numbers(n, fields)
  total = 0
  i = 0
  while i < n
    total += fields[i % 3].to_i
    i += 1
  end
  total
end

def decimal(n, field)
  total = 0
  i = 0
  while i < n
    total += field.to_i
    i += 1
  end
  total
end

def transform(n)
  (1..n).to_a.map { |x| x * 3 + 1 }.select { |x| x % 2 == 0 }.size
end

# Exercise repeated frame reuse with conditionally initialized locals.
def local_call(a, b, c, assign)
  x = a + b if assign
  y = b + c if assign
  z = a + c if assign
  (x || 0) + (y || 0) + (z || 0)
end

def locals(n)
  total = 0
  i = 0
  while i < n
    total += local_call(i, 1, 2, true)
    total += local_call(i, 1, 2, false)
    i += 1
  end
  total
end

def capture(depth, strings)
  if depth == 0
    return strings ? caller(1, 24) : caller_locations(1, 24)
  end
  capture(depth - 1, strings)
end

def backtrace(n, strings)
  total = 0
  i = 0
  while i < n
    frames = capture(24, strings)
    if strings
      raise "wrong caller" unless frames.first.include?("capture") && frames.last.include?("capture")
    else
      raise "wrong frame" unless frames.first.base_label == "capture" && frames.last.base_label == "capture"
    end
    total += frames.size
    i += 1
  end
  total
end

# Mixed workloads use only Ruby built-ins apart from the optional JSON test.
class TreeNode
  def initialize(value, depth)
    @value = value
    if depth > 0
      @left = TreeNode.new(value * 2, depth - 1)
      @right = TreeNode.new(value * 2 + 1, depth - 1)
    end
  end

  def checksum
    return @value unless @left
    @value + @left.checksum + @right.checksum
  end
end

def mandelbrot
  total = 0
  y = 0
  while y < 16
    cy = y / 8.0 - 1.0
    x = 0
    while x < 24
      cx = x / 8.0 - 2.0
      a = 0.0
      b = 0.0
      k = 0
      while k < 24 && a * a + b * b <= 4.0
        next_a = a * a - b * b + cx
        b = 2.0 * a * b + cy
        a = next_a
        k += 1
      end
      total += k
      x += 1
    end
    y += 1
  end
  total
end

def word_counts(text)
  counts = Hash.new(0)
  text.downcase.split.each { |word| counts[word] += 1 }
  counts.keys.sort.map { |word| word + "=" + counts[word].to_s }.join(",")
end

def order_report(lines)
  totals = Hash.new(0)
  lines.each do |line|
    row = line.split(",")
    next if row[3] == "void"
    totals[row[0]] += row[1].to_i * row[2].to_i
  end
  totals.keys.sort.map { |key| key + "=" + totals[key].to_s }.join(",")
end

def sort_checksum(values)
  sorted = values.sort
  sum = 0
  i = 0
  while i < sorted.size
    sum += (i + 1) * sorted[i]
    i += 1
  end
  sum
end

def checked_price(i)
  raise ArgumentError, "negative price" if i < 0
  i
end

def price_total
  sum = 0
  i = -40
  while i < 160
    begin
      sum += checked_price(i)
    rescue ArgumentError
      sum -= 1
    end
    i += 1
  end
  sum
end

def factorial_checksum
  n = 1
  i = 2
  while i <= 150
    n *= i
    i += 1
  end
  n % 1_000_003
end

def log_bytes(lines, pattern)
  total = 0
  lines.each do |line|
    result = pattern.match(line)
    total += result[2].to_i if result && result[1] == "200"
  end
  total
end

def json_roundtrip(source)
  data = JSON.parse(source)
  total = 0
  data.each { |item| total += item["count"] if item["active"] }
  JSON.generate(data).size + total
end

def now_ns
  # The stock mruby build has Time but no Process module.
  return (Time.now.to_f * 1_000_000_000).to_i if RUBY_ENGINE == "mruby"
  Process.clock_gettime(BENCH_CLOCK, :nanosecond)
end

def measure(name, expected)
  return unless ARGV.empty? || ARGV.include?(name)
  # Compile and populate inline caches before starting the clock.
  WARMUP.times { raise name unless yield == expected }
  ROUNDS.times do
    start = now_ns
    result = yield
    elapsed = now_ns - start
    raise name unless result == expected && elapsed > 0
    puts [name, result, elapsed].join("\t")
  end
end

if ARGV.first == "--cpu"
  ARGV.shift
  raise "process CPU clock unavailable" if RUBY_ENGINE == "mruby"
  BENCH_CLOCK = Process::CLOCK_PROCESS_CPUTIME_ID
elsif RUBY_ENGINE != "mruby"
  BENCH_CLOCK = Process::CLOCK_MONOTONIC
end
ROUNDS = Integer(ARGV.shift || "5")
WARMUP = Integer(ARGV.shift || "1")
measure("calls", 49_995_000) { calls(10_000) }
measure("fib", 46_368) { fib(24) }
measure("sum", 19_999_900_000) { sum_loop(200_000) }
measure("histogram", 100) { histogram(10_000) }
measure("append", 40_000) { append(20_000) }
measure("transform", 5_000) { transform(10_000) }
measure("forward", 50_025_000) { forward(10_000) }

# Request these explicitly to keep the default comparison portable to mruby.
if ARGV.include?("ivar") || ARGV.include?("receiver")
  meter = WireMeter.new(3)
  measure("ivar", 60_000) { meter.advance(20_000) }
  raise "ivar state" if ARGV.include?("ivar") && meter.value != 60_000
  measure("receiver", 599_990_000) { receiver_sum(meter, 20_000) }
end
if ARGV.include?("hash_read")
  table = {}
  256.times { |i| table[i] = i - 100 }
  measure("hash_read", 450_560) { hash_read(table, 16_384) }
end
measure("affine", 15_000_550_000) { affine(100_000) } if ARGV.include?("affine")
measure("squares", 41_665_416_675_000) { squares(50_000) } if ARGV.include?("squares")
measure("float_sum", 24_997_500.0) { float_sum(10_000, 0.5) } if ARGV.include?("float_sum")
measure("quotients", 100_000) { quotients(20_000, 7) } if ARGV.include?("quotients")
if ARGV.include?("array_sum") || ARGV.include?("inline_array")
  values = Array.new(8192) { |j| (j & 255) - 100 }
  measure("array_sum", 225_280) { array_sum(values) }
  measure("inline_array", 733_184) { inline_array(values) }
end
if ARGV.include?("array_dot")
  x = Array.new(4096) { |j| (j % 8) * 0.25 }
  y = Array.new(4096) { |j| j % 7 - 3 }
  measure("array_dot", 1.75) { array_dot(x, y) }
end
if ARGV.include?("array_update")
  counts = Array.new(64, 0)
  # Each call cycles every counter through all 256 values and back to zero.
  measure("array_update", 2_088_960) { array_update(counts, 16_384) }
  raise "array_update state" unless counts == Array.new(64, 0)
end
measure("inline_sum", 3_750_275_000) { inline_sum(50_000) } if ARGV.include?("inline_sum")
measure("masks", 1_278_592) { masks(10_000, 37) } if ARGV.include?("masks")
measure("stride", 599_998) { stride(599_996) } if ARGV.include?("stride")
measure("locals", 100_050_000) { locals(10_000) } if ARGV.include?("locals")
measure("backtrace", 2_400) { backtrace(100, false) } if ARGV.include?("backtrace")
measure("caller", 2_400) { backtrace(100, true) } if ARGV.include?("caller")
measure("append_value", 40_000) { append_value(20_000, "ab") } if ARGV.include?("append_value")
measure("index", 100) { index_loop(10_000) } if ARGV.include?("index")
measure("sizes", 24_000) { sizes(12_000, [[1], {a: 1, b: 2}, "abc"]) } if ARGV.include?("sizes")
measure("parse", 49_400_000) { parse_numbers(12_000, ["12345", " -17", "22ms"]) } if ARGV.include?("parse")
measure("decimal", -12_345_678_900_000) { decimal(10_000, " -1234567890ms") } if ARGV.include?("decimal")
if ARGV.include?("fields")
  fields = ["  -0d12_345 items", "+9876543210ms", "0000000000000000000045"]
  measure("fields", 4_938_265_455_000) { parse_numbers(1_500, fields) }
end
measure("trees", 130816) { TreeNode.new(1, 8).checksum } if ARGV.include?("trees")
measure("mandelbrot", 4044) { mandelbrot } if ARGV.include?("mandelbrot")
measure("factorial", 502634) { factorial_checksum } if ARGV.include?("factorial")
measure("rescue", 12680) { price_total } if ARGV.include?("rescue")
if ARGV.include?("words")
  text = "Ruby on Tungsten and ruby on Rails run Ruby code and tests " * 32
  measure("words", "and=64,code=32,on=64,rails=32,ruby=96,run=32,tests=32,tungsten=32") { word_counts(text) }
end
if ARGV.include?("orders")
  lines = ["apples,3,120,paid", "pears,2,155,paid", "apples,1,120,void", "pears,1,100,paid", "plums,4,65,paid"] * 32
  measure("orders", "apples=11520,pears=13120,plums=8320") { order_report(lines) }
end
if ARGV.include?("sort")
  input = (1..2048).map { |i| (i * 7919) % 2003 }
  measure("sort", 2_801_719_985) { sort_checksum(input) }
end
if ARGV.include?("regexp")
  pattern = Regexp.new("^GET /[a-z]+ ([0-9]+) ([0-9]+)$")
  logs = ["GET /home 200 1024", "GET /news 304 0", "GET /help 200 45", "invalid"] * 32
  measure("regexp", 34208) { log_bytes(logs, pattern) }
end
if ARGV.include?("json")
  require "json"
  records = ['{"name":"pear","active":true,"count":5}', '{"name":"apple","active":false,"count":12}'] * 16
  source = "[" + records.join(",") + "]"
  measure("json", 1409) { json_roundtrip(source) }
end
