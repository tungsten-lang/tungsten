# rung spec: parsers, the registry, staging, the integrator's reply format,
# and whole ladders run against a fake registry of shell "models" (echo,
# grep, sleep), so it runs offline in a few seconds.
#
# spec: compiled -- rung spawns processes (Process is compiled-only) and
# parses its CLI with Argon (compiled option-parser lowering).
#
# Run from the repo root:
#   BIT_HOME=$PWD/bits bin/tungsten bits/tungsten-rung/spec/rung_spec.w

use spec
use ../lib/rung

# ---- fixtures ----------------------------------------------------------------------------

-> spec_tmp_root
  base = Env.get("TMPDIR")
  base = "/tmp" if rung_blank?(base)
  base = base.slice(0, base.size - 1) if base.ends_with?("/")
  base + "/rung-spec-" + rung_ms.to_s

SPEC_DIR = spec_tmp_root
rung_mkdir(SPEC_DIR)

FAKE_INTEGRATOR = <<~EOT
  #!/bin/sh
  # Fake integrator: accepts every "IMPROVE by NAME" line in the new answers
  # and appends "accepted NAME" to the state.
  p="$1"
  state=$(awk '/^# Current state/{f=1;next} /^# New answers/{f=0} f' "$p" | sed '/^$/d' | grep -v '^(empty')
  new=$(awk '/^# New answers/{f=1;next} /^# What to do/{f=0} f' "$p")
  credit=$(printf '%s\n' "$new" | sed -n 's/.*IMPROVE by \([a-z0-9:._-]*\).*/\1/p' | sort -u | paste -sd, - | sed 's/,/, /g')
  if [ -n "$credit" ]; then
    printf '<rung-state>\n'
    [ -n "$state" ] && printf '%s\n' "$state"
    for c in $(printf '%s' "$credit" | tr -d ' ' | tr ',' ' '); do printf 'accepted %s\n' "$c"; done
    printf '</rung-state>\n<rung-verdict>\nimproved: yes\ncredit: %s\nchanged: accepted %s\nverify:\n- the claim from %s\n</rung-verdict>\n' "$credit" "$credit" "$credit"
  else
    printf 'Nothing to merge.\n<rung-state>\n</rung-state>\n<rung-verdict>\nimproved: no\ncredit: none\nchanged: nothing\nverify:\n</rung-verdict>\n'
  fi
EOT

FAKE_REGISTRY = <<~EOT
  # Fake models for the rung spec: plain shell, no network. builtins = false
  # drops the real CLIs, so nothing here can reach a real model.
  builtins = false

  [defaults]
  models = ["alpha", "beta | gamma"]
  integrator = "integ"
  timeout = 30
  retries = 0
  retry_wait = 0
  max_rounds = 5
  guard = ""

  [providers.fake]
  concurrency = 2

  [models.alpha]
  command = "echo run >> {{DIR}}/alpha.count; if grep -q 'accepted alpha' {prompt_file}; then echo 'alpha: nothing new'; else echo 'IMPROVE by alpha'; fi"

  [models.beta]
  command = "if grep -q 'accepted beta' {prompt_file}; then echo 'beta: nothing new'; else echo 'IMPROVE by beta'; fi"

  [models.gamma]
  command = "echo 'gamma: nothing new'"

  [models.integ]
  command = "sh {{DIR}}/fake_integrator.sh {prompt_file}"

  [models.broken]
  command = "echo 'Error: rate limit exceeded' >&2; exit 1"

  [models.nologin]
  command = "echo 'Not signed in' >&2; exit 1"

  [models.slow]
  command = "sleep 30"
  timeout = 1

  [models.filer]
  command = "echo 'IMPROVE by filer' > {answer_file}; echo 'progress noise'"
  answer = "file"

  [models.flaky]
  command = "if [ -e {{DIR}}/flaky.flag ]; then echo 'IMPROVE by flaky'; else touch {{DIR}}/flaky.flag; echo 'HTTP 429 Too Many Requests' >&2; exit 1; fi"

  [models.quota]
  command = "echo run >> {{DIR}}/quota.count; echo \"You've hit your weekly limit · resets Nov 1\"; exit 1"

  [models.retired]
  command = "echo 'Claude Code doesn'\\''t recognize the model \"x:cloud\"' >&2; echo 'API Error: 410 x:0731 was retired on September 25, 2026.'; echo 'Error: exit status 1' >&2; exit 1"

  [models.noisy]
  command = "echo 'Claude Code doesn'\\''t recognize the model \"y:cloud\"' >&2; echo 'Error: connection reset by peer' >&2; echo 'Error: exit status 1' >&2; exit 1"

  [models.delta]
  command = "echo run >> {{DIR}}/delta.count; echo 'IMPROVE by delta'"

  [models.gate]
  command = "if [ -e {{DIR}}/gate.open ]; then sh {{DIR}}/fake_integrator.sh {prompt_file}; else echo \"You've hit your weekly limit · resets Nov 1 at 2pm\"; exit 1; fi"

  [models.lister]
  command = "ls -R . > /dev/null; cat notes/a.md; cat src/x.w"

  [models."fake:*"]
  command = "sleep 1; printf 'IMPROVE by fake:%s\\n' {model}"
  provider = "fake"

  [providers.share]
  concurrency = 2
  shared = true

  [models."share:*"]
  command = "sleep 1; printf 'IMPROVE by share:%s\\n' {model}"

  [providers.pool]
  api_key_env = "RUNG_SPEC_API_KEY"
  api_credits_first = true
  api_fallback = true
  api_keys = ["spec-key-1-empty", "spec-key-2-good"]

  [models.pooled]
  provider = "pool"
  api_flags = "--api-mode"
  fallback_flags = "--sub-mode"
  staged_tools = "Read,Glob,Grep"
  command = "printf '%s|%s|%s\\n' \"${RUNG_SPEC_API_KEY:-UNSET}\" {auth_flags} {tools} >> {{DIR}}/pool.trace; case \"$RUNG_SPEC_API_KEY\" in *-empty) echo 'API Error: 400 Your credit balance is too low to access the Anthropic API.' >&2; exit 1 ;; esac; echo \"IMPROVE by pooled\""

  [providers.exhaust]
  api_key_envs = ["RUNG_SPEC_API_KEY", "RUNG_SPEC_API_KEY_ALT"]
  api_credits_first = true
  api_fallback = true
  api_keys = ["spec-key-a-empty", "spec-key-b-monthly"]

  [models.fallbacker]
  provider = "exhaust"
  api_flags = "--api-mode"
  fallback_flags = "--sub-mode"
  command = "printf '%s|%s|%s\\n' \"${RUNG_SPEC_API_KEY:-UNSET}\" \"${RUNG_SPEC_API_KEY_ALT:-UNSET}\" {auth_flags} >> {{DIR}}/fallback.trace; if [ \"$RUNG_SPEC_API_KEY\" = 'spec-key-a-empty' ]; then echo 'Your credit balance is too low' >&2; exit 1; elif [ \"$RUNG_SPEC_API_KEY\" = 'spec-key-b-monthly' ]; then echo 'no monthly credits remaining' >&2; exit 1; elif [ -n \"$RUNG_SPEC_API_KEY\" ] || [ -n \"$RUNG_SPEC_API_KEY_ALT\" ]; then echo 'unexpected key' >&2; exit 1; fi; echo 'IMPROVE by fallbacker'"
