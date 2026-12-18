# A concatenation can be stored as a rope. Regex prefilters and captures
# must see the entire subject, including a match crossing the join.
+ RegexSubject
  rw :text

  -> new
    @text = ""

  -> add(part)
    previous = @text
    @text = previous + part

subject = RegexSubject.new()
subject.add("0123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789star")
subject.add("t and more text012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789")
text = subject.text
rx = Regex.new("st.rt")
raise "literal search" if !Regex.new("start").match?(text)
raise "regex predicate" if !rx.match?(text)
raise "regex match" if rx.match_data(text)[0] != "start"
raise "regex offset" if rx.match_data_from(text, 50).begin_offset(0) != 100
raise "regex scan" if rx.scan_all(text) != ["start"]
raise "regex substitution" if rx.gsub(text, "end").slice(100, 7) != "end and"
raise "regex split" if rx.split(text).size != 2
<< "PASS regex concatenated string"
