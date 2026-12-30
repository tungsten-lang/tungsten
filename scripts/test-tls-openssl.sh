#!/usr/bin/env bash
# TLS=1 builds on the pure-Tungsten runtime (core/runtime/tls_openssl.w) and the
# one OpenSSL lookup behind them (openssl_lookup in compiler/lib/driver/ir.w,
# `toolchain.sh openssl` in shell).
#
# Once:
#   1. a build without TLS links no OpenSSL (and, in 4, its HTTPS call still
#      raises "TLS: not compiled in": the stub is still the stub);
#   2. a TLS=1 build that cannot have OpenSSL fails at compile time, with the
#      reason and no binary: a bad TUNGSTEN_TLS_PREFIX, nothing installed
#      (where that can be simulated), and a runtime archive built without TLS
#      (a TLS one handed in the same way is accepted: checked last).
# For the OpenSSL the lookup selects, and again for each prefix in
# TLS_TEST_PREFIXES (default: Homebrew's openssl@3 when the lookup selected
# something else, which is what proves the OpenSSL 3 fallback):
#   3. the TLS=1 binary links the libssl and libcrypto `toolchain.sh openssl`
#      names, one major, nothing else;
#   4. a verified HTTPS GET against a local `openssl s_server` succeeds;
#   5. an untrusted certificate and a certificate for another name are refused;
#   6. a Tungsten TLS server (TLS.init, TLS.load_cert, serve_http) serves the
#      Tungsten client and `openssl s_client`: TLS 1.3, ALPN http/1.1, never h2;
#   7. the RSA entry points for ACME: a CSR and a signature `openssl` verifies;
#   8. core/crypto uses the libcrypto the program linked: one in the process.
#
# TUNGSTEN_BACKEND=clang runs it through the clang link; the default is
# whatever the checkout links with. Local sockets only, no network.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMPILER="${TUNGSTEN_COMPILER:-$ROOT/bin/tungsten-compiler}"
MODE="${TUNGSTEN_COMPILE_MODE:---no-lto}"
TOOLCHAIN="$ROOT/bin/commands/toolchain.sh"
PORT_BASE="${TLS_TEST_PORT:-39480}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-tls-openssl.XXXXXX")"
PIDS=()
CHECKS=0

cleanup() {
  rc=$?
  for pid in "${PIDS[@]:-}"; do
    [ -z "$pid" ] || kill "$pid" >/dev/null 2>&1 || true
  done
  wait >/dev/null 2>&1 || true
  rm -rf "$TMP"
  exit "$rc"
}
trap cleanup EXIT INT TERM

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { CHECKS=$((CHECKS + 1)); printf 'ok   %s\n' "$*"; }

[ -x "$COMPILER" ] || { printf 'TLS OpenSSL contracts: SKIP (no %s)\n' "$COMPILER"; exit 0; }
if ! env -u TUNGSTEN_TLS_PREFIX bash "$TOOLCHAIN" openssl version >/dev/null 2>&1 && [ -z "${TUNGSTEN_TLS_PREFIX:-}" ]; then
  printf 'TLS OpenSSL contracts: SKIP (no OpenSSL 3 or 4 installed)\n'
  exit 0
fi

# compile NAME [VAR=value...]: $TMP/NAME.w -> $TMP/NAME, log in $TMP/NAME.build
compile() {
  local name="$1"; shift
  (cd "$TMP" && env TUNGSTEN_ROOT="$ROOT" "$@" "$COMPILER" compile "$MODE" --out "$TMP/$name" "$name.w" >"$TMP/$name.build" 2>&1)
}

linked_libs() {
  if [ "$(uname -s)" = Darwin ]; then
    otool -L "$1" | awk 'NR > 1 { print $1 }'
  else
    ldd "$1" | awk '{ print ($3 != "" ? $3 : $1) }'
  fi
}

real_dir() { (cd "$1" 2>/dev/null && pwd -P); }

