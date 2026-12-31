# Support objects for the bit command implementations.
use bitfile_syntax

in Tungsten:Bit

DEFAULT_REGISTRY = "https://bits.tungsten-lang.org"

-> shell_quote(value)
  s = value.to_s
  "'" + s.replace("'", "'\\''") + "'"

+ File
  -> .join(left, right)
    base = left.to_s
    part = right.to_s
    if base.ends_with?("/")
      base + part
    else
      base + "/" + part

  -> .exists?(path)
    system("test -e " + shell_quote(path))

  -> .exist?(path)
    File.exists?(path)

  -> .read(path)
    read_file(path)

  -> .write(path, content)
    write_file(path, content)

+ Dir
  -> .pwd
    env("PWD") || "."

  -> .exists?(path)
    system("test -d " + shell_quote(path))

  -> .exist?(path)
    Dir.exists?(path)

  -> .chdir(path, &block)
    yield

  -> .glob(pattern)
    if pattern == "lib/**/*.w"
      out = capture("find lib -type f -name '*.w' 2>/dev/null | sort")
    else
      out = capture("find " + shell_quote(pattern) + " -type f 2>/dev/null | sort")
    if out == nil || out.strip() == ""
      return []
    out.strip().split("\n")

+ FileUtils
  -> .mkdir_p(path)
    system("mkdir -p " + shell_quote(path))

  -> .rm_rf(path)
    system("rm -rf " + shell_quote(path))

  -> .cp_r(src, dest)
    system("cp -R " + shell_quote(src) + " " + shell_quote(dest))

+ System
  -> .cpu_count
    n = capture("sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 1").strip().to_i
    if n <= 0
      1
    else
      n

  -> .target_triple
    triple = capture("clang -dumpmachine 2>/dev/null").strip()
    if triple == ""
      "native"
    else
      triple

  -> .exec(command)
    system(command)

-> project_class_name(name)
  out = ""
  name.to_s.replace("-", "_").split("_").each -> (part)
    if part != ""
      out = out + part.capitalize()
  out

-> tungsten_home
  configured = env("TUNGSTEN_HOME")
  if configured != nil && configured.strip != ""
    return configured.strip
  home = env("HOME")
  if home == nil || home.strip == ""
    return ".tungsten"
  File.join(home.strip, ".tungsten")

-> bit_home
  configured = env("BIT_HOME")
  if configured != nil && configured.strip != ""
    return configured.strip
  File.join(tungsten_home(), "bits")

-> default_bit_source
  configured = env("BIT_REGISTRY")
  if configured != nil && configured.strip != ""
    return configured.strip
  # An explicitly set BIT_HOME is a local directory registry (the flow
  # local_registry_root documents): search/resolve against it instead of
  # the public registry so offline and test installs stay local.
  local = env("BIT_HOME")
  if local != nil && local.strip != ""
    return local.strip
  DEFAULT_REGISTRY

-> executable_file?(path)
  system("test -x " + shell_quote(path))

# Resolve the Tungsten driver used by `bit build`. Application bits are often
# built outside the Tungsten source checkout, so a checkout-local compiler
# cannot be the only option. Explicit overrides win; source-checkout paths stay
# ahead of PATH to preserve the historical in-tree behavior.
-> tungsten_compiler_command
  override = env("TUNGSTEN_COMPILER")
  if override != nil && override.strip() != ""
    return override.strip()

  override = env("TUNGSTEN")
  if override != nil && override.strip() != ""
    return override.strip()

  root = env("TUNGSTEN_ROOT")
  if root != nil && root.strip() != ""
    driver = File.join(root.strip(), "bin/tungsten")
    return driver if executable_file?(driver)
    compiler = File.join(root.strip(), "bin/tungsten-compiler")
    return compiler if executable_file?(compiler)

  return "bin/tungsten" if executable_file?("bin/tungsten")
  return "bin/tungsten-compiler" if executable_file?("bin/tungsten-compiler")

  path = capture("command -v tungsten 2>/dev/null").strip()
  return path if path != ""

  path = capture("command -v tungsten-compiler 2>/dev/null").strip()
  return path if path != ""

  nil

-> safe_package_path?(path)
  value = path.to_s.strip()
  return false if value == ""
  return false if value.starts_with?("/")
  return false if value == ".." || value.starts_with?("../")
  return false if value.index("/../") != nil || value.ends_with?("/..")
  true

-> safe_install_component?(value)
  component = value.to_s.strip()
  return false if component == "" || component == "." || component == ".."
  return false if component.index("/") != nil || component.index("\\") != nil
  true

-> path_parent(path)
  parts = path.to_s.split("/")
  if parts.size() <= 1
    return "."
  parts.pop()
  parts.join("/")

-> append_unique(values, value)
  if value != nil && !values.include?(value)
    values.push(value)

-> package_path_within?(path, parent)
  path == parent || path.starts_with?(parent + "/")

-> append_uncovered_path(paths, path)
  covered = false
  paths.each -> (existing)
    if package_path_within?(path, existing)
      covered = true
  if covered
    return paths

  kept = []
  paths.each -> (existing)
    if !package_path_within?(existing, path)
      kept.push(existing)
  kept.push(path)
  kept

-> packaged_asset_paths(bitfile)
  paths = []
  paths = append_uncovered_path(paths, "assets") if File.exists?("assets")
  bitfile.assets.each -> (path)
    paths = append_uncovered_path(paths, path)
  paths

-> bit_config_home
  env("BIT_CONFIG_HOME") || File.join(env("HOME") || ".", ".bit")

-> bit_profile_path
  File.join(bit_config_home(), "profile")

-> bit_credentials_path
  File.join(bit_config_home(), "credentials")

-> ensure_bit_config_home
  Tungsten:Bit:FileUtils.mkdir_p(bit_config_home())

-> file_size_human(path)
  raw = capture("wc -c < " + shell_quote(path) + " 2>/dev/null").strip()
  bytes = raw.to_i
  if bytes < 1024
    return bytes.to_s + "B"
  kb = bytes / 1024
  if kb < 1024
    return kb.to_s + "KB"
  (kb / 1024).to_s + "MB"

-> remote_url?(value)
  s = value.to_s
  s.starts_with?("https://") || s.starts_with?("http://")

-> trim_trailing_slash(value)
  s = value.to_s
  while s.ends_with?("/")
    s = s.slice(0, s.size() - 1)
  s

-> prerelease_note(version)
  s = version.to_s.strip()
  if s.starts_with?("v")
    s = s.slice(1, s.size() - 1)

  dash = s.index("-")
  if dash != nil
    return s.slice(dash + 1, s.size() - dash - 1)

  parts = s.split(".")
  if parts.size() > 3
    parts[3]
  else
    nil

-> prerelease_rank(note)
  if note == nil || note == ""
    return 3
  if note.starts_with?("alpha")
    return 0
  if note.starts_with?("beta")
    return 1
  if note.starts_with?("rc")
    return 2
  0

-> prerelease_number(note)
  if note == nil || note == ""
    return 0

  if note.starts_with?("alpha")
    tail = note.slice(5, note.size() - 5)
  elsif note.starts_with?("beta")
    tail = note.slice(4, note.size() - 4)
  elsif note.starts_with?("rc")
    tail = note.slice(2, note.size() - 2)
  else
    tail = ""

  if tail == ""
    1
  else
    tail.to_i

-> semver_part(parts, idx)
  if idx < parts.size()
    parts[idx].to_i
  else
    0

-> semver_raw_parts(version)
  s = version.to_s.strip()
  if s.starts_with?("v")
    s = s.slice(1, s.size() - 1)
  dash = s.index("-")
  if dash != nil
    s = s.slice(0, dash)
  s.split(".")

-> semver_parts(version)
  parts = semver_raw_parts(version)
  [semver_part(parts, 0), semver_part(parts, 1), semver_part(parts, 2)]

