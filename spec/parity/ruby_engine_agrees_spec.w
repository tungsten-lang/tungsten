# Answers in which the Ruby engine used to differ from the compiler and the
# interpreter.

-> show(name, pieces)
  << name + ": " + pieces.size.to_s + " <" + pieces.join("|") + ">"

# split keeps empty pieces, also at the ends.
show("one at the end", "a,b,".split(","))
show("two at the end", "a,b,,".split(","))
show("only a separator", ",".split(","))
show("empty text", "".split(","))
show("spaces", " a  b ".split(" "))
show("no argument", " a  b ".split)
show("at a pattern", "a1b2".split(/\d/))
show("groups are left out", "a1b2c".split(/(\d)/))
show("at nothing", "héy".split(/x*/))

# \w, \d, \s and \b know every script.
<< "é1 b".gsub(/\w/, "x")
<< "naïve".gsub(/\w+/, "W")
<< "١٢".gsub(/\d/, "d")
<< "é-1 ".gsub(/[\w-]/, "x")
<< "é a".gsub(/[^\w]/, "x")
<< "é-1".gsub(/\W/, "x")
<< "a١b".gsub(/\D/, "x")
<< "é b née".gsub(/\b/, "|")
<< "née".gsub(/\Be/, "x")
<< "é_1-b".scan(/\w+/).join(" ")
word = Regex.new("\\w")
<< "é1 b".gsub(word, "x")
<< /^\w+$/.match?("é1")
case "é1"
  /^(\w)(\d)$/ => << "$1 and $2"
  => << "no match"

# ^ matches after a line break that ends the text.
<< "a\nb\n".gsub(/^/, ">")
<< "a\nb".gsub(/^/, ">")
<< "a^b".gsub(/[b^]/, "x")

# A slash and a number after a variable divide.
-> halved(n) n/2
-> add(a, b) a + b
half = 10
<< half/2
<< half/2 + half/5
<< half/2.5
<< [half/2, half/5]
<< halved(8)
<< [2, 4].map(-> (z) z/2)
<< "[half/2]/[half/5]"
# After a function's name they stand for the function.
sum = add/2
<< sum.call(3, 4)

# A lambda in a lambda on one line.
list = -> (a) << a.map(-> (x) "<[x]>").join("|") + " [a.size]"
list("a,b".split(","))
curried = -> (a) -> (b) a + b
<< curried(1).call(2)

# min, max and sign of integers of every size, contains? of a text.
big = 10 ** 20
<< 5.min(3)
<< 5.max(3)
<< [5.sign, 0.sign, (0 - 5).sign]
<< [big.min(3), big.max(3), big.sign, (0 - big).sign]
<< "abc".contains?("b")
<< "abc".contains?("x")

# count counts occurrences of the text.
<< "hello".count("lo")
<< "aaaa".count("aa")
<< "hello".count("l")
<< "hello".count("x")

# The fewest digits that read back as the same number.
<< ~123456789012345678.0
<< ~1.0e18
<< ~1.0e19
<< ~-9223372036854775808.0
<< ~0.1
<< ~1.0 / ~3.0
<< ~2.0
<< ~1.0e-7
<< ~1.5e300
<< [~2.0, ~0.1]
<< "[~1.0e18] [~0.1]"

# The methods of a value stay its own after a call that it does not know.
-> unknown(value)
  begin
    value.no_such_method
  rescue e
    << e.message

numbers = [3, 1, 2]
table = {a: 1, b: 2}
unknown(numbers)
<< [numbers.size, numbers.first, numbers.sort, numbers.empty?]
unknown(table)
<< [table.size, table.values, table.key?(:a)]
unknown("text")
<< ["text".size, "text".reverse, "text".empty?]
unknown(~1.5)
<< [~2.5.floor, ~2.5.ceil, ~2.0.nan?]
unknown(7)
begin
  big.no_such_method
rescue e
  << "rescued"
<< [(0 - big).abs, big.succ, big.positive?, big.to_f, big.even?]
wide = 2 ** 50
<< [(0 - wide).abs, wide.succ, wide.positive?, wide.to_f]
