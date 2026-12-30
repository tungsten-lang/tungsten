# frozen_string_literal: true

RSpec.describe "the variables of a lambda" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  it "are those of the program where it has them" do
    expect(run("g = 1\nset = -> (k) g = k\nset.call(5)\ng")).to eq(5)
    expect(run("n = 1\nf = -> ()\n  n += 1\nf.call()\nf.call()\nn")).to eq(3)
  end

  it "are those of the function and the method around it" do
    expect(run("-> f(n)\n  g = 1\n  set = -> (k)\n    g = k\n  set.call(n)\n  g\nf(5)")).to eq(5)
    expect(run("+ Box\n  -> run\n    n = 1\n    f = -> (k)\n      n = k\n    f.call(8)\n    n\nBox.new.run")).to eq(8)
    expect(run("-> f\n  a, b = 1, 2\n  swap = -> ()\n    a, b = b, a\n  swap.call()\n  [a, b]\nf()")).to eq([ 2, 1 ])
    code = "-> f\n  x = 1\n  a = -> ()\n    b = -> ()\n      x = 7\n    b.call()\n  a.call()\n  x\nf()"
    expect(run(code)).to eq(7)
  end

  it "are its own otherwise" do
    code = "-> f(n)\n  set = -> (k)\n    t = k\n    t + 1\n  r = set.call(n)\n  t = 3\n  set.call(9)\n  [r, t]\nf(5)"
    expect(run(code)).to eq([ 6, 3 ])
    code = "walk = nil\nout = []\nwalk = -> (d)\n  kids = [d * 2, d * 2 + 1]\n  if d < 2\n    " \
           "kids.each -> (k) walk.call(k)\n  out.push([d, kids])\nwalk.call(1)\nout"
    expect(run(code)).to eq([ [ 2, [ 4, 5 ] ], [ 3, [ 6, 7 ] ], [ 1, [ 2, 3 ] ] ])
    code = "-> f\n  a = -> ()\n    t = 4\n    [1].each -> (k)\n      t += k\n    t\n  [a.call(), a.call()]\nf()"
    expect(run(code)).to eq([ 5, 5 ])
  end

  it "are not changed by a parameter of the same name" do
    expect(run("-> f\n  x = 5\n  g = -> (x)\n    x = 9\n    x\n  [g.call(1), x]\nf()")).to eq([ 9, 5 ])
  end

  it "live as long as the lambda" do
    code = "-> make\n  n = 0\n  -> ()\n    n += 1\n    n\na = make()\nb = make()\na.call()\na.call()\n[a.call(), b.call()]"
    expect(run(code)).to eq([ 3, 1 ])
  end

  it "leave a function's variables apart from the program's" do
    expect(run("n = 1\n-> bump\n  n = 5\n  n\nbump()\nn")).to eq(1)
  end

  it "belong to a value: a lambda without parameters runs when it is called" do
    expect(run("n = 0\nf = -> () n += 1\ng = f\nbefore = n\ng.call()\n[before, n]")).to eq([ 0, 1 ])
  end
end

RSpec.describe "nil for a parameter with a default" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  it "takes the default" do
    expect(run("-> f(n = 7)\n  n\n[f(nil), f(), f(3), f(false)]")).to eq([ 7, 7, 3, false ])
    expect(run("-> f(a = 1, b = a + 1)\n  [a, b]\n[f(nil, nil), f(5, nil), f(nil, 5)]")).to eq([ [ 1, 2 ], [ 5, 6 ], [ 1, 5 ] ])
    expect(run("-> f(*xs, n = 7)\n  [xs, n]\nf(1, nil)")).to eq([ [ 1 ], 7 ])
    expect(run("-> f(n = nil)\n  n\nf(nil)")).to be_nil
  end

  it "takes it in constructors, methods and class methods" do
    code = "+ Box\n  ro :n\n  -> new(@n = 7)\n  -> f(n = 8)\n    n\n  -> .make(n = 9)\n    n\n"
    expect(run("#{code}[Box.new(nil).n, Box.new.f(nil), Box.make(nil)]")).to eq([ 7, 8, 9 ])
    expect(run("\"abc\".lpad(5, nil)")).to eq("  abc")
  end

  it "stays nil where there is no default" do
    expect(run("-> f(a, n = 7)\n  [a, n]\nf(nil, nil)")).to eq([ nil, 7 ])
  end
end
