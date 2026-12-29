# frozen_string_literal: true

require "open3"

runner = [RbConfig.ruby, "#{__dir__}/check.rb", "#{__dir__}/fixture.w"]
out, status = Open3.capture2e(*runner)
abort out unless status.success? && out.include?("0 allocations, 0 copies") && out.include?("1 allocations, 1 copies")
out, status = Open3.capture2e(*runner, "fail")
abort out unless !status.success? && %w[allocations copies].all? { |key| out.include?("nested exceeded #{key} budget (1 > 0)") }
puts "Passed zero, bounded and nested budget checks"
