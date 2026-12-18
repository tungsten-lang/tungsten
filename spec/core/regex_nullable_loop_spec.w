raise "greedy last capture" if Regex.new("(a*)*").match_data("aa")[1] != ""
raise "lazy capture" if Regex.new("(a*)*?").match_data("aa")[1] != nil
raise "first alternative" if Regex.new("(?:|a)*").match_data("aa")[0] != ""
raise "backreference progress" if Regex.new('(a|\2b|())*').match_data("aabb")[0] != "aabb"
raise "backtrack from empty" if !Regex.new('^(|a)*$').match?("aa")
raise "escaped close in comment" if !Regex.new('a(?# a\) b)b').match?("ab")
cond = Regex.new('^(?<word>a)?(?(<word>)b|c)$')
raise "conditional branch" if !cond.match?("ab") || !cond.match?("c")
raise "conditional fallthrough" if cond.match?("ac") || cond.match?("b")
raise "relative reference" if !Regex.new('(a)\k<-1>').match?("aa")
<< "PASS regex empty loops and conditionals"
