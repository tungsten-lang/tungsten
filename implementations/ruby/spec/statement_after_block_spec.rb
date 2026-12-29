# frozen_string_literal: true

# The end of a block swallows the newline after it. The next line is a statement
# of its own all the same.
RSpec.describe "a line after the end of a block" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  blocks = {
    "while" => "  while n > 7\n    n -= 1\n",
    "until" => "  until n < 8\n    n -= 1\n",
    "loop" => "  loop\n    break\n",
    "if" => "  if n > 9\n    n += 1\n",
    "if with else" => "  if n > 9\n    n += 1\n  else\n    3\n",
    "unless" => "  unless n > 1\n    n += 1\n",
    "begin with rescue" => "  begin\n    1\n  rescue e\n    n = 0\n",
    "begin with ensure" => "  begin\n    1\n  ensure\n    2\n",
    "case" => "  case\n  when n > 9\n    n += 1\n",
    "case with a subject" => "  case n\n  when 1\n    n += 1\n  else\n    3\n",
    "with" => "  with i in 0...n\n    i\n",
    "parallel with" => "  parallel with i in 0...n\n    i\n",
    "a call with a block" => "  [1, 2].each -> (k)\n    k\n",
    "a call without arguments" => "  2.times ->\n    1\n",
    "an assigned if" => "  z = if n > 1\n    3\n  else\n    4\n",
    "an assigned lambda" => "  z = -> (q)\n    q + 1\n"
  }

  lines = {
    "-n" => -7, "- n" => -7, "-n * 2" => -14, "-(n + 1)" => -8, "-n if n > 1" => -7, "-n.abs" => -7,
    "[n, 1]" => [ 7, 1 ], "[n]" => [ 7 ], "[]" => [], "[n, 1].size" => 2, "(n + 1)" => 8,
    "*a, b = [1, 2, 3]\n  [a, b]" => [ [ 1, 2 ], 3 ]
  }

  blocks.each do |name, block|
    it "is a statement after #{name}" do
      lines.each do |line, value|
        expect(run("-> f(n)\n#{block}  #{line}\nf(7)")).to eq(value), "#{line} after #{name}"
      end
    end
  end

  it "goes on with the value where it cannot be a statement" do
    block = "  if n > 1\n    n + 1\n"
    { ".to_s" => "8", "* 3" => 24, "&& 3" => 3, "== 8" => true, "? 1 : 2" => 1, "|> type" => "Int" }.each do |line, value|
      expect(run("-> f(n)\n#{block}  #{line}\nf(7)")).to eq(value), line
    end
  end

  it "is a heading if it is a hint" do
    expect(run("-> f(n)\n  while n > 5\n    n -= 1\n  ## Rounding - to the next even number\n  n\nf(7)")).to eq(5)
  end

  it "stays one expression in parentheses and after an operator" do
    expect(run("a = 5\n(a -\n  3)")).to eq(2)
    expect(run("[1,\n  -2,\n  [3]]")).to eq([ 1, -2, [ 3 ] ])
  end
end

RSpec.describe "a multiple assignment with a condition" do
  it "takes the condition for the whole statement" do
    code = "-> f(c)\n  a, b = 1, 2\n  a, b = b, a if c\n  a, b = 0, 0 unless c\n  [a, b]\n"
    expect(Tungsten::Interpreter.new.run("#{code}[f(true), f(false)]")).to eq([ [ 2, 1 ], [ 0, 0 ] ])
  end
end
