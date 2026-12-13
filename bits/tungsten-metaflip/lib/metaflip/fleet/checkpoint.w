# A checkpoint is replaced by rename. Lock a stable sibling inode so every
# writer compares against the last completed publication for this shape.
use ../rect
use refinement_artifacts

-> ffck_lock(path) (String) i64
  handle = ccall("__w_file_handle_open", path + ".lock", "a")
  if handle == nil
    return 0
  fp = handle ## i64
  fd = ccall_nobox("fileno", fp) ## i64
  exclusive = 2 ## i64  # LOCK_EX
  if ccall_nobox("flock", fd, exclusive) != 0
    z = ccall_nobox("fclose", fp)
    return 0
  fp

-> ffck_unlock(fp) (i64) i64
  ccall_nobox("fclose", fp)

# Resolve the parent even for outputs which do not exist yet. Rename replaces
# the final directory entry, so the filename itself must stay literal.
-> ffck_output_path(path) (String)
  parent = File.realpath(File.dirname(path))
  if parent == nil
    return File.expand_path(path)
  parent + "/" + File.basename(path)

-> ffck_conflict(best_path, status_path) (String String) i64
  best = ffck_output_path(best_path)
  status = ffck_output_path(status_path)
  if best == status || best + ".lock" == status || best + ".provenance" == status
    return 1
  0

-> ffck_better(rank, bits, other_rank, other_bits) (i64 i64 i64 i64) i64
  if rank < other_rank || (rank == other_rank && bits < other_bits)
    return 1
  0

# The narrow and rectangular workers share their flat best-view layout.
# Reload through the exact gate under the lock. An unreadable or invalid
# incumbent must survive for inspection. Only an explicit reset bypasses it.
-> ffck_publish_locked(st, path, provenance, reset) (i64[] String String i64) i64
  rank = ffw_best_rank(st) ## i64
  n = st[2] ## i64
  rect = st[3] > 49
  if reset == 0 && File.exists?(path)
    capacity = ffw_capacity(st) ## i64
    old = i64[ffw_state_size(capacity)]
    prior = 0 ## i64
    if rect
      prior = ffr_load_scheme_cap(old, path, n, ffr_shape_m(st), ffr_shape_p(st), capacity, 1, 0, 1, 1, 1)
    else
      prior = ffw_load_scheme_cap(old, path, n, capacity, 1, 0, 1, 1, 1)
    if prior < 1
      return 0 - 1
    if ffck_better(rank, ffw_best_bits(st), prior, ffw_best_bits(old)) == 0
      return prior
  if rect
    if ffr_verify_best_exact(st, n, ffr_shape_m(st), ffr_shape_p(st)) != 1
      return 0 - 1
  elsif ffw_verify_best_exact(st, n) != 1
    return 0 - 1
  body = ffw_view_text(st, st[47], st[48], st[49], 0 - 1, rank)
  if ffrf_atomic(path, body, "checkpoint") != 1
    return 0 - 1
  # Provenance is optional telemetry. Never leave an older winner's event
  # attached to a new certificate if the sidecar cannot be written.
  if !rect
    if provenance == "" || ffrf_atomic(path + ".provenance", provenance, "provenance") != 1
      z = file_unlink(path + ".provenance")
  rank

-> ffck_publish(st, path, provenance, reset) (i64[] String String i64) i64
  fp = ffck_lock(path) ## i64
  if fp == 0
    return 0 - 1
  result = ffck_publish_locked(st, path, provenance, reset) ## i64
  z = ffck_unlock(fp)
  result
