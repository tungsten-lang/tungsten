# rung — 50%-off API batch runner (Anthropic /v1/messages/batches and OpenAI /v1/batches).
#
# Uses the same [providers.claude] / [providers.codex] key pools from
# ~/.config/rung/models.toml (with automatic key failover on credit/quota/auth
# errors). API keys are passed to curl via a mode-0600 temp config file
# (never on argv, never written to manifest.json or batch outputs).
#
# Subcommands:
#   rung batch submit [--provider claude|codex] [--model ID] [-o DIR]
#                     [--jobs jobs.json | TASK1.md TASK2.md ...] [--wait] [--dry-run]
#   rung batch status BATCH_DIR
#   rung batch fetch  BATCH_DIR

RUNG_BATCH_DEFAULT_MAX_TOKENS = 16384
RUNG_BATCH_POLL_MS = 30000

-> rung_batch_provider_norm(p)
  t = p == nil ? "" : p.to_s.strip.downcase
  return "claude" if t == "" || t == "claude" || t == "anthropic"
  return "codex" if t == "codex" || t == "openai"
  raise "batch: unsupported provider '[p]' (use claude or codex)"

-> rung_batch_default_model(prov)
  prov == "claude" ? "claude-opus-5-5" : "gpt-6.1-sol"

-> rung_batch_base_url(prov)
  if prov == "claude"
    u = Env.get("RUNG_ANTHROPIC_BASE_URL")
    return rung_blank?(u) ? "https://api.anthropic.com" : u.strip
  u = Env.get("RUNG_OPENAI_BASE_URL")
  rung_blank?(u) ? "https://api.openai.com" : u.strip

# Build one single-turn user prompt by inlining any staged files after the body.
-> rung_batch_inline_prompt(body, items)
  out = body.strip
  if items != nil && items.size > 0
    out = out + "\n\n# Staged files\n"
    items.each -> (it)
      text = File.read(it["src"])
      out = out + "\n## " + it["rel"] + "\n\n" + text.strip + "\n"
  out + "\n"

# Load batch jobs from either --jobs jobs.json or a list of prompt files.
# Each job: {"key", "out", "prompt", "system"}
-> rung_batch_load_jobs(reg, out_dir, jobs_file, prompt_files)
  max_files = rung_int(rung_default(reg, "stage_max_files"), "stage_max_files")
  max_bytes = rung_int(rung_default(reg, "stage_max_bytes"), "stage_max_bytes")
  jobs = []
  seen = {}
  if !rung_blank?(jobs_file)
    jpath = rung_abs(jobs_file)
    raise "batch: jobs file not found: [jpath]" unless File.file?(jpath)
    jdir = rung_dirname(jpath)
    raw = JSON.parse(File.read(jpath))
    raise "batch: jobs file must be a JSON array" unless raw.is_a?(Array)
    idx = 0
    while idx < raw.size
      item = raw[idx]
      idx += 1
      raise "batch: job [idx] must be a JSON object" unless item.is_a?(Hash)
      key = rung_blank?(item["key"]) ? "job-" + rung_two(idx) : rung_slug(item["key"].to_s.strip)
      raise "batch: duplicate job key '[key]'" if seen[key] != nil
      seen[key] = true
      out_path = rung_blank?(item["out"]) ? out_dir + "/answers/" + key + ".md" : rung_abs(item["out"].to_s, jdir)
      system = item["system"] == nil ? "" : item["system"].to_s.strip
      body = ""
      base_dir = jdir
      staged_pats = rung_list_value(item["files"])
      rung_list_value(item["stage"]).each -> (p)
        staged_pats.push(p)
      if !rung_blank?(item["prompt_file"])
        pf_path = rung_abs(item["prompt_file"].to_s, jdir)
        raise "batch: prompt_file not found: [pf_path]" unless File.file?(pf_path)
        base_dir = rung_dirname(pf_path)
        pf = rung_parse_prompt_file(File.read(pf_path))
        body = pf["body"]
        front = pf["front"]
        rung_list_value(front["stage"]).each -> (p)
          staged_pats.push(p)
        rung_list_value(front["files"]).each -> (p)
          staged_pats.push(p)
      else
        body = item["prompt"] == nil ? "" : item["prompt"].to_s
      raise "batch: job '[key]' has an empty prompt" if rung_blank?(body)
      staged = staged_pats.size > 0 ? rung_resolve_stage(base_dir, staged_pats, max_files, max_bytes) : []
      jobs.push({"key" => key, "out" => out_path, "prompt" => rung_batch_inline_prompt(body, staged), "system" => system})
  prompt_files.each -> (p)
    path = rung_abs(p)
    raise "batch: prompt file not found: [path]" unless File.file?(path)
    pf = rung_parse_prompt_file(File.read(path))
    front = pf["front"]
    body = pf["body"]
    raise "batch: prompt file has no task: [path]" if rung_blank?(body)
    key = rung_slug(rung_stem(path))
    if seen[key] != nil
      n = 2
      while seen[key + "-" + n.to_s] != nil
        n += 1
      key = key + "-" + n.to_s
    seen[key] = true
    pats = rung_list_value(front["stage"])
    rung_list_value(front["files"]).each -> (f)
      pats.push(f)
    staged = pats.size > 0 ? rung_resolve_stage(rung_dirname(path), pats, max_files, max_bytes) : []
    deliv = front["deliverable"] == nil ? "" : front["deliverable"].to_s.strip
    full_body = body
    if deliv != ""
      full_body = body.strip + "\n\n# Deliverable\n\n" + deliv + "\n"
    jobs.push({"key" => key, "out" => out_dir + "/answers/" + key + ".md", "prompt" => rung_batch_inline_prompt(full_body, staged), "system" => ""})
  raise "batch: no jobs given (pass --jobs FILE or one or more prompt files)" if jobs.size == 0
  jobs