-> prerelease?(version)
  prerelease_rank(prerelease_note(version)) < 3

-> requirement_allows_prerelease?(requirement)
  req = requirement.to_s
  req.include?(".alpha") || req.include?(".beta") || req.include?(".rc") || req.include?("-alpha") || req.include?("-beta") || req.include?("-rc")

-> semver_compare(left, right)
  if left == right
    return 0
  pa = semver_raw_parts(left)
  pb = semver_raw_parts(right)
  a0 = semver_part(pa, 0)
  b0 = semver_part(pb, 0)
  if a0 != b0
    return a0 < b0 ? -1 : 1
  a1 = semver_part(pa, 1)
  b1 = semver_part(pb, 1)
  if a1 != b1
    return a1 < b1 ? -1 : 1
  a2 = semver_part(pa, 2)
  b2 = semver_part(pb, 2)
  if a2 != b2
    return a2 < b2 ? -1 : 1

  a_note = prerelease_note(left)
  b_note = prerelease_note(right)
  if a_note == b_note
    return 0
  a_rank = prerelease_rank(a_note)
  b_rank = prerelease_rank(b_note)
  if a_rank < b_rank
    return -1
  if a_rank > b_rank
    return 1

  a_num = prerelease_number(a_note)
  b_num = prerelease_number(b_note)
  if a_num < b_num
    return -1
  if a_num > b_num
    return 1
  0

-> semver_upper_for_pessimistic(requirement)
  parts = semver_raw_parts(requirement)
  if parts.size() >= 3
    semver_part(parts, 0).to_s + "." + (semver_part(parts, 1) + 1).to_s + ".0"
  else
    (semver_part(parts, 0) + 1).to_s + ".0.0"

-> version_satisfies_single?(version, requirement)
  req = requirement.to_s.strip()
  if req == "" || req == "*" || req == "current" || req == "latest"
    return true

  if req.starts_with?("~>")
    floor = req.slice(2, req.size() - 2).strip()
    if semver_compare(version, floor) < 0
      return false
    ceiling = semver_upper_for_pessimistic(floor)
    return semver_compare(version, ceiling) < 0

  if req.starts_with?(">=")
    floor = req.slice(2, req.size() - 2).strip()
    return semver_compare(version, floor) >= 0

  if req.starts_with?(">")
    floor = req.slice(1, req.size() - 1).strip()
    return semver_compare(version, floor) > 0

  if req.starts_with?("<=")
    ceiling = req.slice(2, req.size() - 2).strip()
    return semver_compare(version, ceiling) <= 0

  if req.starts_with?("<")
    ceiling = req.slice(1, req.size() - 1).strip()
    return semver_compare(version, ceiling) < 0

  if req.starts_with?("=")
    exact = req.slice(1, req.size() - 1).strip()
    return semver_compare(version, exact) == 0

  semver_compare(version, req) == 0

-> version_satisfies?(version, requirement)
  req = requirement.to_s.strip()
  if req == ""
    return true
  if !req.include?(",")
    return version_satisfies_single?(version, req)

  parts = req.split(",")
  i = 0
  while i < parts.size()
    if !version_satisfies_single?(version, parts[i])
      return false
    i += 1
  true

-> current_epoch
  raw = capture("date +%s 2>/dev/null").strip()
  if raw == ""
    0
  else
    raw.to_i

-> release_security?(bit)
  kind = (bit.release_type || "feature").to_s.downcase()
  kind == "security" || kind == "sec" || kind == "patch-security"

-> release_feature?(bit)
  !release_security?(bit)

-> source_policy_for(bitfile, bit)
  if bit != nil && bit.options != nil
    if bit.options[:trusted] == true
      return Tungsten:Bit:SourcePolicy.new(bit.options[:source] || bitfile.source, 0, true)
    if bit.options[:cooldown] != nil
      return Tungsten:Bit:SourcePolicy.new(bit.options[:source] || bitfile.source, bit.options[:cooldown].to_i, false)
    if bit.options[:source] != nil
      return bitfile.source_policy(bit.options[:source])
  bitfile.source_policy(bitfile.source)

-> source_url_for(bitfile, bit)
  if bit != nil && bit.options != nil && bit.options[:source] != nil
    return bit.options[:source]
  bitfile.source

-> cooldown_elapsed?(candidate, policy)
  if policy == nil || policy.immediate?()
    return true
  if release_security?(candidate)
    return true
  if candidate.path != nil && !remote_url?(candidate.path)
    return true
  if candidate.published_at == nil || candidate.published_at == ""
    return false

  age = current_epoch() - candidate.published_at.to_i
  age >= policy.cooldown_days.to_i * 86400

-> parse_group_names(raw)
  if raw == nil
    return []

  out = []
  raw.to_s.split(",").each -> (part)
    name = part.strip()
    if name.starts_with?(":")
      name = name.slice(1, name.size() - 1)
    if name != "" && !out.include?(name)
      out.push(name)
  out

-> dependency_groups(dep)
  if dep == nil || dep.options == nil || dep.options[:groups] == nil
    return []
  dep.options[:groups]

-> dependency_selected?(dep, with_groups = [], without_groups = [], deploy = false, explicit = false)
  if dep == nil
    return false
  if explicit
    return true

  groups = dependency_groups(dep)
  if groups.empty?()
    return true

  allowed = {}
  with_groups.each -> (group)
    allowed[group] = true

  blocked = {}
  without_groups.each -> (group)
    blocked[group] = true
  if deploy
    blocked["development"] = true
    blocked["spec"] = true
    blocked["test"] = true

  include = true
  if groups.include?("optional") && allowed["optional"] != true
    include = false

  i = 0
  while i < groups.size()
    group = groups[i]
    if allowed[group] == true
      return true
    if blocked[group] == true
      include = false
    i += 1
  include

-> bitfile_paths_under(root)
  out = capture("find " + shell_quote(root) + " -mindepth 2 -maxdepth 3 -name Bitfile 2>/dev/null | sort")
  if out == nil || out.strip() == ""
    return []
  out.strip().split("\n")

-> installed_bitfiles(root = nil)
  base = root || bit_home()
  bitfile_paths_under(base)

-> bitfiles_to_bits(paths)
  bits = []
  paths.each -> (path)
    bitfile = Tungsten:Bit:Bitfile.load(path)
    if bitfile != nil
      bits.push(bitfile)
  bits

-> installed_bits(root = nil)
  bitfiles_to_bits(installed_bitfiles(root))

-> installed_bit_named(name, root = nil)
  bits = installed_bits(root)
  i = 0
  while i < bits.size()
    if bits[i].name == name
      return bits[i]
    i += 1
  nil

-> insert_bit_by_version(bits, bit)
  inserted = false
  out = []
  i = 0
  while i < bits.size()
    if !inserted && semver_compare(bit.version, bits[i].version) > 0
      out.push(bit)
      inserted = true
    out.push(bits[i])
    i += 1
  if !inserted
    out.push(bit)
  out

-> sorted_bits_by_version(bits)
  out = []
  i = 0
  while i < bits.size()
    out = insert_bit_by_version(out, bits[i])
    i += 1
  out

-> unique_bit_names(bits)
  names = []
  i = 0
  while i < bits.size()
    name = bits[i].name
    if !names.include?(name)
      names.push(name)
    i += 1
  names

-> bits_named(bits, name)
  out = []
  i = 0
  while i < bits.size()
    if bits[i].name == name
      out.push(bits[i])
    i += 1
  sorted_bits_by_version(out)

-> latest_bit(bits)
  sorted = sorted_bits_by_version(bits)
  if sorted.empty?()
    nil
  else
    sorted[0]

-> version_list(bits)
  versions = []
  sorted = sorted_bits_by_version(bits)
  i = 0
  while i < sorted.size()
    versions.push(sorted[i].version)
    i += 1
  versions.join(", ")

