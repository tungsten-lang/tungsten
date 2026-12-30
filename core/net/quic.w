# blade/quic — a QUIC v1 client (RFC 9000/9001/9002) carrying HTTP/3 (RFC 9114) with QPACK (RFC 9204).
#
# One thread owns a QuicConn (blade/netpool's H3Conn, or fetch() here) and drives it with
# step(wait_ms): receive what arrived, run the loss/PTO/idle timers, send what may be sent.
#
# Transport
#   Handshake      Initial (ClientHello in CRYPTO, datagram padded to 1200) → server Initial +
#                  Handshake → client Finished → 1-RTT. Retry (integrity tag checked, token
#                  echoed) and Version Negotiation are handled; the server's transport
#                  parameters are validated (connection ids) and applied. Initial keys are
#                  dropped when the first Handshake packet is sent, Handshake keys at
#                  HANDSHAKE_DONE; Initial/Handshake packets may only carry the frames
#                  RFC 9000 §12.4 allows there.
#   Reliability    Every ack-eliciting packet is remembered with the frames it carried.
#                  ACKs mark packets acknowledged or lost (packet threshold 3, time
#                  threshold 9/8 RTT); what a lost packet carried — CRYPTO and STREAM byte
#                  ranges, MAX_DATA / MAX_STREAM_DATA, RESET_STREAM … — is sent again, not
#                  the whole flight. RTT is estimated (latest / smoothed / variance / min);
#                  a probe timeout with exponential backoff sends probes when ACKs stop.
#   Congestion     NewReno: slow start, congestion avoidance, one reduction per recovery
#                  period, initial window 10 packets, minimum 2. A token bucket paces
#                  bursts (16 packets) at 1.25 × cwnd / RTT.
#   Flow control   Sending respects the peer's MAX_DATA / MAX_STREAM_DATA / MAX_STREAMS
#                  (DATA_BLOCKED / STREAM_DATA_BLOCKED when exhausted); receiving
#                  advertises windows that are raised as data arrives and enforced.
#   ACKs           Received packet numbers are kept as at most QUIC_MAX_RANGES ranges
#                  (duplicates are dropped before their frames are read); an ACK is sent
#                  after two ack-eliciting packets, at once on a gap, or after 20 ms.
#   Also           key update (either side), NEW_CONNECTION_ID / retire-prior-to,
#                  PATH_CHALLENGE, stateless reset detection, idle timeout (the smaller of
#                  ours and the peer's) with keepalive PINGs while the owner wants the
#                  connection kept.
# HTTP/3
#   Requests go out on client bidirectional streams (HEADERS + DATA, QPACK static table
#   and literals only — we advertise a zero dynamic table). The server's control stream is
#   read: SETTINGS are kept, GOAWAY stops new requests and names the ones not processed.
#   RESET_STREAM ends a request with the server's error; STOP_SENDING stops an upload.
#
# Not here: 0-RTT, connection migration, path MTU discovery (datagrams stay at 1200
# bytes), ECN, persistent-congestion detection, HyStart; QPACK's dynamic table.
#
# BLADE_QUIC_DEBUG=1 prints handshake and transfer progress (fetch) and adds loss detail to
# stats; BLADE_QUIC_KU_PKTS=n initiates a key update every n packets (testing).

QUIC_MAX_DGRAM = 1200                    # RFC 9000 §14: every QUIC path carries 1200-byte datagrams
QUIC_INIT_RTT_US = 150000                # before the first sample (first probe after ~450 ms)
QUIC_GRANULARITY_US = 1000
QUIC_ACK_DELAY_US = 20000                # how long one ack-eliciting packet may wait for its ACK (< max_ack_delay 25 ms)
QUIC_STREAM_WINDOW = 16 * 1024 * 1024    # receive window per stream
QUIC_CONN_WINDOW = 32 * 1024 * 1024      # receive window for the connection
QUIC_UNI_WINDOW = 1024 * 1024
QUIC_IDLE_MS = 30000                     # the max_idle_timeout we ask for
QUIC_BURST = 16 * 1200                   # pacing bucket
QUIC_MAX_RANGES = 32                     # ACK ranges remembered / sent
QUIC_FLUSH_PACKETS = 64                  # packets per flush before we look at the socket again
QUIC_RECV_BATCH = 10                     # datagrams read before ACKs go out
QUIC_MAX_UNI = 16                        # streams the server may open towards us
QUIC_KU_PACKETS = [Env.get("BLADE_QUIC_KU_PKTS", "").to_i > 0 ? Env.get("BLADE_QUIC_KU_PKTS", "").to_i : 4000000]
QDEBUG = [Env.get("BLADE_QUIC_DEBUG", "") != ""]

# Monotonic microseconds.
-> q_now_us
  ns = ccall_nobox("__w_clock_ns_raw") ## i64
  ns / 1000

-> qv_push(b, v)
  if v < 64
    b.push(v)
  elsif v < 16384
    b.push(0x40 | (v >> 8))
    b.push(v & 255)
  elsif v < 1073741824
    b.push(0x80 | (v >> 24))
    b.push((v >> 16) & 255)
    b.push((v >> 8) & 255)
    b.push(v & 255)
  else
    b.push(0xc0 | ((v >> 56) & 63))
    k = 48
    while k >= 0
      b.push((v >> k) & 255)
      k -= 8
  b

-> qv_len(v)
  return 1 if v < 64
  return 2 if v < 16384
  return 4 if v < 1073741824
  8

# [value, next offset]; raises when the buffer ends inside the integer.
-> qv_get(b, o)
  f = b[o]
  raise "QUIC: truncated frame" if f == nil
  len = 1 << (f >> 6)
  raise "QUIC: truncated frame" if o + len > b.size
  v = f & 63
  k = 1
  while k < len
    v = (v << 8) + b[o + k]
    k += 1
  [v, o + len]

# The same for bytes that are not authenticated yet: nil instead of raising.
-> qv_peek(b, o)
  return nil if o >= b.size
  len = 1 << (b[o] >> 6)
  return nil if o + len > b.size
  v = b[o] & 63
  k = 1
  while k < len
    v = (v << 8) + b[o + k]
    k += 1
  [v, o + len]

# AES encryption of one block for header protection (RFC 9001 §5.4.3), as a typed loop:
# xk is the expanded key (176 bytes for AES-128, 240 for AES-256), sbox the S-box as bytes.
-> q_aes_block(xk, nr, inp, out, sbox, s, t) (u8[] i64 u8[] u8[] u8[] u8[] u8[]) i64
  i = 0 ## i64
  while i < 16
    s[i] = inp[i] ^ xk[i]
    i += 1
  round = 1 ## i64
  while round <= nr
    c = 0 ## i64
    while c < 4
      t[c * 4] = sbox[s[c * 4]]
      t[c * 4 + 1] = sbox[s[((c + 1) & 3) * 4 + 1]]
      t[c * 4 + 2] = sbox[s[((c + 2) & 3) * 4 + 2]]
      t[c * 4 + 3] = sbox[s[((c + 3) & 3) * 4 + 3]]
      c += 1
    k = round * 16 ## i64
    if round < nr
      c = 0
      while c < 4
        a0 = t[c * 4] ## i64
        a1 = t[c * 4 + 1] ## i64
        a2 = t[c * 4 + 2] ## i64
        a3 = t[c * 4 + 3] ## i64
        x0 = ((a0 << 1) ^ ((a0 >> 7) * 0x1b)) & 255
        x1 = ((a1 << 1) ^ ((a1 >> 7) * 0x1b)) & 255
        x2 = ((a2 << 1) ^ ((a2 >> 7) * 0x1b)) & 255
        x3 = ((a3 << 1) ^ ((a3 >> 7) * 0x1b)) & 255
        s[c * 4] = (x0 ^ x1 ^ a1 ^ a2 ^ a3) ^ xk[k + c * 4]
        s[c * 4 + 1] = (a0 ^ x1 ^ x2 ^ a2 ^ a3) ^ xk[k + c * 4 + 1]
        s[c * 4 + 2] = (a0 ^ a1 ^ x2 ^ x3 ^ a3) ^ xk[k + c * 4 + 2]
        s[c * 4 + 3] = (x0 ^ a0 ^ a1 ^ a2 ^ x3) ^ xk[k + c * 4 + 3]
        c += 1
    else
      i = 0
      while i < 16
        s[i] = t[i] ^ xk[k + i]
        i += 1
    round += 1
  i = 0
  while i < 16
    out[i] = s[i]
    i += 1
  16

Q_SBOX = [nil]

-> q_sbox
  if Q_SBOX[0] == nil
    b = ByteArray.new(256)
    i = 0
    while i < 256
      b[i] = AES_SBOX[i]
      i += 1
    Q_SBOX[0] = b
  Q_SBOX[0]

+ QKeys
  ro :key, :iv, :hp, :cs, :secret
  -> new(@secret, @cs = 0x1301, hp = nil)
    e = ByteArray.new(0)
    klen = suite_key_len(@cs)
    @key = hkdf_label_h(@cs, @secret, "quic key", e, klen)
    @iv = hkdf_label_h(@cs, @secret, "quic iv", e, 12)
    if hp == nil
      hp_raw = hkdf_label_h(@cs, @secret, "quic hp", e, klen)
      @hp = @cs == 0x1303 ? hp_raw : (@cs == 0x1302 ? aes256_expand(hp_raw) : aes128_expand(hp_raw))
    else
      @hp = hp

  # The next key generation (RFC 9001 §6): new key and IV, the header protection key stays.
  -> next_gen
    ns = hkdf_label_h(@cs, @secret, "quic ku", ByteArray.new(0), suite_hash_len(@cs))
    QKeys.new(ns, @cs, @hp)

  -> nonce(pn)
    n = bslice(@iv, 0, 12)
    i = 0
    while i < 8
      n[11 - i] = n[11 - i] ^ ((pn >> (8 * i)) & 255)
      i += 1
    n

  # The header protection mask for a packet's sample (the first 5 bytes are used).
  -> mask(sample)
    return chacha_hp_mask(@hp, sample) if @cs == 0x1303
    out = ByteArray.new(16)
    q_aes_block(@hp, @cs == 0x1302 ? 14 : 10, sample, out, q_sbox(), ByteArray.new(16), ByteArray.new(16))
    out

