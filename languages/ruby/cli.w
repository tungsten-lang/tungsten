# Run a Ruby program with Tungsten, e.g. bin/tungsten languages/ruby/cli.w -- script.rb
use core/ruby
use cli_options
use wire

# Ruby 4.0 uses Unicode 17. Keep this selection local to the standalone CLI.
Unicode.set_version("17.0.0")
vm = Ruby.vm
vm.stream_output = rb_native_posix?()
wire_mode = Env.get("TUNGSTEN_RUBY_WIRE", "0")
if vm.stream_output && (wire_mode == "1" || wire_mode == "stats")
  vm.wire = RbWireJit.new(Env.get("TUNGSTEN_RUBY_WIRE_THRESHOLD", "0").to_i)
vm.max_steps = Env.get("TUNGSTEN_RUBY_MAX_STEPS", "0").to_i
args = vm.constants["ARGV"]
ARGV.each ->(a) args.push(RbString.new(a))
failure = nil
begin
  RbCommandLine.new(vm).run()
rescue e
  failure = e
status = vm.run_at_exit(failure)
vm.wire.report() if wire_mode == "stats" && vm.wire != nil
<- vm.out_buf.to_s
exit(status)