-> lock_quote(value)
  s = value.to_s
  if s.include?("\"")
    "\"" + s.replace("\"", "\\\"") + "\""
  else
    "\"" + s + "\""

-> config_value(path, key)
  if !File.exists?(path)
    return nil
  parser = Tungsten:Bit:Bitfile.new()
  File.read(path).split("\n").each -> (line)
    stripped = line.strip()
    if stripped.starts_with?(key.to_s + " ")
      return parser.quoted(stripped)
  nil

-> config_write(path, pairs)
  ensure_bit_config_home()
  lines = []
  pairs.each -> (key, value)
    if value != nil && value.to_s != ""
      lines.push(key.to_s + " " + lock_quote(value))
  File.write(path, lines.join("\n") + "\n")
  system("chmod 600 " + shell_quote(path) + " 2>/dev/null")

-> prompt_line(message, default = nil, assume_yes = false)
  if assume_yes
    return default
  suffix = if default == nil || default == "" then "" else " [" + default.to_s + "]"
  << message + suffix
  line = ccall("w_read_line_stdin")
  if line == nil
    return default
  text = line.to_s.strip()
  if text == "" && default != nil
    return default
  text

-> confirm_line(message, assume_yes = false)
  if assume_yes
    return true
  << message + " \[Y/n]"
  line = ccall("w_read_line_stdin")
  if line == nil
    return true
  text = line.to_s.strip().downcase()
  text == "" || text == "y" || text == "yes"

-> detected_git_email
  value = capture("git config user.email 2>/dev/null").strip()
  if value == ""
    nil
  else
    value

-> detected_git_handle
  value = capture("git config github.user 2>/dev/null").strip()
  if value == ""
    value = capture("git config user.name 2>/dev/null").strip().downcase().replace(" ", "-")
  if value == ""
    nil
  else
    value

-> first_existing_path(paths)
  i = 0
  while i < paths.size()
    if File.exists?(paths[i])
      return paths[i]
    i += 1
  nil

-> default_public_key_path
  home = env("HOME") || "."
  first_existing_path([
    File.join(home, ".ssh/id_ed25519.pub"),
    File.join(home, ".ssh/id_ecdsa.pub"),
    File.join(home, ".ssh/id_rsa.pub")
  ])

-> private_key_for_public_key(path)
  if path == nil
    return nil
  if path.ends_with?(".pub")
    path.slice(0, path.size() - 4)
  else
    path

-> default_signing_key_path
  configured = config_value(bit_profile_path(), "public_key_path")
  key = private_key_for_public_key(configured)
  if key != nil && File.exists?(key)
    return key

  public_key = default_public_key_path()
  key = private_key_for_public_key(public_key)
  if key != nil && File.exists?(key)
    return key
  nil

-> file_sha256(path)
  sum = capture("shasum -a 256 " + shell_quote(path) + " 2>/dev/null | awk '{print $1}'").strip()
  if sum == ""
    sum = capture("sha256sum " + shell_quote(path) + " 2>/dev/null | awk '{print $1}'").strip()
  if sum == ""
    nil
  else
    sum

-> ssh_signature_path(path, private_key)
  if private_key == nil || private_key == "" || !File.exists?(private_key)
    return nil
  system("rm -f " + shell_quote(path + ".sig"))
  ok = system("ssh-keygen -Y sign -f " + shell_quote(private_key) + " -n tungsten-bit -q " + shell_quote(path) + " >/dev/null 2>&1")
  if ok && File.exists?(path + ".sig")
    path + ".sig"
  else
    nil

-> ssh_signature_verify(path, signature, public_key)
  if path == nil || signature == nil || signature == "" || public_key == nil || public_key == ""
    return false

  sig_path = capture("mktemp -t tungsten-bit.sig.XXXXXX").strip()
  allowed_path = capture("mktemp -t tungsten-bit.allowed.XXXXXX").strip()
  if sig_path == "" || allowed_path == ""
    return false

  File.write(sig_path, signature)
  File.write(allowed_path, "tungsten-bit " + public_key.strip() + "\n")
  ok = system("ssh-keygen -Y verify -f " + shell_quote(allowed_path) + " -I tungsten-bit -n tungsten-bit -s " + shell_quote(sig_path) + " < " + shell_quote(path) + " >/dev/null 2>&1")
  system("rm -f " + shell_quote(sig_path) + " " + shell_quote(allowed_path))
  ok

-> has_signature_metadata?(bit)
  (bit.signature != nil && bit.signature != "") || (bit.public_key != nil && bit.public_key != "")

-> compact_one_line(text)
  s = text.to_s
  if s.include?("\n")
    s.replace("\n", "\\n")
  else
    s

-> expand_one_line(text)
  s = text.to_s
  if s.include?("\\n")
    s.replace("\\n", "\n")
  else
    s

+ BitDependency
  ro :name
  ro :version
  ro :options
  ro :path
  ro :summary
  ro :sha256
  ro :signature
  ro :public_key
  ro :security_status
  ro :security_risk
  ro :release_type
  ro :published_at

  -> new(@name, @version = ">= 0.0.0", @options = {}, @path = nil, @summary = "", @sha256 = nil, @signature = nil, @public_key = nil, @security_status = nil, @security_risk = nil, @release_type = nil, @published_at = nil)

  -> source
    if @options != nil && @options[:source] != nil
      @options[:source]
    elsif @path != nil
      "local"
    else
      "unknown"

  -> installed?
    installed_at?(bit_home())

  -> installed_at?(root)
    Dir.exists?(install_path(root))

  -> install_path(root = nil)
    base = root || bit_home()
    File.join(File.join(base, @name), @version)

  -> resolved?(version, path, summary)
    BitDependency.new(@name, version, @options, path, summary, @sha256, @signature, @public_key, @security_status, @security_risk, @release_type, @published_at)

+ SourcePolicy
  ro :url
  ro :cooldown_days
  ro :trusted

  -> new(@url, @cooldown_days = 0, @trusted = false)

  -> immediate?
    @trusted == true || @cooldown_days.to_i <= 0

+ BitExecutable
  ro :name
  ro :source
  ro :profile
  ro :native
  ro :opt_level
  ro :cflags
  ro :backend

  -> new(@name, @source, @profile = "", @native = "false", @opt_level = "", @cflags = "", @backend = "")

