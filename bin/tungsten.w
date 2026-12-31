# tungsten — The Tungsten language interpreter and compiler
#
# Main CLI entry point, written in Tungsten itself.
# Option parsing is driven by doc/TUNGSTEN.md via Argon (manpage-as-schema).
# No Ruby dependency for doctor / start / new / run / compile / help.

use argon

ROOT = File.expand_path(__DIR__ + "/..")
VERSION = read_file(ROOT + "/VERSION").strip
COPYRIGHT = "tungsten - Copyright (c) 2013–2026 Erik Peterson.\nTungsten is freely available under the MIT License."
COMPILER = ROOT + "/bin/tungsten-compiler"

# Read the manpage from doc/TUNGSTEN.md, strip the markdown fences
manpage_raw = read_file(ROOT + "/doc/TUNGSTEN.md")
lines = manpage_raw.split("\n")
manpage_lines = []
in_fence = false
i = 0
while i < lines.size
  line = lines[i]
  if line.starts_with?("```")
    in_fence = !in_fence
    i = i + 1
    next
  if in_fence
    manpage_lines.push(line)
  i = i + 1
MANPAGE = manpage_lines.join("\n")

# ---- Helpers ----

-> sh_quote(s)
  "'" + s.gsub("'", "'\\''") + "'"

-> tool_on_path?(name)
  system("command -v " + sh_quote(name) + " > /dev/null 2>&1")

-> executable_file?(p)
  st = File.stat(p)
  st != nil && st.file? && (st.permissions & 0o111) != 0

-> color_on?
  if env("NO_COLOR") != nil
    return false
  if env("CLICOLOR_FORCE") != nil
    return true
  # Best-effort: assume TTY when not in CI
  env("CI") == nil

-> c(use_color, code, text)
  if use_color
    return code + text + "\e[0m"
  text

-> exec_compiler(extra_args)
  if !executable_file?(COMPILER) && !tool_on_path?(COMPILER)
    << "tungsten: bin/tungsten-compiler not found — run `bin/tungsten build` first"
    exit(1)
  exec_args = [COMPILER]
  i = 0
  while i < extra_args.size
    exec_args.push(extra_args[i])
    i = i + 1
  err = Process.exec(exec_args)
  << "tungsten: could not run " + COMPILER + " (errno " + (0 - err).to_s + ")"
  exit(1)

# Legacy bootstrap only: --ruby / --spinel / `build` still use the Ruby driver.
-> exec_ruby_driver
  ruby_cli = ROOT + "/bin/tungsten.rb"
  ruby = "ruby"
  custom = ROOT + "/src/patched/ruby/current/ruby"
  if executable_file?(custom)
    ruby = custom
  cmd = sh_quote(ruby) + " " + sh_quote(ruby_cli)
  args = argv()
  i = 0
  while i < args.size
    cmd = cmd + " " + sh_quote(args[i])
    i = i + 1
  if system(cmd)
    exit(0)
  exit(1)

# Compile-on-demand a bin/commands/*.w tool, then exec it with tool_args.
# Interpretation is intentionally avoided: several stdlib methods (and JSON
# edge cases) behave better on the compiled path.
# Compile a bin/commands/*.w entry on demand and return the native binary path.
# Binaries are cached next to the source: bin/commands/fmt.w → bin/commands/fmt.
-> ensure_command_binary(rel_path)
  if !executable_file?(COMPILER)
    << "tungsten: bin/tungsten-compiler not found — run `bin/tungsten build` first"
    exit(1)
  entry = ROOT + "/" + rel_path
  # only the ending: the checkout's own path may contain `.w`
  out_bin = entry.slice(0, entry.size - 2)
  need = true
  if executable_file?(out_bin)
    out_mt = file_mtime_ns(out_bin)
    in_mt = file_mtime_ns(entry)
    cc_mt = file_mtime_ns(COMPILER)
    if out_mt != nil && in_mt != nil && cc_mt != nil && in_mt < out_mt && cc_mt < out_mt
      # This is deliberately conservative until the loader exposes a complete
      # `use` dependency graph. Command tools commonly import compiler/lib and
      # Core source directly; checking only the entry file served stale fmt,
      # lint, and build binaries after a dependency changed.
      roots = sh_quote(ROOT + "/compiler/lib") + " " + sh_quote(ROOT + "/core") + " " + sh_quote(ROOT + "/bin/commands")
      newer = "find " + roots + " -type f -name '*.w' -newer " + sh_quote(out_bin) + " -print -quit | grep -q ."
      if !system(newer)
        need = false
  if need
    cmd = "BIT_HOME=" + sh_quote(ROOT + "/bits") + " TUNGSTEN_ROOT=" + sh_quote(ROOT) + " " + sh_quote(COMPILER) + " compile " + sh_quote(entry) + " --out " + sh_quote(out_bin) + " --no-lto"
    if !system(cmd + " >/dev/null 2>&1")
      << "tungsten: failed to compile " + rel_path
      exit(1)
    if system("uname -s | grep -q Darwin")
      system("codesign --force -s - " + sh_quote(out_bin) + " >/dev/null 2>&1")
  out_bin