# Build the Anthropic /v1/messages/batches JSON request body.
-> rung_batch_anthropic_payload(jobs, model, max_tokens)
  reqs = []
  jobs.each -> (j)
    params = {
      "model" => model,
      "max_tokens" => max_tokens,
      "messages" => [{"role" => "user", "content" => j["prompt"]}]
    }
    if !rung_blank?(j["system"])
      params["system"] = [{"type" => "text", "text" => j["system"], "cache_control" => {"type" => "ephemeral"}}]
    reqs.push({"custom_id" => j["key"], "params" => params})
  {"requests" => reqs}

# Build the OpenAI /v1/batches JSONL text targeting /v1/responses.
-> rung_batch_openai_jsonl(jobs, model, max_tokens, effort)
  lines = []
  jobs.each -> (j)
    body = {
      "model" => model,
      "input" => j["prompt"],
      "max_output_tokens" => max_tokens
    }
    body["instructions"] = j["system"] if !rung_blank?(j["system"])
    if !rung_blank?(effort) && effort.downcase != "none"
      body["reasoning"] = {"effort" => effort.downcase}
    line = {"custom_id" => j["key"], "method" => "POST", "url" => "/v1/responses", "body" => body}
    lines.push(JSON.encode(line))
  lines.join("\n") + "\n"

# Parse an Anthropic batch JSONL result line into {"key", "status", "text", "error", "usage"}.
-> rung_batch_parse_anthropic_line(line)
  obj = JSON.parse(line)
  key = obj["custom_id"].to_s
  res = obj["result"]
  if res != nil && res["type"] == "succeeded"
    msg = res["message"]
    parts = []
    if msg != nil && msg["content"].is_a?(Array)
      msg["content"].each -> (blk)
        if blk.is_a?(Hash) && blk["type"] == "text" && blk["text"] != nil
          parts.push(blk["text"].to_s)
    usage = msg != nil && msg["usage"].is_a?(Hash) ? msg["usage"] : {}
    return {"key" => key, "status" => "ok", "text" => parts.join("\n"), "error" => "", "usage" => usage}
  err = res == nil ? "missing result" : (res["type"].to_s + (res["error"] != nil ? ": " + JSON.encode(res["error"]) : ""))
  {"key" => key, "status" => "failed", "text" => "", "error" => err, "usage" => {}}