+ Bitfile
  ro :name
  ro :version
  ro :summary
  ro :license
  ro :source
  ro :source_policies
  ro :tungsten_requirement
  ro :unicode_version
  ro :dependencies
  ro :executables
  ro :assets
  ro :directives
  ro :path

  -> new(name = "unknown", version = "0.0.0", summary = "", license = "", source = nil, dependencies = nil, path = nil, tungsten_requirement = nil, executables = nil, assets = nil, unicode_version = nil)
    @name = name
    @version = version
    @summary = summary
    @license = license
    @source = source || default_bit_source()
    @source_policies = {}
    @source_policies[@source] = SourcePolicy.new(@source, 0, false)
    @tungsten_requirement = tungsten_requirement
    @unicode_version = unicode_version
    @dependencies = dependencies || []
    @executables = executables || []
    @assets = assets || []
    @path = path
    @group_stack = []
    @directives = []

  -> .load(path)
    if !File.exists?(path)
      return nil
    Bitfile.parse(File.read(path), path)

  # Namespaces opt in to strict literal syntax; legacy package declarations keep
  # their existing parser and compatibility behavior.
  -> .parse(content, path = nil, namespaces = nil)
    bitfile = Bitfile.new()
    bitfile.set_path(path)
    if namespaces == nil
      content.split("\n").each ->(line)
        bitfile.apply_line(line)
    else
      BitfileSyntax.statements(content, namespaces).each ->(entry)
        if entry[2] == nil
          bitfile.apply_line(entry[1])
        else
          begin
            statement = entry[1]
            space = 0
            while space < statement.size && statement.byte_at(space) != 32 && statement.byte_at(space) != 9
              space += 1
            method = statement.slice(0, space)
            name = method.slice(entry[2].size + 1, method.size)
            raise "invalid directive name" if !BitfileSyntax.identifier?(name)
            parsed = BitfileLiterals.new(statement.slice(space, statement.size)).arguments
            bitfile.directives.push(BitfileDirective.new(entry[2], name, parsed[0], parsed[1], entry[0]))
          rescue error
            raise "[path || "Bitfile"]:[entry[0]]: [error]"
    bitfile.infer_name_from_path()
    bitfile

  -> .literal_arguments(text)
    BitfileLiterals.new(text).arguments

  -> set_path(path)
    @path = path

  -> source_policy(url = nil)
    key = url || @source
    @source_policies[key] || SourcePolicy.new(key, 0, false)

  -> set_source_policy(url, cooldown_days = 0, trusted = false)
    if url != nil
      @source_policies[url] = SourcePolicy.new(url, cooldown_days.to_i, trusted)

  -> dir
    if @path != nil && @path.ends_with?("/Bitfile")
      return @path.slice(0, @path.size() - 8)
    "."

  -> infer_name_from_path
    if @name == "unknown" && @path != nil
      @name = dir().split("/").last()

  -> current_groups
    groups = []
    i = 0
    while i < @group_stack.size()
      groups.push(@group_stack[i])
      i += 1
    groups

  -> quoted(line, decode_escapes = false)
    n = line.size()
    i = 0
    quote_b = 0
    start = 0
    while i < n
      b = line.byte_at(i)
      if b == 34 || b == 39
        quote_b = b
        start = i + 1
        i += 1
        break
      i += 1
    if quote_b == 0
      return nil

    # Fast path: scan for closing quote without escapes
    j = start
    has_escape = false
    while j < n
      b = line.byte_at(j)
      if b == quote_b
        return line.slice(start, j - start)
      if b == 92
        has_escape = true
        break
      j += 1

    if !has_escape
      return nil

    quote = quote_b == 34 ? "\"" : "'"
    value = line.slice(start, j - start)
    i = j
    while i < n
      c = line.slice(i, 1)
      if c == quote
        return value
      elsif c == "\\" && i + 1 < n
        following = line.slice(i + 1, 1)
        if following == quote || following == "\\"
          value = value + following
          i += 1
        elsif decode_escapes
          if following == "n"
            value += "\n"
          elsif following == "r"
            value += "\r"
          elsif following == "t"
            value += "\t"
          elsif following == "b"
            value += 8.chr
          elsif following == "f"
            value += 12.chr
          elsif following == "/"
            value += "/"
          elsif following == "u"
            cp = BitfileSyntax.hex4(line.slice(i + 2, 4))
            i += 4
            if cp >= 55296 && cp <= 56319
              raise "missing Unicode low surrogate" if line.slice(i + 2, 2) != "\\u"
              low = BitfileSyntax.hex4(line.slice(i + 4, 4))
              raise "invalid Unicode low surrogate" if low < 56320 || low > 57343
              cp = 65536 + (cp - 55296) * 1024 + low - 56320
              i += 6
            elsif cp >= 56320 && cp <= 57343
              raise "unexpected Unicode low surrogate"
            value += cp.chr
          else
            raise "unsupported string escape"
          i += 1
        else
          value = value + c
      else
        value = value + c
      i += 1
    nil

  -> second_quoted(line)
    first = line.index("\"")
    if first == nil
      return nil
    rest = line.slice(first + 1, line.size() - first - 1)
    second = rest.index("\"")
    if second == nil
      return nil
    tail = rest.slice(second + 1, rest.size() - second - 1)
    quoted(tail)

  -> option_tail(line, name)
    marker = name + ":"
    if !line.include?(marker)
      return nil
    mlen = marker.size()
    m0 = marker.byte_at(0)
    n = line.size()
    quote_b = 0
    i = 0
    while i < n
      b = line.byte_at(i)
      if quote_b != 0
        if b == 92
          i += 1
        elsif b == quote_b
          quote_b = 0
      elsif b == 34 || b == 39
        quote_b = b
      elsif b == m0 && i + mlen <= n && line.slice(i, mlen) == marker
        if i == 0
          return line.slice(i + mlen, n - i - mlen).strip()
        prev = line.byte_at(i - 1)
        if prev == 44 || prev == 32 || prev == 9
          return line.slice(i + mlen, n - i - mlen).strip()
      i += 1
    nil

  -> option_value(line, name)
    tail = option_tail(line, name)
    if tail == nil
      return nil
    if tail.starts_with?("\"") || tail.starts_with?("'")
      value = quoted(tail)
      if value == nil
        << "Error: Missing quoted value for " + name
        exit(1)
      return value

    comma = tail.index(",")
    if comma != nil
      tail = tail.slice(0, comma)
    tail.strip()

  -> strip_comment(line)
    if !line.include?("#")
      return line
    n = line.size()
    quote_b = 0
    i = 0
    while i < n
      b = line.byte_at(i)
      if quote_b != 0
        if b == 92
          i += 1
        elsif b == quote_b
          quote_b = 0
      elsif b == 34 || b == 39
        quote_b = b
      elsif b == 35
        if i == 0
          return line.slice(0, i)
        prev = line.byte_at(i - 1)
        if prev == 32 || prev == 9
          return line.slice(0, i)
      i += 1
    line

  -> option_bool(line, name)
    option_value(line, name) == "true"

  -> option_symbol(line, name)
    value = option_value(line, name)
    if value == nil
      return nil
    if value.starts_with?(":")
      return value.slice(1, value.size() - 1)
    value

  -> group_name_from_line(line)
    tail = line.slice(6, line.size() - 6).strip()
    if tail.starts_with?(":")
      tail = tail.slice(1, tail.size() - 1)
    tail.split(" ").first()

  -> parse_tungsten_name(value)
    if value == nil || @name != "unknown"
      return nil

    parts = value.split("-")
    suffix = parts.last()
    if suffix != nil && suffix.split(".").size() == 3
      @name = value.slice(0, value.size() - suffix.size() - 1)
      if @version == "0.0.0"
        @version = suffix
    else
      @name = value

  -> apply_line(raw)
    line = strip_comment(raw).strip()
    if line == "" || line.starts_with?("#")
      return nil

    if line.starts_with?("group ")
      group_name = group_name_from_line(line)
      if group_name != nil && group_name != ""
        @group_stack.push(group_name)
      return nil

    if line == "end"
      if !@group_stack.empty?()
        @group_stack.pop()
      return nil

    value = quoted(line)
    if line.starts_with?("source ")
      if value
        @source = value
        set_source_policy(value, option_value(line, "cooldown") || option_value(line, "cooldown_days") || 0, option_bool(line, "trusted"))
    elsif line.starts_with?("name ")
      @name = value if value
    elsif line.starts_with?("version ")
      @version = value if value
    elsif line.starts_with?("summary ")
      @summary = value if value
    elsif line.starts_with?("license ")
      @license = value if value
    elsif line.starts_with?("tungsten ")
      @tungsten_requirement = value if value
    elsif line.starts_with?("unicode ") || line.starts_with?("unicode_version ")
      @unicode_version = value if value
    elsif line.starts_with?("executable ")
      executable_name = value
      if executable_name != nil
        executable_source = option_value(line, "source")
        if executable_source == nil || executable_source == ""
          executable_source = "lib/" + executable_name + ".w"
        executable_profile = option_value(line, "profile") || ""
        executable_native = option_value(line, "native") || "false"
        executable_opt = option_value(line, "opt_level") || ""
        executable_cflags = option_value(line, "cflags") || ""
        executable_backend = option_value(line, "backend") || ""
        cflags_tail = option_tail(line, "cflags")
        if cflags_tail != nil
          if !cflags_tail.starts_with?("\"") && !cflags_tail.starts_with?("'")
            << "Error: Executable cflags must be a quoted whitespace-separated flag string"
            exit(1)
        @executables.push(BitExecutable.new(executable_name, executable_source, executable_profile, executable_native, executable_opt, executable_cflags, executable_backend))
    elsif line.starts_with?("asset ")
      append_unique(@assets, value) if value
    elsif line.starts_with?("bit ") || line.starts_with?("dependency ")
      dep_name = value
      dep_version = second_quoted(line)
      if dep_version == nil
        dep_version = ">= 0.0.0"
      if dep_name != nil
        dep_path = option_value(line, "path")
        if dep_path != nil && @path != nil && !dep_path.starts_with?("/")
          dep_path = File.join(dir, dep_path)
        dep_source = option_value(line, "source")
        dep_git = option_value(line, "git") || option_value(line, "github")
        dep_groups = current_groups()
        inline_group = option_symbol(line, "group")
        if inline_group != nil && !dep_groups.include?(inline_group)
          dep_groups.push(inline_group)
        if option_bool(line, "optional") && !dep_groups.include?("optional")
          dep_groups.push("optional")
        dep_options = {groups: dep_groups}
        if dep_source != nil
          dep_options[:source] = dep_source
        if dep_git != nil
          dep_options[:git] = dep_git
        if option_bool(line, "trusted")
          dep_options[:trusted] = true
        if option_bool(line, "local")
          dep_options[:local] = true
        cooldown_val = option_value(line, "cooldown")
        if cooldown_val != nil
          dep_options[:cooldown] = cooldown_val
        @dependencies.push(BitDependency.new(dep_name, dep_version, dep_options, dep_path))

  -> find_dependency(name)
    needle = name.to_s
    i = 0
    n = @dependencies.size()
    while i < n
      dep = @dependencies[i]
      if dep.name == needle
        return dep
      i += 1
    nil