EOT

rung_write(SPEC_DIR + "/fake_integrator.sh", FAKE_INTEGRATOR)
SPEC_CONFIG = SPEC_DIR + "/models.toml"
rung_write(SPEC_CONFIG, rung_replace(FAKE_REGISTRY, "{{DIR}}", SPEC_DIR))

-> spec_prompt(name, text)
  p = SPEC_DIR + "/" + name
  rung_write(p, text)
  p

-> spec_run(args)
  rung_main(args + ["--config", SPEC_CONFIG, "--quiet"])

-> spec_step(run_dir, name)
  rung_json_read(run_dir + "/steps/" + name + "/step.json")

-> spec_count_lines(p)
  rung_lines(rung_read(p)).size

SPEC_TOML = <<~EOT
  # c
  [defaults]
  models = ["a", 'b | c',
    "d"]  # trailing
  timeout = 1_200
  flag = true
  [models."ollama:*"]
  command = 'say "hi" # not a comment'
  esc = "a\tb\"c"
  multi = '''
  line1
  line2'''
EOT

# ---- parsers ----------------------------------------------------------------------------

describe "rung prompt files" ->
  it "splits front matter from the task" ->
    pf = rung_parse_prompt_file("---\nmodels: codex, ollama:a | ollama:b, claude\nintegrator: claude\nmax_rounds: 3\nstage:\n  - README.md\n  - \"src/*.w\"\ndeliverable: |\n  Line one.\n  Line two.\n---\n# Bound the sum\n\nProve it.\n")
    f = pf["front"]
    expect(f["integrator"]).to eq("claude")
    expect(f["max_rounds"]).to eq("3")
    expect(f["stage"].size).to eq(2)
    expect(f["stage"][1]).to eq("src/*.w")
    expect(f["deliverable"]).to eq("Line one.\nLine two.")
    expect(pf["body"]).to eq("# Bound the sum\n\nProve it.\n")
    expect(rung_task_title(pf["body"], "x")).to eq("Bound the sum")

  it "reads a prompt without front matter" ->
    pf = rung_parse_prompt_file("Just the task.\n")
    expect(pf["front"].keys.size).to eq(0)
    expect(pf["body"]).to eq("Just the task.\n")

  it "parses inline lists and reports unknown keys" ->
    pf = rung_parse_prompt_file("---\nfiles: \[a.md, 'b c.md'\]\nmodles: codex\n---\nTask\n")
    expect(pf["front"]["files"].size).to eq(2)
    expect(pf["front"]["files"][1]).to eq("b c.md")
    expect(rung_unknown_front_keys(pf["front"])).to eq(["modles"])

  it "parses ladders with parallel groups" ->
    l = rung_parse_ladder("codex, ollama:a | ollama:b|ollama:c ,claude")
    expect(l.size).to eq(3)
    expect(l[1]).to eq(["ollama:a", "ollama:b", "ollama:c"])
    l2 = rung_parse_ladder(["alpha", "beta | gamma"])
    expect(l2[1]).to eq(["beta", "gamma"])
    expect(rung_ladder_models(l)).to eq(["codex", "ollama:a", "ollama:b", "ollama:c", "claude"])

describe "rung command line" ->
  it "parses options, groups and flags, and leaves unset options nil" ->
    o = rung_cli(["task.md", "-m", "codex,ollama:a|ollama:b", "--no-guard", "-r", "0", "-n"])
    expect(o["args"]).to eq(["task.md"])
    expect(o["models"]).to eq(["codex", "ollama:a|ollama:b"])
    expect(o["no_guard"]).to eq(true)
    expect(o["dry_run"]).to eq(true)
    expect(o["max_rounds"]).to eq(0)
    plain = rung_cli(["task.md"])
    expect(plain["out"]).to be_nil
    expect(plain["timeout"]).to be_nil
    expect(plain["integrator"]).to be_nil
    expect(plain["max_rounds"]).to be_nil
    expect(plain["resume"]).to be_nil
    expect(plain["config"]).to be_nil

  it "puts the run directory beside the prompt file by default" ->
    p = spec_prompt("where.md", "---\nmodels: gamma\nmax_rounds: 1\n---\nTask seven.\n")
    expect(spec_run([p, "--dry-run"])).to eq(0)
    runs = rung_children(SPEC_DIR + "/where.rung")
    expect(runs.size).to eq(1)
    expect(runs[0].size).to eq(15)
    expect(File.exist?(SPEC_DIR + "/where.rung/" + runs[0] + "/plan.md")).to eq(true)

