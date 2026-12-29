# `\s` matches tabs and line breaks, and the pieces between matches are kept
# in a text with characters outside ASCII.
t = "a\tb\nc d\r\ne"
<< t.scan(/\s+/).size
<< t.scan(/\s/).size
<< t.scan(/\S+/).join("|")
<< t.split(/\s+/).join("|")
<< t.gsub(/\s+/, "_")
<< t.gsub(/[\s]/, "_")
<< t.gsub(/[^\s]/, "x").size
<< t.sub(/\s/, "_").size
<< (t =~ /b\sc/) != false
<< (t =~ /b\Sc/) != false
<< "x \t y".match?(/x\s+y/)
<< "日本 text\t1".gsub(/\s/, "_")

u = "héllo wörld ab"
<< u.split(/\s+/).join("|")
<< u.split(/ /).join("|")
<< u.split(/\s*,\s*/).join("|")
<< "é , ü,ö".split(/\s*,\s*/).join("|")
<< u.gsub(/\s+/, "-")
<< u.gsub(/\d+/, "-")
<< "é1é22é".gsub(/\d+/, "-")
<< "é1é22é".scan(/\d+/).join("|")
<< "1é22".gsub(/\d+/, "")

-> kinds(code)
  c = Codepoint.new(code)
  "[c.whitespace?] [c.separator?]"
<< kinds(9)
<< kinds(10)
<< kinds(32)
<< kinds(97)
<< kinds(133)
<< kinds(160)