wait_port() {
  local port="$1" tries=0
  while [ "$tries" -lt 100 ]; do
    if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then return 0; fi
    tries=$((tries + 1))
    sleep 0.1
  done
  return 1
}

cat >"$TMP/client.w" <<'W'
use core/http

begin
  response = HTTP.get(argv()[0])
  << "status " + response.status.to_s
  << "body " + response.body.strip
rescue error
  << "error " + error.to_s
W
cp "$TMP/client.w" "$TMP/plain.w"

cat >"$TMP/server.w" <<'W'
port = argv()[0].to_i
TLS.init()
TLS.load_cert(argv()[1], argv()[2])
listener = Socket.listen("127.0.0.1", port, 128)
listener.serve_http { |req|
  Response.new(200, "hello from tungsten tls\n")
}
W

cat >"$TMP/acme.w" <<'W'
key = ccall("w_crypto_generate_rsa_key", 2048)
<< "jwk " + ccall("w_crypto_rsa_public_jwk", key)
<< "thumbprint " + ccall("w_crypto_rsa_thumbprint", key)
signature = ccall("w_crypto_rsa_sign_sha256", key, "signed by tungsten") ## u8[]
<< "signature " + signature.size.to_s
csr = ccall("w_crypto_generate_csr", key, ["example.test", "www.example.test"]) ## u8[]
File.write_bytes(argv()[0], csr)
File.write_bytes(argv()[1], signature)
ccall("w_crypto_free_key", key)
begin
  ccall("w_crypto_rsa_public_jwk", key)
  << "freed key still usable"
rescue error
  << "freed " + error.to_s
W

cat >"$TMP/backend.w" <<'W'
use core/crypto

<< crypto_backend_info()
W

# ---- 1. Without TLS: the stub, and no OpenSSL in the binary ----
compile plain env -u TLS -u TUNGSTEN_TLS || { cat "$TMP/plain.build" >&2; fail "the build without TLS failed"; }
if linked_libs "$TMP/plain" | grep -q 'libssl\|libcrypto'; then
  fail "a build without TLS links OpenSSL: $(linked_libs "$TMP/plain" | tr '\n' ' ')"
fi
pass "without TLS: the binary links no OpenSSL"

# ---- 2. A TLS=1 build that cannot have TLS fails at compile time ----
mkdir -p "$TMP/empty-prefix"
cp "$TMP/client.w" "$TMP/noprefix.w"
if compile noprefix TLS=1 TUNGSTEN_TLS_PREFIX="$TMP/empty-prefix"; then
  fail "TLS=1 with an empty TUNGSTEN_TLS_PREFIX compiled"
fi
grep -q 'holds no OpenSSL 3 or 4' "$TMP/noprefix.build" || { cat "$TMP/noprefix.build" >&2; fail "bad TUNGSTEN_TLS_PREFIX: the reason is missing"; }
[ ! -e "$TMP/noprefix" ] || fail "bad TUNGSTEN_TLS_PREFIX: a binary was written"
pass "TLS=1 with a prefix that holds no OpenSSL fails at compile time, with the reason"

# Nothing installed: hide Homebrew and pkg-config behind a system-only PATH.
# Only meaningful where the system itself has no OpenSSL headers (macOS).
BARE_PATH="/usr/bin:/bin:/usr/sbin:/sbin"
if ! env -u TUNGSTEN_TLS_PREFIX -u TUNGSTEN_TLS_LDFLAGS PATH="$BARE_PATH" bash "$TOOLCHAIN" openssl version >/dev/null 2>&1; then
  cp "$TMP/client.w" "$TMP/nossl.w"
  if compile nossl env -u TUNGSTEN_TLS_PREFIX -u TUNGSTEN_TLS_LDFLAGS TLS=1 PATH="$BARE_PATH" TUNGSTEN_CC="$(bash "$TOOLCHAIN" cc)"; then
    fail "TLS=1 with no OpenSSL to be found compiled"
  fi
  grep -q 'no OpenSSL 4 or 3 was found' "$TMP/nossl.build" || { cat "$TMP/nossl.build" >&2; fail "no OpenSSL: the reason is missing"; }
  [ ! -e "$TMP/nossl" ] || fail "no OpenSSL: a binary was written"
  pass "TLS=1 with no OpenSSL to be found fails at compile time, with the reason"
