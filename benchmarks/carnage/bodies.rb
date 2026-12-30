# frozen_string_literal: true

# Adapted from the incremental-entry-wire-3bf192d6e prototype. Each variant
# uses the same absolute source paths and its own cache. The printed sum
# checks all functions, including the callers of a changed imported helper.
require_relative "feedback"
BEFORE = ENV.fetch("BASELINE", "#{ROOT}/build/carnage/baseline/bin/tungsten")
$stdout.sync = true

def program(count, edit, dep, stride)
  factor = "-> adjustment(x) (i64) i64\n  x * #{dep} + 5\n"
  File.write("factor.w", factor) unless File.exist?("factor.w") && File.read("factor.w") == factor
  code = +"use factor\n"
  expected = 0
  count.times do |i|
    scale = i == count / 2 ? edit : i + 7
    argument = "value + #{i + 1}"
    imported = (i % stride).zero?
    expr = imported ? "adjustment(#{argument})" : "(#{argument}) * 17 + 5"
    code << <<~W
      -> pipeline_#{i}(value) (i64) i64
        x = #{expr}
        y = (x * #{scale}) + (x >> 2)
        if (y & 31) == 0
          return y - x
        y + x * #{i + 1}
    W
    x = (23 + i + 1) * (imported ? dep : 17) + 5
    y = x * scale + (x >> 2)
    expected += (y & 31).zero? ? y - x : y + x * (i + 1)
  end
  code << "-> evaluate(value) (i64) i64\n  sum = 0 ## i64\n"
  count.times { |i| code << "  sum += pipeline_#{i}(value)\n" }
  code << "  sum\n<< evaluate(23)\n"
  File.write("app.w", code) unless File.exist?("app.w") && File.read("app.w") == code
  expected
end

def sample(tool, kind, count, stride, expected)
  compiler = tool == "before" ? BEFORE : W
  env = { "TUNGSTEN_CACHE_DIR" => File.absolute_path(tool), "TUNGSTEN_ENTRY_WIRE_CACHE" => tool == "disabled" ? "0" : "1" }
  ms, out, err = timed(".", [env, compiler, "--release", "-v", "app.w"])
  raise [out, err, expected].inspect unless out.lines.map(&:strip).include?(expected.to_s)
  hits = out[/entry WIRE cache: (\d+) hits/, 1]
  if tool == "after"
    want = { "first" => 0, "edit" => count - 1, "dependency" => count - (count / stride) }.fetch(kind)
    raise [want, hits, out, err].inspect unless hits == want.to_s
  elsif hits
    raise "unexpected cache activity"
  end
  lower = out[/([\d.]+)s lowering to wire/, 1]
  raise out unless lower
  [ms.round(3), (lower.to_f * 1000).round, hits || "-"]
end

puts %w[methods scenario tool trial wall_ms lowering_ms hits output].join("\t")
[[512, 4], [1136, 1]].each do |count, stride|
  Dir.mktmpdir("bodies-") do |work|
    Dir.chdir(work) do
      tools = %w[before disabled after]
      # Warm each runtime before the first build of the large program.
      File.write("warm.w", "<< 1\n")
      tools.each do |tool|
        env = { "TUNGSTEN_CACHE_DIR" => File.absolute_path(tool) }
        timed(".", [env, tool == "before" ? BEFORE : W, "--release", "warm.w"])
      end
      (0..SAMPLES + 1).each do |i|
        kinds = i.zero? ? ["first"] : %w[edit dependency]
        kinds.each do |kind|
          dep = kind == "dependency" ? 17 + i : 17 + [i - 1, 0].max
          expected = program(count, 713 + i, dep, stride)
          tools.rotate(i).each do |tool|
            values = sample(tool, kind, count, stride, expected)
            next if i == 1

            puts [count, kind, tool, [i - 1, 0].max, *values, expected].join("\t")
          end
        end
      end
    end
  end
end
