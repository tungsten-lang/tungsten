# Satori checker command-line entry point.
# Discovery subcommands delegate to the sibling `satori-discover` binary.
use ../lib/checker

Tungsten.PROTECT_THE_CORE!
Tungsten.LOCK_THE_DOORS!

if Env.get("SATORI_GC") == "1"
  GC.enable
  GC.young_threshold = 128 * 1024 * 1024

code = satori_checker_main(argv())
if code != 0
  exit(code)
