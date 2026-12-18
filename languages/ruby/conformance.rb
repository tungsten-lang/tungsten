# Run from the Tungsten checkout. Ruby is the controller and differential
# reference. Only Tungsten runs the subject programs and MSpec.
require "rbconfig"
require "tmpdir"
require "timeout"
require_relative "build_extensions"

ROOT = File.expand_path("../..", __dir__)
CRUBY = File.expand_path(ENV.fetch("CRUBY_SRC", "~/src/ruby-#{RUBY_VERSION}"))
SPEC = File.expand_path(ENV.fetch("RUBY_SPEC_DIR", "#{CRUBY}/spec/ruby"))
MSPEC = File.expand_path(ENV.fetch("MSPEC_DIR", "../mspec"), SPEC)
BOOTSTRAP = File.expand_path(ENV.fetch("CRUBY_DIR", "#{CRUBY}/bootstraptest"))
FILES = %w[literal literal_suffix string struct attr syntax flow jump massign exception block proc class method]
MODES = %w[default ast]

# Use CRuby's parser for interpolated heredocs and generated assertions. DSL
# errors propagate so an unsupported bootstrap file cannot pass as an empty run.
class Bootstrap
  attr_reader :cases

  def initialize(path)
    @cases = []
    instance_eval(File.read(path), path)
    raise "no cases extracted from #{path}" if @cases.empty?
  end

  def target_platform = RUBY_PLATFORM
  def show_limit(*) = nil
  def show_error(*) = nil
  def no_core_dump(*)
    yield if block_given?
  end

  def record(kind, want, src, frozen_string_literal: nil, timeout: nil, **opts)
    raise "unsupported bootstrap options #{opts}" unless opts.empty?
    src = "# frozen_string_literal: #{frozen_string_literal}\n#{src}" unless frozen_string_literal.nil?
    @cases << [kind, want, src, timeout]
  end

  def assert_equal(want, src, _msg = nil, opt = "", **kw)
    raise "unsupported Ruby options #{opt}" unless opt.empty?
    record(:equal, want, src, **kw)
  end

  def assert_match(want, src, _msg = nil, **kw) = record(:match, want, src, **kw)
  def assert_not_match(want, src, _msg = nil, **kw) = record(:not_match, want, src, **kw)
  def assert_normal_exit(src, *, **kw) = record(:exit, nil, src, **kw)
  def assert_finish(seconds, src, *) = record(:exit, nil, src, timeout: seconds)
  def assert_valid_syntax(src, *) = record(:syntax, nil, src)
end

# Use the source distribution's Ruby files as guest code. Only the .rb
# entries of its bundled gems are needed. Do not run gem install hooks,
# compile C extensions, or put the controller's installed gems on $LOAD_PATH.
def guest_library_paths(cruby, tmp)
  return ENV.fetch("TUNGSTEN_RUBY_STDLIB") if ENV.key?("TUNGSTEN_RUBY_STDLIB")

  paths = []
  # Some pure Ruby libraries (e.g. expect.rb) ship alongside an extension.
  %w[lib ext/pty/lib ext/psych/lib].each do |relative|
    lib = File.join(cruby, relative)
    paths << lib if File.directory?(lib)
  end
  manifest = File.join(cruby, "gems", "bundled_gems")
  if File.file?(manifest)
    require "rubygems/package"
    File.foreach(manifest) do |line|
      next if line.strip.empty? || line.lstrip.start_with?("#")
      name, version = line.split
      stem = "#{name}-#{version}"
      archive = File.join(cruby, "gems", "#{stem}.gem")
      dir = File.join(cruby, "gems", stem)
      if File.file?(archive)
        dir = File.join(tmp, "gems", stem)
        Gem::Package.new(archive).extract_files(dir, "lib/*.rb")
      end
      path = File.join(dir, "lib")
      paths << path if File.directory?(path)
    end
  end
  paths.join(File::PATH_SEPARATOR)
end

