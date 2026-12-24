# frozen_string_literal: true

# Optional, read-only sampling of a local research archive. Use the first
# self-contained scalar statement per family in eight subject areas. Never
# copy imports, proof bodies, helper declarations or named assumptions.
require "csv"
require "json"
require "fileutils"

SUBJECTS = [
  "Real and complex analysis", "Convex and metric geometry", "Combinatorics",
  "Dynamical systems and ergodic theory", "Probability and statistical mechanics",
  "Partial differential equations", "Differential geometry", "Functional analysis"
].freeze

def header(line)
  line = line.split("--", 2).first.to_s
  return unless line.include?(":=")
  name, body = line.split(":=", 2).first.strip
                   .match(/\A(?:\+|theorem|lemma)\s+([\w.]+)\s+(.+)\z/)&.captures
  return unless body && body.size.between?(40, 240) && body.include?(":")
  return unless body.match?(/[=≤≥<>≠]/) && body.match?(/[ℕℝℚℤ]/)
  return unless body.match?(/\A[ a-zA-Z0-9_ℝℚℕℤ≤≥≠→∧∨¬+*\/^=<>():%|\-]+\z/)
  return if body.scan(/\d+/).any? { |n| n.size > 5 }
  return if body.match?(/\^\s*\d{2}/)
  declared = body.scan(/\(([a-zA-Z_][\w ]*)\s*:/).flatten.flat_map(&:split)
  return if declared.empty? || !(body.scan(/[a-zA-Z_]\w*/) - declared).empty?
  [name, body]
end

def collect(root, out, exclusions)
  seen = {}
  exclusions.each do |previous|
    JSON.parse(File.read(previous)).each { |r| seen[r.fetch("source").split(" ", 3).last.strip] = true }
  end
  areas = CSV.read(File.join(root, "data/families.tsv"), col_sep: "\t", quote_char: nil).to_h { |id, area, _| [id, area] }
  rows = CSV.read(File.join(root, "data/quick_pass.tsv"), headers: true, col_sep: "\t", quote_char: nil)
  puts "#{rows.size} families, #{rows.sum { |r| r['manuscripts'].to_i }} manuscripts"
  subjects = rows.select { |row| SUBJECTS.include?(areas[row["family"]]) }
  picks = []
  subjects.each do |row|
    id = row["family"]
    dir = File.dirname(row["notes"])
    raise "unexpected family directory" unless %r{\Afamilies/\d+-[\w-]+\z}.match?(dir)
    Dir.glob(File.join(root, dir, "*.sat")).sort.each do |path|
      File.foreach(path).with_index(1) do |line, n|
        item = header(line)
        next unless item && !seen[item.last]
        seen[item.last] = true
        picks << { id: id, subject: areas[id], path: File.join(dir, File.basename(path)), line: n,
                   name: item.first, source: "+ sample_#{id} #{item.last}\n" }
        break
      end
      break if picks.last&.fetch(:id) == id
    end
  end
  FileUtils.mkdir_p(out)
  File.write(File.join(out, "sample.json"), JSON.pretty_generate(picks))
  puts "#{picks.size} statements from #{subjects.size} screened families"
end

if $PROGRAM_NAME == __FILE__
  abort "usage: ruby sample.rb ARCHIVE OUT_DIR [EXCLUDE_JSON ...]" unless ARGV.size >= 2
  collect(File.expand_path(ARGV[0]), File.expand_path(ARGV[1]), ARGV.drop(2))
end
