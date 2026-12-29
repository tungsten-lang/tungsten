# String#gsub and #replace with a pattern replace every match, on all engines.
# The replacement is literal text, as it is for a String pattern and in #sub.
s = "a1b22c333"
<< s.gsub(/[0-9]+/, "#")
<< s.replace(/[0-9]+/, "#")
<< s.sub(/[0-9]+/, "#")
<< s.gsub(/x/, "#")
<< s.gsub(/[0-9]/, "")
<< s.gsub(/([a-z])([0-9])/, "\\2\\1")
<< "a.b".replace(".", "\\0")
<< "aXbxc".gsub(/x/i, "yy")
<< "héllo wörld".gsub(/[^a-z ]/, "_")
<< "日本語 1 日".gsub(/日/, "day")
<< "abc".gsub(/x*/, "-")
<< "".gsub(/x*/, "-")
<< "abc".gsub(/^/, "> ")
<< "one two".gsub(/\b/, "|")
<< s.gsub(/[0-9]+/, 7)
<< s.gsub("22", 7)
<< s.replace("22", 7)
<< s.gsub(:a, "z")

# One call site, text and patterns in turn.
["1", /[a-z]/, "22", /[0-9]+/].each -> (pattern)
  << s.gsub(pattern, "_")

# A text built from pieces, longer than the inline and slab strings.
long = ""
i = 0
while i < 40
  long = long + "key" + i.to_s + "=value;"
  i += 1
<< long.gsub(/[0-9]+=/, ":")

# A text built from two pieces is text, as the subject, the pattern and
# the replacement.
left = "abcdefghijklmnopqrstuvwxyz0123456789" * 3
right = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789" * 3
<< ("<" + left + right + ">").gsub(left + right, "#")
<< ("<" + left + ">").gsub(left, right + left).size
<< (left + right).gsub(/[0-9]+/, "-")
<< (left + right + "!").split(/[0-9]+/).size
<< "x#y".gsub(/#/, left + right).size

# split takes a pattern as well.
<< (s + "d").split(/[0-9]+/).join("|")
<< "one, two ,three".split(/ *, */).join("|")
<< "abc".split(/x/).join("|")
<< "a  b c".split(/ +/).size
<< s.split("b").join("|")
<< "a b c".split.join("|")