-> command_env_prefix
  "BIT_HOME=" + sh_quote(ROOT + "/bits") + " TUNGSTEN_ROOT=" + sh_quote(ROOT) + " "

-> user_tungsten_home
  configured = env("TUNGSTEN_HOME")
  if configured != nil && configured.strip != ""
    return configured.strip
  home = env("HOME")
  if home == nil || home.strip == ""
    return ROOT
  home.strip + "/.tungsten"

-> user_bit_home
  configured = env("BIT_HOME")
  if configured != nil && configured.strip != ""
    return configured.strip
  user_tungsten_home() + "/bits"

-> run_command_w(rel_path, tool_args)
  out_bin = ensure_command_binary(rel_path)
  cmd = command_env_prefix + sh_quote(out_bin)
  i = 0
  while i < tool_args.size
    cmd = cmd + " " + sh_quote(tool_args[i])
    i = i + 1
  if system(cmd)
    exit(0)
  exit(1)

# Same, but exits with the command's REAL status instead of collapsing it to
# 0/1. `tungsten sandbox` reports the sandboxed program's own exit code —
# callers must be able to tell `exit 3` from a crash — and system() only
# answers "did it succeed".
-> run_command_w_status(rel_path, tool_args)
  out_bin = ensure_command_binary(rel_path)
  cmd = command_env_prefix + sh_quote(out_bin)
  i = 0
  while i < tool_args.size
    cmd = cmd + " " + sh_quote(tool_args[i])
    i = i + 1
  spawn_argv = []
  spawn_argv.push("/bin/sh")
  spawn_argv.push("-c")
  spawn_argv.push(cmd)
  proc = Process.spawn(spawn_argv)
  exit(proc.wait)

# A bit's executable (flame/bit use `module` etc. the interpreter does not
# support: they must be native binaries). bits/<pkg>/bin/<entry> is a copy of
# an entry in the build store, installed by the build driver with the manifest
# of sources it was built from (<entry>.deps). It is run as it is while no
# file in that manifest, and not the compiler, is newer than it; otherwise the
# driver is asked (`tungsten build` in the bit), which installs the store's
# executable for the bit's sources as they are now, compiling only when no
# checkout has built them with this compiler before.
-> bit_binary_current?(out_bin)
  if !executable_file?(out_bin)
    return false
  built_at = file_mtime_ns(out_bin)
  manifest = read_file(out_bin + ".deps")
  if built_at == nil || manifest == nil
    return false
  compiler_at = file_mtime_ns(COMPILER)
  if compiler_at == nil || compiler_at > built_at
    return false
  rows = manifest.split("\n")
  if rows.size < 2 || !rows[0].starts_with?("tungsten-bit-deps-v1 ")
    return false
  i = 1
  while i < rows.size
    row = rows[i]
    i = i + 1
    if row == ""
      next
    parts = row.split("\t")
    if parts.size != 3
      return false
    path = parts[1] == "r" ? ROOT + "/" + parts[2] : parts[2]
    changed_at = file_mtime_ns(path)
    if changed_at == nil || changed_at > built_at
      return false
  true

-> ensure_bit_binary(bit_pkg, entry_name)
  bit_root = ROOT + "/bits/" + bit_pkg
  out_bin = bit_root + "/bin/" + entry_name
  src = bit_root + "/lib/" + entry_name + ".w"
  bin_src = bit_root + "/bin/" + entry_name + ".w"
  if File.file?(bin_src)
    src = bin_src
  if !File.file?(src)
    << "tungsten: missing " + src
    exit(1)
  if !bit_binary_current?(out_bin)
    driver = ensure_command_binary("bin/commands/build.w")
    # In this checkout's own build/: on-demand builds in two worktrees must not share one log.
    File.mkdir_p(ROOT + "/build")
    log = ROOT + "/build/bit-" + bit_pkg + "-" + entry_name + ".log"
    cmd = "cd " + sh_quote(bit_root) + " && " + command_env_prefix + sh_quote(driver) + " >" + sh_quote(log) + " 2>&1"
    if !system(cmd) || !executable_file?(out_bin)
      << "tungsten: failed to build " + bit_pkg + " (" + entry_name + "); see " + log
      << "  try: cd " + bit_root + " && " + ROOT + "/bin/tungsten build"
      exit(1)
  out_bin

