# core/crypto/sectrust — certificate chain evaluation by the operating system (macOS).
#
# Security.framework's SecTrust applies the platform's whole TLS server policy: path building
# to the system roots under the user's and administrator's trust settings, validity, hostname
# (DNS and IP subjectAltName), basicConstraints and pathLen, keyUsage, extendedKeyUsage, name
# constraints, unknown critical extensions, RSASSA-PSS and the other signature algorithms the
# system accepts, key-size and lifetime rules, Apple's revocation set and any stapled OCSP
# response. core/crypto/x509.w uses it by default and keeps its own validator as the fallback.
#
#   sectrust_load()                       -> bool   the frameworks are there (false off macOS)
#   sectrust_evaluate(certs, host, ocsp, anchors = nil)
#                                         -> nil when the chain is trusted for host, else a reason
#                                            certs: DER ByteArrays, leaf first; ocsp: stapled response or nil;
#                                            anchors: extra roots (DER) to trust besides the system's
#   sectrust_system_anchors()             -> {sha256 hex of DER => true} for the system roots, or nil
#
# Network: SecTrust may fetch missing intermediates (AIA) and OCSP responses during evaluation,
# and SecTrustEvaluateWithError is synchronous with no timeout parameter. A handshake must not
# hang on that, so fetching is switched off (SecTrustSetNetworkFetchAllowed(false)) unless
# TUNGSTEN_TRUST_NETWORK=1. With it off, evaluation is local: an XPC round trip to trustd.
#
# The frameworks are loaded with dlopen and called through the trampolines of
# core/crypto/openssl.w (plain C functions only, no Objective-C).

use core/crypto/openssl
use core/crypto/sha256

ST_STATE = [0]
ST_LOCK = Mutex.new
ST_F = {}
ST_NAMES = ["CFDataCreate", "CFDataGetLength", "CFDataGetBytePtr", "CFArrayCreateMutable", "CFArrayAppendValue", "CFArrayGetCount", "CFArrayGetValueAtIndex", "CFRelease", "CFStringCreateWithCString", "CFStringGetCString", "CFErrorCopyDescription", "CFErrorGetCode", "kCFTypeArrayCallBacks", "SecCertificateCreateWithData", "SecCertificateCopyData", "SecPolicyCreateSSL", "SecTrustCreateWithCertificates", "SecTrustEvaluateWithError", "SecTrustSetNetworkFetchAllowed", "SecTrustSetOCSPResponse", "SecTrustCopyAnchorCertificates", "SecTrustSetAnchorCertificates", "SecTrustSetAnchorCertificatesOnly"]

