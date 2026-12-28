# frozen_string_literal: true

require_relative "spec_helper"
require "tmpdir"
require "open3"

RSpec.describe "f64[] compile path" do
  TUNGSTEN_RB = File.join(PROJECT_ROOT, "bin/tungsten.rb")
  CINDER = File.join(PROJECT_ROOT, "bin/cinder")

  it "compiles and runs f64 typed array operations" do
    Dir.mktmpdir("tungsten-f64-array") do |dir|
      source_path = File.join(dir, "f64_array.w")
      ll_path = File.join(dir, "f64_array.ll")
      bin_path = File.join(dir, "f64_array")

      File.write(source_path, <<~W)
        # `f64[N]` now allocates size = cap = N (zero-filled), so we
        # index-write the first three slots and drop the trailing zero.
        b = f64[4]
        b[0] = ~1.5
        b[1] = 2
        b[2] = ~3.25
        b.pop()
        << b.size
        << b[1]
        b[1] = ~2.5
        << b[1]
        << b[0] + b[2]
        << b.shift()
        << b.pop()
        << b.size
      W

      ir, err, status = Open3.capture3("ruby", TUNGSTEN_RB, "--ll", source_path, chdir: PROJECT_ROOT)
      expect(status.success?).to be(true), err
      File.write(ll_path, ir)

      # Cinder links the Tungsten runtime (core/runtime), which replaced the C one.
      _out, link_err, link_status = Open3.capture3(CINDER, "compile", ll_path, "-o", bin_path, chdir: PROJECT_ROOT)
      expect(link_status.success?).to be(true), "linking the generated f64[] test program failed: #{link_err}"

      out, run_err, run_status = Open3.capture3(bin_path)
      expect(run_status.success?).to be(true), run_err
      expect(out).to eq(<<~OUT)
        3
        2
        2.5
        4.75
        1.5
        3.25
        1
      OUT
    end
  end
end