# Per packet-number-space state (Initial, Handshake, Application).
+ QSpace
  rw :tx, :rx, :next_pn, :dropped
  # receiving: packet numbers seen, as ascending [lo, hi] ranges
  rw :largest, :largest_us, :ranges, :floor, :ack_due, :ack_at, :elicit_cnt
  # CRYPTO stream in / out
  rw :crypto_in, :crypto_off, :hsbuf, :cout, :cout_sent, :cout_rtx
  # sent packets awaiting acknowledgement: sent[pn - base] is [pn, sent µs, bytes, frames], or nil
  rw :sent, :base, :head, :largest_acked, :loss_time, :last_elicit, :elicit_out, :probe

  -> new
    @tx = nil
    @rx = nil
    @next_pn = 0
    @dropped = false
    @largest = -1
    @largest_us = 0
    @ranges = []
    @floor = -1
    @ack_due = false
    @ack_at = 0
    @elicit_cnt = 0
    @crypto_in = {}
    @crypto_off = 0
    @hsbuf = ByteArray.new(0)
    @cout = ByteArray.new(0)
    @cout_sent = 0
    @cout_rtx = []
    @sent = []
    @base = 0
    @head = 0
    @largest_acked = -1
    @loss_time = 0
    @last_elicit = 0
    @elicit_out = 0
    @probe = 0

  # Was pn received before (or is it older than what we still remember)?
  -> dup?(pn)
    return true if pn <= @floor
    r = @ranges
    i = r.size - 1
    while i >= 0
      x = r[i]
      return true if pn >= x[0] && pn <= x[1]
      return false if pn > x[1]
      i -= 1
    false

  # Remember a received packet number and decide when it is acknowledged.
  -> note_rx(pn, now, eliciting, immediate)
    in_order = pn == @largest + 1
    if pn > @largest
      @largest = pn
      @largest_us = now
    r = @ranges
    n = r.size
    if n == 0
      r.push([pn, pn])
    else
      last = r[n - 1]
      if pn == last[1] + 1
        last[1] = pn
      elsif pn > last[1]
        r.push([pn, pn])
        if r.size > QUIC_MAX_RANGES
          old = r.shift
          @floor = old[1] if old[1] > @floor
      else
        i = n - 1
        placed = false
        while i >= 0 && !placed
          x = r[i]
          if pn >= x[0]
            placed = true
            if pn > x[1]
              nx = r[i + 1]
              if pn == x[1] + 1 && pn == nx[0] - 1
                x[1] = nx[1]
                r.delete_at(i + 1)
              elsif pn == x[1] + 1
                x[1] = pn
              elsif pn == nx[0] - 1
                nx[0] = pn
              else
                r.insert(i + 1, [pn, pn])
          i -= 1
        if !placed
          f = r[0]
          if pn == f[0] - 1
            f[0] = pn
          else
            r.insert(0, [pn, pn])
    if eliciting
      @elicit_cnt += 1
      if immediate || !in_order || @elicit_cnt >= 2
        @ack_due = true
      elsif @ack_at == 0
        @ack_at = now + QUIC_ACK_DELAY_US
    nil

  # The peer acknowledged an ACK of ours that covered everything up to upto: stop reporting older ranges.
  -> forget_below(upto)
    r = @ranges
    while r.size > 1 && r[0][1] <= upto
      old = r.shift
      @floor = old[1] if old[1] > @floor
    nil

  # ACK frame for what was received (largest first); nil when nothing was.
  -> ack_frame(now, delay_shift)
    r = @ranges
    n = r.size
    return nil if n == 0
    f = ByteArray.new(0)
    f.push(2)
    top = r[n - 1]
    qv_push(f, top[1])
    d = delay_shift > 0 ? (now - @largest_us) >> delay_shift : 0
    d = 0 if d < 0
    qv_push(f, d)
    qv_push(f, n - 1)
    qv_push(f, top[1] - top[0])
    k = n - 2
    while k >= 0
      x = r[k]
      qv_push(f, r[k + 1][0] - x[1] - 2)
      qv_push(f, x[1] - x[0])
      k -= 1
    @ack_due = false
    @ack_at = 0
    @elicit_cnt = 0
    f

  # Drop the acknowledged prefix of the sent list.
  -> compact
    n = @sent.size
    while @head < n && @sent[@head] == nil
      @head += 1
    if @head >= 256
      ns = []
      i = @head
      while i < n
        ns.push(@sent[i])
        i += 1
      @sent = ns
      @base += @head
      @head = 0
    nil

# One stream: what arrived (in order, as segments) and what we send.
+ QStream
  rw :sid, :kind
  rw :chunks, :segs, :len, :fin_at, :rx_max, :rx_limit, :reset_code, :discard, :fresh, :ubuf, :msd_pending
  rw :out, :out_fin, :sent, :rtx, :tx_limit, :fin_sent, :fin_acked, :stopped, :blocked_at, :queued

  -> new(@sid)
    @kind = nil
    @chunks = {}
    @segs = []
    @len = 0
    @fin_at = -1
    @rx_max = 0
    @rx_limit = 0
    @reset_code = nil
    @discard = false
    @fresh = nil
    @ubuf = nil
    @msd_pending = false
    @out = nil
    @out_fin = false
    @sent = 0
    @rtx = []
    @tx_limit = 0
    @fin_sent = false
    @fin_acked = false
    @stopped = false
    @blocked_at = -1
    @queued = false

  -> take(c)
    @len += c.size
    return nil if @discard
    if @fresh != nil
      @fresh.push(c)
    else
      @segs.push(c)
    nil

  -> add(off, d, fin)
    e = off + d.size
    @fin_at = e if fin
    return nil if e <= @len
    if off <= @len
      take(off == @len ? d : bslice(d, @len - off, e - @len))
      drain() if @chunks.size > 0
    else
      c = @chunks[off]
      @chunks[off] = d if c == nil || c.size < d.size
    nil

  # Buffered out-of-order chunks that have become contiguous.
  -> drain
    progress = true
    while progress && @chunks.size > 0
      progress = false
      c = @chunks[@len]
      if c != nil
        @chunks.delete(@len)
        take(c)
        progress = true
      else
        ks = @chunks.keys
        i = 0
        while i < ks.size
          o = ks[i]
          if o < @len
            c = @chunks[o]
            @chunks.delete(o)
            if o + c.size > @len
              take(bslice(c, @len - o, o + c.size - @len))
              progress = true
          i += 1
    nil

  -> data
    bjoin(@segs, @len)

  -> complete?
    @fin_at >= 0 && @len >= @fin_at

  -> tx_pending?
    return false if @stopped || @out == nil
    @rtx.size > 0 || @sent < @out.size || (@out_fin && !@fin_sent)

+ H3Response
  rw :status, :headers, :body, :protocol
  -> new(@status, @headers, @body)
    @protocol = "h3"

H3_SKIP_HEADERS = ["connection", "host", "keep-alive", "proxy-connection", "transfer-encoding", "upgrade"]

