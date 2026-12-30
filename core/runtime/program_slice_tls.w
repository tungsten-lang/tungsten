# core/runtime/program_slice_tls.w — the runtime slice of a TLS=1 build.
#
# program_slice.w with ./tls_openssl in place of ./tls_stub, and nothing else:
# scripts/test-runtime-sources.sh fails when the two lists differ in any other
# line. The archive compiled from this slice calls OpenSSL directly, so the
# compiler links libssl and libcrypto with it (`openssl_lookup` in
# compiler/lib/driver/ir.w). Every other optional library is still resolved
# lazily, as in program_slice.w.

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
use ./tls_openssl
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
