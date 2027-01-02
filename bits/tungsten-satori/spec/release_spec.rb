# frozen_string_literal: true

require "tmpdir"
require_relative "../benchmarks/blind/holdout"
require_relative "../benchmarks/replay"

# A version probe is sufficient for seal_data. This test never opens a bank.
Dir.mktmpdir("satori-seal") do |dir|
  lean = File.join(dir, "lean")
  File.write(lean, "#!/bin/sh\necho test-version\n")
  File.chmod(0o700, lean)
  paths = %w[current previous].map do |version|
    base = File.join(dir, version)
    Dir.mkdir(base)
    checker = File.join(base, "satori")
    File.write(checker, "#!/bin/sh\necho 'satori prove SATORI_DISCOVER_BIN'\n")
    File.chmod(0o700, checker)
    begin
      SatoriRelease.new(checker)
      raise "accepted a checker with no sibling"
    rescue ArgumentError => e
      raise unless e.message.include?("matching discovery")
    end
    discovery = File.join(base, "satori-discover")
    File.link(checker, discovery)
    begin
      SatoriRelease.new(checker)
      raise "accepted a checker in the discovery slot"
    rescue ArgumentError => e
      raise unless e.message.include?("invalid discovery")
    end
    File.unlink(discovery)
    File.write(discovery, "#!/bin/sh\necho 'usage: satori prove FILE.sat'\n# #{version}\n")
    File.chmod(0o700, discovery)
    release = SatoriRelease.new(checker)
    raise "wrong engine" unless release.command("prove") == File.realpath(discovery) &&
      release.command("discover-highest") == File.realpath(discovery) &&
      release.command("--audit") == File.realpath(checker)
    checker
  end
  begin
    Blind::Holdout.new(lean, paths.first, paths.first, dir, 2, 1)
    raise "accepted shared executable"
  rescue ArgumentError => e
    raise unless e.message.include?("both releases")
  end
  trial = Blind::Holdout.new(lean, *paths, File.join(dir, "bank"), 2, 1)
  initial = trial.seal_data
  raise "shared search engine" if initial[:previous_sha256] == initial[:satori_sha256]
  trial.seal
  paths.flat_map { |checker| [checker, SatoriRelease.new(checker).discovery] }.each do |path|
    body = File.read(path)
    File.write(path, body + "# changed\n")
    begin
      trial.score(File.join(dir, "does-not-exist"))
      raise "accepted changed solver"
    rescue SatoriLean::Failed => e
      raise unless e.message.include?("changed after seal")
    end
    File.write(path, body)
  end
  File.write(paths.first, "#!/bin/sh\necho 'satori prove'\n")
  legacy = SatoriRelease.new(paths.first)
  raise "lost standalone release" unless legacy.checker == legacy.discovery
end
puts "Discovery and checker seals passed"

source = "import arith\n\n+ sample (x : ℕ) :\n    x + 0 = x\n"
proof = source + "  simp\n"
raise "rejected honest replay" unless SatoriReplay.preserves?(source, proof)
[proof.sub("arith", "other"), proof.sub("x + 0", "x"), proof + "axiom bad : False\n", source].each do |bad|
  raise "accepted changed problem" if SatoriReplay.preserves?(source, bad)
end
checked = "✓ sample : ∀ x, x + 0 = x"
raise "rejected theorem" unless SatoriReplay.trusted?(checked)
raise "rejected permitted checkers" unless SatoriReplay.trusted?("#{checked}   [oracle:arith, oracle:ring]")
["sorry", "oracle:arith, axiom:bad", "split:1"].each do |tag|
  raise "accepted #{tag}" if SatoriReplay.trusted?("#{checked}   [#{tag}]")
end
puts "Statement and trust checks passed"
