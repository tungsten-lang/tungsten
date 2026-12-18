# X509, EVP_PKEY and X509_STORE handles are scoped to a single operation.
# Only DER byte strings cross into the guest. This avoids depending on a
# finalizer or trusting guest instance variables as native addresses.
+ RbX509
  -> new(@vm, @provider, handle)
    @f = {}
    names = "EVP_PKEY_CTX_new_from_name EVP_PKEY_keygen_init EVP_PKEY_CTX_set_rsa_keygen_bits EVP_PKEY_keygen EVP_PKEY_free EVP_PKEY_CTX_free "
    names += "i2d_PrivateKey i2d_PUBKEY i2d_X509 d2i_AutoPrivateKey d2i_PUBKEY d2i_X509 X509_new X509_free X509_set_version X509_get_serialNumber "
    names += "ASN1_INTEGER_set X509_set_pubkey X509_get_subject_name X509_get_issuer_name X509_NAME_add_entry_by_txt X509_getm_notBefore X509_getm_notAfter ASN1_TIME_set "
    names += "X509V3_set_ctx X509V3_EXT_conf X509_add_ext X509_EXTENSION_free X509_sign X509_STORE_new X509_STORE_free X509_STORE_add_cert "
    names += "X509_STORE_CTX_new X509_STORE_CTX_init X509_STORE_CTX_free X509_verify_cert X509_STORE_CTX_get_error X509_verify_cert_error_string ERR_clear_error"
    names.split(" ").each ->(name)
      fp = ccall("w_dlsym", handle, name)
      @vm.raise_exc("LoadError", "libcrypto missing " + name) if fp == nil || fp == 0
      @f[name] = fp

  -> fail(name)
    ossl_c0(@f["ERR_clear_error"])
    @vm.raise_exc("RuntimeError", name + " failed")

  -> encode(name, obj)
    fp = @f[name]
    n = ossl_sx32(ossl_c2(fp, obj, 0))
    fail(name) if n <= 0
    data = ByteArray.new(n)
    cursor = ByteArray.new(8)
    ossl_st64(ossl_ptr(cursor), 0, ossl_ptr(data))
    written = ossl_sx32(ossl_c2(fp, obj, ossl_ptr(cursor)))
    cursor.size
    fail(name) if written != n
    @provider.binary(data)

  -> decode(name, value)
    data = ossl_in(@provider.bytes(value))
    cursor = ByteArray.new(8)
    ossl_st64(ossl_ptr(cursor), 0, ossl_ptr(data))
    obj = ossl_c3(@f[name], 0, ossl_ptr(cursor), data.size)
    data.size
    cursor.size
    fail(name) if obj == 0
    obj

  -> generate(bits)
    size = @provider.number(bits)
    @vm.raise_exc("ArgumentError", "invalid RSA key size") if size < 512 || size > 16384
    algorithm = ossl_cstr_new("RSA")
    ctx = ossl_c3(@f["EVP_PKEY_CTX_new_from_name"], 0, ossl_ptr(algorithm), 0)
    algorithm.size
    fail("EVP_PKEY_CTX_new_from_name") if ctx == 0
    out = ByteArray.new(8)
    key = 0
    begin
      fail("EVP_PKEY_keygen_init") if ossl_sx32(ossl_c1(@f["EVP_PKEY_keygen_init"], ctx)) != 1
      fail("RSA key length") if ossl_sx32(ossl_c2(@f["EVP_PKEY_CTX_set_rsa_keygen_bits"], ctx, size)) != 1
      fail("EVP_PKEY_keygen") if ossl_sx32(ossl_c2(@f["EVP_PKEY_keygen"], ctx, ossl_ptr(out))) != 1
      key = ossl_ld64(ossl_ptr(out), 0)
      out.size
      fail("RSA key generation") if key == 0
      [encode("i2d_PrivateKey", key), encode("i2d_PUBKEY", key)]
    ensure
      ossl_c1(@f["EVP_PKEY_free"], key) if key != 0
      ossl_c1(@f["EVP_PKEY_CTX_free"], ctx)

  -> set_name(name, entries)
    fail("X509 name") if name == 0 || !entries.is_a?(Array)
    entries.each ->(item)
      fail("X509 name entry") if !item.is_a?(Array) || item.size != 3
      field = ossl_cstr_new(@provider.bytes(item[0]))
      value = ossl_in(@provider.bytes(item[1]))
      kind = @provider.number(item[2])
      fail("X509 name string type") if kind != 12 && kind != 19 && kind != 22
      rc = ossl_sx32(ossl_c7(@f["X509_NAME_add_entry_by_txt"], name, ossl_ptr(field), kind, ossl_ptr(value), value.size, -1, 0))
      field.size
      value.size
      fail("X509_NAME_add_entry_by_txt") if rc != 1

  -> add_extensions(cert, issuer, entries)
    fail("X509 extensions") if !entries.is_a?(Array)
    # OpenSSL 3 X509V3_CTX holds flags and seven pointers, no callbacks
    # or configuration database are installed.
    context = ByteArray.new(128)
    ossl_c6(@f["X509V3_set_ctx"], ossl_ptr(context), issuer, cert, 0, 0, 0)
    entries.each ->(item)
      fail("invalid extension") if !item.is_a?(Array) || item.size != 3
      key = ossl_cstr_new(@provider.bytes(item[0]))
      option = @provider.bytes(item[1])
      setting = ossl_cstr_new(item[2] == true ? "critical," + option : option)
      ext = ossl_c4(@f["X509V3_EXT_conf"], 0, ossl_ptr(context), ossl_ptr(key), ossl_ptr(setting))
      key.size
      setting.size
      fail("X509V3_EXT_conf") if ext == 0
      rc = ossl_sx32(ossl_c3(@f["X509_add_ext"], cert, ext, -1))
      ossl_c1(@f["X509_EXTENSION_free"], ext)
      fail("X509_add_ext") if rc != 1
    context.size

  -> sign(args, digest)
    cert = ossl_c0(@f["X509_new"])
    fail("X509_new") if cert == 0
    public_key = 0
    signing_key = 0
    issuer = 0
    begin
      public_key = decode("d2i_PUBKEY", args[6])
      signing_key = decode("d2i_AutoPrivateKey", args[9])
      fail("X509_set_version") if ossl_sx32(ossl_c2(@f["X509_set_version"], cert, @provider.number(args[0]))) != 1
      serial = ossl_c1(@f["X509_get_serialNumber"], cert)
      fail("X509 serial number") if serial == 0 || ossl_sx32(ossl_c2(@f["ASN1_INTEGER_set"], serial, @provider.number(args[1]))) != 1
      set_name(ossl_c1(@f["X509_get_subject_name"], cert), args[2])
      set_name(ossl_c1(@f["X509_get_issuer_name"], cert), args[3])
      first = ossl_c1(@f["X509_getm_notBefore"], cert)
      last = ossl_c1(@f["X509_getm_notAfter"], cert)
      fail("X509 time") if first == 0 || last == 0
      fail("not_before") if ossl_c2(@f["ASN1_TIME_set"], first, @vm.rb_to_int(args[4], @vm.top_env)) == 0
      fail("not_after") if ossl_c2(@f["ASN1_TIME_set"], last, @vm.rb_to_int(args[5], @vm.top_env)) == 0
      fail("X509_set_pubkey") if ossl_sx32(ossl_c2(@f["X509_set_pubkey"], cert, public_key)) != 1
      issuer = decode("d2i_X509", args[8]) if args[8] != nil
      add_extensions(cert, issuer == 0 ? cert : issuer, args[7])
      fail("X509_sign") if ossl_sx32(ossl_c3(@f["X509_sign"], cert, signing_key, OSSL_MD[digest])) <= 0
      encode("i2d_X509", cert)
    ensure
      ossl_c1(@f["X509_free"], cert)
      ossl_c1(@f["X509_free"], issuer) if issuer != 0
      ossl_c1(@f["EVP_PKEY_free"], public_key) if public_key != 0
      ossl_c1(@f["EVP_PKEY_free"], signing_key) if signing_key != 0

  -> verify(der, roots)
    fail("X509 trust store") if !roots.is_a?(Array)
    cert = decode("d2i_X509", der)
    store = ossl_c0(@f["X509_STORE_new"])
    context = ossl_c0(@f["X509_STORE_CTX_new"])
    begin
      fail("X509_STORE_new") if store == 0 || context == 0
      roots.each ->(value)
        root = decode("d2i_X509", value)
        added = ossl_sx32(ossl_c2(@f["X509_STORE_add_cert"], store, root))
        ossl_c1(@f["X509_free"], root)
        fail("X509_STORE_add_cert") if added != 1
      fail("X509_STORE_CTX_init") if ossl_sx32(ossl_c4(@f["X509_STORE_CTX_init"], context, store, cert, 0)) != 1
      result = ossl_sx32(ossl_c1(@f["X509_verify_cert"], context))
      code = ossl_sx32(ossl_c1(@f["X509_STORE_CTX_get_error"], context))
      message = ossl_read_cstr(ossl_c1(@f["X509_verify_cert_error_string"], code))
      [result == 1, code, RbString.new(message)]
    ensure
      ossl_c1(@f["X509_STORE_CTX_free"], context) if context != 0
      ossl_c1(@f["X509_STORE_free"], store) if store != 0
      ossl_c1(@f["X509_free"], cert)
