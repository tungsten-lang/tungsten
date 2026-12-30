# frozen_string_literal: true

# Recheck the resident buffer fill with longer samples. Rotate the order within
# five-launch blocks. A separate process for each launch gets a fresh buffer.
require "csv"
require "digest"
require "open3"

resident, pilot = ARGV
bytes = Integer(ARGV.fetch(2, "4096"))
abort "provide resident and pilot directories" unless pilot
paths = %w[before after].product(%w[cinder clang]).to_h do |version, backend|
  ["#{version}_#{backend}", File.join(resident, version, backend, "measure")]
end
paths["pilot_cinder"] = File.join(pilot, "after", "cinder", "measure")
paths.each { |name, path| warn "#{name},#{Digest::SHA256.file(path).hexdigest}" }

rng = Random.new(8197)
n = bytes == 64 ? 1_000_000 : 200_000
puts CSV.generate_line(%w[round order iterations] + paths.keys + %w[checksum])
41.times do |block|
  base = paths.keys.shuffle(random: rng)
  base.size.times do |index|
    order = base.rotate(index)
    times = order.to_h do |key|
      out, status = Open3.capture2(paths.fetch(key), bytes.to_s, n.to_s)
      elapsed, check = out.split.map { |x| Integer(x) }
      raise key unless status.success? && elapsed.positive? && check == bytes * n

      [key, elapsed]
    end
    next if block.zero?

    puts CSV.generate_line([(block - 1) * base.size + index + 1, order.join("/"), n,
                            *times.values_at(*paths.keys), bytes * n])
  end
end
