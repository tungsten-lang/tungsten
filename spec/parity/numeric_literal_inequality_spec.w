# Keep values boxed as in a decoded set of transform matrix rows.
row = [~0.0, ~1.0, ~0.5, ~0.25]
raise "zero literal" if row[0] != 0 || !(row[0] == 0)
raise "right literal" if row[1] != 1 || !(row[1] == 1)
raise "left literal" if 1 != row[1] || !(1 == row[1])
raise "exact decimal" if row[2] != 0.5 || !(row[2] == 0.5)
raise "different values" if !(row[3] != 1) || row[3] == 1
<< "PASS boxed float equality and inequality with numeric literals"