# Parse an OpenAI /v1/responses batch JSONL result line into {"key", "status", "text", "error", "usage"}.
-> rung_batch_parse_openai_line(line)
  obj = JSON.parse(line)
  key = obj["custom_id"].to_s
  resp = obj["response"]
  if resp != nil && resp["status_code"] == 200 && resp["body"].is_a?(Hash)
    body = resp["body"]
    parts = []
    if body["output_text"] != nil && !rung_blank?(body["output_text"])
      parts.push(body["output_text"].to_s)
    elsif body["output"].is_a?(Array)
      body["output"].each -> (item)
        if item.is_a?(Hash) && item["type"] == "message" && item["content"].is_a?(Array)
          item["content"].each -> (c)
            if c.is_a?(Hash) && (c["type"] == "output_text" || c["type"] == "text") && c["text"] != nil
              parts.push(c["text"].to_s)
    usage = body["usage"].is_a?(Hash) ? body["usage"] : {}
    return {"key" => key, "status" => "ok", "text" => parts.join("\n"), "error" => "", "usage" => usage}
  err_obj = obj["error"]
  if err_obj == nil && resp != nil && resp["body"].is_a?(Hash)
    err_obj = resp["body"]["error"]
  err = err_obj != nil ? JSON.encode(err_obj) : ("HTTP " + (resp == nil ? "unknown" : resp["status_code"].to_s))
  {"key" => key, "status" => "failed", "text" => "", "error" => err, "usage" => {}}

# ---- curl transport (API key via 0600 temp config file, never on argv) ----------------

-> rung_curl_escape(s)
  t = rung_replace(s.to_s, "\\", "\\\\")
  rung_replace(t, "\"", "\\\"")

# Run an HTTP request via /usr/bin/curl.
# Returns {"status" => int, "body" => string}.
-> rung_batch_http(method, url, headers, body_file, form_file, work_dir)
  rung_mkdir(work_dir)
  stamp = rung_ms.to_s + "-" + rung_my_pid
  cfg_path = work_dir + "/.curl-" + stamp + ".cfg"
  out_path = work_dir + "/.curl-" + stamp + ".out"
  code_path = work_dir + "/.curl-" + stamp + ".code"
  err_path = work_dir + "/.curl-" + stamp + ".err"
  cfg = "silent\nshow-error\n"
  cfg = cfg + "request = \"" + rung_curl_escape(method) + "\"\n"
  cfg = cfg + "url = \"" + rung_curl_escape(url) + "\"\n"
  headers.each -> (h)
    cfg = cfg + "header = \"" + rung_curl_escape(h) + "\"\n"
  if !rung_blank?(body_file)
    cfg = cfg + "data-binary = \"@" + rung_curl_escape(body_file) + "\"\n"
  if !rung_blank?(form_file)
    cfg = cfg + "form = \"purpose=batch\"\n"
    cfg = cfg + "form = \"file=@" + rung_curl_escape(form_file) + "\"\n"
  cfg = cfg + "output = \"" + rung_curl_escape(out_path) + "\"\n"
  cfg = cfg + "write-out = \"%{http_code}\"\n"
  result = nil
  begin
    File.write(cfg_path, "")
    File.chmod(cfg_path, 0o600)
    File.write(cfg_path, cfg)
    File.chmod(cfg_path, 0o600)
    sh = "/usr/bin/curl -K " + rung_shq(cfg_path) + " > " + rung_shq(code_path) + " 2> " + rung_shq(err_path)
    rc = Process.spawn(["/bin/sh", "-c", sh]).wait
    body = rung_read(out_path)
    body = "" if body == nil
    if rc != 0
      err = rung_read(err_path)
      err = "" if err == nil
      raise "curl failed (exit [rc]): " + err.strip
    code_s = rung_read(code_path)
    code = rung_blank?(code_s) ? 0 : code_s.strip.to_i
    result = {"status" => code, "body" => body}
  ensure
    File.delete(cfg_path) if File.exist?(cfg_path)
    File.delete(out_path) if File.exist?(out_path)
    File.delete(code_path) if File.exist?(code_path)
    File.delete(err_path) if File.exist?(err_path)
  result