describe "rung TOML subset" ->
  it "parses tables, quoted keys, strings, numbers, booleans and arrays" ->
    t = rung_toml_parse(SPEC_TOML)
    expect(t["defaults"]["models"]).to eq(["a", "b | c", "d"])
    expect(t["defaults"]["timeout"]).to eq(1200)
    expect(t["defaults"]["flag"]).to eq(true)
    expect(t["models"]["ollama:*"]["command"]).to eq("say \"hi\" # not a comment")
    expect(t["models"]["ollama:*"]["esc"]).to eq("a\tb\"c")
    expect(t["models"]["ollama:*"]["multi"]).to eq("line1\nline2")

  it "round-trips the built-in registry through rung config" ->
    reg = rung_builtin_registry
    back = rung_toml_parse(rung_registry_toml(reg))
    expect(back["models"]["codex"]["command"]).to eq(reg["models"]["codex"]["command"])
    expect(back["models"]["ollama:*"]["default_tag"]).to eq("cloud")
    expect(back["defaults"]["models"]).to eq(["codex", "agy", "grok", "carbon", "fable", "claude"])

  it "rejects malformed input with a line number" ->
    msg = ""
    begin
      rung_toml_parse("\[defaults\]\ntimeout = soon\n")
    rescue e
      msg = "[e]"
    expect(msg.index("line 2") != nil).to eq(true)

# ---- registry ----------------------------------------------------------------------------

describe "rung registry" ->
  it "resolves ollama models through the pattern entry" ->
    reg = rung_builtin_registry
    e = rung_resolve_model(reg, "ollama:glm-5.3")
    expect(e["model"]).to eq("glm-5.3:cloud")
    expect(e["provider"]).to eq("ollama")
    expect(e["concurrency"]).to eq(3)
    e2 = rung_resolve_model(reg, "ollama:qwen4:local")
    expect(e2["model"]).to eq("qwen4:local")
    cmd = rung_render_command(e, {"prompt_file" => "/r/p.md", "workdir" => "/r/w", "answer_file" => "/r/a.md", "timeout" => 60})
    expect(cmd).to eq("ollama launch claude --model 'glm-5.3:cloud' -- -p --permission-mode plan < '/r/p.md'")

  it "keeps the standing ladder's read-only modes" ->
    reg = rung_builtin_registry
    expect(rung_resolve_model(reg, "codex")["command"].index("-s read-only") != nil).to eq(true)
    expect(rung_resolve_model(reg, "codex")["answer"]).to eq("file")
    expect(rung_resolve_model(reg, "claude")["command"].index("--permission-mode plan") != nil).to eq(true)
    expect(rung_resolve_model(reg, "grok")["command"].index("--permission-mode dontAsk --no-subagents") != nil).to eq(true)
    expect(rung_resolve_model(reg, "muse")["command"].index("--workspace {workdir}") != nil).to eq(true)
    expect(rung_resolve_model(reg, "codex")["concurrency"]).to eq(1)
    expect(rung_resolve_model(reg, "codex")["shared"]).to eq(false)
    expect(rung_resolve_model(reg, "ollama:glm-5.3")["shared"]).to eq(true)

  it "merges a user file over the built-ins key by key" ->
    reg = rung_builtin_registry
    rung_merge_registry(reg, rung_toml_parse("\[models.codex\]\ntimeout = 99\n\[providers.codex\]\nconcurrency = 2\n"))
    e = rung_resolve_model(reg, "codex")
    expect(e["timeout"]).to eq(99)
    expect(e["concurrency"]).to eq(2)
    expect(e["command"].index("codex exec") != nil).to eq(true)

  it "takes \[defaults\] from the user file, and drops the built-ins on builtins = false" ->
    loaded = rung_load_registry(SPEC_CONFIG)
    reg = loaded["registry"]
    expect(loaded["loaded"]).to eq(true)
    expect(rung_default(reg, "integrator")).to eq("integ")
    expect(rung_default(reg, "guard")).to eq("")
    expect(rung_default(reg, "retries")).to eq(0)
    expect(rung_default(reg, "stage_max_files")).to eq(200)
    expect(reg["models"]["claude"]).to be_nil
    expect(reg["providers"]["ollama"]).to be_nil
    expect(rung_resolve_model(reg, "fake:x")["concurrency"]).to eq(2)

  it "quotes substituted paths for the shell" ->
    e = {"command" => "cat {prompt_file} > {answer_file}", "model" => "m"}
    cmd = rung_render_command(e, {"prompt_file" => "/a b/it's.md", "workdir" => "/w", "answer_file" => "/o.md", "timeout" => 5})
    expect(cmd).to eq("cat '/a b/it'\\''s.md' > '/o.md'")

  it "refuses unknown models" ->
    msg = ""
    begin
      rung_resolve_model(rung_builtin_registry, "gpt-nobody")
    rescue e
      msg = "[e]"
    expect(msg.index("unknown model 'gpt-nobody'") != nil).to eq(true)

  it "finds unknown placeholders" ->
    expect(rung_unknown_placeholders("x {prompt_file} {promt} ${HOME} {model} {auth_flags} {tools}")).to eq(["promt"])

  it "renders token-efficient Claude flags for API and fallback modes, and redacts keys in rung config" ->
    reg = rung_builtin_registry
    e = rung_resolve_model(reg, "claude")
    cmd_api = rung_render_command(e, {"prompt_file" => "/r/p.md", "workdir" => "/r/w", "answer_file" => "/r/a.md", "timeout" => 60, "auth_flags" => e["api_flags"], "tools" => ""})
    expect(cmd_api.index("claude --bare -p") != nil).to eq(true)
    expect(cmd_api.index("--no-session-persistence") != nil).to eq(true)
    expect(cmd_api.index("--disable-slash-commands") != nil).to eq(true)
    expect(cmd_api.index("--exclude-dynamic-system-prompt-sections") != nil).to eq(true)
    expect(cmd_api.index("--tools ''") != nil).to eq(true)
    cmd_sub = rung_render_command(e, {"prompt_file" => "/r/p.md", "workdir" => "/r/w", "answer_file" => "/r/a.md", "timeout" => 60, "auth_flags" => e["fallback_flags"], "tools" => e["staged_tools"]})
    expect(cmd_sub.index("claude --strict-mcp-config -p") != nil).to eq(true)
    expect(cmd_sub.index("--bare") == nil).to eq(true)
    expect(cmd_sub.index("--tools 'Read,Glob,Grep'") != nil).to eq(true)
    # key file + inline key pool + redaction in rung config
    kf = SPEC_DIR + "/test.keys"
    rung_write(kf, "# comment\n\nfile-key-1\nfile-key-2\n")
    rung_merge_registry(reg, rung_toml_parse("\[providers.claude\]\napi_keys = \[\"secret-inline-1\", \"secret-inline-2\"\]\napi_key_file = \"" + kf + "\"\n\[providers.codex\]\napi_keys = \[\"openai-secret-1\"\]\n"))
    auth = rung_provider_auth(reg, "claude")
    expect(auth["env"]).to eq("ANTHROPIC_API_KEY")
    expect(auth["envs"]).to eq(["ANTHROPIC_API_KEY"])
    expect(auth["keys"]).to eq(["secret-inline-1", "secret-inline-2", "file-key-1", "file-key-2"])
    expect(auth["fallback"]).to eq(true)
    cauth = rung_provider_auth(reg, "codex")
    expect(cauth["envs"]).to eq(["CODEX_API_KEY", "OPENAI_API_KEY"])
    expect(cauth["keys"]).to eq(["openai-secret-1"])
    dumped = rung_registry_toml(reg)
    expect(dumped.index("secret-inline-1") == nil).to eq(true)
    expect(dumped.index("secret-inline-2") == nil).to eq(true)
    expect(dumped.index("openai-secret-1") == nil).to eq(true)
    expect(dumped.index("2 inline keys configured (redacted)") != nil).to eq(true)
    expect(dumped.index("1 inline key configured (redacted)") != nil).to eq(true)

  it "layers local user API keys underneath an explicit -c project config unless builtins = false" ->
    xdg = SPEC_DIR + "/xdg-test"
    user_cfg = xdg + "/rung/models.toml"
    rung_write(user_cfg, "\[providers.claude\]\napi_keys = \[\"local-ant-1\", \"local-ant-2\"\]\n\[providers.codex\]\napi_keys = \[\"local-oai-1\"\]\n")
    proj_cfg = SPEC_DIR + "/project-models.toml"
    rung_write(proj_cfg, "\[defaults\]\nmodels = \[\"codex\", \"claude\"\]\n\[models.codex\]\ntimeout = 777\n")
    had_xdg = Env.key?("XDG_CONFIG_HOME")
    prev_xdg = had_xdg ? Env.get("XDG_CONFIG_HOME") : nil
    begin
      Env.set("XDG_CONFIG_HOME", xdg)
      loaded = rung_load_registry(proj_cfg)
      reg = loaded["registry"]
      expect(loaded["user_config"]).to eq(user_cfg)
      expect(rung_default(reg, "models")).to eq(["codex", "claude"])
      expect(rung_resolve_model(reg, "codex")["timeout"]).to eq(777)
      expect(rung_provider_auth(reg, "claude")["keys"]).to eq(["local-ant-1", "local-ant-2"])
      expect(rung_provider_auth(reg, "codex")["keys"]).to eq(["local-oai-1"])
      # builtins = false must stay completely isolated from user_cfg
      isolated = rung_load_registry(SPEC_CONFIG)
      expect(isolated["user_config"]).to eq("")
      expect(rung_provider_auth(isolated["registry"], "claude")).to be_nil
    ensure
      if had_xdg
        Env.set("XDG_CONFIG_HOME", prev_xdg)
      else
        Env.delete("XDG_CONFIG_HOME")

