# frozen_string_literal: true

require "csv"

def median(values)
  a = values.sort
  (a.fetch((a.size - 1) / 2) + a.fetch(a.size / 2)) * 0.5
end

def change(a, b)
  ratios = a.zip(b).filter_map { |x, y| 100.0 * (x - y) / y if y.positive? }
  median(ratios) unless ratios.empty?
end

def pct(num)
  return "—" unless num
  return "0" if num.zero?
  return format("%+.5f%%", num) if num.abs < 0.01 || num < -99.99

  format("%+.3f%%", num)
end

def duration(t)
  t >= 0.01 ? format("%.3f", t) : format("%.6f", t)
end

def read_cases(file, rounds, count)
  source = CSV.read(File.join(__dir__, "#{file}.csv"), headers: true)
  general = source.headers.include?("w_ns")
  keys = if general
           %w[w_ns llvm_ns b_ns old_ns old_llvm_ns]
         else
           %w[cinder_ns clang_ns blood_ns old_cinder_ns old_clang_ns]
         end
  cases = source.group_by { |row| row.fetch("case") }
  raise "#{file} expected #{count} cases" unless cases.size == count

  cases.to_h do |name, group|
    raise "#{file}/#{name} rounds" unless group.map { |row| Integer(row["round"]) }.sort == (1..rounds).to_a
    raise "#{file}/#{name} checksum" if group.any? { |row| row["checksum"].to_s.empty? }
    raise "#{file}/#{name} iterations" unless group.map { |row| row.fetch("iterations") }.uniq.one?

    columns = keys.map do |key|
      next if key == "blood_ns" && %w[mono alternating].include?(name)
      next unless source.headers.include?(key)

      group.map do |row|
        ns = Integer(row.fetch(key))
        raise "#{file}/#{name} time" if ns.negative? || (ns.zero? && !%w[inline callback lcg idiv buffer bytes].include?(name))

        ns
      end
    end
    unit = general && !name.include?("-") ? "ms" : "ns"
    divisor = unit == "ms" ? 1_000_000 : Integer(group.first.fetch("iterations"))
    raise "#{file}/#{name} divisor" unless divisor.positive?

    [name, { times: columns, divisor: divisor, unit: unit }]
  end
end

def comparison(row, backend)
  cols = row.fetch(:times)
  change(cols[backend], cols[2]) if cols[2]
end

def tally(title, rows)
  data = rows.select { |row| row[:times][2] }
  values = [0, 1].flat_map do |i|
    results = data.map { |row| comparison(row, i) }
    [results.count(&:negative?), results.count(&:zero?), results.count(&:positive?)]
  end
  puts "| #{[title, data.size, *values].join(' | ')} |"
end

def table(file, title, rounds, cases)
  puts "\n## [#{title}](#{file}.csv) · #{rounds} rounds\n\n"
  puts "| Case | Unit | Cinder | vs Blood | vs prior | Clang | vs Blood | vs prior | Blood |"
  puts "|---|---|---:|---:|---:|---:|---:|---:|---:|"
  sorted = cases.sort_by do |name, _|
    op, *parts = name.split("-")
    [op, *parts.map(&:to_i)]
  end
  sorted.each do |name, row|
    cols = row[:times]
    cells = ["`#{name}`", row[:unit]]
    [0, 1].each do |i|
      cells << duration(median(cols[i]) / row[:divisor])
      cells << (cols[2] ? pct(comparison(row, i)) : "—")
      cells << (cols[3 + i] ? pct(change(cols[i], cols[3 + i])) : "—")
    end
    cells << (cols[2] ? duration(median(cols[2]) / row[:divisor]) : "—")
    puts "| #{cells.join(' | ')} |"
  end
end

files = {
  "reproduce" => [20, 4, "Reproduction against the earlier fast build"],
  "reproduce-flow" => [20, 11, "Reproduction with eight million transitions"],
  "starting" => [20, 4, "Fresh starting build against the saved version"],
  "starting-flow" => [20, 11, "Fresh starting build, eight million transitions"],
  "recovery" => [25, 4, "Final against the earlier fast build"],
  "recovery-flow" => [20, 11, "Final against the earlier fast build, eight million transitions"],
  "targets" => [25, 4, "Final against the preceding build"],
  "flow-long" => [20, 11, "Eight million transitions"],
  "recheck" => [20, 13, "Parsing, reads, shifts, products, sieve and other controls"],
  "followup" => [20, 6, "Additional checks of small changes in the full run"],
  "byte-long" => [20, 3, "Four million one-byte appends"],
  "byte-repeat" => [60, 3, "Four million one-byte appends, three additional batches"],
  "append-repeat" => [60, 15, "400,000 writes, three additional batches"],
  "flow" => [20, 11, "Two million transitions"],
  "flow-4" => [20, 3, "Switch keys from bit 4"],
  "flow-25" => [20, 3, "Switch keys from bit 25"],
  "append" => [20, 7, "Single literals"],
  "pairs" => [20, 7, "Adjacent literal writes"],
  "alternating" => [20, 1, "Alternating literal writes"],
  "results" => [10, 120, "Full suite"]
}
runs = files.to_h { |file, (rounds, count, _)| [file, read_cases(file, rounds, count)] }
baseline = %w[results flow append pairs alternating].flat_map { |key| runs.fetch(key).values }
big, general = runs.fetch("results").partition { |name, _| name.include?("-") }
puts <<~TEXT
  # Paired release measurements

  [Findings and reproduction](README.md)

  Each case counts once. Wins mean strictly lower paired time, with no
  minimum lead. These counts omit repeats, alternative switch keys and the
  two dynamic receiver cases without Blood equivalents.

  | Work | Cases | Cinder wins | Ties | Blood wins | Clang wins | Ties | Blood wins |
  |---|---:|---:|---:|---:|---:|---:|---:|
