#!/usr/bin/env bash
# bin/commands/toolchain.sh: which C compiler builds Tungsten's C (the
# runtime, the stage-0 VM) and links its programs, for the parts of the
# toolchain written in shell or run before a compiler exists: bootstrap,
# doctor, and bin/commands/build.w (which asks this script). The compiler
# applies the same rule to every program it links (host_c_compiler in
# compiler/lib/target.w); scripts/test-host-cc-rule.sh keeps the two in step,
# so the compiler's own runtime and user programs are built by one clang.
#
# The rule:
#   1. TUNGSTEN_CC when set (bin/tungsten exports ~/.tungsten/config's
#      [build] cc into it);
#   2. otherwise the first LLVM clang of major version 22 or newer among
#        clang-N on PATH, highest N first (apt.llvm.org, distro packages),
#        Homebrew's llvm (its newest LLVM),
#        Homebrew's versioned llvm@N, highest N first;
#      Apple's clang numbers its versions differently and never counts;
#   3. otherwise plain `clang`.
#
# The same file answers which OpenSSL a TLS=1 build links, for everything
# outside the compiler (cinder run by hand, the Ruby implementation, build.w,
# test scripts). The compiler's own lookup is `openssl_lookup` in
# compiler/lib/driver/ir.w; scripts/test-tls-openssl.sh keeps the two in step.
# The rule (the first that holds; OpenSSL 4 before OpenSSL 3, nothing older):
#   1. TUNGSTEN_TLS_LDFLAGS (with TUNGSTEN_TLS_CFLAGS): explicit link flags;
#   2. TUNGSTEN_TLS_PREFIX: an install prefix, which must hold OpenSSL 3 or 4;
#   3. pkg-config's `openssl`, when it is version 4 or newer;
#   4. Homebrew's openssl@4;
#   5. pkg-config's `openssl`, when it is version 3;
#   6. Homebrew's openssl@3;
#   7. /usr, when its headers say version 3 or newer.
# With none of them it fails: a TLS build never falls back to a stub.
#
# Usage:
#   toolchain.sh cc        print the selected C compiler
#   toolchain.sh major CC  print CC's LLVM major version (empty if unknown)
#   toolchain.sh openssl [source|prefix|version|major|libdir|cflags|ldflags|bin]
#                          print one fact about the selected OpenSSL, or all
#                          of them as name=value lines; exit 1 when none
# Sourced, it only defines the functions.

# Highest clang-N probed on PATH (the same constant as host_c_compiler's). A
# newer one is still found through Homebrew or TUNGSTEN_CC.
TUNGSTEN_CLANG_NEWEST_MAJOR=40
TUNGSTEN_CLANG_MIN_MAJOR=22

# LLVM major version of a clang, from its --version banner ("clang version
# 23.1.5", "Ubuntu clang version 22.1.8"); empty for Apple clang or anything
# unrecognised.
tungsten_clang_major() {
  local banner
  banner="$("$1" --version 2>/dev/null | head -n 1)" || return 0
  case "$banner" in
    Apple*|"") return 0 ;;
  esac
  printf '%s\n' "$banner" | sed -n 's/.*clang version \([0-9][0-9]*\)\..*/\1/p'
}

tungsten_clang_ok() {
  local major
  major="$(tungsten_clang_major "$1")"
  case "$major" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "$major" -ge "$TUNGSTEN_CLANG_MIN_MAJOR" ]
}

tungsten_select_cc() {
  local v candidate prefix brew_root dir
  if [ -n "${TUNGSTEN_CC:-}" ]; then
    printf '%s\n' "$TUNGSTEN_CC"
    return 0
  fi
  v="$TUNGSTEN_CLANG_NEWEST_MAJOR"
  while [ "$v" -ge "$TUNGSTEN_CLANG_MIN_MAJOR" ]; do
    candidate="$(command -v "clang-$v" 2>/dev/null || true)"
    if [ -n "$candidate" ] && tungsten_clang_ok "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
    v=$((v - 1))
  done
  if command -v brew >/dev/null 2>&1; then
    prefix="$(brew --prefix llvm 2>/dev/null || true)"
    if [ -n "$prefix" ] && [ -x "$prefix/bin/clang" ] && tungsten_clang_ok "$prefix/bin/clang"; then
      printf '%s\n' "$prefix/bin/clang"
      return 0
    fi
    brew_root="$(brew --prefix 2>/dev/null || true)"
    if [ -n "$brew_root" ]; then
      for dir in $(ls -d "$brew_root"/opt/llvm@* 2>/dev/null | sed 's/.*llvm@//' | grep -E '^[0-9]+$' | sort -rn); do
        candidate="$brew_root/opt/llvm@$dir/bin/clang"
        if [ -x "$candidate" ] && tungsten_clang_ok "$candidate"; then
          printf '%s\n' "$candidate"
          return 0
        fi
      done
    fi
  fi
  printf 'clang\n'
}

