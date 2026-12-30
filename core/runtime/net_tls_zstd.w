# Idiomatic Native Tungsten UDP, DNS, HTTP/1.1, HTTP/2, HTTP/3, TLS & Zstd Runtime
# Replaces runtime/runtime_udp.c, runtime/runtime_http.c, runtime/http2.c,
# runtime/http3.c, runtime/tls.c, runtime/tls_stub.c, runtime/slab_zstd.c,
# and runtime/slab_zstd_stub.c.

fn __net_dns_reply_cb_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_rt_dns_reply_cb to i64
      ret i64 %p
  IR

fn __net_http_conn_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_http_conn_goroutine_fn to i64
      ret i64 %p
  IR

fn __net_http_accept_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_http_accept_goroutine_fn to i64
      ret i64 %p
  IR

fn __net_http_worker_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_http_worker_thread_fn to i64
      ret i64 %p
  IR

fn __net_http_sigint_fn_addr(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_http_sigint_fn to i64
      ret i64 %p
  IR

fn __net_sext32(v) (i64) i64
  Tungsten.alwaysinline!
  ((v << 32) >> 32)

fn __net_zext32(v) (i64) i64
  Tungsten.alwaysinline!
  v & 0xFFFF_FFFF

fn __net_errno_get() i64
  Tungsten.alwaysinline!
  __rt_errno_val()

fn __net_errno_set(e) (i64) i64
  Tungsten.alwaysinline!
  ptr_store_u32(__ll_errno_ptr(0), (e & 0xFFFF_FFFF) ## u32)
  0

fn __net_bswap16(v) (i64) i64
  Tungsten.alwaysinline!
  (((v & 0xFF) << 8) | ((v >> 8) & 0xFF))

# ---- Platform Network & DNS Helpers ----

on macos
  fn __udp_af_inet6() i64
    30
  fn __udp_sol_socket() i64
    65535
  fn __udp_so_sndbuf() i64
    4097
  fn __udp_so_rcvbuf() i64
    4098
  fn __udp_is_retry_errno?(err) (i64) bool
    err == 35 || err == 55
  fn __udp_is_eagain?(err) (i64) bool
    err == 35
  fn __udp_is_econnrefused?(err) (i64) bool
    err == 61
  fn __udp_ss_family(ss) (i64) i64
    raw_load_u8(ss, 1) ## i64
  fn __udp_ai_addr_off() i64
    32
  fn __udp_set_nosigpipe(fd) (i64) i64
    one = stack_alloc(8)
    raw_store_u32(one, 0, 1)
    setsockopt(fd ## i32, 65535, 4130, one, 4)
    0
  fn __http_tune_accepted_plat(fd, sc) (i64, i64) i64
    setsockopt(fd ## i32, 65535, 4130, sc, 4)
    setsockopt(fd ## i32, 6, 8, sc, 4)
    raw_store_u32(sc, 4, 16384)
    setsockopt(fd ## i32, 6, 513, sc + 4, 4)
    0
  fn __http_so_reuseaddr() i64
    4
  fn __http_so_reuseport() i64
    512
  fn __http_ncpu_plat() i64
    n = sysconf(58)
    n > 0 ? n : 1
  fn __dns_lookup_plat(host_val, timeout_val) (i64, i64) i64
    __dns_lookup_darwin(host_val, timeout_val)
  fn __zstd_dlopen_plat() i64
    h = dlopen(w_rt_as_str(wvalue_bits("libzstd.dylib")), 5) ## i64
    if h == 0
      h = dlopen(w_rt_as_str(wvalue_bits("/opt/homebrew/lib/libzstd.dylib")), 5) ## i64
    if h == 0
      h = dlopen(w_rt_as_str(wvalue_bits("/usr/local/lib/libzstd.dylib")), 5) ## i64
    h

on linux
  fn __udp_af_inet6() i64
    10
  fn __udp_sol_socket() i64
    1
  fn __udp_so_sndbuf() i64
    7
  fn __udp_so_rcvbuf() i64
    8
  fn __udp_is_retry_errno?(err) (i64) bool
    err == 11 || err == 105
  fn __udp_is_eagain?(err) (i64) bool
    err == 11
  fn __udp_is_econnrefused?(err) (i64) bool
    err == 111
  fn __udp_ss_family(ss) (i64) i64
    raw_load_u16(ss, 0) ## i64
  fn __udp_ai_addr_off() i64
    24
  fn __udp_set_nosigpipe(fd) (i64) i64
    0
  fn __http_tune_accepted_plat(fd, sc) (i64, i64) i64
    raw_store_u32(sc, 4, 16384)
    setsockopt(fd ## i32, 6, 25, sc + 4, 4)
    0
  fn __http_so_reuseaddr() i64
    2
  fn __http_so_reuseport() i64
    15
  fn __http_ncpu_plat() i64
    n = sysconf(84)
    n > 0 ? n : 1
  fn __dns_lookup_plat(host_val, timeout_val) (i64, i64) i64
    __dns_lookup_posix(host_val)
  fn __zstd_dlopen_plat() i64
    h = dlopen(w_rt_as_str(wvalue_bits("libzstd.so.1")), 1) ## i64
    if h == 0
      h = dlopen(w_rt_as_str(wvalue_bits("libzstd.so")), 1) ## i64
    h

# ---- UDP Sockets (core/udp_socket.w) ----

fn __udp_raise_errno(what_cstr) (i64) i64
  err = __net_errno_get()
  es = ccall_nobox("strerror", err) ## i64
  elen = es != 0 ? strlen(es) : 0
  wlen = strlen(what_cstr)
  buf = malloc(wlen + elen + 32) ## i64
  raw_store_u64(buf, 0, 0x203A706475) # "udp: "
  memcpy(buf + 5, what_cstr, wlen)
  pos = 5 + wlen
  memcpy(buf + pos, w_rt_as_str(wvalue_bits(" failed (")), 9)
  pos += 9
  if elen > 0
    memcpy(buf + pos, es, elen)
    pos += elen
  raw_store_u8(buf, pos, 41)
  raw_store_u8(buf, pos + 1, 0)
  msg_wv = w_rt_string_n(buf, pos + 1)
  free(buf)
  w_raise(msg_wv)

fn __udp_fd(fd_val) (i64) i64
  fd = __wv_as_int(fd_val)
  if fd < 0 || fd > 0x7FFF_FFFF
    w_raise_cstr_msg("IOError: udp: socket is closed")
  fd

fn __udp_family(fd) (i64) i64
  ss = stack_alloc(144)
  memset(ss, 0, 144)
  raw_store_u32(ss, 128, 128)
  if __net_sext32(ccall_nobox("getsockname", fd, ss, ss + 128)) < 0
    __udp_raise_errno(w_rt_as_str(wvalue_bits("getsockname")))
  fam = __udp_ss_family(ss)
  af6 = __udp_af_inet6()
  fam == af6 ? af6 : 2

fn __udp_format_port(p, buf) (i64, i64) i64
  if p == 0
    raw_store_u8(buf, 0, 48)
    raw_store_u8(buf, 1, 0)
    return 1
  tmp = p
  cnt = 0
  while tmp > 0
    cnt += 1
    tmp /= 10
  pos = cnt - 1
  tmp = p
  while tmp > 0
    raw_store_u8(buf, pos, (48 + (tmp % 10)) ## u8)
    pos -= 1
    tmp /= 10
  raw_store_u8(buf, cnt, 0)
  cnt

fn __udp_resolve(family, host_wv, port_wv, passive, out_ss, out_len_ptr) (i64, i64, i64, i64, i64, i64) i64
  p = __wv_as_int(port_wv)
  if p < 0 || p > 65535
    w_raise_cstr_msg("ArgumentError: udp: port out of range")
  sc = stack_alloc(80)
  memset(sc, 0, 80)
  __udp_format_port(p, sc + 56)
  name_ptr = host_wv == 0 ? 0 : w_rt_as_str(host_wv)
  if name_ptr != 0 && raw_load_u8(name_ptr, 0) == 0
    name_ptr = 0
  if passive != 0
    raw_store_u32(sc, 0, 1)
  raw_store_u32(sc, 4, family ## u32)
  raw_store_u32(sc, 8, 2)
  err = __dns_resolve(name_ptr, sc + 56, sc, sc + 48, 0, 0, 0)
  res = ptr_load_u64(sc, 48) ## i64
  if err != 0 || res == 0
    # A short string may have moved to another worker's ring while parked.
    name_ptr = w_rt_as_str(host_wv) if name_ptr != 0
    gs = ccall_nobox("gai_strerror", err) ## i64
    glen = gs != 0 ? strlen(gs) : 0
    nlen = name_ptr != 0 ? strlen(name_ptr) : 1
    mbuf = malloc(nlen + glen + 64) ## i64
    memcpy(mbuf, w_rt_as_str(wvalue_bits("udp: cannot resolve ")), 20)
    mpos = 20 ## i64
    if name_ptr != 0
      memcpy(mbuf + mpos, name_ptr, nlen)
      mpos += nlen
    else
      raw_store_u8(mbuf, mpos, 42)
      mpos += 1
    raw_store_u8(mbuf, mpos, 32)
    raw_store_u8(mbuf, mpos + 1, 40)
    mpos += 2
    if glen > 0
      memcpy(mbuf + mpos, gs, glen)
      mpos += glen
    raw_store_u8(mbuf, mpos, 41)
    raw_store_u8(mbuf, mpos + 1, 0)
    mwv = w_rt_string_n(mbuf, mpos + 1)
    free(mbuf)
    w_raise(mwv)
  addrlen = raw_load_u32(res, 16) ## i64
  memcpy(out_ss, raw_load_u64(res, __udp_ai_addr_off()) ## i64, addrlen)
  raw_store_u32(out_len_ptr, 0, addrlen ## u32)
  freeaddrinfo(res)
  0

fn __udp_grow_buffer(fd, opt) (i64, i64) i64
  sc = stack_alloc(16)
  raw_store_u32(sc, 0, 0)
  raw_store_u32(sc, 8, 4)
  sol = __udp_sol_socket() ## i32
  if getsockopt(fd ## i32, sol, opt ## i32, sc, sc + 8) == 0 && raw_load_i32(sc, 0) >= 262144
    return 0
  raw_store_u32(sc, 0, 262144)
  setsockopt(fd ## i32, sol, opt ## i32, sc, 4)
  0

fn w_udp_open(family_val) (i64) i64
  Tungsten.export!("w_udp_open")
  __sandbox_gate(wvalue_bits("udp_socket"), 0)
  f = __wv_as_int(family_val)
  if f != 4 && f != 6
    w_raise_cstr_msg("ArgumentError: udp: family must be :ipv4 or :ipv6")
  dom = f == 6 ? __udp_af_inet6() : 2
  fd = __net_sext32(socket(dom ## i32, 2, 0) ## i64)
  if fd < 0
    __udp_raise_errno(w_rt_as_str(wvalue_bits("socket")))
  if w_rt_fd_set_nonblocking(fd) < 0
    saved = __net_errno_get()
    close(fd ## i32)
    __net_errno_set(saved)
    __udp_raise_errno(w_rt_as_str(wvalue_bits("nonblocking")))
  __sched_fcntl3(fd, 2, 1)
  __udp_grow_buffer(fd, __udp_so_sndbuf())
  __udp_grow_buffer(fd, __udp_so_rcvbuf())
  __udp_set_nosigpipe(fd)
  __wv_box_int(fd)

fn w_udp_bind(fd_val, host, port) (i64, i64, i64) i64
  Tungsten.export!("w_udp_bind")
  fd = __udp_fd(fd_val)
  ss = stack_alloc(144)
  memset(ss, 0, 144)
  __udp_resolve(__udp_family(fd), host, port, 1, ss, ss + 128)
  if bind(fd ## i32, ss, raw_load_u32(ss, 128)) < 0
    __udp_raise_errno(w_rt_as_str(wvalue_bits("bind")))
  0

fn w_udp_connect(fd_val, host, port) (i64, i64, i64) i64
  Tungsten.export!("w_udp_connect")
  fd = __udp_fd(fd_val)
  ss = stack_alloc(144)
  memset(ss, 0, 144)
  __udp_resolve(__udp_family(fd), host, port, 0, ss, ss + 128)
  slen = raw_load_u32(ss, 128)
  while connect(fd ## i32, ss, slen) < 0
    if __net_errno_get() != 4
      __udp_raise_errno(w_rt_as_str(wvalue_bits("connect")))
  0

fn __udp_send_impl(fd, data, to_ptr, to_len) (i64, i64, i64, i64) i64
  sc = stack_alloc(32)
  ptr = 0 ## i64
  len = 0 ## i64
  if __wv_is_array?(data) && WArrayMetaView.at(__wv_arr_ptr(data))$ebits == 8
    am = WArrayMetaView.at(__wv_arr_ptr(data))
    ptr = (am$slots ## i64) + (am$start ## i64)
    len = am$size ## i64
  else
    if !__wv_is_stringy?(data) && !__wv_is_rope?(data)
      w_raise_cstr_msg("TypeError: udp: send expects a String or ByteArray")
    d = __wv_is_rope?(data) ? w_rope_flatten(data) : data
    w_str_data(d, sc, sc + 8, sc + 16)
    ptr = ptr_load_u64(sc, 8) ## i64
    len = ptr_load_u64(sc, 16) ## i64
  while true
    n = to_ptr != 0 ? sendto(fd ## i32, ptr, len, 0, to_ptr, to_len ## u32) : send(fd ## i32, ptr, len, 0)
    if n >= 0
      return __wv_box_int(n)
    err = __net_errno_get()
    if err == 4
      next
    if __udp_is_retry_errno?(err)
      w_socket_park(fd, 2)
      next
    if __udp_is_econnrefused?(err)
      w_raise_cstr_msg("IOError: udp: send failed (connection refused)")
    __net_errno_set(err)
    __udp_raise_errno(w_rt_as_str(wvalue_bits("send")))
  0

fn w_udp_send(fd_val, data) (i64, i64) i64
  Tungsten.export!("w_udp_send")
  __udp_send_impl(__udp_fd(fd_val), data, 0, 0)

fn w_udp_send_to(fd_val, data, host, port) (i64, i64, i64, i64) i64
  Tungsten.export!("w_udp_send_to")
  fd = __udp_fd(fd_val)
  ss = stack_alloc(144)
  memset(ss, 0, 144)
  __udp_resolve(__udp_family(fd), host, port, 0, ss, ss + 128)
  __udp_send_impl(fd, data, ss, raw_load_u32(ss, 128) ## i64)

fn __udp_host_of(ss) (i64) i64
  fam = __udp_ss_family(ss)
  af6 = __udp_af_inet6()
  buf = stack_alloc(64)
  r = inet_ntop(fam ## i32, fam == af6 ? (ss + 8) : (ss + 4), buf, 64) ## i64
  r == 0 ? 0 : w_string(buf)

fn __udp_port_of(ss) (i64) i64
  __net_bswap16(raw_load_u16(ss, 2) ## i64)

fn __udp_recv_impl(fd_val, max_val, timeout_val, as_bytes_val, from_ss) (i64, i64, i64, i64, i64) i64
  fd = __udp_fd(fd_val)
  max_n = __wv_as_int(max_val)
  if max_n <= 0
    max_n = 65536
  if (max_n ## u64) > 0x7FFF_FFFF
    w_raise_cstr_msg("ArgumentError: udp: recv size exceeds the string length limit")
  timeout_ms = timeout_val == 0 ? 0 : __wv_as_int(timeout_val)
  as_bytes = (as_bytes_val != 0 && as_bytes_val != 1) ? 1 : 0
  deadline_ticks = timeout_ms > 0 ? w_rt_deadline_ticks_after_ms(timeout_ms) : 0
  ws = 0 ## i64
  buf = 0 ## i64
  if as_bytes != 0
    buf = malloc(max_n) ## i64
  else
    ws = malloc(16 + max_n + 1) ## i64
    buf = ws != 0 ? (ws + 16) : 0
  len_slot = stack_alloc(8)
  while true
    n = 0 ## i64
    if from_ss != 0
      raw_store_u32(len_slot, 0, 128)
      n = recvfrom(fd ## i32, buf, max_n, 0, from_ss, len_slot)
    else
      n = recv(fd ## i32, buf, max_n, 0)
    if n >= 0
      if as_bytes != 0
        out = w_bytes_from_data(buf, n)
        free(buf)
        return out
      return w_rt_socket_read_string(ws, n)
    err = __net_errno_get()
    if err == 4
      next
    if __udp_is_eagain?(err)
      parked = w_socket_park_until(fd, 1, deadline_ticks)
      if parked == 0 && deadline_ticks > 0 && __w_clock_ticks_raw() >= deadline_ticks
        free(as_bytes != 0 ? buf : ws)
        return 0
      next
    free(as_bytes != 0 ? buf : ws)
    if __udp_is_econnrefused?(err)
      w_raise_cstr_msg("IOError: udp: recv failed (connection refused)")
    __net_errno_set(err)
    __udp_raise_errno(w_rt_as_str(wvalue_bits("recv")))
  0

fn w_udp_recv(fd_val, max_val, timeout_val, as_bytes_val) (i64, i64, i64, i64) i64
  Tungsten.export!("w_udp_recv")
  __udp_recv_impl(fd_val, max_val, timeout_val, as_bytes_val, 0)

fn w_udp_recv_from(fd_val, max_val, timeout_val, as_bytes_val) (i64, i64, i64, i64) i64
  Tungsten.export!("w_udp_recv_from")
  from_ss = stack_alloc(136)
  memset(from_ss, 0, 136)
  data = __udp_recv_impl(fd_val, max_val, timeout_val, as_bytes_val, from_ss)
  if data == 0
    return 0
  out = w_array_new(65, 3)
  w_array_push(out, data)
  w_array_push(out, __udp_host_of(from_ss))
  w_array_push(out, __wv_box_int(__udp_port_of(from_ss)))
  out

fn w_udp_local_port(fd_val) (i64) i64
  Tungsten.export!("w_udp_local_port")
  fd = __udp_fd(fd_val)
  ss = stack_alloc(144)
  memset(ss, 0, 144)
  raw_store_u32(ss, 128, 128)
  if __net_sext32(ccall_nobox("getsockname", fd, ss, ss + 128)) < 0
    __udp_raise_errno(w_rt_as_str(wvalue_bits("getsockname")))
  __wv_box_int(__udp_port_of(ss))

fn w_udp_close(fd_val) (i64) i64
  Tungsten.export!("w_udp_close")
  fd = __wv_as_int(fd_val)
  if fd >= 0
    close(fd ## i32)
  0

# ---- System DNS Resolver (core/dns.w) ----

fn __dns_state_get() i64
  slot = __ll_dns_state_slot()
  p = raw_atomic_load_u64(slot) ## i64
  if p != 0
    return p
  nb = calloc(1, 320) ## i64
  if nb == 0
    return 0
  pthread_mutex_init(nb, 0)
  pthread_cond_init(nb + 64, 0)
  pthread_mutex_init(nb + 160, 0)
  pthread_cond_init(nb + 224, 0)
  if raw_atomic_cas_u64(slot, 0 ## u64, nb ## u64) != 0
    return nb
  pthread_cond_destroy(nb + 224)
  pthread_mutex_destroy(nb + 160)
  pthread_cond_destroy(nb + 64)
  pthread_mutex_destroy(nb)
  free(nb)
  raw_atomic_load_u64(slot) ## i64

# A process-wide FIFO for blocking name service calls. The DNSService
# connection has its own mutex. Never hold the queue lock during lookup.
# pool = dns_state + 160: mutex, cond, head, tail, outstanding, workers.
# Jobs hold only native data. In particular, w_rt_as_str can return an
# address in the submitting worker's short-string ring.
fn __dns_worker_address(dummy) (i64) i64
  ll <<~IR
    ; tungsten:alwaysinline
    entry:
      %p = ptrtoint ptr @__w_dns_worker to i64
      ret i64 %p
  IR

fn __dns_run(host, service, hints, result, query, end_ms) (i64 i64 i64 i64 i64 i64) i64
  on macos
    if query != 0
      return __dns_darwin_raw(host, query, end_ms)
  getaddrinfo(host, service, hints, result)

fn __w_dns_worker(pool) (i64) i64
  Tungsten.export!("__w_dns_worker", "ptr(ptr)")
  while true
    pthread_mutex_lock(pool)
    while raw_load_u64(pool, 128) == 0
      pthread_cond_wait(pool + 64, pool)
    job = raw_load_u64(pool, 128) ## i64
    following = raw_load_u64(job, 0)
    raw_store_u64(pool, 128, following)
    if following == 0
      raw_store_u64(pool, 136, 0)
    pthread_mutex_unlock(pool)
    fd = raw_load_i32(job, 16) ## i64
    if raw_atomic_load_u64(job + 8) == 0
      host = raw_load_u64(job, 32) ## i64
      service = raw_load_u64(job, 40) ## i64
      query = raw_load_u64(job, 56) ## i64
      end_ms = raw_load_u64(job, 64) ## i64
      rc = __dns_run(host, service, job + 72, job + 48, query, end_ms)
      raw_store_u64(job, 24, rc ## u64)
    pthread_mutex_lock(pool)
    raw_store_u64(pool, 144, raw_load_u64(pool, 144) - 1)
    pthread_mutex_unlock(pool)
    # Publish before waking. If the caller timed out, only this worker
    # can reclaim the request and any late getaddrinfo result.
    if raw_atomic_cas_u64(job + 8, 0 ## u64, 1 ## u64) == 0
      res = raw_load_u64(job, 48) ## i64
      if res != 0
        freeaddrinfo(res)
      free(job)
    # EOF stays readable even when completion beats registration. Closing
    # avoids a SIGPIPE race with a caller that has already timed out.
    close(fd ## i32)
  0

fn __dns_enqueue(pool, job, deadline) (i64 i64 i64) i64
  fds = stack_alloc(16)
  pthread_mutex_lock(pool)
  while raw_load_u64(pool, 144) >= 64
    pthread_mutex_unlock(pool)
    if __sched_deadline_expired?(deadline) != 0
      return -2
    w_goroutine_yield()
    pthread_mutex_lock(pool)
  count = raw_load_u64(pool, 144) ## i64
  workers = raw_load_u64(pool, 152) ## i64
  if workers < 4 && count >= workers
    if pthread_create(fds, 0, __dns_worker_address(0), pool) == 0
      pthread_detach(raw_load_u64(fds, 0) ## i64)
      raw_store_u64(pool, 152, (workers + 1) ## u64)
    elsif workers == 0
      pthread_mutex_unlock(pool)
      return -1
  if pipe(fds) != 0
    pthread_mutex_unlock(pool)
    return -1
  rd = raw_load_i32(fds, 0) ## i64
  wr = raw_load_i32(fds, 4) ## i64
  __sched_fcntl3(rd, 2, 1)
  __sched_fcntl3(wr, 2, 1)
  raw_store_u32(job, 16, wr ## u32)
  tail = raw_load_u64(pool, 136) ## i64
  if tail != 0
    raw_store_u64(tail, 0, job ## u64)
  else
    raw_store_u64(pool, 128, job ## u64)
  raw_store_u64(pool, 136, job ## u64)
  raw_store_u64(pool, 144, (count + 1) ## u64)
  pthread_cond_signal(pool + 64)
  pthread_mutex_unlock(pool)
  rd

# Only the TCP path supplies a cancellable deadline. A Darwin query owns
# its timeout internally and is joined before the caller boxes the answers.
fn __dns_resolve(host, service, hints, result, query, end_ms, deadline) (i64 i64 i64 i64 i64 i64 i64) i64
  Tungsten.noinline!
  if w_rt_get_g_current() != 0 && host != 0
    addr = stack_alloc(16)
    if query != 0 || (inet_pton(2, host, addr) != 1 && inet_pton(__udp_af_inet6() ## i32, host, addr) != 1)
      st = __dns_state_get()
      n = strlen(host) + 1
      m = service == 0 ? 0 : strlen(service) + 1
      job = calloc(1, 120 + n + m) ## i64
      if job != 0 && st != 0
        memcpy(job + 120, host, n)
        raw_store_u64(job, 32, (job + 120) ## u64)
        if m != 0
          memcpy(job + 120 + n, service, m)
          raw_store_u64(job, 40, (job + 120 + n) ## u64)
        raw_store_u64(job, 56, query ## u64)
        raw_store_u64(job, 64, end_ms ## u64)
        if hints != 0
          memcpy(job + 72, hints, 48)
        rd = __dns_enqueue(st + 160, job, deadline)
        if rd >= 0
          while raw_atomic_load_u64(job + 8) == 0
            if w_socket_park_until(rd, 1, deadline) == 0 && __sched_deadline_expired?(deadline) != 0
              if raw_atomic_cas_u64(job + 8, 0 ## u64, 2 ## u64) != 0
                close(rd ## i32)
                return -1
          close(rd ## i32)
          rc = raw_load_u64(job, 24) ## i64
          if result != 0
            raw_store_u64(result, 0, raw_load_u64(job, 48))
          free(job)
          return rc
        if rd == -2
          free(job)
          return -1
        # Queue setup failed, possibly after yielding under backpressure.
        # Use the stable native copies for the synchronous fallback.
        gc_blk = __rt_gc_blocking_enter()
        rc = __dns_run(job + 120, raw_load_u64(job, 40) ## i64, hints, result, query, end_ms)
        __rt_gc_blocking_leave(gc_blk)
        free(job)
        return rc
      free(job)
  gc_blk = __rt_gc_blocking_enter()
  rc = __dns_run(host, service, hints, result, query, end_ms)
  __rt_gc_blocking_leave(gc_blk)
  rc

fn __dns_now_ms() i64
  __w_clock_ns_raw() / 1_000_000

fn __w_rt_dns_reply_cb(sdref, flags_raw, ifindex, err_raw, hostname, addr, ttl_raw, q) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("__w_rt_dns_reply_cb", "void(ptr,i32,i32,i32,ptr,ptr,i32,ptr)")
  err = __net_sext32(err_raw)
  flags = __net_zext32(flags_raw)
  ttl = __net_zext32(ttl_raw)
  fam = addr != 0 ? __udp_ss_family(addr) : 0
  af6 = __udp_af_inet6()
  if err == 0 && addr != 0
    if fam == 2
      n4 = raw_load_i32(q, 1056) ## i64
      if n4 < 16 && (flags & 2) != 0
        inet_ntop(2, addr + 4, q + (n4 << 4), 16)
        raw_store_u32(q, 1056, (n4 + 1) ## u32)
      if raw_load_i32(q, 1064) == 0
        raw_store_u64(q, 1080, __dns_now_ms() ## u64)
      raw_store_u32(q, 1064, 1)
    elsif fam == af6
      n6 = raw_load_i32(q, 1060) ## i64
      if n6 < 16 && (flags & 2) != 0
        inet_ntop(af6 ## i32, addr + 8, q + 256 + n6 * 50, 46)
        raw_store_u32(q, 1060, (n6 + 1) ## u32)
      raw_store_u32(q, 1068, 1)
    cur_ttl = raw_load_u32(q, 1076) ## i64
    if ttl > 0 && (cur_ttl == 0 || ttl < cur_ttl)
      raw_store_u32(q, 1076, ttl ## u32)
  elsif err == -65554
    if fam == af6
      raw_store_u32(q, 1068, 1)
    else
      raw_store_u32(q, 1064, 1)
  else
    raw_store_u32(q, 1072, 1)
  0

fn __dns_query_done?(q) (i64) bool
  if raw_load_i32(q, 1072) != 0
    return true
  d4 = raw_load_i32(q, 1064) != 0
  d6 = raw_load_i32(q, 1068) != 0
  if d4 && d6
    return true
  d4 && raw_load_i32(q, 1056) > 0 && (__dns_now_ms() - (raw_load_u64(q, 1080) ## i64)) > 30

fn __dns_darwin_raw(host, q, deadline) (i64 i64 i64) i64
  st = __dns_state_get()
  pthread_mutex_lock(st)
  if raw_load_u64(st, 128) == 0
    if __net_sext32(ccall_nobox("DNSServiceCreateConnection", st + 128)) != 0
      raw_store_u64(st, 128, 0)
      pthread_mutex_unlock(st)
      return 1
  gen = raw_load_u64(st, 144)
  raw_store_u64(q, 1088, raw_load_u64(st, 128))
  err = __net_sext32(ccall_nobox("DNSServiceGetAddrInfo", q + 1088, 86016 ## i64, 0 ## i64, 3 ## i64, host, __net_dns_reply_cb_addr(0), q))
  if err != 0
    if err == -65563 || err == -65549
      ccall_nobox("DNSServiceRefDeallocate", raw_load_u64(st, 128) ## i64)
      raw_store_u64(st, 128, 0)
      raw_store_u64(st, 144, gen + 1)
    pthread_mutex_unlock(st)
    return 1
  timed_out = 0
  while !__dns_query_done?(q)
    if gen != raw_load_u64(st, 144)
      raw_store_u32(q, 1072, 1)
      raw_store_u64(q, 1088, 0)
      break
    left = deadline - __dns_now_ms()
    if left <= 0
      timed_out = 1
      break
    if raw_load_u64(st, 136) == 0
      raw_store_u64(st, 136, 1)
      fd = __net_sext32(ccall_nobox("DNSServiceRefSockFD", raw_load_u64(st, 128) ## i64))
      pthread_mutex_unlock(st)
      pfd = q + 1104
      raw_store_u32(pfd, 0, fd ## u32)
      raw_store_u16(pfd, 4, 1)
      raw_store_u16(pfd, 6, 0)
      ready = poll(pfd, 1, (left < 20 ? left : 20) ## i32)
      pthread_mutex_lock(st)
      conn_now = raw_load_u64(st, 128) ## i64
      if ready > 0 && conn_now != 0
        if __net_sext32(ccall_nobox("DNSServiceProcessResult", conn_now)) != 0
          ccall_nobox("DNSServiceRefDeallocate", conn_now)
          raw_store_u64(st, 128, 0)
          raw_store_u64(st, 144, raw_load_u64(st, 144) + 1)
      raw_store_u64(st, 136, 0)
      pthread_cond_broadcast(st + 64)
    else
      ts = q + 1112
      ccall_nobox("clock_gettime", 0 ## i64, ts)
      ns = (ptr_load_u64(ts, 8) ## i64) + 20_000_000
      sec = ptr_load_u64(ts, 0) ## i64
      if ns >= 1_000_000_000
        sec += 1
        ns -= 1_000_000_000
      ptr_store_u64(ts, 0, sec ## u64)
      ptr_store_u64(ts, 8, ns ## u64)
      pthread_cond_timedwait(st + 64, st, ts)
  sub = raw_load_u64(q, 1088) ## i64
  if sub != 0 && gen == raw_load_u64(st, 144)
    ccall_nobox("DNSServiceRefDeallocate", sub)
  pthread_mutex_unlock(st)
  timed_out

fn __dns_lookup_darwin(host_val, timeout_val) (i64, i64) i64
  host = w_rt_as_str(host_val)
  timeout = __wv_is_int?(timeout_val) ? __wv_as_int(timeout_val) : 5000
  st = __dns_state_get()
  if st == 0
    return 0
  q = calloc(1, 1136) ## i64
  if q == 0
    return 0
  deadline = __dns_now_ms() + timeout
  timed_out = __dns_resolve(host, 0, 0, 0, q, deadline, 0)
  n4 = raw_load_i32(q, 1056) ## i64
  n6 = raw_load_i32(q, 1060) ## i64
  if (timed_out != 0 || raw_load_i32(q, 1072) != 0) && n4 == 0 && n6 == 0
    free(q)
    return 0
  v4 = w_array_new(65, n4 > 0 ? n4 : 1)
  i = 0
  while i < n4
    w_array_push(v4, w_string(q + (i << 4)))
    i += 1
  v6 = w_array_new(65, n6 > 0 ? n6 : 1)
  i = 0
  while i < n6
    w_array_push(v6, w_string(q + 256 + i * 50))
    i += 1
  out = w_array_new(65, 3)
  w_array_push(out, v4)
  w_array_push(out, v6)
  w_array_push(out, __wv_box_int(raw_load_u32(q, 1076) ## i64))
  free(q)
  out

fn __dns_lookup_posix(host_val) (i64) i64
  sc = calloc(1, 128) ## i64
  if sc == 0
    return 0
  raw_store_u32(sc, 8, 1)
  host_c = w_rt_as_str(host_val)
  err = __dns_resolve(host_c, 0, sc, sc + 48, 0, 0, 0)
  if err == -2 || err == -5 || err == 8 || err == 7
    free(sc)
    out0 = w_array_new(65, 3)
    w_array_push(out0, w_array_new(65, 1))
    w_array_push(out0, w_array_new(65, 1))
    w_array_push(out0, __wv_box_int(0))
    return out0
  if err != 0
    free(sc)
    return 0
  res = ptr_load_u64(sc, 48) ## i64
  v4 = w_array_new(65, 4)
  v6 = w_array_new(65, 4)
  af6 = __udp_af_inet6()
  ai_off = __udp_ai_addr_off()
  a = res
  while a != 0
    fam = raw_load_i32(a, 4) ## i64
    sa = raw_load_u64(a, ai_off) ## i64
    if fam == 2
      inet_ntop(2, sa + 4, sc + 64, 64)
      w_array_push(v4, w_string(sc + 64))
    elsif fam == af6
      inet_ntop(af6 ## i32, sa + 8, sc + 64, 64)
      w_array_push(v6, w_string(sc + 64))
    a = raw_load_u64(a, 40) ## i64
  freeaddrinfo(res)
  free(sc)
  out = w_array_new(65, 3)
  w_array_push(out, v4)
  w_array_push(out, v6)
  w_array_push(out, __wv_box_int(0))
  out

fn w_dns_lookup(host_val, timeout_val) (i64, i64) i64
  Tungsten.export!("w_dns_lookup")
  __dns_lookup_plat(host_val, timeout_val)

fn w_dns_available() i64
  Tungsten.export!("w_dns_available")
  2

# Finish a response on its owning reader. The chunks may be byte views or
# complete TLS records. Copy straight to the final immutable String, with
# no intermediate body-sized ByteArray and no dependency on Content-Length.
fn w_http_body_string(parts) (i64) i64
  Tungsten.export!("w_http_body_string")
  chunks = WArrayMetaView.at(__as_array_checked(parts))
  count = chunks$size ## i64
  if chunks$ebits != 65 && count != 0
    w_raise_cstr_msg("TypeError: expected Array of ByteArrays")
  total = 0 ## i64
  i = 0 ## i64
  while i < count
    am = WArrayMetaView.at(__sched_as_bytes_arr(w_array_get_i64(parts, i)))
    total += am$size ## i64
    if total > 0x7FFF_FFFF
      w_raise_cstr_msg("ArgumentError: HTTP body exceeds the string length limit")
    i += 1
  if total == 0
    return wvalue_bits("") ## i64
  if count == 1
    return w_string_from_byte_array(w_array_get_i64(parts, 0))
  __rt_allocprof(0, 17 + total)
  ws = malloc(17 + total) ## i64
  if ws == 0
    w_raise_cstr_msg("RuntimeError: cannot allocate HTTP body")
  memset(ws, 0, 16)
  offset = 0 ## i64
  i = 0 ## i64
  while i < count
    am = WArrayMetaView.at(__sched_as_bytes_arr(w_array_get_i64(parts, i)))
    n = am$size ## i64
    if n > total - offset
      free(ws)
      w_raise_cstr_msg("RuntimeError: HTTP body grew during assembly")
    if n > 0
      memcpy(ws + 16 + offset, (am$slots ## i64) + (am$start ## i64), n)
      offset += n
    i += 1
  if offset != total
    free(ws)
    w_raise_cstr_msg("RuntimeError: HTTP body shrank during assembly")
  w_rt_socket_read_string(ws, total)

# ---- HTTP/1.1 Zero-Copy Pipelined Server & Response Pool ----

fn __http_tls_get() i64
  slot = __ll_http_tls_slot()
  p = ptr_load_u64(slot) ## i64
  if p != 0
    return p
  nb = calloc(1, 768) ## i64
  raw_store_u64(nb, 168, 0xFFFF_FFFF_FFFF_FFFF)
  memcpy(nb + 176, w_rt_as_str(wvalue_bits("Date: Thu, 01 Jan 1970 00:00:00 GMT\r\n")), 37)
  raw_store_u8(nb, 213, 0)
  ptr_store_u64(slot, nb ## u64)
  nb

fn __http_state_get() i64
  slot = __ll_http_state_slot()
  p = raw_atomic_load_u64(slot) ## i64
  if p != 0
    return p
  nb = calloc(1, 64) ## i64
  raw_store_u64(nb, 16, 1)
  raw_store_u64(nb, 24, 32768)
  if raw_atomic_cas_u64(slot, 0 ## u64, nb ## u64) != 0
    return nb
  free(nb)
  raw_atomic_load_u64(slot) ## i64

fn __http_response_alloc() i64
  tls = __http_tls_get()
  cnt = raw_load_u64(tls, 128) ## i64
  if cnt > 0
    ncnt = cnt - 1
    raw_store_u64(tls, 128, ncnt ## u64)
    return ptr_load_u64(tls, ncnt << 3) ## i64
  calloc(1, 48) ## i64

fn __http_response_recycle(r) (i64) i64
  raw_store_u64(r, 8, 0)
  raw_store_u64(r, 16, 0)
  raw_store_u64(r, 24, 0)
  raw_store_u8(r, 1, 0)
  tls = __http_tls_get()
  cnt = raw_load_u64(tls, 128) ## i64
  if cnt < 16
    ptr_store_u64(tls, cnt << 3, r ## u64)
    raw_store_u64(tls, 128, (cnt + 1) ## u64)
  0

fn w_response_new(status_raw, body_ptr, body_len) (i64, i64, i64) i64
  Tungsten.export!("w_response_new")
  r = __http_response_alloc()
  raw_store_u8(r, 0, 7)
  raw_store_u8(r, 1, 0)
  raw_store_u32(r, 4, __net_sext32(status_raw) ## u32)
  raw_store_u64(r, 8, body_ptr ## u64)
  raw_store_u64(r, 16, body_len ## u64)
  raw_store_u64(r, 24, 0)
  r

fn w_response_new_wv(status_val, body_val) (i64, i64) i64
  Tungsten.export!("w_response_new_wv")
  status = __wv_as_int(status_val)
  if __wv_is_rope?(body_val)
    r = __http_response_alloc()
    raw_store_u8(r, 0, 7)
    raw_store_u8(r, 1, 2)
    raw_store_u32(r, 4, status ## u32)
    raw_store_u64(r, 8, 0)
    raw_store_u64(r, 16, WRopeView.at(body_val & -16)$total_len ## u64)
    raw_store_u64(r, 24, body_val ## u64)
    return r
  if __wv_is_strbuf?(body_val)
    sb = WStrBufView.at(body_val & -16)
    r = __http_response_alloc()
    raw_store_u8(r, 0, 7)
    raw_store_u8(r, 1, 3)
    raw_store_u32(r, 4, status ## u32)
    raw_store_u64(r, 8, sb$data)
    raw_store_u64(r, 16, sb$size ## u64)
    raw_store_u64(r, 24, body_val ## u64)
    return r
  r = __http_response_alloc()
  raw_store_u8(r, 0, 7)
  raw_store_u32(r, 4, status ## u32)
  raw_store_u64(r, 24, 0)
  if __wv_is_stringy?(body_val) && (((body_val ## u64) >> 1) & 7) <= 5
    blen = (((body_val ## u64) >> 1) & 7) ## i64
    ptr_store_u64(r, 32, (body_val ## u64) >> 4)
    raw_store_u8(r, 32 + blen, 0)
    raw_store_u8(r, 1, 1)
    raw_store_u64(r, 8, (r + 32) ## u64)
    raw_store_u64(r, 16, blen ## u64)
    return r
  sc = stack_alloc(32)
  w_str_data(body_val, sc, sc + 8, sc + 16)
  bptr = ptr_load_u64(sc, 8) ## i64
  blen2 = ptr_load_u64(sc, 16) ## i64
  if bptr == sc
    memcpy(r + 32, sc, blen2 + 1)
    raw_store_u8(r, 1, 1)
    raw_store_u64(r, 8, (r + 32) ## u64)
  else
    raw_store_u8(r, 1, 0)
    raw_store_u64(r, 8, bptr ## u64)
  raw_store_u64(r, 16, blen2 ## u64)
  r

fn __http_strncasecmp_ascii(p, lit_cstr, n) (i64, i64, i64) bool
  i = 0
  while i < n
    a = raw_load_u8(p, i) ## i64
    b = raw_load_u8(lit_cstr, i) ## i64
    if a >= 65 && a <= 90
      a += 32
    if b >= 65 && b <= 90
      b += 32
    if a != b
      return false
    i += 1
  true

fn __http_memchr(p, ch, n) (i64, i64, i64) i64
  n <= 0 ? 0 : (memchr(p, ch ## i32, n) ## i64)

fn __http_parse_cl_strict(s, end_p, out_slot) (i64, i64, i64) bool
  v = 0 ## i64
  saw = false
  cur = s
  while cur < end_p
    c = raw_load_u8(cur, 0) ## i64
    if c < 48 || c > 57
      return false
    v = v * 10 + (c - 48)
    if v > 104_857_600
      return false
    saw = true
    cur += 1
  if !saw
    return false
  ptr_store_u64(out_slot, 0, v ## u64)
  true

fn __http1_parse(buf, len, req) (i64, i64, i64) i64
  hdr_end = 0 ## i64
  if len >= 4
    p = buf
    end_p = buf + len - 3
    while p < end_p
      if raw_load_u8(p, 0) == 13 && raw_load_u8(p, 1) == 10 && raw_load_u8(p, 2) == 13 && raw_load_u8(p, 3) == 10
        hdr_end = p
        break
      p += 1
  if hdr_end == 0
    return 1
  raw_store_u64(req, 32, ((hdr_end - buf) + 4) ## u64)
  raw_store_u64(req, 0, buf ## u64)
  sp1 = __http_memchr(buf, 32, hdr_end - buf)
  if sp1 == 0
    return 2
  raw_store_u64(req, 8, (sp1 - buf) ## u64)
  path_p = sp1 + 1
  raw_store_u64(req, 16, path_p ## u64)
  sp2 = __http_memchr(path_p, 32, hdr_end - path_p)
  if sp2 == 0
    return 2
  raw_store_u64(req, 24, (sp2 - path_p) ## u64)
  ka = (sp2 + 8 < hdr_end && raw_load_u8(sp2, 6) == 49 && raw_load_u8(sp2, 8) == 49) ? 1 : 0
  raw_store_u64(req, 48, ka ## u64)
  raw_store_u64(req, 40, 0xFFFF_FFFF_FFFF_FFFF)
  saw_cl = false
  saw_te = false
  s_conn = w_rt_as_str(wvalue_bits("connection:"))
  s_close = w_rt_as_str(wvalue_bits("close"))
  s_ka = w_rt_as_str(wvalue_bits("keep-alive"))
  s_cl = w_rt_as_str(wvalue_bits("content-length:"))
  s_te = w_rt_as_str(wvalue_bits("transfer-encoding:"))
  s_id = w_rt_as_str(wvalue_bits("identity"))
  hp = __http_memchr(sp2, 10, hdr_end - sp2)
  if hp != 0
    hp += 1
  while hp != 0 && hp < hdr_end
    line_end = __http_memchr(hp, 13, hdr_end - hp + 1)
    if line_end == 0
      break
    line_len = line_end - hp
    c0 = (raw_load_u8(hp, 0) | 32) ## i64
    if line_len > 11 && c0 == 99
      if __http_strncasecmp_ascii(hp, s_conn, 11)
        val = hp + 11
        while val < line_end && raw_load_u8(val, 0) == 32
          val += 1
        rem = line_end - val
        if rem >= 5 && __http_strncasecmp_ascii(val, s_close, 5)
          raw_store_u64(req, 48, 0)
        elsif rem >= 10 && __http_strncasecmp_ascii(val, s_ka, 10)
          raw_store_u64(req, 48, 1)
      elsif line_len > 15 && __http_strncasecmp_ascii(hp, s_cl, 15)
        if saw_cl
          return 2
        vs = hp + 15
        while vs < line_end && raw_load_u8(vs, 0) == 32
          vs += 1
        if !__http_parse_cl_strict(vs, line_end, req + 40)
          return 2
        saw_cl = true
    elsif line_len >= 18 && c0 == 116 && __http_strncasecmp_ascii(hp, s_te, 18)
      val2 = hp + 18
      while val2 < line_end && raw_load_u8(val2, 0) == 32
        val2 += 1
      if line_end - val2 < 8 || !__http_strncasecmp_ascii(val2, s_id, 8)
        return 2
      saw_te = true
    hp = line_end + 2
  (saw_te && saw_cl) ? 2 : 0

fn __http_sock_write_all(conn, buf, len) (i64, i64, i64) i64
  written = 0 ## i64
  fd = raw_load_i32(conn, 4)
  ssl = raw_load_u64(conn, 16) ## i64
  ktls = raw_load_i32(conn, 24)
  while written < len
    n = 0 ## i64
    if ssl != 0 && ktls == 0
      n = w_tls_write(conn, buf + written, len - written)
    else
      n = write(fd, buf + written, len - written)
      if n < 0
        err = __net_errno_get()
        if err == 4
          next
        if __udp_is_eagain?(err)
          w_socket_park(fd ## i64, 2)
          next
        return -1
    if n <= 0
      return -1
    written += n
  written

fn __http_sock_writev_all(conn, iov_in, iovcnt_in) (i64, i64, i64) i64
  if raw_load_u64(conn, 16) != 0 && raw_load_i32(conn, 24) == 0
    tot_t = 0 ## i64
    i = 0
    while i < iovcnt_in
      nt = __http_sock_write_all(conn, raw_load_u64(iov_in, i << 4) ## i64, raw_load_u64(iov_in, (i << 4) + 8) ## i64)
      if nt < 0
        return nt
      tot_t += nt
      i += 1
    return tot_t
  fd = raw_load_i32(conn, 4) ## i64
  iov = iov_in
  iovcnt = iovcnt_in
  total = 0 ## i64
  while iovcnt > 0
    n = ccall_nobox("writev", fd, iov, iovcnt) ## i64
    if n > 0
      total += n
      while iovcnt > 0 && n >= (raw_load_u64(iov, 8) ## i64)
        n -= raw_load_u64(iov, 8) ## i64
        iov += 16
        iovcnt -= 1
      if iovcnt > 0 && n > 0
        raw_store_u64(iov, 0, raw_load_u64(iov, 0) + (n ## u64))
        raw_store_u64(iov, 8, raw_load_u64(iov, 8) - (n ## u64))
      next
    if n < 0
      err = __net_errno_get()
      if err == 4
        next
      if __udp_is_eagain?(err)
        w_socket_park(fd, 2)
        next
      return -1
    return -1
  total

fn __http_sock_read(conn, buf, len) (i64, i64, i64) i64
  fd = raw_load_i32(conn, 4)
  ssl = raw_load_u64(conn, 16) ## i64
  ktls = raw_load_i32(conn, 24)
  while true
    n = (ssl != 0 && ktls == 0) ? w_tls_read(conn, buf, len) : read(fd, buf, len)
    if n >= 0
      return n
    err = __net_errno_get()
    if err == 4
      next
    if __udp_is_eagain?(err)
      w_socket_park(fd ## i64, 1)
      next
    return -1
  0

fn __http_uint_to_str(val_in, buf) (i64, i64) i64
  val = val_in ## u64
  if val == 0
    raw_store_u8(buf, 0, 48)
    return 1
  tmp = val
  cnt = 0
  while tmp > 0
    cnt += 1
    tmp /= 10
  pos = cnt - 1
  tmp = val
  while tmp > 0
    raw_store_u8(buf, pos, (48 + ((tmp % 10) ## i64)) ## u8)
    pos -= 1
    tmp /= 10
  cnt

fn __http_sint_to_str(val, buf) (i64, i64) i64
  if val < 0
    raw_store_u8(buf, 0, 45)
    return 1 + __http_uint_to_str(0 - val, buf + 1)
  __http_uint_to_str(val, buf)

fn __http_forge_load_options() i64
  st = __http_state_get()
  if st == 0 || raw_load_u64(st, 0) != 0
    return st
  cap_s = getenv(w_rt_as_str(wvalue_bits("TUNGSTEN_FORGE_CAPACITY"))) ## i64
  max_s = getenv(w_rt_as_str(wvalue_bits("TUNGSTEN_FORGE_MAX"))) ## i64
  rb_s = getenv(w_rt_as_str(wvalue_bits("TUNGSTEN_FORGE_RESP_BUF"))) ## i64
  np_s = getenv(w_rt_as_str(wvalue_bits("TUNGSTEN_FORGE_NOPUSH"))) ## i64
  cap_h = (cap_s != 0 && raw_load_u8(cap_s, 0) != 0 && raw_load_u8(cap_s, 0) != 48) ? 1 : 0
  date_h = 1
  if max_s != 0 && raw_load_u8(max_s, 0) != 0 && raw_load_u8(max_s, 0) != 48
    cap_h = 0
    date_h = 0
  if rb_s != 0 && raw_load_u8(rb_s, 0) != 0
    sz = 0 ## i64
    k = 0
    while raw_load_u8(rb_s, k) >= 48 && raw_load_u8(rb_s, k) <= 57
      sz = sz * 10 + ((raw_load_u8(rb_s, k) ## i64) - 48)
      k += 1
    if sz >= 4096 && sz <= 262144
      raw_store_u64(st, 24, sz ## u64)
  raw_store_u64(st, 8, cap_h ## u64)
  raw_store_u64(st, 16, date_h ## u64)
  raw_store_u64(st, 32, ((np_s != 0 && raw_load_u8(np_s, 0) != 0 && raw_load_u8(np_s, 0) != 48) ? 1 : 0) ## u64)
  w_goroutine_count_set_enabled(cap_h)
  raw_store_u64(st, 0, 1)
  st

fn __http_refresh_date_in_tls(tls) (i64) i64
  now = ccall_nobox("time", 0 ## i64) ## i64
  if now != (raw_load_u64(tls, 136) ## i64)
    raw_store_u64(tls, 136, now ## u64)
    sc = stack_alloc(96)
    memset(sc, 0, 96)
    ptr_store_u64(sc, 0, now ## u64)
    ccall_nobox("gmtime_r", sc, sc + 16)
    ccall_nobox("strftime", tls + 176, 48 ## i64, w_rt_as_str(wvalue_bits("Date: %a, %d %b %Y %H:%M:%S GMT\r\n")), sc + 16)
  0

fn __http_build_suffix(dst, date_ptr, date_len, is_ka, cap_headers, g_cnt, qd) (i64, i64, i64, i64, i64, i64, i64) i64
  p = dst
  raw_store_u8(p, 0, 13)
  raw_store_u8(p, 1, 10)
  p += 2
  if date_len > 0
    memcpy(p, date_ptr, date_len)
    p += date_len
  if is_ka != 0
    memcpy(p, w_rt_as_str(wvalue_bits("Connection: keep-alive\r\n")), 24)
    p += 24
  else
    memcpy(p, w_rt_as_str(wvalue_bits("Connection: close\r\n")), 19)
    p += 19
  if cap_headers != 0
    memcpy(p, w_rt_as_str(wvalue_bits("X-Forge-G: ")), 11)
    p += 11 + __http_sint_to_str(g_cnt, p + 11)
    raw_store_u8(p, 0, 13)
    raw_store_u8(p, 1, 10)
    p += 2
    memcpy(p, w_rt_as_str(wvalue_bits("X-Forge-QD: ")), 12)
    p += 12 + __http_sint_to_str(qd, p + 12)
    raw_store_u8(p, 0, 13)
    raw_store_u8(p, 1, 10)
    p += 2
  raw_store_u8(p, 0, 13)
  raw_store_u8(p, 1, 10)
  raw_store_u8(p, 2, 0)
  (p + 2) - dst

fn __http_refresh_suffixes(tls, st) (i64, i64) i64
  date_on = raw_load_u64(st, 16) ## i64
  cap_on = raw_load_u64(st, 8) ## i64
  mode = (date_on != 0 ? 1 : 0) | (cap_on != 0 ? 2 : 0)
  if date_on == 0 && cap_on == 0 && (raw_load_u64(tls, 168) ## i64) == mode
    return 0
  if date_on != 0 || cap_on != 0
    now = ccall_nobox("time", 0 ## i64) ## i64
    if now == (raw_load_u64(tls, 136) ## i64) && (raw_load_u64(tls, 168) ## i64) == mode
      return 0
    if date_on != 0
      __http_refresh_date_in_tls(tls)
    else
      raw_store_u64(tls, 136, now ## u64)
      raw_store_u8(tls, 176, 0)
  dlen = date_on != 0 ? strlen(tls + 176) : 0
  g_cnt = cap_on != 0 ? w_goroutine_count() : 0
  qd = cap_on != 0 ? w_scheduler_queue_depth() : 0
  raw_store_u64(tls, 144, __http_build_suffix(tls + 224, tls + 176, dlen, 1, cap_on, g_cnt, qd) ## u64)
  raw_store_u64(tls, 152, __http_build_suffix(tls + 480, tls + 176, dlen, 0, cap_on, g_cnt, qd) ## u64)
  raw_store_u64(tls, 168, mode ## u64)
  raw_store_u64(tls, 160, raw_load_u64(tls, 160) + 1)
  0

fn __http_format_status_header(dst, status, body_len, keep_alive, tls) (i64, i64, i64, i64, i64) i64
  p = dst
  if status == 200
    memcpy(p, w_rt_as_str(wvalue_bits("HTTP/1.1 200 OK\r\nContent-Length: ")), 33)
    p += 33 + __http_uint_to_str(body_len, p + 33)
    sfx = keep_alive != 0 ? (tls + 224) : (tls + 480)
    slen = keep_alive != 0 ? (raw_load_u64(tls, 144) ## i64) : (raw_load_u64(tls, 152) ## i64)
    memcpy(p, sfx, slen)
    return (p + slen) - dst
  __http_refresh_date_in_tls(tls)
  memcpy(p, w_rt_as_str(wvalue_bits("HTTP/1.1 ")), 9)
  p += 9 + __http_sint_to_str(status, p + 9)
  memcpy(p, w_rt_as_str(wvalue_bits(" OK\r\nContent-Length: ")), 21)
  p += 21 + __http_uint_to_str(body_len, p + 21)
  raw_store_u8(p, 0, 13)
  raw_store_u8(p, 1, 10)
  p += 2
  dlen = strlen(tls + 176)
  if dlen > 0
    memcpy(p, tls + 176, dlen)
    p += dlen
  if keep_alive != 0
    memcpy(p, w_rt_as_str(wvalue_bits("Connection: keep-alive\r\n\r\n")), 26)
    p += 26
  else
    memcpy(p, w_rt_as_str(wvalue_bits("Connection: close\r\n\r\n")), 21)
    p += 21
  p - dst

fn __http_rope_write_to_buf(v, dst) (i64, i64) i64
  flat = w_rope_flatten(v)
  sc = stack_alloc(32)
  w_str_data(flat, sc, sc + 8, sc + 16)
  len = ptr_load_u64(sc, 16) ## i64
  if len > 0
    memcpy(dst, ptr_load_u64(sc, 8) ## i64, len)
  len

fn __http_write_value_response(conn, status, keep_alive, body_len, body_val, tls) (i64, i64, i64, i64, i64, i64) i64
  hdr = stack_alloc(512)
  hlen = __http_format_status_header(hdr, status, body_len, keep_alive, tls)
  flat = __wv_is_rope?(body_val) ? w_rope_flatten(body_val) : body_val
  sc = stack_alloc(32)
  w_str_data(flat, sc, sc + 8, sc + 16)
  iov = stack_alloc(32)
  raw_store_u64(iov, 0, hdr ## u64)
  raw_store_u64(iov, 8, hlen ## u64)
  raw_store_u64(iov, 16, ptr_load_u64(sc, 8))
  raw_store_u64(iov, 24, ptr_load_u64(sc, 16))
  __http_sock_writev_all(conn, iov, ptr_load_u64(sc, 16) > 0 ? 2 : 1) < 0 ? -1 : 0

fn __http_send_500(conn) (i64) i64
  __http_sock_write_all(conn, w_rt_as_str(wvalue_bits("HTTP/1.1 500 Internal Server Error\r\nContent-Length: 22\r\nConnection: close\r\n\r\nInternal Server Error\n")), 99)

-> __http_run_batch_guarded(cw_wv)
  begin
    __http_run_batch_inner(w_to_i64(wvalue_bits(cw_wv)))
    0
  rescue _e
    1

fn __http_is_response?(v) (i64) bool
  __wv_is_obj?(v) && (v & 15) == 0 && raw_load_u8(v & -16, 0) == 7

fn __http_run_batch_inner(cw) (i64) i64
  conn = raw_load_u64(cw, 0) ## i64
  handler = raw_load_u64(cw, 8) ## i64
  tls = raw_load_u64(cw, 16) ## i64
  resp_buf = raw_load_u64(cw, 56) ## i64
  rp_end = raw_load_u64(cw, 48) ## i64
  req = cw + 192
  path_buf = cw + 1280
  buf = cw + 3328
  while raw_load_u64(cw, 24) < raw_load_u64(cw, 32) && raw_load_u64(cw, 40) < (rp_end ## u64)
    buf_pos = raw_load_u64(cw, 24) ## i64
    buf_end = raw_load_u64(cw, 32) ## i64
    rp = raw_load_u64(cw, 40) ## i64
    p_res = __http1_parse(buf + buf_pos, buf_end - buf_pos, req)
    if p_res == 1
      break
    if p_res == 2
      raw_store_u64(cw, 72, 1)
      break
    path_len = raw_load_u64(req, 24) ## i64
    if path_len > 2047
      path_len = 2047
    req_path = raw_load_u64(req, 16) ## i64
    req_val = 0 ## i64
    if path_len <= 5
      pay = 0 ## u64
      pi = 0
      while pi < path_len
        pay |= (raw_load_u8(req_path, pi) ## u64) << ((pi << 3) ## u64)
        pi += 1
      req_val = (0xFFF9_0000_0000_0000 | ((path_len ## u64) << 1) | (pay << 4)) ## i64
    else
      memcpy(path_buf, req_path, path_len)
      raw_store_u8(path_buf, path_len, 0)
      req_val = w_string(path_buf)
    response = w_closure_call_1(handler | 6, req_val)
    body = 0 ## i64
    body_len = 0 ## i64
    body_val = 0 ## i64
    status = 200 ## i64
    body_kind = 0 ## i64
    resp_to_recycle = 0 ## i64
    if __http_is_response?(response)
      r = response & -16
      status = raw_load_i32(r, 4) ## i64
      body_len = raw_load_u64(r, 16) ## i64
      body_val = raw_load_u64(r, 24) ## i64
      body = raw_load_u64(r, 8) ## i64
      body_kind = raw_load_u8(r, 1) ## i64
      resp_to_recycle = r
    elsif __wv_is_string?(response) || __wv_is_rope?(response)
      body_val = response
      if __wv_is_rope?(response)
        body_len = WRopeView.at(response & -16)$total_len ## i64
        body_kind = 2
      else
        w_str_data(response, cw + 144, cw + 128, cw + 136)
        body = raw_load_u64(cw, 128) ## i64
        body_len = raw_load_u64(cw, 136) ## i64
        body_kind = body == (cw + 144) ? 1 : 0
    else
      body = cw + 144
      raw_store_u8(body, 0, 0)
    req_ka = raw_load_u64(req, 48) ## i64
    body_is_rope = (body_kind == 2 || (body_val != 0 && __wv_is_rope?(body_val))) ? 1 : 0
    body_is_mutable = body_kind == 3 ? 1 : 0
    body_is_large = (body_is_rope == 0 && body_is_mutable == 0 && body_len >= 8192) ? 1 : 0
    take_direct = body_is_large != 0 || (body_is_rope != 0 && (256 + body_len) >= (rp_end - resp_buf))
    if take_direct
      if rp > resp_buf
        __http_sock_write_all(conn, resp_buf, rp - resp_buf)
        rp = resp_buf
        raw_store_u64(cw, 40, rp ## u64)
      if body_is_large != 0
        hdr2 = cw + 768
        hlen2 = __http_format_status_header(hdr2, status, body_len, req_ka, tls)
        iov2 = cw + 160
        raw_store_u64(iov2, 0, hdr2 ## u64)
        raw_store_u64(iov2, 8, hlen2 ## u64)
        raw_store_u64(iov2, 16, body ## u64)
        raw_store_u64(iov2, 24, body_len ## u64)
        if __http_sock_writev_all(conn, iov2, 2) < 0
          raw_store_u64(cw, 72, 1)
      else
        if __http_write_value_response(conn, status, req_ka, body_len, body_val, tls) < 0
          raw_store_u64(cw, 72, 1)
      if resp_to_recycle != 0
        __http_response_recycle(resp_to_recycle)
      if req_ka == 0
        raw_store_u64(cw, 72, 1)
      consumed0 = raw_load_u64(req, 32) ## i64
      cl0 = raw_load_u64(req, 40) ## i64
      if cl0 > 0
        consumed0 += cl0
      nbp0 = buf_pos + consumed0
      if nbp0 >= buf_end
        raw_store_u64(cw, 24, 0)
        raw_store_u64(cw, 32, 0)
      else
        raw_store_u64(cw, 24, nbp0 ## u64)
      raw_store_u64(cw, 80, raw_load_u64(cw, 80) + 1)
      if raw_load_u64(cw, 72) != 0
        break
      next

    if rp + 256 + body_len >= rp_end && rp > resp_buf
      if body_is_mutable != 0
        body_val = w_strbuf_to_s(body_val)
        body_kind = 0
        body_is_mutable = 0
        w_str_data(body_val, cw + 144, cw + 128, cw + 136)
        body = raw_load_u64(cw, 128) ## i64
        body_len = raw_load_u64(cw, 136) ## i64
      __http_sock_write_all(conn, resp_buf, rp - resp_buf)
      rp = resp_buf
      raw_store_u64(cw, 40, rp ## u64)

    rp += __http_format_status_header(rp, status, body_len, req_ka, tls)
    if body_len > 0
      if body_is_rope != 0
        rp += __http_rope_write_to_buf(body_val, rp)
      else
        memcpy(rp, body, body_len)
        rp += body_len
    raw_store_u64(cw, 40, rp ## u64)
    if resp_to_recycle != 0
      __http_response_recycle(resp_to_recycle)
    if req_ka == 0
      raw_store_u64(cw, 72, 1)
    consumed = raw_load_u64(req, 32) ## i64
    cl = raw_load_u64(req, 40) ## i64
    if cl > 0
      consumed += cl
    nbp = buf_pos + consumed
    if nbp >= buf_end
      raw_store_u64(cw, 24, 0)
      raw_store_u64(cw, 32, 0)
    else
      raw_store_u64(cw, 24, nbp ## u64)
    raw_store_u64(cw, 80, raw_load_u64(cw, 80) + 1)
    if raw_load_u64(cw, 72) != 0
      break
  0

fn __http1_connection_loop(conn, handler) (i64, i64) i64
  st = __http_forge_load_options()
  tls = __http_tls_get()
  rb_size = raw_load_u64(st, 24) ## i64
  if rb_size < 32768
    rb_size = 32768
  cw = malloc(11520 + rb_size) ## i64
  if cw == 0
    close(raw_load_i32(conn, 4))
    raw_store_u32(conn, 12, 1)
    return 0
  memset(cw, 0, 256)
  raw_store_u64(cw, 0, conn ## u64)
  raw_store_u64(cw, 8, handler ## u64)
  raw_store_u64(cw, 16, tls ## u64)
  resp_buf = cw + 11520
  raw_store_u64(cw, 56, resp_buf ## u64)
  raw_store_u64(cw, 64, rb_size ## u64)
  raw_store_u64(cw, 112, 0xFFFF_FFFF_FFFF_FFFF)
  buf = cw + 3328
  req = cw + 192
  while true
    buf_pos = raw_load_u64(cw, 24) ## i64
    buf_end = raw_load_u64(cw, 32) ## i64
    if buf_pos == buf_end
      buf_pos = 0
      buf_end = 0
      raw_store_u64(cw, 24, 0)
      raw_store_u64(cw, 32, 0)
    elsif buf_end == 8192 && buf_pos > 0
      rem = buf_end - buf_pos
      memmove(buf, buf + buf_pos, rem)
      buf_pos = 0
      buf_end = rem
      raw_store_u64(cw, 24, 0)
      raw_store_u64(cw, 32, rem ## u64)
    read_closed = 0
    if buf_end < 8192
      n = __http_sock_read(conn, buf + buf_end, 8192 - buf_end)
      if n <= 0
        if buf_pos == buf_end
          break
        read_closed = 1
      else
        buf_end += n
        raw_store_u64(cw, 32, buf_end ## u64)
    while true
      raw_store_u64(cw, 40, resp_buf ## u64)
      raw_store_u64(cw, 48, (resp_buf + rb_size - 512) ## u64)
      raw_store_u64(cw, 72, 0)
      raw_store_u64(cw, 80, 0)
      __http_refresh_suffixes(tls, st)
      while raw_load_u64(cw, 24) < raw_load_u64(cw, 32) && raw_load_u64(cw, 40) < raw_load_u64(cw, 48)
        err_wv = __http_run_batch_guarded(wvalue_from_bits(w_int(cw)))
        if wvalue_bits(err_wv) == __wv_box_int(1)
          rp_err = raw_load_u64(cw, 40) ## i64
          if rp_err > resp_buf
            __http_sock_write_all(conn, resp_buf, rp_err - resp_buf)
            raw_store_u64(cw, 40, resp_buf ## u64)
          __http_send_500(conn)
          if raw_load_u64(req, 48) == 0
            raw_store_u64(cw, 72, 1)
          consumed_e = raw_load_u64(req, 32) ## i64
          cl_e = raw_load_u64(req, 40) ## i64
          if cl_e > 0
            consumed_e += cl_e
          nbp_e = (raw_load_u64(cw, 24) ## i64) + consumed_e
          if nbp_e >= (raw_load_u64(cw, 32) ## i64)
            raw_store_u64(cw, 24, 0)
            raw_store_u64(cw, 32, 0)
          else
            raw_store_u64(cw, 24, nbp_e ## u64)
          raw_store_u64(cw, 80, raw_load_u64(cw, 80) + 1)
          if raw_load_u64(cw, 72) != 0
            break
        else
          break
      rp_done = raw_load_u64(cw, 40) ## i64
      if rp_done > resp_buf
        __http_sock_write_all(conn, resp_buf, rp_done - resp_buf)
      if raw_load_u64(cw, 72) != 0
        break
      if raw_load_u64(cw, 24) < raw_load_u64(cw, 32) && raw_load_u64(cw, 80) > 0
        next
      break
    if raw_load_u64(cw, 72) != 0
      break
    if raw_load_u64(cw, 80) == 0 && read_closed != 0
      break
    if raw_load_u64(cw, 80) == 0 && (raw_load_u64(cw, 32) ## i64) >= 8192 && raw_load_u64(cw, 24) == 0
      break
  free(cw)
  close(raw_load_i32(conn, 4))
  raw_store_u32(conn, 12, 1)
  0

-> __http_tls_wrap_guarded(sock_wv)
  begin
    w_tls_wrap(wvalue_bits(sock_wv))
    true
  rescue _e
    false

fn __w_http_conn_goroutine_fn(captures_ptr) (i64) i64
  Tungsten.export!("__w_http_conn_goroutine_fn", "i64(ptr)")
  a = (ptr_load_u64(captures_ptr, 0) ## i64) & -16
  conn = raw_load_u64(a, 0) ## i64
  handler = raw_load_u64(a, 8) ## i64
  free(a)
  if w_tls_server_configured() != 0
    if __http_tls_wrap_guarded(wvalue_from_bits(conn | 10)) == false
      close(raw_load_i32(conn, 4))
      raw_store_u32(conn, 12, 1)
      return 0
  __http1_connection_loop(conn, handler)
  0

fn __http_setup_accepted_fd(fd) (i64) i64
  __http_forge_load_options()
  if w_rt_fd_set_nonblocking(fd) < 0
    return -1
  sc = stack_alloc(16)
  raw_store_u32(sc, 0, 1)
  setsockopt(fd ## i32, 6, 1, sc, 4)
  __http_tune_accepted_plat(fd, sc)
  0

fn __http_spawn_conn_handler(fd, handler_cl) (i64, i64) i64
  conn = calloc(1, 48) ## i64
  raw_store_u8(conn, 0, 3)
  raw_store_u32(conn, 4, fd ## u32)
  carg = calloc(1, 16) ## i64
  raw_store_u64(carg, 0, conn ## u64)
  raw_store_u64(carg, 8, handler_cl ## u64)
  cap_slot = stack_alloc(8)
  ptr_store_u64(cap_slot, 0, carg ## u64)
  cl = w_closure_new(__net_http_conn_fn_addr(0), cap_slot, 1)
  w_goroutine_spawn(cl)
  0

fn __w_http_accept_goroutine_fn(captures_ptr) (i64) i64
  Tungsten.export!("__w_http_accept_goroutine_fn", "i64(ptr)")
  a = (ptr_load_u64(captures_ptr, 0) ## i64) & -16
  ls = raw_load_u64(a, 0) ## i64
  handler_cl = raw_load_u64(a, 8) ## i64
  ls_fd = raw_load_i32(ls, 4)
  sc = stack_alloc(64)
  while true
    raw_store_u32(sc, 32, 16)
    fd2 = __net_sext32(accept(ls_fd, sc, sc + 32) ## i64)
    if fd2 >= 0
      if __http_setup_accepted_fd(fd2) == 0
        __http_spawn_conn_handler(fd2, handler_cl)
      else
        close(fd2 ## i32)
      next
    err = __net_errno_get()
    if err == 4
      next
    if __udp_is_eagain?(err)
      w_socket_park(ls_fd ## i64, 1)
      next
    if err == 24 || err == 23
      w_goroutine_yield()
      next
    break
  0

fn __http_clone_listener(origin) (i64) i64
  sc = stack_alloc(48)
  memset(sc, 0, 48)
  raw_store_u32(sc, 32, 16)
  if __net_sext32(ccall_nobox("getsockname", raw_load_i32(origin, 4) ## i64, sc, sc + 32)) < 0
    return 0
  fd = __net_sext32(socket(2, 1, 0) ## i64)
  if fd < 0
    return 0
  raw_store_u32(sc, 36, 1)
  sol = __udp_sol_socket() ## i32
  setsockopt(fd ## i32, sol, __http_so_reuseaddr() ## i32, sc + 36, 4)
  setsockopt(fd ## i32, sol, __http_so_reuseport() ## i32, sc + 36, 4)
  if bind(fd ## i32, sc, 16) < 0 || listen(fd ## i32, 1024) < 0 || w_rt_fd_set_nonblocking(fd) < 0
    close(fd ## i32)
    return 0
  s = calloc(1, 48) ## i64
  raw_store_u8(s, 0, 3)
  raw_store_u32(s, 4, fd ## u32)
  raw_store_u32(s, 8, 1)
  s

fn __w_http_worker_thread_fn(arg) (i64) i64
  Tungsten.export!("__w_http_worker_thread_fn", "ptr(ptr)")
  ls = raw_load_u64(arg, 0) ## i64
  handler = raw_load_u64(arg, 8) ## i64
  worker_id = raw_load_u64(arg, 16) ## i64
  w_rt_set_coop_event_loop(w_event_init())
  worker_ls = ls
  if worker_id > 0
    rp_env = getenv(w_rt_as_str(wvalue_bits("TUNGSTEN_FORGE_REUSEPORT"))) ## i64
    if rp_env != 0 && raw_load_u8(rp_env, 0) != 0 && raw_load_u8(rp_env, 0) != 48
      cloned = __http_clone_listener(ls)
      if cloned != 0
        worker_ls = cloned
  a = calloc(1, 16) ## i64
  raw_store_u64(a, 0, worker_ls ## u64)
  raw_store_u64(a, 8, handler ## u64)
  cap_slot = stack_alloc(8)
  ptr_store_u64(cap_slot, 0, a ## u64)
  w_goroutine_spawn(w_closure_new(__net_http_accept_fn_addr(0), cap_slot, 1))
  w_rt_set_scheduler_persistent(1)
  w_scheduler_run()
  0

fn __w_http_sigint_fn(sig) (i64) i64
  Tungsten.export!("__w_http_sigint_fn", "void(i32)")
  ccall_nobox("_exit", 0 ## i64)
  0

fn w_socket_serve_http(listener, handler, workers_raw) (i64, i64, i64) i64
  Tungsten.export!("w_socket_serve_http")
  __sandbox_gate(wvalue_bits("serve_http"), 0)
  ls = __wv_is_obj?(listener) ? (listener & -16) : 0
  if ls == 0 || raw_load_u8(ls, 0) != 3 || raw_load_i32(ls, 8) == 0
    w_raise_cstr_msg("ArgumentError: serve_http: requires a listening socket")
  w_rt_ignore_sigpipe()
  __http_forge_load_options()
  ccall_nobox("signal", 2 ## i64, __net_http_sigint_fn_addr(0))
  handler_cl = __wv_is_closure?(handler) ? (handler & -16) : 0
  if handler_cl == 0
    w_raise_cstr_msg("TypeError: serve_http: requires a closure")
  workers = __net_sext32(workers_raw)
  if workers <= 0
    ncpu = __http_ncpu_plat()
    workers = ncpu - 2
    min_w = ncpu < 2 ? ncpu : 2
    if workers < min_w
      workers = min_w
  if workers > 1
    w_scheduler_init()
    n_extra = workers - 1
    tids = calloc(n_extra, 8) ## i64
    was = calloc(n_extra, 24) ## i64
    i = 0
    while i < n_extra
      wa = was + i * 24
      raw_store_u64(wa, 0, ls ## u64)
      raw_store_u64(wa, 8, handler_cl ## u64)
      raw_store_u64(wa, 16, (i + 1) ## u64)
      pthread_create(tids + (i << 3), 0, __net_http_worker_fn_addr(0), wa)
      i += 1
    wa0 = stack_alloc(24)
    raw_store_u64(wa0, 0, ls ## u64)
    raw_store_u64(wa0, 8, handler_cl ## u64)
    raw_store_u64(wa0, 16, 0)
    __w_http_worker_thread_fn(wa0)
    i = 0
    while i < n_extra
      pthread_join(ptr_load_u64(tids, i << 3) ## i64, 0)
      i += 1
    free(was)
    free(tids)
  else
    w_scheduler_init()
    if w_rt_get_coop_event_loop() == 0
      w_rt_set_coop_event_loop(w_event_init())
    arg = calloc(1, 16) ## i64
    raw_store_u64(arg, 0, ls ## u64)
    raw_store_u64(arg, 8, handler_cl ## u64)
    cap_slot = stack_alloc(8)
    ptr_store_u64(cap_slot, 0, arg ## u64)
    w_goroutine_spawn(w_closure_new(__net_http_accept_fn_addr(0), cap_slot, 1))
    w_rt_set_scheduler_persistent(1)
    w_scheduler_run()
  0

fn w_http2_serve_connection(conn, handler) (i64, i64) i64
  Tungsten.export!("w_http2_serve_connection", "void(ptr,ptr)")
  __http1_connection_loop(conn, handler)
  0

fn w_http3_serve(port, handler, cert_path, key_path) (i64, i64, i64, i64) i64
  Tungsten.export!("w_http3_serve", "void(i32,ptr,ptr,ptr)")
  w_raise_cstr_msg("RuntimeError: HTTP/3 requires optional ngtcp2/nghttp3 companion libraries")

# ---- TLS / OpenSSL Surface (Stub-Compatible by Default) ----

fn __tls_not_compiled() i64
  w_raise_cstr_msg("RuntimeError: TLS: not compiled in (build with TLS=1 and OpenSSL installed)")

fn w_tls_init() i64
  Tungsten.export!("w_tls_init")
  __tls_not_compiled()

fn w_tls_load_cert(cert_path, key_path) (i64, i64) i64
  Tungsten.export!("w_tls_load_cert", "i64(ptr,ptr)")
  __tls_not_compiled()

fn w_tls_wrap(sock) (i64) i64
  Tungsten.export!("w_tls_wrap")
  __tls_not_compiled()

fn w_tls_client_wrap(sock, hostname) (i64, i64) i64
  Tungsten.export!("w_tls_client_wrap", "i64(i64,ptr)")
  __tls_not_compiled()

fn w_tls_socket_cleanup(sock) (i64) i64
  Tungsten.export!("w_tls_socket_cleanup", "void(ptr)")
  0

fn w_tls_server_configured() i64
  Tungsten.export!("w_tls_server_configured", "i32")
  0

fn w_tls_get_cert_path() i64
  Tungsten.export!("w_tls_get_cert_path", "ptr")
  0

fn w_tls_get_key_path() i64
  Tungsten.export!("w_tls_get_key_path", "ptr")
  0

fn w_tls_read(s, buf, len) (i64, i64, i64) i64
  Tungsten.export!("w_tls_read", "i64(ptr,ptr,i64)")
  __net_errno_set(78)
  -1

fn w_tls_write(s, buf, len) (i64, i64, i64) i64
  Tungsten.export!("w_tls_write", "i64(ptr,ptr,i64)")
  __net_errno_set(78)
  -1

fn w_socket_alpn_protocol(sock) (i64) i64
  Tungsten.export!("w_socket_alpn_protocol")
  0

fn w_crypto_generate_rsa_key(bits) (i64) i64
  Tungsten.export!("w_crypto_generate_rsa_key")
  __tls_not_compiled()

fn w_crypto_rsa_public_jwk(key) (i64) i64
  Tungsten.export!("w_crypto_rsa_public_jwk")
  __tls_not_compiled()

fn w_crypto_rsa_sign_sha256(key, data) (i64, i64) i64
  Tungsten.export!("w_crypto_rsa_sign_sha256")
  __tls_not_compiled()

fn w_crypto_rsa_thumbprint(key) (i64) i64
  Tungsten.export!("w_crypto_rsa_thumbprint")
  __tls_not_compiled()

fn w_crypto_generate_csr(key, domains) (i64, i64) i64
  Tungsten.export!("w_crypto_generate_csr")
  __tls_not_compiled()

fn w_crypto_free_key(key) (i64) i64
  Tungsten.export!("w_crypto_free_key")
  2

# ---- Dynamic libzstd Compressed String Slab & Zstd Runtime ----
# Stored at `@__w_rt_http_state + 40`? Let's allocate a dedicated 96B block at `__http_state_get() + 40` slot!

fn __zstd_table() i64
  hst = __http_state_get()
  p = raw_atomic_load_u64(hst + 40) ## i64
  if p != 0
    return p
  tb = calloc(1, 96) ## i64
  h = __zstd_dlopen_plat()
  if h != 0
    f_dec = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_decompress"))) ## i64
    f_comp = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_compress"))) ## i64
    f_bnd = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_compressBound"))) ## i64
    f_err = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_isError"))) ## i64
    f_max = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_maxCLevel"))) ## i64
    f_cds = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_createDStream"))) ## i64
    f_fds = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_freeDStream"))) ## i64
    f_setp = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_DCtx_setParameter"))) ## i64
    f_dstr = dlsym(h, w_rt_as_str(wvalue_bits("ZSTD_decompressStream"))) ## i64
    if f_dec != 0 && f_comp != 0 && f_bnd != 0 && f_err != 0
      ptr_store_u64(tb, 0, 1 ## u64)
      ptr_store_u64(tb, 8, f_dec ## u64)
      ptr_store_u64(tb, 16, f_comp ## u64)
      ptr_store_u64(tb, 24, f_bnd ## u64)
      ptr_store_u64(tb, 32, f_err ## u64)
      ptr_store_u64(tb, 40, f_max ## u64)
      ptr_store_u64(tb, 48, f_cds ## u64)
      ptr_store_u64(tb, 56, f_fds ## u64)
      ptr_store_u64(tb, 64, f_setp ## u64)
      ptr_store_u64(tb, 72, f_dstr ## u64)
  if raw_atomic_cas_u64(hst + 40, 0 ## u64, tb ## u64) != 0
    return tb
  free(tb)
  raw_atomic_load_u64(hst + 40) ## i64

fn w_slab_init_static_zstd(data, compressed_bytes_raw, total_slots_raw) (i64, i64, i64) i64
  Tungsten.export!("w_slab_init_static_zstd", "void(ptr,i32,i32)")
  slab_addr = ccall_nobox("__rt_string_slab_addr")
  slab = WStringSlabView.at(slab_addr)
  if slab$base != 0
    return 0
  zt = __zstd_table()
  if ptr_load_u64(zt, 0) == 0
    w_raise_cstr_msg("RuntimeError: string slab: zstd runtime unavailable")
  compressed_bytes = __net_zext32(compressed_bytes_raw)
  total_slots = __net_zext32(total_slots_raw)
  data_size = total_slots << 5
  base = __slab_mmap_anon_none(536_870_912)
  pg = sysconf(__sched_sc_pagesize(0) ## i32)
  if pg <= 0
    pg = 4096
  needed = (data_size + pg - 1) & (0 - pg)
  mprotect(base, needed, 3)
  out_sz = ccall_nobox("__rt_call_fn4", ptr_load_u64(zt, 8) ## i64, base, data_size, data, compressed_bytes)
  if (ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 32) ## i64, out_sz) & 0xFFFF_FFFF) != 0 || out_sz != data_size
    w_raise_cstr_msg("RuntimeError: string slab: zstd decompress failed")
  __slab_ensure_hashes(__rt_state())
  slab$base = base ## u64
  slab$next_slot = total_slots ## u32
  slab$page_hwm = needed ## u32
  slab$frozen = 0
  slab$static_slots = total_slots ## u32
  slab$is_static_ro = 0
  slab$intern_built = 0
  pthread_mutex_init(slab_addr + 16, 0)
  w_slab_rebuild_intern()
  0

fn __zstd_hex_nibble(ch) (i64) i64
  if ch >= 48 && ch <= 57
    return ch - 48
  if ch >= 97 && ch <= 102
    return 10 + (ch - 97)
  if ch >= 65 && ch <= 70
    return 10 + (ch - 65)
  -1

fn w_zstd_compress_llvm_escaped(escaped_val) (i64) i64
  Tungsten.export!("w_zstd_compress_llvm_escaped")
  zt = __zstd_table()
  if ptr_load_u64(zt, 0) == 0
    return 0
  sc = stack_alloc(32)
  s = __wv_is_rope?(escaped_val) ? w_rope_flatten(escaped_val) : escaped_val
  w_str_data(s, sc, sc + 8, sc + 16)
  escaped = ptr_load_u64(sc, 8) ## i64
  escaped_len = ptr_load_u64(sc, 16) ## i64
  raw = malloc(escaped_len == 0 ? 1 : escaped_len) ## i64
  raw_len = 0 ## i64
  i = 0 ## i64
  while i < escaped_len
    c = raw_load_u8(escaped, i) ## i64
    if c == 92 && i + 2 < escaped_len
      hi = __zstd_hex_nibble(raw_load_u8(escaped, i + 1) ## i64)
      lo = __zstd_hex_nibble(raw_load_u8(escaped, i + 2) ## i64)
      raw_store_u8(raw, raw_len, ((hi << 4) | lo) ## u8)
      raw_len += 1
      i += 3
    else
      raw_store_u8(raw, raw_len, c ## u8)
      raw_len += 1
      i += 1
  cap = ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 24) ## i64, raw_len)
  comp = malloc(cap == 0 ? 1 : cap) ## i64
  clen = ccall_nobox("__rt_call_fn5", ptr_load_u64(zt, 16) ## i64, comp, cap, raw, raw_len, 3 ## i64)
  free(raw)
  if (ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 32) ## i64, clen) & 0xFFFF_FFFF) != 0
    free(comp)
    return 0
  esc_out_len = clen * 3
  esc_out = malloc(esc_out_len + 1) ## i64
  k = 0 ## i64
  out_i = 0 ## i64
  while k < clen
    b = raw_load_u8(comp, k) ## i64
    nhi = (b >> 4) & 15
    nlo = b & 15
    raw_store_u8(esc_out, out_i, 92)
    raw_store_u8(esc_out, out_i + 1, (nhi < 10 ? (48 + nhi) : (87 + nhi)) ## u8)
    raw_store_u8(esc_out, out_i + 2, (nlo < 10 ? (48 + nlo) : (87 + nlo)) ## u8)
    out_i += 3
    k += 1
  raw_store_u8(esc_out, out_i, 0)
  free(comp)
  res = w_array_new_empty()
  w_array_push(res, w_rt_string_take(esc_out, out_i))
  w_array_push(res, w_int(clen))
  res

fn w_zstd_compress(data_val, level_val) (i64, i64) i64
  Tungsten.export!("w_zstd_compress")
  zt = __zstd_table()
  if ptr_load_u64(zt, 0) == 0
    return 0
  sc = stack_alloc(32)
  src = 0 ## i64
  src_len = 0 ## i64
  if __wv_is_array?(data_val) && WArrayMetaView.at(__wv_arr_ptr(data_val))$ebits == 8
    am = WArrayMetaView.at(__wv_arr_ptr(data_val))
    src = (am$slots ## i64) + (am$start ## i64)
    src_len = am$size ## i64
  else
    s = __wv_is_rope?(data_val) ? w_rope_flatten(data_val) : data_val
    w_str_data(s, sc, sc + 8, sc + 16)
    src = ptr_load_u64(sc, 8) ## i64
    src_len = ptr_load_u64(sc, 16) ## i64
  level = __wv_as_int(level_val)
  if level < 1
    level = 1
  max_lvl = ptr_load_u64(zt, 40) != 0 ? __net_sext32(ccall_nobox("__rt_call_fn0", ptr_load_u64(zt, 40) ## i64)) : 22
  if level > max_lvl
    level = max_lvl
  cap = ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 24) ## i64, src_len)
  out = malloc(cap == 0 ? 1 : cap) ## i64
  if out == 0
    return 0
  n = ccall_nobox("__rt_call_fn5", ptr_load_u64(zt, 16) ## i64, out, cap, src, src_len, level)
  if (ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 32) ## i64, n) & 0xFFFF_FFFF) != 0
    free(out)
    return 0
  res = w_bytes_from_data(out, n)
  free(out)
  res

fn w_zstd_decompress(data_val) (i64) i64
  Tungsten.export!("w_zstd_decompress")
  zt = __zstd_table()
  if ptr_load_u64(zt, 0) == 0 || ptr_load_u64(zt, 48) == 0 || ptr_load_u64(zt, 72) == 0
    return 0
  sc = stack_alloc(32)
  src = 0 ## i64
  src_len = 0 ## i64
  if __wv_is_array?(data_val) && WArrayMetaView.at(__wv_arr_ptr(data_val))$ebits == 8
    am = WArrayMetaView.at(__wv_arr_ptr(data_val))
    src = (am$slots ## i64) + (am$start ## i64)
    src_len = am$size ## i64
  else
    s = __wv_is_rope?(data_val) ? w_rope_flatten(data_val) : data_val
    w_str_data(s, sc, sc + 8, sc + 16)
    src = ptr_load_u64(sc, 8) ## i64
    src_len = ptr_load_u64(sc, 16) ## i64
  ds = ccall_nobox("__rt_call_fn0", ptr_load_u64(zt, 48) ## i64)
  if ds == 0
    return 0
  if ptr_load_u64(zt, 64) != 0
    ccall_nobox("__rt_call_fn3", ptr_load_u64(zt, 64) ## i64, ds, 100 ## i64, 27 ## i64)
  cap = (src_len << 2) + 65536
  out = malloc(cap) ## i64
  if out == 0
    ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
    return 0
  used = 0 ## i64
  in_buf = stack_alloc(24)
  ob_buf = stack_alloc(24)
  ptr_store_u64(in_buf, 0, src ## u64)
  ptr_store_u64(in_buf, 8, src_len ## u64)
  ptr_store_u64(in_buf, 16, 0 ## u64)
  ret = 1 ## i64
  while (ptr_load_u64(in_buf, 16) ## i64) < src_len || ret != 0
    if cap - used < 65536
      ncap = cap << 1
      nout = realloc(out, ncap) ## i64
      if nout == 0
        free(out)
        ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
        return 0
      out = nout
      cap = ncap
    ptr_store_u64(ob_buf, 0, (out + used) ## u64)
    ptr_store_u64(ob_buf, 8, (cap - used) ## u64)
    ptr_store_u64(ob_buf, 16, 0 ## u64)
    before = ptr_load_u64(in_buf, 16) ## i64
    ret = ccall_nobox("__rt_call_fn3", ptr_load_u64(zt, 72) ## i64, ds, ob_buf, in_buf)
    if (ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 32) ## i64, ret) & 0xFFFF_FFFF) != 0
      free(out)
      ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
      return 0
    ob_pos = ptr_load_u64(ob_buf, 16) ## i64
    in_pos = ptr_load_u64(in_buf, 16) ## i64
    used += ob_pos
    if ob_pos == 0 && in_pos == before && ret != 0 && in_pos >= src_len
      free(out)
      ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
      return 0
    if in_pos >= src_len && ret == 0
      break
  ccall_nobox("__rt_call_fn1", ptr_load_u64(zt, 56) ## i64, ds)
  # (a ByteArray holds at most 2 GiB - 1: w_bytes_from_data raises above that and `out` would leak.
  # Zstd.decompress in core/zstd.w is the bounded entry point; this one has no output limit.)
  if used > 2147483647
    free(out)
    return 0
  res = w_bytes_from_data(out, used)
  free(out)
  res