# ---- staging -----------------------------------------------------------------------------

describe "rung staging" ->
  it "matches segments with * and ?" ->
    expect(rung_fnmatch("*.md", "a.md")).to eq(true)
    expect(rung_fnmatch("*.md", "a.mdx")).to eq(false)
    expect(rung_fnmatch("a?c*", "abcdef")).to eq(true)
    expect(rung_fnmatch("a?c", "ac")).to eq(false)

  it "resolves globs, directories and ** relative to the prompt" ->
    d = SPEC_DIR + "/stagecase"
    rung_write(d + "/notes/a.md", "note a\n")
    rung_write(d + "/notes/b.txt", "note b\n")
    rung_write(d + "/src/x.w", "x = 1\n")
    rung_write(d + "/src/deep/y.w", "y = 2\n")
    rung_write(d + "/src/.hidden.w", "h\n")
    items = rung_resolve_stage(d, ["notes/*.md", "src/**/*.w"], 100, 100000)
    rels = []
    items.each -> (it)
      rels.push(it["rel"])
    expect(rels).to eq(["notes/a.md", "src/deep/y.w", "src/x.w"])
    items2 = rung_resolve_stage(d, ["src"], 100, 100000)
    expect(items2.size).to eq(2)

  it "refuses patterns that match nothing and oversized sets" ->
    d = SPEC_DIR + "/stagecase"
    msg = ""
    begin
      rung_resolve_stage(d, ["nope/*.md"], 100, 100000)
    rescue e
      msg = "[e]"
    expect(msg.index("matches no files") != nil).to eq(true)
    msg2 = ""
    begin
      rung_resolve_stage(d, ["src"], 1, 100000)
    rescue e
      msg2 = "[e]"
    expect(msg2.index("exceed the limit") != nil).to eq(true)

# ---- the integrator's reply -----------------------------------------------------------------

