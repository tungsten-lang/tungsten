#!/usr/bin/env bash
# Check the runtime's memory watch (core/runtime/memory_watch.w): the optional
# per-process limit, in compiled programs, the interpreter and the compiler, and
# the check for a machine that is nearly out of memory. Takes about 10 seconds.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
export BIT_HOME="$root/bits"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-memory-watch.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/watch.w" <<'EOF'
# The watch looks every 0.1 s. A busy machine can keep it waiting for longer, so
# the program that it must stop waits up to 10 s.
turns = argv().size > 0 ? 20 : 1
while turns > 0
  z = ccall("usleep", 500000)
  turns -= 1
<< "watchdog test completed"
EOF
"$root/bin/tungsten" -o "$tmp/watch" "$tmp/watch.w" >"$tmp/build.out" 2>&1

env -u TUNGSTEN_MEMORY_LIMIT "$tmp/watch" >"$tmp/default.out" 2>"$tmp/default.err"
grep -q 'watchdog test completed' "$tmp/default.out"
env TUNGSTEN_MEMORY_LIMIT=off "$tmp/watch" >"$tmp/off.out" 2>"$tmp/off.err"
grep -q 'watchdog test completed' "$tmp/off.out"
env TUNGSTEN_MEMORY_LIMIT=invalid "$tmp/watch" >"$tmp/invalid.out" 2>"$tmp/invalid.err"
grep -q 'no per-process limit is set' "$tmp/invalid.err"

set +e
env TUNGSTEN_MEMORY_LIMIT=1M "$tmp/watch" wait >"$tmp/limited.out" 2>"$tmp/limited.err"
status=$?
set -e
if [ "$status" -ne 137 ] || ! grep -q 'memory limit exceeded' "$tmp/limited.err"; then
  printf 'FAIL: explicit watchdog limit returned %s\n' "$status" >&2
  cat "$tmp/limited.err" >&2
  exit 1
fi
printf 'PASS: optional memory watchdog limit\n'

# Real growth: 8 MB every 20 ms, 400 MB at most, so that the test stays harmless
# when the watch does not work.
cat >"$tmp/grow.w" <<'EOF'
if argv().size > 0
  Process.memory_limit = argv()[0].to_i * 1048576
keep = []
i = 0
while i < 50
  a = i64[1000000]
  j = 0
  while j < 1000000
    a[j] = j
    j += 512
  keep.push(a)
  i += 1
  # The interpreter has no sleep.
  start = clock
  while clock - start < 0.02
    j += 1
<< "kept [keep.size] blocks"
EOF
"$root/bin/tungsten" -o "$tmp/grow" "$tmp/grow.w" >"$tmp/build.out" 2>&1

# expect_status STATUS TEXT NAME [VAR=value ...] COMMAND...
expect_status() {
  local expected="$1" text="$2" name="$3" observed=0
  shift 3
  env -u TUNGSTEN_MEMORY_LIMIT "$@" >"$tmp/growth.out" 2>&1 || observed=$?
  if [ "$observed" != "$expected" ] || ! grep -q "$text" "$tmp/growth.out"; then
    printf 'FAIL: %s: expected status %s and "%s", got %s\n' "$name" "$expected" "$text" "$observed" >&2
    tail -n 5 "$tmp/growth.out" >&2
    exit 1
  fi
  printf 'PASS: %s\n' "$name"
}
expect_status 0 'kept 50 blocks' 'growth without a limit' "$tmp/grow"
expect_status 0 'kept 50 blocks' 'growth within the limit' TUNGSTEN_MEMORY_LIMIT=2G "$tmp/grow"
expect_status 137 'memory limit exceeded' 'growth past the limit' TUNGSTEN_MEMORY_LIMIT=200M "$tmp/grow"
expect_status 137 'memory limit exceeded' 'growth past Process.memory_limit' "$tmp/grow" 200
expect_status 137 'memory limit exceeded' 'growth in the interpreter' \
  TUNGSTEN_MEMORY_LIMIT=300M "$root/bin/tungsten" run --interpret "$tmp/grow.w"
# The compiler itself holds more than 32 MB long before it is done.
printf '\n# %s\n' "$tmp" >>"$tmp/grow.w"
expect_status 137 'memory limit exceeded' 'the compiler past the limit' \
  TUNGSTEN_MEMORY_LIMIT=32M "$root/bin/tungsten" -o "$tmp/grow2" "$tmp/grow.w"

if [ "$(uname -s)" = Darwin ]; then
  # Exercise the real watchdog with synthetic process readings. Neither this
  # process nor the host needs to allocate a GiB or approach memory pressure.
  cat >"$tmp/pressure.c" <<'EOF'
#include <errno.h>
#include <mach/mach.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

extern int memorystatus_get_level(int *);
static int sample_level(int *out) {
    if (getenv("TEST_USE_SYSCTL")) { errno = ENOSYS; return -1; }
    *out = atoi(getenv("TEST_AVAILABLE_PCT"));
    return 0;
}
static int sample_sysctl(const char *name, void *out, size_t *len, void *in, size_t size) {
    if (strcmp(name, "kern.memorystatus_level") != 0)
        return sysctlbyname(name, out, len, in, size);
    if (!getenv("TEST_USE_SYSCTL")) { errno = EPERM; return -1; }
    *(int *)out = atoi(getenv("TEST_AVAILABLE_PCT"));
    *len = sizeof(int);
    return 0;
}
static kern_return_t sample_task(task_name_t task, task_flavor_t flavor,
                                 task_info_t out, mach_msg_type_number_t *count) {
    kern_return_t result = task_info(task, flavor, out, count);
    if (result == KERN_SUCCESS && flavor == TASK_VM_INFO)
        ((task_vm_info_t)out)->phys_footprint = (uint64_t)9 << 30;
    return result;
}
__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } samples[] = {
    {sample_level, memorystatus_get_level}, {sample_task, task_info}, {sample_sysctl, sysctlbyname}
};
EOF
  "$("$root/bin/commands/toolchain.sh" cc)" -dynamiclib "$tmp/pressure.c" -o "$tmp/pressure.dylib"
  run_pressure() {
    local expected="$1" observed=0
    shift
    env -u TUNGSTEN_MEMORY_LIMIT -u TEST_USE_SYSCTL DYLD_INSERT_LIBRARIES="$tmp/pressure.dylib" \
      "$@" "$tmp/watch" >"$tmp/pressure.out" 2>"$tmp/pressure.err" || observed=$?
    if [ "$observed" != "$expected" ]; then
      printf 'FAIL: expected %s, got %s for %s\n' "$expected" "$observed" "$*" >&2
      cat "$tmp/pressure.err" >&2
      exit 1
    fi
    if [ "$expected" = 137 ]; then
      grep -q 'system memory nearly exhausted (4% available)' "$tmp/pressure.err"
    else
      grep -q 'watchdog test completed' "$tmp/pressure.out"
    fi
  }
  run_pressure 137 TEST_AVAILABLE_PCT=4
  # Above the former 8 GiB ceiling, system headroom alone permits this run.
  run_pressure 0 TEST_AVAILABLE_PCT=5
  run_pressure 137 TEST_AVAILABLE_PCT=4 TEST_USE_SYSCTL=1
  printf 'PASS: macOS memory pressure with restricted and fallback queries\n'
fi
