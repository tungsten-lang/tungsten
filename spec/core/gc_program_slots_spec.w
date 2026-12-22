# A decoder cache allocated before GC.enable retains a typed table
# allocated later. A class slot can also change between collections.
GC_DECODER_CACHE = [nil]

+ GcSlots
  -> .fill(seed)
    table = i64[80]
    80.times ->(k) table[k] = seed+k
    GC_DECODER_CACHE[0] = table
    @@labels = ["palette-"+seed.to_s+"x"*128]
    nil

  -> .check(seed)
    raise "Collected global" if GC_DECODER_CACHE[0][79] != seed+79
    raise "Collected class slot" if @@labels[0] != "palette-"+seed.to_s+"x"*128

-> churn_slots
  256.times ->(i)
    tmp = i64[80]
    tmp[79] = i
  nil

GC.enable
[300,600].each ->(seed)
  GcSlots.fill(seed)
  GC.minor
  GC.wait_sweep
  GC.major
  GC.wait_sweep
  churn_slots()
  GcSlots.check(seed)
<< "PASS collector program slots"
