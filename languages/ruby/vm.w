# tungsten/languages/ruby/vm.w — Fast Flat-Register Bytecode Compiler & VM for Ruby 4.0.
#
# Compiles hot Ruby methods and loop bodies into a single i64[] of instructions
# (op, a, b, c) executed over a single pre-allocated register stack
# (`@reg_stack`) with inline-cached direct calls (`RB_OP_CALL_SELF` / `RB_OP_SEND`):
#   - ZERO Hash lookups for local variables (O(1) register slot `stack[fp + r]`)
#   - ZERO RbEnv / Array / Hash heap allocations per recursive call (`fib(30)` = 0 allocs!)
#   - Fused compare-and-branch (`OP_JGE`, `OP_JGE_IMM`, `OP_JGT_IMM`) and immediate ops
#     (`RB_OP_ADD_IMM`, `RB_OP_SUB_IMM`, `RB_OP_BIT_AND_IMM`)
#   - Epoch-guarded inline caches automatically invalidated on any method definition/alias/undef
#   - Seamless automatic fallback to the full AST evaluator (`eval_stmts`) for methods using
#     closures, blocks, `begin/rescue`, `super`, `eval`, or keyword/splat parameters.

RB_OP_RET          = 1   # return reg[a]
RB_OP_MOV          = 2   # reg[a] = reg[b]
RB_OP_INT          = 3   # reg[a] = b (inline i64 immediate)
RB_OP_CONST        = 4   # reg[a] = consts[b]
RB_OP_NIL          = 5   # reg[a] = nil
RB_OP_BOOL         = 6   # reg[a] = (b != 0)
RB_OP_SELF         = 7   # reg[a] = self_obj
RB_OP_ADD          = 8   # reg[a] = reg[b] + reg[c]
RB_OP_SUB          = 9   # reg[a] = reg[b] - reg[c]
RB_OP_MUL          = 10  # reg[a] = reg[b] * reg[c]
RB_OP_DIV          = 11  # reg[a] = reg[b] / reg[c] (Ruby floor div)
RB_OP_MOD          = 12  # reg[a] = reg[b] % reg[c] (Ruby floor mod)
RB_OP_ADD_IMM      = 13  # reg[a] = reg[b] + c
RB_OP_SUB_IMM      = 14  # reg[a] = reg[b] - c
RB_OP_LT           = 15  # reg[a] = reg[b] < reg[c]
RB_OP_LE           = 16  # reg[a] = reg[b] <= reg[c]
RB_OP_GT           = 17  # reg[a] = reg[b] > reg[c]
RB_OP_GE           = 18  # reg[a] = reg[b] >= reg[c]
RB_OP_EQ           = 19  # reg[a] = reg[b] == reg[c]
RB_OP_NEQ          = 20  # reg[a] = reg[b] != reg[c]
RB_OP_LT_IMM       = 21  # reg[a] = reg[b] < c
RB_OP_LE_IMM       = 22  # reg[a] = reg[b] <= c
RB_OP_EQ_IMM       = 23  # reg[a] = reg[b] == c
RB_OP_NOT          = 24  # reg[a] = !truthy(reg[b])
RB_OP_NEG          = 25  # reg[a] = -reg[b]
RB_OP_BIT_AND      = 26  # reg[a] = reg[b] & reg[c]
RB_OP_BIT_OR       = 27  # reg[a] = reg[b] | reg[c]
RB_OP_BIT_XOR      = 28  # reg[a] = reg[b] ^ reg[c]
RB_OP_SHL          = 29  # reg[a] = reg[b] << reg[c]
RB_OP_SHR          = 30  # reg[a] = reg[b] >> reg[c]
RB_OP_JMP          = 31  # pc = a
RB_OP_JMP_FALSE    = 32  # if !truthy(reg[a]) then pc = b
RB_OP_JMP_TRUE     = 33  # if truthy(reg[a]) then pc = b
# The negative branches test the falsiness of Ruby's < or <= result.
RB_OP_JGE          = 34  # branch to c unless reg[a] < reg[b]
RB_OP_JGT          = 35  # branch to c unless reg[a] <= reg[b]
RB_OP_JGE_IMM      = 36  # branch to c unless reg[a] < b
RB_OP_JGT_IMM      = 37  # branch to c unless reg[a] <= b
RB_OP_JLT          = 38  # branch to c if reg[a] < reg[b]
RB_OP_JLE          = 39  # branch to c if reg[a] <= reg[b]
RB_OP_JLT_IMM      = 40  # branch to c if reg[a] < b
RB_OP_JLE_IMM      = 60  # branch to c if reg[a] <= b
RB_OP_CALL_SELF    = 41  # reg[a] = self.<names[b]>(reg[c..c+k-1]) (aux = k)
RB_OP_SEND         = 42  # reg[a] = reg[b].<names[c]>(...) (aux = [arg_base, argc])
RB_OP_ARRAY_NEW    = 43  # reg[a] = [reg[b]..reg[b+c-1]]
RB_OP_IDX_GET      = 44  # reg[a] = reg[b][reg[c]]
RB_OP_IDX_SET      = 45  # reg[a][reg[b]] = reg[c]
RB_OP_IVAR_GET     = 46  # reg[a] = self.@<names[b]>
RB_OP_IVAR_SET     = 47  # self.@<names[a]> = reg[b]
RB_OP_STR_LIT      = 48  # b indexes literal bytes and source encoding, c is frozen
RB_OP_POS          = 49  # reg[a] = +reg[b]
RB_OP_CONST_GET    = 50  # reg[a] = resolve_const(names[b])
RB_OP_MATCH        = 51  # reg[a] = reg[b].match(reg[c]) (fast RbRegexp#match)
RB_OP_TO_I         = 52  # reg[a] = reg[b].to_i (fast RbString#to_i / Integer)
RB_OP_SIZE         = 53  # reg[a] = reg[b].size (fast Array/RbString/RbHash)
RB_OP_MUL_IMM      = 54  # reg[a] = reg[b] * c (inline i64 immediate)
RB_OP_MOD_IMM      = 55  # reg[a] = reg[b] % c (inline positive i64 floor mod)
RB_OP_ENV_GET      = 57  # reg[a] = enclosing environment[names[b]]
RB_OP_ENV_SET      = 58  # enclosing environment[names[b]] = reg[a]
RB_OP_YIELD        = 56  # suspend external iteration with reg[b..b+c), resume into reg[a]
RB_OP_SHL_LITERAL  = 59  # reg[a] = reg[b] << string literal at sites[pc]
RB_OP_BIT_AND_IMM  = 61  # reg[a] = reg[b] & c
RB_OP_BIT_OR_IMM   = 62  # reg[a] = reg[b] | c
RB_OP_BIT_XOR_IMM  = 63  # reg[a] = reg[b] ^ c
RB_OP_ADD_BRANCH   = 64  # ADD_IMM followed by a test of the updated register
RB_OP_MUL_ADD      = 65  # MUL followed by ADD or ADD_IMM using the product
RB_OP_MUL_IMM_ADD  = 66  # MUL_IMM followed by ADD or ADD_IMM using the product
RB_OP_HASH_NEW     = 67  # reg[a] = hash of c alternating keys and values starting at b
RB_OP_GVAR_GET     = 68  # reg[a] = global[names[b]]
RB_OP_GVAR_SET     = 69  # global[names[b]] = reg[a]

