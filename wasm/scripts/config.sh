# Shared build configuration (sourced by the other scripts).
WASI_SDK_VERSION="${WASI_SDK_VERSION:-34}"
WASM_ROOT="${WASM_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
WASM_LLVM="${WASM_LLVM:-/opt/homebrew/opt/llvm/bin}"
WASM_CLANG="${WASM_CLANG:-$WASM_LLVM/clang}"
WASM_LD="${WASM_LD:-$(command -v wasm-ld || echo /opt/homebrew/opt/lld/bin/wasm-ld)}"
WASM_SYSROOT="$WASM_ROOT/toolchain/wasi-sysroot-$WASI_SDK_VERSION.0"
WASM_RTLIB="$WASM_ROOT/toolchain/libclang_rt-$WASI_SDK_VERSION.0/wasm32-unknown-wasip1/libclang_rt.builtins.a"
WASM_TRIPLE="wasm32-wasip1"
# The ONE place wasm feature flags are chosen. `-mexception-handling` is
# required: raise/rescue is setjmp/longjmp, which wasm lowers onto (legacy)
# exception handling. Everything else stays at LLVM's "generic" baseline so the
# module loads in every current browser and in Cloudflare Workers.
WASM_FEATURE_FLAGS="${WASM_FEATURE_FLAGS:--mexception-handling}"

# Set `wasm` of runtime/sources.txt: the C runtime sources this build compiles
# and links. There are none since the runtime moved to Tungsten, and the
# Tungsten one does not compile for wasm32, so say that before any slow step.
wasm_runtime_sources() {
  local root sources
  root="$(cd "$WASM_ROOT/.." && pwd)"
  sources="$(sh "$root/runtime/sources.sh" wasm wasm)"
  if [ -z "$sources" ]; then
    cat >&2 <<'MESSAGE'
wasm: this build has no runtime to link, so it cannot produce tungsten.wasm.
  The C runtime it compiled (runtime/*.c) was removed when the runtime was
  rewritten in Tungsten (core/runtime/program_slice.w), and that runtime has
  platform code for macOS and Linux only. wasm/README.md, "Status", lists what
  a wasm32 port needs.
MESSAGE
    return 1
  fi
  printf '%s\n' "$sources"
}
