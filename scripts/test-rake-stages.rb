#!/usr/bin/env ruby
# frozen_string_literal: true

# `rake` runs every stage whatever happens to the others, names each one that
# failed, and exits non-zero. The Rakefile is loaded with its leaf tasks
# replaced by stubs, so nothing is built or tested here.

require "open3"
require "rbconfig"

ROOT = File.expand_path("..", __dir__)
AGGREGATES = %w[default check:all test:all test:remaining].freeze

STUBS = <<~RUBY
  failing = ENV.fetch("STUB_FAILS").split(",")
  Rake.application.tasks.each do |task|
    next if #{AGGREGATES.inspect}.include?(task.name)

    task.clear
    task.enhance do
      $stdout.write("ran \#{task.name}\\n")
      exit 3 if failing.include?(task.name)
    end
  end
RUBY

def rake(target, fails)
  code = "require 'rake'; app = Rake.application; app.init('rake', ['-f', '#{ROOT}/Rakefile', '#{target}']); " \
         "app.load_rakefile; eval(#{STUBS.dump}); app.top_level"
  out, err, status = Open3.capture3({ "STUB_FAILS" => fails.join(",") }, RbConfig.ruby, "-e", code, chdir: ROOT)
  [out.scan(/^ran (\S+)$/).flatten, out + err, status.exitstatus]
end

def check(what, truth, output)
  return if truth

  warn "rake stages: #{what}\n#{output}"
  exit 1
end

all, output, status = rake("default", [])
check("a clean run must exit 0", status.zero?, output)
check("a clean run must reach the last stages", (%w[check:explain test:ruby test:fmt spec:bits] - all).empty?, output)

fails = %w[check:units test:ruby test:fmt spec:bits]
ran, output, status = rake("default", fails)
check("failures must exit 1", status == 1, output)
check("failures must not stop other stages: missed #{all - ran}", (all - ran).empty?, output)
fails.each { |name| check("#{name} must be named", output.include?("#{name} (exit 3)"), output) }

ran, output, status = rake("default", %w[build:tungsten])
check("a failed build must exit 1", status == 1, output)
check("a failed build must still run the static checks", ran.include?("check:units"), output)
check("a failed build must not test an old compiler", ran.grep(/\A(?:test|spec):/).empty?, output)
check("a failed build must say what did not run", output.include?("not run"), output)

ran, output, status = rake("test:remaining", %w[test:c_vm])
check("test:remaining must run past a failure", status == 1 && ran.include?("test:lint"), output)

puts "rake stages: ok (#{all.size} tasks)"
