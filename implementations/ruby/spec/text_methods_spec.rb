# The methods of a text that look for another text or for a pattern.
RSpec.describe "the methods of a text" do
  def run(code)
    Tungsten::Interpreter.new.run(code)
  end

  def answers(*expressions)
    run("[#{expressions.join(", ")}]")
  end

  def error_of(expression)
    run("begin\n  #{expression}\nrescue e\n  [e.class.name, e.message]")
  end

  it "splits at every separator, also at the ends" do
    expect(run('"a,b,".split(",")')).to eq([ "a", "b", "" ])
    expect(run('"a,b,,".split(",")')).to eq([ "a", "b", "", "" ])
    expect(run('",".split(",")')).to eq([ "", "" ])
    expect(run('"".split(",")')).to eq([])
    expect(run('" a  b ".split(" ")')).to eq([ "", "a", "", "b", "" ])
    expect(run('" a  b ".split')).to eq([ "", "a", "", "b", "" ])
    expect(run('"héy".split("")')).to eq(%w[h é y])
  end

  it "splits at a pattern" do
    expect(run('"a1b2".split(/\d/)')).to eq([ "a", "b", "" ])
    expect(run('"a1b2c".split(/(\d)/)')).to eq(%w[a b c])
    expect(run('"héy".split(/x*/)')).to eq([ "h", "é", "y", "" ])
    expect(run('"".split(/\d/)')).to eq([ "" ])
  end

  it "counts occurrences of a text and matches of a pattern" do
    expect(answers('"hello".count("lo")', '"aaaa".count("aa")', '"abc".count("x")', '"abc".count("")'))
      .to eq([ 1, 2, 0, 0 ])
    expect(answers('"a1b22".count(/\d/)', '"a1b22".count(/\d+/)', '"é1é".count(/\w/)')).to eq([ 3, 2, 3 ])
  end

  it "finds the first and last place of a text, in bytes" do
    expect(answers('"héllo".index("l")', '"héllo".index("l", 4)', '"héllo".index("l", -1)', '"héllo".index("x")'))
      .to eq([ 3, 4, nil, nil ])
    expect(answers('"héllo".rindex("l")', '"héllo".rindex("")', '"lll".rindex("ll")', '"héllo".rindex("l", 3)'))
      .to eq([ 4, 6, 1, 3 ])
  end

  it "finds the first and last place of a pattern, in bytes" do
    expect(answers('"héllo".index(/l+/)', '"héllo".index(/l/, 4)', '"héllo".index(/l/, 2)', '"héllo".index(/x/)'))
      .to eq([ 3, 4, 3, nil ])
    expect(answers('"héllo".rindex(/l/)', '"héllo".rindex(/l/, 3)', '"héllo".rindex(/x/)')).to eq([ 4, 3, nil ])
  end

  it "tells whether a pattern matches" do
    expect(answers('"a1".include?(/\d/)', '"a1".includes?(/x/)', '"a1".contains?(/\d/)')).to eq([ true, false, true ])
    expect(answers('"a1b22".starts_with?(/a/)', '"a1b22".starts_with?(/1/)')).to eq([ true, false ])
  end

  it "takes several beginnings and ends" do
    expect(answers('"abc".starts_with?("x", "a")', '"abc".ends_with?("x", "c")')).to eq([ true, true ])
  end

  it "answers slice and [] with the matched text" do
    expect(answers('"a1b22".slice(/\d+/)', '"a1b22"[/b(\d)/]', '"a1b22"[/x/]', '"a1b22"["b2"]', '"a1b22".slice("x")'))
      .to eq([ "1", "b2", nil, "b2", nil ])
  end

  it "keeps slices by position" do
    expect(answers('"héllo"[1]', '"héllo"[-1]', '"héllo"[9]', '"héllo"[1..2]', '"héllo".slice(1, 2)'))
      .to eq([ "é", "o", nil, "él", "é" ])
    expect(answers('"abc"[8..9]', '"abc"[-9..1]', '"abc".slice(9, 1)', '"abc".slice(-9, 2)', '"abc"[10 ** 20]'))
      .to eq([ "", "ab", "", "ab", nil ])
  end

  it "takes the name of a Symbol for a text" do
    expect(answers('"abc".index(:b)', '"abc".include?(:x)', ':hello.index("l")', ':hello.count("l")'))
      .to eq([ 1, false, 2, 2 ])
  end

  describe "an argument that is neither text nor pattern" do
    calls = %w[index rindex include? includes? contains? starts_with? ends_with? count split scan]
    values = {
      "5" => "Int", "nil" => "Nil", "~1.5" => "Float", "10 ** 20" => "BigInt", "[1]" => "Array", "true" => "Boolean"
    }

    calls.product(values.keys).each do |call, value|
      next if call == "split" && value == "nil"

      it "is a TypeError for #{call}(#{value})" do
        expect(error_of("\"abc\".#{call}(#{value})"))
          .to eq([ "TypeError", "no implicit conversion of #{values[value]} into String" ])
      end
    end

    it "is a TypeError for ends_with? with a pattern" do
      expect(error_of('"abc".ends_with?(/c/)'))
        .to eq([ "TypeError", "no implicit conversion of Regex into String" ])
    end

    it "is a TypeError where a position belongs" do
      expect { run('"abc".slice(nil)') }.to raise_error(Tungsten::Error, /conversion of Nil into Int/)
      expect { run('"abc"[true]') }.to raise_error(Tungsten::Error, /conversion of Boolean into Int/)
      expect { run('"abc".index("b", "1")') }.to raise_error(Tungsten::Error, /conversion of String into Int/)
    end
  end

  it "takes a text apart at the first or last separator" do
    expect(answers('"a,b,c".partition(",")', '"a,b,c".rpartition(",")')).to eq([ %w[a , b,c], %w[a,b , c] ])
    expect(answers('"éa1b22é".partition(/\d+/)', '"éa1b22é".rpartition(/\d+/)'))
      .to eq([ %w[éa 1 b22é], %w[éa1b2 2 é] ])
    expect(answers('"abc".partition("x")', '"abc".rpartition(/x/)')).to eq([ [ "abc", "", "" ], [ "", "", "abc" ] ])
    expect(answers('"a,b,c".split_once(",")', '"a,b,c".rsplit_once(",")')).to eq([ %w[a b,c], %w[a,b c] ])
    expect(answers('"a1b2c".split_once(/\d/)', '"a1b2c".rsplit_once(/\d/)')).to eq([ %w[a b2c], %w[a1b c] ])
    expect(answers('"abc".split_once("x")', '"abc".rsplit_once(/x/)')).to eq([ nil, nil ])
    expect(answers('"abc".split_once("")', '"abc".split_once(/$/)')).to eq([ [ "", "abc" ], [ "abc", "" ] ])
  end

  it "reads a set of characters letter by letter" do
    expect(answers('"hello".delete("lo")', '"hel-lo".delete("a-z")', '"he^llo".delete("^l")')).to eq(%w[he hello heo])
    expect(answers('"aabbcc".squeeze', '"aabbcc".squeeze("b")', '"aabbcc".squeeze("a-c")')).to eq(%w[abc aabcc abbc])
    expect(answers('"hello".tr("el", "ip")', '"hello".tr("el", "i")', '"hello".tr("l", "")', '"hello".tr("a-y", "b-z")'))
      .to eq(%w[hippo hiiio heo hello])
    expect(answers('"hello".tr("ll", "ab")', '"héllo".tr("é", "e")', '"".delete("a")')).to eq([ "heaao", "hello", "" ])
  end

  it "takes a beginning or an end away" do
    expect(answers('"abc".delete_prefix("ab")', '"abc".remove_prefix(:a)', '"abc".strip_prefix("x")')).to eq(%w[c bc abc])
    expect(answers('"abc".delete_suffix("bc")', '"abc".remove_suffix(:c)', '"abc".strip_suffix("x")')).to eq(%w[a ab abc])
    expect(answers('"a\\r\\n".chomp', '"a\\n\\n".chomp("")', '"a\\r\\n".chomp("\\n")', '"abcbc".chomp("bc")', '"ab".chomp(nil)'))
      .to eq([ "a", "a", "a\r", "abc", "ab" ])
  end

  it "appends the text of any value" do
    expect(answers('"ab1b".concat(5)', '"ab1b".concat(nil)', '"ab1b".concat(["b"])', '"ab1b".append(~2.0)', '"a" << {b: 1.50}'))
      .to eq([ "ab1b5", "ab1b", "ab1b[b]", "ab1b2", "a{b: 1.5}" ])
    expect(run("s = \"a\"\ni = 0\nwhile i < 3\n  s << i\n  i += 1\ns")).to eq("a012")
    expect(run('"bc".prepend("a")')).to eq("abc")
    expect(answers('"aXbX".gsub("X", ["b"])', '"aXbX".sub(/X/, ~2.0)', '"aXbX".replace("X", nil)')).to eq(%w[a[b]b[b] a2bX ab])
  end

  it "takes a character for a text" do
    expect(answers('"abc" + U+0062', "U+0061 + \"bc\"", '"a" + U+0062', "U+0061 + 1").map(&:to_s)).to eq(%w[abcb abc ab b])
    expect(run("s = \"a\"\ns += U+0062\ni = 0\nwhile i < 2\n  s = s + U+0063\n  i += 1\ns")).to eq("abcc")
    expect(answers('"ab1b".index(U+0062)', '"ab1b".count(U+0062)', '"ab1b".delete(U+0062)', '"ab1b".partition(U+0031)'))
      .to eq([ 1, 2, "a1", %w[ab 1 b] ])
    expect(error_of("U+0061 + U+0062")).to eq([ "TypeError", "cannot add Char and Char" ])
    expect(answers('"b" == U+0062', '["b"].include?(U+0062)')).to eq([ false, false ])
  end

  it "refuses other arguments with the Tungsten name of the class" do
    names = { "5" => "Int", "nil" => "Nil", '["b"]' => "Array", "~1.5" => "Float", "/b/" => "Regex" }
    %w[delete squeeze delete_prefix strip_suffix prepend].product(names.to_a).each do |method, (value, name)|
      expect(error_of("\"ab1b\".#{method}(#{value})"))
        .to eq([ "TypeError", "no implicit conversion of #{name} into String" ])
    end
    calls = [ "gsub(5, \"-\")", "sub(5, \"-\")", "scan(5)", "partition(5)", "rpartition(5)", "split_once(5)",
             "rsplit_once(5)", "split(5)", "tr(5, \"x\")", "tr(\"b\", 5)", "chomp(5)" ]
    calls.each do |call|
      expect(error_of("\"ab1b\".#{call}")).to eq([ "TypeError", "no implicit conversion of Int into String" ])
    end
    expect(error_of('"abc" + (10 ** 20)')[0]).to eq("TypeError")
  end

  it "matches patterns only" do
    expect(answers('"abc".match?(/b/)', '"abc" =~ /b/', '/b/ =~ "abc"')).to eq([ true, true, true ])
    [ '"abc".match?("b")', '"abc" =~ "b"' ].each do |expression|
      expect(error_of(expression)).to eq([ "TypeError", "no implicit conversion of String into Regex" ])
    end
  end

  it "refuses arguments it has no use for" do
    expect(error_of('"a,b,c".split(",", 2)')[1])
      .to eq("'split' takes 0..1 arguments, got 2 — arguments are never silently dropped or padded")
    expect(error_of('"abc".index')[1]).to start_with("'index' takes 1..2 arguments, got 0")
    expect(error_of('"abc".count')[1]).to start_with("'count' takes 1 argument, got 0")
  end

  it "replaces literally" do
    expect(answers('"a.b".gsub(".", "\\\\0")', '"a1".gsub(/\d/, "\\\\0")', '"abc".sub(:b, "x")', '"abc".replace("", "x")'))
      .to eq([ 'a\0b', 'a\0', "axc", "abc" ])
  end

  describe "Int#chr" do
    it "makes the character of a code point" do
      expect(answers("233.chr", "0x1F600.chr", "0xD7FF.chr", "0x10FFFF.chr"))
        .to eq([ "é", "\u{1F600}", "\u{D7FF}", "\u{10FFFF}" ])
    end

    it "makes half of a UTF-16 pair its three bytes" do
      expect(answers("0xD800.chr", "0xDFFF.chr").map(&:bytes)).to eq([ [ 0xED, 0xA0, 0x80 ], [ 0xED, 0xBF, 0xBF ] ])
    end

    [ -1, 0x110000, 2**62, 10**20, -(10**20) ].each do |number|
      it "refuses #{number}" do
        expect(error_of("(0 + #{number}).chr")).to eq([ "RangeError", "#{number} out of char range" ])
      end
    end
  end
end
