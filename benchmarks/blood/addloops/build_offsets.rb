# frozen_string_literal: true

# Run with a release compiler installed. The experimental backend and
# every executable it produces live under the output directory.
require "fileutils"
require "tmpdir"

root = File.expand_path("../../..", __dir__)
src = File.join(root, "bits/tungsten-cinder")
compiler = File.join(root, "bin/tungsten")
out = File.expand_path(ARGV.fetch(0))
FileUtils.mkdir_p(out)
ENV["TUNGSTEN_BACKEND"] = "cinder"
ENV["TUNGSTEN_INCREMENTAL"] = "0"
Dir.mktmpdir("offsets-", out) do |tmp|
  FileUtils.cp_r(File.join(src, "lib"), tmp)
  FileUtils.mkdir_p(File.join(tmp, "bin"))
  entry = File.join(tmp, "bin/cinder.w")
  FileUtils.cp(File.join(src, "bin/cinder.w"), entry)
  worker = File.join(tmp, "lib/ll_a64.w")
  code = File.read(worker)
  marker = "    @l_epi = @a.new_label()\n"
  raise "unexpected prologue" unless code.scan(marker).size == 1

  prefix = <<~W
    if @fn_ir.name == env("PREFIX_NAME")
      pad = env("PREFIX_INTS").to_i()
      while pad > 0
        @a.nop()
        pad -= 1
  W
  File.write(worker, code.sub(marker, marker + prefix.lines.map { |line| "    " + line }.join))
  cinder = File.join(tmp, "cinder")
  system(compiler, "--release", "--no-lto", "-o", cinder, entry, exception: true)
  env = { "TUNGSTEN_SHARD_CACHE" => "0", "TUNGSTEN_ROOT" => root,
          "TUNGSTEN_COMPILER" => File.join(root, "bin/tungsten-compiler") }
  [4, 15, 25].each do |shift|
    flow = File.read(File.join(__dir__, "../dispatch/flow.w"))
    raise "unexpected case expressions" unless flow.scan("x >> 15").size == 3

    input = File.join(tmp, "flow.w")
    File.write(input, flow.gsub("x >> 15", "x >> #{shift}"))
    system({ "TUNGSTEN_LL_DIR" => tmp }, compiler, "--release", "-o", File.join(tmp, "example"),
           input, exception: true)
    ir = File.join(tmp, "flow.ll")
    env["PREFIX_NAME"] = File.read(ir)[/^@"w:measure" = .*ptr @(\w+)$/, 1] or raise "missing measure"
    0.step(14, 2) do |n|
      exe = File.join(out, "#{shift}-#{n}")
      env["CINDER_SYMBOL_MAP"] = "#{exe}.map"
      env["PREFIX_INTS"] = n.to_s
      system(env, cinder, "compile", "-mcpu=native", "-O3", "--no-debug", "--lto", ir, "-o", exe, exception: true)
    end
  end
end