+ Lockfile
  ro :dependencies

  -> new(@dependencies = [])

  -> .load(path)
    if File.exists?(path)
      Lockfile.parse(File.read(path))
    else
      Lockfile.empty

  -> .empty
    Lockfile.new([])

  -> .parse(content)
    lockfile = Lockfile.new([])
    parser = Bitfile.new("unknown", "0.0.0", "", "", DEFAULT_REGISTRY)
    lines = content.split("\n")
    li = 0
    ln = lines.size()
    while li < ln
      stripped = lines[li].strip()
      li += 1
      if stripped == "" || stripped.starts_with?("#")
        next

      if stripped.starts_with?("bit ") || stripped.starts_with?("dependency ")
        dep_name = parser.quoted(stripped)
        dep_version = parser.second_quoted(stripped)
        dep_path = parser.option_value(stripped, "path")
        dep_source = parser.option_value(stripped, "source")
        dep_summary = parser.option_value(stripped, "summary")
        dep_sha256 = parser.option_value(stripped, "sha256")
        dep_signature = parser.option_value(stripped, "signature")
        dep_public_key = parser.option_value(stripped, "public_key")
        dep_security_status = parser.option_value(stripped, "security_status")
        dep_security_risk = parser.option_value(stripped, "security_risk")
        dep_release_type = parser.option_value(stripped, "release_type")
        dep_published_at = parser.option_value(stripped, "published_at")
        if dep_source == nil
          if dep_path == nil
            dep_source = "unknown"
          else
            dep_source = "local"
        if dep_version == nil
          dep_version = ">= 0.0.0"
        if dep_summary == nil
          dep_summary = ""
        if dep_name != nil
          sig_str = dep_signature == nil ? "" : expand_one_line(dep_signature)
          pk_str = dep_public_key == nil ? "" : expand_one_line(dep_public_key)
          lockfile.dependencies.push(BitDependency.new(dep_name, dep_version, {source: dep_source}, dep_path, dep_summary, dep_sha256, sig_str, pk_str, dep_security_status, dep_security_risk, dep_release_type, dep_published_at))
      else
        parts = stripped.split(" ")
        if parts.size() >= 2
          lockfile.dependencies.push(BitDependency.new(parts[0], parts[1]))
    lockfile

  -> .generate(resolution)
    lines = []
    i = 0
    n = resolution.size()
    while i < n
      bit = resolution[i]
      line = "bit " + lock_quote(bit.name) + ", " + lock_quote(bit.version) + ", source: " + lock_quote(bit.source)
      if bit.path != nil
        line = line + ", path: " + lock_quote(bit.path)
      if bit.summary != nil && bit.summary != ""
        line = line + ", summary: " + lock_quote(bit.summary)
      if bit.sha256 != nil && bit.sha256 != ""
        line = line + ", sha256: " + lock_quote(bit.sha256)
      if bit.signature != nil && bit.signature != ""
        line = line + ", signature: " + lock_quote(compact_one_line(bit.signature))
      if bit.public_key != nil && bit.public_key != ""
        line = line + ", public_key: " + lock_quote(compact_one_line(bit.public_key))
      if bit.security_status != nil && bit.security_status != ""
        line = line + ", security_status: " + lock_quote(bit.security_status)
      if bit.security_risk != nil && bit.security_risk != ""
        line = line + ", security_risk: " + lock_quote(bit.security_risk)
      if bit.release_type != nil && bit.release_type != ""
        line = line + ", release_type: " + lock_quote(bit.release_type)
      if bit.published_at != nil && bit.published_at != ""
        line = line + ", published_at: " + lock_quote(bit.published_at)
      lines.push(line)
      i += 1
    lines.join("\n")

  -> find_dependency(name)
    needle = name.to_s
    i = 0
    n = @dependencies.size()
    while i < n
      dep = @dependencies[i]
      if dep.name == needle
        return dep
      i += 1
    nil

+ Resolver
  -> new(@bitfile, @lockfile, @allow_prerelease = false)

  -> resolve(bits)
    # BFS: top-level Bitfile deps, then each resolved bit's own Bitfile deps.
    resolved = []
    seen = {}
    if bits == nil
      return resolved
    queue = []
    bits.each -> (bit)
      if bit != nil
        queue.push(bit)
    qi = 0
    while qi < queue.size()
      bit = queue[qi]
      qi += 1
      if bit == nil || seen[bit.name] == true
        next
      seen[bit.name] = true
      one = resolve_one(bit)
      resolved.push(one)
      # Transitive: load the installed/source Bitfile and enqueue its deps.
      child_path = one.path
      if child_path != nil && child_path != ""
        bf_path = nil
        if child_path.ends_with?("Bitfile") && file?(child_path)
          bf_path = child_path
        elsif file?(child_path + "/Bitfile")
          bf_path = child_path + "/Bitfile"
        if bf_path != nil
          begin
            child_bf = Bitfile.load(bf_path)
            if child_bf != nil && child_bf.dependencies != nil
              child_bf.dependencies.each -> (dep)
                if dep != nil && seen[dep.name] != true
                  queue.push(dep)
          rescue err
            # Missing or unreadable nested Bitfile — skip transitive for that node
            nil
    resolved

  -> resolve_one(bit)
    locked = @lockfile.find_dependency(bit.name)
    requested = bit.version
    version = requested
    local = nil
    policy = source_policy_for(@bitfile, bit)
    source_url = source_url_for(@bitfile, bit)

    if locked != nil && version_satisfies?(locked.version, requested)
      if locked.path != nil && (remote_url?(locked.path) || Dir.exists?(locked.path))
        local = locked
      if local == nil
        local = find_allowed(bit.name, "= " + locked.version, true, policy, source_url)
      if local != nil
        version = locked.version

    path = bit.path
    summary = bit.summary
    if path == nil && bit.options != nil && bit.options[:local] == true
      local_path = File.join(File.join(@bitfile.dir(), "bits"), bit.name)
      if Dir.exists?(local_path)
        path = local_path
      else
        tungsten_root = env("TUNGSTEN_ROOT")
        if tungsten_root != nil && tungsten_root.strip != ""
          local_path = File.join(File.join(tungsten_root.strip, "bits"), bit.name)
          if Dir.exists?(local_path)
            path = local_path
      if path == nil
        local_path = File.join(bit_home(), bit.name)
        if Dir.exists?(local_path)
          path = local_path
    if path == nil
      if local == nil
        local = find_allowed(bit.name, requested, @allow_prerelease, policy, source_url)
      if local != nil
        path = local.path
        summary = local.summary
        version = local.version

    if path != nil && !remote_url?(path) && File.exists?(File.join(path, "Bitfile"))
      source_bitfile = Bitfile.load(File.join(path, "Bitfile"))
      if source_bitfile != nil
        if !version_satisfies?(source_bitfile.version, requested)
          return bit.resolved?(requested, nil, summary)
        version = source_bitfile.version
        summary = source_bitfile.summary

    if local != nil
      return BitDependency.new(bit.name, version, local.options, path, summary, local.sha256, local.signature, local.public_key, local.security_status, local.security_risk, local.release_type, local.published_at)
    bit.resolved?(version, path, summary)

  -> find_allowed(name, requirement, allow_prerelease, policy, source_url)
    client = Tungsten:Bit:Registry:Client.new(source_url)
    results = client.versions(name, allow_prerelease)
    results.each -> (candidate)
      if version_satisfies?(candidate.version, requirement) && cooldown_elapsed?(candidate, policy)
        return candidate
    nil

