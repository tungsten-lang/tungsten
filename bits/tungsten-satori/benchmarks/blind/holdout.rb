# frozen_string_literal: true

# Seal the executable and all the proof-search code BEFORE accepting a
# separately supplied bank. Every member of every family is scored once.
require_relative "run"

module Blind
  class Holdout < Trial
    def initialize(lean, current, previous, dir, seconds, size, exclude: [])
      super(lean, current, dir, seconds)
      @banks, @examples = exclude.partition { |path| File.extname(path) == ".json" }
      unless @examples.all? { |path| File.extname(path) == ".sat" }
        raise ArgumentError, "expected .json banks or .sat examples"
      end
      @previous = SatoriRelease.new(previous)
      SatoriRelease.compare!(@release, @previous)
      @size = size
    end

    def seal_data
      core = File.expand_path("../../prelude/core.sat", __dir__)
      fingerprint.merge(suite: "family-holdout", per_family: @size,
                        excluded_banks_sha256: @banks.map { |file| Digest::SHA256.file(file).hexdigest },
                        previous_sha256: @previous.fingerprint,
                        prelude_sha256: Digest::SHA256.file(core).hexdigest,
                        development_sha256: Digest::SHA256.hexdigest(development_files.map { |f| Digest::SHA256.file(f).hexdigest }.join),
                        evaluator_sha256: Digest::SHA256.file(__FILE__).hexdigest)
    end

    def seal
      data = seal_data
      Dir.mkdir(@dir, 0o700)
      path = write("seal.json", JSON.pretty_generate(data))
      puts "Sealed solvers and protocol #{Digest::SHA256.file(path).hexdigest}"
    end

    # Detect simple relabeling, alpha-renaming and coefficient changes.
    # This syntactic filter cannot decide mathematical equivalence.
    def shape(goal)
      vars = {}
      goal.gsub(/[a-zA-Z][a-zA-Z_0-9]*|\d+/) do |tok|
        tok.match?(/\A\d/) ? "#" : (vars[tok] ||= "v#{vars.size}")
      end.gsub(/\s+/, "")
    end

    def development_files
      [File.join(__dir__, "development.sat")] + Dir.glob(File.join(__dir__, "../discovery/*.sat")).sort + @examples
    end

    def cases_from(bank, seed)
      raise ArgumentError, "expected an array of families" unless bank.is_a?(Array)
      development = Blind.generate("0" * 32, 30, extended: true).values
      names = development.map(&:family).to_set.merge(%w[discovery false identity copy])
      shapes = development.to_h { |item| [shape(item.goal), item.family] }
      @banks.each do |file|
        JSON.parse(File.read(file)).each do |family|
          names.add(family.fetch("family"))
          family.fetch("cases").each { |item| shapes[shape(item.fetch("goal"))] = :retired }
        end
      end
      development_files.each do |file|
        File.read(file).split(/^\+ /).each do |chunk|
          header = chunk.lines.take_while.with_index { |line, i| i.zero? || line.start_with?(" ") }.join
          goal = header.sub(/\A[^\n:]+:\s*/, "")
          shapes[shape(goal)] = :development if goal.start_with?("∃")
        end
      end
      goals = Set.new
      items = []
      bank.each do |family|
        name = family.fetch("family")
        group = family.fetch("cases")
        unless name.is_a?(String) && name.match?(/\A[a-z][a-z_0-9]{1,24}\z/) && names.add?(name)
          raise ArgumentError, "duplicate, reserved or invalid family"
        end
        raise ArgumentError, "wrong family size" unless group.is_a?(Array) && group.size == @size
        members = group.map do |entry|
          goal = entry.fetch("goal")
          witness = entry["witness"]
          false_case = entry["false"] == true
          unless goal.is_a?(String) && goal.start_with?("∃ ") &&
                 (false_case ? witness.nil? : witness.is_a?(String) && !witness.empty?)
            raise ArgumentError, "expected an existential and either a witness or a false label"
          end
          if [goal, witness].compact.any? { |v| v.match?(/[\r\n]|--/) }
            raise ArgumentError, "expected one expression per field"
          end
          key = shape(goal)
          raise ArgumentError, "overlapping family templates" unless (shapes[key] ||= name) == name
          raise ArgumentError, "duplicate problem" unless goals.add?(goal.gsub(/\s+/, ""))
          # Preflight the translator before any solver sees a case. A bank
          # can supply expressions only, never executable refutation tactics.
          statement = "+ problem.check : #{goal}\n"
          statement << "  use #{witness}\n" if witness
          proof = SatoriLean::FileProof.new(statement)
          raise ArgumentError, "expected a rational problem" unless proof.theorems.first.field == "ℚ"
          proof.render unless false_case
          Case.new(name, goal, witness, false_case ? "grind" : nil)
        end
        raise ArgumentError, "mixed family labels" unless members.map(&:kind).uniq.one?
        items.concat(members)
      end
      positives = items.select { |i| i.kind == "discovery" }.map(&:family).uniq
      unless positives.size >= 2 && items.any? { |i| i.kind == "false" }
        raise ArgumentError, "include positive families and at least one false control family"
      end
      ordered = items.shuffle(random: Random.new(seed.to_i(16)))
      ordered.each_with_index.to_h { |item, i| [format("problem.c%03d", i+1), item] }
    end

    def score(file, seed = nil)
      data = seal_data
      seal = File.read(File.join(@dir, "seal.json"))
      raise SatoriLean::Failed, "solver or protocol changed after seal" unless seal == JSON.pretty_generate(data)
      fresh = seed.nil?
      seed ||= SecureRandom.hex(16)
      raw = File.read(file)
      cases = cases_from(JSON.parse(raw), seed)
      protocol = data.merge(fresh: fresh, bank_sha256: Digest::SHA256.hexdigest(raw),
                            seal_sha256: Digest::SHA256.hexdigest(seal))
      path = File.join(@dir, "previous")
      Dir.mkdir(path, 0o700)
      # Use the exact paths that were sealed before the private bank was read.
      prior = Trial.new(@lean, @previous, path, @seconds)
      valid = evaluate(cases, seed, protocol, previous: prior)
      raise SatoriLean::Failed, "solver or protocol changed during run" unless data == seal_data
      valid
    end
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  lean = ENV.fetch("LEAN", "lean")
  seconds = 30
  size = 2
  seed = nil
  exclude = []
  cli = OptionParser.new do |o|
    o.banner = "Usage: ruby holdout.rb [options] seal|score SATORI PREVIOUS DIRECTORY [BANK.json]"
    o.on("--lean PATH") { |p| lean = p }
    o.on("--timeout N", Integer) { |n| seconds = n }
    o.on("--exclude FILE", "Exclude a public .json bank or .sat examples (repeatable)") { |path| exclude << path }
    o.on("--per-family N", Integer) { |n| size = n }
    o.on("--seed HEX", "Replay a revealed ordering") { |s| seed = s.downcase }
  end
  begin
    cli.parse!
    cmd, current, previous, dir, file = ARGV
    abort cli.to_s unless (cmd == "seal" && ARGV.size == 4 && !seed) || (cmd == "score" && ARGV.size == 5)
    abort cli.to_s unless seconds.positive? && size.positive? && (!seed || seed.match?(/\A[0-9a-f]{32}\z/))
    current, previous, dir = [current, previous, dir].map { |p| File.expand_path(p) }
    abort cli.to_s unless [current, previous].all? { |p| File.file?(p) && File.executable?(p) }
    trial = Blind::Holdout.new(lean, current, previous, dir, seconds, size, exclude: exclude)
    cmd == "seal" ? trial.seal : exit(trial.score(file, seed))
  rescue SatoriLean::Failed, SatoriLean::Unsupported, SystemCallError, ArgumentError, TypeError, KeyError, JSON::ParserError => e
    abort e.message
  end
end
