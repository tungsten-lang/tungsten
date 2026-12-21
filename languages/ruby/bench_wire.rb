# ruby languages/ruby/bench_wire.rb DIR build/tungsten-ruby [--calls] [label=command ...]
# One process per loop and engine. Keep the first two VM calls, the call
# that compiles, and every subsequent native timing in the raw results.
# The optional previous=path argument runs the preceding WIRE release
# with inline fields. The --calls driver accepts fixed=path
# to force the current release through the third-call compilation policy.
require_relative "bench_suite"

dir, runner, *extra = ARGV
callbacks = extra.delete("--calls")
abort "Supply a new directory and a native Ruby runner" unless runner && !File.exist?(dir)
runs = Integer(ENV.fetch("RUNS", "7"))
samples = Integer(ENV.fetch("SAMPLES", "13"))
abort "Invalid counts" if runs < 1 || samples < 1
commands = {"vm" => [runner], "wire" => [runner]}
extra.each do |arg|
  key, cmd = arg.split("=", 2)
  abort "Bad engine #{arg}" if !cmd || !key.match?(/\A[\w-]+\z/) || commands.key?(key)
  abort "fixed= requires --calls" if key == "fixed" && !callbacks
  commands[key] = Shellwords.split(cmd)
end
numeric = %w[sum stride affine squares masks quotients float_sum mandelbrot]
indexed = %w[array_sum array_dot array_update inline_array]
inlined = %w[inline_sum inline_array]
fields = %w[ivar receiver calls]
hashed = %w[hash_read histogram]
loops = numeric + (indexed | inlined) + fields + %w[forward] + hashed
inlined += %w[receiver calls forward]
text = %w[append append_value decimal]
jobs = loops + text + %w[sizes]
dynamic = %w[dynamic readers mutating delegating]
branches = {"conditional"=>2, "joined_branch"=>2, "early"=>4, "flip"=>2}
nested = {"indirect"=>2, "relay"=>4, "nested_branch"=>2, "policy"=>2, "nested_write"=>2, "opaque"=>2}
if callbacks
  jobs = %w[points pairs tables strings frequent sparse alternating] + dynamic + branches.keys + nested.keys +
         %w[checkpoints joined escaping linked changing observed growing]
end
FileUtils.mkdir_p(dir)
program = File.join(dir, "bench_runtime.rb")
FileUtils.cp(File.join(__dir__, "bench_runtime.rb"), program)
if callbacks
  File.open(program, "a") { |io| io.puts "\n", File.read(File.join(__dir__, "bench_wire_calls.rb")) }