RB_WIRE_HOT_TRIPS = 512
RB_WIRE_WARM_CALLS = 64

# A method waiting for another batch need not retain a block or frame.
+ RbWireBatch
  rw :left

  -> new(@left)
    nil

# One specialization per independently reachable loop. The VM evaluates
# return and break expressions after the region commits its locals.
+ RbWireRegion
  ro :first, :valued, :exits, :breaks
  rw :stop, :code, :rejected

  -> new(@first, @valued)
    @exits = {}
    @breaks = {}
    @code = nil
    @rejected = false

+ RbBytecode
  rw :name, :arity, :frame_size, :instructions, :nops
  rw :consts, :names, :aux, :local_names, :sites
  rw :ic_epoch, :ic_cls, :ic_code, :def_env, :block_env, :needs_scope, :owner, :callee
  rw :wire_hits, :wire_work, :wire_code, :wire_entry, :wire_regions, :wire_partial, :wire_direct
  rw :wire_profile, :wire_wait
  ro :profile_sends, :simple_loop

  -> new(@name, @arity, @frame_size, @instructions, @nops, @consts, @names, @aux, @local_names = nil)
    @wire_hits = -1
    @wire_work = 0
    @wire_wait = nil
    @wire_profile = nil
    @profile_sends = false
    @simple_loop = true
    @wire_code = nil
    @wire_entry = 0
    @wire_regions = nil
    @wire_partial = false
    @wire_direct = false
    @owner = nil
    @callee = nil
    @def_env = nil
    @block_env = nil
    @needs_scope = false
    @ic_epoch = i64[@nops]
    @ic_cls = []
    @ic_code = []
    i = 0
    while i < @nops
      op = @instructions[4 * i]
      @profile_sends = true if op == RB_OP_SEND || op == RB_OP_CALL_SELF || op == RB_OP_HASH_NEW
      # The cheap-loop estimate is for register operations. A trip
      # with dispatch, allocation, or a collection lookup costs more.
      if (op >= RB_OP_CALL_SELF && op <= RB_OP_SIZE) || op == RB_OP_SHL || op == RB_OP_SHL_LITERAL ||
         op == RB_OP_HASH_NEW || op == RB_OP_GVAR_GET || op == RB_OP_GVAR_SET
        @simple_loop = false
      # Match variables and trace_var callbacks need the method's scope.
      @needs_scope = true if op == RB_OP_MATCH || op == RB_OP_GVAR_GET || op == RB_OP_GVAR_SET
      @ic_epoch[i] = -1
      @ic_cls.push(nil)
      @ic_code.push(nil)
      i += 1

