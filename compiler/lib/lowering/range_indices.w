# Lowering / range_indices — `a[r]` where `r` holds a range.
#
# `a[1..3]` is a slice and `a[i]` an element, and the two are compiled in
# different ways: an element of a typed array is a machine number. So the
# compiler has to know which of them `a[r]` is, and infer_type cannot tell it:
# it has no type for ranges, and it runs in many places that know little about
# `r`. mark_range_indices finds out once, before everything else, and writes the
# answer into the syntax tree: `a[r]` becomes `a[r ## range]`. range_index?
# (inference.w) recognizes that, like the literal.
#
# A name holds a range if any code gives it one: an assignment in its scope, a
# default, or for a parameter an argument in a call of that name. What counts as
# a range is a literal, a branch that ends in one, another such name, or a call
# of a function that answers one. The order of the assignments does not matter,
# and the name may hold something else as well, so lower_range_call asks at run
# time, as it does for a receiver of unknown type.
#
# What arrives through a collection or the parameter of a block stays unknown.
# There the runtime's index functions find the range themselves, except for an
# array known to be typed (see w_typed_index_error_boxed).
#
# A scope has
#   ranges    the names in it that may hold a range
#   bound     its parameters and variables; other names are of the top level
#   ivars     as `ranges`, for the instance variables of the class
#   function  the method it is the body of
#   space     what it shares with the scopes it can see: the `ranges` of the top
#             level, the `functions` that may answer a range, and the `params`
#             of all functions. Core has its own, because it is compiled apart
#             from the program and must not depend on it.

# Answers what the program's functions know of each other, as a text: a cached
# function of a library stays valid as long as that is the same.
-> mark_range_indices(expressions)
  program = {ranges: {}, functions: {}, params: {}}
  st = {program: program, core: {ranges: {}, functions: {}, params: {}}, given: [], reads: []}
  top = {ranges: program[:ranges], bound: {}, ivars: {}, function: nil, space: program}
  collect_range_uses(expressions, top, st)
  passed = []
  changed = true
  while changed
    changed = false
    waiting = []
    i = 0
    while i < st[:given].size()
      entry = st[:given][i]
      if !may_be_range?(entry[:value], entry[:scope])
        waiting.push(entry)
      else
        changed = true
        if entry[:names] != nil
          entry[:names][entry[:name]] = true
        elsif pass_range(entry)
          passed.push(entry[:name] + "/" + entry[:index].to_s())
      i += 1
    st[:given] = waiting
  i = 0
  while i < st[:reads].size()
    read = st[:reads][i]
    index = read[:node].args[0]
    if may_be_range?(index, read[:scope])
      ast_set(read[:node], :args, [Tungsten:AST:TypeAscription.new(index, "range")])
    i += 1
  passed.sort().join(" ") + "|" + program[:functions].keys().sort().join(" ") + "|" + program[:ranges].keys().sort().join(" ")

# The parameter at entry[:index] of every function of this name.
-> pass_range(entry)
  functions = entry[:scope][:space][:params][entry[:name]]
  if functions == nil
    return false
  i = 0
  while i < functions.size()
    params = functions[i][:params]
    param = entry[:index] < params.size() ? params[entry[:index]] : nil
    if param != nil && param.splat != true && param.block_param != true
      functions[i][:scope][:ranges][param.name] = true
      if param.ivar_assign == true
        functions[i][:scope][:ivars]["@" + param.name] = true
    i += 1
  true

# Collect in st[:reads] the element reads with an index that could be a range,
# and in st[:given] the values that names and parameters are given.
-> collect_range_uses(node, scope, st)
  if node == nil
    return nil
  if type(node) == "Array"
    i = 0
    while i < node.size()
      collect_range_uses(node[i], scope, st)
      i += 1
    return nil
  if !is_ast_node?(node)
    return nil
  case ast_kind(node)
  when :int, :float, :string, :symbol, :char, :bool, :nil_lit, :self_ref, :var, :ivar, :cvar, :gvar
    return nil
  when :method_def, :fn_def
    return collect_from_function(node, scope, st)
  when :class_def, :module_def, :trait_def
    space = definition_from_core?(node) ? st[:core] : st[:program]
    inner = {ranges: {}, bound: {}, ivars: {}, function: nil, class_name: node.name, space: space}
    return collect_range_uses(node.body, inner, st)
  when :fastmath_block, :strictmath_block, :overflow_block
    # Mode blocks are plain hashes, outside the node schema.
    return collect_range_uses(node[:body], scope, st)
  when :block
    i = 0
    while node.params != nil && i < node.params.size()
      param = node.params[i]
      scope[:bound][is_ast_node?(param) ? param.name : param] = true
      i += 1
  when :return
    if scope[:function] != nil
      note_given_value(scope[:space][:functions], scope[:function], node.value, scope, st)
  when :assign
    note_assigned_value(node.target, node.value, scope, st)
    collect_from_target(node.target, scope, st)
    return collect_range_uses(node.value, scope, st)
  when :compound_assign
    note_assigned_value(node.target, nil, scope, st)
    collect_from_target(node.target, scope, st)
    return collect_range_uses(node.value, scope, st)
  when :multi_assign
    one_each = multi_assign_parallel_literal?(node)
    i = 0
    while i < node.targets.size()
      note_assigned_value(node.targets[i], one_each ? node.value.elements[i] : nil, scope, st)
      collect_from_target(node.targets[i], scope, st)
      i += 1
    return collect_range_uses(node.value, scope, st)
  when :call
    collect_from_call(node, scope, st)
  collect_range_uses(ast_children_nested(node), scope, st)

