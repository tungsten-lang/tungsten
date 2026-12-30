# frozen_string_literal: true

# Optional earlier compiler for a side-by-side comparison using the same
# current runtime. No changes to the installed toolchain.
require "fileutils"
require "open3"

root = File.expand_path("../../..", __dir__)
dir = "#{root}/build/blood/storage"
FileUtils.mkdir_p(dir)
programs = {}
{ "old" => ENV["OLD_COMPILER"], "new" => "#{root}/bin/tungsten-compiler" }.each do |label, compiler|
  next unless compiler

  %w[cinder clang].each do |backend|
    name = "#{label}_#{backend}"
    exe = "#{dir}/#{name}"
    programs[name] = exe
    next if ARGV.include?("--run-only")

    env = { "TUNGSTEN_BACKEND" => backend, "TUNGSTEN_ROOT" => root, "TUNGSTEN_INCREMENTAL" => "0",
            "TUNGSTEN_LL_PATH" => "#{exe}.ll" }
    system(env, compiler, "compile", "--release", "--out", exe, "#{__dir__}/storage.w",
           out: $stderr, exception: true)
  end
end
exit if ARGV.include?("--build-only")

cases = if ARGV.include?("--short")
          [1, 2, 4, 8, 16, 32, 64].map { |width| ["copy", width, 300_000] }
        else
          [["closed", 1, 50_000], ["mixed", 1, 50_000], ["copy", 64, 100_000], ["copy", 4096, 12_000]]
        end
puts "case,round,order,iterations,#{programs.keys.join("_ns,")}_ns,checksum"
(0..16).each do |round|
  cases.rotate(round).each do |kind, width, n|
    order = programs.keys.rotate(round)
    order.reverse! if (round / order.size).odd?
    expected = n * (n - 1) / 2 + (kind == "copy" ? 0 : n * 16)
    times = order.to_h do |name|
      out, err, status = Open3.capture3(programs.fetch(name), kind, n.to_s, width.to_s)
      ns, checksum = out.split.map { |v| Integer(v) }
      raise "#{name} #{kind} #{out} #{err}" unless status.success? && checksum == expected && ns.positive?

      [name, ns]
    end
    next if round.zero?

    label = kind == "copy" ? "copy-#{width}" : kind
    puts [label, round, order.join("/"), n, *times.values_at(*programs.keys), expected].join(",")
  end
end
