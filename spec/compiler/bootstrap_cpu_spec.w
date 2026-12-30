# spec: compiled -- also run by the stage-0 C VM in implementations/c/Makefile
use ../../compiler/lib/ast
use ../../compiler/lib/hashing
use ../../compiler/lib/target

# Both bootstrap hosts must resolve the same brand even when the sysctl
# executable is unavailable. Keep clang and uname on PATH for later probes.
original_path = env("PATH")
ccall("w_setenv", "PATH", "/nonexistent")
brand = target_apple_brand()
ccall("w_setenv", "PATH", original_path)

expected = ccall("w_sysctl_str", "machdep.cpu.brand_string")
raise "CPU brand depends on the sysctl executable" if brand != (expected == nil ? "" : expected)
raise "unknown sysctl key must return nil" if ccall("w_sysctl_str", "tungsten.missing") != nil

if brand == "Apple M3 Max" && host_cc_supports_mcpu?("apple-m3")
  flags = native_arm_cpu_flags()
  raise "wrong native CPU" if flags != "-mcpu=apple-m3"
  ccall("w_setenv", "TUNGSTEN_MARCH_ARGS", flags)
  detect_target_memo.delete(:target)
  raise "missing M3 Max feature" if !detect_target()[:features].include?("apple_m3_max")

<< "PASS bootstrap CPU detection"