-> collect_from_function(node, scope, st)
  space = definition_from_core?(node) ? st[:core] : st[:program]
  inner = {ranges: {}, bound: {}, ivars: scope[:ivars], function: node.name, space: space}
  if node.params != nil && node.params.size() > 0
    i = 0
    while i < node.params.size()
      param = node.params[i]
      inner[:bound][param.name] = true
      note_given_value(inner[:ranges], param.name, param.default, inner, st)
      i += 1
    name = node.name == "new" && scope[:class_name] != nil ? scope[:class_name] + ".new" : node.name
    if space[:params][name] == nil
      space[:params][name] = []
    space[:params][name].push({params: node.params, scope: inner})
  note_given_value(space[:functions], node.name, last_value(node.body), inner, st)
  collect_range_uses(node.body, inner, st)

-> collect_from_call(node, scope, st)
  args = node.args
  if args == nil || args.size() == 0
    return nil
  if node.name in ("\[]" "\[]=")
    if node.name == "\[]" && args.size() == 1 && node.block == nil && can_be_range?(args[0]) && ast_kind(args[0]) != :range && marks_range_index?(node.receiver)
      st[:reads].push({node: node, scope: scope})
    return nil
  name = node.name
  if name == "new" && node.receiver != nil && ast_kind(node.receiver) in (:var :class_ref)
    name = node.receiver.name + ".new"
  i = 0
  while i < args.size()
    if can_be_range?(args[i])
      st[:given].push({name: name, index: i, value: args[i], scope: scope})
    i += 1
  nil

# `a[r] = v` and `a[r] += v` store; only what is inside them is read.
-> collect_from_target(target, scope, st)
  if is_ast_node?(target)
    collect_range_uses(ast_children_nested(target), scope, st)
  nil

# A field of a view (`$bytes[i]`) is read with a number.
-> marks_range_index?(receiver)
  if receiver == nil || ast_kind(receiver) in (:gvar :view_field :view_field_var)
    return false
  !(ast_kind(receiver) == :var && receiver.name.starts_with?("$"))

-> note_assigned_value(target, value, scope, st)
  if !is_ast_node?(target)
    return nil
  if ast_kind(target) == :var
    scope[:bound][target.name] = true
    note_given_value(scope[:ranges], target.name, value, scope, st)
  elsif ast_kind(target) == :ivar
    note_given_value(scope[:ivars], target.name, value, scope, st)
  nil

-> note_given_value(names, name, value, scope, st)
  if can_be_range?(value)
    st[:given].push({names: names, name: name, value: value, scope: scope})
  nil

# The kinds of expression that may_be_range? looks into.
-> can_be_range?(node)
  if !is_ast_node?(node)
    return false
  kind = ast_kind(node)
  kind in (:range :var :ivar :if :or :and) || (kind == :call && node.receiver == nil)

-> may_be_range?(node, scope)
  if !can_be_range?(node)
    return false
  case ast_kind(node)
  when :range
    return true
  when :var
    name = node.name
    if scope[:ranges][name] == true
      return true
    if scope[:bound][name] == true
      return false
    # A bare name can also be a call without arguments.
    return scope[:space][:ranges][name] == true || scope[:space][:functions][name] == true
  when :ivar
    return scope[:ivars][node.name] == true
  when :call
    return scope[:space][:functions][node.name] == true
  when :or, :and
    return may_be_range?(node.left, scope) || may_be_range?(node.right, scope)
  if may_be_range?(last_value(node.then_body), scope) || may_be_range?(last_value(node.else_body), scope)
    return true
  i = 0
  while node.elsif_clauses != nil && i < node.elsif_clauses.size()
    if may_be_range?(last_value(node.elsif_clauses[i][1]), scope)
      return true
    i += 1
  false

-> last_value(body)
  if type(body) != "Array"
    return body
  body.size() == 0 ? nil : body[body.size() - 1]
