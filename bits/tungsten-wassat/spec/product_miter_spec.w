# spec: compiled -- each search has 10 s; the tree walker needs up to 23 s.
use spec
use ../lib/wassat

-> pm_and(rows, n_ref, a, b)
  n = n_ref[0] + 1
  n_ref[0] = n
  rows.push("[-n] [a] 0")
  rows.push("[-n] [b] 0")
  rows.push("[n] [-a] [-b] 0")
  n

-> pm_xor(rows, n_ref, a, b)
  n = n_ref[0] + 1
  n_ref[0] = n
  rows.push("[-n] [-a] [-b] 0")
  rows.push("[-n] [a] [b] 0")
  rows.push("[n] [-a] [b] 0")
  rows.push("[n] [a] [-b] 0")
  n

-> pm_accumulate(rows, n_ref, cols, stop, reverse)
  k = 0
  while k <= stop
    xs = cols[k]
    if reverse
      rev = []
      j = xs.size - 1
      while j >= 0
        rev.push(xs[j])
        j -= 1
      xs = rev
      cols[k] = xs
    while xs.size > 1
      a = xs.pop
      b = xs.pop
      c = pm_and(rows, n_ref, a, b)
      s = pm_xor(rows, n_ref, a, b)
      if xs.size > 0 && reverse
        d = xs.pop
        c2 = pm_and(rows, n_ref, s, d)
        c = 0 - pm_and(rows, n_ref, 0 - c, 0 - c2)
        s = pm_xor(rows, n_ref, s, d)
      cols[k + 1].push(c)
      xs.unshift(s)
    k += 1
  out = []
  k = 0
  while k <= stop
    out.push(cols[k][0])
    k += 1
  out

-> pm_ordinary_cols(rows, n_ref, width)
  cols = []
  k = 0
  while k <= 2 * width
    cols.push([])
    k += 1
  i = 0
  while i < width
    j = 0
    while j < width
      cols[i + j].push(pm_and(rows, n_ref, i + 1, width + j + 1))
      j += 1
    i += 1
  cols

-> pm_booth_cols(rows, n_ref, width, stop)
  zero = pm_and(rows, n_ref, 1, -1)
  cols = []
  k = 0
  while k <= 2 * width
    cols.push([])
    k += 1
  yy = [zero]
  j = 0
  while j < width
    yy.push(width + j + 1)
    j += 1
  yy.push(zero); yy.push(zero)
  xx = [zero]
  i = 0
  while i < width
    xx.push(i + 1)
    i += 1
  i = 0
  while i < width
    xx.push(zero)
    i += 1
  j = 0
  while j <= width
    r = yy[j]; p = yy[j + 1]; q = yy[j + 2]
    one = pm_xor(rows, n_ref, p, r)
    two = pm_and(rows, n_ref, 0 - one, pm_xor(rows, n_ref, q, p))
    cols[j].push(q)
    k = j
    while k <= stop
      t1 = pm_and(rows, n_ref, one, xx[k - j + 1])
      t2 = pm_and(rows, n_ref, two, xx[k - j])
      mag = pm_xor(rows, n_ref, t1, t2)
      cols[k].push(pm_xor(rows, n_ref, q, mag))
      k += 1
    j += 2
  cols

-> product_miter_fixture(opened = false, booth = true, width = 4, word = false)
  rows = []
  n_ref = [2 * width]
  stop = 2 * width - 1
  first_all = pm_accumulate(rows, n_ref, pm_ordinary_cols(rows, n_ref, width), stop, false)
  first = word ? first_all : [first_all[stop]]
  cols2 = booth ? pm_booth_cols(rows, n_ref, width, stop) : pm_ordinary_cols(rows, n_ref, width)
  second_all = pm_accumulate(rows, n_ref, cols2, stop, true)
  second = word ? second_all : [second_all[stop]]
  if opened
    second[second.size - 1] = 0 - second[second.size - 1]
  equal = []
  i = 0
  while i < first.size
    n = n_ref[0] + 1
    n_ref[0] = n
    a = first[i]; b = second[i]
    rows.push("[n] [-a] [-b] 0")
    rows.push("[n] [a] [b] 0")
    equal.push(n)
    i += 1
  while equal.size > 1
    a = equal.pop
    b = equal.pop
    n = n_ref[0] + 1
    n_ref[0] = n
    rows.push("[n] [-a] [-b] 0")
    equal.push(n)
  top = equal[0]
  rows.push("[-top] 0")
  wassat_parse_cnf_native("p cnf [n_ref[0]] [rows.size]\n" + rows.join("\n") + "\n")

describe "Fast adder-schedule product miter refuter" ->
  it "refutes ordinary, Booth-recoded, and word-level multiplier miters" ->
    expect(wassat_product_miter_unsat?(product_miter_fixture(false, false, 4, false), clock_ms() + 10000)).to eq(true)
    expect(wassat_product_miter_unsat?(product_miter_fixture(false, true, 4, false), clock_ms() + 10000)).to eq(true)
    expect(wassat_product_miter_unsat?(product_miter_fixture(false, true, 4, true), clock_ms() + 10000)).to eq(true)

  it "declines open SAT miters and expired deadlines" ->
    expect(wassat_product_miter_unsat?(product_miter_fixture(true, false, 4, false), clock_ms() + 10000)).to eq(false)
    expect(wassat_product_miter_unsat?(product_miter_fixture(true, true, 4, false), clock_ms() + 10000)).to eq(false)
    expect(wassat_product_miter_unsat?(product_miter_fixture(true, true, 4, true), clock_ms() + 10000)).to eq(false)
    expect(wassat_product_miter_unsat?(product_miter_fixture(false, true, 4, false), clock_ms() - 1)).to eq(false)

spec_summary
