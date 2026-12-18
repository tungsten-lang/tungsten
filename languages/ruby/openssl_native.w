use core/crypto/backend
use x509_native

# EVP_PBE_scrypt has two more arguments than the generic libcrypto
# wrappers. Pass explicit lengths so keys and salts may contain NULs.
fn rb_scrypt_call(fp, pass, plen, salt, slen, n, r, p, out, length) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  ll <<~IR
    %f = inttoptr i64 %fp to ptr
    %ok = call i32 %f(i64 %pass, i64 %plen, i64 %salt, i64 %slen, i64 %n, i64 %r, i64 %p, i64 0, i64 %out, i64 %length)
    %result = zext i32 %ok to i64
    ret i64 %result
  IR

+ RbOpenSSL
  -> new(@vm)
    @digests = {"MD5" => OMD_MD5, "SHA1" => OMD_SHA1, "SHA224" => OMD_SHA224, "SHA256" => OMD_SHA256, "SHA384" => OMD_SHA384, "SHA512" => OMD_SHA512}
    @functions = {}

  -> install
    @vm.raise_exc("LoadError", "openssl needs native libcrypto") if !rb_native_posix?() || !ossl_load()
    handle = ccall("w_dlopen", OSSL_STATE[1])
    @vm.raise_exc("LoadError", "cannot open libcrypto") if handle == nil || handle == 0
    ["EVP_PBE_scrypt", "RAND_bytes", "CRYPTO_memcmp", "OpenSSL_version_num"].each ->(name)
      fp = ccall("w_dlsym", handle, name)
      @vm.raise_exc("LoadError", "libcrypto missing " + name) if fp == nil || fp == 0
      @functions[name] = fp
    @x509 = RbX509.new(@vm, self, handle)
    mod = RbModule.new("OpenSSLNative")
    mod.constants["VERSION"] = RbString.new(OSSL_STATE[2], RB_ENC_ASCII, true)
    mod.constants["VERSION_NUMBER"] = ossl_c0(@functions["OpenSSL_version_num"])
    owner = @vm.singleton_class_of(mod)
    ["digest", "hmac", "pbkdf2", "scrypt", "random_bytes", "compare", "rsa_key", "sign_certificate", "verify_certificate"].each ->(name)
      register(owner, name)
    mod

  -> register(owner, name)
    fn = ->(recv, args, kw, block)
      dispatch(name, args)
    owner.methods[name] = RbMethod.new(name, [[:splat, nil]], nil, nil, owner, fn)

  -> bytes(value)
    @vm.require_string(value, @vm.top_env).data.to_s

  -> number(value)
    n = @vm.rb_to_int(value, @vm.top_env)
    @vm.raise_exc("RangeError", "integer out of range") if n > 2147483647 || n < -2147483648
    n

  -> size(value)
    n = number(value)
    @vm.raise_exc("ArgumentError", "negative string size (or size too big)") if n < 0
    n

  -> binary(data)
    return RbString.new("", RB_ENC_BINARY) if data.size == 0
    bits = rb_pages_read(ossl_ptr(data), 0, data.size)
    data.size
    @vm.raise_exc("NoMemoryError", "could not allocate string") if bits == 0
    RbString.new(wvalue_from_bits(bits), RB_ENC_BINARY)

  -> dispatch(name, args)
    arities = {"digest" => 2, "hmac" => 3, "scrypt" => 6, "pbkdf2" => 5, "random_bytes" => 1, "compare" => 2, "rsa_key" => 1, "sign_certificate" => 11, "verify_certificate" => 2}
    @vm.raise_exc("ArgumentError", "wrong number of arguments") if args.size != arities[name]
    return @x509.generate(args[0]) if name == "rsa_key"
    return @x509.verify(args[0], args[1]) if name == "verify_certificate"
    if name == "sign_certificate"
      digest = @digests[bytes(args[10])]
      @vm.raise_exc("ArgumentError", "unsupported digest") if digest == nil
      return @x509.sign(args, digest)
    if name == "random_bytes"
      n = size(args[0])
      result = ByteArray.new(n)
      if n > 0 && ossl_sx32(ossl_c2(@functions["RAND_bytes"], ossl_ptr(result), n)) != 1
        @vm.raise_exc("RuntimeError", "RAND_bytes failed")
      return binary(result)
    if name == "compare"
      a = ossl_in(bytes(args[0]))
      b = ossl_in(bytes(args[1]))
      @vm.raise_exc("ArgumentError", "inputs must be of equal length") if a.size != b.size
      same = ossl_sx32(ossl_c3(@functions["CRYPTO_memcmp"], ossl_ptr(a), ossl_ptr(b), a.size)) == 0
      a.size
      b.size
      return same
    if name == "scrypt"
      pass = ossl_in(bytes(args[0]))
      salt = ossl_in(bytes(args[1]))
      n = number(args[2])
      r = number(args[3])
      p = number(args[4])
      length = size(args[5])
      output = ByteArray.new(length)
      ok = rb_scrypt_call(@functions["EVP_PBE_scrypt"], ossl_ptr(pass), pass.size, ossl_ptr(salt), salt.size, n, r, p, ossl_ptr(output), length)
      pass.size
      salt.size
      return nil if ok != 1
      return binary(output)
    id = @digests[bytes(args[0])]
    @vm.raise_exc("ArgumentError", "unsupported digest") if id == nil
    return binary(ossl_digest(id, bytes(args[1]))) if name == "digest"
    return binary(ossl_hmac(id, bytes(args[1]), bytes(args[2]))) if name == "hmac"
    iterations = number(args[3])
    length = size(args[4])
    return nil if iterations <= 0
    binary(ossl_pbkdf2(id, bytes(args[1]), bytes(args[2]), iterations, length))