-> st_try_load
  cf = ccall("w_dlopen", "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
  sec = ccall("w_dlopen", "/System/Library/Frameworks/Security.framework/Security")
  return false if cf == nil || cf == 0 || sec == nil || sec == 0
  i = 0
  while i < ST_NAMES.size
    nm = ST_NAMES[i]
    p = ccall("w_dlsym", sec, nm)
    p = ccall("w_dlsym", cf, nm) if p == nil || p == 0
    return false if p == nil || p == 0
    ST_F[nm] = p
    i += 1
  true

-> sectrust_load
  st = ST_STATE[0]
  return st == 1 if st != 0
  ST_LOCK.lock
  begin
    if ST_STATE[0] == 0
      ok = false
      begin
        ok = st_try_load()
      rescue err
        ok = false
      ST_STATE[0] = ok ? 1 : -1
  ensure
    ST_LOCK.unlock
  ST_STATE[0] == 1

-> st_release(ref)
  ossl_c1(ST_F["CFRelease"], ref) if ref != 0
  nil

-> st_data(bytes)
  d = ossl_c3(ST_F["CFDataCreate"], 0, ossl_ptr(bytes), bytes.size)
  bytes.size
  d

# A CFString's text (at most 500 bytes of UTF-8), released by the caller.
-> st_string(cfstr)
  return "" if cfstr == 0
  buf = ByteArray.new(512)
  ok = ossl_c4(ST_F["CFStringGetCString"], cfstr, ossl_ptr(buf), 512, 0x08000100) & 255
  s = ""
  s = st_read_cstr(ossl_ptr(buf), 500) if ok != 0
  buf.size
  s

-> st_read_cstr(ptr, max)
  n = 0
  while n < max && ossl_ld8(ptr, n) != 0
    n += 1
  return "" if n == 0
  out = ByteArray.new(n)
  ossl_memcpy(ossl_ptr(out), ptr, n)
  ccall("w_string_from_byte_array", out)

-> sectrust_network?
  v = Env.get("TUNGSTEN_TRUST_NETWORK", "")
  v == "1"

# anchors: nil for the system's trust store alone; a list of DER certificates to trust them as
# roots in addition to it.
-> sectrust_evaluate(certs, host, ocsp, anchors = nil)
  return "Security.framework is not available" if !sectrust_load()
  return "empty certificate chain" if certs.size == 0
  arr = ossl_c3(ST_F["CFArrayCreateMutable"], 0, 0, ST_F["kCFTypeArrayCallBacks"])
  bad = false
  i = 0
  while i < certs.size && !bad
    d = st_data(certs[i])
    c = ossl_c2(ST_F["SecCertificateCreateWithData"], 0, d)
    st_release(d)
    if c == 0
      bad = true
    else
      ossl_c2(ST_F["CFArrayAppendValue"], arr, c)
      st_release(c)
    i += 1
  if bad
    st_release(arr)
    return "malformed certificate"
  h = host
  h = h.slice(0, h.size - 1) if h.size > 1 && h.ends_with?(".")
  hc = ossl_cstr_new(h)
  cfhost = ossl_c3(ST_F["CFStringCreateWithCString"], 0, ossl_ptr(hc), 0x08000100)
  hc.size
  policy = ossl_c2(ST_F["SecPolicyCreateSSL"], 1, cfhost)
  slot = ByteArray.new(8)
  st = ossl_sx32(ossl_c3(ST_F["SecTrustCreateWithCertificates"], arr, policy, ossl_ptr(slot)))
  trust = st == 0 ? ossl_ld64(ossl_ptr(slot), 0) : 0
  reason = nil
  if trust == 0
    reason = "SecTrustCreateWithCertificates failed (" + st.to_s + ")"
  else
    ossl_c2(ST_F["SecTrustSetNetworkFetchAllowed"], trust, sectrust_network?() ? 1 : 0)
    if anchors != nil && anchors.size > 0
      aarr = ossl_c3(ST_F["CFArrayCreateMutable"], 0, 0, ST_F["kCFTypeArrayCallBacks"])
      ai = 0
      while ai < anchors.size
        ad = st_data(anchors[ai])
        ac = ossl_c2(ST_F["SecCertificateCreateWithData"], 0, ad)
        st_release(ad)
        if ac != 0
          ossl_c2(ST_F["CFArrayAppendValue"], aarr, ac)
          st_release(ac)
        ai += 1
      ossl_c2(ST_F["SecTrustSetAnchorCertificates"], trust, aarr)
      ossl_c2(ST_F["SecTrustSetAnchorCertificatesOnly"], trust, 0)
      st_release(aarr)
    if ocsp != nil && ocsp.size > 0
      od = st_data(ocsp)
      ossl_c2(ST_F["SecTrustSetOCSPResponse"], trust, od)
      st_release(od)
    eslot = ByteArray.new(8)
    ok = ossl_c2(ST_F["SecTrustEvaluateWithError"], trust, ossl_ptr(eslot)) & 255
    if ok == 0
      err = ossl_ld64(ossl_ptr(eslot), 0)
      reason = "not trusted"
      if err != 0
        desc = ossl_c1(ST_F["CFErrorCopyDescription"], err)
        code = ossl_c1(ST_F["CFErrorGetCode"], err)
        text = st_string(desc)
        st_release(desc)
        st_release(err)
        reason = text + " (" + code.to_s + ")" if text != ""
    eslot.size
    st_release(trust)
  slot.size
  st_release(policy)
  st_release(cfhost)
  st_release(arr)
  reason

# The system's root certificates as a set of SHA-256(DER) hex strings; nil when unavailable.
-> sectrust_system_anchors
  return nil if !sectrust_load()
  slot = ByteArray.new(8)
  st = ossl_sx32(ossl_c1(ST_F["SecTrustCopyAnchorCertificates"], ossl_ptr(slot)))
  arr = st == 0 ? ossl_ld64(ossl_ptr(slot), 0) : 0
  slot.size
  return nil if arr == 0
  out = {}
  n = ossl_c1(ST_F["CFArrayGetCount"], arr)
  i = 0
  while i < n
    c = ossl_c2(ST_F["CFArrayGetValueAtIndex"], arr, i)
    d = ossl_c1(ST_F["SecCertificateCopyData"], c)
    if d != 0
      len = ossl_c1(ST_F["CFDataGetLength"], d)
      p = ossl_c1(ST_F["CFDataGetBytePtr"], d)
      der = ByteArray.new(len)
      ossl_memcpy(ossl_ptr(der), p, len) if len > 0
      out[Crypto:SHA256.hexdigest(der)] = true
      st_release(d)
    i += 1
  st_release(arr)
  out
