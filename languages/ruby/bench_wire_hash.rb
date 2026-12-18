# Run under CRuby after bench_wire.rb. Reuse the exact same engines,
# warmups and run counts. Keep batch timings separate from single calls.
require_relative "bench_suite"

def program(stride, origin)
  lookup = stride == 1 ? "i & 1023" : "(i & 1023) * #{stride} - #{origin}"
  <<~GUEST
    def touch(h, n)
      i = 0
      sum = 0
      while i < n
        k = #{lookup}
        x = h[k] + 1
        h[k] = x
        sum += x
        i += 1
      end
      sum
    end

    warmup, n, samples = ARGV.map { |v| Integer(v) }
    batch = n == 32 ? 32 : 1
    h = {}
    1024.times { |i| h[i * #{stride} - #{origin}] = 0 }
    visits = (n + 1023) / 1024
    warmup.times do |r|
      raise "warmup" unless touch(h, n) == n * (2 * visits * r + visits + 1) / 2
    end
    samples.times do |sample|
      sum = 0
      start = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID, :nanosecond)
      batch.times { sum += touch(h, n) }
      elapsed = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID, :nanosecond) - start
      first = warmup + batch * sample
      raise "checksum" unless sum == n * batch * (visits * (2 * first + batch) + 1) / 2
      puts [sample, sum, elapsed].join("\\t")
    end
    1024.times do |i|
      expected = i < n ? visits * (warmup + samples * batch) : 0
      raise "state" unless h[i * #{stride} - #{origin}] == expected
    end
    raise "size" unless h.size == 1024
  GUEST
end

dir, main = ARGV
abort "Usage: ruby bench_wire_hash.rb NEW_DIR WIRE_RESULTS_DIR" unless main && !File.exist?(dir)
config = JSON.parse(File.read(File.join(main, "config.json")))
commands = config.fetch("commands")
samples = config.fetch("samples") + 3
FileUtils.mkdir_p(dir)
layouts = {"consecutive"=>[1, 0], "spaced"=>[3, 37], "wide"=>[4099, 37]}
layouts.each { |key, args| File.write("#{dir}/#{key}.rb", program(*args)) }
jobs = layouts.keys.product([32, 16_384])
times = jobs.to_h { |job| [job, commands.transform_values { [] }] }
env = {"RUBY_YJIT_ENABLE"=>nil, "RUBY_ZJIT_ENABLE"=>nil, "RUBYOPT"=>nil, "TUNGSTEN_RUBY_MAX_STEPS"=>nil}
env["TUNGSTEN_RUBY_WIRE_THRESHOLD"] = nil
config.fetch("runs").times do |pass|
  jobs.rotate(pass).each do |layout, n|
    batch = n == 32 ? 32 : 1
    order = commands.keys.rotate(pass + jobs.index([layout, n]))
    order.reverse! if pass.odd?
    order.each do |key|
      mode = config.fetch("modes").fetch(key)
      warmup = config.fetch("warmups").fetch(key)
      out, log = capture(env.merge("TUNGSTEN_RUBY_WIRE"=>mode), *commands.fetch(key),
                         "#{dir}/#{layout}.rb", warmup.to_s, n.to_s, samples.to_s)
      file = "#{dir}/#{pass + 1}-#{layout}-#{n}-#{key}"
      File.write("#{file}.tsv", out)
      File.write("#{file}.log", log) unless log.empty?
      if mode == "stats"
        # The remaining-work estimate excludes hash lookups.
        total = samples * batch - (n == 32 ? 16 : 2)
        expected = "compiled=1 calls=#{total} misses=0 rejected=0 "
        abort "#{file}: #{log}" unless log.include?(expected)
        abort "#{file}: #{log}" unless log.include?("hashed=2 reused=1 indexes=1 restored=0")
        if key == "wire"
          blocks = batch > 1 ? samples : 0
          abort "#{file}: #{log}" unless log.match?(/\bblocks=#{blocks}\b/)
        end
      end
      values = out.lines.map { |line| Integer(line.split("\t").last) }
      abort "Bad timing in #{file}" unless values.size == samples && values.all?(&:positive?)
      times[[layout, n]][key] << median(values.drop(3)) / batch / 1000
    end
  end
  warn "pass #{pass + 1}/#{config.fetch('runs')}"
end

write_paired_ratios(dir, times, "wire")
puts ["layout", "updates", *commands.keys.map { |k| "#{k}_us" }].join("\t")
times.each do |(layout, n), by_engine|
  puts [layout, n, *by_engine.values.map { |v| median(v) }].join("\t")
end
