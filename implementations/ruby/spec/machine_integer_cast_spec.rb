# frozen_string_literal: true

# doc/specification/03_grammar.md, 3.9: `expr ## T` converts the value once,
# toward zero, as `.to_i` does.
RSpec.describe "a cast to a machine integer" do
  def cast(expression, type)
    Tungsten::Interpreter.new.run("-> cast(x)\n  x ## #{type}\ncast(#{expression})")
  end

  types = %w[i8 i16 i32 i64 i128 u8 u16 u32 u64 u128]

  it "converts Decimals and fractions exactly" do
    types.each do |type|
      expect(%w[2.9 2.55 11/4 3/4 7.0].map { |x| cast(x, type) }).to eq([ 2, 2, 2, 0, 7 ]), type
    end
    types.grep(/i/).each { |type| expect([ cast("-2.9", type), cast("-7/2", type) ]).to eq([ -2, -3 ]), type }
    expect(cast("123456789012345678.9", "i64")).to eq(123_456_789_012_345_678)
  end

  it "wraps what they become as it wraps an integer" do
    expect([ cast("-2.5", "u64"), cast("-7/2", "u64"), cast("-1.0", "u128") ]).to eq([ 2**64 - 2, 2**64 - 3, 2**128 - 1 ])
    expect([ cast("18446744073709551621.5", "i64"), cast("36893488147419103237/2", "u64") ]).to eq([ 5, 2 ])
    expect([ cast("2.0", "u8"), cast("259.9", "u8"), cast("8589934597.5", "i32") ]).to eq([ 2, 259, 2**33 + 5 ])
  end

  it "stops at the limits for a Float" do
    expect([ cast("~2.9", "i64"), cast("~-2.5", "u64"), cast("~1e30", "i64") ]).to eq([ 2, 0, 2**63 - 1 ])
    expect(cast("~1e30", "i128")).to eq(1e30.to_i)
  end

  it "converts the value of the whole expression" do
    code = "[(2.9 + 1) ## i64, (2.9 * 2) ## u64, (7.7 - 0.9) ## i64, 9 / 2 ## i64, (2.55 ** 2) ## i64]"
    expect(Tungsten::Interpreter.new.run(code)).to eq([ 3, 5, 6, 4, 6 ])
    expect(Tungsten::Interpreter.new.run("x = 2.9 ## i64\nx + 1")).to eq(3)
  end

  it "converts what a shift leaves" do
    code = "-> s(x)\n  [(x >> 64) ## i64, (x >> 64) ## u64, (x + 1 >> 66) ## u64]\n[s(2 ** 100 + 12345), s(0 - 77777)]"
    expect(Tungsten::Interpreter.new.run(code)).to eq([ [ 2**36, 2**36, 2**34 ], [ -1, 2**64 - 1, 2**64 - 1 ] ])
  end
end

RSpec.describe "a power with a Decimal" do
  it "is a Float" do
    run = ->(code) { Tungsten::Interpreter.new.run(code) }
    expect(run["[1.5 ** 2, 2.0 ** -1, 4.0 ** 0.5, 2 ** 0.5, ~1.5 ** 0.5]"]).to eq([ 2.25, 0.5, 2.0, 2**0.5, 1.5**0.5 ])
    expect(run["[1.5 ** 2, 2 ** 2.0, ~1.5 ** 0.5].map(-> (x) type(x))"]).to eq(%w[Float Float Float])
    expect(run["~-8.0 ** 0.5"]).to be_nan
    expect(run["i = 0\nx = 0\nwhile i < 2\n  x = 1.5 ** 2\n  i += 1\ntype(x)"]).to eq("Float")
  end
end

RSpec.describe "a Float and an integer literal" do
  it "are equal if the literal is a machine integer that the Float holds exactly" do
    run = ->(code) { Tungsten::Interpreter.new.run(code) }
    expect(run["[~2.0 == 2, 2 == ~2.0, ~1.0e16 == 10000000000000000, ~9007199254740992.0 == 9007199254740993]"])
      .to eq([ true, true, true, false ])
    expect(run["[~1.0e20 == 100000000000000000000, 100000000000000000000 == ~1.0e20, ~1.0e19 != 10000000000000000000]"])
      .to eq([ false, false, true ])
  end
end