TEXT
tally("Integer widths", big.map(&:last))
tally("General workloads", general.map(&:last))
tally("Calls and branches", runs["flow"].values)
tally("Literal appends", %w[append pairs alternating].flat_map { |key| runs[key].values })
tally("All", baseline)
puts <<~TEXT

  Times are medians. Milliseconds cover the entire workload and nanoseconds
  cover one logical operation. Deltas are the median paired change in elapsed
  time against Blood or the previous build of the same backend. Negative
  means Tungsten took less time. Each pair uses the same inputs and trip
  count. Round-to-round noise can change narrow rankings. Folded loops can
  complete in one clock tick or less. Zero readings stay in the CSVs.
  Changes exclude rounds with a zero denominator. The reproduction
  and recovery tables use the earlier fast build as their reference.
  All other comparisons use the build immediately before this work.

  ## Closest cases in the main comparison

  This table includes every Blood lead and every Tungsten lead of at
  most 5% on either backend. The counts above use the unrounded times.

  | Case | Cinder vs Blood | Clang vs Blood | Rounds Blood won against Cinder | Against Clang |
  |---|---:|---:|---:|---:|
TEXT
%w[results flow append pairs alternating].each do |key|
  runs[key].each do |name, row|
    a, b, blood = row[:times]
    next unless blood

    changes = [a, b].map { |x| change(x, blood) }
    next unless changes.any? { |v| v >= -5 }

    wins = [a, b].map { |x| "#{x.zip(blood).count { |v, t| t < v }}/#{x.size}" }
    puts "| `#{name}` | #{(changes.map { |c| pct(c) } + wins).join(' | ')} |"
  end
end
puts <<~TEXT

  ## One-byte appends across all four batches

  Each entry includes the original 20 rounds and the additional 60.
  Changes are paired against the previous build of the same backend.

  | Case | Writes | Cinder ns | vs prior | Clang ns | vs prior | Blood ns |
  |---|---:|---:|---:|---:|---:|---:|
TEXT
{ "append-1" => "append", "pair-1" => "pairs", "alternating-1" => "alternating" }.each do |name, group|
  [[group, "append-repeat"], ["byte-long", "byte-repeat"]].each do |a, b|
    row, more = [a, b].map { |file| runs.fetch(file).fetch(name) }
    n = row.fetch(:divisor)
    raise name unless more[:divisor] == n

    c, l, blood, old_c, old_l = row[:times].zip(more[:times]).map { |x, y| x + y }
    times = [median(c), median(l), median(blood)].map { |val| format("%.4f", val / n) }
    puts "| `#{name}` | #{n} | #{times[0]} | #{pct(change(c, old_c))} | #{times[1]} | #{pct(change(l, old_l))} | #{times[2]} |"
  end
end
puts <<~TEXT

  ## Address sweep

  Each cell gives the median nanoseconds per logical operation in
  [the starting version](offsets.csv) and [the final version](after.csv).
  The offset is the measured start of the instruction window modulo 64.
  Each version ran 16 timed rounds, with the 16 placements shuffled
  inside each round. The increment figure amortizes a whole loop.
  The final program can reduce the loop to one addition.

  | Offset | Sparse switch | Increment | Divide 1,024 | Divide 4,096 | Divide 16,384 |
  |---:|---:|---:|---:|---:|---:|
TEXT

names = %w[sparse increment div-1024 div-4096 div-16384]
placements = %w[offsets after].map do |version|
  rows = CSV.read(File.join(__dir__, "#{version}.csv"), headers: true)
  raise version unless rows.size == 16 * 16 * names.size

  rows.group_by { |r| [r["case"], r["offset"].to_i] }.to_h do |key, group|
    raise key.inspect unless group.map { |r| Integer(r["round"]) }.sort == (1..16).to_a
    raise key.inspect unless group.all? { |r| Integer(r["address"]) % 64 == key.last }
    raise key.inspect unless group.map { |r| r.values_at("prefix", "address", "iterations") }.uniq.one?

    times = group.map { |r| Integer(r["elapsed_ns"]).fdiv(Integer(r["iterations"])) }
    raise key.inspect unless times.all?(&:positive?)

    [key, duration(median(times))]
  end
end
(0...64).step(4) do |offset|
  values = names.map { |name| placements.map { |v| v.fetch([name, offset]) }.join(" → ") }
  puts "| #{offset} | #{values.join(' | ')} |"
end

files.each { |file, (rounds, _, title)| table(file, title, rounds, runs[file]) }
