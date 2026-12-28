#!/bin/sh
# Tungsten installer — https://tungsten-lang.org
#
#   curl -fsSL https://tungsten-lang.org/install | sh
#   curl -fsSL https://tungsten-lang.org/install | sh -s -- --main
#
# Installs the latest release: checks its source out and builds the
# self-hosted compiler from it. The build proves itself: stage 1 and stage 2
# must emit byte-identical LLVM IR (the build runs with --strict, so a mismatch
# stops the install before anything is linked) — and the binaries come out
# host-tuned (-march=native). With --prebuilt it downloads the release's
# package for this machine instead and checks it against the release's
# SHA256SUMS. Then `tungsten` is linked onto your PATH. Re-running updates an
# existing install.
#
# Options:
#   --version VERSION  install that release, such as 2026.07.04
#   --main             build the development branch instead of a release
#   --prebuilt         unpack a release package instead of building
#
# Environment:
#   TUNGSTEN_HOME  install prefix     (default: ~/.tungsten)
#   TUNGSTEN_BIN   symlink directory  (default: ~/.local/bin)
#   TUNGSTEN_REPO  git repo           (default: github.com/tungsten-lang/tungsten)

set -eu

say()  { printf '\033[1;33mtungsten\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31mtungsten\033[0m %s\n' "$*" >&2; exit 1; }

# The newest release tag among `git ls-remote --tags` lines on stdin. A release
# is vYYYY.MM.DD, or vYYYY.MM.DD.N for a later one the same day; a tag with
# any other ending is a prerelease, installed only by --version.
latest_release_tag() {
  sed -n -e 's|^.*refs/tags/v\([0-9]\{4\}\.[0-9][0-9]\.[0-9][0-9]\)$|\1.0 v\1|p' \
         -e 's|^.*refs/tags/v\([0-9]\{4\}\.[0-9][0-9]\.[0-9][0-9]\.[0-9][0-9]*\)$|\1 v\1|p' |
    sort -t. -k1,1n -k2,2n -k3,3n -k4,4n | tail -n 1 | cut -d' ' -f2
}

# The release matrix's name for this machine (.github/workflows/release.yml).
package_label() {
  case "$(uname -s)" in Darwin) os=macos ;; *) os=linux ;; esac
  case "$(uname -m)" in
    arm64|aarch64) printf '%s-arm64\n' "$os"; return ;;
    x86_64|amd64) ;;
    *) return 1 ;;
  esac
  if [ "$os" = macos ]; then
    features="$(sysctl -n machdep.cpu.features machdep.cpu.leaf7_features 2>/dev/null | tr 'A-Z\n' 'a-z ')"
  else
    features="$(sed -n 's/^flags[^:]*: //p' /proc/cpuinfo 2>/dev/null | head -n 1)"
  fi
  level=v3
  for feature in avx2 bmi2 fma; do
    case " $features " in *" $feature "*) ;; *) level=v2 ;; esac
  done
  printf '%s-x86_64-%s\n' "$os" "$level"
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# Check REF of the repository out at TUNGSTEN_HOME and build it. The prefix may
# already hold a build store or user bits, so the clone is made in place.
install_from_source() {
  ref="$1"
  command -v clang >/dev/null 2>&1 || fail "clang is required (macOS: xcode-select --install; Debian/Ubuntu: apt install clang llvm)"
  # Linux BLAS-backed numeric programs need the optional cblas.h + -lopenblas
  # bridge. Probe the exact command used by the compiler, but do not block an
  # ordinary bootstrap that never references @w_blas_. macOS uses Accelerate.
  if [ "$(uname -s)" = Linux ]; then
    openblas_tmp="/tmp/tungsten-openblas-check-$$"
    if ! printf '#include <cblas.h>\nint main(void){return cblas_sdot(0, 0, 1, 0, 1) != 0.0f;}\n' \
         | clang -x c - -lopenblas -o "$openblas_tmp" >/dev/null 2>&1; then
      say "NOTE: BLAS-backed numeric programs require OpenBLAS (Debian/Ubuntu: apt install libopenblas-dev)"
    fi
    rm -f "$openblas_tmp"
  fi

  if [ -e "$TUNGSTEN_HOME/.git" ]; then
    say "updating $TUNGSTEN_HOME"
  else
    if [ -e "$TUNGSTEN_HOME/bin/tungsten" ]; then
      fail "$TUNGSTEN_HOME holds a toolchain this script did not install; set TUNGSTEN_HOME to another directory, or move that one away"
    fi
    say "cloning $TUNGSTEN_REPO -> $TUNGSTEN_HOME"
    git init -q "$TUNGSTEN_HOME"
    git -C "$TUNGSTEN_HOME" remote add origin "$TUNGSTEN_REPO"
  fi
  # One commit is enough to build. A full clone stays full.
  depth="--depth=1"
  if git -C "$TUNGSTEN_HOME" rev-parse -q --verify HEAD >/dev/null &&
     [ "$(git -C "$TUNGSTEN_HOME" rev-parse --is-shallow-repository)" = false ]; then
    depth="--no-tags"
  fi
  git -C "$TUNGSTEN_HOME" fetch -q "$depth" "$TUNGSTEN_REPO" "$ref" ||
    fail "could not fetch $ref from $TUNGSTEN_REPO"
  # Detached: a branch the user keeps in this clone does not move.
  git -C "$TUNGSTEN_HOME" -c advice.detachedHead=false checkout -q --detach FETCH_HEAD ||
    fail "could not check out $ref in $TUNGSTEN_HOME (see above)"

  say "building the self-hosted compiler (stage 1 = stage 2 byte-identity is checked)"
  # bootstrap works on the fresh clone (no compiler yet) and chains into the
  # full `tungsten build` pipeline. Run from TUNGSTEN_HOME: the chained build
  # is cwd-sensitive — from inside a directory with a Bitfile it builds that
  # project, not the compiler. --strict makes a stage-identity mismatch a build
  # failure (exit 1, the new compiler is not installed), and this script stops
  # there instead of linking a compiler that did not reproduce itself.
  ( cd "$TUNGSTEN_HOME" && bin/tungsten bootstrap --release --strict ) ||
    fail "the compiler build failed (see above)"
  toolchain="$TUNGSTEN_HOME"
}