-> rung_batch_headers(prov, key, json_body)
  if prov == "claude"
    hs = ["x-api-key: " + key, "anthropic-version: 2023-06-01"]
    hs.push("content-type: application/json") if json_body
    return hs
  hs = ["Authorization: Bearer " + key]
  hs.push("Content-Type: application/json") if json_body
  hs

-> rung_batch_key_error?(status, body)
  return true if status == 401 || status == 402
  low = body.downcase
  return true if rung_has_any?(low, RUNG_QUOTA_WORDS) || rung_has_any?(low, RUNG_SIGNIN_WORDS)
  false

# ---- submit / status / fetch -----------------------------------------------------------

-> rung_batch_manifest_path(dir)
  File.file?(dir) ? dir : dir + "/manifest.json"

-> rung_batch_submit_anthropic(base, key, payload_path, out_dir)
  hs = rung_batch_headers("claude", key, true)
  r = rung_batch_http("POST", base + "/v1/messages/batches", hs, payload_path, "", out_dir)
  return {"ok" => false, "status" => r["status"], "body" => r["body"]} unless r["status"] >= 200 && r["status"] < 300
  data = JSON.parse(r["body"])
  {"ok" => true, "batch_id" => data["id"].to_s, "status" => data["processing_status"].to_s, "raw" => data}

-> rung_batch_submit_openai(base, key, jsonl_path, out_dir)
  hs_up = rung_batch_headers("codex", key, false)
  up = rung_batch_http("POST", base + "/v1/files", hs_up, "", jsonl_path, out_dir)
  return {"ok" => false, "status" => up["status"], "body" => up["body"]} unless up["status"] >= 200 && up["status"] < 300
  file_id = JSON.parse(up["body"])["id"].to_s
  req_path = out_dir + "/batch_create.json"
  rung_write(req_path, JSON.encode({"input_file_id" => file_id, "endpoint" => "/v1/responses", "completion_window" => "24h"}) + "\n")
  hs_cr = rung_batch_headers("codex", key, true)
  cr = rung_batch_http("POST", base + "/v1/batches", hs_cr, req_path, "", out_dir)
  return {"ok" => false, "status" => cr["status"], "body" => cr["body"]} unless cr["status"] >= 200 && cr["status"] < 300
  data = JSON.parse(cr["body"])
  {"ok" => true, "batch_id" => data["id"].to_s, "input_file_id" => file_id, "status" => data["status"].to_s, "raw" => data}

