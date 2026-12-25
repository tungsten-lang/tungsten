# frozen_string_literal: true

require "json"
require "optparse"
require "timeout"
require "tmpdir"
require_relative "polynomial"

module SatoriLean
  ROOT = File.expand_path("../../..", __dir__)
  AXIOMS = %w[propext Classical.choice Quot.sound].freeze
  Result = Struct.new(:exitcode, :seconds, :out, :err)
  class Failed < StandardError; end

  # Use files so verbose diagnostics cannot block the child on a full pipe.
  # Each command owns a process group. A timeout is never an open proof.
  def self.run(env, exe, *args, seconds:)
    raise ArgumentError, "expected positive timeout" unless seconds.positive?
    Dir.mktmpdir("satori-lean") do |dir|
      out = File.join(dir, "out")
      err = File.join(dir, "err")
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      pid = Process.spawn(env, [exe, exe], *args, out: out, err: err, in: :close, pgroup: true)
      begin
        _, status = Timeout.timeout(seconds) { Process.wait2(pid) }
        code = status.exitstatus || :signal
      rescue Timeout::Error
        begin
          Process.kill("KILL", -pid)
        rescue Errno::ESRCH
          # Exited concurrently.
        end
        begin
          Process.wait(pid)
        rescue Errno::ECHILD
          # Already reaped by wait2.
        end
        code = :timeout
      end
      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      Result.new(code, elapsed.round(4), File.read(out), File.read(err))
    end
  end

  def self.discover(exe, path, seconds:)
    env = { "SATORI_ROOT" => ROOT, "SATORI_GC" => "1" }
    run(env, exe, "prove", File.expand_path(path), seconds: seconds)
  end

  def self.check(exe, path, proof, seconds:)
    result = run({ "LEAN_PATH" => nil }, exe, "-j1", "--json", File.expand_path(path), seconds: seconds)
    messages = result.out.lines.map { |line| JSON.parse(line) }
    errors = messages.select { |m| m["severity"] == "error" }.map { |m| m.fetch("data") }
    if result.exitcode != 0 || !errors.empty?
      result.err = (errors + [result.err]).join("\n").strip
      result.exitcode = :error if result.exitcode == 0
      return result
    end

    names = []
    messages.each do |m|
      next unless m["severity"] == "information"
      match = /\A'SatoriCheck\.(\w+)' (?:does not depend on any axioms|depends on axioms: \[([^\]]+)\])\z/.match(m["data"])
      next unless match
      extra = match[2].to_s.split(/,\s*/) - AXIOMS
      raise Failed, "#{match[1]} uses #{extra.join(', ')}" unless extra.empty?
      names << match[1]
    end
    raise Failed, "missing or unexpected Lean axiom report" unless names.sort == proof.theorems.map(&:name).sort
    result
  rescue JSON::ParserError
    return result if result.exitcode != 0
    raise Failed, "could not decode Lean diagnostics"
  end
end

if $PROGRAM_NAME == __FILE__
  lean = ENV.fetch("LEAN", "lean")
  against = emit = satori = nil
  seconds = 120
  cli = OptionParser.new do |o|
    o.banner = "Usage: ruby verify.rb [options] PROOF.sat|-"
    o.on("--lean PATH", "Lean executable (default $LEAN or lean)") { |p| lean = p }
    o.on("--emit PATH", "Keep a standalone .lean file") { |p| emit = p }
    o.on("--against FILE", "Check original declarations and order") { |p| against = p }
    o.on("--satori PATH", "Run Satori prove on the input and bind its results to that input") { |p| satori = p }
    o.on("--timeout N", Integer, "Seconds per process (default 120)") { |n| seconds = n }
  end
  begin
    cli.parse!
    abort cli.to_s unless ARGV.size == 1 && seconds.positive?
    path = ARGV.first
    abort "--satori needs a file and implies --against" if satori && (path == "-" || against)
    source = path == "-" ? $stdin.read : File.read(path)
    original = File.read(against) if against
    if satori
      run = SatoriLean.discover(satori, path, seconds: seconds)
      abort "Satori failed (#{run.exitcode})\n#{run.err}#{run.out}" unless run.exitcode == 0
      original = source
      source = run.out
    end
    proof = SatoriLean::FileProof.new(source, against: original)
    Dir.mktmpdir("satori-check") do |dir|
      output = emit || File.join(dir, "Check.lean")
      raise SatoriLean::Failed, "expected a .lean output" unless output.end_with?(".lean")
      File.write(output, proof.render, mode: "wx")
      result = SatoriLean.check(lean, output, proof, seconds: seconds)
      abort "Lean failed (#{result.exitcode})\n#{result.err[0, 1800]}" unless result.exitcode == 0
      puts "Lean verified #{proof.theorems.size} theorem(s) in #{result.seconds}s"
    end
  rescue SatoriLean::Unsupported, SatoriLean::Failed, SystemCallError, OptionParser::ParseError => e
    abort e.message
  end
end