+ RbCompiler
  rw :failed, :locals, :local_list, :next_reg, :max_reg, :ops, :a, :b, :c, :consts, :names, :aux
  rw :loop_breaks, :loop_nexts, :loop_redos, :outer_env, :is_block

  -> new(name, params, @outer_env = nil, @is_block = false, @producer = false)
    @name = name
    @failed = false
    @locals = {}
    @local_list = []
    @next_reg = 0
    @max_reg = 0
    @ops = []
    @a = []
    @b = []
    @c = []
    @consts = []
    @names = []
    @aux = []
    @sites = []
    @loop_breaks = []
    @loop_nexts = []
    @loop_redos = []
    @has_loop = false
    @regions = nil
    @region = nil
    i = 0
    while i < params.size
      p = params[i]
      if p[0] != :req
        @failed = true
        break
      @locals[p[1]] = @next_reg
      @local_list.push(p[1])
      @next_reg += 1
      i += 1
    @max_reg = @next_reg

  -> seed_locals(names)
    return nil if names == nil
    names.each ->(nm) local_slot(nm)
    nil

  -> alloc_reg
    r = @next_reg
    @next_reg += 1
    @max_reg = @next_reg if @next_reg > @max_reg
    r

  -> captured?(nm)
    @is_block && !@locals.has_key?(nm) && @outer_env != nil && @outer_env.has?(nm)

  -> local_slot(nm)
    return @locals[nm] if @locals.has_key?(nm)
    return -1 if captured?(nm)
    r = alloc_reg()
    @locals[nm] = r
    @local_list.push(nm)
    r

  -> add_const(v)
    idx = @consts.size
    @consts.push(v)
    idx

  -> add_name(nm)
    i = 0
    while i < @names.size
      return i if @names[i] == nm
      i += 1
    idx = @names.size
    @names.push(nm)
    idx

  -> emit(op, av = 0, bv = 0, cv = 0, auxv = nil)
    pc = @ops.size
    @ops.push(op)
    @a.push(av)
    @b.push(bv)
    @c.push(cv)
    @aux.push(auxv)
    @sites.push(nil)
    pc

  -> patch_a(pc, v)
    @a[pc] = v

  -> patch_b(pc, v)
    @b[pc] = v

  -> patch_c(pc, v)
    @c[pc] = v

  # Pre-scan all assigned local variable names in the body so Ruby lexical scoping is exact.
  -> prescan_locals(node)
    return nil if node == nil || @failed
    if node.is_a?(Array)
      node.each ->(x) prescan_locals(x)
      return nil
    return nil if !node.is_a?(RbNode)
    k = node.kind
    if k == :if && node.a.kind == :regex
      @failed = true
      return nil
    if k == :assign && node.a.kind == :var
      local_slot(node.a.a)
    elsif k == :compound_assign && node.b.kind == :var
      local_slot(node.b.a)
    elsif k == :block || k == :lambda || k == :class_def || k == :module_def || k == :method_def ||
          k == :singleton_class || k == :begin || k == :case_in || k == :pat_test || k == :super ||
          (k == :yield && !@producer) || k == :defined || k == :alias || k == :undef || k == :multi_assign || k == :for ||
          (@is_block && (k == :return || k == :break || k == :next || k == :redo || k == :retry))
      @failed = true
      return nil
    prescan_locals(node.a)
    prescan_locals(node.b)
    prescan_locals(node.c)
    prescan_locals(node.d)
    nil

  -> compile_stmts(stmts, dst)
    if stmts == nil || stmts.size == 0
      emit(RB_OP_NIL, dst) if dst >= 0
      return nil
    last = stmts.size - 1
    i = 0
    first = @ops.size
    while i < stmts.size && !@failed
      target = i == last ? dst : -1
      before = @ops.size
      compile_expr(stmts[i], target, first)
      # Include adjacent, unconditional initializers in the loop's
      # induction proof. Never cross the join at a statement boundary.
      if @ops.size != before + 1 || @a[before] >= @locals.size ||
         (@ops[before] != RB_OP_INT && !(@ops[before] == RB_OP_MOV && @b[before] < @locals.size))
        first = @ops.size
      i += 1
    nil

  # Instruction operands are machine words. Larger Ruby integers use
  # the constant pool, including in compound assignments and branches.
  -> immediate?(node)
    node.kind == :int && node.a >= -1000000000 && node.a <= 1000000000

  -> compile_cond_jump(cond, on_true, target)
    if cond.kind == :binary_op && (cond.a == "<" || cond.a == "<=")
      left = alloc_temp(cond.b, !plain_operand?(cond.c))
      if immediate?(cond.c)
        right = cond.c.a
        op = cond.a == "<" ? (on_true ? RB_OP_JLT_IMM : RB_OP_JGE_IMM) : (on_true ? RB_OP_JLE_IMM : RB_OP_JGT_IMM)
      else
        right = alloc_temp(cond.c)
        op = cond.a == "<" ? (on_true ? RB_OP_JLT : RB_OP_JGE) : (on_true ? RB_OP_JLE : RB_OP_JGT)
      return [emit(op, left, right, target), :c]
    rc = alloc_temp(cond)
    [emit(on_true ? RB_OP_JMP_TRUE : RB_OP_JMP_FALSE, rc, target), :b]

  # A local register can be read in place across another plain operand.
  # A bare name outside @locals can be a method call or a captured variable.
  -> plain_operand?(node)
    case node.kind
    when :var then @locals.has_key?(node.a)
    when :int, :float, :bool, :nil, :self, :symbol then true
    else false

  # A later operand can assign to the local whose value we just read.
  -> alloc_temp(node, preserve = false)
    if !preserve && node.kind == :var && @locals.has_key?(node.a)
      return @locals[node.a]
    r = alloc_reg()
    compile_expr(node, r)
    r

  # A single argument is already contiguous, even if it lives in a local.
  -> compile_arguments(args)
    return alloc_temp(args[0]) if args.size == 1
    base = @next_reg
    i = 0
    while i < args.size
      r = alloc_reg()
      compile_expr(args[i], r)
      i += 1
    base

  -> compile_expr(n, dst, first = nil)
    return nil if @failed
    if n == nil
      emit(RB_OP_NIL, dst) if dst >= 0
      return nil
    save_reg = @next_reg
    discard = dst < 0
    # -1 is a compiler sentinel, never an address in the register stack.
    if discard && (n.kind == :unary_op || n.kind == :not || n.kind == :and || n.kind == :or || n.kind == :array || n.kind == :hash || n.kind == :index || n.kind == :const_ref)
      dst = alloc_reg()
      discard = false
    case n.kind
    when :int
      if !discard
        v = n.a
        if v >= -1000000000 && v <= 1000000000
          emit(RB_OP_INT, dst, v)
        else
          emit(RB_OP_CONST, dst, add_const(v))
    when :float
      emit(RB_OP_CONST, dst, add_const(n.a)) if !discard
    when :bool
      emit(RB_OP_BOOL, dst, n.a ? 1 : 0) if !discard
    when :nil
      emit(RB_OP_NIL, dst) if !discard
    when :self
      emit(RB_OP_SELF, dst) if !discard
    when :symbol
      emit(RB_OP_CONST, dst, add_const(RbSym.new(n.a, n.b == nil ? RB_ENC_UTF8 : n.b))) if !discard
    when :regex
      n.d = RbRegexp.new(n.a, n.b == nil ? "" : n.b, RB_ENC_UTF8, true) if n.d == nil
      if n.d.compile_err != nil || n.d.repeat_warning
        n.d = nil
        @failed = true
      else
        emit(RB_OP_CONST, dst, add_const(n.d)) if !discard
    when :string
      emit(RB_OP_STR_LIT, dst, add_const([n.a, n.c]), n.b == true ? 1 : (n.b == :chilled ? 2 : 0)) if !discard
      @sites[@ops.size - 1] = n if !discard
    when :var
      if @locals.has_key?(n.a)
        if !discard
          slot = @locals[n.a]
          emit(RB_OP_MOV, dst, slot) if dst != slot
      elsif n.a == "eval" || n.a == "binding" || (n.a == "block_given?" && !@producer)
        @failed = true
      elsif captured?(n.a)
        emit(RB_OP_ENV_GET, dst, add_name(n.a)) if !discard
      else
        rd = discard ? alloc_reg() : dst
        emit(RB_OP_CALL_SELF, rd, add_name(n.a), 0, 0)
        @sites[@ops.size - 1] = n
    when :ivar
      emit(RB_OP_IVAR_GET, dst, add_name(n.a)) if !discard
    when :gvar
      # A read can warn, consult a hook or resolve a special variable.
      emit(RB_OP_GVAR_GET, discard ? alloc_reg() : dst, add_name(n.a))
    when :const_ref
      emit(RB_OP_CONST_GET, dst, add_name(n.a)) if !discard
    when :assign
      t = n.a
      if t.kind == :var
        slot = local_slot(t.a)
        # Only write straight to the local if the RHS writes its destination
        # once, at the end. In particular, && and || need a temporary.
        direct = slot >= 0 && (plain_operand?(n.b) || n.b.kind == :binary_op || n.b.kind == :index)
        value = direct ? slot : alloc_reg()
        compile_expr(n.b, value, first)
        if slot < 0
          emit(RB_OP_ENV_SET, value, add_name(t.a))
        elsif !direct
          emit(RB_OP_MOV, slot, value)
        emit(RB_OP_MOV, dst, value) if !discard && dst != value
      elsif t.kind == :gvar
        rv = discard ? alloc_reg() : dst
        compile_expr(n.b, rv)
        emit(RB_OP_GVAR_SET, rv, add_name(t.a))
      elsif t.kind == :ivar
        rv = discard ? alloc_reg() : dst
        compile_expr(n.b, rv)
        emit(RB_OP_IVAR_SET, add_name(t.a), rv)
        @sites[@ops.size - 1] = t
      elsif t.kind == :index && t.b.size == 1
        save = !plain_operand?(n.b)
        r_arr = alloc_temp(t.a, save || !plain_operand?(t.b[0]))
        r_idx = alloc_temp(t.b[0], save)
        rv = discard ? alloc_reg() : dst
        compile_expr(n.b, rv)
        emit(RB_OP_IDX_SET, r_arr, r_idx, rv)
      else
        @failed = true
    when :compound_assign
      op = n.a
      t = n.b
      if (t.kind == :var || t.kind == :ivar) && (op == "+=" || op == "-=" || op == "*=" || op == "/=" || op == "%=")
        # Save the original value before evaluating a potentially mutating RHS.
        ivar = t.kind == :ivar
        slot = ivar ? alloc_reg() : local_slot(t.a)
        outer = slot < 0
        if ivar
          field = add_name(t.a)
          emit(RB_OP_IVAR_GET, slot, field)
        elsif outer
          slot = alloc_reg()
          emit(RB_OP_ENV_GET, slot, add_name(t.a))
        if op == "+=" && immediate?(n.c)
          emit(RB_OP_ADD_IMM, slot, slot, n.c.a)
        elsif op == "-=" && immediate?(n.c)
          emit(RB_OP_SUB_IMM, slot, slot, n.c.a)
        elsif op == "*=" && immediate?(n.c)
          emit(RB_OP_MUL_IMM, slot, slot, n.c.a)
        elsif op == "%=" && immediate?(n.c) && n.c.a > 0
          emit(RB_OP_MOD_IMM, slot, slot, n.c.a)
        else
          old = (outer || ivar || plain_operand?(n.c)) ? slot : alloc_temp(t, true)
          r2 = alloc_temp(n.c)
          bop = op == "+=" ? RB_OP_ADD : (op == "-=" ? RB_OP_SUB : (op == "*=" ? RB_OP_MUL : (op == "/=" ? RB_OP_DIV : RB_OP_MOD)))
          emit(bop, slot, old, r2)
          @sites[@ops.size - 1] = n if bop == RB_OP_DIV || bop == RB_OP_MOD
        if ivar
          emit(RB_OP_IVAR_SET, field, slot)
          @sites[@ops.size - 1] = t
        emit(RB_OP_ENV_SET, slot, add_name(t.a)) if outer
        emit(RB_OP_MOV, dst, slot) if !discard && dst != slot
      else
        @failed = true
    when :unary_op
      r1 = alloc_temp(n.b)
      if n.a == "!"
        emit(RB_OP_NOT, dst, r1)
      elsif n.a == "-@"
        emit(RB_OP_NEG, dst, r1)
      elsif n.a == "+@"
        emit(RB_OP_POS, dst, r1)
      else
        @failed = true
    when :not
      r1 = alloc_temp(n.a)
      emit(RB_OP_NOT, dst, r1)
    when :and
      compile_expr(n.a, dst)
      jf = emit(RB_OP_JMP_FALSE, dst, 0)
      compile_expr(n.b, dst)
      patch_b(jf, @ops.size)
    when :or
      compile_expr(n.a, dst)
      jt = emit(RB_OP_JMP_TRUE, dst, 0)
      compile_expr(n.b, dst)
      patch_b(jt, @ops.size)
    when :binary_op
      op = n.a
      rd = discard ? alloc_reg() : dst
      if (op == "+" || op == "-") && immediate?(n.c)
        r1 = alloc_temp(n.b)
        emit(op == "+" ? RB_OP_ADD_IMM : RB_OP_SUB_IMM, rd, r1, n.c.a)
      elsif op == "*" && immediate?(n.c)
        r1 = alloc_temp(n.b)
        emit(RB_OP_MUL_IMM, rd, r1, n.c.a)
      elsif op == "%" && immediate?(n.c) && n.c.a > 0
        r1 = alloc_temp(n.b)
        emit(RB_OP_MOD_IMM, rd, r1, n.c.a)
      elsif (op == "&" || op == "|" || op == "^") && immediate?(n.c)
        r1 = alloc_temp(n.b)
        bop = op == "&" ? RB_OP_BIT_AND_IMM : (op == "|" ? RB_OP_BIT_OR_IMM : RB_OP_BIT_XOR_IMM)
        emit(bop, rd, r1, n.c.a)
      elsif (op == "<" || op == "<=" || op == "==") && immediate?(n.c)
        r1 = alloc_temp(n.b)
        bop = op == "<" ? RB_OP_LT_IMM : (op == "<=" ? RB_OP_LE_IMM : RB_OP_EQ_IMM)
        emit(bop, rd, r1, n.c.a)
      elsif op == "<<" && n.c.kind == :string
        # The builtin String writer only needs the literal's bytes. Retain
        # the node for calls that need a real argument (including Array#<<).
        r1 = alloc_temp(n.b)
        site = emit(RB_OP_SHL_LITERAL, rd, r1)
        @sites[site] = n.c
      else
        r1 = alloc_temp(n.b, !plain_operand?(n.c))
        r2 = alloc_temp(n.c)
        case op
        when "+"
          emit(RB_OP_ADD, rd, r1, r2)
          @sites[@ops.size - 1] = n
        when "-" then emit(RB_OP_SUB, rd, r1, r2)
        when "*" then emit(RB_OP_MUL, rd, r1, r2)
        when "/", "%"
          emit(op == "/" ? RB_OP_DIV : RB_OP_MOD, rd, r1, r2)
          @sites[@ops.size - 1] = n
        when "<" then emit(RB_OP_LT, rd, r1, r2)
        when "<=" then emit(RB_OP_LE, rd, r1, r2)
        when ">" then emit(RB_OP_GT, rd, r1, r2)
        when ">=" then emit(RB_OP_GE, rd, r1, r2)
        when "==" then emit(RB_OP_EQ, rd, r1, r2)
        when "!=" then emit(RB_OP_NEQ, rd, r1, r2)
        when "&" then emit(RB_OP_BIT_AND, rd, r1, r2)
        when "|" then emit(RB_OP_BIT_OR, rd, r1, r2)
        when "^" then emit(RB_OP_BIT_XOR, rd, r1, r2)
        when "<<" then emit(RB_OP_SHL, rd, r1, r2)
        when ">>" then emit(RB_OP_SHR, rd, r1, r2)
        else
          @failed = true
    when :if
      jp = compile_cond_jump(n.a, false, 0)
      compile_stmts(n.b, dst)
      has_else = n.c != nil && n.c.size > 0
      jend = has_else || !discard ? emit(RB_OP_JMP, 0) : nil
      if jp[1] == :c
        patch_c(jp[0], @ops.size)
      else
        patch_b(jp[0], @ops.size)
      if jend != nil
        compile_stmts(n.c, dst)
        patch_a(jend, @ops.size)
    when :while
      @has_loop = true
      # The only live inputs of a loop are locals. A surrounding
      # expression's temporaries remain in the VM frame throughout.
      candidate = n.d != true && @loop_breaks.size == 0 && !@is_block && !@producer
      if candidate
        @region = RbWireRegion.new(first == nil ? @ops.size : first, !discard)
      # Put the test at the bottom so each iteration needs just one branch.
      # Pre-test loops jump to it once on entry. begin/end loops fall through.
      entry = n.d == true ? nil : emit(RB_OP_JMP, 0)
      body = @ops.size
      breaks = [dst]
      nexts = []
      @loop_breaks.push(breaks)
      @loop_nexts.push(nexts)
      compile_stmts(n.b, -1)
      test = @ops.size
      patch_a(entry, test) if entry != nil
      compile_cond_jump(n.a, n.c != true, body)
      if candidate
        # Fall through to the nil instruction. A valued break resumes
        # at its expression and jumps over nil with the actual result.
        @region.stop = @ops.size
        @regions = [] if @regions == nil
        @regions.push(@region)
        @region = nil
      emit(RB_OP_NIL, dst) if !discard
      after_end = @ops.size
      @loop_breaks.pop
      @loop_nexts.pop
      i = 1
      while i < breaks.size
        patch_a(breaks[i], after_end)
        i += 1
      nexts.each ->(np) patch_a(np, test)
    when :break
      if @loop_breaks.size == 0
        @failed = true
      else
        targets = @loop_breaks[@loop_breaks.size - 1]
        start = @ops.size
        compile_expr(n.a, targets[0])
        targets.push(emit(RB_OP_JMP, 0))
        if @region != nil && @region.valued && @loop_breaks.size == 1
          @region.exits[start] = @ops.size
          @region.breaks[start] = true
    when :next
      if @loop_nexts.size == 0
        @failed = true
      else
        compile_expr(n.a, -1) if n.a != nil
        jp = emit(RB_OP_JMP, 0)
        @loop_nexts[@loop_nexts.size - 1].push(jp)
    when :return
      start = @ops.size
      # RET consumes its operand immediately, so a local needs no copy.
      if n.a == nil
        rd = discard ? alloc_reg() : dst
        emit(RB_OP_NIL, rd)
      else
        rd = alloc_temp(n.a)
      emit(RB_OP_RET, rd)
      @region.exits[start] = @ops.size if @region != nil
    when :hash
      # Capture all operands first. Hashing a key may call back into Ruby.
      base = @next_reg
      n.a.each ->(pair)
        if pair[0] == nil
          @failed = true
        else
          compile_expr(pair[0], alloc_reg())
          compile_expr(pair[1], alloc_reg())
      if !@failed
        emit(RB_OP_HASH_NEW, dst, base, n.a.size * 2)
        @sites[@ops.size - 1] = n
    when :array
      n.a.each ->(el) @failed = true if el.is_a?(RbNode) && el.kind == :splat
      if !@failed
        base = @next_reg
        i = 0
        while i < n.a.size
          r = alloc_reg()
          compile_expr(n.a[i], r)
          i += 1
        emit(RB_OP_ARRAY_NEW, dst, base, n.a.size)
        @sites[@ops.size - 1] = n
    when :index
      if n.b.size == 1
        r_arr = alloc_temp(n.a, !plain_operand?(n.b[0]))
        r_idx = alloc_temp(n.b[0])
        emit(RB_OP_IDX_GET, dst, r_arr, r_idx)
      else
        @failed = true
    when :yield
      if !@producer || n.b.size > 0
        @failed = true
      else
        rd = discard ? alloc_reg() : dst
        base = @next_reg
        i = 0
        while i < n.a.size
          alloc_reg()
          i += 1
        i = 0
        while i < n.a.size
          compile_expr(n.a[i], base + i)
          i += 1
        emit(RB_OP_YIELD, rd, base, n.a.size)
    when :call
      spec = n.c
      if spec[1].size > 0 || spec[2] != nil || spec[3] != nil || n.b == "eval" || n.b == "binding" || (n.b == "block_given?" && !@producer)
        @failed = true
      else
        pargs = spec[0]
        pargs.each ->(pa) @failed = true if pa.is_a?(RbNode) && pa.kind == :splat
        if !@failed
          nm_idx = add_name(n.b)
          rd = discard ? alloc_reg() : dst
          argc = pargs.size
          if n.a == nil
            base = compile_arguments(pargs)
            emit(RB_OP_CALL_SELF, rd, nm_idx, base, argc)
          else
            save = argc > 1 || (argc == 1 && !plain_operand?(pargs[0]))
            r_recv = alloc_temp(n.a, save)
            if n.b == "[]" && argc == 1
              r_idx = alloc_temp(pargs[0])
              emit(RB_OP_IDX_GET, rd, r_recv, r_idx)
            elsif n.b == "[]=" && argc == 2
              r_idx = alloc_temp(pargs[0], !plain_operand?(pargs[1]))
              compile_expr(pargs[1], rd)
              emit(RB_OP_IDX_SET, r_recv, r_idx, rd)
            elsif n.b == "match" && argc == 1
              r_arg = alloc_temp(pargs[0])
              emit(RB_OP_MATCH, rd, r_recv, r_arg)
            elsif n.b == "to_i" && argc == 0
              emit(RB_OP_TO_I, rd, r_recv)
            elsif (n.b == "size" || n.b == "length") && argc == 0
              emit(RB_OP_SIZE, rd, r_recv, nm_idx)
            else
              base = compile_arguments(pargs)
              emit(RB_OP_SEND, rd, r_recv, nm_idx, [base, argc])
          @sites[@ops.size - 1] = n
    else
      @failed = true
    @next_reg = save_reg if @next_reg > save_reg
    nil

  -> valid_reg?(r)
    r >= 0 && r < @max_reg

  # Check register operands before writing the instruction stream.
  # Jump targets, names and signed immediates are not register numbers.
  -> valid_operands?(i)
    op = @ops[i]
    a = @a[i]
    b = @b[i]
    c = @c[i]
    return a >= 0 && a < @ops.size if op == RB_OP_JMP
    return valid_reg?(b) if op == RB_OP_IVAR_SET
    return false if !valid_reg?(a)
    case op
    when RB_OP_MOV, RB_OP_ADD_IMM, RB_OP_SUB_IMM, RB_OP_MUL_IMM, RB_OP_MOD_IMM, RB_OP_LT_IMM, RB_OP_LE_IMM, RB_OP_EQ_IMM, RB_OP_NEG, RB_OP_NOT, RB_OP_SIZE, RB_OP_TO_I, RB_OP_SHL_LITERAL, RB_OP_BIT_AND_IMM, RB_OP_BIT_OR_IMM, RB_OP_BIT_XOR_IMM
      valid_reg?(b)
    when RB_OP_JGE, RB_OP_JGT, RB_OP_JLT, RB_OP_JLE
      valid_reg?(b) && c >= 0 && c < @ops.size
    when RB_OP_JGE_IMM, RB_OP_JGT_IMM, RB_OP_JLT_IMM, RB_OP_JLE_IMM
      c >= 0 && c < @ops.size
    when RB_OP_JMP_FALSE, RB_OP_JMP_TRUE
      b >= 0 && b < @ops.size
    when RB_OP_ADD, RB_OP_SUB, RB_OP_MUL, RB_OP_DIV, RB_OP_MOD, RB_OP_LT, RB_OP_LE, RB_OP_GT, RB_OP_GE, RB_OP_EQ, RB_OP_NEQ, RB_OP_BIT_AND, RB_OP_BIT_OR, RB_OP_BIT_XOR, RB_OP_SHL, RB_OP_SHR, RB_OP_IDX_GET, RB_OP_IDX_SET, RB_OP_MATCH
      valid_reg?(b) && valid_reg?(c)
    when RB_OP_CALL_SELF
      @aux[i] == 0 || (valid_reg?(c) && valid_reg?(c + @aux[i] - 1))
    when RB_OP_SEND
      spec = @aux[i]
      valid_reg?(b) && (spec[1] == 0 || (valid_reg?(spec[0]) && valid_reg?(spec[0] + spec[1] - 1)))
    when RB_OP_ARRAY_NEW, RB_OP_HASH_NEW, RB_OP_YIELD
      c == 0 || (valid_reg?(b) && valid_reg?(b + c - 1))
    else
      true

  # Mark the first instruction only. The second keeps its own address
  # and operands for jumps into the pair (including loop entry and next)
  # and for resuming normal dispatch after a Ruby operator call.
  -> paired_opcode(i)
    op = @ops[i]
    return op if @producer || i + 1 >= @ops.size
    j = i + 1
    if op == RB_OP_ADD_IMM && @a[i] == @a[j]
      case @ops[j]
      when RB_OP_JLT, RB_OP_JLE, RB_OP_JLT_IMM, RB_OP_JLE_IMM
        return RB_OP_ADD_BRANCH
    elsif op == RB_OP_MUL || op == RB_OP_MUL_IMM
      if (@ops[j] == RB_OP_ADD && (@b[j] == @a[i] || @c[j] == @a[i])) || (@ops[j] == RB_OP_ADD_IMM && @b[j] == @a[i])
        return op == RB_OP_MUL ? RB_OP_MUL_ADD : RB_OP_MUL_IMM_ADD
    op

  -> finish
    return nil if @failed
    n = @ops.size
    # Keep operands together. Branches, call sites and suspended producers
    # still address instructions by number, independent of the word offset.
    instructions = i64[n * 4]
    i = 0
    while i < n
      raise "invalid Ruby bytecode operand in " + @name + " at " + i.to_s if !valid_operands?(i)
      instructions[4 * i] = paired_opcode(i)
      instructions[4 * i + 1] = @a[i]
      instructions[4 * i + 2] = @b[i]
      instructions[4 * i + 3] = @c[i]
      i += 1
    code = RbBytecode.new(@name, @locals.size, @max_reg + 2, instructions, n, @consts, @names, @aux, @local_list)
    code.sites = @sites
    if @has_loop && !@is_block && !@producer
      code.wire_hits = 0
      # A constructor can run arbitrary Ruby. Leave straight-line setup
      # in the VM and enter WIRE only at a complete local assignment.
      i = 0
      while i + 1 < n
        op = @ops[i]
        break if op == RB_OP_RET || op == RB_OP_JMP || op == RB_OP_JMP_TRUE || op == RB_OP_JMP_FALSE
        break if op == RB_OP_JGE || op == RB_OP_JGT || op == RB_OP_JLT || op == RB_OP_JLE
        break if op == RB_OP_JGE_IMM || op == RB_OP_JGT_IMM || op == RB_OP_JLT_IMM || op == RB_OP_JLE_IMM
        if op == RB_OP_SEND && @names[@c[i]] == "new" && @ops[i + 1] == RB_OP_MOV &&
           @b[i + 1] == @a[i] && @a[i + 1] < @locals.size
          code.wire_entry = i + 2
        i += 1
      code.wire_regions = @regions
    code

