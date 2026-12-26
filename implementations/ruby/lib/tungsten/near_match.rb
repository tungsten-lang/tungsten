# frozen_string_literal: true

module Tungsten
  # The closest of several names to a misspelled one, by the rule of
  # closest_name in compiler/lib/name_hints.w: at most one letter inserted,
  # deleted, replaced or swapped with its neighbour in a name of 3 to 5
  # letters, two up to 8, three beyond. The first of equally close candidates
  # wins, so list the nearest scope first.
  module NearMatch
    module_function

    # The end of an undefined-name message: empty when no candidate is close.
    def help(name, candidates)
      near = closest(name.to_s, candidates.map(&:to_s))
      near ? "\nhelp: did you mean '#{near}'?" : ""
    end

    def closest(name, candidates)
      limit = edit_limit(name.bytesize)
      candidates.uniq
                .reject { |candidate| candidate.empty? || candidate == name || candidate.start_with?("_", "$") }
                .select { |candidate| (candidate.bytesize - name.bytesize).abs <= limit }
                .map { |candidate| [ distance(name.bytes, candidate.bytes), candidate ] }
                .select { |edits, _| edits <= limit }
                .min_by(&:first)&.last
    end

    def edit_limit(length)
      case length
      when 0..2 then 0
      when 3..5 then 1
      when 6..8 then 2
      else 3
      end
    end

    def distance(from, to)
      rows = [ (0..to.size).to_a ]
      from.each_with_index do |letter, i|
        row = [ i + 1 ]
        to.each_with_index do |other, j|
          edits = [ rows[i][j] + (letter == other ? 0 : 1), rows[i][j + 1] + 1, row[j] + 1 ].min
          if i.positive? && j.positive? && letter == to[j - 1] && other == from[i - 1]
            edits = [ edits, rows[i - 1][j - 1] + 1 ].min
          end
          row << edits
        end
        rows << row
      end
      rows.last.last
    end
  end
end
