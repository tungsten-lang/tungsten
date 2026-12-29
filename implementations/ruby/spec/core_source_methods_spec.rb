# Loading a file of core (`core/array.w`, `core/numeric/int.w`, ...) gives the
# engine's own values their missing methods. It must not replace the methods
# that the engine has itself.
RSpec.describe "the engine's own methods and core's source" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  # Runs `lines` after a rescued call of an unknown method on `receiver`,
  # which makes the engine load the source of its class.
  def after_unknown_method(receiver, lines)
    run(<<~W)
      begin
        (#{receiver}).nonsense
      rescue e
        nil
      #{lines}
    W
  end

  it "keeps the methods of Array" do
    expect(after_unknown_method("[3, 1, 2]", "a = [3, 1, 2]\n[a.size, a.first, a.last, a.sort, a.include?(2), a.join(\"-\")]"))
      .to eq([ 3, 3, 2, [ 1, 2, 3 ], true, "3-1-2" ])
    expect(after_unknown_method("[1]", "[[], [1, 2]].map(-> (x) x.empty?)")).to eq([ true, false ])
  end

  it "keeps the methods of Hash" do
    expect(after_unknown_method("{a: 1}", "h = {a: 1, b: 2}\n[h.size, h.values, h.key?(:a), h.empty?, h.map(-> (k, v) v)]"))
      .to eq([ 2, [ 1, 2 ], true, false, [ 1, 2 ] ])
  end

  it "keeps the methods of String" do
    expect(after_unknown_method("\"abc\"", "s = \"héllo\"\n[s.size, s.upcase, s.empty?, s.reverse, s.starts_with?(\"h\")]"))
      .to eq([ 6, "HéLLO", false, "olléh", true ])
  end

  it "keeps the methods of Float" do
    expect(after_unknown_method("~1.5", "[~-2.5.abs, ~2.5.floor, ~2.5.nan?, ~2.0.to_i]")).to eq([ 2.5, 2, false, 2 ])
  end

  it "keeps the methods of integers of every size" do
    lines = <<~W
      [7, 2 ** 47, 2 ** 48 + 1, 2 ** 62, 10 ** 20].map -> (n)
        m = 0 - n
        [m.abs, n.positive?, m.negative?, n.succ, n.to_f, n.to_s, n.even?]
    W
    want = [ 7, 2**47, 2**48 + 1, 2**62, 10**20 ].map do |n|
      [ n, true, true, n + 1, n.to_f, n.to_s, n.even? ]
    end

    expect(run(lines)).to eq(want)
    expect(after_unknown_method("7", lines)).to eq(want)
    expect(after_unknown_method("10 ** 20", lines)).to eq(want)
  end

  it "still lets a program replace a method of the engine" do
    expect(run(<<~W)).to eq([ "mine", 3 ])
      + Array
        -> size
          "mine"

      + Hash
        -> triple
          self.size * 3

      answers = [[1, 2].size, {a: 1}.triple]
      answers
    W
  end

  it "treats a declaration without a body as absent" do
    interpreter = Tungsten::Interpreter.new
    interpreter.run("begin\n  5.no_such\nrescue e\n  0")
    declared = interpreter.instance_variable_get(:@classes)["Number"].lookup_method("abs")
    expect(declared).to be_abstract
    expect(run("5.sign\n(0 - 5).abs")).to eq(5)
  end

  it "takes min, max and sign of an integer from core" do
    expect(run("[5.min(3), 5.max(3), 5.sign, -5.sign, 0.sign]")).to eq([ 3, 5, 1, -1, 0 ])
    expect(run("n = 10 ** 20\n[n.min(3), n.max(3), n.sign, (0 - n).sign]")).to eq([ 3, 10**20, 1, -1 ])
  end

  it "negates a number of every class" do
    expect(run("[5.negate, 2.5.negate, ~2.5.negate, (1/3).negate, (10 ** 20).negate]"))
      .to eq([ -5, BigDecimal("-2.5"), -2.5, Rational(-1, 3), -(10**20) ])
    expect { run("\"a\".negate") }.to raise_error(Tungsten::Error, /undefined method 'negate' for String/)
  end

  it "counts the digits of an integer in every base" do
    expect(run("[9.size_in_base(3), 8.size_in_base(3), 13204833156231852081.size_in_base(10), (0 - 9).sizeinbase(3)]"))
      .to eq([ 3, 2, 20, 3 ])
    [ 3, 7, 10, 36, 61, 62 ].product([ 1, 2, 15, 40, 1000 ]).each do |base, power|
      expect([ base**power - 1, base**power, base**power + 1 ].map { |n| n.sizeinbase(base) })
        .to eq([ power, power + 1, power + 1 ])
    end
    expect([ 0, 1, 255, 256 ].map { |n| n.sizeinbase(16) }).to eq([ 1, 1, 2, 3 ])
    expect { run("5.sizeinbase(63)") }.to raise_error(Tungsten::Error, /sizeinbase requires base in 2..62/)
  end

  it "prints nil as nothing" do
    expect { run("<< nil\n<< [nil, 1]\n<< {a: nil}\n<< \"<[nil]>\"") }.to output("\n[, 1]\n{a: }\n<>\n").to_stdout
  end

  it "answers contains? on a text" do
    expect(run("[\"abc\".contains?(\"b\"), \"abc\".contains?(\"x\")]")).to eq([ true, false ])
  end

  it "passes a lambda argument on as the block" do
    expect(run("[3, 1, 2].group_by(-> (x) x % 2)")).to eq({ 1 => [ 3, 1 ], 0 => [ 2 ] })
    expect(run("[3, 1, 2].min_by(-> (x) 0 - x)")).to eq(3)
    expect(run("[1, 2, 3].inject(10, -> (sum, x) sum + x)")).to eq(16)
  end

  it "spreads one pair over the parameters of a lambda" do
    expect(run("[[1, 2], [3, 4]].map(-> (a, b) a + b)")).to eq([ 3, 7 ])
    expect(run("[[1, 2], [3, 4]].map(-> (pair) pair)")).to eq([ [ 1, 2 ], [ 3, 4 ] ])
  end
end
