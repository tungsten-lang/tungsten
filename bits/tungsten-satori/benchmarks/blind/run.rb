# frozen_string_literal: true

require "digest"
require "securerandom"
require_relative "../../lean/verify"
require_relative "../release"
require_relative "baseline"
require_relative "problems"

module Blind
  class Trial
    def initialize(lean, satori, dir, seconds)
      @lean, @dir, @seconds = lean, dir, seconds
      @release = satori.is_a?(SatoriRelease) ? satori : SatoriRelease.new(satori)
    end

    def write(path, text)
      path = File.join(@dir, path)
      File.write(path, text, mode: "wx")
      path
    end

    def check(name, proof, strong: false, &block)
      code = proof.render(&block)
      if strong
        # Embed both tactics so each per-case artifact rechecks standalone.
        libs = %w[Isolation.lean Polynomial.lean].map do |p|
          File.read(File.join(__dir__, p)).delete_prefix("import Lean\n")
        end
        code = code.sub("import Lean\n") { "import Lean\n" + libs.join("\n") }
      end
      path = write("#{name}.lean", code)
      SatoriLean.check(@lean, path, proof, seconds: @seconds)
    end

    def search_lean(id, statement, strong: false)
      name = strong ? "portfolio" : "baseline"
      proof = SatoriLean::FileProof.new(statement)
      result = check("#{id}/#{name}", proof, strong: strong) { |d| Blind.baseline(d.exists, strong: strong) }
      status = if result.exitcode == 0
                 "verified"
               elsif result.exitcode == 1 && result.err.start_with?("unsolved goals\n") &&
                     result.out.lines.count { |l| JSON.parse(l)["severity"] == "error" } == 1
                 "open"
               else
                 write("#{id}/#{name}.log", result.err + result.out)
                 result.exitcode == :timeout ? "timeout" : "error"
               end
      { status: status, seconds: result.seconds }
    end

    def search_satori(id, statement, path)
      result = SatoriLean.discover(@release.discovery, path, seconds: @seconds)
      row = { seconds: result.seconds }
      if result.exitcode == 1 && result.out.strip == "-- prove: open goals: #{id}"
        return row.merge(status: "open")
      end
      if result.exitcode != 0
        write("#{id}/search.log", result.err + result.out)
        return row.merge(status: result.exitcode == :timeout ? "timeout" : "error")
      end
      write("#{id}/proof.sat", result.out)
      proof = SatoriLean::FileProof.new(result.out, against: statement)
      # "auto" can close an existential without printing its witness. It earns
      # zero. Asking Lean to find that missing term would contaminate the score.
      if proof.theorems.any? { |d| !d.exists.empty? && d.witnesses.empty? }
        return row.merge(status: "no_witness")
      end
      replay = check("#{id}/proof", proof)
      row[:replay_seconds] = replay.seconds
      return row.merge(status: "verified") if replay.exitcode == 0
      write("#{id}/replay.log", replay.err + replay.out)
      row.merge(status: replay.exitcode == :timeout ? "replay_timeout" : "rejected")
    rescue SatoriLean::Unsupported => e
      write("#{id}/unsupported.log", e.message)
      row.merge(status: "unsupported")
    end

    # Only after all searches finish, prove the reference solutions and the
    # negations of the controls. No requirement to match a particular witness.
    def validate(cases)
      source = cases.map do |id, item|
        "+ #{id} : #{item.goal}\n" + (item.witness ? "  use #{item.witness}\n" : "")
      end.join
      proof = SatoriLean::FileProof.new(source)
      refutations = {}
      proof.decls.each do |id, d|
        tactic = cases.fetch(id).refutation
        next unless tactic
        d.code = d.code.sub(" : (", " : ¬ (")
        raise SatoriLean::Failed, "missing negation" unless d.code.include?(" : ¬ (")
        refutations[d.name] = "  #{tactic}"
      end
      result = check("references", proof) { |d| refutations[d.name] }
      raise SatoriLean::Failed, "invalid reference set (#{result.exitcode}) #{result.err[0, 500]}" unless result.exitcode == 0
    end

    def fingerprint
      version = SatoriLean.run({}, @lean, "--version", seconds: 10)
      raise SatoriLean::Failed, "could not query Lean" unless version.exitcode == 0
      sources = %w[../release.rb run.rb problems.rb baseline.rb Isolation.lean Polynomial.lean ../../lean/polynomial.rb ../../lean/verify.rb]
      {
        timeout: @seconds,
        lean: version.out.strip, ruby: RUBY_VERSION, satori_sha256: @release.fingerprint,
        code: sources.to_h { |p| [p, Digest::SHA256.file(File.expand_path(p, __dir__)).hexdigest] }
      }
    end

    def run(seed, count, extended: true)
      fresh = seed.nil?
      seed ||= SecureRandom.hex(16)
      cases = Blind.generate(seed, count, extended: extended)
      protocol = fingerprint.merge(suite: extended ? "expanded" : "pilot", fresh: fresh, per_family: count)
      evaluate(cases, seed, protocol)
    end

    def evaluate(cases, seed, protocol, previous: nil)
      engines = %i[satori lean portfolio]
      engines << :previous if previous
      protocol.merge!(engines: engines, seed_sha256: Digest::SHA256.hexdigest(seed),
                      commitment: Digest::SHA256.hexdigest(JSON.generate(cases.transform_values(&:to_h))))
      write("protocol.json", JSON.pretty_generate(protocol))
      puts "Committed #{cases.size} cases #{protocol[:commitment]}"
      rows = {}
      cases.each_with_index do |(id, item), i|
        Dir.mkdir(File.join(@dir, id))
        statement = "+ #{id} : #{item.goal}\n"
        path = write("#{id}/input.sat", statement)
        row = {}
        order = engines.rotate(i % engines.size)
        order.each do |engine|
          row[engine] = if engine == :satori
                          search_satori(id, statement, path)
                        elsif engine == :previous
                          Dir.mkdir(File.join(@dir, "previous", id))
                          previous.search_satori(id, statement, path)
                        else
                          search_lean(id, statement, strong: engine == :portfolio)
                        end
        end
        rows[id] = row
        write("#{id}/scores.json", JSON.pretty_generate(row))
        puts "Completed #{i + 1}/#{cases.size}" if (i + 1) % 10 == 0
      end
      write("reveal.json", JSON.pretty_generate(seed: seed, cases: cases.transform_values(&:to_h)))
      validate(cases)
      cases.each { |id, item| rows[id].merge!(family: item.family, kind: item.kind) }
      write("results.json", JSON.pretty_generate(rows))
      puts "Verified all reference answers. Seed #{seed}"
      puts format("%-21s %3s", "Family", "#") + engines.map { |e| format("%11s", e.capitalize) }.join
      groups = rows.values.group_by { |r| r[:family] }.sort + rows.values.group_by { |r| r[:kind] }.sort
      groups.each do |group, items|
        scores = engines.map { |key| items.count { |r| r[key][:status] == "verified" } }
        puts format("%-21s %3d", group, items.size) + scores.map { |n| format("%11d", n) }.join
      end
      missing = rows.select { |_, r| r[:satori][:status] == "no_witness" }
      puts "Satori omitted witnesses (zero credit) for #{missing.keys.join(', ')}" unless missing.empty?
      rows.each do |id, row|
        engines.each do |engine|
          status = row[engine][:status]
          next if status == "open" || (%w[verified no_witness].include?(status) && row[:kind] != "false")
          warn "#{id} #{engine} #{row[:kind]} #{status}"
          @invalid = true
        end
      end
      !@invalid
    end
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  lean = ENV.fetch("LEAN", "lean")
  seconds = 20
  count = 3
  extended = true
  seed = nil
  cli = OptionParser.new do |o|
    o.banner = "Usage: ruby run.rb [options] RELEASE_SATORI NEW_OUTPUT_DIRECTORY"
    o.on("--pilot", "Use the original eleven families") { extended = false }
    o.on("--lean PATH") { |p| lean = p }
    o.on("--timeout N", Integer, "Seconds per solver and check (20)") { |n| seconds = n }
    o.on("--per-family N", Integer, "1 to 30 (3)") { |n| count = n }
    o.on("--seed HEX", "Replay with a known 32-digit hex seed") { |s| seed = s.downcase }
  end
  begin
    cli.parse!
    abort cli.to_s unless ARGV.size == 2 && seconds.positive? && (1..30).cover?(count)
    abort "expected a 32-digit hex seed" if seed && !seed.match?(/\A[0-9a-f]{32}\z/)
    satori, out = ARGV.map { |path| File.expand_path(path) }
    abort "expected a release Satori executable" unless File.file?(satori) && File.executable?(satori)
    Dir.mkdir(out, 0o700)
    exit Blind::Trial.new(lean, satori, out, seconds).run(seed, count, extended: extended)
  rescue OptionParser::ParseError, ArgumentError, SystemCallError, SatoriLean::Failed, SatoriLean::Unsupported => e
    abort e.message
  end
end
