# Text methods take a pattern where a text to look for is expected. Positions
# are byte offsets.
s = "éa1b22é333"
<< s.index(/\d/)
<< s.index("1")
<< s.index(/\d/, 4)
<< s.index("2", 4)
<< s.index(/\d+/, -4)
<< s.index(/z/)
<< s.index(/$/)
<< s.index(/\d/, 99)
<< s.rindex(/\d/)
<< s.rindex(/\d+/)
<< s.rindex("3")
<< s.rindex(/\d+/, 6)
<< s.rindex(/\d/, -4)
<< s.rindex(/z/)
<< s.rindex(/x*/)
<< s.count(/\d/)
<< s.count(/\d+/)
<< s.count(/x*/)
<< s.slice(/\d+/)
<< s[/b\d+/]
<< s[/zz/] == nil
<< s["b2"]
<< s["b3"] == nil
<< s.include?(/2é/)
<< s.contains?(/2z/)
<< s.starts_with?(/é/)
<< s.starts_with?(/a/)
<< s.starts_with?(/a|é/)
<< s.split(/\d+/)
<< s.partition(/\d+/)
<< s.rpartition(/\d+/)
<< s.split_once(/\d/)
<< s.rsplit_once(/[a-z]/)
<< s.gsub(/\d/, "-")
<< s.sub(/\d/, "-")
<< s.scan(/\d+/)
t = "x" * 3 + "abcabc"
<< t.index(/abc/)
<< t.rindex(/abc/)
<< t.rindex(/(b)(c)/)
<< t.count(/abc/)
<< t.slice(/a(b)c/)
<< "".index(/x*/)
<< "".rindex(/x*/)
<< "".count(/x*/)

# Anything that is neither text nor a pattern is an error, not a crash.
tests = {
  index: -> (x) "ab1b".index(x),
  rindex: -> (x) "ab1b".rindex(x),
  count: -> (x) "ab1b".count(x),
  includes: -> (x) "ab1b".include?(x),
  starts: -> (x) "ab1b".starts_with?(x),
  ends: -> (x) "ab1b".ends_with?(x),
  split: -> (x) "ab1b".split(x),
  replace: -> (x) "ab1b".replace(x, "-"),
  gsub: -> (x) "ab1b".gsub(x, "-"),
  sub: -> (x) "ab1b".sub(x, "-"),
  scan: -> (x) "ab1b".scan(x),
  partition: -> (x) "ab1b".partition(x),
  rpartition: -> (x) "ab1b".rpartition(x),
  delete: -> (x) "ab1b".delete(x),
  squeeze: -> (x) "ab1b".squeeze(x),
  tr: -> (x) "ab1b".tr(x, "-"),
  prefix: -> (x) "ab1b".delete_prefix(x),
  suffix: -> (x) "ab1b".delete_suffix(x),
  prepend: -> (x) "ab1b".prepend(x)
}
tests.each -> (name, run)
  [5, [1]].each -> (wrong)
    begin
      << run.call(wrong)
    rescue e: TypeError
      << "[name]: [e]"
<< "ab1b".split(nil)