+ WorkerPool
  -> new(@jobs = 1)
    @queue = []

  -> enqueue(&block)
    @queue.push(block)

  -> run
    @queue.each -> (job)
      job.call()

  -> wait
    true

+ BitInstaller
  -> new(@bit, @options = {})

  -> install
    if @bit.path == nil
      return false
    if !safe_install_component?(@bit.name) || !safe_install_component?(@bit.version)
      return false

    root = @options[:install_root] || bit_home()
    FileUtils.mkdir_p(File.join(root, @bit.name))
    dest = @bit.install_path(root)
    if Dir.exists?(dest)
      if @options[:force] != true
        if !remote_url?(@bit.path)
          if valid_installed_bit?(dest)
            update_current_link(root, @bit.name, @bit.version)
            return true
        marker = File.join(dest, ".bit-sha256")
        if @bit.sha256 != nil && @bit.sha256 != "" && File.exists?(marker) && File.read(marker).strip == @bit.sha256
          if valid_installed_bit?(dest)
            update_current_link(root, @bit.name, @bit.version)
            return true
      FileUtils.rm_rf(dest)

    if remote_url?(@bit.path)
      if @bit.sha256 == nil || @bit.sha256 == ""
        return false
      FileUtils.mkdir_p(dest)
      tmp = capture("mktemp -t tungsten-bit.XXXXXX").strip()
      ok = system("curl -fsSL -o " + shell_quote(tmp) + " " + shell_quote(@bit.path))
      if !ok
        FileUtils.rm_rf(dest)
        return false
      if @bit.sha256 != nil && @bit.sha256 != "" && file_sha256(tmp) != @bit.sha256
        FileUtils.rm_rf(dest)
        system("rm -f " + shell_quote(tmp))
        return false
      if has_signature_metadata?(@bit) && !ssh_signature_verify(tmp, @bit.signature, @bit.public_key)
        FileUtils.rm_rf(dest)
        system("rm -f " + shell_quote(tmp))
        return false
      members = capture("tar -tf " + shell_quote(tmp) + " 2>/dev/null").split("\n")
      i = 0
      while i < members.size()
        member = members[i]
        if member != "" && !safe_package_path?(member)
          FileUtils.rm_rf(dest)
          system("rm -f " + shell_quote(tmp))
          return false
        i += 1
      member_types = capture("tar -tvf " + shell_quote(tmp) + " 2>/dev/null | awk '{print substr($1,1,1)}'").split("\n")
      i = 0
      while i < member_types.size()
        if member_types[i] != "" && member_types[i] != "-" && member_types[i] != "d"
          FileUtils.rm_rf(dest)
          system("rm -f " + shell_quote(tmp))
          return false
        i += 1
      ok = system("tar -xf " + shell_quote(tmp) + " -C " + shell_quote(dest))
      system("rm -f " + shell_quote(tmp))
      if !ok
        FileUtils.rm_rf(dest)
        return false
      if !valid_installed_bit?(dest)
        FileUtils.rm_rf(dest)
        return false
      File.write(File.join(dest, ".bit-sha256"), @bit.sha256 + "\n")
      update_current_link(root, @bit.name, @bit.version)
      return true

    FileUtils.cp_r(@bit.path, dest)
    if !valid_installed_bit?(dest)
      FileUtils.rm_rf(dest)
      return false
    update_current_link(root, @bit.name, @bit.version)
    true

  -> valid_installed_bit?(dest)
    bitfile_path = File.join(dest, "Bitfile")
    if !File.exists?(bitfile_path)
      return false
    installed = Bitfile.load(bitfile_path)
    installed != nil && installed.name == @bit.name && installed.version == @bit.version

  -> update_current_link(root, name, version)
    package_root = File.join(root, name)
    current = File.join(package_root, "current")
    if system("test -L " + shell_quote(current))
      system("rm -f " + shell_quote(current))
    if !File.exists?(current)
      system("ln -s " + shell_quote(version) + " " + shell_quote(current) + " 2>/dev/null")

+ BuildConfig
  ro :output
  ro :release
  ro :debug
  ro :native
  ro :cpu
  ro :target
  ro :jobs
  ro :unicode_version

  -> new(output: "build", release: false, debug: false, native: false, cpu: "", target: "", jobs: 1, unicode_version: nil)
    @output = output
    @release = release
    @debug = debug
    @native = native
    @cpu = cpu
    @target = target
    @jobs = jobs
    @unicode_version = unicode_version

  -> output_path
    File.join(@output, "bit")

-> ensure_unicode_tables(bitfile, output_dir = nil)
  return true if bitfile == nil
  u_dir = File.join(tungsten_home(), "unicode")
  Tungsten:Bit:FileUtils.mkdir_p(u_dir)
  u_bin = File.join(u_dir, "unicode_data.bin")
  if !File.exists?(u_bin)
    reg = bitfile.source || default_bit_source()
    if remote_url?(reg)
      url = trim_trailing_slash(reg) + "/unicode/unicode_data.bin"
      system("curl -fsSL --connect-timeout 2 --max-time 5 -o " + shell_quote(u_bin) + " " + shell_quote(url) + " 2>/dev/null")
    else
      local_cand = File.join(reg.replace("file://", ""), "unicode/unicode_data.bin")
      Tungsten:Bit:FileUtils.cp_r(local_cand, u_bin) if File.exists?(local_cand)
    if !File.exists?(u_bin)
      root = env("TUNGSTEN_ROOT") || "."
      script = File.join(root, "scripts/fetch_unicode_data.rb")
      if File.exists?(script)
        system("TUNGSTEN_OFFLINE=1 ruby " + shell_quote(script) + " " + shell_quote(u_dir) + " 2>/dev/null")
  if output_dir != nil && bitfile.unicode_version != nil && bitfile.unicode_version != ""
    out_u_dir = File.join(output_dir, "unicode")
    Tungsten:Bit:FileUtils.mkdir_p(out_u_dir)
    File.write(File.join(out_u_dir, "version"), bitfile.unicode_version + "\n")
    if File.exists?(u_bin)
      Tungsten:Bit:FileUtils.cp_r(u_bin, File.join(out_u_dir, "unicode_data.bin"))
  true

+ Dependencies
  -> .satisfied?(bitfile)
    true