# Unpack release TAG's package for this machine under TUNGSTEN_HOME/releases,
# once its checksum matches the one the release published.
install_prebuilt() {
  tag="$1"
  command -v curl >/dev/null 2>&1 || fail "curl is required for --prebuilt"
  label="$(package_label)" ||
    fail "releases have no package for $(uname -m); run this again without --prebuilt to build from source"
  package="tungsten-${tag#v}-$label"
  url="${TUNGSTEN_REPO%.git}/releases/download/$tag"
  download="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-install.XXXXXX")"
  trap 'rm -rf "$download"' EXIT
  trap 'exit 1' INT TERM

  say "downloading $package.tar.gz"
  for file in SHA256SUMS "$package.tar.gz"; do
    curl -fsSL -o "$download/$file" "$url/$file" ||
      fail "release ${tag#v} has no $file (its packages may still be building); run this again without --prebuilt to build from source"
  done
  expected="$(awk -v name="$package.tar.gz" '$2 == name || $2 == "*" name { print $1 }' "$download/SHA256SUMS")"
  [ -n "$expected" ] || fail "SHA256SUMS of release ${tag#v} does not list $package.tar.gz"
  actual="$(sha256_of "$download/$package.tar.gz")"
  [ "$actual" = "$expected" ] ||
    fail "checksum mismatch, nothing installed: the release lists $expected for $package.tar.gz, the download is $actual"
  say "checksum verified"

  tar -xzf "$download/$package.tar.gz" -C "$download"
  [ -x "$download/$package/bin/tungsten" ] || fail "$package.tar.gz holds no bin/tungsten"
  mkdir -p "$TUNGSTEN_HOME/releases"
  toolchain="$TUNGSTEN_HOME/releases/$package"
  rm -rf "$toolchain"
  mv "$download/$package" "$toolchain"
}

# Everything runs from here, once the whole script has been read: a download
# cut short by a dropped connection does nothing.
main() {
  wanted=latest
  prebuilt=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --version) [ $# -ge 2 ] || fail "--version needs a version, such as 2026.07.04"; wanted="${2#v}"; shift ;;
      --version=*) wanted="${1#--version=}"; wanted="${wanted#v}" ;;
      --main) wanted=main ;;
      --prebuilt) prebuilt=1 ;;
      -h|--help) printf 'usage: install.sh [--version VERSION | --main] [--prebuilt]\n'; exit 0 ;;
      *) fail "unknown option: $1 (options: --version VERSION, --main, --prebuilt)" ;;
    esac
    shift
  done
  TUNGSTEN_HOME="${TUNGSTEN_HOME:-$HOME/.tungsten}"
  TUNGSTEN_BIN="${TUNGSTEN_BIN:-$HOME/.local/bin}"
  TUNGSTEN_REPO="${TUNGSTEN_REPO:-https://github.com/tungsten-lang/tungsten}"

  case "$(uname -s)" in
    Darwin|Linux) ;;
    *) fail "unsupported platform: $(uname -s) (Tungsten supports macOS and Linux; on Windows use WSL2)" ;;
  esac
  command -v git >/dev/null 2>&1 || fail "git is required"

  # --- which version ---------------------------------------------------------
  if [ "$wanted" = main ]; then
    [ "$prebuilt" -eq 0 ] || fail "--prebuilt installs a release; the development branch is built from source"
    say "installing the development branch (main)"
    ref=refs/heads/main
  else
    tags="$(git ls-remote --tags --refs "$TUNGSTEN_REPO")" || fail "could not list the releases of $TUNGSTEN_REPO"
    if [ "$wanted" = latest ]; then
      release="$(printf '%s\n' "$tags" | latest_release_tag)"
    else
      release="v$wanted"
      printf '%s\n' "$tags" | cut -f2 | grep -Fx "refs/tags/$release" >/dev/null ||
        fail "there is no release $wanted (see ${TUNGSTEN_REPO%.git}/releases)"
    fi
    if [ -n "$release" ]; then
      say "installing release ${release#v}"
      ref="refs/tags/$release"
    elif [ "$prebuilt" -eq 1 ]; then
      fail "no release has been published yet, so there is no package to download; run this again without --prebuilt to build the development branch"
    else
      say "no release has been published yet: installing the development branch (main) instead"
      ref=refs/heads/main
    fi
  fi

  # --- install ---------------------------------------------------------------
  if [ "$prebuilt" -eq 1 ]; then
    install_prebuilt "$release"
  else
    install_from_source "$ref"
  fi

  # --- link ------------------------------------------------------------------
  mkdir -p "$TUNGSTEN_BIN"
  ln -sf "$toolchain/bin/tungsten" "$TUNGSTEN_BIN/tungsten"
  say "linked $TUNGSTEN_BIN/tungsten"

  case ":$PATH:" in
    *":$TUNGSTEN_BIN:"*) ;;
    *) say "NOTE: add $TUNGSTEN_BIN to your PATH" ;;
  esac

  # --- hello -----------------------------------------------------------------
  say "done. try it:"
  printf '\n  tungsten start\n  echo '\''<< "Hello, W!"'\'' > hello.w\n  tungsten hello.w\n\n'
}

main "$@"
