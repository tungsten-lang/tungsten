use ../lib/packing_bounds

# Reference coefficients in r = q^(1/2). Check the first cancellations
# independently of the sign test and of the interval partition.
f = PackingSeries.eisenstein(4, 240)
g = PackingSeries.eisenstein(6, -504)
e = PackingSeries.eisenstein(2, -24)
delta = f.square*f - g.square
if delta.coeff[2] != 1728 || delta.coeff[4] != -24*1728 || delta.coeff[6] != 252*1728
  raise "discriminant coefficients"
phi = (e*f - g).square
if phi.coeff[4] != 518400 || phi.coeff[6] != 31104000-24*518400
  raise "dimension eight phi numerator"
a = PackingSeries.theta(true).square.square
b = PackingSeries.theta(false).square.square - a
bounds = PackingBounds.new
psi = bounds.psi(a, b)
if psi.coeff[0] != 2 || psi.coeff[2] != -464-48*2 || psi.coeff[5] != -3670016
  raise "Leech psi numerator"
if bounds.psi(b, a).coeff[5] != 7340032
  raise "inverted theta series"
checks = bounds.eight + bounds.twenty_four
if checks.size != 9
  raise "missing sign check"
checks.each -> (check)
  count = check.verify
  rows = check.intervals
  if count != rows.size || !rows[0][5] || rows[0][0] != 60000
    raise "missing unbounded interval"
  last = 31400
  rows.each -> (row)
    if !row[5]
      if row[0] != last || row[1] <= row[0] || row[2] != check.radius(row[1])[0] || row[3] != check.radius(row[0])[1]
        raise "gap or inward rounding in " + check.name
      last = row[1]
  if last != 60000
    raise "premature end of finite partition"

bad = 0
begin
  PackingSign.new("wrong sign", 4, phi.scale(-1)).verify
rescue e1
  if e1.to_s.include?("inconclusive")
    bad += 1
begin
  PackingSign.new("wrong order", 5, phi)
rescue e2
  if e2.to_s.include?("low coefficient")
    bad += 1
begin
  PackingSign.new("large tail", 0, PackingSeries.new(phi.coeff, int_pow(23,100), 1)).verify
rescue e3
  if e3.to_s.include?("tail too large")
    bad += 1
if bad != 3
  raise "invalid certificate accepted"
<< "Nine sphere-packing sign checks passed"
