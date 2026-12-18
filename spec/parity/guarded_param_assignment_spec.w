# Assignments inside a platform guard must start with the caller's value
# and remain visible after the guard, including in raw native arguments.
-> guarded_flags(bits) (i64) i64
  on macos || linux
    bits |= 0x4000
  bits

on macos || linux
  raise "lost initial flag bits" if guarded_flags(3) != 0x4003
  << "PASS guarded parameter assignment"
