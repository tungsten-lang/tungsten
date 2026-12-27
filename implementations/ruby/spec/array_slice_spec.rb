# frozen_string_literal: true

require "tungsten"

# spec/parity/array_slice_sharing_spec.w compares the engines. Here are the
# methods that a program gets from Ruby's Array in this engine only.
RSpec.describe "Array slices" do
  def slice(array, range) = Tungsten::Runtime::SharedArray.slice(array, range)

  writes = {
    "compact!" => ->(a) { a.compact! },
    "delete_if" => ->(a) { a.delete_if { |x| x == 1 } },
    "filter!" => ->(a) { a.filter! { |x| x == 1 } },
    "keep_if" => ->(a) { a.keep_if { |x| x == 1 } },
    "reject!" => ->(a) { a.reject! { |x| x == 1 } },
    "select!" => ->(a) { a.select! { |x| x == 1 } },
    "replace" => ->(a) { a.replace([ 7, 8 ]) },
    "reverse!" => ->(a) { a.reverse! },
    "shuffle!" => ->(a) { a.shuffle!(random: Random.new(1)) },
    "slice!" => ->(a) { a.slice!(0, 2) },
    "sort_by!" => ->(a) { a.sort_by!(&:to_i) },
    "uniq!" => ->(a) { a.uniq! },
    "collect!" => ->(a) { a.collect!(&:to_s) }
  }

  it "covers every Array method that writes" do
    writers = ::Array.instance_methods(false).select { |name| name.end_with?("!") }
    expect(writers - Tungsten::Runtime::SharedArray.instance_methods(false)).to be_empty
  end

  writes.each do |name, write|
    it "writes through with #{name}" do
      array = [ 9, 1, nil, 1, 4, 9 ]
      part = slice(array, 1..4)
      write.call(part)

      expected = [ 9, 1, nil, 1, 4, 9 ]
      changed = expected[1..4].tap(&write)
      expected[1, changed.size] = changed
      expect([ part, array ]).to eq([ changed, expected ])
    end

    it "refuses #{name} on a frozen slice" do
      array = [ 9, 1, nil, 1, 4, 9 ]
      part = slice(array, 1..4).freeze
      expect { write.call(part) }.to raise_error(FrozenError, "can't modify frozen Array")
      expect(array).to eq([ 9, 1, nil, 1, 4, 9 ])
    end
  end

  it "moves a slice that grows to elements of its own" do
    { concat: [ [ 5 ] ], append: [ 5 ], prepend: [ 5 ] }.each do |name, args|
      array = [ 1, 2, 3 ]
      part = slice(array, 0..1)
      part.public_send(name, *args)
      part[0] = 0
      expect([ part.size, part.frozen?, array ]).to eq([ 3, false, [ 1, 2, 3 ] ])
    end
  end

  it "keeps copies apart" do
    array = [ 1, 2, 3 ]
    part = slice(array, 0..1)
    [ part.dup, part.clone, array.dup, array.clone ].each { |copy| copy[0] = 9 }
    expect([ array, part ]).to eq([ [ 1, 2, 3 ], [ 1, 2 ] ])
    slice(array.dup, 0..1)[0] = 9
    expect(array).to eq([ 1, 2, 3 ])
  end

  it "forgets slices that nobody uses" do
    array = [ 1, 2, 3 ]
    1000.times { slice(array, 0..1) }
    2.times { GC.start }
    expect(array.shared_place.group.instance_variable_get(:@places).size).to be < 10
  end

  it "shares the elements of a byte array" do
    bytes = Tungsten::ByteArray.new([ 1, 2, 3 ])
    part = bytes[1..2]
    part[0] = 9
    bytes[2] = 8
    expect([ bytes.bytes, part ]).to eq([ [ 1, 9, 8 ], [ 9, 8 ] ])
  end
end
