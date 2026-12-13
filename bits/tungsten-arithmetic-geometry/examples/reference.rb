# Independent reference scan for envelope.w. There is no square-root sieve here.
# Each c tests all a < c/2 with rad(a) < c / rad(c). Use the smallest-prime
# recurrence for radicals, independent of Tungsten's product sieve.
limit = 1_000_000
rad = Array.new(limit + 1, 1)
factor = Array.new(limit + 1)
2.upto(limit) do |p|
  next if factor[p]
  p.step(limit, p) { |m| factor[m] ||= p }
end
2.upto(limit) do |x|
  p = factor[x]
  k = x / p
  rad[x] = k % p == 0 ? rad[k] : p * rad[k]
end
sorted = (1..limit/2).sort_by { |a| rad[a] }
rows = []
3.upto(limit) do |c|
  next if rad[c] == c
  bound = (c - 1) / rad[c]
  sorted.each do |a|
    break if rad[a] > bound
    next if a * 2 >= c
    b = c - a
    next unless rad[a]*rad[b] <= bound && a.gcd(b) == 1
    rows << [a,b,c,rad[a]*rad[b]*rad[c]]
  end
end
if ARGV.first
  actual = File.readlines(ARGV.fetch(0), chomp: true)
  summary = actual.pop
  raise "missing certificate" unless summary == "Certified four winners through c=#{limit}, #{rows.length} strict hits, sum(c)=#{rows.sum { |r| r[2] }}"
  raise "hit lists differ" unless actual.sort == rows.map { |row| row.join(" ") }.sort
  puts "Two enumerations agree on every row"
end
puts "#{rows.length} strict hits, sum(c)=#{rows.sum { |r| r[2] }}"
rows << [1,1,2,2]
records = []
rows.sort_by { |a,b,c,r| [r,-c] }.each do |a,b,c,r|
  next if records.any? && records.last[2] * r > records.last[3] * c
  records << [a,b,c,r]
end
puts "Undominated rows (including equal ratios)"
records.each { |row| puts row.join(" ") }