else
  printf 'skip no-OpenSSL check: the system paths hold one\n'
fi

# A runtime archive built without TLS must not be linked into a TLS=1 program.
STORE_COMPILE="${TUNGSTEN_CACHE_DIR:-${TUNGSTEN_BUILD_STORE:-${TUNGSTEN_HOME:-$HOME/.tungsten}/cache}/compile}"
plain_archive="$(ls -t "$STORE_COMPILE"/runtime-w-*.a 2>/dev/null | grep -v -- '-tls-' | head -n 1 || true)"
if [ -n "$plain_archive" ]; then
  # Under a neutral name and under its store name (which is what decides
  # whether the compiler links it itself or hands it to Cinder).
  mkdir -p "$TMP/named"
  cp "$plain_archive" "$TMP/plain-runtime.a"
  cp "$plain_archive" "$TMP/named/$(basename "$plain_archive")"
  cp "$TMP/client.w" "$TMP/stubbed.w"
  for archive in "$TMP/plain-runtime.a" "$TMP/named/$(basename "$plain_archive")"; do
    rm -f "$TMP/stubbed"
    if (cd "$TMP" && env TUNGSTEN_ROOT="$ROOT" TLS=1 "$COMPILER" compile "$MODE" --runtime "$archive" --out "$TMP/stubbed" stubbed.w >"$TMP/stubbed.build" 2>&1); then
      fail "TLS=1 linked a runtime archive built without TLS ($(basename "$archive"))"
    fi
    grep -q 'built without TLS' "$TMP/stubbed.build" || { cat "$TMP/stubbed.build" >&2; fail "stub archive $(basename "$archive"): the reason is missing"; }
    [ ! -e "$TMP/stubbed" ] || fail "stub archive $(basename "$archive"): a binary was written"
  done
  pass "TLS=1 refuses a runtime archive built without TLS, under either name"
else
  printf 'skip stub-archive check: no runtime archive in %s\n' "$STORE_COMPILE"
fi

