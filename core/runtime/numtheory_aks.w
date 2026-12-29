# Native Tungsten Number Theory, Segmented Wheel Sieves, BPSW, AKS, & Range Sums
# Replaces runtime/runtime_numtheory.c (4,309 lines), runtime/aks.c (376 lines),
# and runtime/ssmr_witness.c (21,857 lines via data/ssmr_witness.bin mmap).

fn __nt_parse_dec_cstr(p) (i64) i64
  Tungsten.inline!
  if p == 0
    return 0
  i = 0
  while raw_load_u8(p, i) == 32 || raw_load_u8(p, i) == 9
    i += 1
  neg = 0
  c0 = raw_load_u8(p, i)
  if c0 == 45
    neg = 1
    i += 1
  elsif c0 == 43
    i += 1
  acc = 0
  while true
    c = raw_load_u8(p, i)
    if c < 48 || c > 57
      break
    acc = acc * 10 + (c - 48)
    i += 1
  neg != 0 ? (0 - acc) : acc

fn __nt_try_mmap_file(cpath, expected_bytes) (i64 i64) i64
  fd = __rt_open3(cpath, 0, 0)
  if fd < 0
    return 0
  ptr = mmap(0, expected_bytes, 1, 2, fd, 0)
  close(fd)
  if ptr == -1 || ptr == 0
    return 0
  ptr

