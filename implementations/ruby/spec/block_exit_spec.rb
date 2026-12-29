# frozen_string_literal: true

# spec/parity/break_ends_the_call_spec.w and ensure_on_block_exit_spec.w compare
# the engines. These are the cases that they leave out.
RSpec.describe "leaving a block or a lambda" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  callee = <<~W
    -> callee(stop, &b)
      return :early if stop
      while true
        b(1)
        break
      :end
  W

  it "returns through a method with a return and a loop of its own" do
    code = "#{callee}-> f(stop)\n  callee(stop) -> (x)\n    return \"got [x]\"\n  \"after\"\n[f(false), f(true)]"
    expect(run(code)).to eq([ "got 1", "after" ])
  end

  it "breaks out of a method with a loop of its own" do
    expect(run("#{callee}r = callee(false) -> (x)\n  break\nr")).to be_nil
    expect(run("#{callee}r = callee(false) -> (x)\n  next 5\nr")).to eq(:end)
  end

  it "returns from the function around a lambda" do
    expect(run("-> f(x)\n  g = -> (n)\n    return :neg if n < 0\n    n\n  [g.call(1), g.call(x)]\n[f(2), f(-1)]"))
      .to eq([ [ 1, 2 ], :neg ])
    expect(run("-> f\n  [3, 4].map(-> (n) return n * 10)\n  :no\nf()")).to eq(30)
  end

  it "returns from the lambda outside of functions" do
    expect(run("g = -> (n)\n  return n + 1\n  0\n[g.call(1), g.call(2)]")).to eq([ 2, 3 ])
  end

  it "ends the program with a return outside of functions" do
    expect(run("out = [1]\n[2, 3].each -> (n)\n  out.push(n)\n  return out\nout.push(4)")).to eq([ 1, 2 ])
  end

  it "raises when the function has ended already" do
    code = "-> keep(&b)\n  b\n-> make\n  keep() -> (x)\n    return x\nb = make()\nbegin\n  b.call(1)\nrescue e\n  \"[e]\""
    expect(run(code)).to eq("cannot return from block after enclosing function has exited")
  end

  it "gives a lambda or a block the value of next" do
    expect(run("f = -> (n)\n  next 5 if n == 2\n  n\n[f.call(1), f.call(2), [1, 2].map(f)]")).to eq([ 1, 5, [ 1, 5 ] ])
    expect(run("[1, 2].map -> (n)\n  next 5 if n == 2\n  n")).to eq([ 1, 5 ])
  end

  it "gives each of a class its receiver, and nil if it has arguments" do
    code = "+ Bag\n  -> each(&b)\n    b(1)\n    :own\n  -> each_from(n, &b)\n    b(n)\n    :own\n" \
           "b = Bag.new\nr = b.each -> (x)\n  break\ns = b.each -> (x)\n  x\nt = b.each_from(1) -> (x)\n  break\n[type(r), s, t]"
    expect(run(code)).to eq([ "Bag", :own, nil ])
  end
end

RSpec.describe "a break or next without a loop" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  it "is an error at the top level and in a method" do
    expect { run("break") }.to raise_error(Tungsten::Error, /break outside of a loop or block/)
    expect { run("-> f(x)\n  next if x\n  1\nf(true)") }.to raise_error(Tungsten::Error, /next outside of a loop or block/)
  end

  it "takes no value for break" do
    expect { Tungsten.parse("while true\n  break 5") }.to raise_error(Tungsten::Error, /break takes no value/)
  end
end

RSpec.describe "the variables of a block" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  it "are new for each call" do
    expect(run("fs = []\n[1, 2].each -> (x)\n  y = x * 10\n  fs.push(-> () y)\nfs.map(-> (f) f.call)")).to eq([ 10, 20 ])
  end

  it "are not the method's, unless the method has them first" do
    expect(run("y = 1\n[2, 3].each -> (x)\n  y = x\ny")).to eq(3)
    expect { run("-> f\n  [2].each -> (x)\n    z = x\n  z\nf()") }.to raise_error(Tungsten::Error, /z/)
  end
end

RSpec.describe "super and constructors" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  it "pass blocks on, in class methods too" do
    base = "+ A\n  ro :n\n  -> new(n, &b)\n    @n = b(n)\n  -> .make(x)\n    x + 1\n"
    expect(run("#{base}+ B < A\n  -> new(n, &b)\n    super(n, &b)\no = B.new(2) -> (x)\n  x * 5\no.n")).to eq(10)
    expect(run("#{base}+ B < A\n  -> .make(x)\n    super(x) * 2\nB.make(3)")).to eq(8)
  end

  it "name what is missing" do
    expect { run("+ A\n+ B < A\n  -> f(x)\n    super(x)\nB.new.f(1)") }
      .to raise_error(Tungsten::Error, %r{super: A has no f/1})
    expect { run("+ L\n  -> f\n    super()\nL.new.f") }.to raise_error(Tungsten::Error, /super: L has no superclass/)
    expect { run("+ X < Nope\n  -> f\n    1\nX.new") }.to raise_error(Tungsten::Error, /Undefined class 'Nope'/)
  end

  it "find a superclass that is defined later" do
    expect(run("+ B < A\n  -> g\n    f() + 1\n+ A\n  -> f\n    1\nB.new.g")).to eq(2)
  end

  it "make an object with new in a class method" do
    expect(run("+ M\n  ro :n\n  -> new(@n)\n  -> .of(x)\n    new(x + 1)\nM.of(1).n")).to eq(2)
  end
end

RSpec.describe "respond_to?" do
  it "looks at the value's class" do
    code = "+ A\n  -> f\n    1\n  -> .make\n    1\na = A.new\n" \
           "[a.respond_to?(:f), a.respond_to?(:map), A.respond_to?(:make), A.respond_to?(:f), [1].respond_to?(:map)]"
    expect(Tungsten::Interpreter.new.run(code)).to eq([ true, false, true, false, true ])
  end
end

RSpec.describe "a safe call" do
  it "is nil for nil, with arguments and with a block" do
    run = ->(code) { Tungsten::Interpreter.new.run(code) }
    expect(run["n = nil\n[n&.size, n&.first(2), n&.map(-> (x) x)]"]).to eq([ nil, nil, nil ])
    expect(run["n = nil\nn&.map -> (x) x"]).to be_nil
    expect(run["a = [1, 2]\na&.map -> (x) x + 1"]).to eq([ 2, 3 ])
    expect { run["n = nil\nn.size"] }.to raise_error(Tungsten::Error, /undefined method 'size' for Nil/)
  end
end