# ---- 3-8. One OpenSSL: the lookup's, or TUNGSTEN_TLS_PREFIX=$2 ----
suite() {
  local label="$1" prefix="$2" port="$3"
  local -a pin=()
  [ -z "$prefix" ] || pin=(TUNGSTEN_TLS_PREFIX="$prefix")
  local tool_env=(env -u TUNGSTEN_TLS_PREFIX)
  [ -z "$prefix" ] || tool_env=(env TUNGSTEN_TLS_PREFIX="$prefix")
  local version major libdir openssl_bin
  version="$("${tool_env[@]}" bash "$TOOLCHAIN" openssl version)"
  major="${version%%.*}"
  libdir="$("${tool_env[@]}" bash "$TOOLCHAIN" openssl libdir)"
  openssl_bin="${OPENSSL_BIN:-$("${tool_env[@]}" bash "$TOOLCHAIN" openssl bin)}"
  [ -n "$openssl_bin" ] || openssl_bin="$(command -v openssl || true)"
  [ -n "$openssl_bin" ] || fail "$label: no openssl command for the test server"
  local d="$TMP/$label"
  mkdir -p "$d"

  # 3. what the binary links is what the lookup named
  cp "$TMP/client.w" "$TMP/client-$label.w"
  compile "client-$label" TLS=1 ${pin[@]+"${pin[@]}"} || { cat "$TMP/client-$label.build" >&2; fail "$label: the TLS=1 build failed"; }
  local client="$TMP/client-$label" libs ssl_lib crypto_lib
  libs="$(linked_libs "$client")"
  [ "$(printf '%s\n' "$libs" | grep -c 'libssl')" = 1 ] || fail "$label: expected one libssl, linked: $(printf '%s' "$libs" | tr '\n' ' ')"
  [ "$(printf '%s\n' "$libs" | grep -c 'libcrypto')" = 1 ] || fail "$label: expected one libcrypto, linked: $(printf '%s' "$libs" | tr '\n' ' ')"
  ssl_lib="$(printf '%s\n' "$libs" | grep 'libssl')"
  crypto_lib="$(printf '%s\n' "$libs" | grep 'libcrypto')"
  case "$ssl_lib" in *"libssl.$major."*|*"libssl.so.$major"*) ;; *) fail "$label: toolchain.sh says OpenSSL $version, the binary links $ssl_lib" ;; esac
  case "$crypto_lib" in *"libcrypto.$major."*|*"libcrypto.so.$major"*) ;; *) fail "$label: toolchain.sh says OpenSSL $version, the binary links $crypto_lib" ;; esac
  if [ -n "$libdir" ] && [ -e "$ssl_lib" ]; then
    [ "$(real_dir "$(dirname "$ssl_lib")")" = "$(real_dir "$libdir")" ] ||
      fail "$label: the binary links $ssl_lib, toolchain.sh names $libdir"
  fi
  pass "$label: links libssl and libcrypto $major only, the OpenSSL $version toolchain.sh names"

  # 4. a verified GET
  "$openssl_bin" req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=localhost' \
    -addext 'subjectAltName=DNS:localhost' -keyout "$d/key.pem" -out "$d/cert.pem" >"$d/cert.log" 2>&1
  "$openssl_bin" req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=elsewhere' \
    -keyout "$d/other-key.pem" -out "$d/other.pem" >>"$d/cert.log" 2>&1
  "$openssl_bin" s_server -quiet -www -accept "$port" -alpn http/1.1 \
    -cert "$d/cert.pem" -key "$d/key.pem" >"$d/s_server.log" 2>&1 &
  local s_server_pid=$!
  PIDS+=("$s_server_pid")
  wait_port "$port" || { cat "$d/s_server.log" >&2; fail "$label: openssl s_server did not start"; }
  local out
  out="$(SSL_CERT_FILE="$d/cert.pem" "$client" "https://localhost:$port/" 2>&1 || true)"
  case "$out" in "status 200"*) ;; *) fail "$label: verified GET: $out" ;; esac
  pass "$label: verified HTTPS GET, status 200"
  # the control: against the same server, the build without TLS still raises
  out="$("$TMP/plain" "https://localhost:$port/" 2>&1 || true)"
  case "$out" in *"TLS: not compiled in"*) ;; *) fail "$label: the build without TLS did not raise \"TLS: not compiled in\": $out" ;; esac
  pass "$label: the build without TLS raises \"TLS: not compiled in\" at the same URL"

  # 5. refused certificates
  out="$(SSL_CERT_FILE="$d/other.pem" "$client" "https://localhost:$port/" 2>&1 || true)"
  case "$out" in *"TLS: certificate verification failed"*) ;; *) fail "$label: untrusted certificate was not refused: $out" ;; esac
  case "$out" in *"status "*) fail "$label: untrusted certificate: a response was read: $out" ;; esac
  pass "$label: untrusted certificate refused (${out#error })"
  out="$(SSL_CERT_FILE="$d/cert.pem" "$client" "https://127.0.0.1:$port/" 2>&1 || true)"
  case "$out" in *"TLS: certificate verification failed"*) ;; *) fail "$label: certificate for another name was not refused: $out" ;; esac
  pass "$label: certificate for another name refused (${out#error })"
  # a refused handshake must not poison the next one on the same thread
  out="$(SSL_CERT_FILE="$d/cert.pem" "$client" "https://localhost:$port/" 2>&1 || true)"
  case "$out" in "status 200"*) ;; *) fail "$label: GET after refusals: $out" ;; esac
  kill "$s_server_pid" >/dev/null 2>&1 || true

  # 6. the server side
  cp "$TMP/server.w" "$TMP/server-$label.w"
  compile "server-$label" TLS=1 ${pin[@]+"${pin[@]}"} || { cat "$TMP/server-$label.build" >&2; fail "$label: the TLS=1 server build failed"; }
  local sport=$((port + 1))
  "$TMP/server-$label" "$sport" "$d/cert.pem" "$d/key.pem" >"$d/server.log" 2>&1 &
  local server_pid=$!
  PIDS+=("$server_pid")
  wait_port "$sport" || { cat "$d/server.log" >&2; fail "$label: the Tungsten TLS server did not start"; }
  out="$(SSL_CERT_FILE="$d/cert.pem" "$client" "https://localhost:$sport/" 2>&1 || true)"
  case "$out" in "status 200"*"hello from tungsten tls"*) ;; *) fail "$label: client against the Tungsten server: $out" ;; esac
  out="$(printf 'GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n' |
    "$openssl_bin" s_client -connect "127.0.0.1:$sport" -servername localhost -alpn h2,http/1.1 \
      -CAfile "$d/cert.pem" -verify_return_error -ign_eof 2>&1 || true)"
  case "$out" in *"ALPN protocol: http/1.1"*) ;; *) fail "$label: server ALPN is not http/1.1: $(printf '%s' "$out" | grep -i 'alpn' | head -n 2)" ;; esac
  case "$out" in *"TLSv1.3"*) ;; *) fail "$label: server did not negotiate TLS 1.3" ;; esac
  case "$out" in *"hello from tungsten tls"*) ;; *) fail "$label: openssl s_client got no response body" ;; esac
  if printf '' | "$openssl_bin" s_client -connect "127.0.0.1:$sport" -tls1_2 >"$d/tls12.log" 2>&1; then
    fail "$label: the server accepted TLS 1.2"
  fi
  kill "$server_pid" >/dev/null 2>&1 || true
  pass "$label: Tungsten TLS server: client GET 200, openssl s_client TLS 1.3 + ALPN http/1.1, TLS 1.2 refused"

  # 7. RSA for ACME
  cp "$TMP/acme.w" "$TMP/acme-$label.w"
  compile "acme-$label" TLS=1 ${pin[@]+"${pin[@]}"} || { cat "$TMP/acme-$label.build" >&2; fail "$label: the ACME build failed"; }
  out="$("$TMP/acme-$label" "$d/csr.der" "$d/sig.bin" 2>&1 || true)"
  case "$out" in *'jwk {"kty":"RSA","n":"'*'","e":"AQAB"}'*) ;; *) fail "$label: JWK: $out" ;; esac
  case "$out" in *"signature 256"*) ;; *) fail "$label: signature size: $out" ;; esac
  case "$out" in *"freed "*"use-after-free"*) ;; *) fail "$label: a freed key was accepted: $out" ;; esac
  [ "$(printf '%s\n' "$out" | sed -n 's/^thumbprint //p' | tr -d '\n' | wc -c | tr -d ' ')" = 43 ] || fail "$label: thumbprint: $out"
  "$openssl_bin" req -inform DER -in "$d/csr.der" -noout -verify >"$d/csr.verify" 2>&1 || { cat "$d/csr.verify" >&2; fail "$label: openssl does not verify the CSR"; }
  "$openssl_bin" req -inform DER -in "$d/csr.der" -noout -text >"$d/csr.txt" 2>&1
  grep -q 'DNS:example.test, DNS:www.example.test' "$d/csr.txt" || fail "$label: CSR subjectAltName is wrong"
  grep -q 'CN *= *example.test' "$d/csr.txt" || fail "$label: CSR subject is wrong"
  "$openssl_bin" req -inform DER -in "$d/csr.der" -noout -pubkey >"$d/pub.pem" 2>/dev/null
  printf 'signed by tungsten' >"$d/msg.txt"
  "$openssl_bin" dgst -sha256 -verify "$d/pub.pem" -signature "$d/sig.bin" "$d/msg.txt" >"$d/sig.verify" 2>&1 ||
    { cat "$d/sig.verify" >&2; fail "$label: openssl does not verify the RS256 signature"; }
  pass "$label: RSA key, JWK, thumbprint; openssl verifies the CSR and the RS256 signature; a freed key raises"

  # 8. core/crypto takes the linked libcrypto
  cp "$TMP/backend.w" "$TMP/backend-$label.w"
  compile "backend-$label" TLS=1 ${pin[@]+"${pin[@]}"} || { cat "$TMP/backend-$label.build" >&2; fail "$label: the core/crypto build failed"; }
  out="$("$TMP/backend-$label" 2>&1 || true)"
  case "$out" in *"OpenSSL $major."*"linked into the program"*) ;; *) fail "$label: core/crypto did not take the linked libcrypto: $out" ;; esac
  if [ "$(uname -s)" = Darwin ]; then
    local loaded
    loaded="$(DYLD_PRINT_LIBRARIES=1 "$TMP/backend-$label" 2>&1 | grep -c 'libcrypto' || true)"
    [ "$loaded" = 1 ] || fail "$label: $loaded libcrypto images in one process"
  fi
  pass "$label: core/crypto uses the linked libcrypto $major, one in the process"
}

