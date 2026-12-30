# Inspect the call site in the emitted IR. The literal shift specialization
# needs the original operator. Report both forms of dispatch separately.
+ BigInt
  -> <<(other)(Int)
    7004

-> shift_after_reopen(value)
  a = value ## big
  a << 13

x = 1_000_000_000_000_000 ## big
<< shift_after_reopen(x)
<< x.<<(13)
