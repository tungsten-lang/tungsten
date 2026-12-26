# frozen_string_literal: true

module Tungsten
  # "Did you mean" for misspelled names, by the rules of core/runtime/near_match.w.
  module NearMatch
    module_function

    # The end of an "undefined ..." message: empty when no candidate is close.
    def did_you_mean(name, candidates)
      near = nearest(name.to_s, candidates.map(&:to_s))
      near ? " — did you mean '#{near}'?" : ""
    end

    def nearest(name, candidates)
      limit = edit_limit(name.bytesize)
      candidates.uniq
                .reject { |candidate| candidate.empty? || candidate == name || candidate.match?(/\A__/) }
                .select { |candidate| (candidate.bytesize - name.bytesize).abs <= limit }
                .map { |candidate| [distance(name.bytes, candidate.bytes), candidate] }
                .select { |edits, _| edits <= limit }
                .min&.last
    end

    def edit_limit(length)
      case length
      when 0..2 then 0
      when 3..4 then 1
      when 5..8 then 2
      else 3
      end
    end

    # Letters to insert, delete, replace or swap with their neighbour.
    def distance(from, to)
      rows = [(0..to.size).to_a]
      from.each_with_index do |letter, i|
        row = [i + 1]
        to.each_with_index do |other, j|
          edits = [rows[i][j] + (letter == other ? 0 : 1), rows[i][j + 1] + 1, row[j] + 1].min
          if i.positive? && j.positive? && letter == to[j - 1] && other == from[i - 1]
            edits = [edits, rows[i - 1][j - 1] + 1].min
          end
          row << edits
        end
        rows << row
      end
      rows.last.last
    end
  end
end
