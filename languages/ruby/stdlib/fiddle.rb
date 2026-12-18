require "fiddle.so"

module Fiddle
  def self.dlopen(path)
    Handle.new(path)
  end
end