class Runner
  def initialize(tmp, entry)
    @tmp = tmp
    @binary = File.join(tmp, "tungsten-ruby")
    @source = File.join(tmp, "case.rb")
    @env = { "RUBY_EXE" => @binary, "TUNGSTEN_RUBY_PLATFORM" => RUBY_PLATFORM }
    if entry == "cli"
      # MSpec child processes split RUBY_FLAGS to reconstruct the CLI.
      @env["RUBY_FLAGS"] = ""
      @env.update(ENV.to_h.slice("TUNGSTEN_RUBY_WIRE", "TUNGSTEN_RUBY_WIRE_THRESHOLD"))
      @env["TUNGSTEN_RUBY_EXTDIR"] = File.join(tmp, "extensions")
      RubyExtensions.build(@env["TUNGSTEN_RUBY_EXTDIR"])
      @env["TUNGSTEN_RUBY_STDLIB"] = guest_library_paths(CRUBY, tmp)
    end
    if entry == "cli" && ENV["SPEC_RUNNER"]
      # Compare modes of the same release executable, including RUBY_EXE children.
      FileUtils.cp(ENV.fetch("SPEC_RUNNER"), @binary)
    else
      system("bin/tungsten", "-o", @binary, "languages/ruby/#{entry}.w", chdir: ROOT, exception: true)
    end
  end

  # A step limit forces the AST interpreter. Use an external timeout as well
  # so the default VM can actually exercise bytecode, including infinite loops.
  def run(*args, seconds: nil, reference: false, dir: @tmp)
    seconds ||= Float(ENV.fetch("RUBY_TEST_TIMEOUT", "10"))
    # Guest ENV and process specs mutate their environment and inspect paths.
    # Keep each batch independent of the developer's home and shell settings.
    env = ENV.to_h.slice("PATH", "LANG", "LC_ALL", "TZ", "BIT_HOME", "TUNGSTEN_OFFLINE")
    env.update("HOME" => dir, "TMPDIR" => dir, "TUNGSTEN_ROOT" => ROOT)
    env["BIT_HOME"] ||= File.expand_path("~/.tungsten")
    command = reference ? [env, RbConfig.ruby] : [env.merge(@env), @binary]
    output = File.join(dir, ".output")
    pid = Process.spawn(*command, *args, unsetenv_others: true, pgroup: true, chdir: dir, out: output, err: [:child, :out])
    status = Timeout.timeout(seconds) { Process.wait2(pid).last }
    [status.success?, File.read(output), status.to_s]
  rescue Timeout::Error
    begin
      Process.kill("KILL", -pid)
    rescue Errno::ESRCH
      # The child exited at the timeout boundary.
    end
    begin
      Process.wait(pid)
    rescue Errno::ECHILD
      # The wait completed just before Timeout interrupted it.
    end
    [false, File.read(output), "timeout after #{seconds}s"]
  end

  def differential
    cases = File.readlines(File.join(__dir__, "regressions.txt"), chomp: true).map do |src|
      ok, out, status = run("-W0", "-e", "p eval(ARGV.fetch(0), TOPLEVEL_BINDING)", "--", src, reference: true)
      raise "CRuby failed on #{src.inspect} (#{status}) #{out}" unless ok
      [:inspect, out, src]
    end
    check("CRuby #{RUBY_VERSION}", cases)
  end

  def check(label, cases)
    raise "no cases in #{label}" if cases.empty?
    counts = Hash.new(0)
    cases.each_with_index do |(kind, want, src, timeout), i|
      File.write(@source, src)
      MODES.each do |mode|
        ok, got, status = run(@source, kind.to_s, mode, seconds: timeout)
        pass = ok && case kind
                     when :exit, :syntax then true
                     when :match then want.match?(got)
                     when :not_match then !want.match?(got)
                     else got == want
                     end
        if pass
          counts[mode] += 1
        elsif ENV["SHOW_FAILS"] != "0"
          warn "#{label} ##{i + 1} #{mode} #{src.inspect[0, 200]} " \
               "expected #{kind} #{want.inspect}, got #{got.inspect[0, 240]} (#{status})"
        end
      end
    end
    puts "#{label} " + MODES.map { |mode| "#{mode} #{counts[mode]}/#{cases.size}" }.join(", ")
    MODES.all? { |mode| counts[mode] == cases.size }
  end

  def extensions
    fixture = File.join(__dir__, "fixtures", "native_probe")
    dir = File.join(@tmp, "fixtures")
    RubyExtensions.build(dir, ["#{fixture}.c"])
    ok, output, status = run("-I", dir, "#{fixture}.rb")
    puts output
    warn "Native extension check failed (#{status})" unless ok
    ok
  end

  def specs(patterns)
    mspec = File.join(MSPEC, "bin/mspec-run")
    raise "missing #{mspec}" unless File.file?(mspec)
    files = patterns.flat_map do |pattern|
      path = File.expand_path(pattern, SPEC)
      matches = Dir.glob(File.directory?(path) ? "#{path}/**/*_spec.rb" : path).select { |f| File.file?(f) }
      raise "no specs matched #{path}" if matches.empty?
      matches
    end.uniq
    counts = Hash.new(0)
    passed_files = 0
    empty_files = 0
    jobs = Integer(ENV.fetch("SPEC_JOBS", "1"))
    raise "SPEC_JOBS must be positive" if jobs < 1
    timeout = Float(ENV.fetch("SPEC_TIMEOUT", "90"))
    raise "SPEC_TIMEOUT must be positive" unless timeout.positive?
    report_path = ENV["SPEC_REPORT"]
    # Keep the same process isolation with and without per-file reporting.
    batch_size = Integer(ENV.fetch("SPEC_BATCH", "1"))
    raise "SPEC_BATCH must be positive" if batch_size < 1
    raise "SPEC_REPORT requires SPEC_BATCH=1 for per-file counts" if report_path && batch_size != 1
    rows = {} if report_path
    queue = Queue.new
    files.each_slice(batch_size) { |batch| queue << batch }
    queue.close
    lock = Mutex.new
    # MSpec appends rubyspec_temp/<pid>/unix.sock to the real working
    # directory. Deep Darwin TMPDIRs can exceed sockaddr_un.sun_path.
    batch_root = File.directory?("/tmp") && File.realpath(@tmp).bytesize > 48 ? "/tmp" : @tmp
    workers = Array.new([jobs, queue.size].min) do
      Thread.new do
        while (batch = queue.pop)
          result = Dir.mktmpdir("spec-", batch_root) do |dir|
            run(mspec, "--int-spec", "-B", File.join(__dir__, "tungsten.mspec"), "-f", "dot", *batch, seconds: timeout, dir: dir)
          end
          lock.synchronize do
            outcome, summary = report(batch, counts, *result)
            if rows
              path = batch.first.delete_prefix("#{SPEC}/")
              totals = summary ? summary.drop(1) : [0] * 5
              rows[path] = [outcome == :failed ? 0 : 1, summary ? 0 : 1, *totals, result.last]
            end
            case outcome
            when :passed then passed_files += batch.size
            when :empty then empty_files += batch.size
            end
          end
        end
      end
    end
    workers.each(&:value)
    if rows
      File.open(report_path, "w") do |io|
        io.puts %w[spec passed missing_summary examples expectations failures errors tagged status].join("\t")
        rows.sort.each { |path, metrics| io.puts [path, *metrics].join("\t") }
      end
    end
    puts "Requested #{files.size} files, MSpec reported #{counts.inspect}"
    puts "Files in passing batches #{passed_files}, empty batches #{empty_files}, failed or incomplete batches #{files.size - passed_files - empty_files}"
    counts[:examples].positive? && passed_files + empty_files == files.size
  end

  # IO and encoding examples can print arbitrary bytes. Keep the raw output
  # and read the final MSpec summary as ASCII, even after a failing run.
  def report(batch, counts, ok, out, status)
    puts "Running #{batch.first.delete_prefix("#{SPEC}/")} ... #{batch.last.delete_prefix("#{SPEC}/")}"
    puts out.b
    summary = out.b.scan(/^(\d+) files?, (\d+) examples?, (\d+) expectations?, (\d+) failures?, (\d+) errors?, (\d+) tagged$/).last
    if summary
      %i[files examples expectations failures errors tagged].zip(summary) { |key, n| counts[key] += n.to_i }
    end
    passed = ok && summary && summary[0].to_i == batch.size && summary[3] == "0" && summary[4] == "0"
    $stdout.flush
    warn "Failed #{batch.first} ... #{batch.last} (#{status})" unless passed
    return [:failed, summary] unless passed
    [summary[1] == "0" ? :empty : :passed, summary]
  end
end

suite = ARGV.shift || "differential"
abort "Usage: #{$PROGRAM_NAME} [differential|extensions|bootstrap [test_*.rb ...]|spec [paths ...]]" unless %w[differential extensions bootstrap spec].include?(suite)
passed = Dir.mktmpdir("tungsten-ruby-") do |tmp|
  runner = Runner.new(tmp, %w[spec extensions].include?(suite) ? "cli" : "run_cruby_tests")
  case suite
  when "differential"
    runner.differential
  when "extensions"
    runner.extensions
  when "bootstrap"
    files = ARGV.empty? ? FILES.map { |name| "test_#{name}.rb" } : ARGV
    files = [ENV["ONLY_FILE"]] unless ENV["ONLY_FILE"].to_s.empty?
    files.map do |file|
      runner.check(file, Bootstrap.new(File.expand_path(file, BOOTSTRAP)).cases)
    end.all?
  when "spec"
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    before = Process.times
    result = runner.specs(ARGV.empty? ? ["."] : ARGV)
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    after = Process.times
    warn format("RubySpec wall %.3fs, child CPU %.3fs", elapsed, after.cutime - before.cutime + after.cstime - before.cstime)
    result
  end
end
exit(passed)
