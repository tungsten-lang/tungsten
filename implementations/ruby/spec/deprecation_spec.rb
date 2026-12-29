# frozen_string_literal: true

require_relative "spec_helper"
require "open3"
require "tmpdir"

RSpec.describe "Deprecation diagnostics" do
  around do |example|
    Dir.mktmpdir("tungsten-deprecations") do |dir|
      @path = File.join(dir, "main.w")
      example.run
    end
  end

  def run_program(*flags)
    Open3.capture3(TUNGSTEN_BIN, *flags, @path, chdir: PROJECT_ROOT)
  end

  def check_program(source, output, *messages, dynamic: false)
    File.write(@path, source)
    # Repeat the native run to exercise the incremental binary cache.
    [ [ "-c" ], [], [], %w[run --interpret], [ "--ruby" ] ].each do |flags|
      out, err, status = run_program(*flags)
      checking = flags == [ "-c" ]
      expected = checking && dynamic ? [] : messages
      expect(status.success?).to be(true), "#{flags.inspect}: #{err}"
      expect(out).to eq(checking ? "200 OK\n" : output)
      warnings = err.lines(chomp: true).grep(/^warning: /)
      expect(warnings).to match_array(expected.map { |message| "warning: #{message}" })
    end
  end

  let(:os_warning) do
    "OS is deprecated. Use capture() or system() for commands, File and Dir for files, " \
      "and System.platform or System.arch for the target."
  end

  it "warns for explicit inclusion even without a call" do
    check_program(<<~W, "ok\n", os_warning)
      use core/os
      use core/os
      << "ok"
    W
  end

  it "honors the message of a user module imported by path" do
    File.write(File.join(File.dirname(@path), "tools.w"), <<~W)
      @deprecated "Use Tools:Current"
      module Tools:Legacy
        -> run
          42
    W
    check_program("use tools\n<< 1\n", "1\n", "Tools:Legacy is deprecated. Use Tools:Current")
  end

  it "distinguishes a first-class reference from a locally bound constant" do
    check_program("legacy = OS\n<< 1\n", "1\n", os_warning)
    check_program("OS = 5\n<< OS\n", "5\n")
  end

  it "names the resolved class when a bare constructor uses its lexical namespace" do
    check_program(<<~W, "6\n", "Shop:Legacy is deprecated. Use Shop:Current")
      @deprecated "Use Shop:Current"
      + Shop:Legacy
        -> new(@value) ro

      + Shop:Factory
        -> make
          Legacy(6)

      << Shop:Factory.new.make.value
    W
  end

  it "warns once for implicit class references and calls, with or without explicit inclusion" do
    [ "", "use core/os\n" ].each do |prefix|
      check_program(prefix + <<~W, "hello\ntrue\n", os_warning)
        legacy = OS
        << OS.capture("printf hello")
        << OS.exists?("VERSION")
      W
    end
  end

  it "identifies each declaration and deduplicates direct and dynamic calls" do
    messages = [
      "Tools:Legacy is deprecated. Use Tools:Current.run",
      "Tools:Legacy.old is deprecated. Use run",
      "Client#old is deprecated. Use get",
      "Client.read is deprecated. Use .load",
      "twice is deprecated. Use double",
      "old_double is deprecated. Use twice"
    ]
    check_program(<<~W, "2\n3\n5\n6\n4\n26\n14\n", *messages)
      @deprecated "Use Tools:Current.run"
      module Tools:Legacy
        @deprecated "Use run"
        -> old(x)
          x + 1

      + Client
        @deprecated "Use get"
        -> old(x)
          x + 2
        @deprecated "Use .load"
        -> .read
          4

      @deprecated "Use double"
      -> twice(n)
        n * 2
      @deprecated "Use twice"
      fn old_double(n)
        n * 2
      -> via(x)
        x.old(4)

      << Tools:Legacy.old(1)
      << Tools:Legacy.old(2)
      c = Client.new
      << c.old(3)
      << via(c)
      << Client.read()
      << twice(13)
      << old_double(7)
    W
  end

  it "warns only for the selected implementation through an untyped parameter" do
    check_program(<<~W, "7\n7\n", "Client#old is deprecated. Use get", dynamic: true)
      + Client
        @deprecated "Use get"
        -> old
          7
      + Other
        @deprecated "Use read"
        -> old
          8
      -> via(x)
        x.old
      << via(Client.new)
      << via(Client.new)
    W
  end

  it "keeps other arities of the same method quiet" do
    check_program(<<~W, "5\n")
      + Tool
        @deprecated "Pass a value to calc."
        -> calc
          42
        -> calc(n)
          n + 1
      << Tool.new.calc(4)
    W
  end

  it "keeps unused definitions, ordinary ivars, unrelated receivers and replacements quiet" do
    check_program(<<~W, "OS.capture()\n0\nok\ntrue\ntrue\ntrue\ntrue\ntrue\n")
      @deprecated "Use New"
      + Old
        -> .example
          7
        -> .other
          Old.example
      + Dormant
        @deprecated "Use get"
        -> old
          1
      + Plain
        -> old
          @deprecated = 0
          @deprecated

      << "OS.capture()"
      << Plain.new.old
      << capture("printf ok")
      << system("true")
      << File.exist?("VERSION")
      << File.size("VERSION") == File.read("VERSION").size
      << Dir.entries("core").include?("os.w")
      << System.arch.size > 0 && System.platform.size > 0
    W
  end

  it "rejects empty and interpolated messages and non-declarations" do
    { '@deprecated ""' => "+ Old", '@deprecated "Use [name]"' => "+ Old",
      '@deprecated "Use new"' => "<< 1" }.each do |annotation, target|
      File.write(@path, "#{annotation}\n#{target}\n")
      [ [ "-c" ], %w[run --interpret], [ "--ruby" ] ].each do |flags|
        _, err, status = run_program(*flags)
        expect(status.success?).to be(false)
        expect(err).to include(target == "+ Old" ? "@deprecated needs a nonempty literal" : "@deprecated must precede")
      end
    end
  end
end
