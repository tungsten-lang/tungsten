# Export untrusted hints for verify_sorting_bound.py. The replay checks
# the projection, the cover and every suffix independently on the CNF.
use ../lib/sorting_bound

-> sorting_partition(path)
  f = wassat_parse_cnf_native(read_file(path))
  work = i64[9]
  task = wassat_sorting_prepare(f,clock_ms()+3600000,work)
  raise "no verified sorting projection" if task == nil
  width = task["width"]; depth = task["depth"]+1
  << "[width] [depth] [work[0]] [work[7]]"
  edges = task["selectors"] ## i32[]
  i = 0
  while i < edges.size
    print("[edges[i]] "); i += 1
  print("\n")
  labels = task["owners"] ## i32[]
  i = 1
  while i < labels.size
    print("[labels[i]] "); i += 1
  print("\n")
  tests = task["inputs"] ## i8[]
  i = 0
  while i < tests.size
    print("[i] ") if tests[i] != 0
    i += 1
  print("\n")
  cover = task["cover"]
  k = 0
  while k < cover.size
    words = cover.ordered(k)
    raise "incomplete chain" if words == nil
    raise "rank connectivity failed" unless wassat_sorting_connected(words, work[0])
    i = 0
    while i < words.size
      print("[i] ") if words[i] != 0
      i += 1
    print("\n")
    k += 1
  0

sorting_partition(argv()[0])