end
env = {"RUBY_YJIT_ENABLE"=>nil, "RUBY_ZJIT_ENABLE"=>nil, "RUBYOPT"=>nil, "TUNGSTEN_RUBY_MAX_STEPS"=>nil}
env["TUNGSTEN_RUBY_WIRE_THRESHOLD"] = nil
versions = commands.transform_values { |cmd| capture(env, *cmd, "--version").join.strip }
# Keep Tungsten's compilation call visible. Allow other JITs to warm up
# before collecting the same number of samples from every engine.
warmups = versions.transform_values { |version| version.start_with?("tungsten-ruby ") ? 0 : 100 }
modes = commands.keys.to_h { |key| [key, %w[wire previous fixed].include?(key) ? "stats" : "0"] }
config = {commands: commands, versions: versions, samples: samples, runs: runs, warmups: warmups, modes: modes}
config[:thresholds] = {"fixed"=>3} if modes.key?("fixed")
File.write("#{dir}/config.json", JSON.pretty_generate(config) + "\n")
answers = {}
times = jobs.to_h { |job| [job, commands.transform_values { [] }] }
third = jobs.to_h { |job| [job, []] }
runs.times do |pass|
  path = "#{dir}/#{pass + 1}"
  Dir.mkdir(path)
  jobs.rotate(pass).each do |job|
    order = commands.keys.rotate(pass + jobs.index(job))
    order.reverse! if pass.odd?
    order.each do |key|
      mode = modes.fetch(key)
      settings = env.merge("TUNGSTEN_RUBY_WIRE"=>mode)
      settings["TUNGSTEN_RUBY_WIRE_THRESHOLD"] = "3" if key == "fixed"
      out, log = capture(settings, *commands.fetch(key),
                         program, "--cpu", (samples + 3).to_s, warmups.fetch(key).to_s, job)
      file = "#{path}/#{job}-#{key}"
      File.write("#{file}.tsv", out)
      File.write("#{file}.log", log) unless log.empty?
      if mode == "stats"
        previous = key == "previous"
        nested_leaf = nested.key?(job)
        field_leaf = dynamic.include?(job) || branches.key?(job) || nested_leaf
        leaf = field_leaf || %w[frequent sparse alternating].include?(job)
        expected = "ruby-wire compiled=1 calls=#{samples + 1} misses=0 "
        abort "#{job} unexpected execution path: #{log}" unless log.include?(expected)
        counts = {integer_methods: job == "opaque" ? 1 : 0, size_vectors: job == "sizes" ? 1 : 0,
                  literal_buffers: %w[pairs tables checkpoints].include?(job) ? 1 : 0}
        if callbacks || text.include?(job)
          arrays = %w[pairs checkpoints].include?(job)
          objects = %w[points escaping linked].include?(job)
          texts = {"strings"=>3, "joined"=>4, "append"=>1, "append_value"=>1, "decimal"=>1,
                   "changing"=>1, "observed"=>2, "growing"=>3}
          sites = texts.fetch(job, 0)
          inline_fields = !previous || log.include?("compact_new=")
          batched = %w[append append_value observed].include?(job) || (inline_fields && job == "growing")
          counts[:bounded] = 1 if !previous && job == "sparse"
          if inline_fields
            counts[:compact_new] = objects ? 1 : 0
            counts[:receiver_choices] = field_leaf || job == "alternating" ? 1 : 0
            counts[:observed] = %w[observed growing].include?(job) ? 1 : 0
          end
          counts.update(call_loops: 0, callbacks: 0,
                    allocations: arrays ? 1 : 0, array_reads: job == "pairs" ? 2 : 0,
                    direct_sends: 0, constructors: 0,
                    native_new: objects ? 1 : 0, native_readers: job == "points" ? 2 : 0,
                    native_text: sites, avoided: 0)
          targets = field_leaf || job == "alternating" ? 2 : 1
          branching = nested_leaf && %w[indirect nested_branch opaque].include?(job)
          counts[:leaf_branches] = branching ? 2 : branches.fetch(job, 0)
          counts[:leaf_nested] = nested_leaf ? nested.fetch(job) : 0
          counts.update(scalar: %w[points escaping].include?(job) ? 1 : 0,
                        leaf_sends: leaf ? 1 : 0, leaf_targets: leaf ? targets : 0, fields: field_leaf ? 2 : 0,
                        batched: batched ? 1 : 0,
                        keyed: job == "changing" ? 1 : 0,
                        memoized: {"strings"=>2, "joined"=>4, "decimal"=>1}.fetch(job, 0))
        end
        counts.each do |counter, count|
          abort "#{job} unexpected #{counter}: #{log}" unless log.match?(/\b#{counter}=#{count}\b/)
        end
      end
      if key == "wire"
        features = {indexed: indexed + %w[sizes], inlined: inlined, fields: fields + dynamic + branches.keys + nested.keys,
                    hashed: hashed,
                    indexes: %w[hash_read], reused: %w[histogram]}
        features.each do |counter, jobs_with_feature|
          active = log.match?(/\b#{counter}=[1-9]/)
          abort "#{job} unexpected #{counter} count: #{log}" unless active == jobs_with_feature.include?(job)
        end
        third[job] << Integer(out.lines[2].split("\t").last)
      end
      counts = {"warmup"=>3, "samples"=>samples}
      times[job][key] << read_samples("#{file}.tsv", [job], counts, answers).fetch(job)
    end
  end
  warn "pass #{pass + 1}/#{runs}"
end

write_paired_ratios(dir, times, "wire")
puts ["workload", *commands.keys.map { |k| "#{k}_us" }, "vm_over_wire", "wire_third_call_us"].join("\t")
times.each do |job, by_engine|
  us = by_engine.transform_values { |v| median(v) / 1000 }
  ratio = us.fetch("vm") / us.fetch("wire")
  puts [job, *us.values, ratio.round(3), median(third.fetch(job)) / 1000].join("\t")
end
