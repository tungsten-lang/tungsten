# Independent shift/add identities for the diagonal, paired schoolbook rows,
# and equal-width carry and cancellation paths. Include both sides of the
# size-class transitions and each possible short prefix of an eight-word fold.
-> check(label, got, expected)
  if got != expected
    << "FAIL [label] got [got] expected [expected]"
    exit 1

word = 1 << 64
sizes = [5, 7, 8, 9, 10, 11, 12, 15, 16, 17, 21, 23, 24, 25, 31, 32, 33, 39, 40, 41, 63, 64, 65, 95, 96, 97, 127, 128, 129]
sizes.each ->(n)
  bits = n * 64
  power = 1 << bits
  dense = power - 1
  peer = power - 3
  sparse = (1 << (bits - 1)) + word + 1
  check("square [n]", dense * dense, (1 << (bits * 2)) - (power << 1) + 1)
  check("pair [n]", dense * peer, (1 << (bits * 2)) - (power << 2) + 3)
  check("zero rows [n]", dense * sparse, (sparse << bits) - sparse)
  check("sparse square [n]", sparse * sparse, (sparse << (bits - 1)) + (sparse << 64) + sparse)
  check("rectangular [n]", dense * (peer >> 64), (dense << (bits - 64)) - dense)
  check("carry [n]", dense + peer, (power << 1) - 4)
  check("cancel [n]", dense - peer, 2)
  check("negative [n]", peer - dense, -2)
  check("borrow [n]", peer - sparse, (power >> 1) - word - 4)
  check("reverse [n]", sparse - peer, word + 4 - (power >> 1))

  check("and [n]", dense & sparse, sparse)
  check("or [n]", peer | sparse, peer)
  check("xor trim [n]", dense ^ peer, 2)
  check("xor wide [n]", dense ^ sparse, dense - sparse)
  check("low mismatch [n]", peer.cmpabs(dense), -1)
  check("negative mismatch [n]", (0 - dense).cmpabs(peer), 1)
  check("high mismatch [n]", sparse.cmpabs(dense), -1)
  shifts = [1, 7, 13, 32, 63, 64, 65, 127]
  shifts.each ->(k)
    check("shift left [n]/[k]", dense << k, (1 << (bits + k)) - (1 << k))
    check("shift right [n]/[k]", peer >> k, (1 << (bits - k)) - (k == 1 ? 2 : 1))
    check("round down [n]/[k]", (0 - dense) >> k, 0 - (1 << (bits - k)))

  # A full-width heap word ensures the one-limb BigInt paths are used.
  # Propagate through the entire suffix and through a shorter run.
  amount = word - 3
  check("word overflow [n]", dense + amount, power + (word - 4))
  top = 1 << (bits - 64)
  check("word shrink [n]", top - amount, (top - word) + 3)
  middle = 1 << (bits - 128)
  check("partial carry [n]", (top + middle - 1) + amount, top + middle + (word - 4))
  check("partial borrow [n]", (top + middle) - amount, top + (middle - word) + 3)

# Choose a quotient and a remainder independently. None of the expected
# answers use division or reduction. Exercise cold, warm and evicted powers.
divisors = [word - 1, (word >> 1) + 1, word - 57, (word >> 1) - 1]
n = 7
while n <= 35
  scale = 1 << ((n - 1) * 64)
  divisors.each ->(d)
    dividend = (d << ((n - 1) * 64)) - 1
    check("quotient [n]", dividend / d, scale - 1)
    check("remainder [n]", dividend % d, d - 1)
    check("signed quotient [n]", dividend / (0 - d), 1 - scale)
    check("signed remainder [n]", (0 - dividend) % d, 1 - d)
  n += 1

<< "bigint_limb_boundaries_spec: all checks passed"
