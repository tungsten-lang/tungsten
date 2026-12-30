# frozen_string_literal: true

# Check direct clear and size calls, and both fills before timing.
require "csv"
require "open3"
require "digest"

dir = ARGV.fetch(0)
block = Integer(ARGV.fetch(1, "0"))
rng = Random.new(8192 + block)
cases = { 64 => 50_000, 4096 => 50_000, 400_000 => 1000 }
entries = %w[before after].product(%w[cinder clang]).to_h do |version, backend|
  ["#{version}_#{backend}", File.join(dir, version, backend)]
end
%w[cinder clang].each do |backend|
  files = %w[before after].map { |v| File.join(dir, v, backend, "resident.ll") }
  files.each_with_index do |path, version|
    ir = File.read(path)
    count = ir.scan(/call i64 @w_strbuf_(?:clear|size)\(/).size
    raise "#{path} got #{count} direct calls" unless count == 2
    helper = backend == "clang" && version == 1 ? "__w_strbuf_byte_fast" : "w_strbuf_try_fill"
    raise backend unless ir.scan("call i64 @#{helper}(").size == 2
  end
end
programs = entries.transform_values { |folder| File.join(folder, "measure") }
programs.each { |name, path| warn "#{name},#{Digest::SHA256.file(path).hexdigest}" }

puts CSV.generate_line(%w[bytes round order iterations] + programs.keys + %w[checksum])
base = programs.keys
(0..40).each do |round|
  index = (round - 1) % programs.size
  base = programs.keys.shuffle(random: rng) if index.zero? || round.zero?
  order = base.rotate(index)
  cases.to_a.shuffle(random: rng).each do |bytes, iterations|
    times = order.to_h do |key|
      out, status = Open3.capture2(programs.fetch(key), bytes.to_s, iterations.to_s)
      elapsed, check = out.split.map { |x| Integer(x) }
      raise key unless status.success? && elapsed.positive? && check == bytes * iterations

      [key, elapsed]
    end
    next if round.zero?

    puts CSV.generate_line([bytes, block * 40 + round, order.join("/"), iterations, *times.values_at(*programs.keys), bytes * iterations])
  end
end
