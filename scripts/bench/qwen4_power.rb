# frozen_string_literal: true

# One guarded, serial comparison on a Mac laptop. Run under perf_lock.sh.
# Exit 75 means "retry under better conditions". An incomplete directory
# is diagnostic evidence only. Nothing outside this invocation is stopped.
require_relative "qwen4_compare"
require "fileutils"
require "socket"
require "time"

class Unavailable < StandardError; end

class PowerComparison
  REFERENCE_SHA256 = "2e442edc62b35623e1e170315116664025a9f04d7192175e1e9365e57999b4c0"
  TIMED = [1, 2, 3, 5, 6, 7, 8].freeze # Skip warm-up and passage prime.

  # Each optional feature has a control. The phase drivers wait for the
  # draft, so their separate intervals are never used as throughput.
  MODES = {
    "previous" => ["previous", "1"],
    "fused" => ["current", "0"],
    "no_pair" => ["current", "1", "full", "1", "0"],
    "no_ahead" => ["current", "1", "full", "0"],
    "full" => ["current", "1"],
    "short" => ["current", "1", "short"],
    "adaptive" => ["current", "auto", "short"],
    "ollama" => nil
  }.freeze
  # Use the previous short-head release as the baseline. Hold the new
  # draft policy fixed while measuring the cost of eager checkpoints.
  SHORT_MODES = {
    "previous_short" => ["previous", "1", "short"],
    "eager" => ["current", "1", "short", "1", "1", "0"],
    "short" => MODES.fetch("short"),
    "ollama" => nil
  }.freeze
  # Keep the same draft policy and compact replay in both kernel builds.
  PACKED_MODES = SHORT_MODES.slice("previous_short", "short", "ollama").freeze
  PHASES = {
    "previous_phase" => ["phase_previous", "1"],
    "full_phase" => ["phase", "1"],
    "short_phase" => ["phase", "1", "short"]
  }.freeze

  def initialize(pack, dest)
    @pack = File.expand_path(pack)
    @dest = File.expand_path(dest)
  end

  def log(msg)
    line = "#{Time.now.iso8601} #{msg}"
    puts line
    File.open(File.join(@dest, "activity.txt"), "a") { |f| f.puts line } if File.directory?(@dest)
  end

  def power!(battery = `ioreg -rc AppleSmartBattery`, supply = `pmset -g batt`)
    connected = battery.include?('"ExternalConnected" = Yes')
    capable = battery.include?('"ExternalChargeCapable" = Yes') || battery.include?('"IsCharging" = Yes')
    unless connected && capable && supply.include?("AC Power") && !supply.include?("discharging")
      raise Unavailable, "External power absent or battery discharging"
    end
    battery[/"CurrentCapacity" = (\d+)/, 1]
  end

  def sample(stage)
    power!
    start = Time.now
    cpu = `top -l 2 -s 3 -n 0`.scan(/([\d.]+)% idle/).last&.first
    gpu = `ioreg -rc IOAccelerator -d 1`[/"Device Utilization %"=(\d+)/, 1]
    raise "Cannot read CPU/GPU counters" unless cpu && gpu
    pct = power!
    raise Unavailable, "Interrupted activity sampling" unless (Time.now - start).between?(2, 7)
    log "#{stage} AC=yes battery=#{pct}% cpu_idle=#{cpu}% gpu_used=#{gpu}%"
    [cpu.to_f, gpu.to_i]
  end

  def quiet!(samples)
    streak = 0
    (samples + 35).times do
      cpu, gpu = sample("idle")
      streak = cpu >= 85 && gpu <= 10 ? streak + 1 : 0
      break if streak >= samples
    end
    raise Unavailable, "Host busy" if streak < samples
    info = Net::HTTP.new("127.0.0.1", 11434, nil)
    info.open_timeout = info.read_timeout = 2
    models = JSON.parse(info.get("/api/ps").body).fetch("models")
    raise Unavailable, "Another model is loaded" unless models.empty?
  rescue Errno::ECONNREFUSED
    nil
  end

  def launch_ollama
    port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
    env = { "OLLAMA_HOST" => "127.0.0.1:#{port}", "OLLAMA_NO_CLOUD" => "1" }
    Tempfile.create("qwen4-server") do |server_log|
      pid = spawn(env, "ollama", "serve", out: server_log, err: [:child, :out])
      begin
        api = Net::HTTP.new("127.0.0.1", port, nil)
        api.open_timeout = api.read_timeout = 3
        50.times do
          raise "Ollama exited" if Process.waitpid(pid, Process::WNOHANG)
          begin
            version = JSON.parse(api.get("/api/version").body).fetch("version")
            log "Ollama #{version}"
          rescue Errno::ECONNREFUSED
            sleep 0.2
            next
          end
          return SCENARIOS.each_with_index.map { |trial, i| ollama(trial, i == SCENARIOS.size - 1, port: port) }
        end
        raise "Ollama startup timed out"
      ensure
        stop_child(pid)
        server_log.rewind
        File.write(File.join(@dest, "ollama-events.txt"),
                   server_log.grep(/MLX engine initialized|MLX request scheduler|speculative decode stats/).join)
      end
    end
  end

  def stop_child(pid)
    return if Process.waitpid(pid, Process::WNOHANG)

    Process.kill("TERM", pid)
    Process.waitpid(pid)
  rescue Errno::ECHILD, Errno::ESRCH
    nil
  end

  def run_native(label, mode)
    driver, depth, head, ahead, pair, replay = mode
    env = { "QWEN4_CACHE" => "1", "QWEN4_PREFILL" => "64", "QWEN4_DECODE" => "fused",
            "QWEN4_SCALAR" => "0", "QWEN4_GEMM" => "tile", "QWEN4_MTP" => depth,
            "QWEN4_DRAFT_HEAD" => head || "full", "QWEN4_AHEAD" => ahead || "1",
            "QWEN4_PAIR_SUM" => pair || "1", "QWEN4_REPLAY" => replay || "1" }
    file = File.join(@dest, "#{label}.jsonl")
    pid = spawn(env, File.join(@pack, driver), File.join(@dest, "prompts.json"), out: file)
    begin
      _, status = Process.wait2(pid)
      raise "Failed #{label}" unless status.success?
    ensure
      stop_child(pid)
    end
    File.readlines(file).map { |line| JSON.parse(line) }
  end

  def guarded(label)
    origin = Thread.current
    watch = Thread.new do
      busy = 0
      loop do
        cpu, = sample(label)
        busy = cpu < 65 ? busy + 1 : 0
        raise Unavailable, "Competing CPU activity" if busy >= 2
      end
    rescue StandardError => e
      origin.raise(e)
    end
    rows = yield
    power!
    rows
  ensure
    watch&.kill&.join
  end

  def validate(label, rows)
    raise "Missing requests for #{label}" unless rows.length == SCENARIOS.length
    counts = rows.map { |r| r.fetch("prompt_tokens") }
    @counts ||= counts
    raise "Prompt counts differ for #{label}" unless counts == @counts
    rows.each_with_index do |r, i|
      size = SCENARIOS[i].fetch(:limit)
      raise "Invalid length" unless (r["ids"]&.length || r.fetch("eval_count")) == size
      if PHASES.key?(label)
        raise "Invalid phase counts" unless r.fetch("rounds").positive? &&
                                            r.fetch("accepted").between?(0, r.fetch("rounds")) &&
                                            (size - 2..size - 1).cover?(r["rounds"] + r["accepted"]) &&
                                            r.fetch("draft_ms").positive? && r.fetch("target_ms").positive?
        next
      end
      raise "Invalid decode time" unless r.fetch("decode_ms").positive?
      next if label == "ollama"

      depths = r.fetch("depths")
      raise "Bad draft count" unless depths.each_index.sum { |d| d * depths[d] } == r.fetch("proposed")
      raise "Bad acceptance count" unless depths.sum + r.fetch("accepted") == size - 1
    end
    return if label == "ollama"
    ids = rows.flat_map { |r| r.fetch("ids") }.pack("V*")
    raise "Native token mismatch for #{label}" unless ids == @expected
    unless PHASES.key?(label)
      raise "Missing prefix reuse" unless rows[5..7].all? { |r| r.fetch("reused") >= 128 } &&
                                           rows.last.fetch("reused") == counts.last
    end
  end

  def run(reverse, short_only: false, packed: false)
    raise ArgumentError, "Choose one comparison" if short_only && packed
    power!
    raise "Choose a fresh result directory" if File.exist?(@dest)
    @expected = File.binread(File.join(@pack, "previous-ids.u32le"))
    raise "Bad reference IDs" unless Digest::SHA256.hexdigest(@expected) == REFERENCE_SHA256
    FileUtils.mkdir_p(@dest)
    File.write(File.join(@dest, "prompts.json"), JSON.generate(SCENARIOS))
    raise "Sources changed" unless system("shasum", "-a", "256", "--check", "--quiet", File.join(@pack, "checksums"))
    modes = if packed
              PACKED_MODES
            elsif short_only
              SHORT_MODES
            else
              MODES
            end
    schedule = modes.to_a
    schedule.reverse! if reverse
    diagnostics = short_only || packed ? [] : PHASES.to_a
    diagnostics.reverse! if reverse
    (schedule + diagnostics).each_with_index do |(label, mode), i|
      quiet!(i.zero? ? 10 : 3)
      log "Starting #{label}"
      rows = guarded(label) { mode ? run_native(label, mode) : launch_ollama }
      validate(label, rows)
      File.write(File.join(@dest, "#{label}.json"), JSON.pretty_generate(rows) + "\n")
      timed = rows.values_at(*TIMED)
      if PHASES.key?(label)
        target = median(timed.map { |r| r.fetch("target_ms").fdiv(r.fetch("rounds")) })
        draft = median(timed.map { |r| r.fetch("draft_ms").fdiv(r.fetch("rounds")) })
        log format("%s %.3f ms/target %.3f ms/draft", label, target, draft)
      else
        rate = median(timed.map { |r| 127000.0 / r.fetch("decode_ms") })
        log format("%s %.2f tok/s", label, rate)
      end
    end
    raise "Sources changed mid-run" unless system("shasum", "-a", "256", "--check", "--quiet", File.join(@pack, "checksums"))
    log "Complete"
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  reverse = ARGV.delete("--reverse")
  short_only = ARGV.delete("--short-only")
  packed = ARGV.delete("--packed")
  unless ARGV.length == 2 && !(short_only && packed)
    abort "usage: qwen4_power.rb PACK OUTPUT [--reverse] [--short-only | --packed]"
  end
  begin
    PowerComparison.new(*ARGV).run(reverse, short_only: short_only, packed: packed)
  rescue Unavailable => e
    warn e.message
    exit 75
  end
end
