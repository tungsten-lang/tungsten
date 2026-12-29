# `name/2` without spaces is one token in a method's name. In an expression it
# divides, or it names a function as a lambda of that many arguments.
RSpec.describe "a name, a slash and a number" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  def with_lexer(mode)
    previous = ENV["TUNGSTEN_LEXER"]
    ENV["TUNGSTEN_LEXER"] = mode
    yield
  ensure
    previous ? ENV["TUNGSTEN_LEXER"] = previous : ENV.delete("TUNGSTEN_LEXER")
  end

  %w[codepoint regex].each do |mode|
    context "with the #{mode} lexer" do
      around { |example| with_lexer(mode) { example.run } }

      it "divides a variable" do
        expect(run("half = 10\n[half/2, half/2 + 1, 3 + half/5, half /2, half/ 2]")).to eq([ 5, 6, 5, 5, 5 ])
        expect(run("half = 10\nm = 9\nhalf/2 + m/3")).to eq(8)
        expect(run("half = 10\n\"[half/2]/[half/5]\"")).to eq("5/2")
        expect(run("half = 10\nhalf/2 == 5 ? \"t\" : \"f\"")).to eq("t")
      end

      it "divides a parameter" do
        expect(run("-> f(n) n/2\nf(8)")).to eq(4)
        expect(run("-> f(n)\n  n/2 + 1\nf(8)")).to eq(5)
        expect(run("[2, 4].map(-> (z) z/2)")).to eq([ 1, 2 ])
      end

      it "still reads the arity in a method's name" do
        expect(run("-> add/2 @1 + @2\nadd(3, 4)")).to eq(7)
        expect(run("+ P\n  -> .twice/1 @1 * 2\nP.twice(4)")).to eq(8)
      end

      it "reads the arity in an operator's name" do
        expect(run("+ P\n  -> <=>/1\n    3\nP.new <=> 5")).to eq(3)
        expect(run("+ P\n  -> ==(other) true\nP.new == 5")).to be(true)
        # The slash is no division that goes on in the next line.
        expect(run("+ P\n  -> +/1\n  # A comment.\n  -> two\n    2\nP.new.two")).to eq(2)
      end

      it "loads core source for a method that it does not know" do
        expect(run("begin\n  5.no_such\nrescue e\n  e.message")).to eq("undefined method 'no_such' for Int")
        expect(run("Regex.new(\"b\").match?(\"abc\")")).to be(true)
      end
    end
  end

  it "divides by a decimal" do
    expect(run("half = 10\nhalf/2.5")).to eq(4)
  end

  it "names a function when there is no such variable" do
    expect(run("-> add(a, b) a + b\nh = add/2\nh.call(3, 4)")).to eq(7)
    expect(run("-> dbl(a) a * 2\nlist = [1, 2]\nlist.map(dbl/1)")).to eq([ 2, 4 ])
  end

  it "divides a variable that hides a function" do
    expect(run("-> add(a, b) a + b\n-> go(add)\n  add/2\ngo(8)")).to eq(4)
  end

  it "refuses an arity that the function does not have" do
    expect { run("-> add(a, b) a + b\nadd/3") }
      .to raise_error(Tungsten::Error, /'add\/3' takes 2 arguments, got 3/)
  end

  it "reports a name that is neither" do
    expect { run("nope/2") }.to raise_error(Tungsten::Error, /Undefined variable or method 'nope'/)
  end
end
