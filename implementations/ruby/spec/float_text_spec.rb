# Floats as text and as integers, on the same terms as in compiled programs.
RSpec.describe Tungsten::Runtime::Floats do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  def error_of(expression)
    run("begin\n  #{expression}\nrescue e\n  [e.class.name, e.message]")
  end

  describe "text" do
    {
      "~123456789012345678.0" => "123456789012345680",
      "~1.0e18" => "1000000000000000000",
      "~1.0e19" => "1e+19",
      "~-9223372036854775808.0" => "-9.223372036854776e+18",
      "~4611686018427387904.0" => "4611686018427387904",
      "~0.1" => "0.1",
      "~0.1 + ~0.2" => "0.30000000000000004",
      "~1.0 / ~3.0" => "0.3333333333333333",
      "~2.50" => "2.5",
      "~2.0" => "2",
      "~-0.0" => "-0",
      "~0.0001" => "0.0001",
      "~1.0e-5" => "1e-05",
      "~1.234e-10" => "1.234e-10",
      "~1.5e300" => "1.5e+300",
      "~5.0e-324" => "5e-324",
      "~1.0 / ~0.0" => "inf",
      "~-1.0 / ~0.0" => "-inf",
      "~0.0 / ~0.0" => "nan"
    }.each do |number, text|
      it "of #{number} is #{text}" do
        expect(run("x = #{number}\n[\"[x]\", x.to_s, [x].join(\",\")]")).to eq([ text ] * 3)
        expect { run("x = #{number}\n<< x\n<< [x]") }.to output("#{text}\n[#{text}]\n").to_stdout
      end
    end

    it "is the same in arrays, hashes and buffers" do
      expect(run("[~2.0, [~0.1]].to_s")).to eq("[2, [0.1]]")
      expect(run("{a: ~2.0, ~3.0 => ~1.0e19}.to_s")).to eq("{a: 2, 3: 1e+19}")
      expect(run("StringBuffer(8).append(~2.0).to_s")).to eq("2")
    end
  end

  describe "integers" do
    it "have every digit and no more than the number" do
      expect(run("\"609544348116346.9\".to_f.to_i")).to eq(609_544_348_116_346)
      expect(run("[~0.9999999999999999.to_i, ~2.9999999999999996.to_i, ~-2.9.to_i]")).to eq([ 0, 2, -2 ])
      expect(run("[(~1.0e20).to_i, (~1.0e20).floor, (~1.0e20).ceil, (~1.0e20).round]")).to eq([ 10**20 ] * 4)
      expect(run("[~2.5.floor, ~2.5.ceil, ~2.5.round, ~-2.5.round, ~0.49999999999999994.round]"))
        .to eq([ 2, 3, 3, -3, 0 ])
      expect(run("n = 123456789012345678901234567890.5\n[n.to_i, n.floor, n.ceil, n.round]"))
        .to eq([ 123456789012345678901234567890, 123456789012345678901234567890 ] +
               [ 123456789012345678901234567891, 123456789012345678901234567891 ])
    end

    { "~0.0 / ~0.0" => "NaN", "~1.0 / ~0.0" => "Infinity", "~-1.0 / ~0.0" => "-Infinity" }.each do |number, name|
      %w[to_i floor ceil round].each do |method|
        it "do not exist for #{name}.#{method}" do
          expect(error_of("(#{number}).#{method}")).to eq([ "RangeError", "cannot convert #{name} to an integer" ])
        end
      end
    end

    it "come from core's own calls" do
      expect(run("ccall(\"w_float_to_int\", ~-1.0e20)")).to eq(-(10**20))
      expect(run("[0, -1, 1, 2].map(-> (mode) ccall(\"w_decimal_to_int\", 2.5, mode))")).to eq([ 2, 2, 3, 3 ])
      expect(run("[0, -1, 1, 2].map(-> (mode) ccall(\"w_decimal_to_int\", 0.0 - 2.5, mode))")).to eq([ -2, -3, -2, -3 ])
      expect(error_of("ccall(\"w_float_to_int\", ~0.0 / ~0.0)")[1]).to eq("cannot convert NaN to an integer")
    end
  end

  it "rounds to digits like the runtime" do
    expect(run("[~2.345.round(2), ~0.285.round(2), ~1234.5.round(-2)]")).to eql([ 2.35, 0.28, 1200.0 ])
    expect(run("[2.345.round(2), 1234.5.round(-2)]")).to eq([ BigDecimal("2.35"), 1235 ])
  end

  it "truncates a Float to a Float" do
    expect(run("[~2.7.truncate, ~-2.7.truncate, (~1.0e20).truncate]")).to eql([ 2.0, -2.0, 1.0e20 ])
    expect(run("(~1.0 / ~0.0).truncate")).to eq(Float::INFINITY)
  end

  it "takes the sign of a number for an operator" do
    expect(run("[-2.7.floor, -5.abs, ~-2.5.floor, (-5).abs, 2 * -5.abs, -2 ** 2]")).to eq([ -2, -5, -3, 5, -10, 4 ])
    expect(run("-123456789012345678901234567890.75.floor")).to eq(-123456789012345678901234567890)
    expect(run("[-5, -2.5]")).to eq([ -5, BigDecimal("-2.5") ])
    expect { run("-5.to_s") }.to raise_error(Tungsten::Error, /undefined method '-' for String/)
  end

  it "answers infinite? and nonzero? with true or false" do
    expect(run("[~5.5.infinite?, (~-1.0 / ~0.0).infinite?]")).to eq([ false, true ])
    expect(run("[~0.0.nonzero?, 5.nonzero?, 0.nonzero?, 5.5.nonzero?]")).to eq([ false, true, false, true ])
  end

  describe "a cast to a machine integer" do
    it "stops at the limits" do
      expect(run("[(~1.0e20 ## i64), (~-1.0e20 ## i64)]")).to eq([ 2**63 - 1, -(2**63) ])
      expect(run("[(~1.0e20 ## u64), (~-1.0 ## u64)]")).to eq([ 2**64 - 1, 0 ])
      expect(run("[(~1.0e40 ## i128), (~1.0e40 ## u128)]")).to eq([ 2**127 - 1, 2**128 - 1 ])
      expect(run("x = ~1.0 / ~0.0\n[(x ## i64), ((~0.0 - x) ## i64), (x ## u64)]"))
        .to eq([ 2**63 - 1, -(2**63), 2**64 - 1 ])
    end

    it "is 0 for NaN" do
      expect(run("x = ~0.0 / ~0.0\n[(x ## i64), (x ## u64)]")).to eq([ 0, 0 ])
    end

    it "cuts the fraction off and still wraps large integers" do
      expect(run("[(~2.9 ## i64), (~-2.9 ## i64), ((10 ** 20) ## i64)]")).to eq([ 2, -2, 7766279631452241920 ])
    end
  end
end
