# One process per case. The controller supplies the source file, assertion kind,
# evaluation mode and wall-clock timeout. Keep the original no-argument command.
use core/ruby

if ARGV.size == 0
  exit(system("ruby languages/ruby/conformance.rb bootstrap") ? 0 : 1)
if ARGV.size != 3
  << "Usage: run_cruby_tests source.rb kind mode"
  exit(1)

src = File.read(ARGV[0])
kind = ARGV[1]
vm = Ruby.vm
vm.max_steps = ARGV[2] == "ast" ? 50000 : 0
begin
  if kind == "syntax"
    Ruby.parse(src)
  else
    result = vm.eval_source(src)
    if kind == "inspect"
      << rb_inspect(result)
    else
      <- vm.out_buf.to_s
      if kind != "exit" && result != nil
        <- rb_to_s(vm.call_method(result, "to_s", [], {}, nil, vm.top_env))
  if vm.call_depth != 0 || vm.stack_top != 0 || vm.trace.depth != 0
    << "Unbalanced Ruby frames after evaluation"
    exit(1)
rescue e
  << e.to_s
  exit(1)

# The case is complete. As in the CLI, process exit abandons any suspended
# guest fibers instead of waiting for a resume that will never arrive.
exit(0)
