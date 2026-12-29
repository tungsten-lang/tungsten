# Explicit calls honor the redefinition. Infix shifts retain the
# arithmetic primitive on all three engines.
+ Int
  -> <<(other)(Int)
    7002
  -> >>(other)(Int)
    7003

+ BigInt
  -> <<(other)(Int)
    7004
  -> >>(other)(Int)
    7005

-> shifts(x)
  [x.<<(2), x.>>(2)]

large = (1 << 55) ## big
raise "explicit large shift" if shifts(large) != [7004, 7005]
raise "explicit small shift" if shifts(12) != [7002, 7003]
raise "negative large" if shifts(-large) != [7004, 7005]
raise "changes across the same call site" if shifts(8) != [7002, 7003]
raise "infix shift" if (large << 13) != large * 8192 || (large >> 2) != large / 4
<< "PASS explicit BigInt shifts"
