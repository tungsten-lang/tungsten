require "objspace"

module Kernel
  def p(*objects)
    objects.each do |object|
      file = ObjectSpace.allocation_sourcefile(object)
      suffix = file ? " @ #{file}:#{ObjectSpace.allocation_sourceline(object)}" : ""
      $stdout.puts(object.inspect + suffix)
    end
    objects.length <= 1 ? objects.first : objects
  end
  module_function :p
end

warn "objspace/trace is enabled"
ObjectSpace.trace_object_allocations_start
