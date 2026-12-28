# core/runtime/program_slice.w — Canonical Pure-Tungsten Zero-C Runtime Slice.
#
# Compiled with `TUNGSTEN_RUNTIME_SLICE=1` (skips Core stdlib autoloading and
# omits program `main`) into the native multi-member runtime archive
# (`runtime-w-<digest>.a`) consumed by Cinder Direct Linker and `--clang`.
#
# All optional frameworks (Metal, AppKit, CoreGraphics, VideoToolbox,
# AVFoundation, Accelerate, OpenBLAS, OpenSSL, zstd, nghttp2, libobjc) are
# resolved lazily via `dlopen`/`dlsym`, so this runtime links cleanly against
# only `libSystem` (macOS) or `libc`/`libm`/`libpthread`/`libdl` (Linux).

use ./sys
use ./wvalue
use ./strings
use ./hash_rt
use ./exceptions_io
use ./objects
use ./ffi_primitives
use ./compiler_arenas
use ./gc_guard
use ./memory_watch
use ./gc_buffers
use ./arrays
use ./arrays_sort
use ./near_match
use ./gc
use ./sched
use ./os
use ./terminal_input
use ./net_tls_zstd
use ./bigint_rt
use ./bigint_div_fft_gmp
use ./numtheory_aks
use ./crypto_algebra
use ./unicode_lex
use ./units_domain
use ./bridges_compute
use ./bridges_metal_gfx
use ./bridges_quartz_media
