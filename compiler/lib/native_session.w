# A session keeps a private host executable, never an in-place edit of a
# normal run/cache artifact. Before any inlining, turn eligible functions
# into ABI-stable indirect calls. The original unoptimized WIRE supplies
# their native objects. Do not retain AST or mutable WIRE in this table.
native_session = {building: false}

-> session_expression?(node, line)
  if node == nil || (node.line != nil && node.line != line)
    return false
  kind = ast_kind(node)
  if kind == :int || kind == :var
    return true
  if kind != :binary_op || !(node.op in (:PLUS :MINUS :STAR :AMPERSAND :PIPE :CARET))
    return false
  session_expression?(node.left, line) && session_expression?(node.right, line)

-> session_leaf?(mod, node)
  if ast_kind(node) != :method_def || node.body == nil || node.body.size() != 1 || node.line == nil || node.params == nil || node.params.size() > 8
    return false
  if !session_expression?(node.body[0], node.line + 1)
    return false
  calls = []
  entry_wire_key(mod, node, calls) != nil && calls.size() == 0

# The object is a complete translation unit without runtime references,
# global slots, branches out of the method, closures or relocations.
-> session_leaf_ir(func, node, id)
  calls = []
  if !entry_wire_valid?(func, node) || !entry_wire_edges(func, calls) || calls.size() != 0 || func[:blocks].size() != 1
    return nil
  if func[:extra_params].size() != 0 || func[:params].size() != node.params.size() || func[:export_symbol] != nil || func[:embedded_ll] != nil || func[:return_type] != "i64"
    return nil
  name = func[:name]
  func[:name] = "\"w:" + id + "\""
  text = emit_function(func, nil, nil, {}, false, "", nil, true, false, false, false)
  func[:name] = name
  if text.index("call ") != nil || !text.starts_with?("define i64 @\"w:")
    return nil
  text

-> session_gate(func, id)
  # Percent-dot names cannot collide with a source parameter.
  func[:blocks] = []
  func[:embedded_ll] = "; tungsten:noinline\n"
  args = emit_param_signature(func)
  body = "__entry:\n  %.session.fn = load ptr, ptr @__tw.slot." + id + "\n"
  body += "  %.session.value = call i64 %.session.fn(" + args + ")\n  ret i64 %.session.value\n"
  func[:embedded_ll] = func[:embedded_ll] + body
  nil

-> session_constant(name, value)
  "@" + name + " = private constant \[" + (utf8_byte_length(value) + 1).to_s() + " x i8] c\"" + escape_llvm_string(value) + "\\00\"\n"

# Load every slot before the program starts. The child has its own mappings
# and global state. There is no writable-code window in a running test.
-> session_initializer(slots)
  globals = StringBuffer(1024)
  code = StringBuffer(2048)
  code << "define internal void @__tw.session.init() {\nentry:\n"
  i = 0
  while i < slots.size()
    slot = slots[i]
    id = slot[:id]
    globals << "@__tw.slot." + id + " = internal global ptr null\n"
    globals << session_constant("__tw.path." + id, slot[:path])
    globals << session_constant("__tw.sym." + id, id)
    code << "  %file." + id + " = call i64 @w_string(ptr @__tw.path." + id + ")\n"
    code << "  %name." + id + " = call i64 @w_string(ptr @__tw.sym." + id + ")\n"
    code << "  %fn." + id + " = call i64 @w_jit_load_object(i64 %file." + id + ", i64 %name." + id + ")\n"
    code << "  %ok." + id + " = icmp ne i64 %fn." + id + ", 0\n"
    code << "  br i1 %ok." + id + ", label %install." + id + ", label %failed\ninstall." + id + ":\n"
    code << "  %addr." + id + " = call i64 @w_to_i64(i64 %fn." + id + ")\n"
    code << "  %ptr." + id + " = inttoptr i64 %addr." + id + " to ptr\n"
    code << "  store ptr %ptr." + id + ", ptr @__tw.slot." + id + "\n"
    i += 1
  code << "  ret void\nfailed:\n  %code = call i64 @w_int(i64 125)\n  call i64 @__w_exit(i64 %code)\n  unreachable\n}\n"
  globals.to_s() + code.to_s()

-> session_catalog(mod, ast, record, host)
  if mod[:raw_abi_flags_memo] == nil
    return nil
  functions = {}
  i = 0
  while i < mod[:functions].size()
    func = mod[:functions][i]
    if func[:incremental_core_frozen] != true && func[:incremental_core_candidate] != true
      name = func[:name]
      if functions.has_key?(name)
        return nil
      functions[name] = func
    i += 1
  slots = record[:slots]
  i = 0
  while i < ast.expressions.size() && slots.size() < 32
    node = ast.expressions[i]
    i += 1
    if definition_from_core?(node) || !session_leaf?(mod, node)
      next
    func = functions[function_name_for_def(node)]
    if func == nil
      next
    id = "leaf" + slots.size().to_s()
    ir = session_leaf_ir(func, node, id)
    if ir == nil
      next
    source = node.source_path
    if source == nil || record[:sources][source] == nil
      next
    slot = {source: source, line: node.line, signature: incremental_library_cache_definition_row(node, nil), id: id, path: native_session[:dir] + "/" + id + ".o", ir: host ? ir : nil}
    slots.push(slot)
    if host
      session_gate(func, id)
  nil

-> session_prepare_host(mod, ast)
  native_session[:core] = mod[:incremental_core_cache_hit] == true ? mod[:incremental_core_cache_persistent_status].to_s() : "miss"
  if native_session[:objects] != true || mod[:core_reuse_contract] != :stable
    return nil
  record = native_session[:inputs]
  session_catalog(mod, ast, record, true)
  if record[:slots].size() > 0
    session_emitter[:setup] = session_server_ir(native_session[:client], native_session[:server]) + session_initializer(record[:slots])
  nil

# This is the first call in the private host, before w_preflight starts
# threads, before JIT mappings, and before any user code. A request forks
# the pristine image. Only the child returns into main. waitpid collects
# the real exit/signal status before acknowledging, including exit(n).
-> session_server_ir(client, server)
  text = <<~IR
    define internal void @__tw.session.await() {
    entry:
      %buf = alloca i32, align 4
      call i32 @close(i32 CLIENTFD)
      br label %next
    next:
      %n = call i64 @read(i32 SERVERFD, ptr %buf, i64 1)
      %ok = icmp eq i64 %n, 1
      br i1 %ok, label %start, label %stop
    start:
      %pid = call i32 @fork()
      %child = icmp eq i32 %pid, 0
      br i1 %child, label %run, label %parent
    run:
      call i32 @close(i32 SERVERFD)
      ret void
    parent:
      %spawned = icmp sgt i32 %pid, 0
      br i1 %spawned, label %wait, label %stop
    wait:
      %got = call i32 @waitpid(i32 %pid, ptr %buf, i32 0)
      %reaped = icmp eq i32 %got, %pid
      br i1 %reaped, label %reply, label %retry
    retry:
      %ep = call ptr @__error()
      %errno = load i32, ptr %ep
      %intr = icmp eq i32 %errno, 4
      br i1 %intr, label %wait, label %stop
    reply:
      %sent = call i64 @write(i32 SERVERFD, ptr %buf, i64 4)
      %done = icmp eq i64 %sent, 4
      br i1 %done, label %next, label %stop
    stop:
      call void @_exit(i32 0)
      unreachable
    }
  IR
  text.gsub("CLIENTFD", client.to_s()).gsub("SERVERFD", server.to_s())