describe "rung integration replies" ->
  it "parses the state and the verdict" ->
    r = rung_parse_integration("Some preamble.\n<rung-state>\n# Answer\nx = 2\n</rung-state>\n<rung-verdict>\n- **improved:** yes\ncredit: codex, `grok`, nobody\nchanged: fixed the bound\nverify:\n- the constant 3\n- the base case\n</rung-verdict>\n", ["codex", "grok"])
    expect(r["improved"]).to eq(true)
    expect(r["state"]).to eq("# Answer\nx = 2")
    expect(r["credit"]).to eq(["codex", "grok"])
    expect(r["changed"]).to eq("fixed the bound")
    expect(r["verify"]).to eq(["the constant 3", "the base case"])

  it "credits a lone model and keeps the state on a contentless yes" ->
    r = rung_parse_integration("<rung-state>\nS\n</rung-state>\n<rung-verdict>\nimproved: yes\ncredit: none\nchanged: c\nverify: none\n</rung-verdict>", ["agy"])
    expect(r["credit"]).to eq(["agy"])
    expect(r["verify"].size).to eq(0)
    r2 = rung_parse_integration("<rung-state>\n</rung-state>\n<rung-verdict>\nimproved: yes\n</rung-verdict>", ["agy"])
    expect(r2["improved"]).to eq(false)
    expect(r2["notes"].size).to eq(1)

  it "returns nil without a verdict block" ->
    expect(rung_parse_integration("just prose", ["a"])).to be_nil

  it "fills prompt templates in one pass" ->
    expect(rung_fill("{{A}} and {{B}} {{C}}", {"A" => "{{B}}", "B" => "b"})).to eq("{{B}} and b {{C}}")

  it "writes generic model prompts" ->
    p = rung_model_prompt({"task" => "Do X.", "deliverable" => "", "state" => "", "round" => 1, "step" => 2, "rels" => ["a.md"]})
    expect(p.index("Do X.") != nil).to eq(true)
    expect(p.index("No model has answered yet") != nil).to eq(true)
    expect(p.index("read-only copies of the staged files (a.md)") != nil).to eq(true)
    expect(p.index("round 1, step 2") != nil).to eq(true)
    expect(p.index("The rung before yours") == nil).to eq(true)

  it "shows the rung before, clipped at whole lines" ->
    long = ""
    i = 0
    while i < 4000
      long = long + "line " + i.to_s + " of a long answer\n"
      i += 1
    prev = {"round" => 2, "step" => 3, "answers" => [["m1", long]], "verdict" => "improved: no\n"}
    p = rung_model_prompt({"task" => "Do X.", "deliverable" => "", "state" => "S", "round" => 2, "step" => 4, "rels" => [], "prev" => prev})
    expect(p.index("# The rung before yours (round 2, step 3)") != nil).to eq(true)
    expect(p.index("## Answer from m1\n\nline 0 of a long answer") != nil).to eq(true)
    expect(p.index("line 3999 of a long answer") == nil).to eq(true)
    expect(p.index("\[… cut here: the answer is ") != nil).to eq(true)
    expect(p.index("improved: no") != nil).to eq(true)
    expect(rung_prev_clip("short\n")).to eq("short")
    expect(rung_previous_block({"round" => 1, "step" => 1, "answers" => [], "verdict" => ""})).to eq("")

# ---- whole ladders against the fake registry ------------------------------------------------

