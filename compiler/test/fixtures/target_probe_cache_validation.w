use ../../lib/hashing
use ../../lib/target

today = ccall("w_date_today")
entry = {
  version: "target-probe-v1",
  key: "expected",
  day: today,
  datalayout: "layout",
  triple: "triple",
  fn_attrs: ""
}

if !target_probe_cache_entry_valid?(entry, "expected")
  raise "current-day target probe entry was rejected"

entry[:day] = nil
if target_probe_cache_entry_valid?(entry, "expected")
  raise "expired target probe entry was accepted"

entry[:day] = today
if target_probe_cache_entry_valid?(entry, "different")
  raise "wrong-key target probe entry was accepted"

entry[:datalayout] = ""
if target_probe_cache_entry_valid?(entry, "expected")
  raise "incomplete target probe entry was accepted"

# A probe that fell back to generic flags under a restricted shell
# must never mask a successful native brand lookup on the next build.
stale = {version: "native-arm-cpu-v3", key: "expected", day: today, flags: "-mcpu=native"}
if target_native_cpu_cache_entry_valid?(stale, "expected")
  raise "old native probe accepted"
on macos && arm64
  native_cpu_memo[:brand] = "Apple M3 Max"
  key = target_native_cpu_cache_key("clang")
  if !key.contains?("Apple M3 Max") || apple_m_generation(target_apple_brand()) != 3
    raise "native key and resolution must use the same brand"

<< "target probe cache validation: PASS"
