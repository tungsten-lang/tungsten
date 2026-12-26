# Emit DIMACS for one restricted question. A proof on "slice" can also
# be replayed on "full", which keeps every original clause. Neither
# question alone determines the answer to the unrestricted formula.
use ./horn_rank

-> horn_rank_emit(f,first,stop)
  ls = f["flat_lits"] ## i64[]
  cs = f["flat_offs"] ## i64[]
  cl = f["flat_lens"] ## i64[]
  i = first ## i64
  while i < stop
    row = []
    j = cs[i] ## i64
    while j < cs[i]+cl[i]
      row.push(ls[j])
      j += 1
    row.push(0)
    << row.join(" ")
    i += 1

args = argv()
unless args.size == 3 && ["slice","full","exact"].include?(args[0]) && args[1].to_i > 0
  raise "expected slice|full|exact COUNT INPUT.cnf"
orig = wassat_parse_cnf_native(read_file(args[2]))
pattern = horn_rank_pattern(orig)
raise "no issue chain" if pattern == nil
net = horn_rank_counter(pattern,orig["nvars"])
width = net["slots"].size
k = args[1].to_i
exact = args[0] == "exact"
raise "invalid count bound" if k > width || (!exact && k == width)
range = horn_rank_slice(orig,width,k)
raise "no comparison group" if range == nil
nc = orig["flat_ncl"]
first = args[0] == "slice" ? range[0] : nc
last = args[0] == "slice" ? range[1] : nc
level = net["levels"][width]
conditions = exact ? horn_rank_case(level,k) : [0-level[k]]
extra = net["rows"].size+conditions.size
<< "p cnf [net["n"]] [nc-(last-first)+extra]"
horn_rank_emit(orig,0,first)
net["rows"].each -> (row)
  << row.join(" ") + " 0"
horn_rank_emit(orig,last,nc)
conditions.each -> (bound) << "[bound] 0"
