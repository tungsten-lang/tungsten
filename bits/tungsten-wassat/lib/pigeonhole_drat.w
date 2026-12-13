# Shared DRAT tail for k+1 mandatory rows of k choices. The caller supplies
# the positive rows and an exclusion for every pair in each column.
-> wassat_drat_row(out, row)
  out.append(row.join(" "))
  out.append(" 0\n")

# Cook's extended-resolution pigeonhole reduction. Drop the last pigeon p
# and last hole h. If i occupied h, it can inherit the hole occupied by p.
# z(i,j) is defined as q(i,j) OR (q(i,h) AND q(p,j)).
-> wassat_drat_pigeonhole(out, matrix, nv)
  q = matrix
  fresh = nv
  while q.size > 2
    m = q.size - 1
    next_rows = []
    i = 0
    while i < m
      row = []
      j = 0
      while j < m - 1
        fresh += 1
        a = q[i][j]
        b = q[i][m-1]
        c = q[m][j]
        out.append("[fresh] [-a] 0\n[fresh] [-b] [-c] 0\n[-fresh] [a] [b] 0\n[-fresh] [a] [c] 0\n")
        row.push(fresh)
        j += 1
      wassat_drat_row(out, row)
      k = 0
      while k < i
        j = 0
        while j < m - 1
          x = row[j]
          y = next_rows[k][j]
          c = q[m][j]
          out.append("[-x] [-y] [c] 0\n[-x] [-y] 0\n")
          j += 1
        k += 1
      next_rows.push(row)
      i += 1
    q = next_rows
  out.append("0\n")
