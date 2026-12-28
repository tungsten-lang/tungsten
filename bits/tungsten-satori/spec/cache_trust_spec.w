# The module cache and the split driver accept statements proved elsewhere.
# Each case below once let a theorem through that no longer held, or lost
# the tag that marked it.
use ../lib/satori

# Interpreted, the preludes loaded here need the collector to stay under 2 GB.
GC.enable()

marker = Process.spawn(["/bin/sh", "-c", ":"])
marker.wait
base = File.realpath(Env.get("TMPDIR", "/tmp")) + "/satori-cache-trust-" + marker.pid.to_s
root = base + "/root"
prelude = root + "/bits/tungsten-satori/prelude"
File.mkdir_p(prelude)
scan = Session.new(".")
names = ["prelude"]
i = 0
while i < names.size
  text = File.read(scan.prelude_dir + "/" + names[i] + ".sat")
  File.write(prelude + "/" + names[i] + ".sat", text)
  scan.scan_import_names(text).each -> (name)
    if !names.include?(name)
      names.push(name)
  i += 1

-> check(root, dir, source, load_prelude = true)
  s = Session.new(root)
  s.quiet = true
  s.in_subbuild = true  # keep every check in this process
  if load_prelude
    s.load_prelude
  s.quiet = true
  s.current_dir = dir
  s.run_source(source)
  s

-> expect(label, holds)
  if !holds
    raise label

previous = Env.get("SATORI_CACHE_DIR")
Env.set("SATORI_CACHE_DIR", base + "/cache")
begin
  # ---- a module that leans on its importer is never recorded
  ["x", "y"].each -> (dir)
    File.mkdir_p(base + "/" + dir)
    File.write(base + "/" + dir + "/b.sat", "+ c_zero : c = 0 := by decide\n")
    File.write(base + "/" + dir + "/uses_b.sat", "import b\n")
  File.write(base + "/x/a.sat", "-> c : ℕ := 0\n")
  File.write(base + "/y/a.sat", "-> c : ℕ := 1\n")
  first = check(root, base + "/x", "import a\nimport uses_b")
  expect("the module did not check beside its definition", first.theorems["c_zero"] != nil)
  found = base + "/x/b.sat"
  path = first.satc_path(found, "UQ", first.module_info(found, false)[1])
  expect("a module that needs its importer was cached", !File.exist?(path))
  File.write(base + "/x/a.sat", "-> c : ℕ := 1\n")
  again = check(root, base + "/x", "import a\nimport uses_b")
  expect("a cached module outlived the definition it used", again.theorems["c_zero"] == nil)
  expect("a relative path hid a different neighbour", check(root, base + "/y", "import a\nimport b").theorems["c_zero"] == nil)

  # ---- a module that stands alone is recorded, under its imports' text
  File.write(base + "/x/d.sat", "import e\n+ e_zero : e0 = 0 := by decide\n")
  File.write(base + "/x/e.sat", "-> e0 : ℕ := 0\n")
  s = check(root, base + "/x", "import d")
  found = base + "/x/d.sat"
  kept = s.satc_path(found, "UQ", s.module_info(found, false)[1])
  expect("a self-contained module was not cached", File.exist?(kept))
  expect("the cached module did not load", check(root, base + "/x", "import d").theorems["e_zero"] != nil)
  File.write(base + "/x/e.sat", "-> e0 : ℕ := 1\n")
  s = check(root, base + "/x", "import d")
  expect("an edited import kept its old key", s.satc_path(found, "UQ", s.module_info(found, false)[1]) != kept)
  expect("a cached module outlived its import", s.theorems["e_zero"] == nil)

  # ---- the prelude is a dependency even though nobody imports it
  fold = File.read(prelude + "/fold.sat")
  File.write(base + "/x/m.sat", "+ probe_zero : probe = 0 := by decide\n")
  File.write(prelude + "/fold.sat", fold + "\n-> probe : ℕ := 0\n")
  expect("the prelude probe did not check", check(root, base + "/x", "import m").theorems["probe_zero"] != nil)
  File.write(prelude + "/fold.sat", fold + "\n-> probe : ℕ := 1\n")
  expect("a cached module outlived the prelude it used", check(root, base + "/x", "import m").theorems["probe_zero"] == nil)

  # ---- a neighbour of the prelude directory is not the prelude
  File.mkdir_p(prelude + "-notes")
  File.write(prelude + "-notes/claim.sat", "axiom claim : 1 = 2\n")
  s = check(root, prelude + "-notes", "import claim")
  expect("an axiom beside the prelude was untagged", s.theorems["claim"].tags == ["axiom:claim"])
ensure
  if previous == nil
    Env.delete("SATORI_CACHE_DIR")
  else
    Env.set("SATORI_CACHE_DIR", previous)
  Process.spawn(["/bin/rm", "-rf", base]).wait

# ---- which checker wrote the entry
lib = satc_lib_dir(".")
expect("the checker's sources were not found", File.exist?(lib + "/kernel.w"))
["bin/tungsten", "bin/tungsten-compiler", "build/compiler-images/tungsten-repl"].each -> (exe)
  expect("the interpreter runs from source", satc_runs_from_source?("/t/" + exe) && satc_interpreter?("/t/" + exe))
expect("this run was not identified", satc_toolchain_sig(".") != nil && satc_runs_from_source?(System.executable_path))
expect("a run-cache binary runs from source", satc_runs_from_source?("/c/compile/run/2474be1fa8094045.wc"))
expect("a standalone binary was taken for the sources", !satc_runs_from_source?("/t/bits/tungsten-satori/bin/satori") && !satc_runs_from_source?("/tmp/run/satori"))
sources = satc_checker_sig("/t/bin/tungsten-compiler", lib)
standalone = satc_checker_sig(lib + "/satori.w", lib)
expect("the sources have no signature", sources != nil)
expect("two binaries share a signature", standalone != sources && standalone != satc_checker_sig(lib + "/kernel.w", lib))
expect("an unknown checker was given a signature", satc_checker_sig(nil, lib) == nil && satc_checker_sig("/t/bin/tungsten-compiler", "/nonexistent") == nil && satc_checker_sig("/nonexistent/satori", lib) == nil)

# ---- what a split worker printed
whole = ["⟦2⟧", "✓ bad : 1 = 2   \[sorry\]", "⟦/2 abc⟧", "── f: OK"]
expect("a complete block was refused", split_block(whole, 2, "abc") == ["✓ bad : 1 = 2   \[sorry\]"])
expect("a block cut inside its tags was accepted", split_block(["⟦2⟧", "✓ bad : 1 = 2   \[sor"], 2, "abc") == [])
expect("a block for other sources was accepted", split_block(whole, 2, "def") == [] && split_source_changed?(whole, 2, "def"))
expect("an unchanged source was reported", !split_source_changed?(whole, 2, "abc"))
<< "Cache and split trust passed"