-> run_bit_binary(bit_pkg, entry_name, tool_args)
  out_bin = ensure_bit_binary(bit_pkg, entry_name)
  cmd = "BIT_HOME=" + sh_quote(user_bit_home()) + " TUNGSTEN_HOME=" + sh_quote(user_tungsten_home()) + " TUNGSTEN_ROOT=" + sh_quote(ROOT) + " " + sh_quote(out_bin)
  i = 0
  while i < tool_args.size
    cmd = cmd + " " + sh_quote(tool_args[i])
    i = i + 1
  if system(cmd)
    exit(0)
  exit(1)

# Replace this process with the bit's executable: its exit status, signals
# and terminal are the caller's, exactly as if it had been run directly.
-> exec_bit_binary(bit_pkg, entry_name, tool_args)
  out_bin = ensure_bit_binary(bit_pkg, entry_name)
  ccall("w_setenv", "BIT_HOME", user_bit_home())
  ccall("w_setenv", "TUNGSTEN_HOME", user_tungsten_home())
  ccall("w_setenv", "TUNGSTEN_ROOT", ROOT)
  exec_args = [out_bin]
  i = 0
  while i < tool_args.size
    exec_args.push(tool_args[i])
    i = i + 1
  err = Process.exec(exec_args)
  << "tungsten: could not run " + out_bin + " (errno " + (0 - err).to_s + ")"
  exit(1)

-> run_bit_binary_status(bit_pkg, entry_name, tool_args)
  out_bin = ensure_bit_binary(bit_pkg, entry_name)
  cmd = "BIT_HOME=" + sh_quote(user_bit_home()) + " TUNGSTEN_HOME=" + sh_quote(user_tungsten_home()) + " TUNGSTEN_ROOT=" + sh_quote(ROOT) + " " + sh_quote(out_bin)
  i = 0
  while i < tool_args.size
    cmd = cmd + " " + sh_quote(tool_args[i])
    i = i + 1
  spawn_argv = []
  spawn_argv.push("/bin/sh")
  spawn_argv.push("-c")
  spawn_argv.push(cmd)
  proc = Process.spawn(spawn_argv)
  exit(proc.wait)

# Args after the subcommand token (so flags like -w still reach the tool).
-> tool_argv_after_command(command_name)
  raw = argv()
  out = []
  i = 0
  while i < raw.size
    if raw[i] == command_name
      i = i + 1
      while i < raw.size
        out.push(raw[i])
        i = i + 1
      return out
    i = i + 1
  # Command name not found as a bare token — drop first arg if present
  i = 1
  while i < raw.size
    out.push(raw[i])
    i = i + 1
  out

# ---- doctor / bootstrap (bash; work without a compiler) ----

-> run_doctor
  if system("bash " + sh_quote(ROOT + "/bin/commands/doctor.sh"))
    exit(0)
  exit(1)

-> run_bootstrap(tool_args)
  cmd = "bash " + sh_quote(ROOT + "/bin/commands/bootstrap.sh")
  i = 0
  while i < tool_args.size
    cmd = cmd + " " + sh_quote(tool_args[i])
    i = i + 1
  if system(cmd)
    exit(0)
  exit(1)

# ---- explain ----

-> run_explain(tool_args)
  if tool_args.size != 1
    << "Usage: tungsten explain CODE"
    exit(2)
  code = tool_args[0].strip.upcase
  lines = read_file(ROOT + "/doc/explain.md").split("\n")
  heading = "## " + code
  found = false
  known = []
  body = []
  i = 0
  while i < lines.size
    line = lines[i]
    if line.starts_with?("## ")
      section_code = line.slice(3, line.size - 3).strip
      known.push(section_code)
      if found
        break
      if line == heading
        found = true
        i = i + 1
        next
    elsif found
      body.push(line)
    i = i + 1
  if !found
    << "No lesson for " + code + " yet — the registry lives in doc/explain.md."
    << "Known codes with lessons: " + known.join(", ")
    exit(1)
  << code
  << ""
  while body.size > 0 && body[0].strip == ""
    body.shift()
  while body.size > 0 && body[body.size - 1].strip == ""
    body.pop()
  i = 0
  while i < body.size
    << body[i]
    i = i + 1
  exit(0)

