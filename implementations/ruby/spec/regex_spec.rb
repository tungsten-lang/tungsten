# Patterns read the same as in the compiler and the interpreter (core/regex.w).
RSpec.describe Tungsten::Regex do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  def gsub(text, pattern, options = nil, by: "x")
    described_class.new(pattern, options).gsub(text, by)
  end

  it "knows the letters, digits and spaces of every script" do
    expect(gsub("é1 b", '\w')).to eq("xx x")
    expect(gsub("naïve", '\w+')).to eq("x")
    expect(gsub("١٢a", '\d')).to eq("xxa")
    expect(gsub("a١", '\D')).to eq("x١")
    expect(gsub("é-1", '\W')).to eq("éx1")
    expect(gsub("a\u00a0b c", '\s')).to eq("axbxc")
    expect(gsub("a\u00a0b", '\S')).to eq("x\u00a0x")
  end

  it "takes no marks, other numbers or ties for a part of a word" do
    expect(described_class.new('\w+').scan_all("e\u0301b x²y a‿b é_1")).to eq(%W[e b x y a b é_1])
  end

  it "knows them inside character classes" do
    expect(gsub("é-1 ", '[\w-]')).to eq("xxx ")
    expect(gsub("-é1z ", '[\w-z]')).to eq("xxxx ")
    expect(gsub("é a", '[^\w]')).to eq("éxa")
    expect(gsub("é a", '[\Wa]')).to eq("éxx")
    expect(gsub("a١b", '[\da]')).to eq("xxb")
    expect(gsub("é1a", '[\w&&[^a]]')).to eq("xxa")
    expect(gsub("é a", '[[:space:]a]')).to eq("éxx")
    expect(gsub("a]b", "[]a]")).to eq("xxb")
  end

  it "finds the ends of words of every script" do
    expect(gsub("é b", '\b', by: "|")).to eq("|é| |b|")
    expect(gsub("née", '\Be', by: "|")).to eq("né|")
    expect(gsub("née", '\be', by: "|")).to eq("née")
    expect(gsub("a\bb", '[\b]')).to eq("axb")
    expect(gsub("éab", '(?<=\bé)a')).to eq("éxb")
  end

  it "matches ^ after a line break that ends the text" do
    expect(gsub("a\nb\n", "^", by: ">")).to eq(">a\n>b\n>")
    expect(gsub("a\nb", "^", by: ">")).to eq(">a\n>b")
    expect(gsub("a^b", '[b^]')).to eq("axx")
    expect(gsub("a^b", '\^')).to eq("axb")
    expect(gsub("x\nab", "(?<=^a)b")).to eq("x\nax")
  end

  it "leaves comments and the signs after them alone" do
    expect(gsub("ab", "a # ^ [ \\w\n b", "x", by: "-")).to eq("-")
    expect(gsub("ab", "(?x: a # ( [\n )b", by: "-")).to eq("-")
    expect(gsub("a# b", "(?x: a)# b", by: "-")).to eq("-")
    expect(gsub("ab", "a(?# ^ [ )b", by: "-")).to eq("-")
  end

  it "keeps its source and options" do
    regex = run('/a\d/ix')
    expect([ regex.source, regex.to_s, regex.options ]).to eq([ 'a\d', 'a\d', "ix" ])
    expect(run('"[/a\d/] [type(/a/)]"')).to eq('a\d Regex')
    expect(run("/a/.is_a?(Regex)")).to be(true)
  end

  it "shows a faulty pattern as it was written" do
    expect { described_class.new('\w(') }.to raise_error(RegexpError, %r{/\\w\(/})
  end

  it "answers match with the match and its groups" do
    expect(run('/(\w)(\d)?/.match("é1")')).to eq(%w[é1 é 1])
    expect(run('/(\w)(\d)?/.match("é")')).to eq([ "é", "é", nil ])
    expect(run('/x/.match("é")')).to be_nil
  end

  it "is what Regex.new and to_regex make" do
    expect(run('"é1 b".gsub(Regex.new("\\\\w"), "x")')).to eq("xx x")
    expect(run('Regex.new("A", "i").match?("a")')).to be(true)
    expect(run('["a.b".to_regex.match?("axb"), "a.b".to_regex.match?("a.b")]')).to eq([ false, true ])
  end

  it "is used by case and by the match operator" do
    expect(run(<<~W)).to eq("é")
      case "é1"
        /^(\\w)\\d$/ => $1
    W
    expect(run('"é" =~ /^\w$/')).to be(true)
    expect(run("5 =~ /5/")).to be(false)
  end
end
