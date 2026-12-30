require "colored"
require "bundler"
require "tmpdir"
require_relative "implementations/ruby/lib/tungsten/external_dependencies"

ROOT = __dir__

def resolve_example_path(name)
  needle = name.to_s.strip
  raise ArgumentError, "usage: rake 'examples[99_bottles]'" if needle.empty?

  needle = needle.delete_suffix(".w")
  needle = needle.downcase.gsub(/[[:space:]-]+/, "_")

  candidates = Dir[
    File.join(ROOT, "doc", "examples", "**", "#{needle}.w"),
    File.join(ROOT, "doc", "rosetta_code", "**", "#{needle}.w")
  ].sort

  raise ArgumentError, "no example matched #{needle.inspect}" if candidates.empty?
  raise ArgumentError, "multiple examples matched #{needle.inspect}: #{candidates.map { |path| path.delete_prefix("#{ROOT}/") }.join(', ')}" if candidates.size > 1

  candidates.first.delete_prefix("#{ROOT}/")
end

# Test this checkout's own bits, whatever BIT_HOME the shell exports: `use`
# looks there before the checkout. BASH_ENV goes too, because every bash script
# would run that file, and it could set BIT_HOME again.
CHECKOUT_ENV = { "BIT_HOME" => File.join(ROOT, "bits"), "BASH_ENV" => nil }.freeze

def run_command(*cmd, chdir: nil, env: {})
  # `test:remaining` is a multitask. Dir.chdir is process-global, so using it
  # here lets concurrent tasks launch in one another's directories. Pass the
  # working directory to the child process atomically instead.
  options = chdir ? { chdir: chdir } : {}
  ok = system(CHECKOUT_ENV.merge(env), *cmd, **options)

  return if ok

  status = $?
  exit(status&.exitstatus || 1)
end