+ Compiler
  ro :elapsed
  ro :command

  -> new(@config)
    @started = clock()
    @compiled = []
    @command = tungsten_compiler_command()
    FileUtils.mkdir_p(@config.output)

  -> available?
    @command != nil && @command != ""

  -> compile(source, output = nil, profile = "", native = "false", opt_level = "", cflags = "", backend = "")
    if !available?
      return false

    out = output
    if out == nil
      name = source.split("/").last
      name = name.slice(0, name.size - 2) if name.ends_with?(".w")
      out = File.join(@config.output, name)
    FileUtils.mkdir_p(path_parent(out))
    @compiled.push(out)
    release = @config.release || (profile == "release" && !@config.debug)
    env_backend = env("TUNGSTEN_BACKEND") || ""
    eff_backend = env_backend != "" ? env_backend : backend
    configured_opt = env("TUNGSTEN_BITS_CLANG_OPT") || ""
    if configured_opt == ""
      configured_opt = env("TUNGSTEN_CLANG_OPT") || ""
    clang_opt = configured_opt
    if clang_opt == "" && (cflags != "" || opt_level != "" || @config.debug || profile == "debug")
      clang_opt = (@config.debug || profile == "debug") && !@config.release ? "-O0" : "-O3"
      cflags.replace("\t", " ").replace("\r", " ").replace("\n", " ").split(" ").each -> (token)
        is_opt = ["-O", "-O0", "-O1", "-O2", "-O3", "-Os", "-Oz", "-Og", "-Ofast", "-O4"].include?(token)
        if token != "" && !((@config.release || @config.debug || opt_level != "") && is_opt)
          clang_opt = clang_opt + " " + shell_quote(token)
      if !@config.release && !@config.debug && opt_level != ""
        clang_opt = clang_opt + " -O" + opt_level
    command = shell_quote(@command) + " compile " + shell_quote(source) + " --out " + shell_quote(out)
    if clang_opt != ""
      command = "TUNGSTEN_CLANG_OPT=" + shell_quote(clang_opt) + " " + command
    if eff_backend == "cinder" || eff_backend == "clang"
      command = "TUNGSTEN_BACKEND=" + shell_quote(eff_backend) + " " + command
    if @config.unicode_version != nil && @config.unicode_version != ""
      command = "TUNGSTEN_UNICODE_VERSION=" + shell_quote(@config.unicode_version) + " " + command
    if eff_backend == "cinder"
      command = command + " --cinder"
    if release
      command = command + " --release"
    if @config.debug || (profile == "debug" && !@config.release)
      command = command + " --debug"
    if @config.target != ""
      command = command + " --target " + shell_quote(@config.target)
    if @config.cpu != ""
      command = command + " --cpu " + shell_quote(@config.cpu)
    if @config.native || (native == "true" && @config.cpu == "" && @config.target == "")
      command = command + " --native"
    system(command)

  -> link
    @elapsed = ((clock() - @started) * 1000).to_i
    true

+ Archive
  ro :path
  ro :size_human
  ro :name
  ro :version
  ro :sha256
  ro :signature
  ro :public_key

  -> new(@path, @size_human = "0B", @name = nil, @version = nil, @sha256 = nil, @signature = nil, @public_key = nil)

+ RegistryResponse
  ro :status
  ro :message

  -> new(@status, @message = "")

+ Packager
  -> new(@bitfile)

  -> pack
    FileUtils.mkdir_p("pkg")
    path = "pkg/" + @bitfile.name + "-" + @bitfile.version + ".bit"
    members = ["Bitfile"]
    conventional_files = [
      "README.md", "README.txt",
      "LICENSE", "LICENSE.md", "LICENSE.txt",
      "LICENSE-MIT", "LICENSE-MIT.md", "LICENSE-MIT.txt",
      "LICENSE-APACHE", "LICENSE-APACHE.md", "LICENSE-APACHE.txt",
      "LICENSE-APACHE-2.0", "LICENSE-APACHE-2.0.md", "LICENSE-APACHE-2.0.txt",
      "COPYING", "COPYING.LESSER",
      "NOTICE", "NOTICE.md", "NOTICE.txt",
      "THIRD_PARTY", "THIRD_PARTY.md", "THIRD_PARTY.txt",
      "COPYRIGHT", "COPYRIGHT.md", "COPYRIGHT.txt"
    ]
    conventional_files.each -> (member)
      append_unique(members, member) if File.exists?(member)

    append_unique(members, "lib") if Dir.exists?("lib")
    append_unique(members, "spec") if Dir.exists?("spec")
    append_unique(members, "commands") if Dir.exists?("commands")

    @bitfile.executables.each -> (executable)
      source = executable.source
      if !source.starts_with?("lib/") && source != "lib"
        unless safe_package_path?(source)
          <! "Executable source must be a package-relative path: " + source.to_s
        unless File.exists?(source)
          <! "Executable source not found: " + source.to_s
        append_unique(members, source)

    packaged_asset_paths(@bitfile).each -> (asset)
      unless safe_package_path?(asset)
        <! "Asset must be a package-relative path: " + asset.to_s
      unless File.exists?(asset)
        <! "Declared asset not found: " + asset.to_s
      append_unique(members, asset)

    cmd = "tar -cf " + shell_quote(path)
    i = 0
    while i < members.size()
      cmd = cmd + " " + shell_quote(members[i])
      i += 1
    ok = system(cmd)
    if !ok
      <! "Failed to pack " + path
    Archive.new(path, file_size_human(path), @bitfile.name, @bitfile.version, file_sha256(path), nil, nil)

+ AuthState
  ro :token

  -> new(@token = nil)

  -> valid?
    @token != nil && @token != ""

  -> header
    "Authorization: Bearer " + @token

  -> registry
    config_value(bit_profile_path(), "registry") || DEFAULT_REGISTRY

  -> handle
    config_value(bit_profile_path(), "handle")

  -> email
    config_value(bit_profile_path(), "email")

  -> public_key_path
    config_value(bit_profile_path(), "public_key_path")

  -> public_key
    config_value(bit_profile_path(), "public_key")

+ Auth
  -> .load
    profile = bit_profile_path()
    credentials = bit_credentials_path()
    token = env("BIT_TOKEN")
    if token == nil || token == ""
      token = env("TUNGSTEN_BITS_TOKEN")
    if token == nil || token == ""
      token = env("TUNGSTEN_BIT_TOKEN")
    if token == nil || token == ""
      token = config_value(credentials, "token")

    AuthState.new(token)

  -> .save_profile(handle, email, public_key_path, public_key, registry = DEFAULT_REGISTRY)
    config_write(bit_profile_path(), {
      registry: registry,
      handle: handle,
      email: email,
      public_key_path: public_key_path,
      public_key: public_key
    })

  -> .save_token(token, registry = DEFAULT_REGISTRY)
    config_write(bit_credentials_path(), {
      registry: registry,
      token: token
    })