# "4.1.1" from PREFIX/include/openssl/opensslv.h; empty when it cannot be read.
tungsten_openssl_prefix_version() {
  local header="$1/include/openssl/opensslv.h" name value out=""
  [ -f "$header" ] || return 0
  for name in OPENSSL_VERSION_MAJOR OPENSSL_VERSION_MINOR OPENSSL_VERSION_PATCH; do
    value="$(sed -n "s/^#[[:space:]]*define[[:space:]][[:space:]]*$name[[:space:]][[:space:]]*\\([0-9][0-9]*\\).*/\\1/p" "$header" | head -n 1)"
    [ -n "$value" ] || return 0
    out="${out:+$out.}$value"
  done
  printf '%s\n' "$out"
}

# The directory of PREFIX that holds libssl; empty when there is none.
tungsten_openssl_prefix_libdir() {
  local dir
  for dir in "$1/lib" "$1/lib64"; do
    if [ -e "$dir/libssl.dylib" ] || [ -e "$dir/libssl.so" ] || [ -e "$dir/libssl.a" ]; then
      printf '%s\n' "$dir"
      return 0
    fi
  done
}

# Fill the TUNGSTEN_OSSL_* record from an install prefix; fails when it holds
# no OpenSSL 3 or newer.
tungsten_openssl_from_prefix() {
  local source="$1" prefix="$2" version libdir
  [ -n "$prefix" ] || return 1
  version="$(tungsten_openssl_prefix_version "$prefix")"
  case "${version%%.*}" in ''|*[!0-9]*|0|1|2) return 1 ;; esac
  libdir="$(tungsten_openssl_prefix_libdir "$prefix")"
  TUNGSTEN_OSSL_SOURCE="$source"; TUNGSTEN_OSSL_PREFIX="$prefix"
  TUNGSTEN_OSSL_VERSION="$version"; TUNGSTEN_OSSL_LIBDIR="$libdir"
  if [ "$prefix" = /usr ]; then
    TUNGSTEN_OSSL_CFLAGS=""; TUNGSTEN_OSSL_LDFLAGS="-lssl -lcrypto"
    return 0
  fi
  [ -n "$libdir" ] || return 1
  TUNGSTEN_OSSL_CFLAGS="-I$prefix/include"; TUNGSTEN_OSSL_LDFLAGS="-L$libdir -lssl -lcrypto"
}

# The same record from pkg-config, when its openssl is version $1 or newer.
tungsten_openssl_from_pkg_config() {
  local min="$1" version libs
  command -v pkg-config >/dev/null 2>&1 || return 1
  version="$(pkg-config --modversion openssl 2>/dev/null)" || return 1
  case "${version%%.*}" in ''|*[!0-9]*) return 1 ;; esac
  [ "${version%%.*}" -ge "$min" ] || return 1
  libs="$(pkg-config --libs openssl 2>/dev/null)"
  [ -n "$libs" ] || return 1
  TUNGSTEN_OSSL_SOURCE="pkg-config"; TUNGSTEN_OSSL_VERSION="$version"
  TUNGSTEN_OSSL_PREFIX="$(pkg-config --variable=prefix openssl 2>/dev/null)"
  TUNGSTEN_OSSL_LIBDIR="$(pkg-config --variable=libdir openssl 2>/dev/null)"
  TUNGSTEN_OSSL_CFLAGS="$(pkg-config --cflags openssl 2>/dev/null | sed 's/[[:space:]]*$//')"
  TUNGSTEN_OSSL_LDFLAGS="$(printf '%s' "$libs" | sed 's/[[:space:]]*$//')"
}

