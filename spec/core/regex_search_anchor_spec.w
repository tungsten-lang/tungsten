# A caller searching backwards can test earlier candidates while keeping
# the same original anchor, with and without a deadline.
rx = Regex.new('abc\G')
raise "anchor moved" if rx.match_data_from("aabc", 0, 4)[0] != "abc"
raise "unexpected anchor match" if rx.match_data_from("aabc", 0, 3) != nil
raise "ordinary search inherited anchor" if rx.match_data_from("aabc", 1) != nil
raise "timed anchor" if rx.match_data_until("aabc", 1, clock() + ~30.0, 4)[0] != "abc"
<< "PASS regex search anchor"