+ QuicConn
  ro :resumed_handshake, :requests, :goaway_id, :peer_settings, :last_rx_us
  ro :pkts_out, :pkts_in, :pkts_lost, :cwnd, :srtt, :min_rtt, :bytes_out, :bytes_in

  # ip: the address the caller already resolved (in its partition); resolving again here would
  # be a second live query in the unpartitioned cache.
  -> new(@host, @port, ticket = nil, ip = nil)
    ip = resolve4(@host) if ip == nil
    raise "QUIC: cannot resolve " + @host if ip == nil
    @udp = Udp.new(ip, @port)
    @dcid = brand(8)
    @odcid = @dcid
    @scid = brand(8)
    @token = ByteArray.new(0)
    @retry_scid = nil
    @iscid = nil
    @spaces = [QSpace.new, QSpace.new, QSpace.new]
    initial_keys()
    @tls = Tls13.new(@host, ["h3"], transport_params(), ticket)
    @hs_started = false
    @fin_queued = false
    @hs_complete = false
    @hs_confirmed = false
    @hs_acked = false
    @control_sent = false
    @next_bidi = 0
    @requests = 0
    @udp_closed = false
    @resumed_handshake = false
    @got_server_cid = false
    @got_packet = false
    @streams = {}
    @sendq = []
    @ctl = []
    @msd = []
    @max_data_pending = false
    @ping_pending = false
    @pending = []
    @closed = nil
    @close_sent = false
    # flow control: ours (receive) and the peer's (send)
    @rx_data = 0
    @rx_max_data = QUIC_CONN_WINDOW
    @tx_data = 0
    @tx_max_data = 0
    @conn_blocked_at = -1
    @peer_msd_bidi = 0
    @peer_msd_uni = 0
    @peer_max_bidi = 0
    @peer_max_uni = 0
    @peer_mad = 25000
    @peer_ade = 3
    @peer_idle_ms = 0
    @idle_us = QUIC_IDLE_MS * 1000
    @reset_tokens = []
    @cids = []            # [sequence, cid, reset token] the server issued
    @cid_seq = 0
    @uni_seen = 0
    # RTT, congestion, pacing
    @have_rtt = false
    @srtt = QUIC_INIT_RTT_US
    @rttvar = QUIC_INIT_RTT_US / 2
    @min_rtt = 0
    @latest_rtt = 0
    @pto_count = 0
    @pto_anchor = q_now_us()
    @cwnd = 10 * QUIC_MAX_DGRAM
    @ssthresh = 1 << 40
    @in_flight = 0
    @recovery_start = 0
    @tokens = 10 * QUIC_MAX_DGRAM
    @pace_t = @pto_anchor
    @more = false
    # liveness
    @last_rx_us = @pto_anchor
    @idle_anchor = @pto_anchor
    @elicit_since_rx = false
    @last_ping_us = @pto_anchor
    # key update
    @rx_phase = 0
    @tx_phase = 0
    @rx_prev = nil
    @rx_next = nil
    @phase_pn = 0
    @ku_at = QUIC_KU_PACKETS[0]
    # HTTP/3
    @goaway_id = -1
    @peer_settings = {}
    @got_settings = false
    @ctl_stream = false
    # counters
    @pkts_out = 0
    @pkts_in = 0
    @pkts_lost = 0
    @pkts_dup = 0
    @pkts_bad = 0
    @dup_bytes = 0
    @lost_pns = {}
    @spurious = 0
    @lost_time = 0
    @bytes_out = 0
    @bytes_in = 0

  -> tls
    @tls

  -> initial_keys
    init = hkdf_extract(unhex("38762cf7f55934b34d179ae6a4c80cadccbb7f0a"), @dcid)
    e = ByteArray.new(0)
    @spaces[0].tx = QKeys.new(hkdf_label(init, "client in", e, 32))
    @spaces[0].rx = QKeys.new(hkdf_label(init, "server in", e, 32))
    nil

  -> transport_params
    p = ByteArray.new(0)
    [[0x01, QUIC_IDLE_MS], [0x04, QUIC_CONN_WINDOW], [0x05, QUIC_STREAM_WINDOW], [0x07, QUIC_UNI_WINDOW], [0x09, QUIC_MAX_UNI]].each ->(kv)
      v = ByteArray.new(0)
      qv_push(v, kv[1])
      qv_push(p, kv[0])
      qv_push(p, v.size)
      bappend(p, v)
    qv_push(p, 0x0f)
    qv_push(p, @scid.size)
    bappend(p, @scid)
    p

  # The server's transport parameters (RFC 9000 §18.2), once TLS has authenticated them.
  -> apply_peer_params
    pp = @tls.peer_params
    raise "QUIC: the server sent no transport parameters" if pp == nil
    odcid = nil
    iscid = nil
    rscid = nil
    o = 0
    while o < pp.size
      r = qv_get(pp, o)
      id = r[0]
      r = qv_get(pp, r[1])
      ln = r[0]
      o = r[1]
      raise "QUIC: truncated transport parameters" if o + ln > pp.size
      if id == 0x00
        odcid = bslice(pp, o, ln)
      elsif id == 0x0f
        iscid = bslice(pp, o, ln)
      elsif id == 0x10
        rscid = bslice(pp, o, ln)
      elsif id == 0x02
        @reset_tokens.push(bslice(pp, o, ln)) if ln == 16
      elsif ln > 0 && (id == 0x01 || id == 0x04 || (id >= 0x06 && id <= 0x0b))
        # (only these are integers; other and unknown parameters are opaque bytes)
        v = qv_get(pp, o)[0]
        if id == 0x01
          @peer_idle_ms = v
        elsif id == 0x04
          @tx_max_data = v
        elsif id == 0x06
          @peer_msd_bidi = v
        elsif id == 0x07
          @peer_msd_uni = v
        elsif id == 0x08
          @peer_max_bidi = v
        elsif id == 0x09
          @peer_max_uni = v
        elsif id == 0x0a
          raise "QUIC: invalid ack_delay_exponent" if v > 20
          @peer_ade = v
        elsif id == 0x0b
          raise "QUIC: invalid max_ack_delay" if v >= 16384
          @peer_mad = v * 1000
      o += ln
    # the connection ids the handshake used must be the ones the server authenticated (§7.3)
    raise "QUIC: original_destination_connection_id does not match" if odcid == nil || !beq(odcid, @odcid)
    raise "QUIC: initial_source_connection_id does not match" if iscid == nil || @iscid == nil || !beq(iscid, @iscid)
    if @retry_scid == nil
      raise "QUIC: unexpected retry_source_connection_id" if rscid != nil
    else
      raise "QUIC: retry_source_connection_id does not match" if rscid == nil || !beq(rscid, @retry_scid)
    idle = QUIC_IDLE_MS
    idle = @peer_idle_ms if @peer_idle_ms > 0 && @peer_idle_ms < idle
    @idle_us = idle * 1000
    nil

  # The idle timeout in force (the smaller of ours and the server's), ms.
  -> idle_ms
    @idle_us / 1000

  # ---- sending ----

  # Protect one packet in space sp with this payload (frames).
  -> packet(sp, pl)
    s = @spaces[sp]
    pn = s.next_pn
    s.next_pn = pn + 1
    pl = bcat(pl, ByteArray.new(4 - pl.size)) if pl.size < 4
    h = ByteArray.new(0)
    if sp == 2
      h.push(0x40 | (@tx_phase << 2) | 3)
      bappend(h, @dcid)
    else
      h.push(0xc0 | ((sp == 0 ? 0 : 2) << 4) | 3)
      bpush32(h, 1)
      h.push(@dcid.size)
      bappend(h, @dcid)
      h.push(@scid.size)
      bappend(h, @scid)
      if sp == 0
        qv_push(h, @token.size)
        bappend(h, @token)
        # a datagram that carries an Initial packet is at least 1200 bytes (§14.1)
        want = QUIC_MAX_DGRAM - (h.size + 2 + 4) - 16
        pl = bcat(pl, ByteArray.new(want - pl.size)) if pl.size < want
      ln = 4 + pl.size + 16
      h.push(0x40 | (ln >> 8))
      h.push(ln & 255)
    pn_off = h.size
    bpush32(h, pn & 0xffffffff)
    ct = aead_seal(s.tx.cs, s.tx.key, s.tx.nonce(pn), pl, h)
    pkt = bcat(h, ct)
    sample = bslice(pkt, pn_off + 4, 16)
    m = s.tx.mask(sample)
    pkt[0] = pkt[0] ^ (m[0] & (sp == 2 ? 0x1f : 0x0f))
    i = 0
    while i < 4
      pkt[pn_off + i] = pkt[pn_off + i] ^ m[1 + i]
      i += 1
    pkt

  # Send one packet; remember it when it is ack-eliciting (fr: what it carried).
  -> emit(sp, pl, fr, now)
    s = @spaces[sp]
    pn = s.next_pn
    pkt = packet(sp, pl)
    @udp.send(pkt)
    @pkts_out += 1
    @bytes_out += pkt.size
    if fr != nil && fr.size > 0
      s.sent.push([pn, now, pkt.size, fr])
      s.elicit_out += 1
      s.last_elicit = now
      @in_flight += pkt.size
      @tokens -= pkt.size
      @pto_anchor = now
      if !@elicit_since_rx
        @elicit_since_rx = true
        @idle_anchor = now
    else
      s.sent.push(nil)
    s.compact() if (pn & 127) == 127
    # the first Handshake packet proves the server has our address: Initial keys are done (RFC 9001 §4.9.1)
    discard_space(0) if sp == 1 && @spaces[0].tx != nil
    if sp == 2 && pn >= @ku_at
      # stay far below the AEAD's packet limit: move to the next key generation
      @ku_at = pn + QUIC_KU_PACKETS[0]
      if @hs_confirmed && @rx_next == nil && @tx_phase == @rx_phase
        s.tx = s.tx.next_gen
        @tx_phase = @tx_phase ^ 1
    nil

  -> discard_space(sp)
    s = @spaces[sp]
    i = s.head
    while i < s.sent.size
      rec = s.sent[i]
      @in_flight -= rec[2] if rec != nil
      i += 1
    s.sent = []
    s.base = s.next_pn
    s.head = 0
    s.elicit_out = 0
    s.loss_time = 0
    s.cout_rtx = []
    s.cout_sent = s.cout.size
    s.probe = 0
    s.ack_due = false
    s.ack_at = 0
    s.tx = nil
    s.rx = nil
    s.dropped = true
    @pto_count = 0
    nil

  # Put a stream on the send queue.
  -> enqueue(st)
    if !st.queued
      st.queued = true
      @sendq.push(st.sid)
    nil

  # The next STREAM frame of st that fits in room bytes: [header, data, descriptor];
  # 0 when nothing fits, nil when the stream has nothing it may send now.
  -> stream_frame(st, room)
    sid = st.sid
    if st.rtx.size > 0
      r = st.rtx[0]
      off = r[0]
      hdr = 1 + qv_len(sid) + qv_len(off) + 2
      n = r[1]
      n = room - hdr if n > room - hdr
      return 0 if n <= 0 && r[1] > 0
      fin = r[2] && n == r[1]
      if n == r[1]
        st.rtx.shift
      else
        r[0] = off + n
        r[1] = r[1] - n
      return stream_frame_bytes(st, off, n, fin)
    total = st.out.size
    avail = total - st.sent
    if avail > 0
      allow = avail
      sl = st.tx_limit - st.sent
      cl = @tx_max_data - @tx_data
      allow = sl if sl < allow
      allow = cl if cl < allow
      if allow <= 0
        if sl <= 0 && st.blocked_at != st.tx_limit
          st.blocked_at = st.tx_limit
          f = ByteArray.new(0)
          f.push(0x15)
          qv_push(f, sid)
          qv_push(f, st.tx_limit)
          @ctl.push(f)
        if cl <= 0 && @conn_blocked_at != @tx_max_data
          @conn_blocked_at = @tx_max_data
          f = ByteArray.new(0)
          f.push(0x14)
          qv_push(f, @tx_max_data)
          @ctl.push(f)
        return nil
      off = st.sent
      hdr = 1 + qv_len(sid) + qv_len(off) + 2
      n = allow
      n = room - hdr if n > room - hdr
      return 0 if n <= 0
      fin = st.out_fin && off + n == total
      st.sent = off + n
      @tx_data += n
      st.fin_sent = true if fin
      return stream_frame_bytes(st, off, n, fin)
    if st.out_fin && !st.fin_sent
      return 0 if room < 1 + qv_len(sid) + qv_len(total) + 2
      st.fin_sent = true
      return stream_frame_bytes(st, total, 0, true)
    nil

  -> stream_frame_bytes(st, off, n, fin)
    f = ByteArray.new(0)
    f.push(0x08 | 0x04 | 0x02 | (fin ? 1 : 0))
    qv_push(f, st.sid)
    qv_push(f, off)
    # the length is always written in two bytes so the header size is known beforehand
    f.push(0x40 | (n >> 8))
    f.push(n & 255)
    [f, n > 0 ? bslice(st.out, off, n) : nil, [2, st.sid, off, n, fin]]

  # Frames for an Initial or Handshake packet: [payload, descriptors] or nil.
  -> build_hs(sp, now)
    s = @spaces[sp]
    room = QUIC_MAX_DGRAM - (1 + 4 + 1 + @dcid.size + 1 + @scid.size + 2 + 4) - 16
    room = room - qv_len(@token.size) - @token.size if sp == 0
    parts = []
    fr = []
    size = 0
    if s.ack_due || (s.ack_at != 0 && now >= s.ack_at)
      a = s.ack_frame(now, 0)
      if a != nil
        parts.push(a)
        size += a.size
    while size + 8 < room && (s.cout_rtx.size > 0 || s.cout_sent < s.cout.size)
      off = 0
      n = 0
      if s.cout_rtx.size > 0
        r = s.cout_rtx[0]
        off = r[0]
        n = r[1]
        n = room - size - 8 if n > room - size - 8
        if n == r[1]
          s.cout_rtx.shift
        else
          r[0] = off + n
          r[1] = r[1] - n
      else
        off = s.cout_sent
        n = s.cout.size - off
        n = room - size - 8 if n > room - size - 8
        s.cout_sent = off + n
      if n > 0
        f = ByteArray.new(0)
        f.push(6)
        qv_push(f, off)
        qv_push(f, n)
        parts.push(f)
        parts.push(bslice(s.cout, off, n))
        size += f.size + n
        fr.push([1, off, n])
    if fr.size == 0 && s.probe > 0
      pg = ByteArray.new(1)
      pg[0] = 1
      parts.push(pg)
      fr.push([7])
    return nil if parts.size == 0
    s.probe -= 1 if s.probe > 0 && fr.size > 0
    [bjoin(parts), fr]

  # Frames for a 1-RTT packet: [payload, descriptors] or nil. can: may it be ack-eliciting now
  # (congestion window and pacing allow it, or it is a probe)?
  -> build_app(now, can)
    s = @spaces[2]
    room = QUIC_MAX_DGRAM - (1 + @dcid.size + 4) - 16
    parts = []
    fr = []
    size = 0
    ack_desc = nil
    ack_now = s.ack_due || (s.ack_at != 0 && now >= s.ack_at)
    if ack_now || (can && s.elicit_cnt > 0 && (@sendq.size > 0 || @ctl.size > 0))
      a = s.ack_frame(now, 3)
      if a != nil
        parts.push(a)
        size += a.size
        ack_desc = [6, s.largest]
    if can
      while @ctl.size > 0 && size + @ctl[0].size <= room
        f = @ctl.shift
        parts.push(f)
        size += f.size
        fr.push([3, f])
      if @max_data_pending && size + 9 <= room
        @max_data_pending = false
        f = ByteArray.new(0)
        f.push(0x10)
        qv_push(f, @rx_max_data)
        parts.push(f)
        size += f.size
        fr.push([4])
      while @msd.size > 0 && size + 17 <= room
        sid = @msd.shift
        st = @streams[sid]
        if st != nil
          st.msd_pending = false
          f = ByteArray.new(0)
          f.push(0x11)
          qv_push(f, sid)
          qv_push(f, st.rx_limit)
          parts.push(f)
          size += f.size
          fr.push([5, sid])
      guard = 0
      full = false
      while @sendq.size > 0 && !full && guard < 64
        guard += 1
        sid = @sendq[0]
        st = @streams[sid]
        if st == nil || !st.tx_pending?
          @sendq.shift
          st.queued = false if st != nil
        elsif room - size < 24
          full = true
        else
          r = stream_frame(st, room - size)
          if r == nil
            @sendq.shift
            st.queued = false
          elsif r == 0
            full = true
          else
            parts.push(r[0])
            size += r[0].size
            if r[1] != nil
              parts.push(r[1])
              size += r[1].size
            fr.push(r[2])
            # the next packet starts with another stream that has something to send
            @sendq.shift
            if st.tx_pending?
              @sendq.push(sid)
            else
              st.queued = false
      if fr.size == 0 && (s.probe > 0 || @ping_pending)
        @ping_pending = false
        pg = ByteArray.new(1)
        pg[0] = 1
        parts.push(pg)
        fr.push([7])
    return nil if parts.size == 0
    if fr.size > 0
      fr.push(ack_desc) if ack_desc != nil
      s.probe -= 1 if s.probe > 0
    [bjoin(parts), fr]

  -> pace_refill(now)
    dt = now - @pace_t
    if dt > 0
      rtt = @have_rtt ? @srtt : QUIC_INIT_RTT_US
      rtt = 1000 if rtt < 1000
      @tokens += (dt * @cwnd * 5) / (rtt * 4)
      @tokens = QUIC_BURST if @tokens > QUIC_BURST
      @pace_t = now
    nil

  # Is there 1-RTT data (other than ACKs) waiting to go out?
  -> app_pending?
    @sendq.size > 0 || @ctl.size > 0 || @max_data_pending || @msd.size > 0 || @ping_pending

  # Send what may be sent now: handshake data, ACKs, control frames, retransmissions, stream data.
  -> flush(now)
    return nil if @udp_closed || @closed != nil
    @more = false
    pace_refill(now)
    sp = 0
    while sp < 2
      if @spaces[sp].tx != nil
        n = 0
        pk = build_hs(sp, now)
        while pk != nil && n < 16
          emit(sp, pk[0], pk[1], now)
          n += 1
          pk = @spaces[sp].tx == nil ? nil : build_hs(sp, now)
      sp += 1
    s = @spaces[2]
    if s.tx != nil
      n = 0
      going = true
      while going
        can = s.probe > 0 || (@in_flight + QUIC_MAX_DGRAM <= @cwnd && @tokens >= QUIC_MAX_DGRAM)
        pk = build_app(now, can)
        if pk == nil
          going = false
        else
          emit(2, pk[0], pk[1], now)
          n += 1
          if n >= QUIC_FLUSH_PACKETS
            going = false
            @more = true
    @hs_complete = true if @fin_queued && !@hs_complete && @spaces[1].cout_sent >= @spaces[1].cout.size
    nil

  # ---- receiving ----

  -> decode_pn(truncated, pnlen, largest)
    expected = largest + 1
    win = 1 << (pnlen * 8)
    hwin = win / 2
    mask = win - 1
    cand = (expected - (expected & mask)) | truncated
    if cand <= expected - hwin && cand < (1 << 62) - win
      return cand + win
    if cand > expected + hwin && cand >= win
      return cand - win
    cand

  # A Version Negotiation packet (§6): the server does not speak version 1.
  -> version_negotiation(d, p, dcid, scid)
    return nil if @got_packet || !beq(dcid, @scid) || !beq(scid, @odcid)
    vs = []
    while p + 4 <= d.size
      v = bget32(d, p)
      return nil if v == 1       # it does list ours: a stray or forged packet
      vs.push("0x" + v.to_s(16))
      p += 4
    return nil if vs.size == 0
    @closed = "QUIC: the server does not support QUIC version 1 (it offers " + vs.join(", ") + ")"
    nil

  # A Retry packet (§17.2.5): start over with the server's connection id and its token.
  -> retry(d, start, scid, p, now)
    return nil if @got_packet || @retry_scid != nil || d.size - p < 17 || scid.size == 0 || beq(scid, @odcid)
    tag_off = d.size - 16
    pseudo = ByteArray.new(0)
    pseudo.push(@odcid.size)
    bappend(pseudo, @odcid)
    pseudo = bcat(pseudo, bslice(d, start, tag_off - start))
    want = aes_gcm_seal(unhex("be0c690b9f66575a1d766b54e368c84e"), unhex("461599d35d632bf2239825bb"), ByteArray.new(0), pseudo)
    return nil if !beq(want, bslice(d, tag_off, 16))
    @token = bslice(d, p, tag_off - p)
    @retry_scid = scid
    @dcid = scid
    s = @spaces[0]
    i = s.head
    while i < s.sent.size
      rec = s.sent[i]
      @in_flight -= rec[2] if rec != nil
      i += 1
    s.sent = []
    s.base = s.next_pn
    s.head = 0
    s.elicit_out = 0
    s.loss_time = 0
    s.cout_rtx = []
    s.cout_sent = 0
    initial_keys()
    @pto_count = 0
    @pto_anchor = now
    nil

  -> stateless_reset?(d)
    return false if d.size < 21 || @reset_tokens.size == 0
    tail = bslice(d, d.size - 16, 16)
    i = 0
    while i < @reset_tokens.size
      return true if beq(tail, @reset_tokens[i])
      i += 1
    false

  # Process one datagram; true if a packet in it was authentic.
  -> receive(d, now)
    o = 0
    any = false
    n = d.size
    while o < n
      first = d[o]
      start = o
      sp = 2
      long = (first & 0x80) != 0
      scid = nil
      pn_off = 0
      pkt_end = n
      if long
        return any if o + 7 > n
        version = bget32(d, o + 1)
        p = o + 5
        dl = d[p]
        return any if dl > 20 || p + 2 + dl > n
        dcid = bslice(d, p + 1, dl)
        p = p + 1 + dl
        sl = d[p]
        return any if sl > 20 || p + 1 + sl > n
        scid = bslice(d, p + 1, sl)
        p = p + 1 + sl
        if version == 0
          version_negotiation(d, p, dcid, scid)
          return any
        return any if version != 1 || !beq(dcid, @scid)
        ptype = (first >> 4) & 3
        if ptype == 3
          retry(d, start, scid, p, now)
          return any
        if ptype == 0
          r = qv_peek(d, p)
          return any if r == nil
          p = r[1] + r[0]
        r = qv_peek(d, p)
        return any if r == nil
        pn_off = r[1]
        pkt_end = pn_off + r[0]
        return any if pkt_end > n || r[0] < 20
        sp = ptype == 0 ? 0 : (ptype == 2 ? 1 : -1)
      else
        pn_off = o + 1 + @scid.size
        if pn_off + 20 > n
          @closed = "QUIC: stateless reset" if @hs_complete && stateless_reset?(d)
          return any
      o = pkt_end
      s = sp < 0 ? nil : @spaces[sp]
      if s == nil
        # 0-RTT from a server: not a thing
        nil
      elsif s.rx == nil
        @pending.push(bslice(d, start, pkt_end - start)) if !s.dropped && @pending.size < 16
      else
        m = s.rx.mask(bslice(d, pn_off + 4, 16))
        f0 = first ^ (m[0] & (long ? 0x0f : 0x1f))
        pnlen = (f0 & 3) + 1
        tr = 0
        i = 0
        while i < pnlen
          tr = (tr << 8) | (d[pn_off + i] ^ m[1 + i])
          i += 1
        pn = decode_pn(tr, pnlen, s.largest)
        keys = s.rx
        upd = false
        if !long
          kp = (f0 >> 2) & 1
          if kp != @rx_phase
            if @rx_prev != nil && pn < @phase_pn
              keys = @rx_prev
            else
              @rx_next = s.rx.next_gen if @rx_next == nil
              keys = @rx_next
              upd = true
        hdr = bslice(d, start, pn_off + pnlen - start)
        hdr[0] = f0
        i = 0
        while i < pnlen
          hdr[pn_off - start + i] = (tr >> (8 * (pnlen - 1 - i))) & 255
          i += 1
        pt = aead_open(keys.cs, keys.key, keys.nonce(pn), bslice(d, pn_off + pnlen, pkt_end - pn_off - pnlen), hdr)
        if pt == nil
          @pkts_bad += 1
          @closed = "QUIC: stateless reset" if !long && @hs_complete && stateless_reset?(d)
        elsif s.dup?(pn)
          @pkts_dup += 1
        else
          if upd
            # the peer moved to the next key generation: follow (RFC 9001 §6.2)
            @rx_prev = s.rx
            s.rx = @rx_next
            @rx_next = nil
            @rx_phase = @rx_phase ^ 1
            @phase_pn = pn
            if @tx_phase != @rx_phase
              s.tx = s.tx.next_gen
              @tx_phase = @rx_phase
          if sp == 0 && !@got_server_cid
            @dcid = scid
            @iscid = scid
            @got_server_cid = true
          any = true
          @got_packet = true
          @pkts_in += 1
          @bytes_in += pkt_end - start
          el = frames(sp, pt, now)
          s.note_rx(pn, now, el, sp != 2)
      # (a duplicate is dropped without reading its frames again)
    if any
      @last_rx_us = now
      @idle_anchor = now
      @elicit_since_rx = false
    any

  # Handle the frames of one packet; returns whether it was ack-eliciting.
  -> frames(sp, b, now)
    o = 0
    el = false
    n = b.size
    while o < n
      if b[o] == 0
        o += 1
        next
      r = qv_get(b, o)
      t = r[0]
      o = r[1]
      if sp != 2 && t != 1 && t != 2 && t != 3 && t != 6 && t != 0x1c
        raise "QUIC: frame type 0x" + t.to_s(16) + " in " + (sp == 0 ? "an Initial" : "a Handshake") + " packet"
      if t == 1
        el = true
      elsif t == 2 || t == 3
        o = ack_in(sp, b, o, t, now)
      elsif t == 4
        r = qv_get(b, o)
        sid = r[0]
        r = qv_get(b, r[1])
        code = r[0]
        r = qv_get(b, r[1])
        fsize = r[0]
        o = r[1]
        st = @streams[sid]
        if st != nil && !st.complete?
          if fsize > st.rx_max
            @rx_data += fsize - st.rx_max
            st.rx_max = fsize
          st.reset_code = code if st.reset_code == nil
        el = true
      elsif t == 5
        r = qv_get(b, o)
        sid = r[0]
        r = qv_get(b, r[1])
        code = r[0]
        o = r[1]
        st = @streams[sid]
        if st != nil && st.out != nil && !st.stopped
          # the server does not want (the rest of) this request body
          st.stopped = true
          st.rtx = []
          if !st.fin_acked
            f = ByteArray.new(0)
            f.push(0x04)
            qv_push(f, sid)
            qv_push(f, code)
            qv_push(f, st.sent)
            @ctl.push(f)
        el = true
      elsif t == 6
        r = qv_get(b, o)
        off = r[0]
        r = qv_get(b, r[1])
        len = r[0]
        o = r[1]
        raise "QUIC: truncated CRYPTO frame" if o + len > n
        crypto_in(sp, off, bslice(b, o, len))
        o += len
        el = true
      elsif t == 7
        r = qv_get(b, o)
        o = r[1] + r[0]
        raise "QUIC: truncated NEW_TOKEN frame" if o > n
        el = true
      elsif t >= 8 && t <= 15
        r = qv_get(b, o)
        sid = r[0]
        o = r[1]
        off = 0
        if (t & 4) != 0
          r = qv_get(b, o)
          off = r[0]
          o = r[1]
        len = n - o
        if (t & 2) != 0
          r = qv_get(b, o)
          len = r[0]
          o = r[1]
        raise "QUIC: truncated STREAM frame" if o + len > n
        stream_in(sid, off, bslice(b, o, len), (t & 1) != 0)
        o += len
        el = true
      elsif t == 0x10
        r = qv_get(b, o)
        o = r[1]
        if r[0] > @tx_max_data
          @tx_max_data = r[0]
          wake_streams()
        el = true
      elsif t == 0x11
        r = qv_get(b, o)
        sid = r[0]
        r = qv_get(b, r[1])
        o = r[1]
        st = @streams[sid]
        if st != nil && r[0] > st.tx_limit
          st.tx_limit = r[0]
          enqueue(st) if st.tx_pending?
        el = true
      elsif t == 0x12 || t == 0x13
        r = qv_get(b, o)
        o = r[1]
        if t == 0x12
          @peer_max_bidi = r[0] if r[0] > @peer_max_bidi
        else
          @peer_max_uni = r[0] if r[0] > @peer_max_uni
        el = true
      elsif t == 0x14 || t == 0x16 || t == 0x17 || t == 0x19
        o = qv_get(b, o)[1]
        el = true
      elsif t == 0x15
        r = qv_get(b, o)
        o = qv_get(b, r[1])[1]
        el = true
      elsif t == 0x18
        r = qv_get(b, o)
        seq = r[0]
        r = qv_get(b, r[1])
        rpt = r[0]
        o = r[1]
        cl = b[o]
        raise "QUIC: invalid NEW_CONNECTION_ID frame" if cl == nil || cl < 1 || cl > 20 || o + 1 + cl + 16 > n || rpt > seq
        new_cid(seq, rpt, bslice(b, o + 1, cl), bslice(b, o + 1 + cl, 16))
        o = o + 1 + cl + 16
        el = true
      elsif t == 0x1a
        raise "QUIC: truncated PATH_CHALLENGE frame" if o + 8 > n
        f = ByteArray.new(0)
        f.push(0x1b)
        f = bcat(f, bslice(b, o, 8))
        @ctl.push(f) if @ctl.size < 64
        o += 8
        el = true
      elsif t == 0x1b
        o += 8
        el = true
      elsif t == 0x1c || t == 0x1d
        r = qv_get(b, o)
        code = r[0]
        o = r[1]
        if t == 0x1c
          o = qv_get(b, o)[1]
        r = qv_get(b, o)
        reason = str_of(bslice(b, r[1], r[0]))
        o = r[1] + r[0]
        if @closed == nil
          what = t == 0x1c ? (code >= 0x100 && code < 0x200 ? "TLS alert " + (code - 0x100).to_s : "transport error 0x" + code.to_s(16)) : "HTTP/3 error 0x" + code.to_s(16)
          @closed = "QUIC: connection closed by peer (" + what + (reason.size > 0 ? ", " + reason : "") + ")"
      elsif t == 0x1e
        if !@hs_confirmed
          @hs_confirmed = true
          discard_space(1) if @spaces[1].tx != nil || !@spaces[1].dropped
        el = true
      elsif t == 0x30 || t == 0x31
        if t == 0x31
          r = qv_get(b, o)
          o = r[1] + r[0]
        else
          o = n
        el = true
      else
        raise "QUIC: unknown frame type 0x" + t.to_s(16)
    el

  # An ACK frame: which of our packets arrived, which are lost.
  -> ack_in(sp, b, o, t, now)
    r = qv_get(b, o)
    largest = r[0]
    r = qv_get(b, r[1])
    delay = r[0]
    r = qv_get(b, r[1])
    cnt = r[0]
    r = qv_get(b, r[1])
    first = r[0]
    o = r[1]
    raise "QUIC: malformed ACK frame" if first > largest
    lo = largest - first
    rngs = [lo, largest]
    k = 0
    while k < cnt
      r = qv_get(b, o)
      gap = r[0]
      r = qv_get(b, r[1])
      len = r[0]
      o = r[1]
      hi = lo - gap - 2
      raise "QUIC: malformed ACK frame" if hi < 0 || len > hi
      lo = hi - len
      rngs.push(lo)
      rngs.push(hi)
      k += 1
    if t == 3
      o = qv_get(b, o)[1]
      o = qv_get(b, o)[1]
      o = qv_get(b, o)[1]
    s = @spaces[sp]
    return o if s.tx == nil
    raise "QUIC: ACK of a packet that was never sent" if largest >= s.next_pn
    newly = []
    big = nil
    lowest = s.base + s.head
    i = 0
    while i < rngs.size
      pn = rngs[i]
      hi = rngs[i + 1]
      pn = lowest if pn < lowest
      while pn <= hi
        idx = pn - s.base
        rec = s.sent[idx]
        @spurious += 1 if QDEBUG[0] && rec == nil && sp == 2 && @lost_pns.delete(pn) != nil
        if rec != nil
          s.sent[idx] = nil
          newly.push(rec)
          big = rec if big == nil || rec[0] > big[0]
        pn += 1
      i += 2
    return o if newly.size == 0
    if big[0] == largest
      ad = sp == 2 ? delay << @peer_ade : 0
      update_rtt(now - big[1], ad)
    s.largest_acked = largest if largest > s.largest_acked
    @hs_acked = true if sp == 1
    i = 0
    while i < newly.size
      rec = newly[i]
      s.elicit_out -= 1
      # congestion control: grow only when the window was in use, and not for packets sent before the last loss
      if rec[1] > @recovery_start && @in_flight * 2 >= @cwnd
        if @cwnd < @ssthresh
          @cwnd += rec[2]
        else
          @cwnd += (QUIC_MAX_DGRAM * rec[2]) / @cwnd
      @in_flight -= rec[2]
      fr = rec[3]
      k = 0
      while k < fr.size
        f = fr[k]
        if f[0] == 2
          st = @streams[f[1]]
          st.fin_acked = true if st != nil && f[4]
        elsif f[0] == 6
          s.forget_below(f[1])
        k += 1
      i += 1
    @in_flight = 0 if @in_flight < 0
    detect_lost(sp, now)
    s.compact()
    @pto_count = 0
    @pto_anchor = now
    o

  -> update_rtt(sample, ack_delay)
    sample = QUIC_GRANULARITY_US if sample < QUIC_GRANULARITY_US
    @latest_rtt = sample
    if !@have_rtt
      @have_rtt = true
      @min_rtt = sample
      @srtt = sample
      @rttvar = sample / 2
      return nil
    @min_rtt = sample if sample < @min_rtt
    ack_delay = @peer_mad if @hs_confirmed && ack_delay > @peer_mad
    adj = sample
    adj = sample - ack_delay if sample >= @min_rtt + ack_delay
    dv = @srtt > adj ? @srtt - adj : adj - @srtt
    @rttvar = (3 * @rttvar + dv) / 4
    @srtt = (7 * @srtt + adj) / 8
    nil

  # RFC 9002 §6.1: packets sent before an acknowledged one are lost once three later packets
  # were acknowledged or 9/8 of the RTT has passed; otherwise a timer is set for them.
  -> detect_lost(sp, now)
    s = @spaces[sp]
    s.loss_time = 0
    return nil if s.largest_acked < 0
    rtt = @latest_rtt > @srtt ? @latest_rtt : @srtt
    delay = (rtt * 9) / 8
    delay = QUIC_GRANULARITY_US if delay < QUIC_GRANULARITY_US
    before = now - delay
    last = s.largest_acked - s.base
    last = s.sent.size - 1 if last > s.sent.size - 1
    latest = 0
    nlost = 0
    i = s.head
    while i <= last
      rec = s.sent[i]
      if rec != nil
        if rec[1] <= before || s.largest_acked >= rec[0] + 3
          if QDEBUG[0]
            @lost_pns[rec[0]] = now - rec[1]
            @lost_time += 1 if s.largest_acked < rec[0] + 3
          s.sent[i] = nil
          s.elicit_out -= 1
          @in_flight -= rec[2]
          latest = rec[1] if rec[1] > latest
          nlost += 1
          requeue(sp, rec[3])
        else
          t = rec[1] + delay
          s.loss_time = t if s.loss_time == 0 || t < s.loss_time
      i += 1
    if nlost > 0
      @pkts_lost += nlost
      @in_flight = 0 if @in_flight < 0
      if latest > @recovery_start
        # one window reduction per round of losses (NewReno)
        @recovery_start = now
        @ssthresh = @cwnd / 2
        @ssthresh = 2 * QUIC_MAX_DGRAM if @ssthresh < 2 * QUIC_MAX_DGRAM
        @cwnd = @ssthresh
    nil

  # What a lost packet carried goes out again.
  -> requeue(sp, fr)
    s = @spaces[sp]
    k = 0
    while k < fr.size
      f = fr[k]
      kind = f[0]
      if kind == 1
        s.cout_rtx.push([f[1], f[2]]) if s.tx != nil
      elsif kind == 2
        st = @streams[f[1]]
        if st != nil && !st.stopped && st.out != nil
          st.rtx.push([f[2], f[3], f[4]])
          enqueue(st)
      elsif kind == 3
        @ctl.push(f[1])
      elsif kind == 4
        @max_data_pending = true
      elsif kind == 5
        st = @streams[f[1]]
        if st != nil && !st.msd_pending && !st.complete?
          st.msd_pending = true
          @msd.push(st.sid)
      k += 1
    nil

  -> pto_base
    v = 4 * @rttvar
    v = QUIC_GRANULARITY_US if v < QUIC_GRANULARITY_US
    @srtt + v

  # When the probe timer fires and for which space: [µs, space], or nil when it is not armed.
  -> pto_deadline
    return nil if @spaces[0].loss_time != 0 || @spaces[1].loss_time != 0 || @spaces[2].loss_time != 0
    shift = @pto_count > 10 ? 10 : @pto_count
    dur = pto_base() << shift
    best = nil
    sp = 0
    while sp < 3
      s = @spaces[sp]
      if s.tx != nil && s.elicit_out > 0 && (sp < 2 || @hs_complete)
        t = s.last_elicit + dur
        t += @peer_mad << shift if sp == 2
        best = [t, sp] if best == nil || t < best[0]
      sp += 1
    return best if best != nil
    # nothing in flight, but until the server has shown it accepts our address the client
    # keeps probing: the server may be waiting at its anti-amplification limit (§8.1, RFC 9002 §6.2.2.1)
    return nil if @hs_confirmed || @hs_acked || !@hs_started
    [@pto_anchor + dur, @spaces[1].tx != nil ? 1 : 0]

  -> on_pto(sp, now)
    @pto_count += 1
    @pto_anchor = now
    s = @spaces[sp]
    return nil if s.tx == nil
    # send again what has waited longest (twice at most), else a PING
    k = 0
    i = s.head
    while i < s.sent.size && k < 2
      rec = s.sent[i]
      if rec != nil
        requeue(sp, rec[3])
        k += 1
      i += 1
    if sp == 0 && k == 0 && s.cout.size > 0
      s.cout_rtx.push([0, s.cout.size])
    s.probe = 2
    s.last_elicit = now
    nil

  -> on_timers(now)
    sp = 0
    while sp < 3
      s = @spaces[sp]
      detect_lost(sp, now) if s.tx != nil && s.loss_time != 0 && now >= s.loss_time
      sp += 1
    p = pto_deadline()
    on_pto(p[1], now) if p != nil && now >= p[0]
    if @closed == nil
      if now - @idle_anchor > @idle_us
        @closed = "QUIC: idle timeout"
      elsif @pto_count >= 3 && now - @last_rx_us > dead_after()
        @closed = "QUIC: timed out (no answer from the server)"
    nil

  # How long silence with unanswered probes means the path or the server is gone.
  -> dead_after
    v = 8 * (pto_base() + @peer_mad)
    v = 5000000 if v < 5000000
    v

  # Milliseconds until the connection needs attention again (a timer, pacing, an ACK to send).
  -> wait_ms(now)
    return 0 if @more || @closed != nil
    best = now + 60000000
    sp = 0
    while sp < 3
      s = @spaces[sp]
      if s.tx != nil
        best = s.loss_time if s.loss_time != 0 && s.loss_time < best
        best = s.ack_at if s.ack_at != 0 && s.ack_at < best
        return 0 if s.ack_due || s.probe > 0 || s.cout_sent < s.cout.size || s.cout_rtx.size > 0
      sp += 1
    p = pto_deadline()
    best = p[0] if p != nil && p[0] < best
    t = @idle_anchor + @idle_us
    best = t if t < best
    if @spaces[2].tx != nil && app_pending?() && @in_flight + QUIC_MAX_DGRAM <= @cwnd
      # held back by pacing only
      need = QUIC_MAX_DGRAM - @tokens
      return 0 if need <= 0
      rtt = @have_rtt ? @srtt : QUIC_INIT_RTT_US
      t = now + (need * rtt * 4) / (@cwnd * 5)
      best = t if t < best
    d = best - now
    return 0 if d <= 300
    (d + 999) / 1000

  # ---- CRYPTO and the TLS handshake ----

  -> crypto_in(sp, off, data)
    s = @spaces[sp]
    raise "QUIC: CRYPTO data beyond the handshake buffer" if off + data.size > s.crypto_off + 262144
    if off <= s.crypto_off
      if off + data.size > s.crypto_off
        fresh = off == s.crypto_off ? data : bslice(data, s.crypto_off - off, off + data.size - s.crypto_off)
        s.hsbuf = bcat(s.hsbuf, fresh)
        s.crypto_off = off + data.size
    else
      s.crypto_in[off] = data
    progress = s.crypto_in.size > 0
    while progress
      progress = false
      ks = s.crypto_in.keys
      i = 0
      while i < ks.size
        k = ks[i]
        if k <= s.crypto_off
          c = s.crypto_in[k]
          s.crypto_in.delete(k)
          if k + c.size > s.crypto_off
            s.hsbuf = bcat(s.hsbuf, bslice(c, s.crypto_off - k, k + c.size - s.crypto_off))
            s.crypto_off = k + c.size
          progress = true
        i += 1
    # complete handshake messages go to TLS
    while s.hsbuf.size >= 4 && s.hsbuf.size >= 4 + bget24(s.hsbuf, 1)
      ml = 4 + bget24(s.hsbuf, 1)
      msg = bslice(s.hsbuf, 0, ml)
      s.hsbuf = bslice(s.hsbuf, ml, s.hsbuf.size - ml)
      before = @tls.state
      fin = @tls.feed(msg)
      ch2 = @tls.take_hrr_ch2()
      if ch2 != nil
        # HelloRetryRequest: the second ClientHello continues the Initial CRYPTO stream
        @spaces[0].cout = bcat(@spaces[0].cout, ch2)
      else
        if before == :wait_sh
          @spaces[1].tx = QKeys.new(@tls.c_hs, @tls.cipher)
          @spaces[1].rx = QKeys.new(@tls.s_hs, @tls.cipher)
        if fin != nil
          raise "QUIC: the server did not select h3" if @tls.alpn != "h3"
          apply_peer_params()
          @spaces[2].tx = QKeys.new(@tls.c_ap, @tls.cipher)
          @spaces[2].rx = QKeys.new(@tls.s_ap, @tls.cipher)
          @spaces[1].cout = bcat(@spaces[1].cout, fin)
          @fin_queued = true
    nil

  # ---- streams ----

  -> wake_streams
    @streams.each ->(sid, st)
      enqueue(st) if st.tx_pending?
    nil

  -> new_cid(seq, rpt, cid, token)
    i = 0
    known = false
    while i < @cids.size
      known = true if @cids[i][0] == seq
      i += 1
    @cids.push([seq, cid, token]) if !known && seq > @cid_seq && @cids.size < 8
    if rpt > @cid_seq
      # the server retires the id we use: move to the lowest one it still allows
      pick = nil
      i = 0
      while i < @cids.size
        c = @cids[i]
        pick = c if c[0] >= rpt && (pick == nil || c[0] < pick[0])
        i += 1
      if pick != nil
        old = @cid_seq
        @dcid = pick[1]
        @cid_seq = pick[0]
        @reset_tokens.push(pick[2])
        @reset_tokens.shift if @reset_tokens.size > 4
        f = ByteArray.new(0)
        f.push(0x19)
        qv_push(f, old)
        @ctl.push(f)
        keep = []
        i = 0
        while i < @cids.size
          c = @cids[i]
          if c[0] > @cid_seq
            keep.push(c)
          elsif c[0] != @cid_seq && c[0] != old
            f = ByteArray.new(0)
            f.push(0x19)
            qv_push(f, c[0])
            @ctl.push(f)
          i += 1
        @cids = keep
    nil

  -> stream_in(sid, off, data, fin)
    kind = sid & 3
    st = @streams[sid]
    if st == nil
      if kind == 0
        # a request stream we already finished with (late retransmissions), or one we never opened
        raise "QUIC: data on a stream that was never opened" if sid >= @next_bidi
        return nil
      raise "QUIC: the server opened a stream it may not open" if kind != 3
      raise "QUIC: the server opened too many streams" if sid / 4 >= QUIC_MAX_UNI
      st = QStream.new(sid)
      st.rx_limit = QUIC_UNI_WINDOW
      st.fresh = []
      st.ubuf = ByteArray.new(0)
      @streams[sid] = st
    elsif kind == 2
      raise "QUIC: data on a send-only stream"
    e = off + data.size
    raise "QUIC: the server exceeded the stream's flow control limit" if e > st.rx_limit
    if e > st.rx_max
      @rx_data += e - st.rx_max
      st.rx_max = e
      raise "QUIC: the server exceeded the connection's flow control limit" if @rx_data > @rx_max_data
    @dup_bytes += data.size if e <= st.len
    st.add(off, data, fin)
    # hand out more credit well before the windows are used up
    if st.fin_at < 0 && !st.msd_pending
      win = kind == 0 ? QUIC_STREAM_WINDOW : QUIC_UNI_WINDOW
      if st.rx_limit - st.rx_max < win / 2
        st.rx_limit = st.rx_max + win
        st.msd_pending = true
        @msd.push(sid)
    if @rx_max_data - @rx_data < QUIC_CONN_WINDOW / 2
      @rx_max_data = @rx_data + QUIC_CONN_WINDOW
      @max_data_pending = true
    h3_uni(st) if kind == 3
    nil

  # ---- HTTP/3 ----

  # A stream the server opened: its control stream is read, QPACK and unknown streams are drained.
  -> h3_uni(st)
    return nil if st.discard
    i = 0
    while i < st.fresh.size
      st.ubuf = bcat(st.ubuf, st.fresh[i])
      i += 1
    st.fresh = []
    if st.kind == nil
      r = qv_peek(st.ubuf, 0)
      return nil if r == nil
      st.ubuf = bslice(st.ubuf, r[1], st.ubuf.size - r[1])
      if r[0] == 0
        raise "HTTP/3: a second control stream" if @ctl_stream
        @ctl_stream = true
        st.kind = :control
      else
        # QPACK encoder (2) / decoder (3) streams carry nothing while our table size is zero;
        # push (1) and unknown types are ignored
        st.kind = :other
        st.discard = true
        st.fresh = nil
        st.ubuf = nil
        return nil
    going = true
    while going
      going = false
      b = st.ubuf
      r = qv_peek(b, 0)
      if r != nil
        r2 = qv_peek(b, r[1])
        if r2 != nil
          raise "HTTP/3: oversized control frame" if r2[0] > 65536
          if r2[1] + r2[0] <= b.size
            h3_control(r[0], bslice(b, r2[1], r2[0]))
            st.ubuf = bslice(b, r2[1] + r2[0], b.size - r2[1] - r2[0])
            going = true
    nil

  -> h3_control(t, p)
    if t == 4
      o = 0
      while o < p.size
        r = qv_get(p, o)
        r2 = qv_get(p, r[1])
        o = r2[1]
        @peer_settings[r[0]] = r2[0]
      @got_settings = true
    elsif t == 7
      # GOAWAY: requests on streams from this id on were not and will not be processed
      id = qv_get(p, 0)[0]
      @goaway_id = id if @goaway_id < 0 || id < @goaway_id
    elsif t == 0 || t == 1
      raise "HTTP/3: DATA or HEADERS on the control stream"
    nil

  # Did the server say (GOAWAY) it will not process the request on stream sid?
  -> refused_by_goaway?(sid)
    @goaway_id >= 0 && sid >= @goaway_id

  -> draining?
    @goaway_id >= 0

  -> h3_request_frames(method, path, headers, authority)
    blk = ByteArray.new(0)
    blk.push(0)
    blk.push(0)
    qp_field(blk, ":method", method)
    qp_field(blk, ":scheme", "https")
    qp_field(blk, ":path", path)
    qp_field(blk, ":authority", authority == nil ? @host : authority)
    headers.each ->(h)
      nm = h[0].downcase
      qp_field(blk, nm, h[1]) if !H3_SKIP_HEADERS.include?(nm)
    f = ByteArray.new(0)
    qv_push(f, 1)
    qv_push(f, blk.size)
    bcat(f, blk)

  # One QPACK field line using the static table only.
  -> qp_field(out, name, value)
    nidx = -1
    i = 0
    while i < QPACK_STATIC.size
      e = QPACK_STATIC[i]
      if e[0] == name
        if e[1] == value
          hp_push_int(out, 0xc0, 6, i)
          return out
        nidx = i if nidx < 0
      i += 1
    if nidx >= 0
      hp_push_int(out, 0x50, 4, nidx)
    else
      nb = bytes_of(name)
      hp_push_int(out, 0x20, 3, nb.size)
      bappend(out, nb)
    hp_push_string(out, value)

  -> qpack_decode(b)
    out = []
    r = hp_int(b, 0, 8)
    raise "QPACK: dynamic table references are not supported" if r[0] != 0
    r = hp_int(b, r[1], 7)
    o = r[1]
    while o < b.size
      x = b[o]
      if x >= 128
        raise "QPACK: dynamic table reference" if (x & 0x40) == 0
        r = hp_int(b, o, 6)
        e = QPACK_STATIC[r[0]]
        raise "QPACK: bad static table index" if e == nil
        out.push(e)
        o = r[1]
      elsif x >= 64
        raise "QPACK: dynamic table reference" if (x & 0x10) == 0
        r = hp_int(b, o, 4)
        e = QPACK_STATIC[r[0]]
        raise "QPACK: bad static table index" if e == nil
        vr = hp_string(b, r[1])
        out.push([e[0], vr[0]])
        o = vr[1]
      elsif x >= 32
        huff = (x >> 3) & 1
        r = hp_int(b, o, 3)
        len = r[0]
        o = r[1]
        raise "QPACK: truncated field name" if o + len > b.size
        name = huff == 1 ? str_of(huff_decode(b, o, len)) : str_of(bslice(b, o, len))
        o += len
        vr = hp_string(b, o)
        out.push([name, vr[0]])
        o = vr[1]
      else
        raise "QPACK: post-base reference"
    out

  -> parse_h3(b)
    o = 0
    status = 0
    headers = {}
    # The complete stream is already contiguous and owned for this call.
    # Keep only DATA offsets until framing is checked, then copy once into
    # the exact-sized body. No returned view retains headers or trailers.
    spans = []
    blen = 0
    while o < b.size
      r = qv_get(b, o)
      t = r[0]
      r = qv_get(b, r[1])
      len = r[0]
      o = r[1]
      raise "HTTP/3: truncated frame" if o + len > b.size
      if t == 1
        if status == 0
          hs = qpack_decode(bslice(b, o, len))
          st = 0
          hh = {}
          i = 0
          while i < hs.size
            h = hs[i]
            k = h[0]
            if k == ":status"
              st = h[1].to_i
            elsif k.size > 0 && k.byte_at(0) == 58
              raise "HTTP/3: unexpected pseudo-header " + k
            else
              hh[k] = hh.has_key?(k) ? hh[k] + (k == "set-cookie" ? "\n" : ", ") + h[1] : h[1]
            i += 1
          raise "HTTP/3: response without :status" if st < 100 || st > 999
          # 1xx responses are informational: the real one follows
          if st >= 200 || st == 101
            status = st
            headers = hh
        # (a HEADERS frame after the response's own is its trailer section: not kept)
      elsif t == 0
        raise "HTTP/3: DATA before the response headers" if status == 0
        if len > 0
          spans.push(o)
          spans.push(len)
          blen += len
      o += len
    raise "HTTP/3: the stream ended without a response" if status == 0
    body = ByteArray.new(blen)
    at = 0
    i = 0
    while i < spans.size
      len = spans[i + 1]
      bmove(body, at, b, spans[i], len)
      at += len
      i += 2
    H3Response.new(status, headers, body)

  # ---- the connection: one handshake, then any number of requests ----

  # Receive what arrives within wait_ms (0: only what is already there), run the timers,
  # send what is due. True if an authentic packet arrived.
  -> step(wait_ms = 0)
    return false if @udp_closed
    got = false
    more = false
    # (until the server has answered, receive the way that notices an unreachable port)
    d = @got_packet ? @udp.recv(wait_ms) : @udp.recv_checked(wait_ms)
    now = q_now_us()
    begin
      n = 0
      while d != nil
        got = true if receive(d, now)
        n += 1
        d = n >= QUIC_RECV_BATCH ? nil : @udp.recv(0)
      if @pending.size > 0 && (@spaces[1].rx != nil || @spaces[2].rx != nil)
        again = @pending
        @pending = []
        i = 0
        while i < again.size
          got = true if receive(again[i], now)
          i += 1
      more = n >= QUIC_RECV_BATCH
    rescue e
      # an authenticated packet that breaks the protocol (or a handshake that fails) ends the connection
      fail(e.to_s)
      raise e if !@hs_complete
    return got if @closed != nil
    on_timers(now)
    flush(now)
    # a full batch: more is probably waiting in the socket
    @more = true if more
    got

  # A protocol error of the peer's: tell it, and close.
  -> fail(msg)
    return nil if @closed != nil
    @closed = msg.starts_with?("QUIC") || msg.starts_with?("HTTP/3") || msg.starts_with?("QPACK") ? msg : "QUIC: " + msg
    begin
      sp = @spaces[2].tx != nil ? 2 : (@spaces[1].tx != nil ? 1 : 0)
      if @spaces[sp].tx != nil && !@udp_closed
        cc = ByteArray.new(0)
        cc.push(0x1c)
        qv_push(cc, 0x0a)
        qv_push(cc, 0)
        qv_push(cc, 0)
        @spaces[sp].sent.push(nil)
        @udp.send(packet(sp, cc))
        @close_sent = true
    rescue e2
      nil
    nil

  # Run the handshake until the client Finished is on its way. Raises on failure.
  -> handshake(timeout_ms = 15000)
    return true if @hs_complete
    if !@hs_started
      @hs_started = true
      @spaces[0].cout = @tls.client_hello()
      @pto_anchor = q_now_us()
    t0 = clock_ms()
    while !@hs_complete
      raise @closed if @closed != nil
      w = wait_ms(q_now_us())
      w = 50 if w > 50
      got = step(w)
      << "quic hs +" + (clock_ms() - t0).to_s + " ms: waited " + w.to_s + ", got " + got.to_s + ", " + stats() if QDEBUG[0]
      # (an ICMP "port unreachable" for our Initial: nothing speaks QUIC there — no point in waiting)
      raise "QUIC: UDP port unreachable" if !@got_packet && @udp.errs >= 1
      raise "QUIC: handshake timed out" if !@hs_complete && clock_ms() - t0 > timeout_ms
    raise @closed if @closed != nil
    @resumed_handshake = @tls.resumed
    true

  -> alive?
    @closed == nil && !@udp_closed

  # One request, run to completion (the caller owns the connection).
  -> fetch(method, path, headers, body = nil, timeout_ms = 30000)
    handshake(timeout_ms)
    sid = start_request(method, path, headers, body)
    t0 = clock_ms()
    dbg = t0
    while !stream_complete?(sid)
      raise @closed if @closed != nil
      w = wait_ms(q_now_us())
      w = 50 if w > 50
      step(w)
      keepalive(q_now_us())
      if QDEBUG[0] && clock_ms() - dbg >= 250
        dbg = clock_ms()
        << "quic +" + (dbg - t0).to_s + " ms: rx " + stream_rx(sid).to_s + " held " + @streams[sid].chunks.size.to_s + " tx " + stream_tx(sid).to_s + " in flight " + @in_flight.to_s + "; " + stats()
      if clock_ms() - t0 > timeout_ms
        cancel_stream(sid)
        raise "QUIC: timed out"
    take_response(sid)

  # Streams the server lets us open in total (its initial_max_streams_bidi, raised by MAX_STREAMS).
  -> peer_max_bidi
    @peer_max_bidi

  -> can_open?
    @closed == nil && @goaway_id < 0 && @next_bidi / 4 < @peer_max_bidi

  -> closed_reason
    @closed

  -> open_control
    @control_sent = true
    st = QStream.new(2)
    st.kind = :control_out
    st.tx_limit = @peer_msd_uni
    # stream type 0x00 (control), then an empty SETTINGS frame: QPACK table 0, no push
    st.out = ByteArray.new(3)
    st.out[1] = 4
    @streams[2] = st
    enqueue(st)
    nil

  # Queue a request on a new stream (the handshake must be done) → its stream id.
  # body: a ByteArray or nil. authority: host[:port] when it is not the connection's host.
  -> start_request(method, path, headers, body = nil, authority = nil)
    raise @closed if @closed != nil
    raise "QUIC: the server is going away" if @goaway_id >= 0
    raise "QUIC: no stream credit" if @next_bidi / 4 >= @peer_max_bidi
    open_control() if !@control_sent
    sid = @next_bidi
    @next_bidi += 4
    @requests += 1
    st = QStream.new(sid)
    st.kind = :request
    st.tx_limit = @peer_msd_bidi
    st.rx_limit = QUIC_STREAM_WINDOW
    hf = h3_request_frames(method, path, headers, authority)
    if body != nil && body.size > 0
      dh = ByteArray.new(0)
      qv_push(dh, 0)
      qv_push(dh, body.size)
      st.out = bjoin([hf, dh, body])
    else
      st.out = hf
    st.out_fin = true
    @streams[sid] = st
    enqueue(st)
    sid

  # Has anything of the response arrived (or did the server reset the stream)?
  -> stream_started?(sid)
    st = @streams[sid]
    st != nil && (st.rx_max > 0 || st.fin_at >= 0 || st.reset_code != nil)

  -> stream_complete?(sid)
    st = @streams[sid]
    st != nil && (st.complete? || st.reset_code != nil)

  # Bytes of the response received so far / of the request sent so far.
  -> stream_rx(sid)
    st = @streams[sid]
    st == nil ? 0 : st.len

  -> stream_tx(sid)
    st = @streams[sid]
    st == nil ? 0 : st.sent

  # The server's RESET_STREAM error code for sid, or nil.
  -> stream_reset_code(sid)
    st = @streams[sid]
    st == nil || st.complete? ? nil : st.reset_code

  -> take_response(sid)
    st = @streams[sid]
    raise "QUIC: unknown stream" if st == nil
    if !st.complete?
      code = st.reset_code
      cancel_stream(sid)
      raise "HTTP/3: the server reset the stream (error 0x" + code.to_s(16) + ")"
    data = st.data
    # a response that ends before the request was read whole: stop the upload (RFC 9114 §4.1)
    if st.tx_pending? && @closed == nil
      f = ByteArray.new(0)
      f.push(0x04)
      qv_push(f, sid)
      qv_push(f, 0x100)
      qv_push(f, st.sent)
      @ctl.push(f)
    @streams.delete(sid)
    parse_h3(data)

  # Give up on a request: tell the server to stop sending and stop our own sending.
  -> cancel_stream(sid)
    st = @streams[sid]
    return nil if st == nil
    @streams.delete(sid)
    return nil if @closed != nil || @spaces[2].tx == nil
    if !st.complete? && st.reset_code == nil
      f = ByteArray.new(0)
      f.push(0x05)
      qv_push(f, sid)
      qv_push(f, 0x10c)
      @ctl.push(f)
    if !st.fin_acked && !st.stopped
      f = ByteArray.new(0)
      f.push(0x04)
      qv_push(f, sid)
      qv_push(f, 0x10c)
      qv_push(f, st.sent)
      @ctl.push(f)
    nil

  -> forget_stream(sid)
    cancel_stream(sid)

  # Keep an otherwise quiet connection from reaching the idle timeout.
  -> keepalive(now)
    return nil if !@hs_complete || @closed != nil
    every = @idle_us / 3
    every = 10000000 if every > 10000000
    last = @last_rx_us > @last_ping_us ? @last_rx_us : @last_ping_us
    if now - last > every && @spaces[2].elicit_out == 0
      @last_ping_us = now
      @ping_pending = true
    nil

  -> ping
    @ping_pending = true
    nil

  # Tickets the server sent on this connection (for resuming the next one).
  -> take_tickets
    @tls.take_tickets

  -> stats
    "packets out " + @pkts_out.to_s + " in " + @pkts_in.to_s + " (dup " + @pkts_dup.to_s + ", bad " + @pkts_bad.to_s + ", resent bytes " + @dup_bytes.to_s + ", ranges " + @spaces[2].ranges.size.to_s + ") lost " + @pkts_lost.to_s + (QDEBUG[0] ? " (by time " + @lost_time.to_s + ", spurious " + @spurious.to_s + ")" : "") + ", cwnd " + @cwnd.to_s + ", srtt " + (@srtt / 1000).to_s + " ms, min " + (@min_rtt / 1000).to_s + " ms"

  # Say goodbye (CONNECTION_CLOSE with H3_NO_ERROR unless the peer closed first) and release the socket.
  -> close
    return nil if @udp_closed
    begin
      if @closed == nil && !@close_sent
        cc = ByteArray.new(0)
        if @spaces[2].tx != nil
          cc.push(0x1d)
          qv_push(cc, 0x100)
          qv_push(cc, 0)
          a = @spaces[2].ack_frame(q_now_us(), 3)
          cc = bcat(a, cc) if a != nil
          @udp.send(packet(2, cc))
        else
          sp = @spaces[1].tx != nil ? 1 : 0
          if @spaces[sp].tx != nil && @hs_started
            cc.push(0x1c)
            qv_push(cc, 0)
            qv_push(cc, 0)
            qv_push(cc, 0)
            @udp.send(packet(sp, cc))
    rescue e
      nil
    @closed = "QUIC: closed" if @closed == nil
    @udp.close
    @udp_closed = true
    nil
