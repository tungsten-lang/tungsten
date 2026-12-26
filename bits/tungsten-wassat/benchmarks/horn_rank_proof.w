# Proof of a single conditional claim, replayable on horn_rank_query
# exact COUNT INPUT. This command never declares the original UNSAT.
use ./horn_rank_paths

args = argv()
mode = nil
if args.size == 5 && ["paths","terms","basis","selectors","fanout","writes","components"].include?(args[0])
  mode = args[0]
  args = args[1...5]
unless args.size == 4 && args[0].to_i > 0 && args[1].to_i > 0 && args[3] != "-"
  raise "expected paths|terms|basis|selectors|fanout|writes|components (optional) then COUNT CONFLICTS_PER_PROBE INPUT.cnf PROOF"
k = args[0].to_i
orig = wassat_parse_cnf_native(read_file(args[2]))
dest = args[3]
label = "conditional DRAT"
wassat_clear_output(dest,args[2],label)
pattern = horn_rank_pattern(orig)
raise "no issue chain" if pattern == nil
net = horn_rank_counter(pattern,orig["nvars"])
range = horn_rank_slice(orig,net["slots"].size,k)
raise "no comparison group" if range == nil
tmp = wassat_reserve_output(dest,args[2],label)
closed = false
begin
  if mode == nil
    closed = horn_rank_prove(orig,net,range,k,args[1].to_i,tmp)
  else
    closed = horn_rank_paths(orig,pattern,net,range,k,args[1].to_i,tmp,args[2],mode)
  wassat_publish_output(tmp,dest,label) if closed
ensure
  wassat_discard_output(tmp,dest)
<< (closed ? "c excluded count [k]" : "c count [k] open")
