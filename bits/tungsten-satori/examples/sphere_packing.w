use ../lib/packing_bounds

args = argv()
if !args.empty?() && args != ["--emit"]
  raise "usage: sphere_packing.w \[--emit]"
bounds = PackingBounds.new
checks = bounds.eight + bounds.twenty_four
seen = {}
if !args.empty?()
  << "import sphere_packing_exp"
checks.each_with_index -> (check, index)
  count = check.verify
  if args.empty?()
    << check.name + " verified on " + count.to_s + " intervals"
  else
    check.emit(index, seen)
