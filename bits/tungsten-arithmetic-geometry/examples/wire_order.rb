# frozen_string_literal: true

# Search with Satori's #eval, then check the complete theorem before
# emitting it. Ruby handles the command line and depth loop only.
require "open3"
require "tmpdir"

ROOT = File.expand_path("../../..", __dir__)
SATORI = File.join(ROOT, "bits/tungsten-satori/bin/satori")
USAGE = "Usage: ruby wire_order.rb ARITY LEFT RIGHT [MAX_DEPTH]\n" \
        "Example: ruby wire_order.rb 1 0,0,5 0,3,0,2"

def natural(text)
  abort USAGE unless text.match?(/\A[0-9]+\z/)
  Integer(text, 10)
end

def coefficients(text)
  values = text.split(",", -1).map { |item| natural(item) }
  abort "Each wire expression needs a nonzero coefficient" unless values.any?(&:positive?)
  "[#{values.join(',')}]"
end

def check(path, source)
  File.write(path, source)
  output, errors, status = Open3.capture3(
    { "SATORI_ROOT" => ROOT, "SATORI_GC" => "1" }, SATORI, "check", path, chdir: ROOT
  )
  unless status.success? && output.include?("#{path}: OK")
    warn errors, output
    abort "Satori did not verify #{File.basename(path)}"
  end
  output
end

def proof(left, right, depth, arity, rate)
  args = "#{left} #{right} #{depth} #{arity}"
  args += " (#{rate})" if rate
  evidence = "#{args} (by decide) (by decide) (by decide)"
  statement = "db.oldBelow #{arity} (db.wire_sum #{left}) (db.wire_sum #{right})"
  source = <<~SAT
    import wire_lists

    + wire_query.result : #{rate ? '¬' : ''}#{statement}
      exact db.lists_#{rate ? 'no' : 'yes'} #{evidence}

    #axioms wire_query.result
  SAT
  return source unless rate

  source + <<~SAT

    + wire_query.separation (s : ℝ) (hs : 0 < s) :
        ∃ H, spectral.Point (db.Odata #{arity} s) H ∧ H db.wire = s*log (#{rate}) ∧
          H (db.wire_sum #{right}) < H (db.wire_sum #{left})
      exact db.lists_separate #{evidence} s hs

    #axioms wire_query.separation
  SAT
end

abort USAGE unless (3..4).cover?(ARGV.size)
arity = natural(ARGV[0])
left, right = ARGV[1, 2].map { |text| coefficients(text) }
limit = natural(ARGV[3]) if ARGV[3]
abort "Build #{SATORI} before running wire_order.rb" unless File.executable?(SATORI)

Dir.mktmpdir("wire-order") do |dir|
  0.step do |depth|
    query = "import wire_lists\n#eval db.compare_lists #{left} #{right} #{depth} #{arity}\n"
    output = check(File.join(dir, "query.sat"), query)
    answers = output.lines(chomp: true).grep(/\Aic_(?:yes|more|no [0-9]+(?:\/[1-9][0-9]*)?)\z/)
    abort "Expected one exact answer from Satori" unless answers.one?
    answer = answers.first
    if answer == "ic_more"
      if depth == limit
        warn "Inconclusive through depth #{limit}"
        exit 2
      end
      next
    end

    source = proof(left, right, depth, arity, answer.split[1])
    check(File.join(dir, "proof.sat"), source)
    warn "Checked #{answer} at depth #{depth}"
    puts source
    break
  end
end