-> rung_batch_cmd_submit(opts, pos)
  loaded = rung_load_registry(opts["config"])
  reg = loaded["registry"]
  prov = rung_batch_provider_norm(opts["provider"])
  model = rung_blank?(opts["model"]) ? rung_batch_default_model(prov) : opts["model"].to_s.strip
  max_tokens = opts["max_tokens"] == nil ? RUNG_BATCH_DEFAULT_MAX_TOKENS : rung_int(opts["max_tokens"], "max-tokens")
  effort = opts["effort"] == nil ? (prov == "codex" ? "high" : "") : opts["effort"].to_s.strip
  out_dir = rung_opt(opts, "out")
  if out_dir == nil
    out_dir = Dir.pwd + "/rung-batch-" + prov + "-" + rung_stamp_compact
  out_dir = rung_abs(out_dir)
  rung_mkdir(out_dir)
  jobs = rung_batch_load_jobs(reg, out_dir, opts["jobs"], pos)
  payload_path = ""
  if prov == "claude"
    payload_path = out_dir + "/requests.json"
    rung_write(payload_path, JSON.encode(rung_batch_anthropic_payload(jobs, model, max_tokens)) + "\n")
  else
    payload_path = out_dir + "/input.jsonl"
    rung_write(payload_path, rung_batch_openai_jsonl(jobs, model, max_tokens, effort))
  job_index = []
  jobs.each -> (j)
    job_index.push({"key" => j["key"], "out" => j["out"]})
  manifest = {
    "rung_version" => RUNG_VERSION,
    "created" => rung_timestamp,
    "provider" => prov,
    "model" => model,
    "max_tokens" => max_tokens,
    "effort" => effort,
    "config" => loaded["loaded"] ? loaded["path"] : "",
    "payload" => payload_path,
    "jobs" => job_index,
    "batch_id" => "",
    "key_index" => -1,
    "status" => "planned"
  }
  if opts["dry_run"] == true
    rung_json_write(out_dir + "/manifest.json", manifest)
    << "batch dry-run: " + jobs.size.to_s + " job(s) for " + prov + " (" + model + ")"
    << "payload:  " + payload_path
    << "manifest: " + out_dir + "/manifest.json"
    return 0
  auth = rung_provider_auth(reg, prov)
  raise "batch: no API keys configured for provider '[prov]' in " + loaded["path"] + " or ~/.config/rung/models.toml" if auth == nil
  base = rung_batch_base_url(prov)
  keys = auth["keys"]
  sub = nil
  used_idx = -1
  last_err = ""
  ki = 0
  while ki < keys.size
    res = prov == "claude" ? rung_batch_submit_anthropic(base, keys[ki], payload_path, out_dir) : rung_batch_submit_openai(base, keys[ki], payload_path, out_dir)
    if res["ok"]
      sub = res
      used_idx = ki
      break
    last_err = "HTTP " + res["status"].to_s + ": " + rung_trim_line(res["body"].strip)
    if rung_batch_key_error?(res["status"], res["body"]) && ki + 1 < keys.size
      rung_say("batch: " + prov + " api #" + (ki + 1).to_s + " unavailable (" + last_err + "); trying api #" + (ki + 2).to_s)
      ki += 1
    else
      raise "batch submit failed (" + prov + " api #" + (ki + 1).to_s + "): " + last_err
  raise "batch submit failed: " + last_err if sub == nil
  manifest["batch_id"] = sub["batch_id"]
  manifest["key_index"] = used_idx
  manifest["status"] = sub["status"]
  manifest["input_file_id"] = sub["input_file_id"] if sub["input_file_id"] != nil
  rung_json_write(out_dir + "/manifest.json", manifest)
  << "submitted batch " + sub["batch_id"] + " (" + prov + " api #" + (used_idx + 1).to_s + ", " + model + ", " + jobs.size.to_s + " job" + (jobs.size == 1 ? "" : "s") + ")"
  << "manifest: " + out_dir + "/manifest.json"
  if opts["wait"] == true
    return rung_batch_wait_and_fetch(out_dir + "/manifest.json", opts)
  << "check with: rung batch status " + out_dir
  << "fetch with: rung batch fetch " + out_dir
  0

-> rung_batch_load_key(manifest, opts)
  cfg = rung_opt(opts, "config")
  if cfg == nil && !rung_blank?(manifest["config"]) && File.file?(manifest["config"])
    cfg = manifest["config"]
  reg = rung_load_registry(cfg)["registry"]
  prov = manifest["provider"]
  auth = rung_provider_auth(reg, prov)
  raise "batch: no API keys configured for provider '[prov]'" if auth == nil
  idx = manifest["key_index"] == nil ? 0 : manifest["key_index"]
  raise "batch: key index [idx] out of range for provider '[prov]'" if idx < 0 || idx >= auth["keys"].size
  auth["keys"][idx]

-> rung_batch_poll_once(manifest, key, work_dir)
  prov = manifest["provider"]
  base = rung_batch_base_url(prov)
  bid = manifest["batch_id"]
  hs = rung_batch_headers(prov, key, false)
  url = prov == "claude" ? base + "/v1/messages/batches/" + bid : base + "/v1/batches/" + bid
  r = rung_batch_http("GET", url, hs, "", "", work_dir)
  raise "batch status failed (HTTP " + r["status"].to_s + "): " + rung_trim_line(r["body"].strip) unless r["status"] >= 200 && r["status"] < 300
  data = JSON.parse(r["body"])
  if prov == "claude"
    st = data["processing_status"].to_s
    done = st == "ended"
    counts = data["request_counts"].is_a?(Hash) ? data["request_counts"] : {}
    return {"status" => st, "done" => done, "results_url" => data["results_url"], "counts" => counts, "raw" => data}
  st = data["status"].to_s
  done = st == "completed" || st == "failed" || st == "expired" || st == "cancelled"
  counts = data["request_counts"].is_a?(Hash) ? data["request_counts"] : {}
  {"status" => st, "done" => done, "output_file_id" => data["output_file_id"], "error_file_id" => data["error_file_id"], "counts" => counts, "raw" => data}

