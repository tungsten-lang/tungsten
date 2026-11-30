# Sourced by run.sh and run_toom_sweep.sh: set MCPU the way the compiler's
# native_arm_cpu_flags (compiler/lib/target.w) does. clang's `native` maps a
# chip newer than it knows to an older one (clang 21 calls an M6 apple-m4), so
# name the chip from its brand string ("Apple M6 Pro" -> 6) and take the
# newest apple-mN that $CC accepts.
MCPU=native
if [ "$(uname -s)" = "Darwin" ]; then
  mcpu_gen=$(sysctl -n machdep.cpu.brand_string 2>/dev/null | sed -n 's/^Apple M\([0-9][0-9]*\).*/\1/p')
  mcpu_n=${mcpu_gen:-0}
  while [ "$mcpu_n" -ge 1 ] && [ "$MCPU" = native ]; do
    if "$CC" -mcpu="apple-m$mcpu_n" -fsyntax-only -x c /dev/null >/dev/null 2>&1; then
      MCPU="apple-m$mcpu_n"
    fi
    mcpu_n=$((mcpu_n - 1))
  done
  if [ "${mcpu_gen:-0}" -ge 5 ] && { [ "$MCPU" = native ] || [ "$MCPU" = apple-m4 ]; }; then
    MCPU="apple-m4+sme2p1+sme-f16f16+sme-b16b16+cssc+wfxt+hbc"
  fi
fi
