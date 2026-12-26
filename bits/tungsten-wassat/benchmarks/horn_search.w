# Usage: horn_search full|cone|direct|sweep|prefix|whole|rank|slots|grouped CONFLICTS INPUT.cnf [OUTPUT]
# Enforce the wall deadline outside the process, including parse and setup.
# sweep or prefix writes a probe prefix. whole, rank, slots and grouped write a complete
# DRAT on UNSAT. For slots and grouped the conflict limit applies to each probe.
# WASSAT_HORN_TRACE=1 prints projected clauses.
use ../lib/wassat
use ./horn_prefix
use ./horn_rank_paths

args = argv()
size_ok = args.size == 3 || (args.size == 4 && ["sweep","prefix","whole","rank","slots","grouped"].include?(args[0]) && args[3] != "-")
unless size_ok && ["full","cone","direct","sweep","prefix","whole","rank","slots","grouped"].include?(args[0]) && args[1].to_i > 0
  raise "expected full|cone|direct|sweep|prefix|whole|rank|slots|grouped CONFLICTS INPUT.cnf and an optional sweep, prefix, whole, rank, slots or grouped output"
input = wassat_parse_cnf_native(read_file(args[2]))
whole = ["whole","rank","slots","grouped"].include?(args[0])
dest = args.size == 4 ? args[3] : nil
label = whole ? "DRAT" : "probe prefix"
wassat_clear_output(dest,args[2],label)
tmp = wassat_reserve_output(dest,args[2],label)
state = nil
r = nil
begin
  if whole
    if args[0] == "slots" || args[0] == "grouped"
      r = horn_slots(input,args[1].to_i,tmp,args[2],args[0] == "grouped")
    elsif args[0] == "rank"
      r = horn_rank(input,args[1].to_i,tmp)
    else
      r = horn_whole(input,args[1].to_i,tmp)
    wassat_publish_output(tmp,dest,label) if r != nil && r["status"] < 0
  else
    if args[0] == "prefix"
      state = horn_prepare_prefix(input,args[1].to_i,tmp)
    else
      state = horn_prepare(input,args[1].to_i,args[0] == "sweep" ? 2 : 0,tmp)
    if state != nil && (args[0] != "prefix" || (state["status"] == 0 && !state["blocked"].empty?))
      wassat_publish_output(tmp,dest,label)
ensure
  wassat_discard_output(tmp,dest)
unless whole
  if dest != nil && state != nil && state["status"] == 0 && !state["blocked"].empty?
    << "c blocked " + state["blocked"].join(" ") + " 0"
    flush()
  direct = ["direct","sweep","prefix"].include?(args[0])
  r = horn_finish(input,state,args[0] != "full",env("WASSAT_HORN_TRACE") == "1",direct)
if r == nil
  << "s UNKNOWN"
elsif r["status"] == 1
  << "s SATISFIABLE"
  << "v " + r["model"].join(" ") + " 0"
  exit(10)
else
  << "s UNSATISFIABLE"
  exit(20)
