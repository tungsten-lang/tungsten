# frozen_string_literal: true

# Keep the original 20 rounds intact. Reuse the same programs and input
# checks for three more batches, interleaving short and long writes.
require "csv"
require "open3"
require "rbconfig"

abort "set DISPATCH_BASELINE to the saved build/blood directory" unless ENV["DISPATCH_BASELINE"]
runner = File.expand_path("../dispatch/append.rb", __dir__)
sets = { "append-repeat" => [], "byte-repeat" => ["--long-byte"] }
rows = Hash.new { |h, k| h[k] = [] }
3.times do |batch|
  [[], ["--pairs"], ["--alternating"]].rotate(batch).each do |mode|
    sets.to_a.rotate(batch).each do |name, extra|
      result, status = Open3.capture2(RbConfig.ruby, runner, "--run-only", *mode, *extra)
      abort "append comparison failed" unless status.success?

      CSV.parse(result, headers: true).each do |row|
        row["round"] = Integer(row["round"]) + batch * 20
        rows[name] << row
      end
    end
  end
end
rows.each do |name, data|
  CSV.open(File.join(ENV.fetch("OUTPUT", __dir__), "#{name}.csv"), "w") do |csv|
    csv << data.first.headers
    data.each { |row| csv << row }
  end
end
