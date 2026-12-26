# bit spec — run the project's spec suite
in Tungsten:Bit:Commands

+ Spec < Command
  -> summary
    "Run specs for the current project"

  -> usage
    "USAGE\n  bit spec FILES... (options)\n\nOPTIONS\n  -f, --format FORMAT   Output format: dots, doc, json\n      --fail-fast       Stop on first failure\n      --seed SEED       Random seed for ordering\n  -t, --tag TAG         Only run specs with this tag\n      --no-color        Disable colored output\n  -j, --jobs NUM        Parallel spec workers\n"

  # The runner this called (Spec:Config, Spec:Runner) was never written:
  # tungsten-spec files are programs that report when they are run.
  -> execute
    abort "bit spec is not available yet; run each spec file: tungsten spec/NAME_spec.w"