-> rb_compile_method_bytecode(m, producer = false)
  return nil if m == nil || m.native_fn != nil || m.is_closure || m.body == nil || m.activated != nil
  comp = RbCompiler.new(m.name, m.params, nil, false, producer)
  return nil if comp.failed
  comp.prescan_locals(m.body)
  return nil if comp.failed
  ret_reg = comp.alloc_reg()
  comp.compile_stmts(m.body, ret_reg)
  return nil if comp.failed
  comp.emit(RB_OP_RET, ret_reg)
  bc = comp.finish()
  return nil if bc == nil
  bc.def_env = m.def_env
  bc.callee = m.callee
  bc.owner = m.origin == nil ? m.owner : m.origin.owner
  bc.arity = m.params.size
  bc

-> rb_compile_block_bytecode(pr)
  return nil if pr == nil || pr.native_fn != nil || pr.body == nil || pr.activated != nil
  comp = RbCompiler.new("<block>", pr.params, pr.env, true)
  return nil if comp.failed
  comp.prescan_locals(pr.body)
  return nil if comp.failed
  ret_reg = comp.alloc_reg()
  comp.compile_stmts(pr.body, ret_reg)
  return nil if comp.failed
  comp.emit(RB_OP_RET, ret_reg)
  bc = comp.finish()
  return nil if bc == nil
  bc.block_env = pr.env
  bc.arity = pr.params.size
  bc

-> rb_compile_stmts_bytecode(stmts, seed_names = nil)
  comp = RbCompiler.new("<main>", [])
  comp.seed_locals(seed_names)
  comp.prescan_locals(stmts)
  return nil if comp.failed
  ret_reg = comp.alloc_reg()
  comp.compile_stmts(stmts, ret_reg)
  return nil if comp.failed
  comp.emit(RB_OP_RET, ret_reg)
  bc = comp.finish()
  return nil if bc == nil
  bc.arity = 0
  bc
