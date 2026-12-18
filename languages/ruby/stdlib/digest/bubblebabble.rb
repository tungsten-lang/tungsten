require "digest"

module Digest
  def self.bubblebabble(value)
    source = String.try_convert(value) || raise(TypeError, "expected String")
    vowels = "aeiouy"
    consonants = "bcdfghklmnprstvzx"
    out = +"x"
    seed = 1
    index = 0
    while index < source.bytesize
      first = source.getbyte(index)
      out << vowels[((first >> 6) + seed) % 6]
      out << consonants[(first >> 2) & 15]
      out << vowels[((first & 3) + seed / 6) % 6]
      second = source.getbyte(index + 1)
      if second
        out << consonants[second >> 4] << "-" << consonants[second & 15]
        seed = (seed * 5 + first * 7 + second) % 36
      end
      index += 2
    end
    if source.bytesize.even?
      out << vowels[seed % 6] << "x" << vowels[seed / 6]
    end
    out << "x"
  end

  class Class
    def self.bubblebabble(data, *args)
      Digest.bubblebabble(digest(data, *args))
    end
  end

  module Instance
    def bubblebabble
      Digest.bubblebabble(digest)
    end
  end
end
