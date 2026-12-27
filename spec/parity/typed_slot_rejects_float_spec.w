# An integer array's slot takes integers only, and so does an atomic cell that
# holds a signed 64-bit integer. Floats used to be truncated into the slot,
# text and nil stored as 0, and an integer past 2^63 kept its low 64 bits.
-> attempt(work)
  begin
    work.call
    "stored"
  rescue error
    error.to_s

-> put(cells, i, value)
  cells[i] = value

cells = i64[2]
cells[0] = 7
<< attempt(->() put(cells, 0, ~1.5))
<< attempt(->() put(cells, 1, "x"))
<< attempt(->() put(cells, 1, nil))
<< cells[0]
<< cells[1]
cells[1] = 2 ** 63 - 1
<< cells[1]

-> store(out, value) (u8[] f64) i64
  out[0] = value
  0

bytes = u8[1]
<< attempt(->() store(bytes, ~99.7))
<< bytes[0]

past = 2 ** 63
<< attempt(->() Atomic.new(past))
counter = Atomic.new(1)
<< attempt(->() counter.store(past))
<< attempt(->() counter.fetch_add(past))
<< counter.load
