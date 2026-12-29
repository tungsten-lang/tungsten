# spec: compiled -- exercise late adoption and tracing of live callable arrays
-> use_while_collecting(n)
  inc = -> (x) x + 1
  dec = -> (x) x - 1
  choices = [inc, dec]
  GC.enable
  GC.major
  GC.wait_sweep
  f = choices[n & 1]
  f.call(n)

raise "late adoption" if use_while_collecting(10) != 11
raise "tracked" if use_while_collecting(11) != 10
GC.major
GC.wait_sweep
<< "PASS borrowed blocks GC"
