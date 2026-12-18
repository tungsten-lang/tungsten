# The optional deadline is local to one match. A timeout must unwind to
# the caller without leaving the pattern in timed mode.
rx = Regex.new("(ab)+")
expired = false
begin
  rx.match_data_until("abab", 0, clock() - ~1.0)
rescue error
  expired = error.to_s.include?("regexp match timeout")
raise "expired search should time out" if !expired
raise "timeout leaked" if rx.match_data("abab")[0] != "abab"
raise "incorrect timed match" if rx.match_data_until("zabab", 1, clock() + ~30.0)[1] != "ab"
raise "incorrect timed mismatch" if rx.match_data_until("zzzz", 0, clock() + ~30.0) != nil
<< "PASS regex search deadlines"