describe "rung ladders" ->
  it "plans with --dry-run, then runs to a plateau with --resume" ->
    p = spec_prompt("plateau.md", "---\nmodels: alpha, beta | gamma\n---\n# Fake task\n\nSay something.\n")
    out = SPEC_DIR + "/run-plateau"
    expect(spec_run([p, "--out", out, "--dry-run"])).to eq(0)
    expect(File.exist?(out + "/plan.md")).to eq(true)
    expect(File.exist?(out + "/steps/r01-s01-alpha/calls/alpha/prompt.md")).to eq(true)
    expect(File.exist?(out + "/steps/r01-s01-alpha/calls/alpha/answer.md")).to eq(false)
    expect(rung_json_read(out + "/status.json")["state"]).to eq("planned")
    plan = rung_json_read(out + "/rung.json")
    expect(plan["integrator"]).to eq("integ")
    expect(plan["guard"]).to eq("")
    expect(plan["ladder"]).to eq([["alpha"], ["beta", "gamma"]])
    expect(spec_run(["--resume", out])).to eq(0)
    st = rung_json_read(out + "/status.json")
    expect(st["state"]).to eq("finished")
    expect(st["stop"]).to eq("plateau: no step improved the state in round 2")
    expect(st["steps"]).to eq(4)
    state = rung_read(out + "/state.md")
    expect(state).to eq("accepted alpha\naccepted beta\n")
    s2 = spec_step(out, "r01-s02-beta+gamma")
    expect(s2["improved"]).to eq(true)
    expect(s2["credit"]).to eq(["beta"])
    expect(s2["calls"].size).to eq(2)
    expect(spec_step(out, "r02-s01-alpha")["improved"]).to eq(false)
    report = rung_read(out + "/report.md")
    expect(report.index("| 1 | 1 | alpha | accepted alpha |") != nil).to eq(true)
    expect(report.index("| 2 | 1 | beta | accepted beta |") != nil).to eq(true)
    expect(report.index("plateau") != nil).to eq(true)
    expect(report.index("- the claim from beta") != nil).to eq(true)
    expect(File.exist?(out + "/steps/r01-s01-alpha/integrate/prompt.md")).to eq(true)
    expect(File.exist?(out + "/lock.json")).to eq(false)
    expect(spec_count_lines(SPEC_DIR + "/alpha.count")).to eq(2)
    # each rung sees the rung before it: its own answer and the integrator's verdict
    a1 = rung_read(out + "/steps/r01-s01-alpha/calls/alpha/prompt.md")
    expect(a1.index("The rung before yours") == nil).to eq(true)
    b1 = rung_read(out + "/steps/r01-s02-beta+gamma/calls/beta/prompt.md")
    expect(b1.index("# The rung before yours (round 1, step 1)") != nil).to eq(true)
    expect(b1.index("## Answer from alpha\n\nIMPROVE by alpha") != nil).to eq(true)
    expect(b1.index("## The integrator's verdict on it\n\nimproved: yes") != nil).to eq(true)
    expect(b1.index("Referee it first") != nil).to eq(true)
    a2 = rung_read(out + "/steps/r02-s01-alpha/calls/alpha/prompt.md")
    expect(a2.index("# The rung before yours (round 1, step 2)") != nil).to eq(true)
    expect(a2.index("## Answer from beta\n\nIMPROVE by beta") != nil).to eq(true)
    expect(a2.index("## Answer from gamma\n\ngamma: nothing new") != nil).to eq(true)

  it "resumes after max rounds and after an interrupted step without redoing finished calls" ->
    p = spec_prompt("resume.md", "---\nmodels: alpha, beta\n---\nTask two.\n")
    out = SPEC_DIR + "/run-resume"
    rung_rm_rf(SPEC_DIR + "/alpha.count")
    expect(spec_run([p, "--out", out, "--max-rounds", "1"])).to eq(0)
    expect(rung_json_read(out + "/status.json")["stop"]).to eq("reached max rounds (1)")
    expect(spec_run(["--resume", out, "--max-rounds", "4"])).to eq(0)
    st = rung_json_read(out + "/status.json")
    expect(st["stop"]).to eq("plateau: no step improved the state in round 2")
    expect(st["steps"]).to eq(4)
    expect(spec_count_lines(SPEC_DIR + "/alpha.count")).to eq(2)
    # lose the last step's record, as if rung died while integrating
    File.delete(out + "/steps/r02-s02-beta/step.json")
    expect(spec_run(["--resume", out])).to eq(0)
    expect(rung_json_read(out + "/status.json")["steps"]).to eq(4)
    expect(spec_count_lines(SPEC_DIR + "/alpha.count")).to eq(2)
    expect(spec_step(out, "r02-s02-beta")["calls"][0]["status"]).to eq("ok")
    expect(rung_read(out + "/state.md")).to eq("accepted alpha\naccepted beta\n")

  it "retries, times out, skips signed-out models, and reads answer files" ->
    p = spec_prompt("failures.md", "---\nmodels: broken, nologin, slow, flaky, filer\nretries: 1\nretry_wait: 0\nmax_rounds: 1\n---\nTask three.\n")
    out = SPEC_DIR + "/run-failures"
    expect(spec_run([p, "--out", out])).to eq(0)
    b = spec_step(out, "r01-s01-broken")
    expect(b["status"]).to eq("skipped")
    expect(b["calls"][0]["reason"]).to eq("rate limited: Error: rate limit exceeded")
    expect(b["calls"][0]["attempts"]).to eq(2)
    expect(File.exist?(out + "/steps/r01-s01-broken/calls/broken/attempt-1-log.txt")).to eq(true)
    n = spec_step(out, "r01-s02-nologin")
    expect(n["calls"][0]["reason"]).to eq("not signed in: Not signed in")
    expect(n["calls"][0]["attempts"]).to eq(1)
    s = spec_step(out, "r01-s03-slow")
    expect(s["calls"][0]["reason"]).to eq("timed out after 1 s")
    expect(s["calls"][0]["ms"] < 15000).to eq(true)
    f = spec_step(out, "r01-s04-flaky")
    expect(f["improved"]).to eq(true)
    expect(f["calls"][0]["attempts"]).to eq(2)
    fl = spec_step(out, "r01-s05-filer")
    expect(fl["credit"]).to eq(["filer"])
    expect(rung_read(out + "/state.md")).to eq("accepted flaky\naccepted filer\n")
    report = rung_read(out + "/report.md")
    expect(report.index("broken: rate limited: Error: rate limit exceeded (after 2 attempts); skipped this round") != nil).to eq(true)
    expect(report.index("nologin: not signed in: Not signed in (after 1 attempt)") != nil).to eq(true)
    expect(report.index("flaky: attempt 1: rate limited: HTTP 429 Too Many Requests (retried)") != nil).to eq(true)

  it "runs a parallel group within its provider's concurrency cap" ->
    p = spec_prompt("group.md", "---\nmodels: fake:m1 | fake:m2 | fake:m3\nmax_rounds: 1\n---\nTask four.\n")
    out = SPEC_DIR + "/run-group"
    expect(spec_run([p, "--out", out])).to eq(0)
    g = spec_step(out, "r01-s01-fake-m1+fake-m2+fake-m3")
    expect(g["answers"]).to eq(3)
    expect(g["credit"]).to eq(["fake:m1", "fake:m2", "fake:m3"])
    # three one-second calls, two at a time: about two seconds, not one or three
    expect(g["ms"] >= 1900).to eq(true)
    expect(g["ms"] < 3300).to eq(true)

  it "counts a shared provider's cap across processes and reclaims dead slots" ->
    slots = SPEC_DIR + "/slots"
    Env.set("RUNG_SLOTS", slots)
    # slot 1 is held by a live process (this one, outside the run), slot 2 by a dead pid
    rung_write(slots + "/share.1/owner", rung_my_pid + " another rung\n")
    rung_write(slots + "/share.2/owner", "999999 a crashed rung\n")
    p = spec_prompt("shared.md", "---\nmodels: share:a | share:b | share:c\nmax_rounds: 1\n---\nTask six.\n")
    out = SPEC_DIR + "/run-shared"
    expect(spec_run([p, "--out", out])).to eq(0)
    g = spec_step(out, "r01-s01-share-a+share-b+share-c")
    expect(g["answers"]).to eq(3)
    # one free slot machine-wide: the three one-second calls ran one at a time
    expect(g["ms"] >= 2900).to eq(true)
    expect(File.exist?(slots + "/share.1/owner")).to eq(true)
    expect(File.exist?(slots + "/share.2")).to eq(false)
    expect(rung_json_read(out + "/rung.json")["entries"]["share:a"]["shared"]).to eq(true)
    Env.set("RUNG_SLOTS", "")

  it "gives each call read-only copies of the staged files" ->
    d = SPEC_DIR + "/stagecase"
    p = d + "/staged.md"
    rung_write(p, "---\nmodels: lister\nintegrator: integ\nstage: \[notes/a.md, src/x.w\]\nmax_rounds: 1\n---\nTask five.\n")
    out = SPEC_DIR + "/run-stage"
    expect(spec_run([p, "--out", out])).to eq(0)
    w = out + "/steps/r01-s01-lister/calls/lister/work"
    expect(rung_read(w + "/notes/a.md")).to eq("note a\n")
    expect(File.stat(w + "/src/x.w").permissions).to eq(0o444)
    expect(File.stat(out + "/stage/notes/a.md").permissions).to eq(0o444)
    expect(File.stat(d + "/notes/a.md").permissions != 0o444).to eq(true)
    expect(rung_read(out + "/steps/r01-s01-lister/calls/lister/answer.md")).to eq("note a\nx = 1\n")

  it "names usage limits, does not retry them, and skips the model for the rest of the run" ->
    p = spec_prompt("quota.md", "---\nmodels: quota, alpha\nretries: 2\nretry_wait: 0\nmax_rounds: 3\n---\nTask eight.\n")
    out = SPEC_DIR + "/run-quota"
    expect(spec_run([p, "--out", out])).to eq(0)
    q1 = spec_step(out, "r01-s01-quota")["calls"][0]
    expect(q1["reason"]).to eq("usage limit: You've hit your weekly limit · resets Nov 1")
    expect(q1["attempts"]).to eq(1)
    q2 = spec_step(out, "r02-s01-quota")["calls"][0]
    expect(q2["reason"]).to eq("usage limit (earlier in this run): You've hit your weekly limit · resets Nov 1")
    expect(q2["attempts"]).to eq(0)
    expect(spec_count_lines(SPEC_DIR + "/quota.count")).to eq(1)
    expect(rung_json_read(out + "/steps/r01-s01-quota/calls/quota/meta.json")["failure"]).to eq("usage-limit")
    expect(rung_json_read(out + "/status.json")["stop"]).to eq("plateau: no step improved the state in round 2")
    report = rung_read(out + "/report.md")
    expect(report.index("quota: usage limit: You've hit your weekly limit · resets Nov 1 (after 1 attempt); skipped for the rest of this run") != nil).to eq(true)
    expect(report.index("(not called); skipped for the rest of this run") != nil).to eq(true)

  it "names retired models and real errors, not the CLI's noise lines" ->
    p = spec_prompt("gone.md", "---\nmodels: retired, noisy, alpha\nretries: 1\nretry_wait: 0\nmax_rounds: 1\n---\nTask ten.\n")
    out = SPEC_DIR + "/run-gone"
    expect(spec_run([p, "--out", out])).to eq(0)
    r = spec_step(out, "r01-s01-retired")["calls"][0]
    expect(r["reason"]).to eq("model unavailable: API Error: 410 x:0731 was retired on September 25, 2026.")
    expect(r["attempts"]).to eq(1)
    n = spec_step(out, "r01-s02-noisy")["calls"][0]
    expect(n["reason"]).to eq("exit code 1: Error: connection reset by peer")
    expect(n["attempts"]).to eq(2)

  it "pauses when the integrator hits its limit, and resumes with the answers kept" ->
    p = spec_prompt("gate.md", "---\nmodels: delta\nintegrator: gate\nmax_rounds: 1\n---\nTask nine.\n")
    out = SPEC_DIR + "/run-gate"
    expect(spec_run([p, "--out", out])).to eq(3)
    st = rung_json_read(out + "/status.json")
    expect(st["state"]).to eq("paused")
    expect(st["stop"].index("the integrator (gate) is unavailable: usage limit: You've hit your weekly limit") != nil).to eq(true)
    expect(File.exist?(out + "/steps/r01-s01-delta/step.json")).to eq(false)
    expect(rung_json_read(out + "/steps/r01-s01-delta/integrate/meta.json")["attempts"]).to eq(1)
    rung_write(SPEC_DIR + "/gate.open", "")
    expect(spec_run(["--resume", out])).to eq(0)
    expect(rung_json_read(out + "/status.json")["state"]).to eq("finished")
    expect(spec_count_lines(SPEC_DIR + "/delta.count")).to eq(1)
    expect(rung_read(out + "/state.md")).to eq("accepted delta\n")

  it "tries API keys in pool order, skips exhausted keys on later rounds, and never writes keys to disk" ->
    rung_rm_rf(SPEC_DIR + "/pool.trace")
    p = spec_prompt("pool.md", "---\nmodels: pooled\nmax_rounds: 2\n---\nTask pool.\n")
    out = SPEC_DIR + "/run-pool"
    expect(spec_run([p, "--out", out])).to eq(0)
    s1 = spec_step(out, "r01-s01-pooled")["calls"][0]
    expect(s1["status"]).to eq("ok")
    expect(s1["attempts"]).to eq(2)
    m1 = rung_json_read(out + "/steps/r01-s01-pooled/calls/pooled/meta.json")
    expect(m1["auth"]).to eq("api #2")
    # round 2 skips exhausted key #1 and goes straight to key #2
    s2 = spec_step(out, "r02-s01-pooled")["calls"][0]
    expect(s2["status"]).to eq("ok")
    expect(s2["attempts"]).to eq(1)
    m2 = rung_json_read(out + "/steps/r02-s01-pooled/calls/pooled/meta.json")
    expect(m2["auth"]).to eq("api #2")
    trace = rung_lines(rung_read(SPEC_DIR + "/pool.trace"))
    expect(trace).to eq(["spec-key-1-empty|--api-mode|", "spec-key-2-good|--api-mode|", "spec-key-2-good|--api-mode|"])
    # secrets must never leak into rung.json or cmd.sh
    rjson = rung_read(out + "/rung.json")
    cmdsh = rung_read(out + "/steps/r01-s01-pooled/calls/pooled/cmd.sh")
    expect(rjson.index("spec-key-1-empty") == nil).to eq(true)
    expect(rjson.index("spec-key-2-good") == nil).to eq(true)
    expect(cmdsh.index("spec-key-1-empty") == nil).to eq(true)
    expect(cmdsh.index("spec-key-2-good") == nil).to eq(true)
    report = rung_read(out + "/report.md")
    expect(report.index("api #1: usage limit: API Error: 400 Your credit balance is too low") != nil).to eq(true)
    expect(report.index("trying api #2") != nil).to eq(true)

  it "falls back to subscription with api_key_env unset when every key in the pool is exhausted" ->
    rung_rm_rf(SPEC_DIR + "/fallback.trace")
    Env.set("RUNG_SPEC_API_KEY", "ambient-parent-key")
    Env.set("RUNG_SPEC_API_KEY_ALT", "ambient-parent-alt")
    p = spec_prompt("fallback.md", "---\nmodels: fallbacker\nmax_rounds: 2\n---\nTask fallback.\n")
    out = SPEC_DIR + "/run-fallback"
    expect(spec_run([p, "--out", out])).to eq(0)
    # parent env must be restored untouched
    expect(Env.get("RUNG_SPEC_API_KEY")).to eq("ambient-parent-key")
    expect(Env.get("RUNG_SPEC_API_KEY_ALT")).to eq("ambient-parent-alt")
    Env.delete("RUNG_SPEC_API_KEY")
    Env.delete("RUNG_SPEC_API_KEY_ALT")
    s1 = spec_step(out, "r01-s01-fallbacker")["calls"][0]
    expect(s1["status"]).to eq("ok")
    expect(s1["attempts"]).to eq(3)
    m1 = rung_json_read(out + "/steps/r01-s01-fallbacker/calls/fallbacker/meta.json")
    expect(m1["auth"]).to eq("subscription")
    # round 2 skips both exhausted keys and starts directly in subscription mode
    s2 = spec_step(out, "r02-s01-fallbacker")["calls"][0]
    expect(s2["status"]).to eq("ok")
    expect(s2["attempts"]).to eq(1)
    trace = rung_lines(rung_read(SPEC_DIR + "/fallback.trace"))
    expect(trace).to eq(["spec-key-a-empty|spec-key-a-empty|--api-mode", "spec-key-b-monthly|spec-key-b-monthly|--api-mode", "UNSET|UNSET|--sub-mode", "UNSET|UNSET|--sub-mode"])
    report = rung_read(out + "/report.md")
    expect(report.index("fell back to subscription") != nil).to eq(true)

  it "refuses to reuse a non-empty run directory" ->
    p = SPEC_DIR + "/plateau.md"
    expect(spec_run([p, "--out", SPEC_DIR + "/run-plateau"])).to eq(1)