-> rung_batch_cmd_status(opts, target)
  raise "batch status: name a batch directory or manifest.json" if rung_blank?(target)
  mpath = rung_batch_manifest_path(rung_abs(target))
  manifest = rung_json_read(mpath)
  raise "batch status: unreadable manifest: [mpath]" if manifest == nil
  key = rung_batch_load_key(manifest, opts)
  info = rung_batch_poll_once(manifest, key, rung_dirname(mpath))
  manifest["status"] = info["status"]
  manifest["updated"] = rung_timestamp
  rung_json_write(mpath, manifest)
  << "batch " + manifest["batch_id"] + " (" + manifest["provider"] + ", " + manifest["model"] + "): " + info["status"]
  << "counts: " + JSON.encode(info["counts"]) if info["counts"].keys.size > 0
  0

-> rung_batch_write_results(manifest, mpath, parsed_lines)
  out_by_key = {}
  manifest["jobs"].each -> (j)
    out_by_key[j["key"]] = j["out"]
  dir = rung_dirname(mpath)
  ok = 0
  failed = 0
  in_tok = 0
  out_tok = 0
  cache_read = 0
  cache_create = 0
  usage_lines = []
  report = []
  report.push("# rung batch report: " + manifest["batch_id"])
  report.push("")
  report.push("- provider: " + manifest["provider"] + " (api #" + (manifest["key_index"] + 1).to_s + ")")
  report.push("- model: " + manifest["model"])
  report.push("- jobs: " + manifest["jobs"].size.to_s)
  report.push("")
  report.push("| key | status | out | tokens |")
  report.push("|---|---|---|---|")
  parsed_lines.each -> (r)
    k = r["key"]
    out_path = out_by_key[k] == nil ? dir + "/answers/" + k + ".md" : out_by_key[k]
    u = r["usage"]
    it = u["input_tokens"] != nil ? u["input_tokens"] : 0
    ot = u["output_tokens"] != nil ? u["output_tokens"] : 0
    cr = u["cache_read_input_tokens"] != nil ? u["cache_read_input_tokens"] : 0
    if cr == 0 && u["input_tokens_details"].is_a?(Hash) && u["input_tokens_details"]["cached_tokens"] != nil
      cr = u["input_tokens_details"]["cached_tokens"]
    cc = u["cache_creation_input_tokens"] != nil ? u["cache_creation_input_tokens"] : 0
    in_tok += it
    out_tok += ot
    cache_read += cr
    cache_create += cc
    usage_lines.push(JSON.encode({"key" => k, "status" => r["status"], "provider" => manifest["provider"], "model" => manifest["model"], "usage" => u, "error" => r["error"]}))
    if r["status"] == "ok"
      ok += 1
      rung_write(out_path, r["text"].strip + "\n")
      tok_s = "in=" + it.to_s + " out=" + ot.to_s + (cr > 0 ? " cached=" + cr.to_s : "")
      report.push("| " + rung_cell(k) + " | ok | " + rung_cell(out_path) + " | " + tok_s + " |")
    else
      failed += 1
      report.push("| " + rung_cell(k) + " | failed: " + rung_cell(r["error"]) + " | - | - |")
  report.push("")
  report.push("Totals: " + ok.to_s + " ok, " + failed.to_s + " failed; input=" + in_tok.to_s + ", output=" + out_tok.to_s + ", cached=" + cache_read.to_s + ", cache_create=" + cache_create.to_s + ".")
  rung_write(dir + "/usage.jsonl", usage_lines.join("\n") + "\n")
  rung_write(dir + "/report.md", report.join("\n") + "\n")
  {"ok" => ok, "failed" => failed, "input_tokens" => in_tok, "output_tokens" => out_tok, "cache_read" => cache_read, "report" => dir + "/report.md"}

