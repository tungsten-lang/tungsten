# Measure peak resident memory in a fresh process for each sample.
# Run with 20000 12 1 for a fixed site or 20000 12 2 for alternating sites.
# Hold every exception while inspecting just the first and last traces.
def descend(n, variant)
  if n == 0
    raise ArgumentError, "stored" if variant == 0
    raise ArgumentError, "stored"
  end
  descend(n - 1, variant)
end

def retain(n, depth, sites)
  i = 0
  errors = []
  while i < n
    begin
      descend(depth, i % sites)
    rescue ArgumentError => fault
      errors << fault
    end
    i += 1
  end
  errors
end

n, depth, sites = ARGV.map(&:to_i)
unless n && n >= 2 && depth && depth >= 0 && (sites == 1 || sites == 2)
  raise ArgumentError, "expected a count >= 2, depth >= 0 and 1 or 2 raise sites"
end
errors = retain(n, depth, sites)
raise "wrong count" unless errors.size == n
raise "aliased" if errors.first.equal?(errors.last)
a = errors.first.backtrace_locations
b = errors.last.backtrace_locations
raise "missing frames" unless a.size == depth + 3 && b.size == depth + 3
raise "wrong sites" unless (a.first.lineno == b.first.lineno) == ((n - 1) % sites == 0)
puts errors.size
