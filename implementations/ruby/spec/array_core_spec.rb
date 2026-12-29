RSpec.describe "core array APIs" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  it "keeps view writes visible through siblings until the writer grows" do
    result = run(<<~W)
      a = [8, 9, 10, 11]
      v = a.slice_view(1, 3)
      child = v.slice_view(-2, 5)
      other = a.slice(2, 2)
      child[0] = 23
      v.unshift(5)
      other[1] = 41
      [a, v, child, other]
    W

    expect(result).to eq([ [ 8, 9, 23, 41 ], [ 5, 9, 23, 11 ], [ 23, 41 ], [ 23, 41 ] ])
  end

  it "keeps copy independent and bounds writes to typed views" do
    expect(run(<<~W)).to eq([ 0, 1, 2 ])
      a = u8[3]
      v = a.slice_view(1, 2)
      v[0] = 1
      b = v.copy(0, 1)
      b[0] = 2
      [a[0], a[1], b[0]]
    W
    expect { run("a = u8[8]\nv = a.slice_view(1, 2)\nv[2] = 3") }.to raise_error(Tungsten::Error, /bounds/)
  end

  it "uses the same view semantics in the runtime entry point" do
    expect(run(<<~W)).to eq([ 5, 8, 7 ])
      a = [5, 6, 7]
      v = ccall("w_array_view", a, 1, 2)
      v[0] = 8
      a
    W
  end

  it "sorts arrays with a stable in-place mergesort" do
    result = run(<<~W)
      records = [[2, "a"], [1, "b"], [2, "c"], [1, "d"]]
      records.mergesort! -> (left, right)
        left[0] - right[0]
      records
    W

    expect(result).to eq([ [ 1, "b" ], [ 1, "d" ], [ 2, "a" ], [ 2, "c" ] ])
  end

  it "returns the array from mergesort!" do
    result = run(<<~W)
      a = [3, 1, 2]
      b = a.mergesort!
      [a, b]
    W

    expect(result).to eq([ [ 1, 2, 3 ], [ 1, 2, 3 ] ])
  end

  it "returns a sorted copy from sort" do
    result = run(<<~W)
      a = [3, 1, 2]
      b = a.sort
      [a, b]
    W

    expect(result).to eq([ [ 3, 1, 2 ], [ 1, 2, 3 ] ])
  end

  it "shuffles through Fisher-Yates without losing elements" do
    result = run(<<~W)
      a = [1, 2, 3, 4]
      b = a.shuffle
      c = a.shuffle!
      [a.sort, b.sort, c.sort]
    W

    expect(result).to eq([ [ 1, 2, 3, 4 ], [ 1, 2, 3, 4 ], [ 1, 2, 3, 4 ] ])
  end

  it "preserves the indexed gather shuffle overload" do
    expect(run("[10, 20, 30].shuffle([2, 0, 2])")).to eq([ 30, 10, 30 ])
  end

  it "supports Ruby-compatible rotate counts" do
    result = run(<<~W)
      [
        [0, 1, 2, 3].rotate,
        [0, 1, 2, 3].rotate(2),
        [0, 1, 2, 3].rotate(6),
        [0, 1, 2, 3].rotate(0),
        [0, 1, 2, 3].rotate(-1),
        [0, 1, 2, 3].rotate(-5),
        [].rotate,
        [1].rotate(99)
      ]
    W

    expect(result).to eq([
      [ 1, 2, 3, 0 ],
      [ 2, 3, 0, 1 ],
      [ 2, 3, 0, 1 ],
      [ 0, 1, 2, 3 ],
      [ 3, 0, 1, 2 ],
      [ 3, 0, 1, 2 ],
      [],
      [ 1 ]
    ])
  end

  it "rotates arrays in place" do
    result = run(<<~W)
      a = [0, 1, 2, 3]
      r = a.rotate!(2)
      [a, r]
    W

    expect(result).to eq([ [ 2, 3, 0, 1 ], [ 2, 3, 0, 1 ] ])
  end

  it "keeps array methods working after Array core autoloads" do
    result = run(<<~W)
      Array
      [
        [3, 1, 2].sort,
        [10, 20, 30].shuffle([2, 0, 2]),
        [0, 1, 2, 3].rotate(2)
      ]
    W

    expect(result).to eq([ [ 1, 2, 3 ], [ 30, 10, 30 ], [ 2, 3, 0, 1 ] ])
  end

  it "keeps block mergesort working after Array core autoloads" do
    result = run(<<~W)
      Array
      records = [[2, "a"], [1, "b"], [2, "c"], [1, "d"]]
      records.mergesort! -> (left, right)
        left[0] - right[0]
      records
    W

    expect(result).to eq([ [ 1, "b" ], [ 1, "d" ], [ 2, "a" ], [ 2, "c" ] ])
  end
end