tungsten_select_openssl() {
  local brew_root="" token libdir=""
  TUNGSTEN_OSSL_SOURCE=""; TUNGSTEN_OSSL_PREFIX=""; TUNGSTEN_OSSL_VERSION=""
  TUNGSTEN_OSSL_LIBDIR=""; TUNGSTEN_OSSL_CFLAGS=""; TUNGSTEN_OSSL_LDFLAGS=""
  if [ -n "${TUNGSTEN_TLS_LDFLAGS:-}" ]; then
    for token in $TUNGSTEN_TLS_LDFLAGS; do
      case "$token" in -L?*) libdir="${token#-L}"; break ;; esac
    done
    TUNGSTEN_OSSL_SOURCE="TUNGSTEN_TLS_LDFLAGS"; TUNGSTEN_OSSL_LIBDIR="$libdir"
    [ -z "$libdir" ] || TUNGSTEN_OSSL_VERSION="$(tungsten_openssl_prefix_version "$libdir/..")"
    TUNGSTEN_OSSL_CFLAGS="${TUNGSTEN_TLS_CFLAGS:-}"; TUNGSTEN_OSSL_LDFLAGS="$TUNGSTEN_TLS_LDFLAGS"
    return 0
  fi
  if [ -n "${TUNGSTEN_TLS_PREFIX:-}" ]; then
    tungsten_openssl_from_prefix TUNGSTEN_TLS_PREFIX "$TUNGSTEN_TLS_PREFIX" && return 0
    printf 'TLS requested, but TUNGSTEN_TLS_PREFIX=%s holds no OpenSSL 3 or 4 (it needs include/openssl/opensslv.h and lib/libssl)\n' "$TUNGSTEN_TLS_PREFIX" >&2
    return 1
  fi
  if command -v brew >/dev/null 2>&1; then
    brew_root="$(brew --prefix 2>/dev/null || true)"
  fi
  tungsten_openssl_from_pkg_config 4 && return 0
  [ -z "$brew_root" ] || ! tungsten_openssl_from_prefix "Homebrew openssl@4" "$brew_root/opt/openssl@4" || return 0
  tungsten_openssl_from_pkg_config 3 && return 0
  [ -z "$brew_root" ] || ! tungsten_openssl_from_prefix "Homebrew openssl@3" "$brew_root/opt/openssl@3" || return 0
  tungsten_openssl_from_prefix /usr /usr && return 0
  printf 'TLS requested, but no OpenSSL 4 or 3 was found (tried pkg-config openssl, Homebrew openssl@4 and openssl@3, /usr): install one (brew install openssl@4) or set TUNGSTEN_TLS_PREFIX\n' >&2
  return 1
}

tungsten_openssl_main() {
  tungsten_select_openssl || return 1
  case "${1:-}" in
    source) printf '%s\n' "$TUNGSTEN_OSSL_SOURCE" ;;
    prefix) printf '%s\n' "$TUNGSTEN_OSSL_PREFIX" ;;
    version) printf '%s\n' "$TUNGSTEN_OSSL_VERSION" ;;
    major) printf '%s\n' "${TUNGSTEN_OSSL_VERSION%%.*}" ;;
    libdir) printf '%s\n' "$TUNGSTEN_OSSL_LIBDIR" ;;
    cflags) printf '%s\n' "$TUNGSTEN_OSSL_CFLAGS" ;;
    ldflags) printf '%s\n' "$TUNGSTEN_OSSL_LDFLAGS" ;;
    bin) [ -z "$TUNGSTEN_OSSL_PREFIX" ] || [ ! -x "$TUNGSTEN_OSSL_PREFIX/bin/openssl" ] || printf '%s\n' "$TUNGSTEN_OSSL_PREFIX/bin/openssl" ;;
    '')
      printf 'source=%s\nprefix=%s\nversion=%s\nlibdir=%s\ncflags=%s\nldflags=%s\n' \
        "$TUNGSTEN_OSSL_SOURCE" "$TUNGSTEN_OSSL_PREFIX" "$TUNGSTEN_OSSL_VERSION" \
        "$TUNGSTEN_OSSL_LIBDIR" "$TUNGSTEN_OSSL_CFLAGS" "$TUNGSTEN_OSSL_LDFLAGS"
      ;;
    *)
      printf 'usage: toolchain.sh openssl [source|prefix|version|major|libdir|cflags|ldflags|bin]\n' >&2
      return 2
      ;;
  esac
}

if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then
  case "${1:-}" in
    cc) tungsten_select_cc ;;
    major) tungsten_clang_major "${2:?usage: toolchain.sh major CC}" ;;
    openssl) tungsten_openssl_main "${2:-}" || exit $? ;;
    *)
      printf 'usage: toolchain.sh cc | major CC | openssl [FACT]\n' >&2
      exit 2
      ;;
  esac
fi
