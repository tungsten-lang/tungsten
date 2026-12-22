# frozen_string_literal: true

# Run from the Tungsten checkout with scripts/bench/perf_lock.sh.
# Only --ollama contacts the local Ollama service. Run one model at a time.
require "digest"
require "json"
require "net/http"
require "open3"
require "tempfile"

MODEL = "qwen4:35b-a3b-nvfp4"
WARMUP = { prompt: "Give a detailed derivation of the quadratic formula, step by step.", limit: 64 }
PROMPTS = [
  "Write a careful five hundred word proof that there are infinitely many primes. Include historical context and two different proofs.",
  "Explain the binomial theorem. Give a long, detailed derivation including induction, a combinatorial argument, and several worked examples.",
  "Write a complete Ruby tutorial on implementing a priority queue with a binary heap, including tests. Use at least 500 words."
].freeze
TRIALS = [WARMUP] + (PROMPTS * 2).map { |prompt| { prompt: prompt, limit: 128 } }

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

def ollama(trial, last_request, port: 11434)
  prompt = "<|im_start|>system\nReasoning effort is set to off.<|im_end|>\n" \
           "<|im_start|>user\n#{trial.fetch(:prompt)}<|im_end|>\n" \
           "<|im_start|>assistant\n<think></think>"
  http = Net::HTTP.new("127.0.0.1", port, nil)
  http.read_timeout = 240
  req = Net::HTTP::Post.new("/api/generate", "Content-Type" => "application/json")
  req.body = JSON.generate(model: MODEL, raw: true, prompt: prompt, stream: true, think: false,
                           keep_alive: last_request ? 0 : "3m",
                           options: { num_ctx: 2048, num_predict: trial.fetch(:limit), temperature: 0, seed: 42 })
  first = last = info = nil
  buffer = +"".b
  start = now
  http.request(req) do |response|
    response.value
    response.read_body do |chunk|
      buffer << chunk
      while (i = buffer.index("\n"))
        part = JSON.parse(buffer.slice!(0, i + 1))
        raise part["error"] if part["error"]
        unless part["response"].to_s.empty?
          first ||= now
          last = now
        end
        info = part if part["done"]
      end
    end
  end
  raise "Incomplete Ollama response" unless info && first && last && buffer.empty?

  { "prompt_tokens" => info.fetch("prompt_eval_count"), "eval_count" => info.fetch("eval_count"),
    "first_ms" => (first - start) * 1000, "decode_ms" => (last - first) * 1000,
    "eval_duration" => info.fetch("eval_duration") }
end