+ Registry:Client
  -> new(@url, @auth = nil)

  -> remote?
    remote_url?(@url)

  -> endpoint(path)
    trim_trailing_slash(@url) + path

  -> remote_get(command_path)
    capture("curl -fsSL " + shell_quote(endpoint(command_path)) + " 2>/dev/null")

  -> remote_get_query(command_path, query)
    capture("curl -fsSL --get " + shell_quote(endpoint(command_path)) + " " + query + " 2>/dev/null")

  -> parse_registry_lines(text)
    if text == nil || text.strip() == ""
      return []
    Tungsten:Bit:Lockfile.parse(text).dependencies

  -> parse_response_value(text, key)
    if text == nil
      return nil
    parser = Tungsten:Bit:Bitfile.new()
    text.split("\n").each -> (line)
      stripped = line.strip()
      if stripped.starts_with?(key.to_s + " ")
        return parser.quoted(stripped)
    nil

  -> post_form(command_path, fields)
    cmd = "curl -fsS -X POST "
    fields.each -> (key, value)
      if value != nil && value.to_s != ""
        cmd = cmd + "-F " + shell_quote(key.to_s + "=" + value.to_s) + " "
    cmd = cmd + shell_quote(endpoint(command_path)) + " 2>/dev/null"
    capture(cmd)

  -> signup(handle, email, password, public_key, github_email = nil)
    return Tungsten:Bit:RegistryResponse.new(:error, "remote registry required") unless remote?
    text = post_form("/api/v1/accounts", {
      handle: handle,
      email: email,
      password: password,
      public_key: public_key,
      github_email: github_email
    })
    token = parse_response_value(text, "token")
    if token != nil && token != ""
      return Tungsten:Bit:RegistryResponse.new(:ok, token)
    Tungsten:Bit:RegistryResponse.new(:error, "signup failed")

  -> login(handle_or_email, password)
    return Tungsten:Bit:RegistryResponse.new(:error, "remote registry required") unless remote?
    text = post_form("/api/v1/sessions", {
      handle: handle_or_email,
      password: password
    })
    token = parse_response_value(text, "token")
    if token != nil && token != ""
      return Tungsten:Bit:RegistryResponse.new(:ok, token)
    Tungsten:Bit:RegistryResponse.new(:error, "login failed")

  -> version_exists?(name, version)
    found = find(name, "= " + version.to_s, true)
    found != nil

  -> yank(name, version)
    return Tungsten:Bit:RegistryResponse.new(:error, "remote registry required") unless remote?
    unless @auth != nil && @auth.valid?
      return Tungsten:Bit:RegistryResponse.new(:error, "missing registry token")
    cmd = "curl -fsS -X DELETE "
    cmd = cmd + "-H " + shell_quote(@auth.header) + " "
    cmd = cmd + shell_quote(endpoint("/api/v1/bits/" + name.to_s + "/versions/" + version.to_s + "/yank")) + " 2>/dev/null"
    ok = system(cmd)
    if ok
      Tungsten:Bit:RegistryResponse.new(:ok, "")
    else
      Tungsten:Bit:RegistryResponse.new(:error, "yank failed")

  -> search(query, limit = 25, sort = "relevance")
    if remote?
      q = " --data-urlencode " + shell_quote("q=" + query.to_s)
      q = q + " --data-urlencode " + shell_quote("limit=" + limit.to_s)
      q = q + " --data-urlencode " + shell_quote("sort=" + sort.to_s)
      return parse_registry_lines(remote_get_query("/api/v1/registry/search", q))

    needle = query.to_s.downcase()
    max = limit.to_i
    if max <= 0
      max = 25

    results = []
    local_bitfiles.each -> (path)
      bitfile = Tungsten:Bit:Bitfile.load(path)
      if bitfile != nil
        haystack = (bitfile.name + " " + bitfile.summary).downcase()
        if needle == "" || haystack.include?(needle)
          results.push(Tungsten:Bit:BitDependency.new(bitfile.name, bitfile.version, {}, bitfile.dir, bitfile.summary))

    limited = []
    results.each -> (bit)
      if limited.size() < max
        limited.push(bit)
    limited

  -> versions(name, allow_prerelease = true)
    if remote?
      q = " --data-urlencode " + shell_quote("pre=" + allow_prerelease.to_s)
      path = "/api/v1/registry/bits/" + name.to_s + "/versions"
      return sorted_bits_by_version(parse_registry_lines(remote_get_query(path, q)))

    results = []
    paths = local_bitfiles()
    i = 0
    while i < paths.size()
      path = paths[i]
      bitfile = Tungsten:Bit:Bitfile.load(path)
      if bitfile != nil && bitfile.name == name
        if allow_prerelease || !prerelease?(bitfile.version)
          results.push(Tungsten:Bit:BitDependency.new(bitfile.name, bitfile.version, {}, bitfile.dir, bitfile.summary))
      i += 1
    sorted_bits_by_version(results)

  -> find(name, requirement = ">= 0.0.0", allow_prerelease = false)
    if remote?
      results = versions(name, allow_prerelease)
      results.each -> (bit)
        if version_satisfies?(bit.version, requirement)
          return bit
      return nil

    best = nil
    paths = local_bitfiles()
    i = 0
    while i < paths.size()
      path = paths[i]
      bitfile = Tungsten:Bit:Bitfile.load(path)
      if bitfile != nil && bitfile.name == name && version_satisfies?(bitfile.version, requirement)
        if !allow_prerelease && prerelease?(bitfile.version) && !requirement_allows_prerelease?(requirement)
          i += 1
          next
        bit = Tungsten:Bit:BitDependency.new(bitfile.name, bitfile.version, {}, bitfile.dir, bitfile.summary)
        if best == nil || semver_compare(bit.version, best.version) > 0
          best = bit
      i += 1
    best

  # Scan a local directory registry. Prefer the client URL when it is a
  # filesystem path (Bitfile `source "/path"` or BIT_HOME); otherwise
  # fall back to $BIT_HOME / "bits".
  -> local_registry_root
    if @url != nil && @url != "" && !remote_url?(@url)
      u = "" + @url
      if u.starts_with?("file://")
        u = u.slice(7, u.size() - 7)
      return u
    bit_home()

  -> local_bitfiles
    bitfile_paths_under(local_registry_root())

  -> push(archive, tag: "latest", otp: nil, release_type: "feature")
    if @url.starts_with?("file://")
      dest = @url.slice(7, @url.size() - 7)
    elsif @url.starts_with?("/")
      dest = @url
    else
      unless remote?
        return Tungsten:Bit:RegistryResponse.new(:error, "unsupported registry URL")
      unless @auth != nil && @auth.valid?
        return Tungsten:Bit:RegistryResponse.new(:error, "missing registry token")

      cmd = "curl -fsS -X POST "
      cmd = cmd + "-H " + shell_quote(@auth.header) + " "
      cmd = cmd + "-F " + shell_quote("name=" + archive.name.to_s) + " "
      cmd = cmd + "-F " + shell_quote("version=" + archive.version.to_s) + " "
      cmd = cmd + "-F " + shell_quote("tag=" + tag.to_s) + " "
      cmd = cmd + "-F " + shell_quote("release_type=" + release_type.to_s) + " "
      cmd = cmd + "-F " + shell_quote("sha256=" + archive.sha256.to_s) + " "
      if archive.signature != nil
        cmd = cmd + "-F " + shell_quote("signature=" + archive.signature.to_s) + " "
      if archive.public_key != nil
        cmd = cmd + "-F " + shell_quote("public_key=" + archive.public_key.to_s) + " "
      if otp != nil
        cmd = cmd + "-F " + shell_quote("otp=" + otp.to_s) + " "
      cmd = cmd + "-F " + shell_quote("archive=@" + archive.path) + " "
      cmd = cmd + shell_quote(endpoint("/api/v1/bits"))
      ok = system(cmd)
      if ok
        return Tungsten:Bit:RegistryResponse.new(:ok, "")
      return Tungsten:Bit:RegistryResponse.new(:error, "remote registry rejected the publish")

    Tungsten:Bit:FileUtils.mkdir_p(dest)
    ok = system("cp " + shell_quote(archive.path) + " " + shell_quote(dest + "/"))
    if ok && archive.sha256 != nil
      File.write(dest + "/" + archive.name.to_s + "-" + archive.version.to_s + ".sha256", archive.sha256 + "\n")
    if ok && archive.signature != nil
      File.write(dest + "/" + archive.name.to_s + "-" + archive.version.to_s + ".sig", archive.signature)
    if ok
      Tungsten:Bit:RegistryResponse.new(:ok, "")
    else
      Tungsten:Bit:RegistryResponse.new(:error, "could not copy archive into registry")

+ JSON
  -> .encode(value)
    value.to_s
