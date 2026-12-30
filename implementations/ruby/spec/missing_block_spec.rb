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

  it "is an error for yield" do
    expect(run("-> once(x)\n  yield x\nbegin\n  once(3)\nrescue e\n  \"[e]\"")).to eq("no block given")
  end

  {
    "a function" => [ "-> apply(n, &block)\n  block(n) + block(2)\n", "apply" ],
    "a method" => [ "+ Box\n  -> apply(n, &block)\n    block(n) + block(2)\nbox = Box.new\n", "box.apply" ]
  }.each do |kind, (definition, name)|
    it "is called by its name in #{kind}" do
      expect(run("#{definition}#{name}(1) -> (x)\n  x * 3")).to eq(9)
      expect(run("#{definition}f = -> (x) x * 10\n#{name}(1, f)")).to eq(30)
    end

    it "is an error in #{kind} that got none, or something else in its place" do
      [ "#{name}(1)", "#{name}(1, \"b\")", "#{name}(1, 5)", "#{name}(1, [1, 2])", "#{name}(1, nil)" ].each do |call|
        expect(run("#{definition}begin\n  #{call}\nrescue e\n  \"[e]\"")).to eq("no block given")
      end
    end
  end

  it "is nil in a function that got none" do
    definition = "-> has(&block)\n  block == nil ? \"none\" : \"some\"\n"
    expect(run("#{definition}[has(), has(5)]")).to eq(%w[none some])
  end

  it "does not hide an argument too many" do
    expect { run("-> two(n, &block)\n  block(n)\ntwo(3, 4, 5)") }
      .to raise_error(/too many arguments for 'two' \(3 for 1\)/)
  end
end

RSpec.describe "a block that a method hands on" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  {
    "map" => [ "[1, 2].map(&block)", "(x) x + 1", [ 2, 3 ] ],
    "sort_by" => [ "[3, 1, 2].sort_by(&block)", "(x) 0 - x", [ 3, 2, 1 ] ],
    "find" => [ "[1, 5, 9].find(&block)", "(x) x > 3", 5 ],
    "reduce" => [ "[1, 2].reduce(0, &block)", "(a, b) a + b", 3 ],
    "map of a hash" => [ "{a: 1}.map(&block)", "(k, v) [k, v]", [ [ :a, 1 ] ] ],
    "map of a range" => [ "(1..3).map(&block)", "(x) x + 1", [ 2, 3, 4 ] ],
    "a function" => [ "two(5, &block)", "(x) x + 1", 6 ],
    "call" => [ "block.call(5)", "(x) x + 1", 6 ]
  }.each do |name, (call, block, value)|
    it "runs in #{name}" do
      code = "-> two(n, &block)\n  block(n)\n-> hand(&block)\n  #{call}\n"
      expect(run("#{code}hand() -> #{block}")).to eq(value)
      expect(run("#{code}f = -> #{block}\nhand(f)")).to eq(value)
    end
  end

  it "runs in the methods of a class and keeps its own variables" do
    code = "+ Box\n  -> new(@xs)\n  -> each(&block)\n    @xs.each(&block)\n  -> all(&block)\n    each(&block)\n"
    expect(run("#{code}t = 0\nBox.new([1, 2]).all -> (x)\n  t += x\nt")).to eq(3)
  end

  it "is a missing block if there is none" do
    code = "-> hand(&block)\n  [1, 2].map(&block)\nbegin\n  hand()\nrescue e\n  \"[e]\""
    expect(run(code)).to eq("no block given")
  end

  it "runs for yield and by its name" do
    code = "-> both(&block)\n  block(1) + yield(2)\nf = -> (x) x * 10\n"
    expect(run("#{code}[both(f), both(&f)]")).to eq([ 30, 30 ])
  end
end
