# Each comparison goes through the same method with dynamic inputs.
# Force edits at block boundaries and exercise the strip and fallback paths.
-> distances(left, right)
  << left.levenshtein(right)
  << right.levenshtein(left)

[31, 32, 63, 64, 65, 127, 128, 129, 2048, 2049].each ->(n)
  distances("a".repeat(n), "b".repeat(n))
  distances("x".repeat(n), "x".repeat(n + 5))
  distances("z".repeat(n), "q" + "z".repeat(n))
  distances("abc".repeat(n) + "X", "abc".repeat(n) + "Y")

distances("a" + "bc".repeat(32) + "d", "d" + "cb".repeat(32) + "a")
distances("kitten".repeat(73), "sitting".repeat(64))
distances("abc".repeat(57), "bc".repeat(51))
distances("st".repeat(100) + "123", "st".repeat(100) + "43")
distances("é".repeat(65), "e".repeat(65))
distances("🙂".repeat(34), "😀".repeat(34))
distances("a", "longer".repeat(32))
distances("", "abc")
