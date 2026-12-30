RSpec.describe "a lambda or method inside another one" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  it "keeps the parameters of a one-line lambda" do
    expect { run(<<~W) }.to output("<a>|<b> 2\n").to_stdout
      show = -> (a) << a.map(-> (x) "<[x]>").join("|") + " [a.size]"
      show("a,b".split(","))
    W
    expect(run("f = -> (a, b) a.map(-> (x) x * b)\nf([1, 2], 3)")).to eq([ 3, 6 ])
    expect(run("f = -> (a) -> (b) a + b\nf(1).call(2)")).to eq(3)
  end

  it "keeps the parameters of a lambda with a body below it" do
    expect(run(<<~W)).to eq([ 3, 6, 3 ])
      f = -> (a, b)
        c = a.map(-> (x) x * b)
        c.push(b)
      f([1, 2], 3)
    W
  end

  it "keeps the parameters after a lambda as a default value" do
    expect(run("-> f(a, g = -> (x) x + 1, b = 2)\n  g(a) + b\nf(1)")).to eq(4)
  end
end