fn __nt_load_ssmr_witness_cold(st) (i64) i64
  Tungsten.cold!
  path_buf = stack_alloc(4096)
  # 1. Try $TUNGSTEN_ROOT/data/ssmr_witness.bin
  root = getenv(__alg_non_sso_data_ptr(wvalue_bits("TUNGSTEN_ROOT"))) ## i64
  if root != 0 && raw_load_u8(root, 0) != 0
    rlen = strlen(root)
    if rlen < 4000
      raw_memcpy(path_buf, root, rlen)
      suf = __alg_non_sso_data_ptr(wvalue_bits("/data/ssmr_witness.bin")) ## i64
      raw_memcpy(path_buf + rlen, suf, 23)
      p = __nt_try_mmap_file(path_buf, 524288)
      if p != 0
        raw_store_u64(st, 5504, p)
        return p
  # 2. Try relative "data/ssmr_witness.bin"
  p2 = __nt_try_mmap_file(__alg_non_sso_data_ptr(wvalue_bits("data/ssmr_witness.bin")) ## i64, 524288)
  if p2 != 0
    raw_store_u64(st, 5504, p2)
    return p2
  # 3. Try w_runtime_dir()/../data/ssmr_witness.bin
  rdir = __alg_non_sso_data_ptr(w_runtime_dir() ## i64) ## i64
  if raw_load_u8(rdir, 0) != 0
    dlen = strlen(rdir)
    if dlen < 4000
      raw_memcpy(path_buf, rdir, dlen)
      suf2 = __alg_non_sso_data_ptr(wvalue_bits("/../data/ssmr_witness.bin")) ## i64
      raw_memcpy(path_buf + dlen, suf2, 26)
      p3 = __nt_try_mmap_file(path_buf, 524288)
      if p3 != 0
        raw_store_u64(st, 5504, p3)
        return p3
  raw_store_u64(st, 5504, -1)
  0

fn w_ssmr_witness_ptr() () i64
  Tungsten.export!("w_ssmr_witness_ptr")
  Tungsten.inline!
  st = __nt_state_get(0)
  cached = raw_load_i64(st, 5504)
  if cached > 0
    return cached
  if cached < 0
    return 0
  __nt_load_ssmr_witness_cold(st)

# Native Tungsten Number Theory, Segmented Wheel Sieves, BPSW Primality, & Modular Exponentiation Runtime
# Replaces runtime/runtime_numtheory.c (4,309 lines of C) with zero-overhead native Tungsten.

fn __nt_state_slot_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__w_rt_numtheory_state to i64
      ret i64 %r
  IR

fn __nt_dusart_upper_bound(n, clamp6) (i64 i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %dn = uitofp i64 %n to double
      %do_clamp = icmp ne i64 %clamp6, 0
      %lt6 = fcmp olt double %dn, 6.0
      %use6 = and i1 %do_clamp, %lt6
      %dbase = select i1 %use6, double 6.0, double %dn
      %ln = call double @log(double %dbase)
      %gt1 = fcmp ogt double %ln, 1.0
      %lbase = select i1 %gt1, double %ln, double 2.0
      %lnln = call double @log(double %lbase)
      %sum = fadd double %ln, %lnln
      %prod = fmul double %dn, %sum
      %hi = fptoui double %prod to i64
      %res = add i64 %hi, 64
      ret i64 %res
  IR

fn __nt_count_worker_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__nt_prime_count_worker_c to i64
      ret i64 %r
  IR

fn __nt_p30_worker_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__nt_p30_worker_c to i64
      ret i64 %r
  IR

fn __nt_p30_fill_worker_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %r = ptrtoint ptr @__nt_p30_fill_worker_c to i64
      ret i64 %r
  IR

# State layout at @__w_rt_numtheory_state (5632 bytes):
#   +0..+55:      MR_BASES[7] (u64: 2, 325, 9375, 28178, 450775, 9780504, 1795265022)
#   +64..+95:     MR_B4[4]    (u64: 2, 13, 23, 1662803)
#   +96..+143:    MR_B6[6]    (u64: 2, 3, 5, 7, 11, 13; B5 is prefix [0..5))
#   +144..+151:   W30_R[8]    (u8: 1, 7, 11, 13, 17, 19, 23, 29)
#   +152..+181:   W30_BIT[30] (i8: -1 or 0..7)
#   +192..+503:   TRIAL_DIVS[156] (u16, 312 bytes)
#   +512..+1759:  TRIAL_RECIP32[156] (u64, 1248 bytes)
#   +1760..+2271: FJ32_BASES[256] (u16, 512 bytes)
#   +2272..+3671: CK_N[175] (u64, 1400 bytes)
#   +3672..+5071: CK_P[175] (u64, 1400 bytes)
#   +5072..+5263: PROTH_CAND[24] (i64: odd primes 3..97)
#   +5264..+5367: SMALL_PRIMES13[13] (u64: 2..41)

-> __nt_decode_hex_u16_table(dst, hex_wv, count) (i64 i64 i64) i64
  p = __alg_non_sso_data_ptr(hex_wv)
  i = 0
  while i < count
    v = 0
    k = 0
    while k < 4
      v = (v << 4) | __cry_hex_nib(raw_load_u8(p, i * 4 + k))
      k += 1
    raw_store_u16(dst, i * 2, v)
    i += 1
  0

fn __nt_state_get(dummy) (i64) i64
  Tungsten.inline!
  slot = __nt_state_slot_addr(dummy)
  st = raw_load_u64(slot, 0)
  if st != 0
    return st
  mem = raw_calloc(1, 5760)

  # MR_BASES[7]
  raw_store_u64(mem, 0, 2)
  raw_store_u64(mem, 8, 325)
  raw_store_u64(mem, 16, 9375)
  raw_store_u64(mem, 24, 28178)
  raw_store_u64(mem, 32, 450775)
  raw_store_u64(mem, 40, 9780504)
  raw_store_u64(mem, 48, 1795265022)

  # MR_B4[4]
  raw_store_u64(mem, 64, 2)
  raw_store_u64(mem, 72, 13)
  raw_store_u64(mem, 80, 23)
  raw_store_u64(mem, 88, 1662803)

  # MR_B6[6]
  raw_store_u64(mem, 96, 2)
  raw_store_u64(mem, 104, 3)
  raw_store_u64(mem, 112, 5)
  raw_store_u64(mem, 120, 7)
  raw_store_u64(mem, 128, 11)
  raw_store_u64(mem, 136, 13)

  # W30_R[8] and W30_BIT[30]
  raw_store_u8(mem, 144, 1)
  raw_store_u8(mem, 145, 7)
  raw_store_u8(mem, 146, 11)
  raw_store_u8(mem, 147, 13)
  raw_store_u8(mem, 148, 17)
  raw_store_u8(mem, 149, 19)
  raw_store_u8(mem, 150, 23)
  raw_store_u8(mem, 151, 29)
  raw_memset(mem + 152, 255, 30)
  j = 0
  while j < 8
    raw_store_u8(mem + 152, raw_load_u8(mem, 144 + j), j)
    j += 1

  # TRIAL_DIVS[156]
  __nt_decode_hex_u16_table(mem + 192, wvalue_bits("0029002b002f0035003b003d004300470049004f00530059006100650067006b006d0071007f00830089008b00950097009d00a300a700ad00b300b500bf00c100c500c700d300df00e300e500e900ef00f100fb01010107010d010f01150119011b0125013301370139013d014b0151015b015d01610167016f0175017b017f0185018d0191019901a301a501af01b101b701bb01c101c901cd01cf01d301df01e701eb01f301f701fd0209020b021d0223022d02330239023b0241024b025102570259025f02650269026b0277028102830287028d0293029502a102a502ab02b302bd02c502cf02d702dd02e302e702ef02f502f9030103050313031d0329032b03350337033b033d034703550359035b035f036d037103730377038b038f039703a103a903ad03b303b903c703cb03d103d703df03e5"), 156)

  # TRIAL_RECIP32[156] (81 + 75)
  __cry_decode_hex_u64_table(mem + 512, wvalue_bits("063e7063c18f9c1905f417d02fa0be830572620a677d46cf04d4873e8c13521d0456c797a08ad8f304325c53c10c971503d2263507a44c6b039b0ad1e327a9770381c0e0c7e3f1f9033d91d2613716af031597212b2e43db02e05c0bfa3f47e902a3a0fd5f02a3a10288df0c7c32b16d027c4597d3431b5702647c698d28ac4302593f69da6c09650243f6f00fdbc09102040810efdfbf7f01f44659c9484e2b01de5d6e077975b901d77b657058672301b7d6c38ce2cabd01b20364bf937f2701a16d3f2c0685b501920fb4451ab30b01886e5fdb35a717017ad2200d516325016e1f76d962ae7b016a13cd10f8ed9d01571ed3ee936f3f0153909490948f41014cab883d137e0d0149539eef46c0f7013698df6e68575b0125e227db43bb1f0120b4709ba144cb011e2ef3478bbced011945381fdcd7590112358e437b2e0f010fef0110fef0110105197f9a020a3300ff00ffff00ff0100f92fb270e99cb700f3a0d56205b5c500f1d48ba27acdef00ec979125e4463d00e939650749cb2900e79372c9b9711300dfac1f84ce32ad00d578e9c74be1fb00d2ba08a719848700d1615439409d0900cebcf86f71de1500c5fe74bfce806300c27806f61fe7b100bcdd5370e046d300bbc840f1545af500b9a7869a7862a100b68d312a128a5700b2927cb7747d8f00afb321bb5e06dd00aceb0f12e9b5b300ab1cbdec9dbe7f00a87917ec41cf4d00a513fdaec0294500a36e718382df7100a03c1684b1c2a9009c691675eb3a0b009baadefa86fe2d00980e413f8df54f00975a750975a751009548e4c3efac070093efd1a8299b730091f5bc9ba70e41008f67a123d9e879008e2917c494d305008d8be3ab67652f008c5584fb10fe5b0088d180bf54fa1f00869222b98f81d7"), 81)
  __cry_decode_hex_u64_table(mem + 1160, wvalue_bits("0085797be90f1ec3008355acbed87f3b00824a4e16e70fc70080c1219dece355007dc9f373f62c39007d4ecead46f9a30079237d24e8d0350077cf532319bd8b0075a8acc7ed9da5007467acfea2c8fb00732d70ce0f4c090072c62a544986f3007194a155a10dc1006fa54985e33763006e8419d84886b1006d68b531260967006d0b80d1ff25e9006bf7905b84d99f006ae9071335df6d006a379975d5add90069dfbd3c619a430067dc4c0476774700663d8000663d810065ec17671ddc2b00654ac8c1e1233700645c859cd090450063729991496b9b00632591c7d7b8bd006160ff9f0061610060cdb55e28152d005ff40100bfe803005ed79e9e907c7b005d7d4276528895005c6f3501ce2c0d005b2618bed7c42f005a2553d4b010e70059686c1ebbe5750058ae97b47b52cb0058345f64f3f0d7005743d5316d6c0f005692c491c1195d00561e46a27b1f49005538ede508fd010054c807133551cd005345ef2d8a3f1b00523a75c34ad735005102370a7149190050cf1224eea383004fd31942ba771d004fa17007772287004f3ed65e69ddf3004f0de53b4a6c15004e1caec606b677004cd47b46d3e1fd004c78ae484a14e9004c4b191ce874d3004bf0930473189f004aba3c372b7e65004a63604f9e5d91004a383e446bd9bb0049e28fe777c6470048417bf61f0c230047f043a5cbbb6f00474ff269daac2700468b6f637aa0610045f13f1fb150990045a522712c58250045342cff30637b0044c4a2011312890043c5c20f5acdf700437e494d3f89e30043142dd22535310042ab5c7bf69fe700422195cfb1781f0041bbb2318e81ed"), 75)

  # FJ32_BASES[256]
  __nt_decode_hex_u16_table(mem + 1760, wvalue_bits("12d018bc03be17ec03e9059725ac0e7424234e651bad09b40cb700da123402dc07470e8409b0084809a095780bfe0a3d063845c63b770b6e239f0885616411372aa3360807ad0e3e09a6003e216401c111581de8042927741961074c820210b50325027c2d10002208110196192304136d511bde054d0bf017bd1260181e03613b5638530026181149560f9603d004f30cb300e91cdb00f10f1f10eb224c08b9767b067801ce15d100c2283c043004ad0625047804f94bef02b805c53df20a7c1786005025fe1a4b046c0306089a0e544c172a5500b700470193147d07cb07e3145900ae01f7360652150cd41bfc0a2f2a1101d90077202304c00dde05aa0577b2fe026102d1002f25c1109202ff13103ea5034c014d2170077309e4349c012e0a1d15aa37e8060c465d2104308b114f28080fb615a90577a2230488074900db04e60d02353b042e0ce815a117c56977282714f913809807088f067fb77119aa2e6454b90af404b2168401130b2e085b1e77122606a013644a48325b10ba12851c6a00ae021d67e41d640ad9071b015305770a4c029c0123022f138002081ec209f0120a101a0468014601133318009c00ec1b6718cd2d990a4801db11d00607004e0e1b00220ee3008902e17a2509da342a07f121810e0d24350ee709cf1f980387006d30a607c11f8144e5066d057c17da0e4d01481810064219c905d321d1"), 256)

  # CK_N[175] (88 + 87) and CK_P[175] (88 + 87)
  __cry_decode_hex_u64_table(mem + 2272, wvalue_bits("000000000000000100000000000000020000000000000003000000000000000400000000000000050000000000000006000000000000000700000000000000080000000000000009000000000000000a000000000000000c000000000000000d000000000000000f000000000000001200000000000000150000000000000018000000000000001b00000000000000200000000000000025000000000000002a000000000000003100000000000000380000000000000041000000000000004b0000000000000057000000000000006400000000000000730000000000000085000000000000009a00000000000000b200000000000000cd00000000000000ed0000000000000112000000000000013c000000000000016d00000000000001a600000000000001e70000000000000232000000000000028900000000000002ee000000000000036200000000000003e800000000000004830000000000000536000000000000060400000000000006f2000000000000080600000000000009430000000000000ab20000000000000c5a0000000000000e440000000000001079000000000000130600000000000015f7000000000000195e0000000000001d4b00000000000021d400000000000027100000000000002d1c00000000000034170000000000003c27000000000000457700000000000050370000000000005ca20000000000006af80000000000007b870000000000008ea5000000000000a4ba000000000000be39000000000000dbaa000000000000fdaa00000000000124ed000000000001524400000000000186a0000000000001c31600000000000208e80000000000025989000000000002b6a400000000000322290000000000039e510000000000042db2000000000004d34400000000000592760000000000066f410000000000076e3800000000000894a5000000000009e8a600000000000b7146"), 88)
  __cry_decode_hex_u64_table(mem + 2976, wvalue_bits("00000000000d36ac00000000000f42400000000000119ede00000000001459110000000000177f5700000000001b226700000000001f55950000000000242f2e000000000029c8f400000000003040a6000000000037b89d000000000040588500000000004a4e2b000000000055ce7500000000006316780000000000726cbe00000000008422bb00000000009896800000000000b034ac0000000000cb7aae0000000000eaf96100000000010f580a00000000013957d2000000000169d7c90000000001a1d9840000000001e2867900000000022d362500000000028375320000000002e70db100000000035a10950000000003dee0b30000000004783f6d0000000005295b500000000005f5e1000000000006e20eb60000000007f2cacf00000000092dbdcd000000000a997065000000000c3d6e37000000000e226ddb0000000010527f2b0000000012d940b60000000015c41d6f00000000192293f7000000001d0688e5000000002184a5cd0000000026b4c700000000002cb27a4100000000339d9123000000003b9aca000000000044d49321000000004f7bec18000000005bc969fe0000000069fe63f2000000007a664e22000000008d584a8a00000000a338f7b200000000bc7c871c00000000d9a9265900000000fb59c7aa00000001224158f4000000014f2e7a0400000001830fc5fc00000001bef8c68d000000020427ab6200000002540be40000000002b04dbf47000000031ad738f20000000395de23ed0000000423efe77400000004c7ff0d59000000058572e961000000066039acf7000000075cdd471a00000008809b7f7500000009d181cca70000000b568d79850000000d17d0c4270000000f1e9dbbd60000001175b7c18500000014298cb1d0000000174876e8000000001ae30978c50000001f0c68397000000023daad673e00000029675f0a8c0000002e90edd000"), 87)
  __cry_decode_hex_u64_table(mem + 3672, wvalue_bits("0000000000000002000000000000000300000000000000050000000000000007000000000000000b000000000000000d000000000000001100000000000000130000000000000017000000000000001d00000000000000250000000000000029000000000000002f000000000000003d0000000000000049000000000000005900000000000000670000000000000083000000000000009d00000000000000b500000000000000e300000000000001070000000000000139000000000000017b00000000000001c1000000000000021d000000000000027700000000000002ef0000000000000377000000000000042500000000000004eb00000000000005d100000000000006df000000000000082900000000000009a30000000000000b650000000000000d8d0000000000000fef00000000000012d1000000000000163d0000000000001a350000000000001eef00000000000024790000000000002aeb000000000000327b0000000000003b810000000000004601000000000000526100000000000060ad0000000000007195000000000000857b0000000000009cd7000000000000b875000000000000d837000000000000fdeb00000000000129830000000000015d570000000000019919000000000001dfcb0000000000023207000000000002939300000000000303bf000000000003873700000000000421e5000000000004d795000000000005aa8d000000000006a0eb000000000007c1d500000000000912d100000000000a9d6f00000000000c696b00000000000e830d000000000010f77d000000000013d4fd0000000000172b1700000000001b177b00000000001fa2af000000000024f6e300000000002b2b7500000000003268f900000000003ade75000000000044ba7b0000000000503a2b00000000005da9eb00000000006d4b9f00000000007f8d31000000000094d2c30000000000ada4c7"), 88)
  __cry_decode_hex_u64_table(mem + 4376, wvalue_bits("0000000000ca8fa70000000000ec4ba700000000011389f70000000001415753000000000176b4630000000001b4e1390000000001fd4ea5000000000251bf6d0000000002b40e610000000003269c0f0000000003ac0fab00000000044768710000000004fc5dbb0000000005cf195b0000000006c45ed70000000007e214db00000000092ebedb000000000ab1cda1000000000c74a8c9000000000e81456b0000000010e3e1550000000013aa9bd50000000016e5939b000000001aa8287d000000001f083fd700000000241f27ab000000002a0b5c150000000030ef409b0000000038f383f100000000424647d1000000004d1f61790000000059bceba50000000068699ff500000000797a8d77000000008d5378a700000000a4681b7500000000bf3ed6b900000000de73b1570000000102bd473b000000012cedd603000000015dfa52a30000000196ffd1e300000001d94aca810000000226594b4f000000027feba5cf00000002e8080a9700000003610ae4c900000003edae97f3000000049123c54d000000054f174ca1000000062bd70b77000000072c5b090300000008566cf8e900000009b0c5c41d0000000b433239150000000d16bd16790000000f35f491b500000011ad0a8289000000148a2f983d00000017dddaa73f0000001bbb371d3f00000020386f34b7000000256f4ef2eb0000002b7dcce53f0000003286a1c6c70000003ab23329af000000442f520fe10000004f345d4b890000005c0085199d0000006add0626dd0000007c1ef3f03d0000009029159da3000000a76e018f03000000c272b18b9b000000e1d1a79a7b000001063e0b3b0f0000013087d4661700000161a066d5770000019a9ff14ccd000001dccb68a2df000002299c4fe3c100000282c82b9175000002ea4b32d1fd0000036272e7f105000003edeb3c978f0000048fcdef7e2f000005271721e2e7"), 87)

  # PROTH_CAND[24] (3,5,7,11,...,97) and SMALL_PRIMES13[13] (2..41)
  raw_store_u64(mem + 5264, 0, 2)
  __cry_decode_hex_u8_table(mem + 5368, wvalue_bits("0305070b0d1113171d1f25292b2f353b3d4347494f535961"), 24)
  k = 0
  while k < 24
    pv = raw_load_u8(mem + 5368, k)
    raw_store_u64(mem + 5072, k * 8, pv)
    if k < 12
      raw_store_u64(mem + 5264, (k + 1) * 8, pv)
    k += 1

  if raw_atomic_cas_u64(slot, 0, mem) == 0
    raw_free(mem)
    return raw_load_u64(slot, 0)
  mem

-> __nt_mersenne_ws_get(limbs) (i64) i64
  tls = __bi_mersenne_slot(__bi_pool())
  ws = raw_load_u64(tls, 0)
  cap = raw_load_u64(tls, 8)
  if __rt_ult64(cap, limbs) != 0
    if ws != 0
      raw_free(ws)
    ncap = limbs + __rt_lshr64(limbs, 1) + 16
    ws = raw_malloc(ncap * 8)
    raw_store_u64(tls, 0, ws)
    raw_store_u64(tls, 8, ws != 0 ? ncap : 0)
  ws

-> __nt_mersenne_ws_release_thread
  Tungsten.export!("w_rt_mersenne_ws_release_thread", "void")
  pool = raw_load_u64(__bi_tls_slot(0), 0)
  if pool != 0
    __bi_release_mersenne(pool)
  wvalue_from_bits(0)

# ---- BigInt Header & Limb Helpers ----

fn __nt_as_bigint(v) (i64) i64
  Tungsten.alwaysinline!
  v & 0x0000_FFFF_FFFF_FFFE

fn __nt_box_bigint(b) (i64) i64
  Tungsten.alwaysinline!
  -1407374883553280 | b

fn __nt_bigint_mark_shared(b) (i64) i64
  Tungsten.alwaysinline!
  sh = raw_load_u8(b, 1)
  if sh != 255
    raw_store_u8(b, 1, sh + 1)
  0

fn __nt_is_integer_any?(v) (i64) i64
  Tungsten.alwaysinline!
  (__rt_is_int?(v) != 0 || __rt_is_bigint?(v) != 0) ? 1 : 0

# ---- Tiered Deterministic u64 Primality ----

fn __nt_mont_ninv(n) (i64) i64
  Tungsten.alwaysinline!
  inv = (3 * n) ^ 2
  inv = inv * (2 - n * inv)
  inv = inv * (2 - n * inv)
  inv = inv * (2 - n * inv)
  inv * (2 - n * inv)

fn __nt_mont_mul_sub(a, b, n, inv) (i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  x_lo = a * b
  x_hi = mulhi(a ## u64, b ## u64) ## i64
  m = x_lo * inv
  y_hi = mulhi(m ## u64, n ## u64) ## i64
  res = x_hi - y_hi
  if __rt_ult64(x_hi, y_hi) != 0
    return res + n
  res

fn __nt_mont32_ninv(n) (i64) i64
  Tungsten.alwaysinline!
  inv = ((3 * n) ^ 2) & 4294967295
  inv = (inv * (2 - ((n * inv) & 4294967295))) & 4294967295
  inv = (inv * (2 - ((n * inv) & 4294967295))) & 4294967295
  (inv * (2 - ((n * inv) & 4294967295))) & 4294967295

fn __nt_mont32_mul(a, b, n, inv) (i64 i64 i64 i64) i64
  Tungsten.alwaysinline!
  x = a * b
  m = ((x & 4294967295) * inv) & 4294967295
  d = __rt_lshr64(x, 32) - __rt_lshr64(m * n, 32)
  (d < 0 ? (d + n) : d) & 4294967295

-> __nt_prime_powmod_u64(base, exp, m) (i64 i64 i64) i64
  result = __rt_urem64(1, m)
  b = __rt_urem64(base, m)
  e = exp
  while e != 0
    if (e & 1) != 0
      result = __rt_mulmod_u64(result, b, m)
    b = __rt_mulmod_u64(b, b, m)
    e = __rt_lshr64(e, 1)
  result

-> __nt_prime_trial_recip32(n) (i64) i64
  st = __nt_state_get(0)
  divs = st + 192
  recs = st + 512
  i = 0
  while i < 156
    p = raw_load_u16(divs, i * 2)
    if p * p > n
      break
    r0 = raw_load_u64(recs, i * 8)
    r1 = raw_load_u64(recs, (i + 1) * 8)
    r2 = raw_load_u64(recs, (i + 2) * 8)
    r3 = raw_load_u64(recs, (i + 3) * 8)
    if ((n * (r0 & 4294967295)) & 4294967295) <= __rt_lshr64(r0, 32)
      return 0
    if ((n * (r1 & 4294967295)) & 4294967295) <= __rt_lshr64(r1, 32)
      return 0
    if ((n * (r2 & 4294967295)) & 4294967295) <= __rt_lshr64(r2, 32)
      return 0
    if ((n * (r3 & 4294967295)) & 4294967295) <= __rt_lshr64(r3, 32)
      return 0
    i += 4
  1

fn __nt_prime_fj32(n64) (i64) i64
  Tungsten.inline!
  n = n64 & 4294967295
  if ((n * 3247414297) & 4294967295) <= 104755299 || ((n * 799063683) & 4294967295) <= 99882960
    return 0
  if ((n * 1736263375) & 4294967295) <= 91382282 || ((n * 2350076445) & 4294967295) <= 81037118
    return 0
  if ((n * 2693454067) & 4294967295) <= 72796055 || ((n * 3238827797) & 4294967295) <= 70409299
    return 0
  if ((n * 128207979) & 4294967295) <= 64103989 || ((n * 3811027319) & 4294967295) <= 60492497
    return 0
  if ((n * 3353604601) & 4294967295) <= 58835168 || ((n * 1631000239) & 4294967295) <= 54366674
    return 0
  if ((n * 724452315) & 4294967295) <= 51746593 || ((n * 4198451177) & 4294967295) <= 48258059
    return 0
  if ((n * 1594008481) & 4294967295) <= 44278013 || ((n * 2083697005) & 4294967295) <= 42524428
    return 0
  if ((n * 3544390487) & 4294967295) <= 41698711 || ((n * 2368252995) & 4294967295) <= 40139881
    return 0
  st = __nt_state_get(0)
  inv = __nt_mont32_ninv(n)
  base = raw_load_u16(st + 1760, ((n >> 8) & 255) * 2)
  bm = __rt_urem64(base << 32, n)
  if bm == 0
    return 1
  s = ctz((n - 1) ## u64) ## i64
  d = (n - 1) >> s
  xm = bm
  if d > 1
    bm = __nt_mont32_mul(bm, bm, n, inv)
    e = d >> 1
    while e > 1
      if (e & 1) != 0
        xm = __nt_mont32_mul(xm, bm, n, inv)
      bm = __nt_mont32_mul(bm, bm, n, inv)
      e = e >> 1
    xm = __nt_mont32_mul(xm, bm, n, inv)
  one_m = __rt_urem64((0 - n) & 4294967295, n)
  nm1_m = n - one_m
  if xm == one_m || xm == nm1_m
    return 1
  r = 1
  while r < s
    xm = __nt_mont32_mul(xm, xm, n, inv)
    if xm == nm1_m
      return 1
    r += 1
  0

-> __nt_prime_ssmr(n, witness_ptr) (i64 i64) i64
  if __rt_urem64(n, 41) == 0 || __rt_urem64(n, 43) == 0 || __rt_urem64(n, 47) == 0 || __rt_urem64(n, 53) == 0
    return 0
  if __rt_urem64(n, 59) == 0 || __rt_urem64(n, 61) == 0 || __rt_urem64(n, 67) == 0 || __rt_urem64(n, 71) == 0
    return 0
  if __rt_urem64(n, 73) == 0 || __rt_urem64(n, 79) == 0 || __rt_urem64(n, 83) == 0 || __rt_urem64(n, 89) == 0 || __rt_urem64(n, 97) == 0
    return 0
  inv = __nt_mont_ninv(n)
  one_m = __rt_urem64(0 - n, n)
  bkt = (((n & 4294967295) * 811484239) & 4294967295) >> 14
  base = raw_load_u16(witness_ptr, bkt * 2)
  bm = __rt_urem64(base * one_m, n)
  s = ctz((n - 1) ## u64) ## i64
  d = __rt_lshr64(n - 1, s)
  xm = bm
  if __rt_ult64(1, d) != 0
    bm = __nt_mont_mul_sub(bm, bm, n, inv)
    e = __rt_lshr64(d, 1)
    while __rt_ult64(1, e) != 0
      prod = __nt_mont_mul_sub(xm, bm, n, inv)
      bm = __nt_mont_mul_sub(bm, bm, n, inv)
      if (e & 1) != 0
        xm = prod
      e = __rt_lshr64(e, 1)
    xm = __nt_mont_mul_sub(xm, bm, n, inv)
  nm1_m = n - one_m
  if xm == one_m || xm == nm1_m
    return 1
  r = 1
  while r < s
    xm = __nt_mont_mul_sub(xm, xm, n, inv)
    if xm == nm1_m
      return 1
    r += 1
  0

-> __nt_prime_mont_mr(n, bases_ptr, nb) (i64 i64 i64) i64
  if (n & 1) == 0
    return n == 2 ? 1 : 0
  inv = __nt_mont_ninv(n)
  one_m = __rt_urem64(0 - n, n)
  nm1_m = n - one_m
  r2 = 0
  s = ctz((n - 1) ## u64) ## i64
  d = __rt_lshr64(n - 1, s)
  i = 0
  while i < nb
    bi = raw_load_u64(bases_ptr, i * 8)
    bm = 0
    skip = 0
    if bi == 2 && __rt_ult64(2, n) != 0
      bm = __rt_ule64(nm1_m, one_m) != 0 ? (one_m - nm1_m) : (one_m + one_m)
    else
      a = __rt_ult64(bi, n) != 0 ? bi : __rt_urem64(bi, n)
      if a == 0
        skip = 1
      else
        if r2 == 0
          r2 = __rt_ule64(n, 4294967295) != 0 ? __rt_urem64(one_m * one_m, n) : __rt_mulmod_u64(one_m, one_m, n)
        bm = __nt_mont_mul_sub(a, r2, n, inv)
    if skip == 0
      xm = bm
      if __rt_ult64(1, d) != 0
        bm = __nt_mont_mul_sub(bm, bm, n, inv)
        e = __rt_lshr64(d, 1)
        while __rt_ult64(1, e) != 0
          prod = __nt_mont_mul_sub(xm, bm, n, inv)
          bm = __nt_mont_mul_sub(bm, bm, n, inv)
          if (e & 1) != 0
            xm = prod
          e = __rt_lshr64(e, 1)
        xm = __nt_mont_mul_sub(xm, bm, n, inv)
      if xm != one_m && xm != nm1_m
        ok = 0
        r = 1
        while r < s
          xm = __nt_mont_mul_sub(xm, xm, n, inv)
          if xm == nm1_m
            ok = 1
            break
          r += 1
        if ok == 0
          return 0
    i += 1
  1

fn __nt_prime_test_u64_mr(n) (i64) i64
  Tungsten.inline!
  if __rt_ult64(n, 4294967296) != 0
    return __nt_prime_fj32(n)
  if __rt_ult64(n, 140737488355328) != 0
    wit = w_ssmr_witness_ptr()
    if wit != 0
      return __nt_prime_ssmr(n, wit)
  st = __nt_state_get(0)
  if __rt_ult64(n, 1122004669633) != 0
    return __nt_prime_mont_mr(n, st + 64, 4)
  if __rt_ult64(n, 2152302898747) != 0
    return __nt_prime_mont_mr(n, st + 96, 5)
  if __rt_ult64(n, 3474749660383) != 0
    return __nt_prime_mont_mr(n, st + 96, 6)
  __nt_prime_mont_mr(n, st, 7)

fn __nt_prime_test_u64_post_screen(n) (i64) i64
  Tungsten.inline!
  if __rt_ule64(n, 1000000) != 0
    return __nt_prime_trial_recip32(n)
  __nt_prime_test_u64_mr(n)

fn __nt_screen32_from_11(n32) (i64) i64
  Tungsten.alwaysinline!
  if ((n32 * 3123612579) & 4294967295) <= 390451572 || ((n32 * 3303820997) & 4294967295) <= 330382099
    return 0
  if ((n32 * 4042322161) & 4294967295) <= 252645135 || ((n32 * 678152731) & 4294967295) <= 226050910
    return 0
  if ((n32 * 3921491879) & 4294967295) <= 186737708 || ((n32 * 1332920885) & 4294967295) <= 148102320
    return 0
  if ((n32 * 3186588639) & 4294967295) <= 138547332 || ((n32 * 2437684141) & 4294967295) <= 116080197
    return 0
  1

fn __nt_prime_test_u64(n) (i64) i64
  Tungsten.export!("w_rt_prime_test_u64", "i32")
  if (n & 1) == 0
    return n == 2 ? 1 : 0
  if __rt_ult64(n, 64) != 0
    return (__rt_lshr64(2891462833508853932, n) & 1)
  if __rt_lshr64(n, 32) == 0
    n32 = n & 4294967295
    if ((n32 * 2863311531) & 4294967295) <= 1431655765 || ((n32 * 3435973837) & 4294967295) <= 858993459 || ((n32 * 3067833783) & 4294967295) <= 613566756
      return 0
    if __nt_screen32_from_11(n32) == 0
      return 0
    if n32 < 1681
      return 1
    return __nt_prime_test_u64_post_screen(n)
  if __rt_urem64(n, 3) == 0 || __rt_urem64(n, 5) == 0 || __rt_urem64(n, 7) == 0
    return 0
  if __rt_urem64(n, 11) == 0 || __rt_urem64(n, 13) == 0 || __rt_urem64(n, 17) == 0 || __rt_urem64(n, 19) == 0
    return 0
  if __rt_urem64(n, 23) == 0 || __rt_urem64(n, 29) == 0 || __rt_urem64(n, 31) == 0 || __rt_urem64(n, 37) == 0
    return 0
  __nt_prime_test_u64_post_screen(n)

-> __nt_prime_test_u64_12k(n) (i64) i64
  if __rt_ult64(n, 64) != 0
    return (__rt_lshr64(2891462833508853920, n) & 1)
  if __rt_lshr64(n, 32) == 0
    n32 = n & 4294967295
    if ((n32 * 3435973837) & 4294967295) <= 858993459 || ((n32 * 3067833783) & 4294967295) <= 613566756
      return 0
    if __nt_screen32_from_11(n32) == 0
      return 0
    if n32 < 1681
      return 1
    return __nt_prime_test_u64_post_screen(n)
  if __rt_urem64(n, 5) == 0 || __rt_urem64(n, 7) == 0 || __rt_urem64(n, 11) == 0 || __rt_urem64(n, 13) == 0
    return 0
  if __rt_urem64(n, 17) == 0 || __rt_urem64(n, 19) == 0 || __rt_urem64(n, 23) == 0 || __rt_urem64(n, 29) == 0 || __rt_urem64(n, 31) == 0 || __rt_urem64(n, 37) == 0
    return 0
  __nt_prime_test_u64_post_screen(n)

-> __nt_prime_test_u64_30k(n) (i64) i64
  if __rt_ult64(n, 64) != 0
    return (__rt_lshr64(2891462833508853888, n) & 1)
  if __rt_lshr64(n, 32) == 0
    n32 = n & 4294967295
    if ((n32 * 3067833783) & 4294967295) <= 613566756
      return 0
    if __nt_screen32_from_11(n32) == 0
      return 0
    if n32 < 1681
      return 1
    return __nt_prime_test_u64_post_screen(n)
  if __rt_urem64(n, 7) == 0 || __rt_urem64(n, 11) == 0 || __rt_urem64(n, 13) == 0 || __rt_urem64(n, 17) == 0
    return 0
  if __rt_urem64(n, 19) == 0 || __rt_urem64(n, 23) == 0 || __rt_urem64(n, 29) == 0 || __rt_urem64(n, 31) == 0 || __rt_urem64(n, 37) == 0
    return 0
  __nt_prime_test_u64_post_screen(n)

-> __nt_prime_test_i64(n) (i64) i64
  Tungsten.export!("w_prime_test_i64")
  n < 0 ? 0 : __nt_prime_test_u64(n)

-> __nt_prime_test_i64_12k(n) (i64) i64
  Tungsten.export!("w_prime_test_i64_12k")
  n < 0 ? 0 : __nt_prime_test_u64_12k(n)

-> __nt_prime_test_i64_30k(n) (i64) i64
  Tungsten.export!("w_prime_test_i64_30k")
  n < 0 ? 0 : __nt_prime_test_u64_30k(n)

# ---- Overflow-Safe Integer Square Root & Mod-6 / Mod-30 Wheel Sieves ----

-> __nt_isqrt_u64(n) (i64) i64
  if n == 0
    return 0
  bits = 64 - (clz(n ## u64) ## i64)
  r = 1 << ((bits + 1) >> 1)
  k = 0
  while k < 6
    q = __rt_udiv64(n, r)
    r = __rt_lshr64(r + q, 1)
    k += 1
  while __rt_ult64(__rt_udiv64(n, r), r) != 0
    r -= 1
  while __rt_ule64(r + 1, __rt_udiv64(n, r + 1)) != 0
    r += 1
  r

-> __nt_widx6(n) (i64) i64
  2 * __rt_udiv64(n, 6) + (__rt_urem64(n, 6) == 5 ? 1 : 0)

-> __nt_presieve_pattern(dummy) (i64) i64
  pat = raw_malloc(170170)
  if pat == 0
    return 0
  g = 0
  while g < 170170
    v = 6 * (g >> 1) + ((g & 1) != 0 ? 5 : 1)
    m = (v % 5 == 0 || v % 7 == 0 || v % 11 == 0 || v % 13 == 0 || v % 17 == 0) ? 1 : 0
    raw_store_u8(pat, g, m)
    g += 1
  pat

-> __nt_prime_count_chunk(lo, hi, bp, nbp, pat) (i64 i64 i64 i64 i64) i64
  count = 0
  if __rt_ule64(lo, 2) != 0 && __rt_ule64(2, hi) != 0
    count += 1
  if __rt_ule64(lo, 3) != 0 && __rt_ule64(3, hi) != 0
    count += 1
  start = __rt_ule64(lo, 5) != 0 ? 5 : lo
  while __rt_urem64(start, 2) == 0 || __rt_urem64(start, 3) == 0
    start += 1
  if __rt_ult64(hi, start) != 0
    return count

  blocks = 65536
  w = 393216
  seg = raw_malloc(131072)
  ci0 = raw_malloc((nbp + 1) * 8)
  ci1 = raw_malloc((nbp + 1) * 8)
  if seg == 0 || ci0 == 0 || ci1 == 0
    raw_free(seg)
    raw_free(ci0)
    raw_free(ci1)
    return count
  nact = 0
  s = __rt_udiv64(start, 6) * 6
  while __rt_ule64(s, hi) != 0
    hi_p1 = hi + 1
    segend = __rt_ult64(s + w, hi_p1) != 0 ? (s + w) : hi_p1
    nblk = __rt_udiv64(segend - s + 5, 6)
    if nblk > blocks
      nblk = blocks
    lim = 2 * nblk
    off = __rt_urem64(__rt_udiv64(s, 6) * 2, 170170)
    pos = 0
    while pos < lim
      nn = 170170 - off
      if nn > lim - pos
        nn = lim - pos
      raw_memcpy(seg + pos, pat + off, nn)
      pos += nn
      off += nn
      if off == 170170
        off = 0
    if __rt_ult64(s, 18) != 0
      # Unmark 5, 7, 11, 13, 17 in range
      k = 0
      while k < 5
        p5 = k == 0 ? 5 : (k == 1 ? 7 : (k == 2 ? 11 : (k == 3 ? 13 : 17)))
        if __rt_ule64(s, p5) != 0 && __rt_ult64(p5, segend) != 0
          d = p5 - s
          raw_store_u8(seg, (d / 6) * 2 + (d % 6 == 5 ? 1 : 0), 0)
        k += 1
    while nact < nbp
      p = raw_load_u64(bp, nact * 8)
      if __rt_ule64(segend, p * p) != 0
        break
      m0 = p * p
      if __rt_ult64(m0, s) != 0
        c = __rt_udiv64(s + p - 1, p)
        while __rt_urem64(c, 2) == 0 || __rt_urem64(c, 3) == 0
          c += 1
        m0 = p * c
      d0 = m0 - s
      raw_store_u64(ci0, nact * 8, __rt_udiv64(d0, 6) * 2 + (__rt_urem64(d0, 6) == 5 ? 1 : 0))
      m1 = m0 + (__rt_urem64(m0, 6) == __rt_urem64(p, 6) ? (4 * p) : (2 * p))
      d1 = m1 - s
      raw_store_u64(ci1, nact * 8, __rt_udiv64(d1, 6) * 2 + (__rt_urem64(d1, 6) == 5 ? 1 : 0))
      nact += 1
    k = 0
    while k < nact
      step = 2 * raw_load_u64(bp, k * 8)
      idx0 = raw_load_u64(ci0, k * 8)
      while idx0 < lim
        raw_store_u8(seg, idx0, 1)
        idx0 += step
      raw_store_u64(ci0, k * 8, idx0 - lim)
      idx1 = raw_load_u64(ci1, k * 8)
      while idx1 < lim
        raw_store_u8(seg, idx1, 1)
        idx1 += step
      raw_store_u64(ci1, k * 8, idx1 - lim)
      k += 1
    if __rt_ule64(start, s) != 0 && segend == s + w
      idx = 0
      while idx < lim
        if raw_load_u8(seg, idx) == 0
          count += 1
        idx += 1
    else
      b = 0
      while b < nblk
        v1 = s + b * 6 + 1
        v5 = s + b * 6 + 5
        if __rt_ule64(start, v1) != 0 && __rt_ult64(v1, segend) != 0 && raw_load_u8(seg, b * 2) == 0
          count += 1
        if __rt_ule64(start, v5) != 0 && __rt_ult64(v5, segend) != 0 && raw_load_u8(seg, b * 2 + 1) == 0
          count += 1
        b += 1
    s += w
  raw_free(seg)
  raw_free(ci0)
  raw_free(ci1)
  count

# WPrimeCountJob layout (48 bytes): +0 lo, +8 hi, +16 bp, +24 nbp, +32 pat, +40 out
-> __nt_prime_count_worker(arg) (i64) i64
  Tungsten.export!("__nt_prime_count_worker_c")
  out = __nt_prime_count_chunk(raw_load_u64(arg, 0), raw_load_u64(arg, 8), raw_load_u64(arg, 16), raw_load_u64(arg, 24), raw_load_u64(arg, 32))
  raw_store_u64(arg, 40, out)
  0

-> __nt_prime_count_u64_mod6(lo_in, hi) (i64 i64) i64
  Tungsten.export!("w_prime_count_u64_mod6")
  if __rt_ult64(hi, 2) != 0 || __rt_ult64(hi, lo_in) != 0
    return 0
  lo = __rt_ult64(lo_in, 2) != 0 ? 2 : lo_in
  root = __nt_isqrt_u64(hi)
  bn = __nt_widx6(root) + 1
  bs = raw_calloc(bn > 0 ? bn : 1, 1)
  bp = raw_malloc((bn + 1) * 8)
  if bs == 0 || bp == 0
    raw_free(bs)
    raw_free(bp)
    return 0
  nbp = 0
  c = 5
  while __rt_ule64(c, root) != 0
    if raw_load_u8(bs, __nt_widx6(c)) == 0
      raw_store_u64(bp, nbp * 8, c)
      nbp += 1
      j = c * c
      while __rt_ule64(j, root) != 0
        raw_store_u8(bs, __nt_widx6(j), 1)
        j += (__rt_urem64(j, 6) == __rt_urem64(c, 6)) ? (4 * c) : (2 * c)
    c += (__rt_urem64(c, 6) == 1) ? 4 : 2
  raw_free(bs)

  pat = __nt_presieve_pattern(0)
  if pat == 0
    raw_free(bp)
    return 0
  skip = 0
  while skip < nbp && raw_load_u64(bp, skip * 8) <= 17
    skip += 1
  bpm = bp + skip * 8
  nbpm = nbp - skip

  nthreads = 1
  if __rt_ult64(100000000, hi - lo) != 0
    ncpu = __nt_cpu_count_i64_impl(0)
    if ncpu > 1
      nthreads = ncpu > 64 ? 64 : ncpu
  total = 0
  if nthreads <= 1
    total = __nt_prime_count_chunk(lo, hi, bpm, nbpm, pat)
  else
    # 64 tids (512B) + 64 live flags (64B) + 64 * 48B jobs (3072B) = 3648B
    ws = raw_calloc(1, 3712)
    tids = ws
    live = ws + 512
    jobs = ws + 640
    spawned = 0
    csz = (__rt_udiv64(__rt_udiv64(hi - lo, nthreads), 6) + 1) * 6
    fn_addr = __nt_count_worker_fn_addr(0)
    t = 0
    while t < nthreads
      clo = t == 0 ? lo : (lo + t * csz)
      if __rt_ult64(hi, clo) != 0
        break
      chi = t == nthreads - 1 ? hi : (lo + (t + 1) * csz - 1)
      if __rt_ult64(hi, chi) != 0
        chi = hi
      jp = jobs + spawned * 48
      raw_store_u64(jp, 0, clo)
      raw_store_u64(jp, 8, chi)
      raw_store_u64(jp, 16, bpm)
      raw_store_u64(jp, 24, nbpm)
      raw_store_u64(jp, 32, pat)
      raw_store_u64(jp, 40, 0)
      if __rt_pthread_create((tids + spawned * 8) ## i64, 0 ## i64, fn_addr ## i64, jp ## i64) == 0
        raw_store_u8(live, spawned, 1)
      else
        raw_store_u64(jp, 40, __nt_prime_count_chunk(clo, chi, bpm, nbpm, pat))
        raw_store_u8(live, spawned, 0)
      spawned += 1
      t += 1
    t = 0
    while t < spawned
      if raw_load_u8(live, t) != 0
        __rt_pthread_join(raw_load_u64(tids, t * 8) ## i64, 0 ## i64)
      total += raw_load_u64(jobs + t * 48, 40)
      t += 1
    raw_free(ws)
  raw_free(pat)
  raw_free(bp)
  total

# ---- Mod-30 Bit-Packed Segmented Wheel Sieve ----
# WP30Scratch layout (64 bytes):
#   +0: seg (ptr), +8: nxt (u32*), +16: msk (u8*), +24: link (i32*), +32: head (i32*)
#   +40: ring (u32), +44: seg_bytes (u32), +48: nbp (i64)

-> __nt_p30_pattern(dummy) (i64) i64
  st = __nt_state_get(0)
  w30_r = st + 144
  pat = raw_malloc(323323)
  if pat == 0
    return 0
  b = 0
  while b < 323323
    v = 0
    j = 0
    while j < 8
      x = 30 * b + raw_load_u8(w30_r, j)
      if x % 7 == 0 || x % 11 == 0 || x % 13 == 0 || x % 17 == 0 || x % 19 == 0
        v = v | (1 << j)
      j += 1
    raw_store_u8(pat, b, v)
    b += 1
  pat

-> __nt_p30_scratch_free(sc) (i64) i64
  if sc == 0
    return 0
  raw_free(raw_load_u64(sc, 0))
  raw_free(raw_load_u64(sc, 8))
  raw_free(raw_load_u64(sc, 16))
  raw_free(raw_load_u64(sc, 24))
  raw_free(raw_load_u64(sc, 32))
  raw_memset(sc, 0, 40)
  0

-> __nt_p30_scratch_init(sc, nbp, root, seg_bytes) (i64 i64 i64 i64) i64
  e = nbp * 8 + 8
  ring = __rt_udiv64(root, seg_bytes) + 3
  raw_store_u32(sc, 40, ring)
  raw_store_u32(sc, 44, seg_bytes)
  raw_store_u64(sc, 48, nbp)
  seg = raw_malloc(seg_bytes)
  nxt = raw_malloc(e * 4)
  msk = raw_malloc(e)
  link = raw_malloc(e * 4)
  head = raw_malloc(ring * 4)
  raw_store_u64(sc, 0, seg)
  raw_store_u64(sc, 8, nxt)
  raw_store_u64(sc, 16, msk)
  raw_store_u64(sc, 24, link)
  raw_store_u64(sc, 32, head)
  if seg == 0 || nxt == 0 || msk == 0 || link == 0 || head == 0
    __nt_p30_scratch_free(sc)
    return 0
  1

-> __nt_p30_first_byte(p, rj, start) (i64 i64 i64) i64
  q = __rt_udiv64(start + p - 1, p)
  if __rt_ult64(q, p) != 0
    q = p
  t = __rt_ult64(rj, q) != 0 ? __rt_udiv64(q - rj + 29, 30) : 0
  __rt_udiv64(p * (30 * t + rj), 30)

-> __nt_p30_chunk(lo, hi, bp, nbp, pat, sc, want, found_ptr, out_ptr, out_cap, out_n_ptr) (i64 i64 i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  st = __nt_state_get(0)
  w30_r = st + 144
  w30_bit = st + 152
  base_byte = __rt_udiv64(lo, 30)
  end_byte = __rt_udiv64(hi, 30)
  chunk_bytes = end_byte - base_byte
  ring = raw_load_u32(sc, 40)
  seg_bytes = raw_load_u32(sc, 44)
  seg = raw_load_u64(sc, 0)
  nxt = raw_load_u64(sc, 8)
  msk = raw_load_u64(sc, 16)
  link = raw_load_u64(sc, 24)
  head = raw_load_u64(sc, 32)
  count = 0

  raw_memset(head, 255, ring * 4)

  active = 0
  while active < nbp
    p = raw_load_u64(bp, active * 8)
    if __rt_ule64(lo, p * p) != 0
      break
    j = 0
    while j < 8
      rj = raw_load_u8(w30_r, j)
      gb = __nt_p30_first_byte(p, rj, lo)
      if __rt_ult64(gb, end_byte) != 0
        k = active * 8 + j
        off = gb - base_byte
        raw_store_u32(nxt, k * 4, off)
        bit_idx = raw_load_u8(w30_bit, (__rt_urem64(p, 30) * rj) % 30)
        raw_store_u8(msk, k, 1 << bit_idx)
        slot = __rt_urem64(__rt_udiv64(off, seg_bytes), ring)
        raw_store_u32(link, k * 4, raw_load_i32(head, slot * 4))
        raw_store_u32(head, slot * 4, k)
      j += 1
    active += 1

  rp = 0
  cur_off = 0
  while __rt_ult64(cur_off, chunk_bytes) != 0
    nb64 = chunk_bytes - cur_off
    nbytes = __rt_ult64(seg_bytes, nb64) != 0 ? seg_bytes : nb64
    seg_lo_byte = base_byte + cur_off

    off = __rt_urem64(seg_lo_byte, 323323)
    pos = 0
    while pos < nbytes
      nn = 323323 - off
      if nn > nbytes - pos
        nn = nbytes - pos
      raw_memcpy(seg + pos, pat + off, nn)
      pos += nn
      off += nn
      if off == 323323
        off = 0
    if seg_lo_byte == 0
      # Unmark 7(bit 1), 11(bit 2), 13(bit 3), 17(bit 4), 19(bit 5) => clear 0x3E = & 0xC1, then | 1 for candidate 1
      raw_store_u8(seg, 0, (raw_load_u8(seg, 0) & 193) | 1)

    top = (seg_lo_byte + nbytes) * 30
    while active < nbp
      p = raw_load_u64(bp, active * 8)
      if __rt_ule64(top, p * p) != 0
        break
      j = 0
      while j < 8
        rj = raw_load_u8(w30_r, j)
        gb = __nt_p30_first_byte(p, rj, p * p)
        if __rt_ult64(gb, end_byte) != 0
          k = active * 8 + j
          off2 = gb - base_byte
          raw_store_u32(nxt, k * 4, off2)
          bit_idx = raw_load_u8(w30_bit, (__rt_urem64(p, 30) * rj) % 30)
          raw_store_u8(msk, k, 1 << bit_idx)
          slot = __rt_urem64(__rt_udiv64(off2 - cur_off, seg_bytes) + rp, ring)
          raw_store_u32(link, k * 4, raw_load_i32(head, slot * 4))
          raw_store_u32(head, slot * 4, k)
        j += 1
      active += 1

    k = raw_load_i32(head, rp * 4)
    raw_store_u32(head, rp * 4, -1)
    while k >= 0
      nk = raw_load_i32(link, k * 4)
      p = raw_load_u64(bp, (k >> 3) * 8)
      by = raw_load_u32(nxt, k * 4) - cur_off
      m = raw_load_u8(msk, k)
      while by < nbytes
        raw_store_u8(seg, by, raw_load_u8(seg, by) | m)
        by += p
      gb = by + cur_off
      if __rt_ult64(gb, chunk_bytes) != 0
        raw_store_u32(nxt, k * 4, gb)
        slot = __rt_urem64(__rt_udiv64(gb - cur_off, seg_bytes) + rp, ring)
        raw_store_u32(link, k * 4, raw_load_i32(head, slot * 4))
        raw_store_u32(head, slot * 4, k)
      k = nk

    if want == 0 && out_ptr == 0
      words = nbytes >> 3
      zeros = 0
      wi = 0
      while wi < words
        zeros += 64 - (popcount(raw_load_u64(seg, wi * 8) ## u64) ## i64)
        wi += 1
      bi = words << 3
      while bi < nbytes
        zeros += 8 - (popcount(raw_load_u8(seg, bi) ## u64) ## i64)
        bi += 1
      count += zeros
    else
      bi = 0
      while bi < nbytes
        v = raw_load_u8(seg, bi)
        if v != 255
          bb = seg_lo_byte + bi
          j = 0
          while j < 8
            if (v & (1 << j)) == 0
              count += 1
              prime = 30 * bb + raw_load_u8(w30_r, j)
              if out_ptr != 0
                cur_n = raw_load_u64(out_n_ptr, 0)
                if __rt_ult64(cur_n, out_cap) != 0
                  raw_store_u64(out_ptr, cur_n * 8, prime)
                  raw_store_u64(out_n_ptr, 0, cur_n + 1)
              if want != 0 && count == want
                if found_ptr != 0
                  raw_store_u64(found_ptr, 0, prime)
                return count
            j += 1
        bi += 1

    rp += 1
    if rp >= ring
      rp = 0
    cur_off += seg_bytes
  count

-> __nt_p30_base_primes(root, out_n_ptr) (i64 i64) i64
  half = __rt_lshr64(root, 1) + 1
  comp = raw_calloc(half + 2, 1)
  bp = raw_malloc((__rt_lshr64(half, 1) + 64) * 8)
  if comp == 0 || bp == 0
    raw_free(comp)
    raw_free(bp)
    raw_store_u64(out_n_ptr, 0, 0)
    return 0
  i = 1
  p = 3
  while __rt_ule64(p * p, root) != 0
    if raw_load_u8(comp, i) == 0
      j = __rt_lshr64(p * p - 1, 1)
      while __rt_ule64(j, half) != 0
        raw_store_u8(comp, j, 1)
        j += p
    i += 1
    p = 2 * i + 1
  n = 0
  k = 1
  while __rt_ule64(2 * k + 1, root) != 0
    q = 2 * k + 1
    if raw_load_u8(comp, k) == 0 && q >= 23 && (q % 3) != 0 && (q % 5) != 0
      raw_store_u64(bp, n * 8, q)
      n += 1
    k += 1
  raw_free(comp)
  raw_store_u64(out_n_ptr, 0, n)
  bp

-> __nt_p30_threads(dummy) (i64) i64
  ep = getenv(__alg_non_sso_data_ptr(wvalue_bits("TUNGSTEN_PRIME_THREADS")) ## i64) ## i64
  if ep != 0 && raw_load_u8(ep, 0) != 0
    tv = __nt_parse_dec_cstr(ep ## i64)
    if tv > 0
      return tv > 64 ? 64 : tv
  ncpu = __nt_cpu_count_i64_impl(0)
  if ncpu < 2
    return 1
  t = ncpu - 1
  t > 64 ? 64 : t

# WP30Run layout (96 bytes):
#   +0 lo, +8 hi, +16 chunk, +24 nchunks, +32 root, +40 bp, +48 nbp, +56 pat, +64 seg_bytes, +72 next(atomic), +80 counts
-> __nt_p30_worker(run) (i64) i64
  Tungsten.export!("__nt_p30_worker_c")
  sc = raw_calloc(1, 64)
  nbp = raw_load_u64(run, 48)
  root = raw_load_u64(run, 32)
  seg_bytes = raw_load_u64(run, 64)
  if __nt_p30_scratch_init(sc, nbp, root, seg_bytes) == 0
    raw_free(sc)
    return 0
  lo = raw_load_u64(run, 0)
  hi = raw_load_u64(run, 8)
  chunk = raw_load_u64(run, 16)
  nchunks = raw_load_u64(run, 24)
  bp = raw_load_u64(run, 40)
  pat = raw_load_u64(run, 56)
  counts = raw_load_u64(run, 80)
  while true
    c = raw_atomic_fetch_add_u64(run + 72, 1)
    if __rt_ule64(nchunks, c) != 0
      break
    clo = lo + c * chunk
    chi = clo + chunk
    if __rt_ult64(hi, chi) != 0
      chi = hi
    raw_store_u64(counts, c * 8, __nt_p30_chunk(clo, chi, bp, nbp, pat, sc, 0, 0, 0, 0, 0))
  __nt_p30_scratch_free(sc)
  raw_free(sc)
  0

-> __nt_p30_sieve_parallel(lo, hi, root, bp, nbp, pat, counts_out, chunk_out, nchunks_out) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  if __rt_ule64(hi, lo) != 0
    return 0
  nthreads = __nt_p30_threads(0)
  span = hi - lo
  chunk = __rt_udiv64(span, nthreads * 4) + 1
  minchunk = 131072 * 30 * 4
  if __rt_ult64(chunk, minchunk) != 0
    chunk = minchunk
  chunk = __rt_udiv64(chunk, 30) * 30
  if chunk == 0
    chunk = 30
  nchunks = __rt_udiv64(span + chunk - 1, chunk)

  counts = raw_calloc(nchunks + 1, 8)
  if counts == 0
    return 0

  ws = raw_calloc(1, 640)
  run = ws
  tids = ws + 96
  raw_store_u64(run, 0, lo)
  raw_store_u64(run, 8, hi)
  raw_store_u64(run, 16, chunk)
  raw_store_u64(run, 24, nchunks)
  raw_store_u64(run, 32, root)
  raw_store_u64(run, 40, bp)
  raw_store_u64(run, 48, nbp)
  raw_store_u64(run, 56, pat)
  raw_store_u64(run, 64, 131072)
  raw_store_u64(run, 72, 0)
  raw_store_u64(run, 80, counts)

  nth = __rt_ult64(nchunks, nthreads) != 0 ? nchunks : nthreads
  live = 0
  fn_addr = __nt_p30_worker_fn_addr(0)
  t = 1
  while t < nth
    if __rt_pthread_create((tids + live * 8) ## i64, 0 ## i64, fn_addr ## i64, run ## i64) == 0
      live += 1
    t += 1
  __nt_p30_worker(run)
  t = 0
  while t < live
    __rt_pthread_join(raw_load_u64(tids, t * 8) ## i64, 0 ## i64)
    t += 1
  raw_free(ws)

  total = 0
  c = 0
  while __rt_ult64(c, nchunks) != 0
    total += raw_load_u64(counts, c * 8)
    c += 1
  if counts_out != 0
    raw_store_u64(counts_out, 0, counts)
  else
    raw_free(counts)
  if chunk_out != 0
    raw_store_u64(chunk_out, 0, chunk)
  if nchunks_out != 0
    raw_store_u64(nchunks_out, 0, nchunks)
  total

-> __nt_p30_count_u64(lo_in, hi) (i64 i64) i64
  Tungsten.export!("w_p30_count_u64")
  if __rt_ult64(hi, 2) != 0 || __rt_ult64(hi, lo_in) != 0
    return 0
  lo = __rt_ult64(lo_in, 2) != 0 ? 2 : lo_in
  count = 0
  if __rt_ule64(lo, 2) != 0 && __rt_ule64(2, hi) != 0
    count += 1
  if __rt_ule64(lo, 3) != 0 && __rt_ule64(3, hi) != 0
    count += 1
  if __rt_ule64(lo, 5) != 0 && __rt_ule64(5, hi) != 0
    count += 1
  if __rt_ult64(hi, 7) != 0
    return count
  if __rt_ult64(lo, 7) != 0
    lo = 7

  st = __nt_state_get(0)
  w30_bit = st + 152
  alo = __rt_udiv64(lo, 30) * 30
  ahi = (__rt_udiv64(hi, 30) + 1) * 30
  root = __nt_isqrt_u64(hi)
  nbp_slot = raw_calloc(1, 8)
  bp = __nt_p30_base_primes(root, nbp_slot)
  nbp = raw_load_u64(nbp_slot, 0)
  raw_free(nbp_slot)
  pat = __nt_p30_pattern(0)
  if bp == 0 || pat == 0
    raw_free(bp)
    raw_free(pat)
    return count

  count += __nt_p30_sieve_parallel(alo, ahi, root, bp, nbp, pat, 0, 0, 0)
  x = alo
  while __rt_ult64(x, lo) != 0
    if raw_load_u8(w30_bit, __rt_urem64(x, 30)) != 255 && __rt_ult64(1, x) != 0 && __nt_prime_test_u64(x) != 0
      count -= 1
    x += 1
  x = hi + 1
  while __rt_ult64(x, ahi) != 0
    if raw_load_u8(w30_bit, __rt_urem64(x, 30)) != 255 && __nt_prime_test_u64(x) != 0
      count -= 1
    x += 1
  raw_free(bp)
  raw_free(pat)
  count

# ---- Prime Checkpoints, prime_pi, nth_prime, & primes(n) ----

-> __nt_ck_by_rank(want) (i64) i64
  st = __nt_state_get(0)
  ck_n = st + 2272
  best = -1
  i = 0
  while i < 175
    if __rt_ule64(raw_load_u64(ck_n, i * 8), want) != 0
      best = i
    else
      break
    i += 1
  best

-> __nt_ck_by_value(x) (i64) i64
  st = __nt_state_get(0)
  ck_p = st + 3672
  best = -1
  i = 0
  while i < 175
    if __rt_ule64(raw_load_u64(ck_p, i * 8), x) != 0
      best = i
    else
      break
    i += 1
  best

-> __nt_p30_count_above(after, hi) (i64 i64) i64
  if __rt_ule64(hi, after) != 0
    return 0
  st = __nt_state_get(0)
  w30_bit = st + 152
  lo = after + 1
  alo = __rt_udiv64(lo, 30) * 30
  ahi = (__rt_udiv64(hi, 30) + 1) * 30
  root = __nt_isqrt_u64(hi)
  nbp_slot = raw_calloc(1, 8)
  bp = __nt_p30_base_primes(root, nbp_slot)
  nbp = raw_load_u64(nbp_slot, 0)
  raw_free(nbp_slot)
  pat = __nt_p30_pattern(0)
  if bp == 0 || pat == 0
    raw_free(bp)
    raw_free(pat)
    return 0
  count = __nt_p30_sieve_parallel(alo, ahi, root, bp, nbp, pat, 0, 0, 0)
  x = alo
  while __rt_ult64(x, lo) != 0
    if raw_load_u8(w30_bit, __rt_urem64(x, 30)) != 255 && __rt_ult64(1, x) != 0 && __nt_prime_test_u64(x) != 0
      count -= 1
    x += 1
  x = hi + 1
  while __rt_ult64(x, ahi) != 0
    if raw_load_u8(w30_bit, __rt_urem64(x, 30)) != 255 && __nt_prime_test_u64(x) != 0
      count -= 1
    x += 1
  raw_free(bp)
  raw_free(pat)
  count

-> __nt_prime_pi_u64(hi) (i64) i64
  Tungsten.export!("w_prime_pi_u64")
  if __rt_ult64(hi, 2) != 0
    return 0
  idx = __nt_ck_by_value(hi)
  if idx < 0
    return __nt_p30_count_u64(2, hi)
  st = __nt_state_get(0)
  ck_n = raw_load_u64(st + 2272, idx * 8)
  ck_p = raw_load_u64(st + 3672, idx * 8)
  if ck_p == hi
    return ck_n
  ck_n + __nt_p30_count_above(ck_p, hi)

-> __nt_nth_prime_from(n, rank0, prime0) (i64 i64 i64) i64
  if n == 0
    return 0
  st = __nt_state_get(0)
  if __rt_ule64(n, 9) != 0 && rank0 == 0
    return raw_load_u64(st + 3672, (n - 1) * 8)
  if n == rank0
    return prime0

  need = n - rank0
  hi = __nt_dusart_upper_bound(n, 0)
  lo = __rt_udiv64(prime0 != 0 ? prime0 : 6, 30) * 30 + 30
  if __rt_ule64(hi, lo) != 0
    hi = lo + 30

  x = prime0 + 1
  while __rt_ult64(x, lo) != 0
    if __nt_prime_test_u64(x) != 0
      need -= 1
      if need == 0
        return x
    x += 1

  root_hi = hi
  meta = raw_calloc(1, 96)
  while true
    ahi = (__rt_udiv64(root_hi, 30) + 1) * 30
    root = __nt_isqrt_u64(ahi)
    bp = __nt_p30_base_primes(root, meta)
    nbp = raw_load_u64(meta, 0)
    pat = __nt_p30_pattern(0)
    if bp == 0 || pat == 0
      raw_free(bp)
      raw_free(pat)
      raw_free(meta)
      return 0

    raw_store_u64(meta, 8, 0)
    raw_store_u64(meta, 16, 0)
    raw_store_u64(meta, 24, 0)
    total = __nt_p30_sieve_parallel(lo, ahi, root, bp, nbp, pat, meta + 8, meta + 16, meta + 24)
    counts = raw_load_u64(meta, 8)
    chunk = raw_load_u64(meta, 16)
    nchunks = raw_load_u64(meta, 24)
    if __rt_ule64(need, total) != 0
      acc = 0
      c = 0
      while __rt_ult64(c, nchunks) != 0
        ccnt = raw_load_u64(counts, c * 8)
        if __rt_ule64(need, acc + ccnt) != 0
          break
        acc += ccnt
        c += 1
      clo = lo + c * chunk
      chi = clo + chunk
      if __rt_ult64(ahi, chi) != 0
        chi = ahi
      sc = meta + 32
      raw_memset(sc, 0, 64)
      raw_store_u64(meta, 0, 0)
      if __nt_p30_scratch_init(sc, nbp, root, 131072) != 0
        __nt_p30_chunk(clo, chi, bp, nbp, pat, sc, need - acc, meta, 0, 0, 0)
        __nt_p30_scratch_free(sc)
      found = raw_load_u64(meta, 0)
      raw_free(counts)
      raw_free(bp)
      raw_free(pat)
      raw_free(meta)
      return found

    need -= total
    lo = ahi
    root_hi = ahi + __rt_lshr64(ahi, 4) + 1000
    raw_free(counts)
    raw_free(bp)
    raw_free(pat)

-> __nt_nth_prime_u64(n) (i64) i64
  Tungsten.export!("w_nth_prime_u64")
  if n == 0
    return 0
  idx = __nt_ck_by_rank(n)
  if idx < 0
    return __nt_nth_prime_from(n, 0, 0)
  st = __nt_state_get(0)
  ck_n = raw_load_u64(st + 2272, idx * 8)
  ck_p = raw_load_u64(st + 3672, idx * 8)
  if ck_n == n
    return ck_p
  __nt_nth_prime_from(n, ck_n, ck_p)

-> __nt_nth_prime_u64_w(nv) (i64) i64
  Tungsten.export!("w_nth_prime_u64_w")
  p = __nt_nth_prime_u64(__rt_unbox_int(nv))
  (ccall_nobox("w_int", p ## i64) ## i64) + 0

-> __nt_prime_pi_u64_w(hiv) (i64) i64
  Tungsten.export!("w_prime_pi_u64_w")
  cnt = __nt_prime_pi_u64(__rt_unbox_int(hiv))
  (ccall_nobox("w_int", cnt ## i64) ## i64) + 0

# WP30Fill layout (96 bytes):
#   +0 lo, +8 chunk, +16 nchunks, +24 root, +32 cap, +40 bp, +48 nbp, +56 pat, +64 offs, +72 out, +80 next(atomic)
-> __nt_p30_fill_worker(f) (i64) i64
  Tungsten.export!("__nt_p30_fill_worker_c")
  sc = raw_calloc(1, 72)
  nbp = raw_load_u64(f, 48)
  root = raw_load_u64(f, 24)
  if __nt_p30_scratch_init(sc, nbp, root, 131072) == 0
    raw_free(sc)
    return 0
  lo = raw_load_u64(f, 0)
  chunk = raw_load_u64(f, 8)
  nchunks = raw_load_u64(f, 16)
  cap = raw_load_u64(f, 32)
  bp = raw_load_u64(f, 40)
  pat = raw_load_u64(f, 56)
  offs = raw_load_u64(f, 64)
  out = raw_load_u64(f, 72)
  while true
    c = raw_atomic_fetch_add_u64(f + 80, 1)
    if __rt_ule64(nchunks, c) != 0
      break
    off_c = raw_load_u64(offs, c * 8)
    if __rt_ult64(off_c, cap) != 0
      clo = lo + c * chunk
      chi = clo + chunk
      room = cap - off_c
      raw_store_u64(sc, 64, 0)
      __nt_p30_chunk(clo, chi, bp, nbp, pat, sc, 0, 0, out + off_c * 8, room, sc + 64)
  __nt_p30_scratch_free(sc)
  raw_free(sc)
  0

-> __nt_primes_first_fill(n, out) (i64 i64) i64
  if n == 0
    return 0
  if n >= 1
    raw_store_u64(out, 0, 2)
  if n >= 2
    raw_store_u64(out, 8, 3)
  if n >= 3
    raw_store_u64(out, 16, 5)
  if n <= 3
    return n

  need = n - 3
  hi = __nt_dusart_upper_bound(n, 1)
  lo = 0
  meta = raw_calloc(1, 640)
  while true
    ahi = (__rt_udiv64(hi, 30) + 1) * 30
    root = __nt_isqrt_u64(ahi)
    bp = __nt_p30_base_primes(root, meta)
    nbp = raw_load_u64(meta, 0)
    pat = __nt_p30_pattern(0)
    if bp == 0 || pat == 0
      raw_free(bp)
      raw_free(pat)
      raw_free(meta)
      return 3

    raw_store_u64(meta, 8, 0)
    raw_store_u64(meta, 16, 0)
    raw_store_u64(meta, 24, 0)
    total = __nt_p30_sieve_parallel(lo, ahi, root, bp, nbp, pat, meta + 8, meta + 16, meta + 24)
    counts = raw_load_u64(meta, 8)
    chunk = raw_load_u64(meta, 16)
    nchunks = raw_load_u64(meta, 24)
    if __rt_ult64(total, need) != 0
      raw_free(counts)
      raw_free(bp)
      raw_free(pat)
      hi += __rt_lshr64(hi, 3) + 1000
    else
      offs = raw_malloc((nchunks + 1) * 8)
      if offs == 0
        raw_free(counts)
        raw_free(bp)
        raw_free(pat)
        raw_free(meta)
        return 3
      acc = 0
      c = 0
      while __rt_ult64(c, nchunks) != 0
        raw_store_u64(offs, c * 8, acc)
        acc += raw_load_u64(counts, c * 8)
        c += 1
      fill = meta + 32
      tids = meta + 128
      raw_store_u64(fill, 0, lo)
      raw_store_u64(fill, 8, chunk)
      raw_store_u64(fill, 16, nchunks)
      raw_store_u64(fill, 24, root)
      raw_store_u64(fill, 32, need)
      raw_store_u64(fill, 40, bp)
      raw_store_u64(fill, 48, nbp)
      raw_store_u64(fill, 56, pat)
      raw_store_u64(fill, 64, offs)
      raw_store_u64(fill, 72, out + 24)
      raw_store_u64(fill, 80, 0)

      nthreads = __nt_p30_threads(0)
      nth = __rt_ult64(nchunks, nthreads) != 0 ? nchunks : nthreads
      live = 0
      fn_addr = __nt_p30_fill_worker_fn_addr(0)
      t = 1
      while t < nth
        if __rt_pthread_create((tids + live * 8) ## i64, 0 ## i64, fn_addr ## i64, fill ## i64) == 0
          live += 1
        t += 1
      __nt_p30_fill_worker(fill)
      t = 0
      while t < live
        __rt_pthread_join(raw_load_u64(tids, t * 8) ## i64, 0 ## i64)
        t += 1
      raw_free(offs)
      raw_free(counts)
      raw_free(bp)
      raw_free(pat)
      raw_free(meta)
      return n

-> __nt_primes_first_w(nv) (i64) i64
  Tungsten.export!("w_primes_first_w")
  n = __rt_unbox_int(nv)
  if n < 0
    n = 0
  if n > 200000000
    __rt_raise(wvalue_bits("Int.primes: refusing above 200M primes (1.6 GB) — sieve a range instead"))
  arr = (ccall_nobox("w_array_zeros", 66 ## i64, n ## i64) ## i64) + 0
  if n == 0
    return arr
  a = __rt_as_array(arr)
  out = raw_load_u64(a, 16) + raw_load_i32(a, 4) * 8
  __nt_primes_first_fill(n, out)
  arr

-> __nt_prime_count_u64(lo_in, hi) (i64 i64) i64
  Tungsten.export!("w_prime_count_u64")
  if __rt_ult64(hi, 2) != 0 || __rt_ult64(hi, lo_in) != 0
    return 0
  lo = __rt_ult64(lo_in, 2) != 0 ? 2 : lo_in
  if lo == 2
    return __nt_prime_pi_u64(hi)
  ch = __nt_ck_by_value(hi)
  cl = __nt_ck_by_value(lo - 1)
  st = __nt_state_get(0)
  direct = hi - lo
  hi_rem = ch >= 0 ? (hi - raw_load_u64(st + 3672, ch * 8)) : hi
  lo_rem = cl >= 0 ? ((lo - 1) - raw_load_u64(st + 3672, cl * 8)) : lo
  if ch >= 0 && __rt_ult64(hi_rem + lo_rem, direct) != 0
    return __nt_prime_pi_u64(hi) - __nt_prime_pi_u64(lo - 1)
  __nt_p30_count_u64(lo, hi)

# ---- Preflight & Host CPU / Cache Topology Queries ----

-> __nt_preflight_impl(dummy) (i64) i64
  # w_preflight runs in main BEFORE w_slab_init_static, so never touch WString!
  buf = raw_malloc(24)
  if buf == 0
    return 0
  raw_store_u32(buf, 0, 1196315988)   # "TUNG"
  raw_store_u32(buf, 4, 1313166419)   # "STEN"
  raw_store_u32(buf, 8, 1163022431)   # "_PRE"
  raw_store_u32(buf, 12, 1195985990)  # "FLIG"
  raw_store_u32(buf, 16, 21576)       # "HT\0\0"
  raw_store_u32(buf, 20, 0)
  e = (getenv(buf ## i64) ## i64)
  raw_free(buf)
  if e != 0 && raw_load_u8(e, 0) != 0
    __c_exit(0)
  w_mem_guard_init()
  w_memory_watch_start()
  0

-> __nt_preflight
  Tungsten.export!("w_preflight", "void")
  wvalue_from_bits(__nt_preflight_impl(0))

-> __nt_cpu_count_wv_impl(dummy) (i64) i64
  (ccall_nobox("w_cpu_count") ## i64) + 0

-> __nt_cpu_count_i64_impl(dummy) (i64) i64
  __rt_unbox_int(__nt_cpu_count_wv_impl(dummy))

-> __nt_cpu_count_wv
  Tungsten.export!("__w_cpu_count")
  wvalue_from_bits(__nt_cpu_count_wv_impl(0))

-> __nt_cpu_count_i64
  Tungsten.export!("w_cpu_count_i64")
  wvalue_from_bits(__nt_cpu_count_i64_impl(0))

on macos
  -> __nt_sysctl_i64(name_wv) (i64) i64
    sc = raw_calloc(1, 16)
    raw_store_u64(sc, 8, 8)
    rc = __rt_sysctlbyname(__alg_non_sso_data_ptr(name_wv) ## i64, sc ## i64, (sc + 8) ## i64, 0 ## i64, 0 ## i64)
    v = raw_load_u64(sc, 0)
    raw_free(sc)
    (rc == 0 && v > 0) ? v : 0

  -> __nt_l1d_plat(dummy) (i64) i64
    v = __nt_sysctl_i64(wvalue_bits("hw.perflevel0.l1dcachesize"))
    if v > 0
      return v
    v2 = __nt_sysctl_i64(wvalue_bits("hw.l1dcachesize"))
    v2 > 0 ? v2 : 0

  -> __nt_l2_plat(dummy) (i64) i64
    v = __nt_sysctl_i64(wvalue_bits("hw.perflevel0.l2cachesize"))
    if v > 0
      return v
    v2 = __nt_sysctl_i64(wvalue_bits("hw.l2cachesize"))
    v2 > 0 ? v2 : 0

  -> __nt_cpus_per_l2_plat(dummy) (i64) i64
    v = __nt_sysctl_i64(wvalue_bits("hw.perflevel0.cpusperl2"))
    if v > 0
      return v
    sc = raw_calloc(1, 80)
    raw_store_u64(sc, 64, 64)
    rc = __rt_sysctlbyname(__alg_non_sso_data_ptr(wvalue_bits("hw.cacheconfig")) ## i64, sc ## i64, (sc + 64) ## i64, 0 ## i64, 0 ## i64)
    c2 = raw_load_u64(sc, 16)
    raw_free(sc)
    (rc == 0 && c2 > 0) ? c2 : 0

on linux
  -> __nt_l1d_plat(dummy) (i64) i64
    0
  -> __nt_l2_plat(dummy) (i64) i64
    0
  -> __nt_cpus_per_l2_plat(dummy) (i64) i64
    0

-> __nt_l1d_cache_bytes_i64_impl(dummy) (i64) i64
  v = __nt_l1d_plat(dummy)
  v > 0 ? v : 131072

-> __nt_l1d_cache_bytes_i64
  Tungsten.export!("w_l1d_cache_bytes_i64")
  wvalue_from_bits(__nt_l1d_cache_bytes_i64_impl(0))

-> __nt_l1d_cache_bytes_wv
  Tungsten.export!("__w_l1d_cache_bytes")
  wvalue_from_bits(__rt_box_int(__nt_l1d_cache_bytes_i64_impl(0)))

-> __nt_l2_cache_bytes_i64_impl(dummy) (i64) i64
  v = __nt_l2_plat(dummy)
  v > 0 ? v : 4194304

-> __nt_l2_cache_bytes_i64
  Tungsten.export!("w_l2_cache_bytes_i64")
  wvalue_from_bits(__nt_l2_cache_bytes_i64_impl(0))

-> __nt_l2_cache_bytes_wv
  Tungsten.export!("__w_l2_cache_bytes")
  wvalue_from_bits(__rt_box_int(__nt_l2_cache_bytes_i64_impl(0)))

-> __nt_cpus_per_l2_i64_impl(dummy) (i64) i64
  v = __nt_cpus_per_l2_plat(dummy)
  v > 0 ? v : 1

-> __nt_cpus_per_l2_i64
  Tungsten.export!("w_cpus_per_l2_i64")
  wvalue_from_bits(__nt_cpus_per_l2_i64_impl(0))

-> __nt_cpus_per_l2_wv
  Tungsten.export!("__w_cpus_per_l2")
  wvalue_from_bits(__rt_box_int(__nt_cpus_per_l2_i64_impl(0)))

-> __nt_host_cache_bytes_extern(name_wv) (i64) i64
  Tungsten.export!("w_host_cache_bytes_extern")
  if __rt_is_stringy?(name_wv) == 0
    return 0
  sc = raw_calloc(1, 32)
  __rt_str_data_into(name_wv, sc, sc + 8, sc + 16)
  ptr = raw_load_u64(sc, 8)
  len = raw_load_u64(sc, 16)
  res = 0
  if len == 15 && raw_memcmp(ptr, __alg_non_sso_data_ptr(wvalue_bits("l1d_cache_bytes")), 15) == 0
    res = __nt_l1d_plat(0)
  elsif len == 14 && raw_memcmp(ptr, __alg_non_sso_data_ptr(wvalue_bits("l2_cache_bytes")), 14) == 0
    res = __nt_l2_plat(0)
  elsif len == 11 && raw_memcmp(ptr, __alg_non_sso_data_ptr(wvalue_bits("cpus_per_l2")), 11) == 0
    res = __nt_cpus_per_l2_plat(0)
  raw_free(sc)
  res

# ---- Subquadratic / Cyclic Modular Arithmetic (w_mullo_n, w_mulmod_bnm1) ----

-> __nt_limbs_zero?(a, n) (i64 i64) i64
  i = 0
  while i < n
    if raw_load_u64(a, i * 8) != 0
      return 0
    i += 1
  1

-> __nt_limbs_all_ones?(a, n) (i64 i64) i64
  i = 0
  while i < n
    if raw_load_u64(a, i * 8) != -1
      return 0
    i += 1
  1

-> __nt_bnm1_canonicalize(a, n) (i64 i64) i64
  if __nt_limbs_all_ones?(a, n) != 0
    raw_memset(a, 0, n * 8)
  0

-> __nt_bnm1_end_around(a, n, carry_in) (i64 i64 i64) i64
  carry = carry_in
  while carry != 0
    i = 0
    while i < n && carry != 0
      old = raw_load_u64(a, i * 8)
      nv = old + 1
      raw_store_u64(a, i * 8, nv)
      carry = nv == 0 ? 1 : 0
      i += 1
  __nt_bnm1_canonicalize(a, n)

-> __nt_bnm1_add(out, a, b, n) (i64 i64 i64 i64) i64
  carry = ccall_nobox("w_rt_bn_add_n", out ## i64, a ## i64, b ## i64, n ## i64) ## i64
  __nt_bnm1_end_around(out, n, carry)

-> __nt_bnm1_sub_one(a, n) (i64 i64) i64
  if __nt_limbs_zero?(a, n) != 0
    raw_memset(a, 255, n * 8)
    raw_store_u64(a, 0, raw_load_u64(a, 0) - 1)
    return 0
  i = 0
  while i < n
    old = raw_load_u64(a, i * 8)
    raw_store_u64(a, i * 8, old - 1)
    if old != 0
      break
    i += 1
  0

-> __nt_bnp1_diff(out, a0, a1, n) (i64 i64 i64 i64) i64
  borrow = ccall_nobox("w_rt_bn_sub_n", out ## i64, a0 ## i64, a1 ## i64, n ## i64) ## i64
  raw_store_u64(out, n * 8, 0)
  if borrow != 0
    carry = 1
    i = 0
    while i < n && carry != 0
      old = raw_load_u64(out, i * 8)
      nv = old + 1
      raw_store_u64(out, i * 8, nv)
      carry = nv == 0 ? 1 : 0
      i += 1
    raw_store_u64(out, n * 8, carry)
  0

-> __nt_bnp1_neg(out, out_top_ptr, a, n) (i64 i64 i64 i64) i64
  if __nt_limbs_zero?(a, n) != 0
    raw_memset(out, 0, n * 8)
    raw_store_u64(out_top_ptr, 0, 0)
    return 0
  carry = 2
  i = 0
  while i < n
    inv = raw_load_u64(a, i * 8) ^ -1
    sum = inv + carry
    raw_store_u64(out, i * 8, sum)
    carry = __rt_ult64(sum, inv)
    i += 1
  raw_store_u64(out_top_ptr, 0, carry)
  0

-> __nt_mulmod_bnp1(out, out_top_ptr, a, atop, b, btop, n, product) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  if atop != 0
    if btop != 0
      raw_memset(out, 0, n * 8)
      raw_store_u64(out, 0, 1)
      raw_store_u64(out_top_ptr, 0, 0)
    else
      __nt_bnp1_neg(out, out_top_ptr, b, n)
    return 0
  if btop != 0
    __nt_bnp1_neg(out, out_top_ptr, a, n)
    return 0
  ccall_nobox("w_rt_bigint_mul_dispatch", product ## i64, a ## i64, n ## i64, b ## i64, n ## i64)
  borrow = ccall_nobox("w_rt_bn_sub_n", out ## i64, product ## i64, (product + n * 8) ## i64, n ## i64) ## i64
  raw_store_u64(out_top_ptr, 0, 0)
  if borrow != 0
    carry = 1
    i = 0
    while i < n && carry != 0
      old = raw_load_u64(out, i * 8)
      nv = old + 1
      raw_store_u64(out, i * 8, nv)
      carry = nv == 0 ? 1 : 0
      i += 1
    raw_store_u64(out_top_ptr, 0, carry)
  0

-> __nt_mulmod_bnm1(out, a, b, n, scratch) (i64 i64 i64 i64 i64) i64
  Tungsten.export!("w_rt_mulmod_bnm1", "void(ptr,ptr,ptr,i32,ptr)")
  if n <= 8 || (n & 1) != 0
    ccall_nobox("w_rt_bigint_mul_dispatch", scratch ## i64, a ## i64, n ## i64, b ## i64, n ## i64)
    carry = ccall_nobox("w_rt_bn_add_n", out ## i64, scratch ## i64, (scratch + n * 8) ## i64, n ## i64) ## i64
    __nt_bnm1_end_around(out, n, carry)
    return 0

  h = n >> 1
  ap = scratch
  bp = ap + (h + 1) * 8
  product = bp + (h + 1) * 8
  child = product + n * 8

  __nt_bnm1_add(ap, a, a + h * 8, h)
  __nt_bnm1_add(bp, b, b + h * 8, h)
  __nt_mulmod_bnm1(out, ap, bp, h, child)

  __nt_bnp1_diff(ap, a, a + h * 8, h)
  __nt_bnp1_diff(bp, b, b + h * 8, h)
  # Store xp_top into bp + h * 8 temporarily after reading btop
  btop = raw_load_u64(bp, h * 8)
  atop = raw_load_u64(ap, h * 8)
  __nt_mulmod_bnp1(ap, ap + h * 8, ap, atop, bp, btop, h, product)
  xp_top = raw_load_u64(ap, h * 8)

  raw_memcpy(bp, ap, h * 8)
  __nt_bnm1_end_around(bp, h, xp_top)
  __nt_bnm1_add(bp, out, bp, h)
  lowbit = raw_load_u64(bp, 0) & 1
  i = 0
  while i < h - 1
    raw_store_u64(bp, i * 8, __rt_lshr64(raw_load_u64(bp, i * 8), 1) | (raw_load_u64(bp, (i + 1) * 8) << 63))
    i += 1
  raw_store_u64(bp, (h - 1) * 8, __rt_lshr64(raw_load_u64(bp, (h - 1) * 8), 1) | (lowbit << 63))

  negative = (xp_top != 0 || __rt_sext32(ccall_nobox("w_rt_bn_cmp_n", bp ## i64, ap ## i64, h ## i64) ## i64) < 0) ? 1 : 0
  raw_memcpy(out, bp, h * 8)
  ccall_nobox("w_rt_bn_sub_n", (out + h * 8) ## i64, bp ## i64, ap ## i64, h ## i64)
  if negative != 0
    decs = (xp_top != 0 && __nt_limbs_zero?(bp, h) != 0) ? 2 : 1
    while decs > 0
      decs -= 1
      j = 0
      while j < n
        old = raw_load_u64(out, j * 8)
        raw_store_u64(out, j * 8, old - 1)
        if old != 0
          break
        j += 1
  __nt_bnm1_canonicalize(out, n)
  0

-> __nt_mullo_base(out, a, b, n) (i64 i64 i64 i64) i64
  if n == 1
    raw_store_u64(out, 0, raw_load_u64(a, 0) * raw_load_u64(b, 0))
    return 0
  ccall_nobox("w_rt_bn_mul_1", out ## i64, b ## i64, n ## i64, raw_load_u64(a, 0) ## i64)
  i = 1
  while i < n
    ccall_nobox("w_rt_bn_addmul_1", (out + i * 8) ## i64, b ## i64, (n - i) ## i64, raw_load_u64(a, i * 8) ## i64)
    i += 1
  0

-> __nt_mullo_n(out, a, b, n, scratch) (i64 i64 i64 i64 i64) i64
  if n <= 32 || (n & 1) != 0
    return __nt_mullo_base(out, a, b, n)
  h = n >> 1
  ccall_nobox("w_rt_bigint_mul_dispatch", out ## i64, a ## i64, h ## i64, b ## i64, h ## i64)
  cross = scratch
  __nt_mullo_n(cross, a + h * 8, b, h, scratch + h * 8)
  ccall_nobox("w_rt_bn_addto", (out + h * 8) ## i64, h ## i64, cross ## i64, h ## i64)
  __nt_mullo_n(cross, a, b + h * 8, h, scratch + h * 8)
  ccall_nobox("w_rt_bn_addto", (out + h * 8) ## i64, h ## i64, cross ## i64, h ## i64)
  0

-> __nt_mont_ninv_k(mip, n_ptr, k, np0, tmp) (i64 i64 i64 i64 i64) i64
  t1 = tmp
  t2 = tmp + k * 8
  sc = tmp + 2 * k * 8
  raw_store_u64(mip, 0, np0)
  cur = 1
  while cur < k
    nxt = 2 * cur <= k ? (2 * cur) : k
    raw_memset(mip + cur * 8, 0, (nxt - cur) * 8)
    __nt_mullo_n(t1, n_ptr, mip, nxt, sc)
    c = 2
    j = 0
    while j < nxt && c != 0
      old = raw_load_u64(t1, j * 8)
      nv = old + c
      raw_store_u64(t1, j * 8, nv)
      c = __rt_ult64(nv, old)
      j += 1
    __nt_mullo_n(t2, mip, t1, nxt, sc)
    raw_memcpy(mip, t2, nxt * 8)
    cur = nxt
  0

# ---- BigInt Magnitude, Montgomery (CIOS + SOS + Mullo), & Barrett ModCtx ----

-> __nt_integer_limbs(v, sc16, out_len_ptr) (i64 i64 i64) i64
  p = ccall_nobox("w_rt_integer_limbs", v ## i64, sc16 ## i64, (sc16 + 8) ## i64) ## i64
  raw_store_u64(out_len_ptr, 0, raw_load_i32(sc16, 8))
  p

-> __nt_prime_cmp_mag(a, alen_in, b, blen_in) (i64 i64 i64 i64) i64
  alen = alen_in
  blen = blen_in
  while alen > 0 && raw_load_u64(a, (alen - 1) * 8) == 0
    alen -= 1
  while blen > 0 && raw_load_u64(b, (blen - 1) * 8) == 0
    blen -= 1
  if alen != blen
    return alen < blen ? -1 : 1
  i = alen - 1
  while i >= 0
    ai = raw_load_u64(a, i * 8)
    bi = raw_load_u64(b, i * 8)
    if ai != bi
      return __rt_ult64(ai, bi) != 0 ? -1 : 1
    i -= 1
  0

-> __nt_prime_sub_mag_inplace(a, alen_in, b, blen) (i64 i64 i64 i64) i64
  alen = alen_in
  borrow = 0
  i = 0
  while i < blen
    av = i < alen ? raw_load_u64(a, i * 8) : 0
    bv = raw_load_u64(b, i * 8)
    t = av - bv
    b1 = __rt_ult64(av, bv)
    d = t - borrow
    b2 = __rt_ult64(t, borrow)
    raw_store_u64(a, i * 8, d)
    borrow = b1 | b2
    i += 1
  i = blen
  while borrow != 0 && i < alen
    av = raw_load_u64(a, i * 8)
    raw_store_u64(a, i * 8, av - borrow)
    borrow = __rt_ult64(av, borrow)
    i += 1
  while alen > 0 && raw_load_u64(a, (alen - 1) * 8) == 0
    alen -= 1
  alen

-> __nt_prime_add_mag(out, a, alen, b, blen) (i64 i64 i64 i64 i64) i64
  m = alen > blen ? alen : blen
  carry = 0
  i = 0
  while i < m
    av = i < alen ? raw_load_u64(a, i * 8) : 0
    bv = i < blen ? raw_load_u64(b, i * 8) : 0
    s1 = av + bv
    c1 = __rt_ult64(s1, av)
    s2 = s1 + carry
    c2 = __rt_ult64(s2, s1)
    raw_store_u64(out, i * 8, s2)
    carry = c1 + c2
    i += 1
  if carry != 0
    raw_store_u64(out, m * 8, carry)
    m += 1
  while m > 0 && raw_load_u64(out, (m - 1) * 8) == 0
    m -= 1
  m

-> __nt_mod_add_limbs(dest, a, al, b, bl, n, nl) (i64 i64 i64 i64 i64 i64 i64) i64
  dl = __nt_prime_add_mag(dest, a, al, b, bl)
  if __nt_prime_cmp_mag(dest, dl, n, nl) >= 0
    dl = __nt_prime_sub_mag_inplace(dest, dl, n, nl)
  dl

-> __nt_mod_sub_limbs(dest, a, al, b, bl, n, nl) (i64 i64 i64 i64 i64 i64 i64) i64
  if __nt_prime_cmp_mag(a, al, b, bl) >= 0
    if dest != a && al > 0
      raw_memcpy(dest, a, al * 8)
    return __nt_prime_sub_mag_inplace(dest, al, b, bl)
  dl = __nt_prime_add_mag(dest, a, al, n, nl)
  __nt_prime_sub_mag_inplace(dest, dl, b, bl)

-> __nt_mod_half_limbs(dest, a, al, n, nl) (i64 i64 i64 i64 i64) i64
  dl = 0
  if al > 0 && (raw_load_u64(a, 0) & 1) != 0
    dl = __nt_prime_add_mag(dest, a, al, n, nl)
  else
    if dest != a && al > 0
      raw_memcpy(dest, a, al * 8)
    dl = al
  i = 0
  while i < dl - 1
    raw_store_u64(dest, i * 8, __rt_lshr64(raw_load_u64(dest, i * 8), 1) | (raw_load_u64(dest, (i + 1) * 8) << 63))
    i += 1
  if dl > 0
    top = __rt_lshr64(raw_load_u64(dest, (dl - 1) * 8), 1)
    raw_store_u64(dest, (dl - 1) * 8, top)
    if top == 0
      dl -= 1
  dl

# Montgomery CIOS: out[0..k) = a*b*R^-1 mod n (k <= 128)
-> __nt_mont_cios_mul(out, a, alen, b, blen, n, k, nprime) (i64 i64 i64 i64 i64 i64 i64 i64) i64
  sc = raw_calloc(1, (2 * k + 4) * 8)
  t = sc
  bp = sc + (k + 3) * 8
  j = 0
  while j < k
    raw_store_u64(bp, j * 8, j < blen ? raw_load_u64(b, j * 8) : 0)
    j += 1
  i = 0
  while i < k
    ai = i < alen ? raw_load_u64(a, i * 8) : 0
    c = 0
    j = 0
    while j < k
      bj = raw_load_u64(bp, j * 8)
      lo = ai * bj
      hi = mulhi(ai ## u64, bj ## u64) ## i64
      tj = raw_load_u64(t, j * 8)
      s1 = lo + tj
      c1 = __rt_ult64(s1, lo)
      s2 = s1 + c
      c2 = __rt_ult64(s2, s1)
      raw_store_u64(t, j * 8, s2)
      c = hi + c1 + c2
      j += 1
    tk = raw_load_u64(t, k * 8)
    sk = tk + c
    ck = __rt_ult64(sk, tk)
    raw_store_u64(t, k * 8, sk)
    raw_store_u64(t, (k + 1) * 8, raw_load_u64(t, (k + 1) * 8) + ck)

    t0 = raw_load_u64(t, 0)
    m = t0 * nprime
    n0 = raw_load_u64(n, 0)
    lo0 = m * n0
    hi0 = mulhi(m ## u64, n0 ## u64) ## i64
    s0 = lo0 + t0
    c = hi0 + __rt_ult64(s0, lo0)
    j = 1
    while j < k
      nj = raw_load_u64(n, j * 8)
      lo = m * nj
      hi = mulhi(m ## u64, nj ## u64) ## i64
      tj = raw_load_u64(t, j * 8)
      s1 = lo + tj
      c1 = __rt_ult64(s1, lo)
      s2 = s1 + c
      c2 = __rt_ult64(s2, s1)
      raw_store_u64(t, (j - 1) * 8, s2)
      c = hi + c1 + c2
      j += 1
    tk2 = raw_load_u64(t, k * 8)
    sk2 = tk2 + c
    ck2 = __rt_ult64(sk2, tk2)
    raw_store_u64(t, (k - 1) * 8, sk2)
    raw_store_u64(t, k * 8, raw_load_u64(t, (k + 1) * 8) + ck2)
    raw_store_u64(t, (k + 1) * 8, 0)
    i += 1

  ge = raw_load_u64(t, k * 8) != 0 ? 1 : 0
  if ge == 0
    ge = __nt_prime_cmp_mag(t, k, n, k) >= 0 ? 1 : 0
  if ge != 0
    ccall_nobox("w_rt_bn_sub_n", out ## i64, t ## i64, n ## i64, k ## i64)
  else
    raw_memcpy(out, t, k * 8)
  raw_free(sc)
  0

-> __nt_mont_sos_redc(out, t_buf, n, k, nprime) (i64 i64 i64 i64 i64) i64
  i = 0
  while i < k
    m = raw_load_u64(t_buf, i * 8) * nprime
    c = ccall_nobox("w_rt_bn_addmul_1", (t_buf + i * 8) ## i64, n ## i64, k ## i64, m ## i64) ## i64
    p = i + k
    while c != 0
      old = raw_load_u64(t_buf, p * 8)
      nv = old + c
      raw_store_u64(t_buf, p * 8, nv)
      c = __rt_ult64(nv, old)
      p += 1
    i += 1
  ge = raw_load_u64(t_buf, 2 * k * 8) != 0 ? 1 : 0
  if ge == 0
    ge = __nt_prime_cmp_mag(t_buf + k * 8, k, n, k) >= 0 ? 1 : 0
  if ge != 0
    ccall_nobox("w_rt_bn_sub_n", out ## i64, (t_buf + k * 8) ## i64, n ## i64, k ## i64)
  else
    raw_memcpy(out, t_buf + k * 8, k * 8)
  0

-> __nt_mont_sos_mul(out, a, alen, b, blen, n, k, nprime, t_buf) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  raw_memset(t_buf, 0, (2 * k + 2) * 8)
  at = alen
  bt = blen
  while at > 0 && raw_load_u64(a, (at - 1) * 8) == 0
    at -= 1
  while bt > 0 && raw_load_u64(b, (bt - 1) * 8) == 0
    bt -= 1
  if at > 0 && bt > 0
    ccall_nobox("w_rt_bigint_mul_dispatch", t_buf ## i64, a ## i64, at ## i64, b ## i64, bt ## i64)
  __nt_mont_sos_redc(out, t_buf, n, k, nprime)

-> __nt_mont_sos_sqr(out, a, alen, n, k, nprime, t_buf) (i64 i64 i64 i64 i64 i64 i64) i64
  raw_memset(t_buf, 0, (2 * k + 2) * 8)
  at = alen
  while at > 0 && raw_load_u64(a, (at - 1) * 8) == 0
    at -= 1
  if at > 0
    ccall_nobox("w_rt_bigint_sqr_dispatch", t_buf ## i64, a ## i64, at ## i64)
  __nt_mont_sos_redc(out, t_buf, n, k, nprime)

-> __nt_powm_redc_mullo(out, t_buf, n, k, mip, scratch) (i64 i64 i64 i64 i64 i64) i64
  m = scratch
  work = scratch + k * 8
  __nt_mullo_n(m, t_buf, mip, k, work)
  cy = 0
  if (k & 1) == 0
    uhi = scratch + k * 8
    cyclic_sc = scratch + 2 * k * 8
    __nt_mulmod_bnm1(uhi, m, n, k, cyclic_sc)
    low_carry = __nt_limbs_zero?(t_buf, k) == 0 ? 1 : 0
    __nt_bnm1_add(uhi, uhi, t_buf, k)
    if low_carry != 0
      __nt_bnm1_sub_one(uhi, k)
    cy = ccall_nobox("w_rt_bn_add_n", out ## i64, (t_buf + k * 8) ## i64, uhi ## i64, k ## i64) ## i64
    add = low_carry
    j = 0
    while add != 0 && j < k
      old = raw_load_u64(out, j * 8)
      nv = old + add
      raw_store_u64(out, j * 8, nv)
      add = __rt_ult64(nv, old)
      j += 1
    cy += add
  else
    u = scratch + k * 8
    ccall_nobox("w_rt_bigint_mul_dispatch", u ## i64, m ## i64, k ## i64, n ## i64, k ## i64)
    c = __nt_limbs_zero?(t_buf, k) == 0 ? 1 : 0
    cy = ccall_nobox("w_rt_bn_add_n", out ## i64, (t_buf + k * 8) ## i64, (u + k * 8) ## i64, k ## i64) ## i64
    j = 0
    while c != 0 && j < k
      nv = raw_load_u64(out, j * 8) + 1
      raw_store_u64(out, j * 8, nv)
      c = nv == 0 ? 1 : 0
      j += 1
    cy += c
  ge = cy != 0 ? 1 : 0
  if ge == 0
    ge = __nt_prime_cmp_mag(out, k, n, k) >= 0 ? 1 : 0
  if ge != 0
    ccall_nobox("w_rt_bn_sub_n", out ## i64, out ## i64, n ## i64, k ## i64)
  0

# WPrimeModCtx layout (160 bytes):
#   +0:   modulus (WValue)
#   +8:   mu (WValue)
#   +16:  bkp1 (WValue)
#   +24:  limbs (i64)
#   +32:  work (ptr)
#   +40:  work_cap (i64)
#   +48..+64: slot[0..2] (WBigint*)
#   +72..+88: slotv[0..2] (WValue)
#   +96:  sloti (i64)
#   +104: mont (i64)
#   +112: nprime (u64)
#   +120: r2b (WBigint*), +128: r2v (WValue)
#   +136: onemb (WBigint*), +144: onemv (WValue)
#   +152: nm1mb (WBigint*)

-> __nt_modctx_init(ctx, modulus, mont_cap, powm_only) (i64 i64 i64 i64) i64
  raw_memset(ctx, 0, 160)
  # A small modulus has its limb in the first word of the scratch block, so the
  # quotient and the remainder of the division below get words of their own.
  sc = raw_calloc(1, 48)
  mlimbs = __nt_integer_limbs(modulus, sc, sc + 16)
  mlen = raw_load_u64(sc, 16)
  if mlen <= 0
    ccall_nobox("w_rt_die", __alg_non_sso_data_ptr(wvalue_bits("invalid modulus")) ## i64)
  raw_store_u64(ctx, 0, modulus)
  raw_store_u64(ctx, 24, mlen)

  mont = (mont_cap > 0 && (mlen == 1 || (mlen >= 3 && mlen <= mont_cap)) && (powm_only != 0 || mlen <= 128)) ? 1 : 0
  skip_constants = (powm_only != 0 && mont != 0) ? 1 : 0
  raw_store_u64(ctx, 104, mont)

  if skip_constants == 0
    bkp1 = ccall_nobox("w_rt_bigint_alloc", (mlen + 2) ## i64) ## i64
    raw_store_u64(bkp1 + 16, (mlen + 1) * 8, 1)
    raw_store_u32(bkp1, 4, mlen + 2)
    raw_store_u64(ctx, 16, __nt_box_bigint(bkp1))

    b2k = ccall_nobox("w_rt_bigint_alloc", (2 * mlen + 1) ## i64) ## i64
    raw_store_u64(b2k + 16, (2 * mlen) * 8, 1)
    raw_store_u32(b2k, 4, 2 * mlen + 1)
    __bdiv_mag_divmod(b2k + 16, 2 * mlen + 1, mlimbs, mlen, sc + 32, sc + 40)
    ccall_nobox("w_rt_bigint_backing_free", b2k ## i64)
    mu_b = raw_load_u64(sc, 32)
    r2rem = raw_load_u64(sc, 40)
    raw_store_u64(ctx, 8, mu_b != 0 ? (ccall_nobox("w_rt_bigint_normalize", mu_b ## i64) ## i64) : 0)

    i = 0
    while i < 3
      sl = ccall_nobox("w_rt_bigint_alloc", (mlen + 2) ## i64) ## i64
      raw_store_u64(ctx, 48 + i * 8, sl)
      raw_store_u64(ctx, 72 + i * 8, __nt_box_bigint(sl))
      i += 1
    onemb = ccall_nobox("w_rt_bigint_alloc", (mlen + 2) ## i64) ## i64
    nm1mb = ccall_nobox("w_rt_bigint_alloc", (mlen + 2) ## i64) ## i64
    raw_store_u64(ctx, 136, onemb)
    raw_store_u64(ctx, 144, __nt_box_bigint(onemb))
    raw_store_u64(ctx, 152, nm1mb)

    if mont != 0
      nprime = 0 - __nt_mont_ninv(raw_load_u64(mlimbs, 0))
      raw_store_u64(ctx, 112, nprime)
      raw_store_u64(ctx, 120, r2rem)
      raw_store_u64(ctx, 128, __nt_box_bigint(r2rem))
      rl = raw_load_i32(r2rem, 4)
      if rl < 0
        rl = 0 - rl
      raw_store_u64(sc, 24, 1)
      __nt_mont_cios_mul(onemb + 16, r2rem + 16, rl, sc + 24, 1, mlimbs, mlen, nprime)
      ol = mlen
      while ol > 0 && raw_load_u64(onemb + 16, (ol - 1) * 8) == 0
        ol -= 1
      raw_store_u32(onemb, 4, ol)
      raw_memcpy(nm1mb + 16, mlimbs, mlen * 8)
      raw_store_u32(nm1mb, 4, __nt_prime_sub_mag_inplace(nm1mb + 16, mlen, onemb + 16, ol))
    else
      ccall_nobox("w_rt_bigint_backing_free", r2rem ## i64)
      raw_store_u64(onemb + 16, 0, 1)
      raw_store_u32(onemb, 4, 1)
      raw_store_u64(sc, 24, 1)
      raw_memcpy(nm1mb + 16, mlimbs, mlen * 8)
      raw_store_u32(nm1mb, 4, __nt_prime_sub_mag_inplace(nm1mb + 16, mlen, sc + 24, 1))
  else
    raw_store_u64(ctx, 112, 0 - __nt_mont_ninv(raw_load_u64(mlimbs, 0)))

  work_cap = 12 * mlen + 16
  raw_store_u64(ctx, 40, work_cap)
  raw_store_u64(ctx, 32, raw_calloc(work_cap, 8))
  raw_free(sc)
  0

-> __nt_modctx_fini(ctx) (i64) i64
  raw_free(raw_load_u64(ctx, 32))
  raw_store_u64(ctx, 32, 0)
  i = 0
  while i < 3
    sl = raw_load_u64(ctx, 48 + i * 8)
    if sl != 0
      ccall_nobox("w_rt_bigint_backing_free", sl ## i64)
    i += 1
  if raw_load_u64(ctx, 120) != 0
    ccall_nobox("w_rt_bigint_backing_free", raw_load_u64(ctx, 120) ## i64)
  if raw_load_u64(ctx, 136) != 0
    ccall_nobox("w_rt_bigint_backing_free", raw_load_u64(ctx, 136) ## i64)
  if raw_load_u64(ctx, 152) != 0
    ccall_nobox("w_rt_bigint_backing_free", raw_load_u64(ctx, 152) ## i64)
  mu_v = raw_load_u64(ctx, 8)
  if __rt_is_bigint?(mu_v) != 0
    ccall_nobox("w_rt_bigint_backing_free", __nt_as_bigint(mu_v) ## i64)
  bkp1_v = raw_load_u64(ctx, 16)
  if __rt_is_bigint?(bkp1_v) != 0
    ccall_nobox("w_rt_bigint_backing_free", __nt_as_bigint(bkp1_v) ## i64)
  0

-> __nt_copy_low_limbs(out, keep_in, u, ulen_in) (i64 i64 i64 i64) i64
  uabs = ulen_in < 0 ? (0 - ulen_in) : ulen_in
  keep = keep_in
  if keep <= 0
    return 0
  if uabs < keep
    keep = uabs
  if keep > 0
    raw_memcpy(out, u, keep * 8)
  keep

-> __nt_shr_limbs(out, u, ulen_in, drop) (i64 i64 i64 i64) i64
  uabs = ulen_in < 0 ? (0 - ulen_in) : ulen_in
  if drop <= 0
    return __nt_copy_low_limbs(out, uabs, u, ulen_in)
  if drop >= uabs
    return 0
  rlen = uabs - drop
  raw_memcpy(out, u + drop * 8, rlen * 8)
  rlen

-> __nt_modctx_reduce_into(dest, ctx, x, xlen) (i64 i64 i64 i64) i64
  k = raw_load_u64(ctx, 24)
  sc = raw_calloc(1, 32)
  nlimbs = __nt_integer_limbs(raw_load_u64(ctx, 0), sc, sc + 16)
  nlen = raw_load_u64(sc, 16)
  nabs = nlen < 0 ? (0 - nlen) : nlen

  w = raw_load_u64(ctx, 32)
  q1 = w + 4 * k * 8
  q2 = q1 + (k + 2) * 8
  q3 = q2 + (2 * k + 4) * 8
  r1 = q3 + (k + 2) * 8
  r2 = r1 + (k + 2) * 8
  tmp = r2 + (k + 2) * 8

  q1l = __nt_shr_limbs(q1, x, xlen, k - 1)
  q3l = 0
  if q1l > 0
    mlimbs = __nt_integer_limbs(raw_load_u64(ctx, 8), sc, sc + 16)
    mulen = raw_load_u64(sc, 16)
    mabs = mulen < 0 ? (0 - mulen) : mulen
    ccall_nobox("w_rt_bigint_mul_dispatch", q2 ## i64, q1 ## i64, q1l ## i64, mlimbs ## i64, mabs ## i64)
    q2l = q1l + mabs
    while q2l > 0 && raw_load_u64(q2, (q2l - 1) * 8) == 0
      q2l -= 1
    q3l = __nt_shr_limbs(q3, q2, q2l, k + 1)
  r1l = __nt_copy_low_limbs(r1, k + 1, x, xlen)
  r2l = 0
  if q3l > 0
    ccall_nobox("w_rt_bigint_mul_dispatch", tmp ## i64, q3 ## i64, q3l ## i64, nlimbs ## i64, nabs ## i64)
    tmpl = q3l + nabs
    while tmpl > 0 && raw_load_u64(tmp, (tmpl - 1) * 8) == 0
      tmpl -= 1
    r2l = __nt_copy_low_limbs(r2, k + 1, tmp, tmpl)
  rl = 0
  if __nt_prime_cmp_mag(r1, r1l, r2, r2l) < 0
    blimbs = __nt_integer_limbs(raw_load_u64(ctx, 16), sc, sc + 16)
    bl = raw_load_u64(sc, 16)
    blabs = bl < 0 ? (0 - bl) : bl
    suml = __nt_prime_add_mag(tmp, r1, r1l, blimbs, blabs)
    rl = __nt_prime_sub_mag_inplace(tmp, suml, r2, r2l)
    if rl > 0
      raw_memcpy(r1, tmp, rl * 8)
  else
    rl = __nt_prime_sub_mag_inplace(r1, r1l, r2, r2l)
  while __nt_prime_cmp_mag(r1, rl, nlimbs, nabs) >= 0
    rl = __nt_prime_sub_mag_inplace(r1, rl, nlimbs, nabs)
  if rl > 0
    raw_memcpy(dest, r1, rl * 8)
  raw_free(sc)
  rl

-> __nt_modctx_mul2_into(out, ctx, al, la, bl, lb) (i64 i64 i64 i64 i64 i64) i64
  sc = raw_calloc(1, 160)
  nl = __nt_integer_limbs(raw_load_u64(ctx, 0), sc, sc + 16)
  ml = __nt_integer_limbs(raw_load_u64(ctx, 8), sc + 32, sc + 48)
  lu = raw_load_u64(sc, 48)
  aa = la < 0 ? (0 - la) : la
  ba = lb < 0 ? (0 - lb) : lb
  ua = lu < 0 ? (0 - lu) : lu
  a0 = aa > 0 ? raw_load_u64(al, 0) : 0
  a1 = aa > 1 ? raw_load_u64(al, 8) : 0
  b0 = ba > 0 ? raw_load_u64(bl, 0) : 0
  b1 = ba > 1 ? raw_load_u64(bl, 8) : 0
  n0 = raw_load_u64(nl, 0)
  n1 = raw_load_u64(nl, 8)

  # The reduction below reads three words of mu. For 2^64, the smallest
  # modulus of two words, mu is 2^192 and has four; the answer is the low word.
  if n0 == 0 && n1 == 1
    raw_free(sc)
    raw_store_u64(out, 0, a0 * b0)
    raw_store_u64(out, 8, 0)
    return a0 * b0 != 0 ? 1 : 0

  # p[0..3] = a * b via mulhi
  p0 = a0 * b0
  x00h = mulhi(a0 ## u64, b0 ## u64) ## i64
  x01l = a0 * b1
  x01h = mulhi(a0 ## u64, b1 ## u64) ## i64
  x10l = a1 * b0
  x10h = mulhi(a1 ## u64, b0 ## u64) ## i64
  x11l = a1 * b1
  x11h = mulhi(a1 ## u64, b1 ## u64) ## i64
  s1 = x00h + x01l
  c1 = __rt_ult64(s1, x00h)
  p1 = s1 + x10l
  c1 += __rt_ult64(p1, s1)
  t2 = x01h + x10h
  c2 = __rt_ult64(t2, x01h)
  s2 = t2 + x11l
  c2 += __rt_ult64(s2, t2)
  p2 = s2 + c1
  c2 += __rt_ult64(p2, s2)
  p3 = x11h + c2

  # q1 at sc+64 (3 u64), muv at sc+88 (3 u64), q2 at sc+112 (6 u64)
  q1 = sc + 64
  muv = sc + 88
  q2 = sc + 112
  raw_store_u64(q1, 0, p1)
  raw_store_u64(q1, 8, p2)
  raw_store_u64(q1, 16, p3)
  raw_store_u64(muv, 0, ua > 0 ? raw_load_u64(ml, 0) : 0)
  raw_store_u64(muv, 8, ua > 1 ? raw_load_u64(ml, 8) : 0)
  raw_store_u64(muv, 16, ua > 2 ? raw_load_u64(ml, 16) : 0)
  i = 0
  while i < 3
    qi = raw_load_u64(q1, i * 8)
    carry = 0
    j = 0
    while j < 3
      mj = raw_load_u64(muv, j * 8)
      lo = qi * mj
      hi = mulhi(qi ## u64, mj ## u64) ## i64
      cur = raw_load_u64(q2, (i + j) * 8)
      u1 = lo + cur
      uc1 = __rt_ult64(u1, lo)
      u2 = u1 + carry
      uc2 = __rt_ult64(u2, u1)
      raw_store_u64(q2, (i + j) * 8, u2)
      carry = hi + uc1 + uc2
      j += 1
    raw_store_u64(q2, (i + 3) * 8, raw_load_u64(q2, (i + 3) * 8) + carry)
    i += 1
  q3_0 = raw_load_u64(q2, 24)
  q3_1 = raw_load_u64(q2, 32)
  q3_2 = raw_load_u64(q2, 40)
  raw_free(sc)

  # r2l[0..2] = (q3 * n) mod 2^192
  # Row 0: q3_0 * (n0, n1)
  r2_0 = q3_0 * n0
  c0 = mulhi(q3_0 ## u64, n0 ## u64) ## i64
  lo01 = q3_0 * n1
  hi01 = mulhi(q3_0 ## u64, n1 ## u64) ## i64
  r2_1 = lo01 + c0
  r2_2 = hi01 + __rt_ult64(r2_1, lo01)
  # Row 1: q3_1 * (n0, n1) at +1, +2
  lo10 = q3_1 * n0
  hi10 = mulhi(q3_1 ## u64, n0 ## u64) ## i64
  ns1 = r2_1 + lo10
  nc1 = __rt_ult64(ns1, r2_1)
  r2_1 = ns1
  r2_2 = r2_2 + hi10 + nc1 + (q3_1 * n1) + (q3_2 * n0)

  r0 = p0 - r2_0
  bw = __rt_ult64(p0, r2_0)
  t1 = p1 - r2_1
  bw1 = __rt_ult64(p1, r2_1)
  r1 = t1 - bw
  bw = bw1 | __rt_ult64(t1, bw)
  t2v = p2 - r2_2
  r2 = t2v - bw

  while true
    ge = (r2 > 0 || __rt_ult64(n1, r1) != 0 || (r1 == n1 && __rt_ule64(n0, r0) != 0)) ? 1 : 0
    if ge == 0
      break
    tr0 = r0 - n0
    bb = __rt_ult64(r0, n0)
    r0 = tr0
    tr1 = r1 - n1
    b2 = __rt_ult64(r1, n1)
    r1 = tr1 - bb
    bw = b2 | __rt_ult64(tr1, bb)
    r2 -= bw

  raw_store_u64(out, 0, r0)
  raw_store_u64(out, 8, r1)
  r1 != 0 ? 2 : (r0 != 0 ? 1 : 0)

-> __nt_modctx_mul_bigint_into(dest, ctx, a, b) (i64 i64 i64 i64) i64
  as = raw_load_i32(a, 4)
  bs = raw_load_i32(b, 4)
  aabs = as < 0 ? (0 - as) : as
  babs = bs < 0 ? (0 - bs) : bs
  k = raw_load_u64(ctx, 24)
  if k == 2
    return __nt_modctx_mul2_into(dest + 16, ctx, a + 16, aabs, b + 16, babs)
  if raw_load_u64(ctx, 104) != 0
    sc = raw_calloc(1, 24)
    nlimbs = __nt_integer_limbs(raw_load_u64(ctx, 0), sc, sc + 16)
    nprime = raw_load_u64(ctx, 112)
    if k >= 8
      __nt_mont_sos_mul(dest + 16, a + 16, aabs, b + 16, babs, nlimbs, k, nprime, raw_load_u64(ctx, 32))
    else
      __nt_mont_cios_mul(dest + 16, a + 16, aabs, b + 16, babs, nlimbs, k, nprime)
    raw_free(sc)
    rl = k
    while rl > 0 && raw_load_u64(dest + 16, (rl - 1) * 8) == 0
      rl -= 1
    return rl
  if aabs == 0 || babs == 0
    return 0
  work = raw_load_u64(ctx, 32)
  ccall_nobox("w_rt_bigint_mul_dispatch", work ## i64, (a + 16) ## i64, aabs ## i64, (b + 16) ## i64, babs ## i64)
  plen = aabs + babs
  while plen > 0 && raw_load_u64(work, (plen - 1) * 8) == 0
    plen -= 1
  __nt_modctx_reduce_into(dest + 16, ctx, work, plen)

-> __nt_modctx_sqr_bigint_into(dest, ctx, a) (i64 i64 i64) i64
  as = raw_load_i32(a, 4)
  aabs = as < 0 ? (0 - as) : as
  k = raw_load_u64(ctx, 24)
  if k == 2
    return __nt_modctx_mul2_into(dest + 16, ctx, a + 16, aabs, a + 16, aabs)
  if raw_load_u64(ctx, 104) != 0
    sc = raw_calloc(1, 24)
    nlimbs = __nt_integer_limbs(raw_load_u64(ctx, 0), sc, sc + 16)
    nprime = raw_load_u64(ctx, 112)
    if k >= 8
      __nt_mont_sos_sqr(dest + 16, a + 16, aabs, nlimbs, k, nprime, raw_load_u64(ctx, 32))
    else
      __nt_mont_cios_mul(dest + 16, a + 16, aabs, a + 16, aabs, nlimbs, k, nprime)
    raw_free(sc)
    rl = k
    while rl > 0 && raw_load_u64(dest + 16, (rl - 1) * 8) == 0
      rl -= 1
    return rl
  at = aabs
  while at > 0 && raw_load_u64(a + 16, (at - 1) * 8) == 0
    at -= 1
  if at == 0
    return 0
  work = raw_load_u64(ctx, 32)
  ccall_nobox("w_rt_bigint_sqr_dispatch", work ## i64, (a + 16) ## i64, at ## i64)
  plen = 2 * at
  while plen > 0 && raw_load_u64(work, (plen - 1) * 8) == 0
    plen -= 1
  __nt_modctx_reduce_into(dest + 16, ctx, work, plen)

-> __nt_modctx_plain_into(dest, ctx, plain) (i64 i64 i64) i64
  if raw_load_u64(ctx, 104) == 0
    raw_store_u64(dest + 16, 0, plain)
    return plain != 0 ? 1 : 0
  r2 = raw_load_u64(ctx, 120)
  r2s = raw_load_i32(r2, 4)
  r2l = r2s < 0 ? (0 - r2s) : r2s
  plen = plain != 0 ? 1 : 0
  sc = raw_calloc(1, 32)
  raw_store_u64(sc, 24, plain)
  k = raw_load_u64(ctx, 24)
  if k == 2
    rl2 = __nt_modctx_mul2_into(dest + 16, ctx, sc + 24, plen, r2 + 16, r2l)
    raw_free(sc)
    return rl2
  nlimbs = __nt_integer_limbs(raw_load_u64(ctx, 0), sc, sc + 16)
  nprime = raw_load_u64(ctx, 112)
  if k >= 8
    __nt_mont_sos_mul(dest + 16, sc + 24, plen, r2 + 16, r2l, nlimbs, k, nprime, raw_load_u64(ctx, 32))
  else
    __nt_mont_cios_mul(dest + 16, sc + 24, plen, r2 + 16, r2l, nlimbs, k, nprime)
  raw_free(sc)
  rl = k
  while rl > 0 && raw_load_u64(dest + 16, (rl - 1) * 8) == 0
    rl -= 1
  rl

-> __nt_domain_eq?(a, dom) (i64 i64) i64
  as = raw_load_i32(a, 4)
  ds = raw_load_i32(dom, 4)
  al = as < 0 ? (0 - as) : as
  dl = ds < 0 ? (0 - ds) : ds
  __nt_prime_cmp_mag(a + 16, al, dom + 16, dl) == 0 ? 1 : 0

# ---- BPSW (Miller-Rabin + Selfridge Strong Lucas), Proth, & Mersenne Lucas-Lehmer ----

-> __nt_jacobi_small(a_in, n_in) (i64 i64) i64
  a = a_in % n_in
  if a < 0
    a += n_in
  n = n_in
  result = 1
  while a != 0
    while (a & 1) == 0
      a = a >> 1
      m = n & 7
      if m == 3 || m == 5
        result = 0 - result
    t = a
    a = n
    n = t
    if (a & 3) == 3 && (n & 3) == 3
      result = 0 - result
    a = a % n
  n == 1 ? result : 0

-> __nt_jacobi_dn(d_val, n_wv) (i64 i64) i64
  result = 1
  n8 = (ccall_nobox("w_rt_integer_low_i64", n_wv ## i64) ## i64) & 7
  a = d_val
  if a < 0
    a = 0 - a
    if (n8 & 3) == 3
      result = 0 - result
  while (a & 1) == 0
    a = a >> 1
    if n8 == 3 || n8 == 5
      result = 0 - result
  if a == 1
    return result
  if (a & 3) == 3 && (n8 & 3) == 3
    result = 0 - result
  rem_wv = ccall_nobox("w_mod", n_wv ## i64, __rt_box_int(a) ## i64) ## i64
  r = ccall_nobox("w_rt_integer_low_i64", rem_wv ## i64) ## i64
  result * __nt_jacobi_small(r, a)

-> __nt_mag_bit_length(limbs, len_in) (i64 i64) i64
  len = len_in
  while len > 0 && raw_load_u64(limbs, (len - 1) * 8) == 0
    len -= 1
  if len == 0
    return 0
  (len - 1) * 64 + (64 - (clz(raw_load_u64(limbs, (len - 1) * 8) ## u64) ## i64))

-> __nt_int_bit_length(v) (i64) i64
  Tungsten.export!("w_rt_int_bit_length", "i32")
  sc = raw_calloc(1, 24)
  limbs = __nt_integer_limbs(v, sc, sc + 16)
  len = raw_load_u64(sc, 16)
  if len < 0
    len = 0 - len
  res = __nt_mag_bit_length(limbs, len)
  raw_free(sc)
  res

-> __nt_int_test_bit(v, bit_idx) (i64 i64) i64
  sc = raw_calloc(1, 24)
  limbs = __nt_integer_limbs(v, sc, sc + 16)
  len = raw_load_u64(sc, 16)
  if len < 0
    len = 0 - len
  limb = bit_idx >> 6
  res = limb >= len ? 0 : (__rt_lshr64(raw_load_u64(limbs, limb * 8), bit_idx & 63) & 1)
  raw_free(sc)
  res

-> __nt_nm1_trailing_zeros(nl, nlen) (i64 i64) i64
  if nlen <= 0 || (raw_load_u64(nl, 0) & 1) == 0
    return 0
  low0 = raw_load_u64(nl, 0) & -2
  if low0 != 0
    return ctz(low0 ## u64) ## i64
  i = 1
  while i < nlen && raw_load_u64(nl, i * 8) == 0
    i += 1
  if i >= nlen
    return 0
  i * 64 + (ctz(raw_load_u64(nl, i * 8) ## u64) ## i64)

-> __nt_nm1_test_bit(nl, nlen, bit) (i64 i64 i64) i64
  if bit <= 0
    return 0
  limb = bit >> 6
  if limb >= nlen
    return 0
  __rt_lshr64(raw_load_u64(nl, limb * 8), bit & 63) & 1

-> __nt_copy_bigint_into(dst, src) (i64 i64) i64
  ss = raw_load_i32(src, 4)
  sa = ss < 0 ? (0 - ss) : ss
  if sa > 0
    raw_memcpy(dst + 16, src + 16, sa * 8)
  raw_store_u32(dst, 4, sa)
  0

-> __nt_lucas_strong_ctx(n_wv, ctx) (i64 i64) i64
  d_val = 5
  tries = 0
  while true
    j = __nt_jacobi_dn(d_val, n_wv)
    if j == 0
      return 0
    if j == -1
      break
    d_val = d_val > 0 ? (0 - (d_val + 2)) : (0 - (d_val - 2))
    tries += 1
    if tries > 4096
      return 0
  qi = (1 - d_val) / 4

  sc = raw_calloc(1, 32)
  nlimbs = __nt_integer_limbs(n_wv, sc, sc + 16)
  nl_raw = raw_load_u64(sc, 16)
  k = nl_raw < 0 ? (0 - nl_raw) : nl_raw

  ub = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  vb = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  qkb = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  qb = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  dvb = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  tb = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  t2b = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64

  onemb = raw_load_u64(ctx, 136)
  __nt_copy_bigint_into(ub, onemb)
  __nt_copy_bigint_into(vb, onemb)

  if qi >= 0
    raw_store_u64(qb + 16, 0, qi)
    raw_store_u32(qb, 4, qi != 0 ? 1 : 0)
  else
    raw_memcpy(qb + 16, nlimbs, k * 8)
    raw_store_u64(sc, 24, 0 - qi)
    raw_store_u32(qb, 4, __nt_prime_sub_mag_inplace(qb + 16, k, sc + 24, 1))
  if d_val >= 0
    raw_store_u64(dvb + 16, 0, d_val)
    raw_store_u32(dvb, 4, d_val != 0 ? 1 : 0)
  else
    raw_memcpy(dvb + 16, nlimbs, k * 8)
    raw_store_u64(sc, 24, 0 - d_val)
    raw_store_u32(dvb, 4, __nt_prime_sub_mag_inplace(dvb + 16, k, sc + 24, 1))

  if raw_load_u64(ctx, 104) != 0
    r2b = raw_load_u64(ctx, 120)
    raw_store_u32(tb, 4, __nt_modctx_mul_bigint_into(tb, ctx, qb, r2b))
    __nt_copy_bigint_into(qb, tb)
    raw_store_u32(tb, 4, __nt_modctx_mul_bigint_into(tb, ctx, dvb, r2b))
    __nt_copy_bigint_into(dvb, tb)
  __nt_copy_bigint_into(qkb, qb)

  np1 = ccall_nobox("w_add", n_wv ## i64, __rt_box_int(1) ## i64) ## i64
  nbp1 = __nt_int_bit_length(np1)
  s = 0
  while s < nbp1 && __nt_int_test_bit(np1, s) == 0
    s += 1

  i = (nbp1 - s) - 2
  while i >= 0
    # U <- U * V
    raw_store_u32(tb, 4, __nt_modctx_mul_bigint_into(tb, ctx, ub, vb))
    __nt_copy_bigint_into(ub, tb)
    # V <- V^2 - 2*Qk
    v2_len = __nt_modctx_sqr_bigint_into(tb, ctx, vb)
    raw_store_u32(tb, 4, v2_len)
    qks = raw_load_i32(qkb, 4)
    t2_len = __nt_mod_add_limbs(t2b + 16, qkb + 16, qks, qkb + 16, qks, nlimbs, k)
    raw_store_u32(vb, 4, __nt_mod_sub_limbs(vb + 16, tb + 16, v2_len, t2b + 16, t2_len, nlimbs, k))
    # Qk <- Qk^2
    raw_store_u32(tb, 4, __nt_modctx_sqr_bigint_into(tb, ctx, qkb))
    __nt_copy_bigint_into(qkb, tb)

    if __nt_int_test_bit(np1, i + s) != 0
      # tb <- D * U
      raw_store_u32(tb, 4, __nt_modctx_mul_bigint_into(tb, ctx, dvb, ub))
      # U <- (U + V) / 2
      us = raw_load_i32(ub, 4)
      vs = raw_load_i32(vb, 4)
      sum_uv = __nt_mod_add_limbs(t2b + 16, ub + 16, us, vb + 16, vs, nlimbs, k)
      raw_store_u32(ub, 4, __nt_mod_half_limbs(ub + 16, t2b + 16, sum_uv, nlimbs, k))
      # V <- (D*U_old + V) / 2
      ts = raw_load_i32(tb, 4)
      sum_dv = __nt_mod_add_limbs(t2b + 16, tb + 16, ts, vb + 16, vs, nlimbs, k)
      raw_store_u32(vb, 4, __nt_mod_half_limbs(vb + 16, t2b + 16, sum_dv, nlimbs, k))
      # Qk <- Qk * Q
      raw_store_u32(tb, 4, __nt_modctx_mul_bigint_into(tb, ctx, qkb, qb))
      __nt_copy_bigint_into(qkb, tb)
    i -= 1

  ok = raw_load_i32(ub, 4) == 0 ? 1 : 0
  r = 0
  while ok == 0 && r < s
    if raw_load_i32(vb, 4) == 0
      ok = 1
      break
    v2_len = __nt_modctx_sqr_bigint_into(tb, ctx, vb)
    qks = raw_load_i32(qkb, 4)
    t2_len = __nt_mod_add_limbs(t2b + 16, qkb + 16, qks, qkb + 16, qks, nlimbs, k)
    raw_store_u32(vb, 4, __nt_mod_sub_limbs(vb + 16, tb + 16, v2_len, t2b + 16, t2_len, nlimbs, k))
    raw_store_u32(tb, 4, __nt_modctx_sqr_bigint_into(tb, ctx, qkb))
    __nt_copy_bigint_into(qkb, tb)
    r += 1

  ccall_nobox("w_rt_bigint_backing_free", ub ## i64)
  ccall_nobox("w_rt_bigint_backing_free", vb ## i64)
  ccall_nobox("w_rt_bigint_backing_free", qkb ## i64)
  ccall_nobox("w_rt_bigint_backing_free", qb ## i64)
  ccall_nobox("w_rt_bigint_backing_free", dvb ## i64)
  ccall_nobox("w_rt_bigint_backing_free", tb ## i64)
  ccall_nobox("w_rt_bigint_backing_free", t2b ## i64)
  raw_free(sc)
  ok

-> __nt_prime_test_bigint(n_wv) (i64) i64
  st = __nt_state_get(0)
  small13 = st + 5264
  sc = raw_calloc(1, 192)
  nlimbs = __nt_integer_limbs(n_wv, sc, sc + 16)
  nl = raw_load_u64(sc, 16)
  nabs = nl < 0 ? (0 - nl) : nl
  i = 0
  while i < 13
    if __bdiv_mag_mod_single(nlimbs, nabs, raw_load_u64(small13, i * 8)) == 0
      raw_free(sc)
      return 0
    i += 1

  ctx = sc + 32
  __nt_modctx_init(ctx, n_wv, 96, 0)
  nb1 = __nt_mag_bit_length(nlimbs, nabs)
  s = __nt_nm1_trailing_zeros(nlimbs, nabs)
  k = raw_load_u64(ctx, 24)
  xbuf = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  basebuf = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  onemb = raw_load_u64(ctx, 136)
  nm1mb = raw_load_u64(ctx, 152)

  i = 0
  while i < 7
    __nt_copy_bigint_into(xbuf, onemb)
    raw_store_u32(basebuf, 4, __nt_modctx_plain_into(basebuf, ctx, raw_load_u64(st, i * 8)))
    bit = s
    while bit < nb1
      if __nt_nm1_test_bit(nlimbs, nabs, bit) != 0
        raw_store_u32(xbuf, 4, __nt_modctx_mul_bigint_into(xbuf, ctx, xbuf, basebuf))
      raw_store_u32(basebuf, 4, __nt_modctx_sqr_bigint_into(basebuf, ctx, basebuf))
      bit += 1
    if __nt_domain_eq?(xbuf, onemb) == 0 && __nt_domain_eq?(xbuf, nm1mb) == 0
      composite = 1
      r = 1
      while r < s
        raw_store_u32(xbuf, 4, __nt_modctx_sqr_bigint_into(xbuf, ctx, xbuf))
        if __nt_domain_eq?(xbuf, nm1mb) != 0
          composite = 0
          break
        r += 1
      if composite != 0
        ccall_nobox("w_rt_bigint_backing_free", xbuf ## i64)
        ccall_nobox("w_rt_bigint_backing_free", basebuf ## i64)
        __nt_modctx_fini(ctx)
        raw_free(sc)
        return 0
    i += 1

  ccall_nobox("w_rt_bigint_backing_free", xbuf ## i64)
  ccall_nobox("w_rt_bigint_backing_free", basebuf ## i64)
  ok = __nt_lucas_strong_ctx(n_wv, ctx)
  __nt_modctx_fini(ctx)
  raw_free(sc)
  ok

-> __nt_proth_shape(nl, nlen) (i64 i64) i64
  if nlen <= 0 || (raw_load_u64(nl, 0) & 1) == 0
    return 0
  s = __nt_nm1_trailing_zeros(nl, nlen)
  if s == 0
    return 0
  nb = __nt_mag_bit_length(nl, nlen)
  (nb - s <= s) ? s : 0

-> __nt_prime_test_proth(n_wv) (i64) i64
  st = __nt_state_get(0)
  cand = st + 5072
  a = 0
  i = 0
  while i < 24
    ci = raw_load_u64(cand, i * 8)
    j = __nt_jacobi_dn(ci, n_wv)
    if j == 0
      return 0
    if j == -1
      a = ci
      break
    i += 1
  if a == 0
    return -1
  sc = raw_calloc(1, 192)
  nlimbs = __nt_integer_limbs(n_wv, sc, sc + 16)
  nl = raw_load_u64(sc, 16)
  nabs = nl < 0 ? (0 - nl) : nl
  nb1 = __nt_mag_bit_length(nlimbs, nabs)
  ctx = sc + 32
  __nt_modctx_init(ctx, n_wv, 96, 0)
  k = raw_load_u64(ctx, 24)
  xbuf = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  basebuf = ccall_nobox("w_rt_bigint_alloc", (k + 2) ## i64) ## i64
  __nt_copy_bigint_into(xbuf, raw_load_u64(ctx, 136))
  raw_store_u32(basebuf, 4, __nt_modctx_plain_into(basebuf, ctx, a))
  bit = 1
  while bit < nb1
    if __nt_nm1_test_bit(nlimbs, nabs, bit) != 0
      raw_store_u32(xbuf, 4, __nt_modctx_mul_bigint_into(xbuf, ctx, xbuf, basebuf))
    raw_store_u32(basebuf, 4, __nt_modctx_sqr_bigint_into(basebuf, ctx, basebuf))
    bit += 1
  prime = __nt_domain_eq?(xbuf, raw_load_u64(ctx, 152))
  ccall_nobox("w_rt_bigint_backing_free", xbuf ## i64)
  ccall_nobox("w_rt_bigint_backing_free", basebuf ## i64)
  __nt_modctx_fini(ctx)
  raw_free(sc)
  prime

-> __nt_mersenne_exponent(limbs, nlimbs) (i64 i64) i64
  i = 0
  while i < nlimbs - 1
    if raw_load_u64(limbs, i * 8) != -1
      return 0
    i += 1
  top = raw_load_u64(limbs, (nlimbs - 1) * 8)
  if top == 0 || (top & (top + 1)) != 0
    return 0
  (nlimbs - 1) * 64 + (popcount(top ## u64) ## i64)

-> __nt_mersenne_add_limb(acc, acc_len, pos, value) (i64 i64 i64 i64) i64
  carry = value
  i = pos
  while carry != 0 && i < acc_len
    old = raw_load_u64(acc, i * 8)
    nv = old + carry
    raw_store_u64(acc, i * 8, nv)
    carry = __rt_ult64(nv, old)
    i += 1
  0

-> __nt_mersenne_reduce_product_limbs(prod, prod_len, p, acc) (i64 i64 i64 i64) i64
  nlimbs = __rt_lshr64(p + 63, 6)
  bit_shift = p & 63
  top_bits = bit_shift == 0 ? 64 : bit_shift
  top_mask = top_bits == 64 ? -1 : ((1 << top_bits) - 1)
  raw_memset(acc, 0, (nlimbs + 1) * 8)

  low_len = prod_len < nlimbs ? prod_len : nlimbs
  if low_len > 0
    raw_memcpy(acc, prod, low_len * 8)
  raw_store_u64(acc, (nlimbs - 1) * 8, raw_load_u64(acc, (nlimbs - 1) * 8) & top_mask)

  limb_shift = __rt_lshr64(p, 6)
  i = 0
  while i < nlimbs
    src = limb_shift + i
    word = 0
    if src < prod_len
      word = bit_shift == 0 ? raw_load_u64(prod, src * 8) : __rt_lshr64(raw_load_u64(prod, src * 8), bit_shift)
      if bit_shift != 0 && src + 1 < prod_len
        word = word | (raw_load_u64(prod, (src + 1) * 8) << (64 - bit_shift))
    if word != 0
      __nt_mersenne_add_limb(acc, nlimbs + 1, i, word)
    i += 1

  while true
    overflow = 0
    if top_bits == 64
      overflow = raw_load_u64(acc, nlimbs * 8)
      raw_store_u64(acc, nlimbs * 8, 0)
    else
      last = raw_load_u64(acc, (nlimbs - 1) * 8)
      overflow = __rt_lshr64(last, top_bits)
      raw_store_u64(acc, (nlimbs - 1) * 8, last & top_mask)
    if overflow == 0
      break
    __nt_mersenne_add_limb(acc, nlimbs + 1, 0, overflow)

  ge = 1
  j = nlimbs - 1
  while j >= 0
    mod_limb = j == nlimbs - 1 ? top_mask : -1
    aj = raw_load_u64(acc, j * 8)
    if aj != mod_limb
      ge = __rt_ult64(mod_limb, aj)
      break
    j -= 1
  if ge != 0
    borrow = 0
    j = 0
    while j < nlimbs
      mod_limb = j == nlimbs - 1 ? top_mask : -1
      aj = raw_load_u64(acc, j * 8)
      t = aj - mod_limb
      b1 = __rt_ult64(aj, mod_limb)
      d = t - borrow
      b2 = __rt_ult64(t, borrow)
      raw_store_u64(acc, j * 8, d)
      borrow = b1 | b2
      j += 1

  r = ccall_nobox("w_rt_bigint_alloc_raw", nlimbs ## i64) ## i64
  raw_memcpy(r + 16, acc, nlimbs * 8)
  raw_store_u32(r, 4, nlimbs)
  (ccall_nobox("w_rt_bigint_normalize", r ## i64) ## i64) + 0

-> __nt_mersenne_square_mod_127(a_ptr, n) (i64 i64) i64
  a0 = raw_load_u64(a_ptr, 0)
  a1 = n > 1 ? raw_load_u64(a_ptr, 8) : 0
  p0 = a0 * a0
  z0h = mulhi(a0 ## u64, a0 ## u64) ## i64
  z1lo = a0 * a1
  z1hi = mulhi(a0 ## u64, a1 ## u64) ## i64
  z2lo = a1 * a1
  z2hi = mulhi(a1 ## u64, a1 ## u64) ## i64
  cross0 = z1lo << 1
  cross1 = (z1hi << 1) | __rt_lshr64(z1lo, 63)
  cross2 = __rt_lshr64(z1hi, 63)
  p1 = z0h + cross0
  t1h = __rt_ult64(p1, z0h)
  u2 = z2lo + cross1
  u2h = __rt_ult64(u2, z2lo)
  p2 = u2 + t1h
  t2h = u2h + __rt_ult64(p2, u2)
  p3 = z2hi + cross2 + t2h

  mask = 9223372036854775807
  r0 = p0
  r1 = p1 & mask
  h0 = __rt_lshr64(p1, 63) | (p2 << 1)
  h1 = __rt_lshr64(p2, 63) | (p3 << 1)
  s0 = r0 + h0
  c0 = __rt_ult64(s0, r0)
  s1 = r1 + h1 + c0
  r0 = s0
  r1 = s1
  overflow = __rt_lshr64(r1, 63)
  r1 = r1 & mask
  while overflow != 0
    old = r0
    r0 = r0 + overflow
    carry = __rt_ult64(r0, old)
    r1 = r1 + carry
    overflow = __rt_lshr64(r1, 63)
    r1 = r1 & mask
  if r0 == -1 && r1 == mask
    return __rt_box_int(0)
  r = ccall_nobox("w_rt_bigint_alloc_raw", 2 ## i64) ## i64
  raw_store_u64(r + 16, 0, r0)
  raw_store_u64(r + 16, 8, r1)
  raw_store_u32(r, 4, r1 != 0 ? 2 : (r0 != 0 ? 1 : 0))
  (ccall_nobox("w_rt_bigint_normalize", r ## i64) ## i64) + 0

-> __nt_mersenne_square_mod(s_wv, p) (i64 i64) i64
  sc = raw_calloc(1, 24)
  slimbs = __nt_integer_limbs(s_wv, sc, sc + 16)
  slen = raw_load_u64(sc, 16)
  if slen <= 0
    raw_free(sc)
    return __rt_box_int(0)
  if p == 127 && slen <= 2
    res127 = __nt_mersenne_square_mod_127(slimbs, slen)
    raw_free(sc)
    return res127
  nlimbs = __rt_lshr64(p + 63, 6)
  prod_limbs = 2 * slen
  total = prod_limbs + nlimbs + 1
  prod = __nt_mersenne_ws_get(total)
  owned = 0
  if prod == 0
    prod = raw_malloc(total * 8)
    owned = 1
  ccall_nobox("w_rt_bigint_sqr_dispatch", prod ## i64, slimbs ## i64, slen ## i64)
  res = __nt_mersenne_reduce_product_limbs(prod, 2 * slen, p, prod + prod_limbs * 8)
  if owned != 0
    raw_free(prod)
  raw_free(sc)
  res

-> __nt_mersenne_has_u64_factor(p) (i64) i64
  if __rt_ult64(p, 65536) != 0 || __rt_ult64(9223372036854775807, p) != 0
    return 0
  step = p << 1
  max_q = 1099511627776
  if __rt_ult64(max_q, step + 1) != 0
    return 0
  limit = __rt_udiv64(max_q - 1, step)
  if __rt_ult64(100000, limit) != 0
    limit = 100000
  k = 1
  while __rt_ule64(k, limit) != 0
    q = step * k + 1
    rem8 = q & 7
    if rem8 == 1 || rem8 == 7
      if __nt_prime_powmod_u64(2, p, q) == 1
        return 1
    k += 1
  0

-> __nt_prime_test_lucas_lehmer(n_wv, p) (i64 i64) i64
  if p == 2
    return 1
  if __nt_prime_test_u64(p) == 0
    return 0
  if __nt_mersenne_has_u64_factor(p) != 0
    return 0
  zero = __rt_box_int(0)
  two = __rt_box_int(2)
  s = __rt_box_int(4)
  i = 0
  while __rt_ult64(i, p - 2) != 0
    r = __nt_mersenne_square_mod(s, p)
    s = ccall_nobox("w_sub", r ## i64, two ## i64) ## i64
    if (ccall_nobox("w_lt", s ## i64, zero ## i64) ## i64) == 2
      s = ccall_nobox("w_add", s ## i64, n_wv ## i64) ## i64
    i += 1
  (ccall_nobox("w_eq", s ## i64, zero ## i64) ## i64) == 2 ? 1 : 0

-> __nt_bigint_prime_q(r_wv) (i64) i64
  Tungsten.export!("w_bigint_prime_q")
  if (ccall_nobox("w_lt", r_wv ## i64, __rt_box_int(2) ## i64) ## i64) == 2
    return 1
  b = __nt_as_bigint(r_wv)
  bs = raw_load_i32(b, 4)
  alen = bs < 0 ? (0 - bs) : bs
  if alen <= 1
    return __nt_prime_test_u64(raw_load_u64(b + 16, 0)) != 0 ? 2 : 1
  p = __nt_mersenne_exponent(b + 16, alen)
  if p != 0
    return __nt_prime_test_lucas_lehmer(r_wv, p) != 0 ? 2 : 1
  if __nt_proth_shape(b + 16, alen) != 0
    pr = __nt_prime_test_proth(r_wv)
    if pr >= 0
      return pr != 0 ? 2 : 1
  __nt_prime_test_bigint(r_wv) != 0 ? 2 : 1

# ---- Sliding-Window Modular Exponentiation (bigint_powmod_any) ----

-> __nt_powm_bit(limbs, len, i) (i64 i64 i64) i64
  limb = i >> 6
  if limb >= len
    return 0
  __rt_lshr64(raw_load_u64(limbs, limb * 8), i & 63) & 1

-> __nt_powm_bits(limbs, len, lo, cnt) (i64 i64 i64 i64) i64
  v = 0
  j = cnt - 1
  while j >= 0
    v = (v << 1) | __nt_powm_bit(limbs, len, lo + j)
    j -= 1
  v

-> __nt_powm_window_bits(eb) (i64) i64
  if eb < 7
    return 1
  if eb < 25
    return 2
  if eb < 81
    return 3
  if eb < 241
    return 4
  if eb < 673
    return 5
  if eb < 1793
    return 6
  if eb < 4609
    return 7
  8

-> __nt_powm_table_rows_used(el, elen, eb, wbits) (i64 i64 i64 i64) i64
  maxidx = 0
  i = eb - 1
  while i >= 0
    if __nt_powm_bit(el, elen, i) == 0
      i -= 1
    else
      l = i - wbits + 1
      if l < 0
        l = 0
      while __nt_powm_bit(el, elen, l) == 0
        l += 1
      idx = __nt_powm_bits(el, elen, l, i - l + 1) >> 1
      if idx > maxidx
        maxidx = idx
      i = l - 1
  maxidx + 1

-> __nt_box_u64_res(res) (i64) i64
  if __rt_ule64(res, 140737488355327) != 0
    return __rt_box_int(res)
  (ccall_nobox("w_rt_bigint_from_u64", res ## i64) ## i64) + 0

-> __nt_powmod_u64_odd(b0, el, elen, eb, n) (i64 i64 i64 i64 i64) i64
  if b0 == 0
    return __rt_box_int(0)
  if b0 == 1
    return __rt_box_int(1)
  inv = __nt_mont_ninv(n)
  one_m = __rt_urem64(0 - n, n)
  bm = 0
  if b0 == 2
    bm = __rt_ule64(n - one_m, one_m) != 0 ? (one_m - (n - one_m)) : (one_m + one_m)
  elsif __rt_lshr64(b0 | one_m, 32) == 0
    bm = __rt_urem64(b0 * one_m, n)
  else
    r2 = __rt_mulmod_u64(one_m, one_m, n)
    bm = __nt_mont_mul_sub(b0, r2, n, inv)
  wbits = __nt_powm_window_bits(eb)
  if wbits > 6
    wbits = 6
  tcount = 1 << (wbits - 1)
  tbl = raw_malloc(256)
  raw_store_u64(tbl, 0, bm)
  if tcount > 1
    b2 = __nt_mont_mul_sub(bm, bm, n, inv)
    t = 1
    while t < tcount
      raw_store_u64(tbl, t * 8, __nt_mont_mul_sub(raw_load_u64(tbl, (t - 1) * 8), b2, n, inv))
      t += 1
  i = eb - 1
  l0 = i - wbits + 1
  if l0 < 0
    l0 = 0
  while __nt_powm_bit(el, elen, l0) == 0
    l0 += 1
  x = raw_load_u64(tbl, (__nt_powm_bits(el, elen, l0, i - l0 + 1) >> 1) * 8)
  i = l0 - 1
  while i >= 0
    if __nt_powm_bit(el, elen, i) == 0
      x = __nt_mont_mul_sub(x, x, n, inv)
      i -= 1
    else
      l = i - wbits + 1
      if l < 0
        l = 0
      while __nt_powm_bit(el, elen, l) == 0
        l += 1
      cnt = i - l + 1
      s = 0
      while s < cnt
        x = __nt_mont_mul_sub(x, x, n, inv)
        s += 1
      x = __nt_mont_mul_sub(x, raw_load_u64(tbl, (__nt_powm_bits(el, elen, l, cnt) >> 1) * 8), n, inv)
      i = l - 1
  raw_free(tbl)
  __nt_box_u64_res(__nt_mont_mul_sub(x, 1, n, inv))

-> __nt_powm_mont_enter(out, x, k, n) (i64 i64 i64 i64) i64
  xl = k
  while xl > 0 && raw_load_u64(x, (xl - 1) * 8) == 0
    xl -= 1
  if xl == 0
    raw_memset(out, 0, k * 8)
    return 0
  u = raw_calloc(k + xl, 8)
  raw_memcpy(u + k * 8, x, xl * 8)
  rem_slot = raw_calloc(1, 8)
  __bdiv_mag_divmod(u, k + xl, n, k, 0, rem_slot)
  raw_free(u)
  rem = raw_load_u64(rem_slot, 0)
  raw_free(rem_slot)
  rs = raw_load_i32(rem, 4)
  rl = rs < 0 ? (0 - rs) : rs
  if rl > 0
    raw_memcpy(out, rem + 16, rl * 8)
  if rl < k
    raw_memset(out + rl * 8, 0, (k - rl) * 8)
  ccall_nobox("w_rt_bigint_backing_free", rem ## i64)
  0

-> __nt_powm_mont_sqr_raw(out, a, k, n, np0, mip, t_buf) (i64 i64 i64 i64 i64 i64 i64) i64
  ccall_nobox("w_rt_bigint_sqr_dispatch", t_buf ## i64, a ## i64, k ## i64)
  raw_store_u64(t_buf, 2 * k * 8, 0)
  raw_store_u64(t_buf, (2 * k + 1) * 8, 0)
  if mip != 0
    return __nt_powm_redc_mullo(out, t_buf, n, k, mip, t_buf + (2 * k + 2) * 8)
  __nt_mont_sos_redc(out, t_buf, n, k, np0)

-> __nt_powm_mont_mul_raw(out, a, b, blen, k, n, np0, mip, t_buf) (i64 i64 i64 i64 i64 i64 i64 i64 i64) i64
  bt = blen
  while bt > 0 && raw_load_u64(b, (bt - 1) * 8) == 0
    bt -= 1
  if bt == 0
    raw_memset(out, 0, k * 8)
    return 0
  ccall_nobox("w_rt_bigint_mul_dispatch", t_buf ## i64, a ## i64, k ## i64, b ## i64, bt ## i64)
  raw_memset(t_buf + (k + bt) * 8, 0, (2 * k + 2 - (k + bt)) * 8)
  if mip != 0
    return __nt_powm_redc_mullo(out, t_buf, n, k, mip, t_buf + (2 * k + 2) * 8)
  __nt_mont_sos_redc(out, t_buf, n, k, np0)

-> __nt_powm_mont_exit_raw(out, x, k, n, np0, mip, t_buf) (i64 i64 i64 i64 i64 i64 i64) i64
  raw_memcpy(t_buf, x, k * 8)
  raw_memset(t_buf + k * 8, 0, (k + 2) * 8)
  if mip != 0
    return __nt_powm_redc_mullo(out, t_buf, n, k, mip, t_buf + (2 * k + 2) * 8)
  __nt_mont_sos_redc(out, t_buf, n, k, np0)

-> __nt_fermat_prime_exp?(ml, mlen, el, elen) (i64 i64 i64 i64) i64
  if mlen != 4 || elen != 4
    return 0
  m0 = raw_load_u64(ml, 0)
  m1 = raw_load_u64(ml, 8)
  m2 = raw_load_u64(ml, 16)
  m3 = raw_load_u64(ml, 24)
  if raw_load_u64(el, 0) != m0 - 1 || raw_load_u64(el, 8) != m1 || raw_load_u64(el, 16) != m2 || raw_load_u64(el, 24) != m3
    return 0
  # BN254 base-field prime or secp256k1 base-field prime
  if m0 == 4332616871279656263 && m1 == -7529618673698878835 && m2 == -5165551799280519075 && m3 == 3486998266802970665
    return 1
  if m0 == -4294968273 && m1 == -1 && m2 == -1 && m3 == -1
    return 1
  0

-> __nt_bigint_powmod_any(base, expv, modv) (i64 i64 i64) i64
  Tungsten.export!("bigint_powmod_any")
  if __nt_is_integer_any?(base) == 0 || __nt_is_integer_any?(expv) == 0 || __nt_is_integer_any?(modv) == 0
    ccall_nobox("w_rt_die", __alg_non_sso_data_ptr(wvalue_bits("modpow: integer operands required")) ## i64)
  sc = raw_calloc(1, 320)
  el = __nt_integer_limbs(expv, sc, sc + 16)
  le = raw_load_u64(sc, 16)
  if le < 0
    raw_free(sc)
    ccall_nobox("w_rt_die", __alg_non_sso_data_ptr(wvalue_bits("modpow: negative exponent")) ## i64)
  ml = __nt_integer_limbs(modv, sc + 32, sc + 48)
  lm = raw_load_u64(sc, 48)
  mabs = lm < 0 ? (0 - lm) : lm
  if mabs == 0
    raw_free(sc)
    ccall_nobox("w_rt_die", __alg_non_sso_data_ptr(wvalue_bits("modpow: modulus must be nonzero")) ## i64)
  if mabs == 1 && raw_load_u64(ml, 0) == 1
    raw_free(sc)
    return __rt_box_int(0)
  eb = __nt_mag_bit_length(el, le)
  if eb == 0
    raw_free(sc)
    return __rt_box_int(1)

  bl = __nt_integer_limbs(base, sc + 64, sc + 80)
  lb = raw_load_u64(sc, 80)
  bneg = lb < 0 ? 1 : 0
  babs = bneg != 0 ? (0 - lb) : lb

  one = __rt_box_int(1)
  if base == one
    raw_free(sc)
    return one
  if base == __rt_box_int(-1)
    if (raw_load_u64(el, 0) & 1) == 0
      raw_free(sc)
      return one
    if mabs == 1
      m0_m1 = raw_load_u64(ml, 0) - 1
      raw_free(sc)
      return __nt_box_u64_res(m0_m1)
    minus_one = ccall_nobox("w_rt_bigint_alloc_raw_hot", mabs ## i64) ## i64
    raw_memcpy(minus_one + 16, ml, mabs * 8)
    borrow = 1
    i = 0
    while i < mabs && borrow != 0
      before = raw_load_u64(minus_one + 16, i * 8)
      raw_store_u64(minus_one + 16, i * 8, before - borrow)
      borrow = __rt_ult64(before, borrow)
      i += 1
    raw_store_u32(minus_one, 4, mabs)
    raw_free(sc)
    return (ccall_nobox("w_rt_bigint_normalize", minus_one ## i64) ## i64) + 0
  if expv == one && bneg == 0 && (babs < mabs || (babs == mabs && __rt_sext32(ccall_nobox("w_rt_mag_cmp", bl ## i64, babs ## i64, ml ## i64, mabs ## i64) ## i64) < 0))
    if __rt_is_bigint?(base) != 0
      __nt_bigint_mark_shared(__nt_as_bigint(base))
    raw_free(sc)
    return base

  if mabs == 1
    n = raw_load_u64(ml, 0)
    b0 = babs == 1 ? (__rt_ult64(raw_load_u64(bl, 0), n) != 0 ? raw_load_u64(bl, 0) : __rt_urem64(raw_load_u64(bl, 0), n)) : (babs > 0 ? __bdiv_mag_mod_single(bl, babs, n) : 0)
    if bneg != 0 && b0 != 0
      b0 = n - b0
    if (n & 1) != 0
      res1 = __nt_powmod_u64_odd(b0, el, le, eb, n)
      raw_free(sc)
      return res1

  r0v = base
  if babs >= mabs
    r0v = __bdiv_mod_any(base, modv)
  rl0 = __nt_integer_limbs(r0v, sc + 96, sc + 112)
  lr = raw_load_u64(sc, 112)
  rneg = lr < 0 ? 1 : 0
  rabs = rneg != 0 ? (0 - lr) : lr
  if rabs == 0
    if r0v != base && __rt_is_bigint?(r0v) != 0
      ccall_nobox("w_rt_bigint_release_if_live", __nt_as_bigint(r0v) ## i64)
    raw_free(sc)
    return __rt_box_int(0)

  if __nt_fermat_prime_exp?(ml, mabs, el, le) != 0
    if r0v != base && __rt_is_bigint?(r0v) != 0
      ccall_nobox("w_rt_bigint_release_if_live", __nt_as_bigint(r0v) ## i64)
    raw_free(sc)
    return one

  mposb = 0
  modmag = modv
  if lm < 0
    if mabs == 1 && __rt_ule64(raw_load_u64(ml, 0), 140737488355327) != 0
      modmag = __rt_box_int(raw_load_u64(ml, 0))
    else
      mposb = ccall_nobox("w_rt_bigint_alloc", mabs ## i64) ## i64
      raw_memcpy(mposb + 16, ml, mabs * 8)
      raw_store_u32(mposb, 4, mabs)
      modmag = __nt_box_bigint(mposb)

  ctx = sc + 128
  odd_mod = (raw_load_u64(ml, 0) & 1) != 0 ? 1 : 0
  __nt_modctx_init(ctx, modmag, odd_mod != 0 ? 384 : 0, (odd_mod != 0 && mabs >= 3) ? 1 : 0)
  k = raw_load_u64(ctx, 24)
  cap = k + 2
  wbits = __nt_powm_window_bits(eb)
  tcount = 1 << (wbits - 1)
  elen = le
  tused = __nt_powm_table_rows_used(el, elen, eb, wbits)

  if raw_load_u64(ctx, 104) != 0 && k >= 3
    nl = __nt_integer_limbs(raw_load_u64(ctx, 0), sc + 288, sc + 304)
    np0 = raw_load_u64(ctx, 112)
    t_buf = raw_load_u64(ctx, 32)
    use_mullo = (k >= 48 && (k & 1) == 0) ? 1 : 0
    lad_limbs = (tcount + 1 + use_mullo) * k
    arena = raw_malloc(lad_limbs * 8)
    x = arena + tcount * k * 8
    mip = 0
    if use_mullo != 0
      mip = arena + (tcount + 1) * k * 8
      __nt_mont_ninv_k(mip, nl, k, np0, t_buf)
    if rneg != 0
      raw_memcpy(x, ml, k * 8)
      __nt_prime_sub_mag_inplace(x, k, rl0, rabs)
    else
      if rabs > 0
        raw_memcpy(x, rl0, rabs * 8)
      if rabs < k
        raw_memset(x + rabs * 8, 0, (k - rabs) * 8)
    if r0v != base && __rt_is_bigint?(r0v) != 0
      ccall_nobox("w_rt_bigint_release_if_live", __nt_as_bigint(r0v) ## i64)
    __nt_powm_mont_enter(arena, x, k, nl)
    if tused > 1
      __nt_powm_mont_sqr_raw(x, arena, k, nl, np0, mip, t_buf)
      t = 1
      while t < tused
        __nt_powm_mont_mul_raw(arena + t * k * 8, arena + (t - 1) * k * 8, x, k, k, nl, np0, mip, t_buf)
        t += 1
    i = eb - 1
    l0 = i - wbits + 1
    if l0 < 0
      l0 = 0
    while __nt_powm_bit(el, elen, l0) == 0
      l0 += 1
    seed = arena + (__nt_powm_bits(el, elen, l0, i - l0 + 1) >> 1) * k * 8
    raw_memcpy(x, seed, k * 8)
    i = l0 - 1
    while i >= 0
      if __nt_powm_bit(el, elen, i) == 0
        __nt_powm_mont_sqr_raw(x, x, k, nl, np0, mip, t_buf)
        i -= 1
      else
        l = i - wbits + 1
        if l < 0
          l = 0
        while __nt_powm_bit(el, elen, l) == 0
          l += 1
        cnt = i - l + 1
        s = 0
        while s < cnt
          __nt_powm_mont_sqr_raw(x, x, k, nl, np0, mip, t_buf)
          s += 1
        row = arena + (__nt_powm_bits(el, elen, l, cnt) >> 1) * k * 8
        __nt_powm_mont_mul_raw(x, x, row, k, k, nl, np0, mip, t_buf)
        i = l - 1
    __nt_powm_mont_exit_raw(x, x, k, nl, np0, mip, t_buf)
    rl2 = k
    while rl2 > 0 && raw_load_u64(x, (rl2 - 1) * 8) == 0
      rl2 -= 1
    result = 0
    if rl2 == 0
      result = __rt_box_int(0)
    elsif rl2 == 1 && __rt_ule64(raw_load_u64(x, 0), 140737488355327) != 0
      result = __rt_box_int(raw_load_u64(x, 0))
    else
      rb = ccall_nobox("w_rt_bigint_alloc", rl2 ## i64) ## i64
      raw_memcpy(rb + 16, x, rl2 * 8)
      raw_store_u32(rb, 4, rl2)
      result = (ccall_nobox("w_rt_bigint_normalize", rb ## i64) ## i64) + 0
    raw_free(arena)
    __nt_modctx_fini(ctx)
    if mposb != 0
      ccall_nobox("w_rt_bigint_backing_free", mposb ## i64)
    raw_free(sc)
    return result

  # General Barrett / small-k Montgomery fallback
  xbuf = ccall_nobox("w_rt_bigint_alloc", cap ## i64) ## i64
  gg = ccall_nobox("w_rt_bigint_alloc", cap ## i64) ## i64
  tbl = raw_malloc(tcount * 8)
  t = 0
  while t < tcount
    raw_store_u64(tbl, t * 8, ccall_nobox("w_rt_bigint_alloc", cap ## i64) ## i64)
    t += 1
  if rneg != 0
    raw_memcpy(xbuf + 16, ml, k * 8)
    raw_store_u32(xbuf, 4, __nt_prime_sub_mag_inplace(xbuf + 16, k, rl0, rabs))
  else
    if rabs > 0
      raw_memcpy(xbuf + 16, rl0, rabs * 8)
    raw_store_u32(xbuf, 4, rabs)
  if r0v != base && __rt_is_bigint?(r0v) != 0
    ccall_nobox("w_rt_bigint_release_if_live", __nt_as_bigint(r0v) ## i64)

  tbl0 = raw_load_u64(tbl, 0)
  if raw_load_u64(ctx, 104) != 0
    raw_store_u32(tbl0, 4, __nt_modctx_mul_bigint_into(tbl0, ctx, xbuf, raw_load_u64(ctx, 120)))
  else
    __nt_copy_bigint_into(tbl0, xbuf)
  if tused > 1
    raw_store_u32(gg, 4, __nt_modctx_sqr_bigint_into(gg, ctx, tbl0))
    t = 1
    while t < tused
      ti = raw_load_u64(tbl, t * 8)
      raw_store_u32(ti, 4, __nt_modctx_mul_bigint_into(ti, ctx, raw_load_u64(tbl, (t - 1) * 8), gg))
      t += 1

  i = eb - 1
  l0 = i - wbits + 1
  if l0 < 0
    l0 = 0
  while __nt_powm_bit(el, elen, l0) == 0
    l0 += 1
  __nt_copy_bigint_into(xbuf, raw_load_u64(tbl, (__nt_powm_bits(el, elen, l0, i - l0 + 1) >> 1) * 8))
  i = l0 - 1
  while i >= 0
    if __nt_powm_bit(el, elen, i) == 0
      raw_store_u32(xbuf, 4, __nt_modctx_sqr_bigint_into(xbuf, ctx, xbuf))
      i -= 1
    else
      l = i - wbits + 1
      if l < 0
        l = 0
      while __nt_powm_bit(el, elen, l) == 0
        l += 1
      cnt = i - l + 1
      s = 0
      while s < cnt
        raw_store_u32(xbuf, 4, __nt_modctx_sqr_bigint_into(xbuf, ctx, xbuf))
        s += 1
      raw_store_u32(xbuf, 4, __nt_modctx_mul_bigint_into(xbuf, ctx, xbuf, raw_load_u64(tbl, (__nt_powm_bits(el, elen, l, cnt) >> 1) * 8)))
      i = l - 1

  if raw_load_u64(ctx, 104) != 0
    raw_store_u64(gg + 16, 0, 1)
    raw_store_u32(gg, 4, 1)
    raw_store_u32(xbuf, 4, __nt_modctx_mul_bigint_into(xbuf, ctx, xbuf, gg))

  rl2 = raw_load_i32(xbuf, 4)
  result = 0
  if rl2 == 0
    result = __rt_box_int(0)
  elsif rl2 == 1 && __rt_ule64(raw_load_u64(xbuf + 16, 0), 140737488355327) != 0
    result = __rt_box_int(raw_load_u64(xbuf + 16, 0))
  else
    rb = ccall_nobox("w_rt_bigint_alloc", rl2 ## i64) ## i64
    raw_memcpy(rb + 16, xbuf + 16, rl2 * 8)
    raw_store_u32(rb, 4, rl2)
    result = (ccall_nobox("w_rt_bigint_normalize", rb ## i64) ## i64) + 0

  ccall_nobox("w_rt_bigint_backing_free", xbuf ## i64)
  ccall_nobox("w_rt_bigint_backing_free", gg ## i64)
  t = 0
  while t < tcount
    ccall_nobox("w_rt_bigint_backing_free", raw_load_u64(tbl, t * 8) ## i64)
    t += 1
  raw_free(tbl)
  __nt_modctx_fini(ctx)
  if mposb != 0
    ccall_nobox("w_rt_bigint_backing_free", mposb ## i64)
  raw_free(sc)
  result

# Native Tungsten AKS primality test & deterministic u64 Miller-Rabin fallback
# Replaces runtime/aks.c (__w_prime_aks_u64).

-> __aks_mod_mul(a, b, m) (u64 u64 u64) u64
  (((a ## u128) * (b ## u128)) % (m ## u128)) ## u64

-> __aks_mod_pow(base, exp, m) (u64 u64 u64) u64
  result = 1 ## u64
  value = (base % m) ## u64
  power = exp ## u64
  while power > 0
    if (power & 1) != 0
      result = __aks_mod_mul(result, value, m)
    value = __aks_mod_mul(value, value, m)
    power = power >> 1
  result

-> __aks_gcd(a, b) (u64 u64) u64
  x = a ## u64
  y = b ## u64
  while y != 0
    tmp = (x % y) ## u64
    x = y
    y = tmp
  x

-> __aks_bit_length(v) (u64) u64
  if v == 0
    return 0 ## u64
  (64 - clz(v)) ## u64

-> __aks_pow_cmp(base, exp, target) (u64 u64 u64) i64
  value = 1 ## u64
  lim = (target / base) ## u64
  i = 0 ## u64
  while i < exp
    if value > lim
      return 1
    value = (value * base) ## u64
    i += 1
  if value == target
    return 0
  value < target ? -1 : 1

-> __aks_is_perfect_power(n) (u64) i64
  if n < 4
    return 0
  max_exp = __aks_bit_length(n)
  exp = 2 ## u64
  half_n = (n >> 1) ## u64
  while exp <= max_exp
    low = 2 ## u64
    high = 2 ## u64
    while __aks_pow_cmp(high, exp, n) < 0
      if high > half_n
        high = n
        break
      high = (high << 1) ## u64
    while low <= high
      mid = (low + ((high - low) >> 1)) ## u64
      cmp = __aks_pow_cmp(mid, exp, n)
      if cmp == 0
        return 1
      if cmp < 0
        low = mid + 1
      else
        if mid == 0
          break
        high = mid - 1
    exp += 1
  0

-> __aks_mult_order_gt_bound(n, r, bound) (u64 u64 u64) i64
  if __aks_gcd(n, r) != 1
    return 0
  n_mod_r = (n % r) ## u64
  cur = 1 ## u64
  k = 1 ## u64
  while k <= bound
    cur = __aks_mod_mul(cur, n_mod_r, r)
    if cur == 1
      return 0
    k += 1
  1

-> __aks_find_r(n, bound) (u64 u64) u64
  r = 2 ## u64
  while r < 65536
    if __aks_mult_order_gt_bound(n, r, bound) != 0
      return r
    r += 1
  0 ## u64

-> __aks_euler_phi(n) (u64) u64
  result = n ## u64
  rem = n ## u64
  p = 2 ## u64
  while p * p <= rem
    if (rem % p) == 0
      while (rem % p) == 0
        rem = (rem / p) ## u64
      result = (result - (result / p)) ## u64
    p += 1
  if rem > 1
    result = (result - (result / rem)) ## u64
  result

-> __aks_poly_mul_mod(lhs, rhs, r, m, out) (i64 i64 u64 u64 i64) i64
  raw_memset(out, 0, (r * 8) ## i64)
  i = 0 ## u64
  while i < r
    li = raw_load_u64(lhs, (i * 8) ## i64) ## u64
    if li != 0
      j = 0 ## u64
      while j < r
        rj = raw_load_u64(rhs, (j * 8) ## i64) ## u64
        if rj != 0
          idx = (i + j) ## u64
          if idx >= r
            idx = (idx - r) ## u64
          term = __aks_mod_mul(li, rj, m)
          off = (idx * 8) ## i64
          prev = raw_load_u64(out, off) ## u64
          sum = (((prev ## u128) + (term ## u128)) % (m ## u128)) ## u64
          raw_store_u64(out, off, sum ## i64)
        j += 1
    i += 1
  1

-> __aks_poly_pow_x_plus_a(n, a, r, out) (u64 u64 u64 i64) i64
  bytes = (r * 8) ## i64
  result = raw_calloc(r ## i64, 8)
  base = raw_calloc(r ## i64, 8)
  tmp = raw_calloc(r ## i64, 8)
  if result == 0 || base == 0 || tmp == 0
    raw_free(result)
    raw_free(base)
    raw_free(tmp)
    return 0
  raw_store_u64(result, 0, (1 % n) ## i64)
  raw_store_u64(base, 0, (a % n) ## i64)
  idx1 = ((1 % r) * 8) ## i64
  b1 = raw_load_u64(base, idx1) ## u64
  raw_store_u64(base, idx1, ((b1 + 1) % n) ## i64)

  exp = n ## u64
  while exp > 0
    if (exp & 1) != 0
      __aks_poly_mul_mod(result, base, r, n, tmp)
      sw = result
      result = tmp
      tmp = sw
    exp = exp >> 1
    if exp > 0
      __aks_poly_mul_mod(base, base, r, n, tmp)
      sw2 = base
      base = tmp
      tmp = sw2

  raw_memcpy(out, result, bytes)
  raw_free(result)
  raw_free(base)
  raw_free(tmp)
  1

-> __aks_congruence_holds(n, a, r) (u64 u64 u64) i64
  lhs = raw_calloc(r ## i64, 8)
  rhs = raw_calloc(r ## i64, 8)
  if lhs == 0 || rhs == 0
    raw_free(lhs)
    raw_free(rhs)
    return 0
  ok = __aks_poly_pow_x_plus_a(n, a, r, lhs)
  if ok == 0
    raw_free(lhs)
    raw_free(rhs)
    return 0
  raw_store_u64(rhs, 0, (a % n) ## i64)
  idx = ((n % r) * 8) ## i64
  prev = raw_load_u64(rhs, idx) ## u64
  raw_store_u64(rhs, idx, ((prev + 1) % n) ## i64)
  same = raw_memcmp(lhs, rhs, (r * 8) ## i64) == 0 ? 1 : 0
  raw_free(lhs)
  raw_free(rhs)
  same

-> __aks_mr_witness(a_in, d, s, n) (i64 u64 u64 u64) i64
  a_raw = a_in ## u64
  a = (a_raw % n) ## u64
  if a == 0
    return 1
  x = __aks_mod_pow(a, d, n)
  nm1 = (n - 1) ## u64
  if x == 1 || x == nm1
    return 1
  ri = 1 ## u64
  while ri < s
    x = __aks_mod_mul(x, x, n)
    if x == nm1
      return 1
    ri += 1
  0

-> __aks_is_prime_mr_u64(n) (u64) i64
  if n < 2
    return 0
  if n == 2 || n == 3 || n == 5 || n == 7 || n == 11 || n == 13 || n == 17 || n == 19 || n == 23 || n == 29 || n == 31 || n == 37
    return 1
  if (n % 2) == 0 || (n % 3) == 0 || (n % 5) == 0 || (n % 7) == 0 || (n % 11) == 0 || (n % 13) == 0 || (n % 17) == 0 || (n % 19) == 0 || (n % 23) == 0 || (n % 29) == 0 || (n % 31) == 0 || (n % 37) == 0
    return 0
  nm1 = (n - 1) ## u64
  s = cttz(nm1) ## u64
  d = (nm1 >> s) ## u64
  if __aks_mr_witness(2, d, s, n) == 0
    return 0
  if __aks_mr_witness(325, d, s, n) == 0
    return 0
  if __aks_mr_witness(9375, d, s, n) == 0
    return 0
  if __aks_mr_witness(28178, d, s, n) == 0
    return 0
  if __aks_mr_witness(450775, d, s, n) == 0
    return 0
  if __aks_mr_witness(9780504, d, s, n) == 0
    return 0
  if __aks_mr_witness(1795265022, d, s, n) == 0
    return 0
  1

-> __aks_isqrt_floor(x) (u64) u64
  if x <= 1
    return x
  r = x
  q = 1 ## u64
  while r > q
    r = ((r + q) >> 1) ## u64
    q = (x / r) ## u64
  r

-> __rt_prime_aks_u64(n) (u64) i64
  Tungsten.export!("__w_prime_aks_u64", "i32")
  if n < 2
    return 0
  if n == 2 || n == 3
    return 1
  if __aks_is_perfect_power(n) != 0
    return 0
  log2_n = __aks_bit_length(n)
  bound = (log2_n * log2_n) ## u64
  r = __aks_find_r(n, bound)
  if r == 0
    return __aks_is_prime_mr_u64(n)
  a = 2 ## u64
  while a <= r
    g = __aks_gcd(a, n)
    if g > 1 && g < n
      return 0
    a += 1
  if n <= r
    return 1
  phi_r = __aks_euler_phi(r)
  limit = __aks_isqrt_floor((phi_r * log2_n * log2_n) ## u64)
  if limit < 1
    limit = 1 ## u64
  a = 1 ## u64
  while a <= limit
    if __aks_congruence_holds(n, a, r) == 0
      return 0
    a += 1
  1


# ---- Boxed AKS wrapper & Range / Parity / Faulhaber Power-Sum Runtime ----

fn __w_prime_aks(n_wv) (i64) i64
  Tungsten.export!("__w_prime_aks")
  if __rt_is_int?(n_wv) != 0
    iv = __rt_unbox_int(n_wv)
    if iv < 2
      return 1
    return __rt_prime_aks_u64(iv ## u64) != 0 ? 2 : 1
  if __rt_is_bigint?(n_wv) != 0
    b = __nt_as_bigint(n_wv)
    sz = raw_load_i32(b, 4)
    if (n_wv & 1) != 0
      sz = 0 - sz
    if sz <= 0
      return 1
    if sz == 1
      return __rt_prime_aks_u64(raw_load_u64(b, 16) ## u64) != 0 ? 2 : 1
    return __nt_bigint_prime_q(n_wv)
  1

fn w_prime_count_u64_w(lo_wv, hi_wv) (i64 i64) i64
  Tungsten.export!("w_prime_count_u64_w")
  lo = __rt_unbox_int(lo_wv)
  hi = __rt_unbox_int(hi_wv)
  cnt = __nt_prime_count_u64(lo, hi)
  w_int(cnt)

fn w_parity_count_u64(lo, hi, want_even) (i64 i64 i64) i64
  Tungsten.export!("w_parity_count_u64")
  Tungsten.inline!
  if hi < lo
    return 0
  evens = (hi >> 1) - ((lo - 1) >> 1)
  want_even != 0 ? evens : (hi - lo + 1 - evens)

fn w_parity_count_u64_w(lo_wv, hi_wv, want_even_wv) (i64 i64 i64) i64
  Tungsten.export!("w_parity_count_u64_w")
  w_int(w_parity_count_u64(__rt_unbox_int(lo_wv), __rt_unbox_int(hi_wv), __rt_unbox_int(want_even_wv)))

fn __nt_binom_small(n, k_in) (i64 i64) i64
  Tungsten.inline!
  if k_in < 0 || k_in > n
    return 0
  k = k_in > (n - k_in) ? (n - k_in) : k_in
  r = 1
  i = 0
  while i < k
    r = (r * (n - i)) / (i + 1)
    i += 1
  r

fn __nt_faulhaber_i128(m, p) (i64 i64) i128
  if m <= 0
    return 0 ## i128
  s_buf = stack_alloc(1040) # 65 * 16 bytes
  m128 = m ## i128
  raw_store_u64(s_buf, 0, m)
  raw_store_u64(s_buf, 8, 0)
  q = 1
  while q <= p
    mp1 = m128 + (1 ## i128)
    term = 1 ## i128
    e = 0
    while e <= q
      term = term * mp1
      e += 1
    term = term - (1 ## i128)
    j = 0
    while j < q
      c = __nt_binom_small(q + 1, j) ## i128
      sj_lo = (raw_load_u64(s_buf, j * 16) ## u64) ## u128
      sj_hi = (raw_load_u64(s_buf, j * 16 + 8) ## u64) ## u128
      sj = (sj_lo | (sj_hi << 64)) ## i128
      term = term - c * sj
      j += 1
    sq = term / ((q + 1) ## i128)
    squ = sq ## u128
    raw_store_u64(s_buf, q * 16, (squ ## i64))
    raw_store_u64(s_buf, q * 16 + 8, ((squ >> 64) ## i64))
    q += 1
  sp_lo = (raw_load_u64(s_buf, p * 16) ## u64) ## u128
  sp_hi = (raw_load_u64(s_buf, p * 16 + 8) ## u64) ## u128
  (sp_lo | (sp_hi << 64)) ## i128

fn __nt_sum_pow_i128(lo, hi, p) (i64 i64 i64) i128
  if hi < lo
    return 0 ## i128
  total = 0 ## i128
  if lo <= -1
    b = hi < -1 ? hi : -1
    s = __nt_faulhaber_i128(0 - lo, p) - __nt_faulhaber_i128((0 - b) - 1, p)
    total = total + ((p & 1) == 0 ? s : (0 ## i128) - s)
  if p == 0 && lo <= 0 && hi >= 0
    total = total + (1 ## i128)
  if hi >= 1
    a = lo > 1 ? lo : 1
    total = total + (__nt_faulhaber_i128(hi, p) - __nt_faulhaber_i128(a - 1, p))
  total

fn __nt_faulhaber_big(m, p) (i64 i64) i64
  if m <= 0
    return __rt_box_int(0)
  s_buf = stack_alloc(520) # 65 * 8 bytes
  mv = w_int(m)
  one = __rt_box_int(1)
  raw_store_u64(s_buf, 0, mv)
  q = 1
  while q <= p
    mp1 = ccall_nobox("w_add", mv, one) ## i64
    term = one
    e = 0
    while e <= q
      term = ccall_nobox("w_mul", term, mp1) ## i64
      e += 1
    term = ccall_nobox("w_sub", term, one) ## i64
    j = 0
    while j < q
      c_wv = w_int(__nt_binom_small(q + 1, j))
      prod = ccall_nobox("w_mul", c_wv, raw_load_u64(s_buf, j * 8) ## i64) ## i64
      term = ccall_nobox("w_sub", term, prod) ## i64
      j += 1
    sq = ccall_nobox("w_div", term, w_int(q + 1)) ## i64
    raw_store_u64(s_buf, q * 8, sq)
    q += 1
  raw_load_u64(s_buf, p * 8)

fn __nt_sum_pow_big(lo, hi, p) (i64 i64 i64) i64
  if hi < lo
    return __rt_box_int(0)
  total = __rt_box_int(0)
  if lo <= -1
    b = hi < -1 ? hi : -1
    s = ccall_nobox("w_sub", __nt_faulhaber_big(0 - lo, p), __nt_faulhaber_big((0 - b) - 1, p)) ## i64
    if (p & 1) != 0
      s = ccall_nobox("w_sub", __rt_box_int(0), s) ## i64
    total = ccall_nobox("w_add", total, s) ## i64
  if p == 0 && lo <= 0 && hi >= 0
    total = ccall_nobox("w_add", total, __rt_box_int(1)) ## i64
  if hi >= 1
    a = lo > 1 ? lo : 1
    pos = ccall_nobox("w_sub", __nt_faulhaber_big(hi, p), __nt_faulhaber_big(a - 1, p)) ## i64
    total = ccall_nobox("w_add", total, pos) ## i64
  total

fn __nt_log2_f64_bits(xb) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %x = bitcast i64 %xb to double
      %r = call double @log2(double %x)
      %rb = bitcast double %r to i64
      ret i64 %rb
  IR

fn __nt_log2_f64(x) (f64) f64
  Tungsten.alwaysinline!
  raw_bits_to_f64(__nt_log2_f64_bits(raw_f64_to_bits(x) ## i64) ## u64)

fn w_range_pow_sum(lo, hi, power, parity) (i64 i64 i64 i64) i64
  Tungsten.export!("w_range_pow_sum")
  if hi < lo || power < 0 || power > 64
    return __rt_box_int(0)
  el = (lo & 1) != 0 ? (lo + 1) : lo
  eh = (hi & 1) != 0 ? (hi - 1) : hi
  have_even = eh >= el ? 1 : 0
  kl = el / 2
  kh = eh / 2
  neg_lo = lo == (-9223372036854775807 - 1) ? 9223372036854775807 : (0 - lo)
  max_abs = hi > neg_lo ? hi : neg_lo
  am = (max_abs ## f64) + ~2.0
  if am < ~2.0
    am = ~2.0
  if ((power + 1) ## f64) * __nt_log2_f64(am) < ~120.0
    res128 = 0 ## i128
    if parity == 0
      res128 = __nt_sum_pow_i128(lo, hi, power)
    else
      even128 = 0 ## i128
      if have_even != 0
        scale128 = (1 ## i128) << (power ## i128)
        even128 = scale128 * __nt_sum_pow_i128(kl, kh, power)
      res128 = parity == 1 ? even128 : (__nt_sum_pow_i128(lo, hi, power) - even128)
    lo64 = (res128 ## u128) ## i64
    hi64 = ((res128 >> (64 ## i128)) ## i64)
    return w_bigint_from_i128_parts(lo64, hi64)
  if parity == 0
    return __nt_sum_pow_big(lo, hi, power)
  even_sum = __rt_box_int(0)
  if have_even != 0
    scale = __rt_box_int(1)
    two = __rt_box_int(2)
    i = 0
    while i < power
      scale = ccall_nobox("w_mul", scale, two) ## i64
      i += 1
    even_sum = ccall_nobox("w_mul", scale, __nt_sum_pow_big(kl, kh, power)) ## i64
  if parity == 1
    return even_sum
  ccall_nobox("w_sub", __nt_sum_pow_big(lo, hi, power), even_sum) ## i64

fn w_range_pow_sum_w(lo_wv, hi_wv, power_wv, parity_wv) (i64 i64 i64 i64) i64
  Tungsten.export!("w_range_pow_sum_w")
  w_range_pow_sum(__rt_unbox_int(lo_wv), __rt_unbox_int(hi_wv), __rt_unbox_int(power_wv), __rt_unbox_int(parity_wv))

fn __nt_range_imm_try(start, stop, excl) (i64 i64 i64) i64
  Tungsten.alwaysinline!
  ex = excl != 0 ? 1 : 0
  # Base = W_TAG_PACKED | Location (7) << 45 | mode 11 << 43 = 0xFFFE_F800_0000_0000, the encoding the dispatch key
  # (type 0x08, Range) and the type name decode. The port first wrote 0xFFFE_C000_..., which is packed subtype 6
  # (an AST body reference): every `lo..hi` with a computed bound reported Array and had no Range methods (2026-12-06).
  # Mode 0: start in {0, 1}, end in [0, 2^40 - 1] (0xFFFF_FFFFFF)
  if (start == 0 || start == 1) && stop >= 0 && stop <= 0xFF_FFFF_FFFF
    return (0xFFFE_F800_0000_0000 ## i64) | ((start & 1) << 41) | (stop << 1) | ex
  # Mode 1 (bit 42): signed 20-bit start [-524288, 524287] and signed 21-bit end [-1048576, 1048575]
  if start >= -524288 && start <= 524287 && stop >= -1048576 && stop <= 1048575
    return (0xFFFE_FC00_0000_0000 ## i64) | ((start & 0xF_FFFF) << 22) | ((stop & 0x1F_FFFF) << 1) | ex
  0

fn w_range_imm_try_w(lo_wv, hi_wv, excl_wv) (i64 i64 i64) i64
  Tungsten.export!("w_range_imm_try_w")
  if __rt_is_int?(lo_wv) == 0 || __rt_is_int?(hi_wv) == 0
    return 0
  __nt_range_imm_try(__rt_unbox_int(lo_wv), __rt_unbox_int(hi_wv), (excl_wv != 0 && excl_wv != 1) ? 1 : 0)

fn w_range_make(from_v, to_v, exclusive) (i64 i64 i64) i64
  Tungsten.export!("w_range_make")
  imm = __nt_range_imm_try(from_v, to_v, exclusive)
  if imm != 0
    return imm
  arr = ccall_nobox("w_array_new_empty") ## i64
  cur = from_v
  # Large bounds require heap integers. Handle the inclusive endpoint
  # separately so a range ending at INT64_MAX cannot wrap and restart.
  while cur < to_v
    ccall_nobox("w_array_push", arr, w_int(cur))
    cur += 1
  if exclusive == 0 && cur == to_v
    ccall_nobox("w_array_push", arr, w_int(cur))
  arr

fn w_range_bound_i64(v) (i64) i64
  Tungsten.export!("w_range_bound_i64")
  if __nt_is_integer_any?(v) != 0
    return ccall_nobox("w_rt_integer_low_i64", v) ## i64
  # Check inline or heap Decimal (tag 0xFFFD subtype 0, or W_SUBTAG_DOMAIN=15 with W_DOMAIN_DECIMAL=0)
  is_dec = (((v ## u64) & 0xFFFF_C000_0000_0000) == 0xFFFD_0000_0000_0000) ? 1 : 0
  if is_dec == 0 && __rt_is_obj?(v) != 0 && (v & 15) == 15
    p_dom = v & -16
    if raw_load_u8(p_dom, 0) == 0 && (raw_load_u8(p_dom, 1) & 1) == 0
      is_dec = 1
  if is_dec != 0
    sc_buf = stack_alloc(16)
    ccall_nobox("w_rt_decimal_extract", v, sc_buf, sc_buf + 8)
    sig = raw_load_i64(sc_buf, 0)
    scale = raw_load_i32(sc_buf, 8)
    if scale >= 0
      res = sig
      i = 0
      while i < scale
        prod = (res ## i128) * (10 ## i128)
        if prod > (9223372036854775807 ## i128) || prod < ((-9223372036854775807 - 1) ## i128)
          w_raise_error_named(__alg_non_sso_data_ptr(wvalue_bits("TypeError")), __alg_non_sso_data_ptr(wvalue_bits("Range bound is too large to use as an integer")))
        res = (prod ## u128) ## i64
        i += 1
      return res
    w_raise_error_named(__alg_non_sso_data_ptr(wvalue_bits("TypeError")), __alg_non_sso_data_ptr(wvalue_bits("Range bound must be a whole number")))
  w_raise_error_named(__alg_non_sso_data_ptr(wvalue_bits("TypeError")), __alg_non_sso_data_ptr(wvalue_bits("Range bound must be an integer")))
  0

fn w_range_bound_i64_w(v) (i64) i64
  Tungsten.export!("w_range_bound_i64_w")
  w_int(w_range_bound_i64(v))
