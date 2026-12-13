# frozen_string_literal: true

# Run with ruby scripts/test-cinder-compare.rb. No native builds needed.
require_relative "../bits/tungsten-cinder/bench/compare"

def batch(cinder, clang)
  { ms: { "cinder" => cinder, "clang" => clang } }
end

base = [100.0] * 16
lead = [90.0] * 13 + [100.0] * 3
fast = batch(lead, base)
slow = batch(base, lead)
raise unless consistent_winner(fast, fast) == "cinder"
raise unless consistent_winner(slow, slow) == "clang"
raise unless consistent_winner(fast, slow) == "mixed"
raise unless consistent_winner(fast, batch([99.0] * 16, base)) == "mixed"
raise unless consistent_winner(fast, batch([90.0] * 12 + [100.0] * 4, base)) == "mixed"
raise unless consistent_winner(batch([1.0], [2.0]), batch([1.0], [2.0])) == "insufficient"

[BACKENDS, BACKENDS.reverse].each do |order|
  calls = []
  times = measure("fixture", "test", 2, order: order) do |backend|
    calls << backend
    calls.size.to_f
  end
  raise unless calls == order + order.reverse + order
  raise unless times[:first_measured] == order.last
  raise unless times[:ms][order.first] == [4.0, 5.0] && times[:ms][order.last] == [3.0, 6.0]
  raise unless times[:cinder_wins] == 1
end

[false, true].each do |retry_needed|
  calls = []
  fields = matched_release_ir("fixture", "benchmarks/fixture.w") do |backend, dir|
    raise unless Dir.empty?(dir)
    calls << backend
    File.binwrite(File.join(dir, "fixture.ll"), retry_needed && calls.size == 1 ? "cold" : "warm")
  end
  raise unless calls == (retry_needed ? BACKENDS * 2 : BACKENDS)
  raise unless fields[:ir_sha256] == Digest::SHA256.hexdigest("warm")
  if retry_needed
    raise unless fields[:initial_ir_mismatch].values == %w[cold warm].map { |s| Digest::SHA256.hexdigest(s) }
  else
    raise if fields.key?(:initial_ir_mismatch)
  end
end

[:mismatch, :missing, :empty].each do |problem|
  begin
    matched_release_ir("fixture", "fixture.w") do |backend, dir|
      next if problem == :missing

      File.binwrite(File.join(dir, "fixture.ll"), problem == :empty ? "" : backend)
    end
    raise "accepted #{problem} IR"
  rescue SystemExit => e
    raise if e.success?
  end
end

input = { source: "benchmarks/example.w", args: ["abc"], iterations: "20", source_sha256: "123" }
record = input.transform_keys(&:to_s).merge("result" => "42")
raise unless reference_result([record], "example", input) == "42"
raise unless reference_result([record.except("source_sha256")], "example", input) == "42"
[[], [record, record], [record.merge("result" => "")],
 [record.merge("iterations" => "19")], [record.merge("args" => [])],
 [record.merge("source_sha256" => "456")]].each do |rows|
  begin
    reference_result(rows, "example", input)
    raise "accepted an incompatible reference"
  rescue SystemExit => e
    raise if e.success?
  end
end
puts "PASS Cinder paired measurements and reference validation"
