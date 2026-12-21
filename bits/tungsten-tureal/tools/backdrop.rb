# Validate the paired Saltglass clocks used by both rendering studies.
def pairs(prefix, name, raw, tag = "Sea", warmups: false)
  path = File.directory?(prefix) ? File.join(prefix,"#{name}.log") : "#{prefix}-#{name}.log"
  lines = File.readlines(path, chomp: true)
  raw.concat(["", name] + lines)
  abort "Incomplete #{name}" unless lines.include?("PASS #{tag} #{warmups ? 150 : 120} matched frames, equal submissions, route and audio")
  rows = lines.grep(/^#{tag} /).map do |line|
    parts = line.split.drop(1)
    abort "Bad #{name} row" unless parts.size == (name == "pixels" ? 8 : 11)
    parts.map { |n| Float(n) }
  end
  frames = [156,229,343,630,841].flat_map { |n| ((warmups ? n-6 : n)...n+24).to_a }
  abort "Missing pairs in #{name}" unless rows.size == 2*frames.size
  rows.each_slice(2).with_index.map do |(a,b),i|
    f = frames[i]
    side = (f + (name.end_with?("2") ? 1 : 0)) % 2
    abort "Order #{name} #{f}" unless a.first(2) == [f,side] && b.first(2) == [f,1-side]
    abort "Counts #{name} #{f}" unless a.last(5) == b.last(5)
    side.zero? ? [a,b] : [b,a]
  end
end

def percentile(values, p = 0.5)
  values.sort[(p * values.size).ceil - 1]
end

def table(head, rows)
  header = head.map { |name| "<th>#{name}</th>" }.join
  body = rows.map do |row|
    cells = row.map { |v| "<td>#{v.is_a?(Float) ? format('%.2f', v) : v}</td>" }.join
    "<tr>#{cells}</tr>"
  end.join
  "<table><thead><tr>#{header}</tr></thead><tbody>#{body}</tbody></table>"
end

def clocks(name, pairs, index = 2, p = 0.5)
  x, y = pairs.transpose.map { |rows| rows.map { |row| row.fetch(index) } }
  [name, percentile(x,p), percentile(y,p), percentile(x.zip(y).map { |a,b| b-a },p)]
end
