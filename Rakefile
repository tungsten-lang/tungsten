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

def run_command(*cmd, chdir: nil, env: nil)
  # `test:remaining` is a multitask. Dir.chdir is process-global, so using it
  # here lets concurrent tasks launch in one another's directories. Pass the
  # working directory to the child process atomically instead.
  options = chdir ? { chdir: chdir } : {}
  ok = env ? system(env, *cmd, **options) : system(*cmd, **options)

  return if ok

  status = $?
  exit(status&.exitstatus || 1)
end

desc "Build compiler and run all test suites"
task default: %i[check:all build:tungsten test:all spec:bits]

desc "Linux leg: assert we're on Linux, then run the full default suite"
task :linux do
  abort "rake linux must run on a Linux host (this is #{RUBY_PLATFORM})" unless RUBY_PLATFORM.match?(/linux/)
  Rake::Task[:default].invoke
end

namespace :build do
  desc "Build the Tungsten compiler"
  task tungsten: "check:dispatch_contracts" do
    # bootstrap works on a cold checkout (no compiler yet) and chains into
    # the full `tungsten build` pipeline; build alone requires a compiler.
    Bundler.with_unbundled_env do
      run_command "bin/tungsten", "bootstrap"
    end
  end
end

namespace :check do
  desc "Run generated-data and layout consistency checks in parallel"
  multitask all: %i[units layouts core_doc claims ast_schema dispatch_contracts explain]

  desc "Verify every diagnostic code has a lesson in doc/explain.md and no lesson is stale"
  task :explain do
    run_command "ruby", File.join(ROOT, "scripts/check_explain_coverage.rb")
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
RELEASE_PACKAGE_TASKS = RUBY_PLATFORM.match?(/darwin/) ? %i[release_package] : []

namespace :test do
  # Ruby compiler specs may create shared runtime archives on a cold checkout,
  # and the Tungsten specs warm the native dev archive. Run those first; only
  # then overlap the independent C-runtime and parity legs.
  desc "Run all default non-hardware test suites"
  task all: %i[ruby tungsten remaining]

  multitask remaining: %i[parity unit_registry_superset regex_lexer_parity c_vm ccall_contracts cli_contracts uncaught_errors typed_raw_wire compiler_images spec_classify compile_profiles fmt generic_constraints http_tls lint repl_contracts bit_install cache_gc cache_location run_lock build_store app_info_plist runtime_sources compiler_image_env host_cc_rule performance_ci frontend_fuzz fast_parse_parity linear_wire_postprocess build_self_host] + RELEASE_PACKAGE_TASKS

  desc "Verify generated C-call ABI contracts and the WIRE consistency guard"
  task :ccall_contracts do
    run_command "ruby", File.join(ROOT, "scripts/verify-ccall-contracts.rb")
    run_command File.join(ROOT, "bin/tungsten-compiler"), "run",
                File.join(ROOT, "compiler/test/wire_fixed_layout.w")
    run_command File.join(ROOT, "bin/tungsten-compiler"), "run",
                File.join(ROOT, "compiler/test/wire_call_contracts.w")
    run_command File.join(ROOT, "bin/tungsten-compiler"), "run",
                File.join(ROOT, "compiler/test/content_hash_symbol_collision.w")
    run_command File.join(ROOT, "bin/tungsten-compiler"), "run",
                File.join(ROOT, "compiler/test/portable_asm_lowering.w")
    run_command File.join(ROOT, "bin/tungsten-compiler"), "run",
                File.join(ROOT, "compiler/test/static_method_registry_guard.w")
  end

  desc "Run CLI exit-status, check-mode, and explain contracts"
  task :cli_contracts do
    run_command "bash", File.join(ROOT, "scripts/test-cli-contracts.sh")
    run_command "bash", File.join(ROOT, "scripts/test-worktree-compiler-hook.sh")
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
    run_command "make", "test", chdir: File.join(ROOT, "implementations/c")
    run_command "ruby", File.join(ROOT, "scripts/test-build-stage1-cache-identity.rb")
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

  desc "Run compiled/interpreted Tungsten specs, including core runtime specs"
  task :tungsten do
    run_command "make", "specs", env: { "RUN_CORE_SPECS" => "1" }
    run_command "bash", File.join(ROOT, "scripts/test-bit-count-intrinsics.sh")
    run_command "bash", File.join(ROOT, "scripts/test-carry-unroll.sh")
    run_command "bash", File.join(ROOT, "scripts/test-loop-lanes.sh")
    run_command "bash", File.join(ROOT, "scripts/test-reverse-loops.sh")
    run_command "bash", File.join(ROOT, "scripts/test-float-params.sh")
    run_command "bash", File.join(ROOT, "scripts/test-small-loops.sh")
    run_command "bash", File.join(ROOT, "scripts/test-integer-elementwise-fusion.sh")
    run_command "bash", File.join(ROOT, "scripts/test-gpu-dialects.sh")
    run_command "bash", File.join(ROOT, "scripts/test-native-arm-crypto-features.sh")
    run_command "bash", File.join(ROOT, "scripts/test-raw-static-machine-return-wire.sh")
    run_command "bash", File.join(ROOT, "scripts/test-multi-assign-swap-wire.sh")
    run_command "bash", File.join(ROOT, "scripts/test-small-array-wide-element-boxing-wire.sh")
    run_command "bash", File.join(ROOT, "scripts/test-small-matrix-wire.sh")
  end
end

namespace :spec do
  desc "Run every tracked bit spec, with specialized Wassat/Wrat execution"
  task :bits do
    run_command "bash", File.join(ROOT, "scripts/test-bit-specs.sh")
    run_command "bash", File.join(ROOT, "scripts/test-cinder.sh")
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