default_version="$(env -u TUNGSTEN_TLS_PREFIX bash "$TOOLCHAIN" openssl version 2>/dev/null || true)"
if [ -n "$default_version" ] && [ -z "${TUNGSTEN_TLS_PREFIX:-}" ]; then
  default_label="openssl-$default_version"
  printf '==> OpenSSL %s (%s)\n' "$default_version" "$(env -u TUNGSTEN_TLS_PREFIX bash "$TOOLCHAIN" openssl source)"
  suite "$default_label" "" "$PORT_BASE"
fi

if [ -z "${TLS_TEST_PREFIXES+x}" ]; then
  TLS_TEST_PREFIXES="${TUNGSTEN_TLS_PREFIX:-}"
  if [ -z "$TLS_TEST_PREFIXES" ] && command -v brew >/dev/null 2>&1; then
    brew3="$(brew --prefix 2>/dev/null || true)/opt/openssl@3"
    if [ -d "$brew3" ] && [ "$(env TUNGSTEN_TLS_PREFIX="$brew3" bash "$TOOLCHAIN" openssl version 2>/dev/null || true)" != "$default_version" ]; then
      TLS_TEST_PREFIXES="$brew3"
    fi
  fi
fi
offset=10
for prefix in $TLS_TEST_PREFIXES; do
  pinned_version="$(env TUNGSTEN_TLS_PREFIX="$prefix" bash "$TOOLCHAIN" openssl version)"
  printf '==> OpenSSL %s (TUNGSTEN_TLS_PREFIX=%s)\n' "$pinned_version" "$prefix"
  suite "pinned-$pinned_version" "$prefix" $((PORT_BASE + offset))
  offset=$((offset + 10))
done

# A TLS runtime archive handed in under a name that says nothing is accepted.
tls_archive="$(ls -t "$STORE_COMPILE"/runtime-w-*.a 2>/dev/null | grep -- '-tls-' | head -n 1 || true)"
if [ -n "$tls_archive" ]; then
  cp "$tls_archive" "$TMP/custom-runtime.a"
  cp "$TMP/client.w" "$TMP/custom.w"
  (cd "$TMP" && env TUNGSTEN_ROOT="$ROOT" TLS=1 "$COMPILER" compile "$MODE" --runtime "$TMP/custom-runtime.a" --out "$TMP/custom" custom.w >"$TMP/custom.build" 2>&1) ||
    { cat "$TMP/custom.build" >&2; fail "TLS=1 refused a TLS runtime archive under another name"; }
  linked_libs "$TMP/custom" | grep -q 'libssl' || fail "explicit TLS runtime archive: the binary links no libssl"
  pass "TLS=1 accepts a TLS runtime archive under another name"
else
  printf 'skip explicit TLS archive check: none in %s\n' "$STORE_COMPILE"
fi

printf 'TLS OpenSSL contracts: PASS (%d checks)\n' "$CHECKS"
