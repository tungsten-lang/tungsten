# frozen_string_literal: true

# Diagnostic only. Compile the same adjacent appends with every bulk
# guard forced to fail so Cinder has to execute the original loop.
require "open3"
require "tmpdir"

root = File.expand_path("../../..", __dir__)
pairs = File.join(root, "build/blood/pairs")
ir = File.read(ARGV.fetch(0))
guards = /^  (%t\d+) = call i64 @w_strbuf_try_fill\(.*$/
abort "expected six guarded loops" unless ir.scan(guards).size == 6
env = { "TUNGSTEN_ROOT" => root, "TUNGSTEN_COMPILER" => File.join(root, "bin/tungsten-compiler") }
Dir.mktmpdir("scalar-pairs-") do |dir|
  source = File.join(dir, "literal.ll")
  binary = File.join(dir, "cinder")
  File.write(source, ir.gsub(guards, '  \1 = add i64 0, 0'))
  system(env, File.join(root, "bits/tungsten-cinder/bin/cinder"), "compile", "-mcpu=native", "-O3", "--no-debug",
         "--lto", source, "-o", binary, out: $stderr, exception: true)
  programs = { old_cinder: File.join(ENV.fetch("BASELINE"), "pairs/cinder"), cinder: binary,
               blood: File.join(pairs, "blood") }
  orders = programs.keys.permutation.to_a
  puts "case,round,order,iterations,old_cinder_ns,cinder_ns,blood_ns,checksum"
  (0..30).each do |round|
    order = orders[round % orders.size]
    times = order.to_h do |name|
      out, status = Open3.capture2(programs.fetch(name), "1", "200000")
      ns, check = out.split.map { |x| Integer(x) }
      raise "#{name} expected 400291, got #{out}" unless status.success? && ns.positive? && check == 400_291

      [name, ns]
    end
    puts ["pair-1-scalar", round, order.join("/"), 400_000, *times.values_at(*programs.keys), 400_291].join(",") if round > 0
  end
end
