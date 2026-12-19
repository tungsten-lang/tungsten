# Project a dense binary CSP onto a set of disjoint signed clauses.
# One true literal from each is enough. Ignore intra-row exclusions
# and any clause outside this relaxation. Two choices in the same row
# with identical exclusions against all other rows are interchangeable
# here, even when the original formula distinguishes them.
use solver
use block_csp

# Mark one position for each variable, plus one to distinguish it from
# an unused variable. Reject a repeated variable in a selected row.
-> wassat_twins_rows(lits, offs, lens, nc, width, pos, sign) (i64[] i64[] i64[] i64 i64 i32[] i32[]) i64
  size = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == width
      off = offs[ci] ## i64
      j = 0 ## i64
      while j < width && pos[lits[off+j].abs] == 0
        j += 1
      if j == width
        return 0 if size >= 128*width
        j = 0
        while j < width
          lit = lits[off+j] ## i64
          v = lit.abs ## i64
          return 0 if pos[v] != 0
          size += 1
          pos[v] = size
          sign[v] = lit
          j += 1
    ci += 1
  size / width

# Two 64-bit words per row in the original domains. A binary clause
# (a b) forbids just the two selected literals -a and -b together.
-> wassat_twins_exclusions(lits, offs, lens, nc, width, pos, sign, rows, masks) (i64[] i64[] i64[] i64 i64 i32[] i32[] i64 i64[]) i64
  count = 0 ## i64
  ci = 0 ## i64
  while ci < nc
    if lens[ci] == 2
      x = lits[offs[ci]] ## i64
      y = lits[offs[ci]+1] ## i64
      if sign[x.abs] == 0-x && sign[y.abs] == 0-y
        a = pos[x.abs]-1 ## i64
        b = pos[y.abs]-1 ## i64
        if a / width != b / width
          i = a%width ## i64
          j = b%width ## i64
          masks[2*(a*rows+b / width)+j / 64] |= 1 << (j%64)
          masks[2*(b*rows+a / width)+i / 64] |= 1 << (i%64)
          count += 1
    ci += 1
  count

# The shared solver can search a whole word of representatives.
# Retain original positions so the masks can be sampled directly.
-> wassat_twins_merge(width, rows, masks, reps, sizes, domains) (i64 i64 i64[] i64[] i32[] i64[]) i64
  merged = 0 ## i64
  i = 0 ## i64
  while i < rows*width
    r = i / width ## i64
    j = 0 ## i64
    while j < sizes[r]
      v = reps[64*r+j] ## i64
      k = 0 ## i64
      while k < 2*rows && masks[i*2*rows+k] == masks[v*2*rows+k]
        k += 1
      break if k == 2*rows
      j += 1
    if j < sizes[r]
      merged += 1
    else
      return 0 if j == 64
      reps[64*r+j] = i
      domains[r] |= 1 << j
      sizes[r] += 1
    reps[64*rows+i] = 64*r+j if reps.size > 64*rows
    i += 1
  merged

-> wassat_twins_project(width, rows, masks, reps, sizes, forbid) (i64 i64 i64[] i64[] i32[] i64[])
  i = 0 ## i64
  while i < rows*64
    if i%64 < sizes[i / 64]
      v = reps[i] ## i64
      j = 0 ## i64
      while j < rows
        mask = 0 ## i64
        k = 0 ## i64
        while k < sizes[j]
          col = reps[64*j+k]%width ## i64
          word = masks[2*(v*rows+j)+col / 64] ## i64
          mask |= 1 << k if (word & (1 << (col%64))) != 0
          k += 1
        forbid[v*rows+j] = mask
        j += 1
    i += 1

-> wassat_domain_twins_refute(formula, width, work, proof = nil)
  nv = formula["nvars"]
  nc = formula["flat_ncl"]
  return false if width < 3 || width > 128 || nv < 2*width || nv > 20000 || nc > 20000000 || formula["flat_lits_bits"] == 32
  lits = formula["flat_lits"] ## i64[]
  offs = formula["flat_offs"] ## i64[]
  lens = formula["flat_lens"] ## i64[]
  pos = i32[nv+1]
  sign = i32[nv+1]
  rows = wassat_twins_rows(lits,offs,lens,nc,width,pos,sign)
  return false if rows < 2
  masks = i64[2*width*rows*rows]
  return false if wassat_twins_exclusions(lits,offs,lens,nc,width,pos,sign,rows,masks) < rows*width
  space = rows*(rows+1)
  domains = i64[space]
  sizes = i32[rows]
  reps = i64[64*rows+(proof == nil ? 0 : rows*width)]
  work[0] = rows
  work[1] = wassat_twins_merge(width,rows,masks,reps,sizes,domains)
  return false if work[1] == 0
  forbid = i64[width*rows*rows]
  wassat_twins_project(width,rows,masks,reps,sizes,forbid)
  choices = i64[space]
  i = 0
  while i < rows
    choices[i] = -1
    i += 1
  limits = wassat_block_limits(WASSAT_BLOCK_NODE_CAP,-1,proof != nil)
  found = wassat_block_csp_dfs(lits,offs,lens,i64[0],i64[0],reps,forbid,
    i64[rows+1],i64[0],domains,choices,i8[space],i64[rows],limits,rows,0,64)
  work[2] = limits[0]
  return false if found || limits[2] != 0
  proof == nil || proof.derive(width,rows,pos,sign,reps,sizes,masks,limits)