-> rung_batch_cmd_fetch(opts, target)
  raise "batch fetch: name a batch directory or manifest.json" if rung_blank?(target)
  mpath = rung_batch_manifest_path(rung_abs(target))
  manifest = rung_json_read(mpath)
  raise "batch fetch: unreadable manifest: [mpath]" if manifest == nil
  dir = rung_dirname(mpath)
  key = rung_batch_load_key(manifest, opts)
  info = rung_batch_poll_once(manifest, key, dir)
  if !info["done"]
    << "batch " + manifest["batch_id"] + " is still " + info["status"] + " (not ready to fetch)"
    return 3
  prov = manifest["provider"]
  hs = rung_batch_headers(prov, key, false)
  raw_jsonl = ""
  if prov == "claude"
    rurl = info["results_url"]
    raise "batch fetch: Anthropic batch ended without results_url" if rung_blank?(rurl)
    r = rung_batch_http("GET", rurl.to_s, hs, "", "", dir)
    raise "batch fetch failed (HTTP " + r["status"].to_s + "): " + rung_trim_line(r["body"].strip) unless r["status"] >= 200 && r["status"] < 300
    raw_jsonl = r["body"]
  else
    base = rung_batch_base_url(prov)
    ofid = info["output_file_id"]
    if !rung_blank?(ofid)
      r = rung_batch_http("GET", base + "/v1/files/" + ofid.to_s + "/content", hs, "", "", dir)
      raise "batch fetch failed (HTTP " + r["status"].to_s + "): " + rung_trim_line(r["body"].strip) unless r["status"] >= 200 && r["status"] < 300
      raw_jsonl = r["body"]
    efid = info["error_file_id"]
    if !rung_blank?(efid)
      er = rung_batch_http("GET", base + "/v1/files/" + efid.to_s + "/content", hs, "", "", dir)
      if er["status"] >= 200 && er["status"] < 300 && !rung_blank?(er["body"])
        raw_jsonl = raw_jsonl + "\n" + er["body"]
  rung_write(dir + "/results.jsonl", raw_jsonl)
  parsed = []
  rung_lines(raw_jsonl).each -> (line)
    next if rung_blank?(line)
    parsed.push(prov == "claude" ? rung_batch_parse_anthropic_line(line) : rung_batch_parse_openai_line(line))
  summary = rung_batch_write_results(manifest, mpath, parsed)
  manifest["status"] = info["status"]
  manifest["fetched"] = rung_timestamp
  rung_json_write(mpath, manifest)
  << "fetched " + manifest["batch_id"] + ": " + summary["ok"].to_s + " ok, " + summary["failed"].to_s + " failed (in=" + summary["input_tokens"].to_s + ", out=" + summary["output_tokens"].to_s + ", cached=" + summary["cache_read"].to_s + ")"
  << "report: " + summary["report"]
  summary["failed"] > 0 ? 1 : 0

-> rung_batch_wait_and_fetch(mpath, opts)
  manifest = rung_json_read(mpath)
  dir = rung_dirname(mpath)
  key = rung_batch_load_key(manifest, opts)
  ccall("__w_trap_interrupts")
  while true
    raise "interrupted" if rung_interrupted?
    info = rung_batch_poll_once(manifest, key, dir)
    rung_say("batch " + manifest["batch_id"] + ": " + info["status"])
    break if info["done"]
    slept = 0
    while slept < RUNG_BATCH_POLL_MS
      raise "interrupted" if rung_interrupted?
      rung_sleep_ms(500)
      slept += 500
  rung_batch_cmd_fetch(opts, mpath)

-> rung_cmd_batch(opts, rest)
  sub = rest.size > 0 ? rest[0] : ""
  tail = rest.size > 1 ? rest.slice(1, rest.size - 1) : []
  return rung_batch_cmd_submit(opts, tail) if sub == "submit"
  return rung_batch_cmd_status(opts, tail.size > 0 ? tail[0] : nil) if sub == "status"
  return rung_batch_cmd_fetch(opts, tail.size > 0 ? tail[0] : nil) if sub == "fetch"
  raise "batch: expected submit, status, or fetch (got '[sub]')"
