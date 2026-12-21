# Run with a release CLI or CRuby. Accepts --cpu, the sample count,
# the warmup count and optional workload names, like bench_runtime.rb.
# Each loop executes 200 iterations. Report nanoseconds per invocation
# including the checked yield. The harness control measures a constant.
def checked_price(i)
  raise ArgumentError, "negative price" if i < 0
  i
end

def no_lines(i)
  raise ArgumentError, "negative price", [] if i < 0
  i
end

def plain
  sum = i = 0
  while i < 200
    sum += checked_price(i)
    i += 1
  end
  sum
end

def price_range(i, stop)
  sum = 0
  while i < stop
    begin
      sum += checked_price(i)
    rescue ArgumentError
      sum -= 1
    end
    i += 1
  end
  sum
end

def no_trace(i, stop)
  sum = 0
  while i < stop
    begin
      sum += no_lines(i)
    rescue ArgumentError
      sum -= 1
    end
    i += 1
  end
  sum
end

def trace_read(i, stop)
  sum = 0
  while i < stop
    begin
      sum += checked_price(i)
    rescue ArgumentError => e
      sum -= 1 if e.backtrace.first
    end
    i += 1
  end
  sum
end

def location_read(i, stop)
  sum = 0
  while i < stop
    begin
      sum += checked_price(i)
    rescue ArgumentError => e
      sum -= 1 if e.backtrace_locations.first
    end
    i += 1
  end
  sum
end

def both_read(i, stop)
  sum = 0
  while i < stop
    begin
      sum += checked_price(i)
    rescue ArgumentError => e
      sum -= 1 if e.backtrace.first == e.backtrace_locations.first.to_s
    end
    i += 1
  end
  sum
end

def retain(i, stop)
  errors = []
  while i < stop
    begin
      checked_price(i)
    rescue ArgumentError => e
      errors << e
    end
    i += 1
  end
  errors.size
end

# Change the top frame on every exception while keeping the same caller.
def alternate_price(i)
  if i < 0
    raise ArgumentError, "odd" if i % 2 == 1
    raise ArgumentError, "even"
  end
  i
end

def alternate(i, stop)
  errors = []
  while i < stop
    begin
      alternate_price(i)
    rescue ArgumentError => e
      errors << e
    end
    i += 1
  end
  errors.size
end

def relay(i)
  checked_price(i)
end

def two_deep(i)
  relay(i)
end

def deep(i, stop)
  sum = 0
  while i < stop
    begin
      sum += two_deep(i)
    rescue ArgumentError
      sum -= 1
    end
    i += 1
  end
  sum
end

def ratio(i)
  12 / i
end

def divisors(n)
  sum = i = 0
  while i < n
    begin
      sum += ratio(i % 5)
    rescue ZeroDivisionError
      sum -= 1
    end
    i += 1
  end
  sum
end

def constant
  12680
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
  # Aggregate sub-microsecond cases on the microsecond process clock.
  repeats = name.start_with?("read_") || name == "retain" || name == "alternate" ? 1 : 20
  repeats = 1024 if name == "harness"
  ROUNDS.times do
    start = now_ns
    if repeats == 1
      result = yield
    else
      i = 0
      while i < repeats
        result = yield
        raise "incorrect #{name} result #{result}" unless result == expected
        i += 1
      end
    end
    elapsed = (now_ns - start) / repeats
    raise "incorrect #{name} result #{result}" unless result == expected
    raise "timer resolution #{name}" unless elapsed > 0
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
WARMUP = Integer(ARGV.shift || "5")
measure("plain", 19900) { plain }
measure("never", 19900) { price_range(0, 200) }
measure("forty", 12680) { price_range(-40, 160) }
measure("two_hundred", -200) { price_range(-200, 0) }
measure("empty_trace", 12680) { no_trace(-40, 160) }
measure("retain", 40) { retain(-40, 160) }
measure("alternate", 40) { alternate(-40, 160) }
measure("read_trace", 12680) { trace_read(-40, 160) }
measure("read_locations", 12680) { location_read(-40, 160) }
measure("read_both", 12680) { both_read(-40, 160) }
measure("harness", 12680) { constant }
measure("deep", 12680) { deep(-40, 160) }
measure("divisors", 960) { divisors(200) }