# The failures of a run that went on past them, as "stage (reason)" lines.
class StagesFailed < StandardError
  attr_reader :failures

  def initialize(failures)
    @failures = failures
    super("#{failures.size} failed:\n#{failures.map { |failure| "  #{failure}" }.join("\n")}")
  end
end

# Yield every item, up to `jobs` at once, whatever happens to the others, and
# then raise StagesFailed naming each one that failed. `label` names an item.
def run_all(items, jobs: 1, label: :to_s.to_proc)
  queue = Queue.new
  items.each_with_index { |item, index| queue << [item, index] }
  queue.close
  failures = Array.new(items.size) { [] }

  workers = Array.new([jobs, items.size].min) do
    Thread.new do
      while (item, index = queue.pop)
        begin
          yield item
        rescue StagesFailed => e
          failures[index] = e.failures.map { |failure| "#{label.call(item)}: #{failure}" }
        rescue SystemExit, StandardError => e
          reason = e.is_a?(SystemExit) ? "exit #{e.status}" : "#{e.class}: #{e.message}"
          failures[index] = ["#{label.call(item)} (#{reason})"]
          warn "FAILED #{failures[index].first}"
        end
      end
    end
  end
  workers.each(&:join)

  failures = failures.flatten
  raise StagesFailed, failures unless failures.empty?
end

def run_tasks(names, jobs: 1)
  run_all(names, jobs: jobs) { |name| Rake::Task[name].invoke }
end

# Independent commands of one task. Each is the argument list of a run_command.
def run_commands(*commands, env: {})
  label = ->(command) { command.map { |word| word.delete_prefix("#{ROOT}/") }.join(" ") }
  run_all(commands, label: label) { |command| run_command(*command, env: env) }
end

def parallel_jobs
  [Rake.application.options.thread_pool_size.to_i, 1].max
end

# SPEC_PART=I/N splits the spec suites into shares, one per CI job. What a suite
# runs besides its specs goes with the first share.
def first_spec_part?
  ENV["SPEC_PART"].to_s.match?(%r{\A(1/|\z)})
end

desc "Build compiler and run all test suites, reporting every stage that failed"
task :default do
  failures = []
  run_stage = lambda do |names|
    run_tasks(names)
    true
  rescue StagesFailed => e
    failures.concat(e.failures)
    false
  end

  run_stage.call(%w[check:all])
  if run_stage.call(%w[build:tungsten])
    run_stage.call(%w[test:all spec:bits])
  else
    failures << "test:all, spec:bits (not run: there is no compiler to test)"
  end
  raise StagesFailed, failures unless failures.empty?
end

desc "Linux leg: assert we're on Linux, then run the full default suite"
task :linux do
  abort "rake linux must run on a Linux host (this is #{RUBY_PLATFORM})" unless RUBY_PLATFORM.match?(/linux/)
  Rake::Task[:default].invoke
end

namespace :build do
  desc "Build the Tungsten compiler"
  task :tungsten do
    # bootstrap works on a cold checkout (no compiler yet) and chains into
    # the full `tungsten build` pipeline; build alone requires a compiler.
    Bundler.with_unbundled_env do
      run_command "bin/tungsten", "bootstrap"
    end
  end
end

namespace :check do
  desc "Run every static check in parallel"
  task :all do
    run_tasks(%w[check:units check:layouts check:core_doc check:claims check:ast_schema check:wire_constructors
                 check:content_hash check:dispatch_contracts check:explain check:rake_stages], jobs: parallel_jobs)
  end

  desc "Verify the generated WIRE constructors match compiler/wire_instruction_schema.json"
  task :wire_constructors do
    run_command "ruby", File.join(ROOT, "scripts/gen_wire_constructors.rb"), "--check"
  end

  desc "Verify the content hash covers every field that decides generated code"
  task :content_hash do
    run_command "ruby", File.join(ROOT, "scripts/check_content_hash_fields.rb")
  end

  desc "Verify every diagnostic code has a lesson in doc/explain.md and no lesson is stale"
  task :explain do
    run_command "ruby", File.join(ROOT, "scripts/check_explain_coverage.rb")
  end

  desc "Verify rake reports every failing stage instead of stopping at the first"
  task :rake_stages do
    run_command "ruby", File.join(ROOT, "scripts/test-rake-stages.rb")
  end

  desc "Verify runtime-backed Core dispatch tables and compiler whitelists"
  task :dispatch_contracts do
    run_command "ruby", File.join(ROOT, "scripts/check-core-dispatch-contracts.rb")
  end

  desc "Verify generated slab-AST ABI tables match compiler/lib/ast.w"
  task :ast_schema do
    run_command "ruby", File.join(ROOT, "scripts/gen_ast_schema.rb"), "--check"
  end

  desc "Verify capability comments have not gone stale against the code"
  task :claims do
    run_command "ruby", File.join(ROOT, "scripts/check_claim_staleness.rb")
  end

  desc "Verify generated unit lookup tables match the external registry and legacy IDs"
  task :units do
    run_command "ruby", File.join(ROOT, "scripts/gen_units.rb"), "--check"
  end

  desc "Verify Tungsten data layouts match backing C structs"
  task :layouts do
    run_command "ruby", File.join(ROOT, "scripts/check_layouts.rb")
  end

  desc "Verify doc/CORE.md is in sync with the core/tungsten.w autoload manifest"
  task :core_doc do
    run_command "ruby", File.join(ROOT, "scripts/gen_core_doc.rb"), "--check"
  end

  desc "Verify core/media/kernels_msl.w is what core/media/kernels.w compiles to (needs a built compiler)"
  task :media_kernels do
    run_command File.join(ROOT, "scripts/gen-media-kernels.sh"), "--check"
  end
end

namespace :doc do
  desc "Regenerate doc/CORE.md from the core/tungsten.w autoload manifest"
  task :core do
    run_command "ruby", File.join(ROOT, "scripts/gen_core_doc.rb")
  end
end

# test:release_package cuts a release package from this checkout and runs the
# release validator on it in full. It is part of the default suite on macOS,
# where that path has been run. The validator has not yet had a confirmed
# pass on Linux (piped REPL, link and run); until it has, only the tagged
# release workflow runs it there.
RELEASE_PACKAGE_TASKS = RUBY_PLATFORM.match?(/darwin/) ? %w[test:release_package] : []

CONTRACT_TASKS = %w[
  parity unit_registry_superset regex_lexer_parity c_vm ccall_contracts cli_contracts uncaught_errors
  typed_raw_wire compiler_images spec_classify compile_profiles fmt generic_constraints http_tls tls_openssl lint
  repl_contracts bit_install cache_gc cache_location run_lock build_store app_info_plist runtime_sources
  compiler_image_env host_cc_rule performance_ci frontend_fuzz fast_parse_parity linear_wire_postprocess
  compile_reuse recycle_scopes memory_limit build_self_host gc_stress
].map { |name| "test:#{name}" } + ["check:media_kernels"] + RELEASE_PACKAGE_TASKS

namespace :test do
  # Ruby compiler specs may create shared runtime archives on a cold checkout,
  # and the Tungsten specs warm the native dev archive. Run those first; only
  # then overlap the independent C-runtime and parity legs.
  desc "Run all default non-hardware test suites"
  task :all do
    run_tasks(%w[test:ruby test:tungsten test:remaining])
  end

  desc "Run the toolchain contracts: every default suite other than RSpec and the .w specs"
  task :remaining do
    run_tasks(CONTRACT_TASKS, jobs: parallel_jobs)
  end

  desc "Verify generated C-call ABI contracts and the WIRE consistency guard"
  task :ccall_contracts do
    guards = %w[wire_fixed_layout wire_call_contracts content_hash_symbol_collision portable_asm_lowering
                static_method_registry_guard]
    run_commands(["ruby", File.join(ROOT, "scripts/verify-ccall-contracts.rb")],
                 *guards.map { |name| [File.join(ROOT, "bin/tungsten-compiler"), "run", File.join(ROOT, "compiler/test/#{name}.w")] })
  end

  desc "Run CLI exit-status, check-mode, and explain contracts"
  task :cli_contracts do
    run_commands(["bash", File.join(ROOT, "scripts/test-cli-contracts.sh")],
                 ["bash", File.join(ROOT, "scripts/test-worktree-compiler-hook.sh")])
  end

  desc "An uncaught error prints where it was raised and the functions that led there"
  task :uncaught_errors do
    run_command "bash", File.join(ROOT, "scripts/test-uncaught-errors.sh")
  end

  desc "Typed code lowers to raw machine ops (no boxed helpers in spec/fixtures/typed/raw_probe.w)"
  task :typed_raw_wire do
    run_command "bash", File.join(ROOT, "scripts/test-typed-raw-wire.sh")
  end

  desc "Verify optional REPL/interpreter/GPU compiler image boundaries"
  task :compiler_images do
    run_command "ruby", File.join(ROOT, "scripts/test-compiler-images.rb")
  end

  desc "Run specs with the collector stressed and the heap guarded"
  task :gc_stress do
    run_command "bash", File.join(ROOT, "scripts/test-gc-stress.sh")
  end

  desc "Classify every tracked spec/**/*_spec.w and fail closed on unlisted files"
  task :spec_classify do
    run_command "bash", File.join(ROOT, "scripts/test-spec-classify.sh")
  end

  desc "Verify optimized-default and explicit O0 development compile profiles"
  task :compile_profiles do
    run_command "bash", File.join(ROOT, "scripts/test-compile-profiles.sh")
  end

  desc "Verify linear WIRE post-processing matches the legacy module walks"
  task :linear_wire_postprocess do
    run_command "bash", File.join(ROOT, "scripts/test-linear-wire-postprocess.sh")
  end

  desc "Verify cached and parallel compiles emit the same IR as plain ones"
  task :compile_reuse do
    run_command "ruby", File.join(ROOT, "scripts/test-native-session.rb")
    scripts = %w[test-incremental-core-cache test-function-emit-cache test-library-wire-cache test-entry-wire-cache test-feedback-cache
                 test-direct-buffer-emitter test-parallel-compile-batch test-parallel-function-emitter
                 test-parallel-midend]
    run_commands(*scripts.map { |name| ["bash", File.join(ROOT, "scripts/#{name}.sh")] })
  end

  desc "Verify TUNGSTEN_MEMORY_LIMIT stops a program that outgrows it"
  task :memory_limit do
    run_command "bash", File.join(ROOT, "scripts/test-memory-watchdog.sh")
  end

  desc "Verify every scope exit recycles its values exactly once"
  task :recycle_scopes do
    run_command "bash", File.join(ROOT, "scripts/test-recycle-terminated-scope-wire.sh")
  end

  desc "Run self-hosted formatter snapshot, idempotence, and AST contracts"
  task :fmt do
    run_command "bash", File.join(ROOT, "scripts/test-fmt.sh")
  end

  desc "Validate generic constraints at definition and specialization time"
  task :generic_constraints do
    run_command "bash", File.join(ROOT, "scripts/test-generic-constraints.sh")
  end

  desc "Run verified in-process HTTPS client contracts against local OpenSSL"
  task :http_tls do
    run_command "bash", File.join(ROOT, "scripts/test-http-tls.sh")
  end

  desc "Run TLS=1 build contracts: the OpenSSL lookup, linkage, client, server, refused certificates"
  task :tls_openssl do
    run_command "bash", File.join(ROOT, "scripts/test-tls-openssl.sh")
  end

  desc "Run self-hosted lint diagnostic and no-mutation contracts"
  task :lint do
    run_command "bash", File.join(ROOT, "scripts/test-lint.sh")
  end

  desc "Run self-hosted REPL launcher, history, and error-recovery contracts"
  task :repl_contracts do
    run_command "python3", File.join(ROOT, "spec/repl/core_pty_spec.py")
  end

  desc "Run Bit lockfile, checksum, and versioned-prefix install contracts"
  task :bit_install do
    run_command "python3", File.join(ROOT, "scripts/test-bit-install.py")
  end

  desc "Run build-store garbage-collection retention contracts"
  task :cache_gc do
    run_command "bash", File.join(ROOT, "scripts/test-cache-gc.sh")
    run_command "bash", File.join(ROOT, "scripts/test-cache-renewal.sh")
  end

  desc "Verify compiler artifacts go to the shared build store and are keyed by content"
  task :cache_location do
    run_command "bash", File.join(ROOT, "scripts/test-compiler-cache-location.sh")
  end

  desc "Verify a run never waits for a build that handed over, exited or was killed"
  task :run_lock do
    run_command "bash", File.join(ROOT, "scripts/test-run-lock.sh")
  end

  desc "Verify build-store location, clear-cache scope, dependency lists, and path-independent builds"
  task :build_store do
    run_command "bash", File.join(ROOT, "scripts/test-build-store.sh")
  end

  desc "Verify a Bitfile app line embeds its Info.plist in the executable, keyed by its contents"
  task :app_info_plist do
    run_command "bash", File.join(ROOT, "scripts/test-app-info-plist.sh")
  end

  desc "Verify runtime/sources.txt lists every runtime source and every build reads it"
  task :runtime_sources do
    run_command "bash", File.join(ROOT, "scripts/test-runtime-sources.sh")
  end

  desc "Verify a compiler image does not pass its TUNGSTEN_COMPILER_IMAGE mark to the programs it runs"
  task :compiler_image_env do
    run_command "bash", File.join(ROOT, "scripts/test-compiler-image-env.sh")
  end

  desc "Verify the compiler and bin/commands/toolchain.sh pick the same C compiler"
  task :host_cc_rule do
    run_command "bash", File.join(ROOT, "scripts/test-host-cc-rule.sh")
  end

  desc "Verify performance result identity and noise-band comparison"
  task :performance_ci do
    run_command "python3", File.join(ROOT, "scripts/test-performance-ci.py")
  end

  desc "Run the stage-0 C VM and bootstrap contract tests"
  task :c_vm do
    run_commands(["make", "-C", File.join(ROOT, "implementations/c"), "test"],
                 ["ruby", File.join(ROOT, "scripts/test-build-stage1-cache-identity.rb")])
  end

  desc "Verify what `tungsten build` builds from a folder: self-host, another checkout, a project or bit (with an app), none"
  task :build_targets do
    run_command "bash", File.join(ROOT, "bin/tungsten"), "build", "--which"
    run_command "ruby", File.join(ROOT, "scripts/test-build-targets.rb"), File.join(ROOT, "bin/commands/build")
  end

  desc "Package this checkout as a release and validate it: images, unit data, a linked and run program"
  task :release_package do
    run_command "ruby", File.join(ROOT, "scripts/test-unit-release-package.rb")
  end

  desc "Verify the self-host build's stage-identity exit contract and its release-artifact compiler images"
  task :build_self_host do
    run_command "bash", File.join(ROOT, "bin/tungsten"), "build", "--which"
    run_command "ruby", File.join(ROOT, "scripts/test-build-self-host.rb"), File.join(ROOT, "bin/commands/build")
  end

  desc "Differential-fuzz active lexer/parser/execution frontends"
  task frontend_fuzz: :c_vm do
    run_command "ruby", File.join(ROOT, "scripts/fuzz-frontends.rb")
  end

  desc "Prove the fast C parser emits canonical stage-1 IR"
  task :fast_parse_parity do
    run_command "bash", File.join(ROOT, "scripts/test-fast-parse-parity.sh")
  end

  desc "Run implementations/ruby specs (RSpec)"
  task :ruby do
    Bundler.with_unbundled_env do
      run_command "bundle", "exec", "rake", "spec", chdir: File.join(ROOT, "implementations/ruby")
    end
  end

  desc "Check Tungsten's Ruby engine (languages/ruby) on both engines and against CRuby"
  task :ruby_engine do
    tungsten = File.join(ROOT, "bin/tungsten")
    program = File.join(ROOT, "languages/ruby/test_ruby.w")
    conformance = File.join(ROOT, "languages/ruby/conformance.rb")
    run_commands([tungsten, program], [tungsten, "run", "--interpret", program],
                 ["ruby", conformance, "differential"], ["ruby", conformance, "extensions"])
  end

  desc "Run one embedded example expectation by relative path"
  task :example, [:path] do |_task, args|
    path = args[:path].to_s.strip
    raise ArgumentError, "usage: rake 'test:example[examples/rosetta_code/99_bottles.w]'" if path.empty?

    Bundler.with_unbundled_env do
      run_command(
        "bundle", "exec", "rspec",
        "--require", "./spec/spec_helper",
        "spec/examples_embedded_expectations_spec.rb",
        "--example", path,
        chdir: File.join(ROOT, "implementations/ruby")
      )
    end
  end

  desc "Run WIRE pipeline parity tests"
  task :parity do
    run_command "bash", File.join(ROOT, "compiler/test/parity_test.sh")
  end

  desc "Exhaustively test the union of Ruby and compiled unit registries"
  task :unit_registry_superset do
    run_command "ruby", File.join(ROOT, "compiler/test/unit_registry_superset_test.rb")
  end

  desc "Compare the self-hosted RegexLexer with the production packed lexer"
  task :regex_lexer_parity do
    Dir.mktmpdir("tungsten-regex-lexer") do |dir|
      binary = File.join(dir, "lex-parity")
      run_command File.join(ROOT, "bin/tungsten"), "compile", "--no-lto",
                  File.join(ROOT, "compiler/lex_parity.w"), "--out", binary
      fixtures = Dir[File.join(ROOT, "compiler/test/fixtures/*.w")].sort
      run_command binary, *fixtures, env: { "TUNGSTEN_ROOT" => ROOT }
    end
  end

  desc "Run compiled/interpreted Tungsten specs, including core runtime specs (SPEC_PART=I/N runs one share)"
  task :tungsten do
    scripts = %w[test-bit-count-intrinsics test-carry-unroll test-loop-lanes test-reverse-loops test-float-params
                 test-small-loops test-frozen-arrays test-array-params test-integer-elementwise-fusion
                 test-gpu-dialects test-native-arm-crypto-features
                 test-raw-static-machine-return-wire test-multi-assign-swap-wire
                 test-small-array-wide-element-boxing-wire test-small-matrix-wire]
    scripts = [] unless first_spec_part?
    run_commands(["make", "specs"], *scripts.map { |name| ["bash", File.join(ROOT, "scripts/#{name}.sh")] },
                 env: { "RUN_CORE_SPECS" => "1" })
  end
end

namespace :spec do
  desc "Run every tracked bit spec, with specialized Wassat/Wrat execution (SPEC_PART=I/N runs one share)"
  task :bits do
    commands = [["bash", File.join(ROOT, "scripts/test-bit-specs.sh")]]
    # The first share also checks Cinder's command line and backends.
    commands << ["bash", File.join(ROOT, "scripts/test-cinder.sh")] if first_spec_part?
    run_commands(*commands)
  end
end

desc "Download external dependencies declared in Bitfile into src/"
task :deps do
  manager = Tungsten::ExternalDependencies::Manager.new(root: ROOT)
  bitfile = File.join(ROOT, "Bitfile")
  plan = manager.plan_for_bitfile(bitfile)

  if plan.empty?
    puts "No external dependencies declared in Bitfile"
    next
  end

  puts "External dependencies from Bitfile:"
  plan.each do |item|
    roles = item.roles.map(&:to_s).sort.join(", ")
    puts "  #{item.label} (#{roles})"
  end
  puts

  manager.install_from_bitfile(bitfile)
end

desc "Run one embedded example expectation by example name, e.g. rake 'examples[99_bottles]'"
task :examples, [:name] do |_task, args|
  Rake::Task["test:example"].reenable
  Rake::Task["test:example"].invoke(resolve_example_path(args[:name]))
end

desc "Print list of items marked @todo"
task :notes do
  files = Dir['**/*.w*']
  notes = Hash.new { |hash,key| hash[key] = [] }

  max = 0

  files.each do |filename|
    File.open(filename) do |file|
      file.each do |line|
        if line.include?('@todo') || line.include?('TODO')
          notes[filename] << [file.lineno.to_s, line.strip]
          max = filename.size if filename.size > max
        end
      end
    end
  end

  notes.keys.sort.each do |file|
    puts
    puts file.yellow
    notes[file].each do |note|
      puts "%#{max}s:%-5s %s" % [file, note.first, note.last.gsub(/(@todo|TODO):?\s*/, '')]
    end
  end
end
