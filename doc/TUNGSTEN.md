# Tungsten

```text
TUNGSTEN(1)          Tungsten Programmer's Reference Guide           TUNGSTEN(1)

NAME
    tungsten -- The Tungsten language interpreter and compiler

SYNOPSIS
    tungsten [command] [options] [file] -- [arguments]

    tungsten [--check] [--debug] [--eval] [--lex] [--parse] [--profile]
             [--ast] [--canonical-ast] [--wire] [--ll]
             [-e expression | file] [--] [arguments]

    tungsten [--copyright | --version]

DESCRIPTION
    Tungsten is an object-oriented language that reads like the pseudocode in
    your notebook. Fewer tokens — for humans and LLMs alike. For everything from
    quick and dirty scripts to robust concurrent systems.

    Packed with useful literals. Dates and times, currency, unicode chars, and
    units of measurement. About as hard as Ruby.

    Tungsten's official package manager is Bit.

COMMANDS
    tungsten with no command compiles FILE and runs it, like `run`.

    compile FILE         Compile a .w file to a native binary (-o FILE)
    check FILE           Parse and lower a .w file without emitting code
                         (also: tungsten -c FILE / --check FILE). Validates
                         every selected @gpu fn dialect without sidecars.
    run FILE             Lower through WIRE, compile, and run a .w file
    sandbox FILE         Compile FILE, then run it with the sandbox gate
                         latched: file IO, sockets, process control, and
                         environment access are blocked or stubbed, and every
                         attempt is logged as one JSON line (--log PATH to
                         send the log to a file instead of stderr).
                         Full guide: doc/SANDBOX.md
    console              Interactive REPL (also: wit(1))
    start                First-run welcome: what Tungsten is + your next step
    new NAME             Scaffold a new project
    bootstrap            Fresh-clone build via the C VM (bash; no Ruby). Runs
                         doctor, builds stage 0/runtime/stage 1, then hands
                         those artifacts to the full build pipeline.
    build                Full self-host: stage 1 + stage 2 (byte-identical IR).
                         On --release, also builds bit entry points; --install
                         ticks VERSION.local and installs to TUNGSTEN_HOME. A stage
                         1 / stage 2 IR mismatch is a warning on a local build
                         and a failure (exit 1, nothing installed) with
                         --strict, --install, --pgo, --target, --portable, or
                         when CI is set. --target and --portable also build
                         each artifact's repl and metal compiler images.
    install              Build a verified --release compiler and bits
                         (bootstrapping first if needed), tick VERSION.local
                         (gitignored; VERSION names the managed release and is
                         only changed by hand), and install to TUNGSTEN_HOME
                         (same as `build --install`).
    release [VERSION]    Run the root gate, tag, and push a native GitHub
                         release matrix.
    gpu-bench            Emit, compile, dispatch, verify, and time the baseline
                         Metal kernel. Stores artifacts and JSON provenance in
                         the compiler cache’s gpu-bench directory.
    debug FILE           Build with symbols/frame pointers and a validated
                         sidemap, then launch LLDB or GDB.
    clean                Clear the shared compiler, stage, bit, Satori and suite caches.
                         With TUNGSTEN_CACHE_DIR set, empty that isolated cache.
                         A directory containing unrelated entries is refused.
                         Run after builds and proof checks finish. SATORI_CACHE_DIR
                         is independently managed when set outside the active cache.
    cleanup              Sweep the build store now (build, bootstrap, and run
                         kick the same sweep daily). Removes entries unused
                         for TUNGSTEN_CACHE_MAX_AGE_DAYS (default 7) and, over
                         TUNGSTEN_CACHE_MAX_SIZE_MB (default 20000), the least
                         recently used ones. `cleanup --all` empties the store.
                         `tungsten --clear-cache` removes this toolchain's
                         incremental binaries, check and test records, and
                         parse, WIRE and link snapshots.
    doctor               Check your toolchain (clang, make, zstd, compiler; lld on Linux)
                         Implemented in bash — works without a built compiler.
    fmt FILE             Format .w source
    lint PATH            Run compiler checks and deterministic source linting
                         without modifying files. Supports text/JSON output and
                         per-code off/warning/error severity overrides.
    explain CODE         Explain a stable compiler/runtime error code
    bench [OP...]        Run the primitive-op velocity baseline, cross-language
                         algorithm suite (--suite), or bignum suite (bignum)
    autotune             Sweep runtime and memory parameters for the host CPU
    media                Verify/probe media masters and run sync tests
    gpu-check FILE       Check that FILE's @gpu fns stay inside the subset
                         every GPU emitter supports, without running it
    wasm FILE            Compile top-level i64 functions to a wasm32 module
                         (experimental; --out FILE)
    notes [FILE]         Open a .tnotes document in the Tungsten Notes app
                         (macOS; built on first use)
    bit ...              The Bit package manager (install, new, search, ...)
    cinder ...           Pure-Tungsten native backend, JIT, and object compiler
    rung ...             Run the Rung model-ladder improver (bits/tungsten-rung)
    ai / symbolicate / forge / flame / fire / profile
                         Additional tools

    doctor, bootstrap, release, clean, cleanup, gpu-bench, debug, and notes are bash
    wrappers (bin/commands/*.sh). Doctor and bootstrap work on a fresh clone;
    bootstrap chains into the full `tungsten build` pipeline. compile,
    compile-batch, check, run, console, start, new, fmt, lint, sandbox,
    explain, forge, flame, fire, profile, bit, ai, and symbolicate use the
    compiled CLI (bin/tungsten.w) when present. `build` is driven by the
    Tungsten orchestrator (bin/commands/build.w) and requires an existing
    compiler; `install` runs `build --install` (or `bootstrap --install` when
    no compiler exists yet).

    The REPL is started with `tungsten console` or the `wit` binary — not
    `tungsten --repl`.

EXAMPLES
    tungsten --version
    tungsten --check file.w
    tungsten run --release --affected tests.w
    tungsten run --release --session tests.w
    tungsten -e "<< 'hello world'"
    tungsten start
    tungsten sandbox untrusted.w
    tungsten sandbox --log attempts.jsonl untrusted.w
    tungsten bootstrap
    tungsten build
    tungsten gpu-bench --elements 1048576 --runs 50
    tungsten debug app.w -- --example argument
    tungsten debug --run app.w -- --debug-build-smoke
    tungsten lint --warnings-as-errors core/
    tungsten lint --json --severity LINT_TAB_INDENT=off app.w
    tungsten console
    wit

OPTIONS
        --copyright
        Print the copyright notice.

        --version
        Print version of Tungsten language and interpreter.

        --ast
        Print the abstract syntax tree (AST). Does not run the program.

        --canonical-ast
        Print a stable, source-location-free AST encoding for differential
        frontend tests and other machine comparisons. Does not run the program.

    -c, --check
        Check syntax and types without executing. Prints '200 OK' on success.
        Unchanged checks can reuse verified inputs. TUNGSTEN_CHECK_CACHE=0
        disables the result cache.

    -d, --debug
        Include debug symbols, development safety checks, and full runtime
        source-location metadata. Overrides --release's no-debug default.

        --no-debug
        Omit debug symbols and development safety checks.

    -e, --eval EXPRESSION
        Execute an expression, often for CLI one-liners.

    -h, -?, --help
        Print help message.

    -i, --interactive
        Start the REPL, like `tungsten console`. Not combined with -e.

        --affected
        Run affected guards in one native test file. Supports independent
        exit or raise assertions over typed integer methods. Runs the full
        file when selection is unsafe. Checks preserve the last passing run.

        --session
        Keep the release compiler resident for one noninteractive program.
        Wait for session ready. Send run, check, check PATH or quit on stdin.
        Wait for session done STATUS MODE on stderr between requests.
        Every run executes the full program with fresh state and stdin at EOF.
        See doc/design/compiler-performance-next.md for object replacement.

        --interpret
        Run the program on the tree-walking interpreter instead of compiling
        it.

    -j, --jobs N
        Number of deterministic compile-batch emission workers. Auto mode uses
        roughly one worker per 16 entries, capped at eight and the CPU count.

        --lex
        Lex the input and print the tokens. Does not run the program.

        --ll
        Print the LLVM IR. Does not run the program.

        --cinder
        Emit native Mach-O/ELF64 object code and link directly via Cinder
        (bits/tungsten-cinder) instead of invoking clang. Also selected by
        TUNGSTEN_BACKEND=cinder.

    -P, --profile
        Profile with tungsten-flame

    -O, -O0, -O1, -O2, -O3, -Ofast
        Set the optimization level of the native code. -O is -O2; -Ofast also
        selects fast floating point. Without one, the build profile decides.

    -r, --release
        Compile with the release optimization profile: -O3, full LTO, no
        development safety checks, and reduced runtime metadata. Defaults to
        --no-debug; an explicit --debug retains symbols/checks/metadata.

        --dev
        Use the fast edit/test profile: -O0 application and runtime code with
        development checks. Ordinary native compilation defaults to -O3 with
        checks, symbols, and source metadata but without whole-program LTO.
        Mutually exclusive with --release.

        --cpu CPU
        Optimize for a CPU or ISA group. v1, v2, v3, v4, and native are
        shorthand; LLVM CPU names such as apple-m5 are also accepted.
        Host builds default to [build] cpu from ~/.tungsten/config, or native.

        --native
        Shorthand for --cpu native (already the default for host builds unless
        [build] cpu or TUNGSTEN_CPU is set).

        --target TRIPLE
        Generate code for another target triple, overriding the default native
        CPU with clang's target baseline. Combine with --cpu to optimize for
        a specific target CPU variant.

        --info-plist PATH
        Embed the Info.plist at PATH in the executable as its Mach-O
        __TEXT,__info_plist section, so a bare executable has a bundle name,
        identifier and version (the menu bar shows its CFBundleName). macOS
        targets only; ignored elsewhere. The plist's contents are part of the
        compile and link cache keys. `tungsten build` passes it for the
        executable a Bitfile `app` line names (doc/BIT.md).

        --portable
        With build/bootstrap, generate the documented x86-64-v2 and x86-64-v3
        release binaries under build/releases/<triple>/<cpu>/.

    -v
        Enables verbose mode. Tungsten will print its version at the
        beginning. If this switch is given, and no other switches are
        present, Tungsten quits after printing its version.

        --verbose
        Enable verbose mode.

    -o, --out FILE
        Write compiled binary to FILE (for .w files).

        --wire
        Print the lowered Tungsten IR (WIRE).

DEVELOPER OPTIONS
    These flags are for compiler authors and bootstrap maintainers. Day-to-day
    use of Tungsten does not need them. Default bootstrap is the C bytecode VM
    (implementations/c/); stage 1 and stage 2 must still emit byte-identical IR.

        --ruby
        Use the Ruby tree-walking interpreter (implementations/ruby/) for stage
        1 of `tungsten build`, or run a program through that interpreter when
        passed to `tungsten` / `tungsten run` / `tungsten compile`. Requires a
        Ruby install and the gem bundle under implementations/ruby/.

        --spinel
        Bootstrap stage 1 via the Spinel-compiled stage-0 path instead of the
        default C VM. Implies the experimental implementations/spinel/ tree.
        Mutually exclusive with --ruby. Used only with `tungsten build`.

    Equivalent environment overrides for the build orchestrator
    (bin/commands/build.w):

        TUNGSTEN_BOOTSTRAP=ruby
        TUNGSTEN_BOOTSTRAP=spinel

EXIT STATUS
    0 success
    1 error: a syntax or compile error, an unknown option, or an exception the
      program did not rescue
    2 wrong arguments to a command such as `explain` or `clean`

    A program that calls exit(N) ends with status N.

ENVIRONMENT
    TUNGSTEN_BUILD_STORE
        The build store: one directory of reusable build artifacts shared by
        every checkout, worktree and installed toolchain, so identical work is
        done once. Default: TUNGSTEN_HOME/cache, i.e. ~/.tungsten/cache. It
        holds compile/ (the compiler's runtime objects, incremental binaries
        and snapshots), stages/ (bootstrap and stage compilers), compilers/
        (finished compilers and their images) and bits/ (bit executables).
        Entries are named by fingerprints of everything that determines them,
        so a checkout is never handed code built from another's sources.
    TUNGSTEN_CACHE_DIR
        Replace the compiler's artifact directory (the store's compile/) with
        this one, for a run that must not share or disturb any other cache.
    TUNGSTEN_HOME
        The per-user Tungsten directory (default ~/.tungsten): the installed
        toolchain, user bits, and the build store.
    TUNGSTEN_CACHE_MAX_AGE_DAYS, TUNGSTEN_CACHE_MAX_SIZE_MB
        The store sweep's limits: entries unused for this many days (default
        7) are removed, and above this size (default 20000; 0 for no limit)
        the least recently used ones are.
    TUNGSTEN_SANDBOX
        Set to 1 to latch the sandbox gate for the process: file IO, sockets,
        process control, and environment access are blocked or stubbed, and
        every attempt is logged. `tungsten sandbox` sets this for the program
        it runs. See doc/SANDBOX.md.
    TUNGSTEN_SANDBOX_LOG
        Append the sandbox attempt log to this path instead of stderr, so the
        log stays out of the program's own output.
    TUNGSTEN_GPU_DIALECTS
        Comma list of extra GPU dialect sidecars to emit for @gpu fn
        (e.g. cuda,wgsl). Metal is always emitted when kernels are present;
        CUDA is emitted by default. Accepted entries are metal, cuda, wgsl,
        and none; none must be used alone. Invalid lists fail before emission.
    TUNGSTEN_CARRY_UNROLL
        LLVM unroll count for loops containing addcarry/subborrow. The default
        is 8; values from 1 through 64 select a count, and 0 disables the hint.
        Invalid values are rejected with E_LOWER_CARRY_UNROLL.
    TUNGSTEN_METAL_PATH
        Override the emitted Metal sidecar path for an @gpu native build.
        Build systems use this to place generated MSL beside an output binary
        without rewriting a checked-in source-adjacent sidecar.

FEATURES
    Native literals
        Currency ($, ¢), percentages (%), units of measurement (m/s, kg, ft).

    Unicode math
        √, Δ, ², ·, and prime notation (x') in source code.
        Σ(2x⁷ + 3x², 1..10) sums a polynomial; (1..10)/Σ(2x⁷ + 3x²) is the
        pipeline form. ∫(x², 0..2) integrates numerically; in the REPL,
        `? ∫(x², 0..2)` plots the curve and shades the area under it.

    Pattern matching
        Multi-clause function definitions with destructuring.

    Significant indentation
        No end keywords, no braces, no colons.

    Operator polymorphism
        Operators are method calls on the receiver.

    Generics
        monomorphized, invariant with compile-time reification and type-checking at definition

    UTF-8 source
        Full Unicode support for identifiers and literals.

RECIPES
    Tungsten Carbide can be prepared by reaction of tungsten metal and carbon
    at 1,400 – 2,000 °C.

AVAILABILITY
    Tungsten is available for MacOS and Linux.

AUTHOR
    Tungsten is designed and maintained by:
    Erik Peterson <thecompanygardener@gmail.com>.

SEE ALSO
    bit(1) carbide(1) hammer(1) forge(1) wake(1) wit(1)

SOURCE
    https://github.com/tungsten-lang/tungsten

INTERNET RESOURCES
    tungsten-lang.org    Tungsten Home
    bits.tungsten-lang.org  Tungsten Bits

BUGS
    You will not always agree with Tungsten.

NOTES
    The official Tungsten motto is "tl;dr - tungsten lang defines right."

tungsten v2026.07.04                2026.07.04                       TUNGSTEN(1)
```
