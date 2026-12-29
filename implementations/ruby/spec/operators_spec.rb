# frozen_string_literal: true

# spec/parity/operators_on_other_values_spec.w compares `-`, `*`, `/`, `%`, `>>`
# and the sign on the engines. These are the cases that it leaves out.
RSpec.describe "operators" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  def error_of(expression)
    run("begin\n  #{expression}\nrescue e\n  [type(e), \"[e]\"]")
  end

  it "work element by element on an array and a number" do
    expect(run("a = [1, 2]\n[a + 1, a - 1, a * 3, [7, -7] / 2, a * 1.5, a + ~0.5]"))
      .to eq([ [ 2, 3 ], [ 0, 1 ], [ 3, 6 ], [ 3, -3 ], [ 1.5, 3 ], [ 1.5, 2.5 ] ])
    expect(run("[[1, 2], [3]] * 2")).to eq([ [ 2, 4 ], [ 6 ] ])
    expect(error_of("[1, \"x\"] - 1")).to eq([ "TypeError", "cannot subtract Int from String" ])
    expect(error_of("[1] / 0")).to eq([ "ZeroDivisionError", "division by zero" ])
  end

  it "do not take a text of one character for a character" do
    expect(error_of('"a" + 1')).to eq([ "TypeError", "no implicit conversion of Int into String" ])
    expect(error_of('1 + "a"')).to eq([ "TypeError", "String can't be coerced into Int" ])
    expect(error_of('"b" - "a"')).to eq([ "TypeError", "cannot subtract String from String" ])
    expect(run("[(U+0061 + 1).to_s, (U+0063 - 1).to_s, U+0063 - U+0061]")).to eq([ "b", "b", 2 ])
  end

  {
    "5 << nil" => "cannot shift Int by Nil", "5 >> 1.5" => "cannot shift Int by Decimal",
    "{a: 1} << 5" => "cannot shift Hash by Int", "2 * U+0061" => "cannot multiply Int by Char",
    "2 - U+0061" => "cannot subtract Char from Int", "[1] + nil" => "cannot add Array and Nil",
    "5 m - 1" => "cannot subtract Int from Quantity", "5 m * nil" => "cannot multiply Quantity by Nil"
  }.each do |expression, message|
    it "are a TypeError for #{expression}" do
      expect(error_of(expression)).to eq([ "TypeError", message ])
    end
  end

  it "take a percentage of numbers only" do
    expect(error_of("5% * nil")[1]).to eq("cannot apply percent to non-numeric")
    expect(run("[200 - 5%, 200 * 5%]")).to eq([ 190, 10 ])
  end

  it "need integers for bits and numbers for a power" do
    [ "5 & nil", "true & false", "nil | 1", "[1] ^ [2]", "{a: 1} & 2" ].each do |expression|
      expect(error_of(expression)[1]).to eq("bitwise operation requires integer arguments"), expression
    end
    expect(error_of("nil ** 2")[1]).to eq("expected numeric type")
  end

  it "do the same in an assignment, a loop, a lambda and a function" do
    expect(run("a = [1, 2]\na -= 1\na *= 3\ns = \"ab\"\ns *= 2\n[a, s]")).to eq([ [ 0, 3 ], "abab" ])
    expect(error_of("x = 5\n  x -= nil")[1]).to eq("cannot subtract Nil from Int")
    expect(error_of("i = 0\n  while i < 3\n    i = i - nil")[1]).to eq("cannot subtract Nil from Int")
    expect(run("sub = -> (a, b) a - b\nsub.call([4, 5], 1)")).to eq([ 3, 4 ])
    expect(run("-> sub(a, b)\n  a - b\nsub([4, 5], 1)")).to eq([ 3, 4 ])
  end

  it "go to the object, on either side of +" do
    point = "+ P\n  -> new(@x)\n  -> +(o)\n    \"plus [o]\"\n  -> -(o)\n    \"minus [o]\"\np = P.new(1)\n"
    expect(run("#{point}[p << 3, p >> 3, 3 + p, [p] + 1]")).to eq([ "plus 3", "minus 3", "plus 3", [ "plus 1" ] ])
    expect(run("#{point}p <<= 4\np")).to eq("plus 4")
    expect(run("#{point}begin\n  p * 2\nrescue e\n  \"[e]\"")).to eq("undefined method '*' for P")
  end

  it "find no order between values of different kinds" do
    expect(run("[5 < nil, nil < 5, \"a\" >= 5, :a <= \"b\", [1] > 2, true > false, {a: 1} <= {a: 1}, $4 < 5]").uniq).to eq([ false ])
    expect(run("x = nil\nn = 0\nwhile n < x\n  n += 1\nn")).to eq(0)
    expect(run("-> less(a, b)\n  a < b\n[less(1, nil), less(1, 2), [3, nil].select(-> (v) v > 2)]")).to eq([ false, true, [ 3 ] ])
    expect { run("5 kg < 3 m") }.to raise_error(Tungsten::DimensionError)
  end

  it "compare arrays element by element" do
    expect(run("[[1, 2] < [1, 3], [1, 2] <= [1, 2], [2] > [1, 9], [1, nil] < [1, 3]]")).to eq([ true, true, true, false ])
  end

  it "compare objects by their <=>, on either side" do
    point = "+ P\n  ro :x\n  -> new(@x)\n  -> <=>(o)\n    @x <=> (type(o) == \"P\" ? o.x : o)\n" \
            "+ Q\n  -> new(@x)\na = P.new(1)\nb = P.new(2)\nq = Q.new(1)\n"
    expect(run("#{point}[a < b, a > b, b >= a, a <= a, 1 < b, 2 <= b, 5 < b]")).to eq([ true, false, true, true, true, true, false ])
    expect(run("#{point}[q < 1, 1 < q, q >= q]")).to eq([ false, false, false ])
  end

  it "compare dates with times" do
    day = "2024-01-15"
    expect(run("[#{day} < #{day}T10:00:00Z, #{day}T09:00:00Z < #{day}T10:00:00Z, #{day}T09:00:00Z > #{day}, #{day} < 5]"))
      .to eq([ true, true, true, false ])
  end

  it "step a range by a positive number" do
    expect(run("[(1..9) / 3, (1...9) / 4, (5..1) / 1]")).to eq([ [ 1, 4, 7 ], [ 1, 5 ], [] ])
    expect(error_of("(1..9) / 0")[1]).to eq("range step must be positive")
  end
end
