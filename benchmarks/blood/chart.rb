# frozen_string_literal: true

require "csv"

# Five shared widths, displayed without interpolating between algorithms.
dir = ARGV.fetch(0, __dir__)
groups = CSV.read("#{dir}/results.csv", headers: true).group_by { |row| row["case"] }
rounds = groups.values.first.size
widths = [256, 1024, 4096, 16_384, 65_536]
labels = { add: "Add", sub: "Subtract", mul: "Multiply", square: "Square", div: "Divide (2:1)",
           rem: "Remainder (2:1)", xor: "XOR", shl: "Shift left 13", parse: "Parse decimal",
           format: "Format decimal" }

def text(x, y, label, color = "#172c3e", size = 16, anchor = "start", weight = 500)
  puts %(<text x="#{x}" y="#{y}" text-anchor="#{anchor}" font-size="#{size}" font-weight="#{weight}" fill="#{color}">#{label}</text>)
end

puts <<~SVG
  <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 950 616" width="950" height="616" role="img" aria-labelledby="title desc">
  <title id="title">Big integer speed by operand width on Apple M3 Max</title>
  <desc id="desc">Blood leads on many short operations. Tungsten with Cinder leads on wide multiplication, division and conversion. Factors show the faster implementation's speed relative to the other.</desc>
  <rect width="950" height="616" fill="#fafbfc" rx="14"/>
  <g font-family="system-ui, sans-serif">
SVG
text(24, 40, "Big integer speed by operand width", "#172c3e", 25, "start", 700)
text(24, 71, "T  Tungsten faster", "#045b56", 16, "start", 700)
text(218, 71, "B  Blood faster", "#8e3916", 16, "start", 700)
text(395, 71, "≈  Within 10%", "#526475", 16)
text(924, 71, "Apple M3 Max · #{rounds} paired rounds", "#526475", 15, "end")
widths.each_with_index do |bits, i|
  text(259 + 148 * i, 111, "#{bits.to_s.reverse.scan(/.{1,3}/).join(',').reverse} bits", "#35495b", 16, "middle", 650)
end
labels.each_with_index do |(op, label), i|
  y = 125 + 42 * i
  text(24, y + 25, label)
  widths.each_with_index do |bits, j|
    width = %i[div rem].include?(op) ? bits / 2 : bits
    sample = groups.fetch("#{op}-#{bits}-#{width}").map { |r| r["b_ns"].to_f / r["w_ns"].to_f }.sort
    ratio = (sample[(sample.size - 1) / 2] + sample[sample.size / 2]) / 2
    speed = [ratio, 1 / ratio].max
    bg, fg, mark = if speed < 1.10
                     %w[#e9eef2 #425667 ≈]
                   elsif ratio > 1
                     [speed >= 2 ? "#97ddd0" : "#d2f2ec", "#064d49", "T"]
                   else
                     [speed >= 2 ? "#ffc49e" : "#ffe5d3", "#792e12", "B"]
                   end
    puts %(<rect x="#{187 + 148 * j}" y="#{y}" width="144" height="38" rx="5" fill="#{bg}"/>)
    text(259 + 148 * j, y + 25, format("%s  %.2f×", mark, speed), fg, 16, "middle", 650)
  end
end
text(24, 570, "Median paired speed factor · Tungsten Cinder and Blood 0.0.22 · Higher factors indicate a larger lead.", "#435668", 15)
text(24, 595, "Positive integers. Division and remainder reuse a divisor half as wide as the dividend.", "#435668", 15)
puts "</g></svg>"
