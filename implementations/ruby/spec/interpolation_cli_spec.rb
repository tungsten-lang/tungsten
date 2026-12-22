# frozen_string_literal: true

require "open3"
require "tmpdir"

RSpec.describe "String interpolation diagnostics" do
  root = File.expand_path("../../..", __dir__)
  cli = File.join(root, "bin/tungsten")

  [["compiled"], ["interpreted", "run", "--interpret"], ["ruby", "--ruby"]].each do |engine, *args|
    it "checks the entire expression without losing valid arithmetic (#{engine})" do
      skip "native compiler unavailable" if engine != "ruby" && !File.executable?(File.join(root, "bin/tungsten-compiler"))
      Dir.mktmpdir do |dir|
        path = File.join(dir, "interpolation.w")
        ["2 foo", "2-to-1 file", "2-to-1 bar", "10-to-3", "2, 3", "2; 3"].each do |fragment|
          File.write(path, %Q{<< "[#{fragment}]"\n})
          stdout, stderr, status = Open3.capture3(cli, *args, path, chdir: root)
          expect(status).not_to be_success, "accepted #{fragment.inspect} as #{stdout.inspect}"
          expect(stdout + stderr).to match(/one expression in string interpolation|undefined variable or method 'to'|undefined local variable or method 'to'/i)
        end
        File.write(path, <<~'W')
          to = 4
          << "[10-to-3]"
          << "\[2-to-1 file\]"
          << "[2 + 3 ][[4,5][1]]"
          << "[~0.5 m * 2]"
        W
        stdout, stderr, status = Open3.capture3(cli, *args, path, chdir: root)
        expect(status).to be_success, stderr
        expect(stdout).to eq("3\n[2-to-1 file]\n55\n1 m\n")
      end
    end
  end
end
