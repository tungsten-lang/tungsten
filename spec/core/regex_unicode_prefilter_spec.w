# A class with ASCII syntax may include non-ASCII characters. Its fast
# bitmap can rule out an ASCII candidate only.
rx = Regex.new('[^a-z]+')
raise "predicate missed non-ASCII" if !rx.match?("β")
raise "lost leading codepoint" if rx.match_data("abcβ!d")[0] != "β!"
raise "positive class" if Regex.new('[a-z]').match?("β")
raise "mixed alternatives" if Regex.new('([0-9]|[^a-z])+').match_data("βa")[0] != "β"
raise "search resumed at wrong offset" if rx.match_data_from("abβcδ", 3).begin_offset(0) != 4
raise "substitution" if rx.gsub("abβcδ", "_") != "ab_c_"
<< "PASS regex Unicode class prefilter"