describe "rung batch" ->
  it "builds Anthropic and OpenAI batch payloads, inlines staged files, and parses results" ->
    bd = SPEC_DIR + "/batch-src"
    rung_write(bd + "/notes.md", "Source passage alpha.\n")
    p1 = bd + "/t1.md"
    rung_write(p1, "---\nstage: \[notes.md\]\ndeliverable: Return a short critique.\n---\n# Check passage\n\nReview the notes.\n")
    # dry-run Anthropic batch from prompt file
    ant_out = SPEC_DIR + "/batch-ant"
    expect(spec_run(["batch", "submit", "--provider", "claude", "--model", "claude-opus-5-5", "-o", ant_out, "--dry-run", p1])).to eq(0)
    m_ant = rung_json_read(ant_out + "/manifest.json")
    expect(m_ant["provider"]).to eq("claude")
    expect(m_ant["model"]).to eq("claude-opus-5-5")
    expect(m_ant["status"]).to eq("planned")
    req_ant = rung_json_read(ant_out + "/requests.json")
    expect(req_ant["requests"].size).to eq(1)
    expect(req_ant["requests"][0]["custom_id"]).to eq("t1")
    ucontent = req_ant["requests"][0]["params"]["messages"][0]["content"]
    expect(ucontent.index("Review the notes.") != nil).to eq(true)
    expect(ucontent.index("Source passage alpha.") != nil).to eq(true)
    expect(ucontent.index("Return a short critique.") != nil).to eq(true)
    # dry-run OpenAI batch from --jobs JSON with system prompt and reasoning effort
    jfile = bd + "/jobs.json"
    jout = SPEC_DIR + "/batch-custom-out/q1.md"
    rung_write(jfile, JSON.encode([{"key" => "q1", "out" => jout, "prompt" => "Translate line 1.", "system" => "Be literal.", "files" => ["notes.md"]}]))
    oai_out = SPEC_DIR + "/batch-oai"
    expect(spec_run(["batch", "submit", "--provider", "codex", "--model", "gpt-6.1-sol", "--effort", "high", "--jobs", jfile, "-o", oai_out, "--dry-run"])).to eq(0)
    jl = rung_lines(rung_read(oai_out + "/input.jsonl"))
    expect(jl.size).to eq(1)
    row = JSON.parse(jl[0])
    expect(row["url"]).to eq("/v1/responses")
    expect(row["body"]["model"]).to eq("gpt-6.1-sol")
    expect(row["body"]["instructions"]).to eq("Be literal.")
    expect(row["body"]["reasoning"]["effort"]).to eq("high")
    expect(row["body"]["input"].index("Source passage alpha.") != nil).to eq(true)
    # Anthropic system prompt cache_control
    ap = rung_batch_anthropic_payload([{"key" => "k1", "prompt" => "hi", "system" => "sys"}], "claude-opus-5-5", 1024)
    expect(ap["requests"][0]["params"]["system"][0]["cache_control"]["type"]).to eq("ephemeral")
    # parse Anthropic and OpenAI result lines + write results
    ar = rung_batch_parse_anthropic_line(JSON.encode({"custom_id" => "t1", "result" => {"type" => "succeeded", "message" => {"content" => [{"type" => "text", "text" => "Anthropic reply"}], "usage" => {"input_tokens" => 100, "output_tokens" => 25, "cache_read_input_tokens" => 40}}}}))
    expect(ar["status"]).to eq("ok")
    expect(ar["text"]).to eq("Anthropic reply")
    expect(ar["usage"]["cache_read_input_tokens"]).to eq(40)
    or_ok = rung_batch_parse_openai_line(JSON.encode({"custom_id" => "q1", "response" => {"status_code" => 200, "body" => {"output" => [{"type" => "message", "content" => [{"type" => "output_text", "text" => "OpenAI reply"}]}], "usage" => {"input_tokens" => 80, "output_tokens" => 15, "input_tokens_details" => {"cached_tokens" => 30}}}}}))
    expect(or_ok["status"]).to eq("ok")
    expect(or_ok["text"]).to eq("OpenAI reply")
    m_oai = rung_json_read(oai_out + "/manifest.json")
    m_oai["batch_id"] = "batch_fake"
    m_oai["key_index"] = 0
    sum = rung_batch_write_results(m_oai, oai_out + "/manifest.json", [or_ok])
    expect(sum["ok"]).to eq(1)
    expect(sum["cache_read"]).to eq(30)
    expect(rung_read(jout)).to eq("OpenAI reply\n")
    expect(File.exist?(oai_out + "/usage.jsonl")).to eq(true)
    expect(File.exist?(oai_out + "/report.md")).to eq(true)

rung_rm_rf(SPEC_DIR)

spec_summary
