# A column is a candidate cover of some of the rows, packed in 30-bit words.
# Return a pair covering every row, or -1. Repetitions are permitted.
+ PairCover
  -> .find(rows,cols,words,head,link) (i64 i64 i64[] i64[] i64[]) i64
    if rows < 1 || rows > 1000000 || cols < 1 || cols > 1000000 then raise "matrix bounds"
    stride = (rows+29) / 30
    bits = 12
    if rows < bits then bits = rows
    count = 1 << bits
    if words.size < cols*stride || head.size < count || link.size < cols then raise "short buffer"
    all = (1 << 30)-1
    last = (1 << ((rows-1)%30+1))-1
    i = 0
    while i < count
      head[i] = -1
      i += 1
    i = 0
    while i < cols
      bucket = words[i*stride] & (count-1)
      link[i] = head[bucket]
      head[bucket] = i
      i += 1
    a = 0
    while a < cols
      start = a*stride
      mask = words[start] & (count-1)
      # Exchange the columns if necessary so that a covers the first row.
      if (mask & 1) != 0
        sub = mask
        while sub >= 0
          b = head[count-1-sub]
          while b >= 0
            j = 0
            other = b*stride
            while j < stride
              target = j == stride-1 ? last : all
              if ((words[start+j] | words[other+j]) & target) != target then break
              j += 1
            if j == stride then return a*cols+b
            b = link[b]
          if sub == 0 then break
          sub = (sub-1) & mask
      a += 1
    -1
