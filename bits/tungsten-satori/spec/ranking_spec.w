use ../lib/satori
use proof_source

root = "bits/tungsten-satori/"
s = Session.new(".")
s.quiet = true
s.no_cache = true
s.k.audit = true
["core", "logic", "set", "nat", "function"].each -> (name) s.run_import(name)
s.run_file(root + "spec/ranking.sat")
if s.failures != 0
  raise "dependent choice or termination proof failed"

# Strong induction uses the arithmetic checker. The general impossibility
# result, the explicit pair rank and reuse of an exact descent hypothesis
# must not depend on that checker.
arith = ["relation.terminates_of_rank", "relation.no_descent", "relation.descending_terminates",
         "relation.terminating_of_rank", "relation.terminating_of_lex_rank",
         "relation.rank_into_lex", "relation.terminating_of_lex_step",
         "relation.no_natural_rank", "by_rank", "acyclic", "finite_chain", "lex_pair",
         "lex_nested", "delayed", "needs_more", "increase",
         "rank_simple", "rank_decrement", "rank_direct", "rank_by_name", "rank_named_witness",
         "rank_forward", "rank_fuel", "rank_transfer", "rank_lex", "rank_loop", "rank_two_counters",
         "rank_three", "rank_two_ratio", "rank_mixed_bounds", "rank_from_hint", "rank_ignore",
         "rank_guarded", "rank_partial_columns", "rank_tighter",
         "rank_nested", "rank_permuted", "rank_weighted_outer", "rank_weighted_inner", "rank_bounded_reset",
         "rank_pair_witness", "rank_triple_witness", "rank_one_witness", "rank_combined_witness",
         "rank_linked", "rank_weak_trade"]
["prelude/dependent_choice", "prelude/ranking", "spec/ranking"].each -> (source)
  proof_source_blocks(root + source + ".sat").each -> (block)
    line = block[1][0]
    if !line.starts_with?("+ ") && !line.starts_with?("@\[")
      next
    name = block[0]
    th = s.theorems[name]
    if th == nil || !th.hyps.empty?() || !th.concl.cl
      raise "missing or open termination proof " + name
    tags = arith.include?(name) ? ["oracle:arith"] : []
    if name == "rank_from_hint"
      tags.push("axiom:progress")
    if th.tags.size != tags.size || !tags.all?(-> (tag) th.tags.include?(tag))
      raise "unexpected dependencies for " + name + " " + th.tags.join(", ")
    th.dependencies.each -> (tag)
      if !tag.starts_with?("foundation:") && !tags.include?(tag)
        raise "unexpected assumption in " + name + " " + tag

bad = parse_program(File.read(root + "spec/ranking_failure.sat"))
count = 0
bad.each -> (cmd)
  if cmd.kind == :import
    next
  s.elab.reset_counter
  msg = ""
  begin
    s.exec(cmd)
  rescue e
    msg = e.to_s
  if s.theorems[cmd.name] != nil || !msg.include?("auto failed")
    raise "wrong result for " + cmd.name + " " + msg
  count += 1
if count != 23
  raise "missing negative controls for ranking functions"
<< "Dependent choice, infinite paths and ranking functions passed"
