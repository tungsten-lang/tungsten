# Methods that call their block.
RSpec.describe "a method that calls its block" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  def error_of(expression)
    run("begin\n  #{expression}\nrescue e\n  \"[e]\"")
  end

  [
    "[1, 2].each", "(1..3).each", "{a: 1}.each", "[1, 2].map", "[1, 2].select", "[1, 2].each_with_index",
    "[1, 2, 3].each_slice(2)", "[1, 2, 3].each_slice(2).to_a", "[1, 2].group_by", "[1, 2].sort_by",
    "{a: 1}.each_pair", "[1, 2].each_with_object([])", "3.times"
  ].each do |call|
    it "is an error without one: #{call}" do
      expect(error_of(call)).to eq("no block given")
    end
  end

  it "does not miss a block that it would not call" do
    expect(run("[[].each, [].map, [].each_slice(2)]")).to eq([ [], [], [] ])
    expect(run("[[2, 1].sort, [1, 1].uniq, [1, 2].any?, [1, 2].count]")).to eq([ [ 1, 2 ], [ 1 ], true, 2 ])
  end

  it "steps through a range without one" do
    expect(run("[(1..10).step(3), (10..1).step(3)]")).to eq([ [ 1, 4, 7, 10 ], [] ])
  end

  it "answers the lazy views of a text" do
    expect(run("\"héb\".each_byte").w_class.name).to eq("StringBytes")
    expect(run("[\"é\".each_byte.to_a, \"é\".each_codepoint.to_a]")).to eq([ [ 195, 169 ], [ 233 ] ])
    expect(run("[\"héb\".each_character.to_a, \"héb\".each_grapheme.to_a].map(-> (list) list.join(\"|\"))"))
      .to eq([ "h|é|b", "h|é|b" ])
    expect(run("\"a\\nb\".each_line.to_a")).to eq([ "a\n", "b" ])
  end

  it "goes through a text with one" do
    expect(run("out = []\n\"héb\".each_character -> (c)\n  out.push(\"[c]\")\nout")).to eq(%w[h é b])
    expect(run("out = []\n\"abc\".each_byte -> (b)\n  break if b == 99\n  out.push(b)\nout")).to eq([ 97, 98 ])
  end

  it "calls a block by the name of its parameter" do
    expect(run(<<~W)).to eq([ 10, 20 ])
      + Twice
        -> new(@values)
        -> each(&block)
          @values.each -> (value)
            block(value * 10)
          self
      out = []
      Twice.new([1, 2]).each -> (x)
        out.push(x)
      out
    W
  end
end