# ---- start ----

-> run_start(args)
  use_color = color_on?()
  agent = false
  json_diag = false
  i = 0
  while i < args.size
    if args[i] == "--agent"
      agent = true
    elsif args[i] == "--json-diagnostics" || args[i] == "--json"
      json_diag = true
    i = i + 1

  if json_diag
    << "{\"status\":\"ok\",\"agent_support\":true,\"diagnostics_format\":\"json\",\"capabilities\":\[\"diagnostics\",\"code_frame\",\"agent_payload\",\"spirv_emitter\",\"mutate_if_unique\"\]}"
    exit(0)

  if agent
    primer = ROOT + "/doc/TUNGSTEN_FOR_LLMS.md"
    if File.file?(primer)
      << read_file(primer)
    << ""
    << "More for agents:"
    << "  stdlib index:  " + ROOT + "/doc/CORE.md"
    << "  getting started: " + ROOT + "/doc/getting-started/"
    << "  examples:      " + ROOT + "/doc/examples"
    << "  web index:     https://tungsten-lang.org/llms.txt"
    << "  agent json:    bin/tungsten start --agent --json-diagnostics"
    exit(0)

  << ""
  << c(use_color, "\e[1m\e[36m", "The Tungsten Programming Language")
  << ""
  << "An object-oriented, multi-paradigm systems programming language"
  << ""
  << c(use_color, "\e[1m", "The map")
  << ""
  << "  tungsten " + c(use_color, "\e[33m", "run") + "     FILE.w   run a Tungsten program"
  << "  tungsten " + c(use_color, "\e[33m", "compile") + " FILE.w   compile a Tungsten program"
  << ""
  << "  tungsten " + c(use_color, "\e[33m", "bootstrap") + "       stage-1 compiler (no Ruby; bash)"
  << "  tungsten " + c(use_color, "\e[33m", "build") + "            full self-host (stage1+stage2 + bits)"
  << "  tungsten " + c(use_color, "\e[33m", "doctor") + "           diagnose environment issues"
  << ""
  << "  tungsten " + c(use_color, "\e[33m", "console") + "         interactive playground (also: wit)"
  << ""
  << "  " + c(use_color, "\e[32m", "Spec") + "                      doc/specification"
  << "  " + c(use_color, "\e[32m", "Getting started") + "           doc/getting-started"
  << "  " + c(use_color, "\e[32m", "Examples") + "                  doc/examples"
  << ""
  << c(use_color, "\e[1m", "Try it now")
  << ""
  << "  " + c(use_color, "\e[32m", "bin/tungsten -e '<< 1 + 1'") + "   " + c(use_color, "\e[2m", "#=> 2")
  << ""

  has_compiler = executable_file?(COMPILER)
  if has_compiler
    << c(use_color, "\e[1m", "Next")
    << ""
    << "  " + c(use_color, "\e[32m", "tungsten console") + "    or: wit"
  else
    << c(use_color, "\e[1m", "Next — bootstrap the compiler") + " " + c(use_color, "\e[2m", "(a fresh clone ships without one)")
    << ""
    << "  " + c(use_color, "\e[32m", "bin/tungsten bootstrap") + "  " + c(use_color, "\e[2m", "# full self-host + bits, no Ruby")
    << "  " + c(use_color, "\e[2m", "or one-line install:") + " " + c(use_color, "\e[32m", "curl -fsSL tungsten-lang.org/install | sh")
  << ""
  exit(0)

# ---- new ----

-> run_new(args)
  if args.size == 0
    << "Usage: tungsten new <project-name>"
    exit(1)
  name = args[0]
  if File.exist?(name)
    << "tungsten new: `" + name + "` already exists"
    exit(1)
  if !system("mkdir " + sh_quote(name))
    << "tungsten new: could not create directory `" + name + "`"
    exit(1)
  write_file(name + "/main.w", "<< \"hello world\"\n")
  use_color = color_on?()
  << c(use_color, "\e[1m\e[33m", "✶ Created " + name + "/")
  << "  " + c(use_color, "\e[2m", "main.w")
  << ""
  << c(use_color, "\e[32m", "Run: cd " + name + " && tungsten main.w")
  exit(0)

# ---- Parse options via Argon ----

cli = Argon.new(MANPAGE)
opts = cli.parse(argv())

# ---- Handle info flags (no file needed) ----

command = opts.command
rest = opts.arguments

if (opts.flag?("version") || opts.flag?("v")) && command == nil
  << "tungsten " + VERSION
  exit(0)

