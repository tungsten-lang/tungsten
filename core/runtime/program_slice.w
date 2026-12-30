# core/runtime/program_slice.w — Canonical Pure-Tungsten Zero-C Runtime Slice.
#
# Compiled with `TUNGSTEN_RUNTIME_SLICE=1` (skips Core stdlib autoloading and
# omits program `main`) into the native multi-member runtime archive
# (`runtime-w-<digest>.a`) consumed by Cinder Direct Linker and `--clang`.
#
# All optional frameworks (Metal, AppKit, CoreGraphics, VideoToolbox,
# AVFoundation, Accelerate, OpenBLAS, zstd, nghttp2, libobjc) are
# resolved lazily via `dlopen`/`dlsym`, so this runtime links cleanly against
# only `libSystem` (macOS) or `libc`/`libm`/`libpthread`/`libdl` (Linux).
#
# TLS is the one exception. This slice carries ./tls_stub, whose entry points
# raise "TLS: not compiled in". A TLS=1 build compiles program_slice_tls.w
# instead: this list with ./tls_openssl for ./tls_stub, linked against
# libssl and libcrypto. Keep the two lists identical but for that line
# (scripts/test-runtime-sources.sh checks it).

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
use ./tls_stub
use ./zstd_slab
use ./bigint_rt
use ./bigint_div_fft_gmp
use ./numtheory_aks
use ./crypto_algebra
use ./unicode_lex
use ./units_domain
use ./bridges_compute
use ./bridges_metal_gfx
use ./bridges_quartz_media
