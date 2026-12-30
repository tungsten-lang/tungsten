# Lowering / undefined_names — the compile error for a name that nothing
# defines, and the rule for what counts as nothing.
#
# lower_var (assign.w) comes here after every lookup has failed. Three kinds
# of name are still not errors:
#   - one this function, or a function its closure sits in, assigns somewhere:
#     the assignment may be on another path, later in a loop, or behind a
#     closure that runs after it (name_assigned_in_scope?);
#   - inside a class, one that some class in the program defines as a method or
#     a field: the receiver may be a subclass that has it
#     (method_name_defined?);
#   - a build-time define that was not given (unset_build_define?).
#
# This file deliberately has no `use` directives — see pass_registry.w
# for the rationale (path resolution from compiler/lib/lowering/).

# Does this function, or one that encloses this closure, assign `name`?
-> name_assigned_in_scope?(ctx, name)
  scope = ctx
  while scope != nil
    counts = scope[:local_assignment_counts]
    if counts != nil && counts[name] != nil
      return true
    scope = scope[:parent_ctx]
  false

# Does any class of the program have a method of this name, or does the
# runtime answer it for some builtin type?
-> method_name_defined?(mod, name)
  names = mod[:defined_method_names]
  if names == nil
    names = {}
    keys = mod[:class_method_asts].keys()
    n = keys.size()
    i = 0
    while i < n
      # "Class.method" and "Class.method/arity"; a class name has no dot.
      key = keys[i]
      dot = key.index(".")
      if dot != nil
        names[key.slice(dot + 1, key.size() - dot - 1)] = true
      i += 1
    # `- data` fields and the parameters of `-> new(@x) ro` read as methods too,
    # and get theirs only when the class is lowered.
    classes = mod[:known_classes].keys()
    n = classes.size()
    i = 0
    while i < n
      class_node = mod[:known_classes][classes[i]]
      if is_ast_node?(class_node) && ast_kind(class_node) == :class_def
        push_field_names(names, collect_view_fields(class_node.body))
        push_trailing_accessor_names(names, class_node.body)
      i += 1
    mod[:defined_method_names] = names
  if names[name] == true || names["method_missing"] == true
    return true
  classes = ["Array", "String", "Hash", "Int", "Quantity", "StringBuffer", "BigArray", "SmallArray", "Socket", "Mmap"]
  i = 0
  while i < classes.size()
    if builtin_method_arity(classes[i], name) != nil
      return true
    i += 1
  false

-> push_field_names(names, fields)
  if fields == nil
    return nil
  keys = fields.keys()
  i = 0
  while i < keys.size()
    names[keys[i]] = true
    i += 1
  nil

-> push_trailing_accessor_names(names, class_body)
  i = 0
  while class_body != nil && i < class_body.size()
    if ast_kind(class_body[i]) == :method_def && has_trailing_accessor_marker?(class_body[i].body)
      params = class_body[i].params
      j = 0
      while j < params.size()
        if ast_get(params[j], :ivar_assign) == true
          names[ast_get(params[j], :name)] = true
        j += 1
    i += 1
  nil

-> has_trailing_accessor_marker?(body)
  i = 0
  while body != nil && i < body.size()
    if trailing_accessor_marker?(body[i])
      return true
    i += 1
  false

# The bare `ro` or `rw` that ends `-> new(@x, @y) ro`.
-> trailing_accessor_marker?(st)
  is_ast_node?(st) && ast_kind(st) == :call && st.receiver == nil && (ast_get(st, :name) == "ro" || ast_get(st, :name) == "rw") && (st.args == nil || st.args.size() == 0)

-> raise_undefined_name(ctx, name)
  message = undefined_name_message(name, names_in_scope(ctx, class_like_name?(name)))
  code = ctx[:interpolation] == nil ? :E_LOWER_UNDEFINED_NAME : :E_LOWER_INTERPOLATION_NAME
  place = undefined_name_place(ctx, name)
  raise compile_error_with_span(code, message, ctx[:source_path], place[0], place[1], place[2])

-> raise_undefined_superclass(mod, main_fn, definition, name)
  path = ast_get(definition, :source_path)
  if path == nil
    path = main_fn[:source_path]
  source = path == nil ? nil : read_file(path)
  lines = source == nil ? [] : source.split("\n")
  place = [nil, nil, 1]
  i = 0
  while i < lines.size() && place[0] == nil
    if lines[i].strip().starts_with?("+ ")
      col = bare_name_col(lines[i], name, [])
      if col > 0
        place = [i + 1, col, name.size()]
    i += 1
  message = undefined_name_message(name, class_name_candidates(mod[:known_classes]))
  raise compile_error_with_span(:E_LOWER_UNDEFINED_NAME, message, path, place[0], place[1], place[2])

# Every name a reader could have meant, nearest scope first.
-> names_in_scope(ctx, classes)
  mod = ctx[:mod]
  names = []
  if classes
    names = class_name_candidates(mod[:known_classes])
    push_hash_names(names, mod[:top_level_vars])
    return names
  scope = ctx
  while scope != nil
    params = scope[:func][:params]
    i = 0
    while params != nil && i < params.size()
      names.push(params[i])
      i += 1
    push_hash_names(names, scope[:local_assignment_counts])
    scope = scope[:parent_ctx]
  push_hash_names(names, mod[:top_level_vars])
  current = ctx[:class_name]
  guard = 0
  while current != nil && guard < 64
    prefix = current + "."
    keys = mod[:class_method_asts].keys()
    i = 0
    while i < keys.size()
      if keys[i].starts_with?(prefix) && !keys[i].include?("/")
        names.push(keys[i].slice(prefix.size(), keys[i].size() - prefix.size()))
      i += 1
    current = mod[:class_super_names] == nil ? nil : mod[:class_super_names][current]
    guard += 1
  push_hash_names(names, mod[:known_fn_defs])
  names

-> push_hash_names(names, hash)
  if hash == nil
    return nil
  keys = hash.keys()
  i = 0
  while i < keys.size()
    if type(keys[i]) == "String"
      names.push(keys[i])
    i += 1
  nil

# -- Place --
#
# Var nodes are interned by name, so they carry no position. The name is
# undefined in the whole function, so its first bare use in the function's
# lines is the place to report: [row, col, length]. Without one (the name came
# from a rewrite) the statement being lowered stands in.
-> undefined_name_place(ctx, name)
  wfn = ctx[:func]
  source = ctx[:source_path] == nil ? nil : read_file(ctx[:source_path])
  if source != nil
    lines = source.split("\n")
    first = wfn[:source_line]
    if first == nil || first < 1 || first > lines.size() || wfn[:is_toplevel] == true
      first = nil
    # A string can span lines. The scan has no lexer behind it, so when a stray
    # quote leaves it lost inside a string, look again line by line.
    place = bare_name_place(lines, first, name, true)
    if place == nil
      place = bare_name_place(lines, first, name, false)
    if place != nil
      return place
  stmts = ctx[:enclosing_stmts]
  idx = ctx[:enclosing_stmt_idx]
  if stmts != nil && idx != nil && idx < stmts.size() && is_ast_node?(stmts[idx]) && stmts[idx].line != nil
    return [stmts[idx].line, stmts[idx].col, 1]
  row = wfn[:is_toplevel] == true ? nil : wfn[:source_line]
  [row, nil, 1]
