# frozen_string_literal: true

# Replay the keys, not the benchmark clock. At 4,096 keys and no
# deletions both implementations have 8,192 slots. A unique tag in a
# non-overflowing Blood group avoids seek_slow regardless of lane order.
mask = (1 << 64) - 1
groups = Array.new(512) { [] }
slots = Array.new(8192)
distances = []
first_matches = 0
4096.times do |i|
  key = 8193 + 2 * i
  mix = (key * 0xd134_2543_de82_ef95) & mask
  rotated = (mix >> 32) | ((mix & 0xffffffff) << 32)
  groups[(rotated >> 1) & 511] << ((rotated >> 25) & 127)

  word = (0xfffa << 48) | key
  word = ((word ^ (word >> 30)) * 0xbf58_476d_1ce4_e5b9) & mask
  word = ((word ^ (word >> 27)) * 0x94d0_49bb_1331_11eb) & mask
  word ^= word >> 31
  slot = word & 8191
  tag = word >> 57
  distance = 0
  distance += 1 while slots[(slot + distance) & 8191]
  distances << distance
  if distance < 16 && distance.times.none? { |j| slots[(slot + j) & 8191] == tag }
    first_matches += 1
  end
  slots[(slot + distance) & 8191] = tag
end
abort "Blood groups overflowed" if groups.any? { |g| g.size > 16 }
puts "Blood group occupancy #{groups.map(&:size).minmax.join('..')}, unique (group,tag) pairs #{groups.sum { |g| g.uniq.size }}"
puts "Tungsten single-candidate hits #{first_matches}/4096, keys displaced 16+ slots #{distances.count { |d| d >= 16 }}"
