# Rank nearby Ruby identifiers by the number of insertions, deletions and
# substitutions. Retain the original spelling when comparing case-insensitively.
module DidYouMean
  class SpellChecker
    def initialize(dictionary:)
      @dictionary = dictionary
    end

    def correct(input)
      word = input.to_s.downcase
      limit = [word.size / 3, 1].max
      scores = {}
      @dictionary.each do |entry|
        next if entry.to_s == input.to_s
        candidate = entry.to_s.downcase
        next if (candidate.length - word.length).abs > limit
        score = distance(word, candidate)
        scores[entry] = score if score <= limit
      end
      scores.keys.sort_by { |entry| [scores[entry], entry.to_s] }
    end

    private

    def distance(word, candidate)
      previous = (0..candidate.size).to_a
      word.each_char.with_index do |char, i|
        row = [i + 1]
        candidate.each_char.with_index do |other, j|
          cost = char == other ? 0 : 1
          row << [row[j] + 1, previous[j + 1] + 1, previous[j] + cost].min
        end
        previous = row
      end
      previous.last
    end
  end

  module Correctable
    def corrections
      return [] unless name && receiver
      words = is_a?(NoMethodError) ? receiver.methods : receiver.constants
      SpellChecker.new(dictionary: words).correct(name)
    rescue ArgumentError, NoMethodError
      []
    end

    def detailed_message(did_you_mean: true, **options)
      text = super(**options)
      return text unless did_you_mean
      choices = corrections
      return text if choices.empty?
      text + "\nDid you mean?  " + choices.join("\n               ")
    end
  end
end

class NameError
  include DidYouMean::Correctable
end
