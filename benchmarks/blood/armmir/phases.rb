# frozen_string_literal: true

# Extract the application phases. Earlier profile records in a cold
# build cover the runtime and are included in the LTO setup interval.
require "csv"

dir = ARGV.fetch(0)
fields = %w[n compiled wall_ms emit_ms scan_globals ipa_summaries mod_asm ir_parse ir_opt a64_codegen lto_merge build_bytes link_sign]
puts CSV.generate_line(%w[phase lowering_ms emit_ir_ms frontend_ms emit_hits emit_misses] + fields)
%w[cold same edit repeat].each do |phase|
  log = File.read(File.join(dir, "#{phase}.log"))
  timings = ["lowering to wire", "emit llvm ir", "TOTAL COMPILE TIME"].map do |label|
    (Float(log.scan(/([\d.]+)s #{label}/).last.fetch(0)) * 1000).round
  end
  hits, misses = log.scan(/function emit cache: (\d+) hits, (\d+) misses/).last
  app = log.split("[cinder-profile] workers: ").last
  counters = app.lines.grep(/^(?:n=|\[cinder-profile\] (?:phases|obj_emit|direct_link))/).join.scan(/(\w+)=(\d+)/).to_h
  puts CSV.generate_line([phase, *timings, hits, misses, *counters.values_at(*fields)])
end