def median(values)
  sorted = values.sort
  (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0
end

def report(name, rows, trials = TRIALS, measured: (1..), latency: false)
  raise "Unexpected #{name} row count" unless rows.size == trials.size
  values = rows.each_with_index.map do |row, i|
    count = row["ids"]&.size || row.fetch("eval_count")
    raise "#{name} trial #{i} ended after #{count} tokens" unless count == trials[i][:limit]
    first = row.fetch("first_ms")
    next first if latency

    decode = row.fetch("decode_ms")
    raise "Invalid decode interval" unless decode.positive?
    [first, 1000.0 * (count - 1) / decode, (first + decode) / 1000.0]
  end
  if latency
    times = values[measured]
    printf "%-14s first token %.1f ms (%.1f..%.1f)\n", name, median(times), times.min, times.max
    return
  end

  times, rates, totals = values[measured].transpose
  printf "%-10s %7.1f ms  %5.2f tok/s (%5.2f..%5.2f)  %5.3f s\n",
         name, median(times), median(rates), rates.min, rates.max, median(totals)
  return unless rows.first["eval_duration"]

  reported = rows[measured].map { |r| r.fetch("eval_count") * 1e9 / r.fetch("eval_duration") }
  puts "Ollama reported %.2f eval tok/s" % median(reported)
end

def native(driver, trials, scalar: false, cache: false, gemm: "tile", decode: "fused", mtp: "0")
  Tempfile.create(["qwen4-trials", ".json"]) do |file|
    file.write(JSON.generate(trials))
    file.flush
    env = { "QWEN4_SCALAR" => scalar ? "1" : "0", "QWEN4_CACHE" => cache ? "1" : "0",
            "QWEN4_GEMM" => gemm, "QWEN4_DECODE" => decode, "QWEN4_MTP" => mtp }
    output, status = Open3.capture2(env, driver, file.path)
    abort "Native benchmark failed" unless status.success?
    rows = output.lines.map { |line| JSON.parse(line) }
    abort "Incomplete benchmark" unless rows.size == trials.size
    rows
  end
end

PASSAGE = "A heap stores a complete binary tree in a flat array. The parent of each node has priority at least as high as either child. " \
          "Insertion appends a new element, then moves it toward the root until the invariant holds. " \
          "Removing the root replaces it with the last element, then moves that element down the tree. " \
          "The implementation must handle duplicate priorities, an empty queue and a single element. " \
          "Equal priorities must preserve insertion order, and comparison should work for integers and strings. " \
          "Assume a zero-based array and include a running example with five elements. " \
          "Use Ruby for code examples and explain the expected output. "
FOLLOWUPS = [
  "Write a five hundred word explanation of how stable ordering can be implemented.",
  "Write a five hundred word derivation of the runtime of each operation.",
  "Write a detailed test suite covering all edge cases, with at least fifteen tests.",
  "Write a complete Ruby implementation with detailed comments and usage examples."
].freeze
DOCUMENT = FOLLOWUPS.map { |question| { prompt: PASSAGE + question, limit: 128 } }
SCENARIOS = [WARMUP] + PROMPTS.map { |p| { prompt: p, limit: 128 } } + DOCUMENT + [DOCUMENT.last]

def prefix_comparison(driver, with_ollama, reverse, latency, decode)
  chunk = ENV.fetch("QWEN4_PREFILL", "64").to_i
  abort "Prefix comparison requires batched prefill" if chunk <= 1
  trials = latency ? SCENARIOS.map { |trial| trial.merge(limit: 16) } : SCENARIOS
  groups = { "fresh" => 1..3, "shared" => 5..7, "repeat" => 8..8 }
  configs = if decode
              { "split" => { cache: true, decode: "split" }, "fused" => { cache: true }, "mtp" => { cache: true, mtp: "1" },
                "mtp2" => { cache: true, mtp: "2" }, "mtp3" => { cache: true, mtp: "3" }, "auto" => { cache: true, mtp: "auto" } }
            else
              { "rows" => { gemm: "rows" }, "tile" => {}, "cached" => { cache: true } }
            end
  if decode
    configs.delete("mtp3") if chunk < 4
    configs.delete("mtp2") if chunk < 3
  end
  configs = configs.slice("cached") if latency
  configs = configs.to_a.reverse.to_h if reverse
  puts "Three fresh questions, three follow-ups after a document prime, one exact repeat."
  puts "Each measured request generates #{trials.last[:limit]} tokens."
  puts "Median first token, decode rate and range, total." unless latency

  reference = nil
  configs.each do |label, options|
    rows = native(driver, trials, **options)
    reference ||= rows
    rows.each_with_index do |r, i|
      abort "#{label} token mismatch on request #{i}" unless r.fetch("ids") == reference[i].fetch("ids")
    end
    groups.each do |kind, range|
      report("#{label}/#{kind}", rows, trials, measured: range, latency: latency)
    end
    if options[:mtp]
      accepted = rows.sum { |r| r.fetch("accepted") }
      proposed = rows.sum { |r| r.fetch("proposed") }
      rows.each do |r|
        count = r.fetch("proposed")
        hits = r.fetch("accepted")
        depths = r.fetch("depths")
        abort "Missing depth counts" unless depths.size == 4 && depths.all? { |n| n.is_a?(Integer) && n >= 0 }
        budget = options[:mtp] == "auto" ? [3, chunk - 1].min : options[:mtp].to_i
        abort "Draft too deep" unless depths.drop(budget + 1).sum.zero?
        abort "Unexpected MTP counters" unless count == depths.each_index.sum { |d| d * depths[d] } &&
                                               hits.between?(0, count) && depths.sum + hits == r.fetch("ids").size - 1
      end
      histogram = rows.map { |r| r.fetch("depths") }.transpose.map(&:sum)
      puts "#{label} accepted #{accepted}/#{proposed} drafts across all requests, rounds at depths 0–3 #{histogram.inspect}"
    end
    next unless options[:cache]

    reused = rows.map { |r| r.fetch("reused") }
    puts "Reused tokens in request order (including warm-up and prime) #{reused.inspect}"
    # At the default chunk size a hit on the chat template alone
    # would mask the loss of the 128-token passage checkpoint.
    minimum = chunk == 64 ? 128 : 1
    abort "Missing passage checkpoint" unless reused[5..7].all? { |count| count >= minimum }
    abort "Missing full replay" unless reused.last == rows.last.fetch("prompt_tokens")
  end
  unless latency
    ids = reference.flat_map { |row| row.fetch("ids") }
    puts "All native output IDs match, including warm-up and prime."
    puts "SHA-256 of #{ids.size} native token IDs (uint32 LE) #{Digest::SHA256.hexdigest(ids.pack('V*'))}"
  end
  return unless with_ollama

  rows = trials.each_with_index.map { |trial, i| ollama(trial, i == trials.size - 1) }
  groups.each do |kind, range|
    report("Ollama/#{kind}", rows, trials, measured: range, latency: latency)
  end
  counts = rows.map { |r| r.fetch("prompt_tokens") }
  puts "Ollama prompt eval counts #{counts.inspect}"
  warn "Ollama prompt counts differ from Tungsten" unless counts == reference.map { |r| r.fetch("prompt_tokens") }
end

return unless $PROGRAM_NAME == __FILE__

STDOUT.sync = true
with_ollama = ARGV.delete("--ollama")
reverse = ARGV.delete("--reverse")
prefill = ARGV.delete("--prefill")
prefix = ARGV.delete("--prefix")
latency = ARGV.delete("--latency")
decode = ARGV.delete("--decode")
if ARGV.size != 1 || [prefill, prefix, latency, decode].compact.size > 1 || (latency && reverse)
  abort "usage: ruby qwen4_compare.rb DRIVER [--prefill | --prefix | --latency | --decode] [--ollama] [--reverse]"
end
driver = File.expand_path(ARGV.first)
if prefix || latency || decode
  prefix_comparison(driver, with_ollama, reverse, latency, decode)
  exit
end
control = prefill ? "serial" : "scalar"
order = [control, "tuned"]
order.reverse! if reverse
puts "Warm medians over #{TRIALS.size - 1} requests (first token, decode rate and range, total)"
if prefill
  # Alternate which path runs first on each prompt. Both use the same
  # resident weights, tuned decode kernels and freshly reset caches.
  abort "Choose QWEN4_PREFILL > 1" if ENV.fetch("QWEN4_PREFILL", "64").to_i <= 1
  trials = TRIALS.each_with_index.flat_map do |trial, i|
    (i.even? ? order : order.reverse).map { |name| trial.merge(serial: name == "serial") }
  end
  serial, tuned = native(driver, trials).zip(trials).partition { |_, trial| trial.fetch(:serial) }
  runs = { "serial" => serial.map(&:first), "tuned" => tuned.map(&:first) }
else
  runs = order.to_h { |name| [name, native(driver, TRIALS, scalar: name == "scalar")] }
end
order.each { |name| report(name, runs.fetch(name)) }
runs.fetch(control).zip(runs.fetch("tuned")).each_with_index do |(ref, tuned), i|
  abort "Native token mismatch in trial #{i}" unless ref.fetch("ids") == tuned.fetch("ids")
end
puts "Native token IDs match for all #{TRIALS.drop(1).sum { |t| t[:limit] }} measured tokens and the warm-up"
if with_ollama
  rows = TRIALS.each_with_index.map { |trial, i| ollama(trial, i == TRIALS.size - 1) }
  unless rows.map { |r| r.fetch("prompt_tokens") } == runs.fetch("tuned").map { |r| r.fetch("prompt_tokens") }
    warn "Ollama reported different prompt counts. Check prefix caching and the chat template."
  end
  report("Ollama", rows)
end