if opts.flag?("copyright") && command == nil
  << COPYRIGHT
  exit(0)

# Global --help only when no subcommand (so `tungsten forge --help` reaches forge).
if (opts.flag?("help") || opts.flag?("h")) && command == nil
  opts.help!

# Developer option: force the Ruby tree-walking interpreter.
if opts.flag?("ruby") && command != "flame" && command != "fire" && command != "profile"
  exec_ruby_driver()

case command
when "compile", "compile-batch"
  # Forward remaining argv to the compiled compiler.
  args = argv()
  # Drop the leading command token so compiler sees flags + file.
  forwarded = []
  i = 0
  while i < args.size
    if i == 0 && (args[i] == "compile" || args[i] == "compile-batch")
      forwarded.push(args[i])
    elsif i > 0
      forwarded.push(args[i])
    i = i + 1
  if forwarded.size == 0
    forwarded = ["compile"]
  exec_compiler(forwarded)

when "check"
  args = argv()
  forwarded = ["check"]
  i = 0
  while i < args.size
    if !(i == 0 && args[i] == "check")
      forwarded.push(args[i])
    i = i + 1
  exec_compiler(forwarded)

when "run"
  args = argv()
  forwarded = ["run"]
  i = 0
  while i < args.size
    if !(i == 0 && args[i] == "run")
      forwarded.push(args[i])
    i = i + 1
  exec_compiler(forwarded)

when "build"
  # Tungsten build orchestrator (bin/commands/build.w), compiled on
  # demand. Real exit status matters: a failed stage must not read as 0/1.
  # --ruby / --spinel are developer options handled inside build.w.
  run_command_w_status("bin/commands/build.w", tool_argv_after_command("build"))

when "install"
  if !executable_file?(COMPILER)
    run_bootstrap(["--install"] + tool_argv_after_command("install"))
  run_command_w_status("bin/commands/build.w", ["--install"] + tool_argv_after_command("install"))

when "fmt"
  run_command_w("bin/commands/fmt.w", tool_argv_after_command("fmt"))

when "lint"
  run_command_w_status("bin/commands/lint.w", tool_argv_after_command("lint"))

when "sandbox"
  run_command_w_status("bin/commands/sandbox.w", tool_argv_after_command("sandbox"))

when "new"
  run_new(rest)

when "start"
  run_start(rest)

when "doctor"
  run_doctor()

when "bootstrap"
  run_bootstrap(tool_argv_after_command("bootstrap"))

when "explain"
  run_explain(tool_argv_after_command("explain"))

when "ai"
  run_command_w("bin/commands/ai.w", tool_argv_after_command("ai"))

when "symbolicate"
  run_command_w("bin/commands/symbolicate.w", tool_argv_after_command("symbolicate"))

when "forge"
  run_command_w("bin/commands/forge.w", tool_argv_after_command("forge"))

when "flame", "fire", "profile"
  run_bit_binary("tungsten-flame", "flame", tool_argv_after_command(command))

when "console"
  # Public REPL entry (alongside bin/wit). Compiler uses --repl internally.
  exec_compiler(["--repl"])

when "repl"
  << "tungsten: use `bin/wit` or `bin/tungsten console` for the REPL"
  exit(2)

when "bit"
  exec_bit_binary("tungsten-bit", "bit", tool_argv_after_command("bit"))

when "rung"
  exec_bit_binary("tungsten-rung", "rung", tool_argv_after_command("rung"))

when "cinder"
  exec_bit_binary("tungsten-cinder", "cinder", tool_argv_after_command("cinder"))

when "agent-json"
  << "{\"status\":\"ok\",\"agent_support\":true,\"diagnostics_format\":\"json\",\"capabilities\":\[\"diagnostics\",\"code_frame\",\"agent_payload\",\"spirv_emitter\",\"mutate_if_unique\"\]}"
  exit(0)

when nil
  # Bare invocation: file args or help
  args = opts.args
  if args.size > 0
    # First arg may be a .w file → run it
    first = args[0]
    if first.ends_with?(".w") || File.file?(first)
      forwarded = ["run"]
      i = 0
      while i < args.size
        forwarded.push(args[i])
        i = i + 1
      exec_compiler(forwarded)
    # Unknown subcommand — try as file, else help
    exec_compiler(["run", first])
  else
    opts.help!
else
  # Unknown command name: treat as a source file path
  forwarded = ["run", command]
  i = 0
  while i < rest.size
    forwarded.push(rest[i])
    i = i + 1
  exec_compiler(forwarded)
