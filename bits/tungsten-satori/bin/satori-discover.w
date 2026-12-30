# Satori discovery command-line entry point (prove, discover-*).
use ../lib/satori

Tungsten.PROTECT_THE_CORE!
Tungsten.LOCK_THE_DOORS!

if Env.get("SATORI_GC") == "1"
  GC.enable
  GC.young_threshold = 128 * 1024 * 1024

code = satori_main(argv())
if code != 0
  exit(code)
