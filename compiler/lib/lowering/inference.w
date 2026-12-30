# Lowering / inference — expression type inference (infer_type) and
# function return-type inference over the AST, consulted by nearly
# every lowering worker.
#
# EVIDENCE POLICY. A non-nil answer here authorizes lowering to UNBOX and
# to elide runtime tag guards, so a wrong answer is a silent wrong number,
# never an error. Every arm must therefore rest on one of three kinds of
# evidence, and anything weaker answers nil ("unknown: box it, keep the
# guard"):
#   declared    — a `## T` ascription, a typed signature, a declared field,
#                 a raw-ABI intrinsic (`$value`, wvalue_bits, ccall_nobox);
#   literal     — the node IS a literal of that type, or a constructor whose
#                 result type is fixed (`i64[n]`, `Array.new`, Math.*);
#   closed-form — the result type follows from the operand types by the
#                 language's own rules (int ⊕ int, float ⊕ float, `.size`
#                 of an array is a machine int, string ⊕ string is text).
# Name-based guesses about an UNKNOWN receiver are not evidence. `to_i` is a
# machine integer only for a receiver that is one. Text, a float, a boxed
# integer or an unknown value can answer with a heap BigInt, so the result
# stays a boxed `:int`; so does `floor`, `ceil` and `round` of a float. `to_s` still answers by name (see its comment)
# because the compiler's own sources depend on it.
#
# TUNGSTEN_INFER=boxed is the reference oracle: every untyped decimal
# integer literal answers :int and integer arithmetic never picks a machine
# width, so all untyped integer arithmetic takes the guarded, promoting
# runtime path. Diffing a program's output between the default and boxed
# modes localizes an unsound arm without a second engine (compare with
# scripts/parity.sh, which diffs engines instead).
#
# This file deliberately has no `use` directives — see pass_registry.w
# for the rationale (path resolution from compiler/lib/lowering/).

# Does `a[index]` answer a slice: a range literal, or an index that
# mark_range_indices found to hold a range (range_indices.w)?
-> range_index?(index)
  if !is_ast_node?(index)
    return false
  ast_kind(index) == :range || (ast_kind(index) == :type_ascription && index.type_hint == "range")

# Is `x.to_i` a machine integer for a receiver of this type? A machine integer
# answers itself. A float can stand for an integer of any size.
-> machine_to_i_receiver?(t)
  t == :raw_int || is_machine_int_type(t) || is_small_int_type(t)

-> infer_type(node, var_types, fn_return_types, infer_maps = nil)
  if infer_maps == nil
    infer_maps = lowering_infer_maps
  if node == nil
    return nil
  t = ast_kind(node)
  if t == :type_ascription
    hint = ast_get(node, :type_hint)
    if hint == "w64"
      return :i64
    if hint in ("big" "bigint" "bignum")
      return :bigint
    array_etype = array_hint_element_type(hint)
    if array_etype != nil
      return typed_array_etype_to_sym(array_etype)
    return normalize_type_symbol(hint)
  case t
  when :var
    return var_types[node.name]
  when :ivar
    civ = infer_maps[:current_class_confirmed_ta_ivars]
    if civ != nil
      return civ[node.name]
    return nil
  when :int
    fmt = node.format
    if fmt == :hex_u8
      return :u8
    if fmt == :hex_u16
      return :u16
    if fmt == :hex_u32
      return :u32
    if fmt == :hex_u64
      return :u64
    if fmt == :hex_big
      return :int
    if fmt == :hex
      v = node.value
      if v >= 0 && v <= 255
        return :u8
      if v >= 0 && v <= 65535
        return :u16
      if v >= 0 && v <= 4294967295
        return :u32
      if v < 0 || (v >> 32) <= 4294967295
        return :u64
      return :int
    # A literal beyond i64 must NOT infer a machine type — the machine
    # arms emit it as a raw i64 immediate and LLVM wraps it (e.g.
    # `(0 - <77-digit literal>) * 3` silently returned an i64-wrapped
    # result). :int routes it through the boxed/guarded paths, whose
    # runtime fallbacks are BigInt-correct. Magnitude was classified at
    # PARSE time from the token text (:dec_big, int_literal_format and
    # its stage-0 twin): reading the packed node's sparse raw/value
    # fields HERE materializes it and perturbs slab-arena state, which
    # shifts block numbering between stage 1 and stage 2 — an .ll
    # identity break. `format` is an eager field; its read is
    # side-effect-free (the :hex arm's precedent).
    if fmt == :dec_big
      return :int
    if infer_maps[:boxed_mode] == true
      return :int
    return :i64
  when :string, :string_interp
    return :string
  when :symbol
    return :symbol
  when :bool
    return :bool
  when :float
    return :float
  when :array
    return :array
  when :hash_literal
    return :hash
  when :self_ref
    return var_types["__self"]
  when :wvalue
    return nil
  when :decimal
    return :decimal
  when :typed_array_new, :typed_array
    if node.element_type == "bool" || node.element_type == "u1" || node.element_type == "i1"
      return :bool_array
    etype = node.element_type
    # Non-escaping `i32[N]` (N<=255) promoted to a stack WSmallArray by
    # mark_stackable_typed_arrays: its element access must dispatch to the
    # small_array inline ops, so surface the small_array_* type.
    if typed_array_new_stack_promoted?(node)
      return small_array_etype_to_sym(etype)
    if etype in ("u4" "i4")
      return typed_array_etype_to_sym(etype)
    if etype in ("u8" "i8" "u16" "i16" "u32" "i32" "u64" "i64" "f64" "f32" "f16" "bf16" "f8_e4m3" "f8_e5m2" "w64")
      return typed_array_etype_to_sym(etype)
    return :array
  when :regex
    return :regex
  when :date, :datetime
    return :date
  when :time
    return :time
  when :month
    return :month
  when :ip4, :cidr4
    return :ip4
  when :ip6, :cidr6
    return :ip6
  when :rational
    return :rational
  when :char
    return :char
  when :codepoint
    return :codepoint
  when :duration
    return :duration
  when :currency
    return :currency
  when :quantity
    return :quantity
  when :uuid
    return :uuid
  when :gvar
    n = node.name
    # `$value` is parsed as a GVar, then lower_gvar exposes the receiver's raw
    # 64-bit content. Keep inference in agreement so `($value >> N) & M`
    # lowers to native shifts/masks rather than polymorphic w_bit_* calls.
    if n == "$value"
      return :raw_i64
    return var_types[n]
  when :view_field_var
    if node.field == "value"
      return :raw_i64
    vlayouts = infer_maps[:view_layouts]
    if vlayouts != nil && node.receiver != nil
      vrt = infer_type(node.receiver, var_types, fn_return_types, infer_maps)
      if vrt != nil
        vl = vlayouts[vrt.to_s()]
        if vl != nil && vl[node.field] != nil
          return infer_view_field_type(vl[node.field][:type])
    return nil
  when :call
    if node.receiver == nil
      if node.name == "StringBuffer"
        return :string_buffer
      if node.name == "wvalue_bits"
        return :raw_i64
      if node.name == "wvalue_from_bits"
        return :value
      if node.name == "ccall_nobox"
        # Whitelisted slab/sparse helpers return an already-boxed WValue
        # of unknown kind — type them :value so a chained call on the
        # result (`ast_get(...).each`) dispatches generically instead of
        # taking the machine-int receiver path, which reads the boxed
        # WValue as a raw handle and corrupts it. See
        # ccall_nobox_returns_wvalue? in lowering/types.w.
        fa = node.args
        if fa != nil && fa.size() >= 1 && is_ast_node?(fa[0]) && ast_kind(fa[0]) == :string && ccall_nobox_returns_wvalue?(fa[0].value)
          return :value
        return :i64
      if node.name in ("stack_alloc" "raw_load_u8" "raw_load_i8" "raw_load_u16" "raw_load_i16" "raw_load_u32" "raw_load_i32" "raw_load_u64" "raw_store_u8" "raw_store_u16" "raw_store_u32" "raw_store_u64" "ptr_load_u16" "ptr_load_u32" "ptr_load_u64" "ptr_store_u16" "ptr_store_u32" "ptr_store_u64" "raw_memcpy" "raw_memmove" "raw_memset" "raw_memcmp" "raw_malloc" "raw_calloc" "raw_realloc" "raw_free" "raw_atomic_load_u32" "raw_atomic_store_u32" "raw_atomic_load_u64" "raw_atomic_store_u64" "raw_atomic_cas_u64" "raw_atomic_fetch_add_u64" "raw_f64_to_bits" "raw_f32_to_bits" "bswap16" "bswap32" "bswap64" "popcount" "cttz" "clz" "clz32" "ctz" "ctz32" "popcount32" "array_load_u64" "array_store_u64" "prefetch")
        return :i64
      if node.name in ("raw_bits_to_f64" "raw_load_f64" "raw_store_f64")
        return :f64
      if node.name in ("raw_bits_to_f32" "raw_load_f32" "raw_store_f32")
        return :f32
      if node.name == "ccall_rawargs"
        return :value
      args = node.args
      if args != nil && args.size() > 0 && fn_return_types.size() > 0 && (infer_maps[:typed_fn_return_names] == nil || infer_maps[:typed_fn_return_names][node.name] == true)
        arg_types = inferred_arg_types(args, var_types, fn_return_types, infer_maps)
        typed_key = typed_call_signature_key(node.name, arg_types)
        typed_rt = fn_return_types[typed_key]
        if typed_rt == nil && typed_key != node.name
          wkey = widened_typed_key(fn_return_types, node.name, arg_types, "__widen_rt_index")
          if wkey != nil
            typed_rt = fn_return_types[wkey]
        if typed_rt != nil
          return normalize_type_symbol(typed_rt)
      return fn_return_types[node.name]

    if node.name in ("\[]" "[]") && node.args != nil && node.args.size() == 1 && node.receiver != nil && ast_kind(node.receiver) == :view_field_var && infer_maps[:view_layouts] != nil
      vf_recv = node.receiver.receiver
      if vf_recv != nil
        vf_rt = infer_type(vf_recv, var_types, fn_return_types, infer_maps)
        if vf_rt != nil
          vf_l = infer_maps[:view_layouts][vf_rt.to_s()]
          if vf_l != nil && vf_l[node.receiver.field] != nil
            return infer_view_inline_elem_type(vf_l[node.receiver.field][:type])
    if ast_kind(node.receiver) in (:var :class_ref)
      if node.name == "at" && node.block == nil && node.args != nil && node.args.size() == 1 && infer_maps[:raw_view_classes] != nil && infer_maps[:raw_view_classes][node.receiver.name] == true
        return normalize_type_symbol(node.receiver.name)
      static_rt = fn_return_types[node.receiver.name + "." + node.name]
      if static_rt != nil
        return normalize_type_symbol(static_rt)
    # Array#to_f64/to_f32 build a typed float buffer (ebits -64/-32) — the
    # form %f64[…]/%f32[…] literals desugar to in the parser. Typing the
    # conversion lets downstream consumers (fused pipelines, subscript fast
    # paths) treat the result exactly like a direct f64[n] constructor.
    # Guarded on an :array receiver: to_f64 on scalars returns a scalar.
    if node.name in ("to_f64" "to_f32") && (node.args == nil || node.args.size() == 0)
      conv_recv_t = infer_type(node.receiver, var_types, fn_return_types, infer_maps)
      if conv_recv_t == :array
        if node.name == "to_f64"
          return :typed_array_f64
        return :typed_array_f32
    if node.receiver != nil && node.receiver.name == "Array" && node.name == "new" && node.args != nil && node.args.size() <= 2
      return :array
    # SmallArray.new(:ebits, size) → :small_array_<ebits>. Lets downstream
    # call sites (s[i], s[i] = v, s.size, ...) take the SmallArray inline-op
    # fast path when the receiver was assigned from this constructor.
    if node.receiver != nil && node.receiver.name == "SmallArray" && node.name == "new" && node.args != nil && node.args.size() == 2
      ebits = ebits_const_value(node.args[0])
      if ebits != nil
        if ebits == 4
          return :small_array_u4
        if ebits == 8
          return :small_array_u8
        if ebits == 16
          return :small_array_u16
        if ebits == 32
          return :small_array_u32
        if ebits == 64
          return :small_array_u64
        if ebits == -4
          return :small_array_i4
        if ebits == 108
          return :small_array_i8
        if ebits == 116
          return :small_array_i16
        if ebits == 33
          return :small_array_i32
        if ebits == 66
          return :small_array_i64
        if ebits == -32
          return :small_array_f32
        if ebits == -64
          return :small_array_f64
        if ebits == -116
          return :small_array_bf16
        if ebits == -16
          return :small_array_f16
        if ebits == 65
          return :small_array
    if node.name == "lchs"
      return infer_lchs_return_type(node.args)
    # to_s always yields text (both the bare and radix forms). Every builtin
    # returns a string and user to_s methods that don't would already break
    # interpolation, so downstream sites — `.size()`, `s + x.to_s()` — may
    # take the typed-string direct routes instead of IC dispatch.
    # KNOWN GUESS (see the evidence policy above): this arm answers for an
    # unknown receiver by NAME. It cannot be retired in isolation because
    # the compiler's own sources are written against it; gating it changes
    # how the compiler compiles itself. Retiring it means annotating those
    # sites first. `raw.to_s().to_i()` is not one of them: to_s is :string,
    # and String#to_i is the :int arm below.
    if node.name == "to_s" && node.args != nil && node.args.size() <= 1
      return :string
    # Math.* compiler intrinsics always yield a float: the w_math_*
    # intercepts (lowering/method_call.w) wrap their result in w_float
    # unconditionally. Without this, an expression like `Math.sin(x) + c`
    # infers nil and the `+` falls back to a boxed w_add call instead of a
    # raw fadd — the shared-inference twin of the raw libm fast path. This
    # The shared registry includes intrinsics with source fallbacks too; those
    # fallbacks remain available to other frontends, while compiled calls use
    # the native path consistently.
    if node.receiver != nil && ast_kind(node.receiver) in (:var :class_ref :call) && node.receiver.name == "Math"
      if math_intrinsic_runtime_name(node.name, node.args.size()) != nil
        return :float
    recv_t = infer_type(node.receiver, var_types, fn_return_types, infer_maps)
    if (node.args == nil || node.args.size() == 0) && node.block == nil
      if node.name == "sqrt" && (recv_t in (:float :f64 :f32) || is_machine_int_type(recv_t))
        return recv_t in (:f64 :f32) ? :f64 : :float
      if node.name in ("abs" "sin" "cos" "tan" "asin" "acos" "atan" "cbrt" "exp" "log" "expm1" "log1p" "truncate") && recv_t in (:float :f64 :f32)
        return recv_t in (:f64 :f32) ? :f64 : :float
      if node.name in ("floor" "ceil" "round") && recv_t in (:float :f64 :f32)
        return :int
      if node.name in ("nan?" "infinite?" "finite?" "zero?" "positive?" "negative?") && recv_t in (:float :f64 :f32)
        return :bool
      if node.name in ("zero?" "nonzero?" "one?" "even?" "odd?" "positive?" "negative?") && is_integer_like_type(recv_t)
        return :bool
    if node.name == "to_i" && node.args != nil && node.args.size() == 0
      # The result may be a BigInt (`text.to_i` past 64 bits, or the
      # receiver itself), so a local holding it must keep the boxed value.
      if recv_t == :bigint
        return :bigint
      return machine_to_i_receiver?(recv_t) ? :i64 : :int
    # `a[from..to]` is a view of the array, not one of its elements.
    if node.name in ("\[]" "[]") && node.args != nil && node.args.size() == 1 && range_index?(node.args[0])
      return recv_t if recv_t == :bool_array || is_array_type?(recv_t)
      return nil
    # bool_array is its own legacy type and not in is_array_type?, so name it
     # explicitly: arr[i] returns :bool, lining up with `id_bool(x) (bool) bool`
     # typed-overload dispatch.
    if recv_t == :bool_array && node.name in ("\[]" "[]")
      return :bool
    if is_array_type?(recv_t) && node.name in ("\[]" "[]")
      elem_t = recv_t
      if is_big_array_type?(recv_t) || is_small_array_type?(recv_t)
        elem_t = small_array_to_typed_array_type(recv_t)
      if elem_t == :typed_array_w64 || elem_t == nil || recv_t == :array
        return nil
      value_t = typed_array_element_value_type(elem_t)
      if value_t != nil
        return value_t
      return :int
    if is_array_type?(recv_t) && node.name == "size"
      return :i64
    # `a.reduce(0 ## i64) -> ...` keeps its accumulator at the ascribed type
    # (lower_typed_array_iterator); map! answers the receiver.
    if is_typed_array_type?(recv_t) && node.name == "reduce" && node.block != nil && node.args != nil && node.args.size() == 1 && is_ast_node?(node.args[0]) && ast_kind(node.args[0]) == :type_ascription
      rh = normalize_type_symbol(node.args[0].type_hint)
      if is_machine_int64_type(rh) || rh == :f64
        return rh
    if is_typed_array_type?(recv_t) && node.name == "map!" && node.block != nil
      return recv_t
    if is_typed_array_type?(recv_t) && node.name in ("sort" "stable_sort" "shuffle") && (node.args == nil || node.args.size() == 0) && node.block == nil
      return recv_t
    if is_typed_array_type?(recv_t) && node.name in ("min" "max" "sum")
      if recv_t in (:typed_array_f64 :typed_array_f32 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2)
        return :float
      return :int
    if is_typed_array_type?(recv_t) && node.name in ("fastsum" "sumsq" "dot")
      if recv_t in (:typed_array_f64 :typed_array_f32 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2)
        return :float
      if recv_t in (:typed_array_i8 :typed_array_u8) && node.name == "dot"
        return :int
    if is_typed_array_type?(recv_t) && node.name in ("cross" "scale" "scale!")
      if recv_t in (:typed_array_f64 :typed_array_f32 :typed_array_bf16 :typed_array_f16 :typed_array_f8_e4m3 :typed_array_f8_e5m2)
        return recv_t
    if is_typed_array_type?(recv_t) && node.name in ("matvec_i8" "matmul_i8")
      if recv_t in (:typed_array_i8 :typed_array_u8)
        return :typed_array_i32
    if is_typed_array_type?(recv_t) && node.name in ("cos" "sin" "sqrt" "exp" "log" "tan")
      return :typed_array_f64
    if recv_t == :string_buffer
      if node.name == "to_s"
        return :string
      if node.name in ("append" "<<" "<</1")
        return :string_buffer
      if node.name in ("size" "byte_size")
        return :i64
    if recv_t == :string
      if node.name in ("repeat" "concat" "append" "prepend" "<<" "<</1")
        return :string
      if node.name in ("upcase" "downcase" "swapcase" "capitalize" "strip" "ltrim" "rtrim" "reverse" "replace" "gsub")
        return :string
      if node.name in ("ascii?" "valid_utf8?" "empty?" "include?" "starts_with?" "ends_with?")
        return :bool
      # Byte length (String#size is bytes, not codepoints) — raw machine
      # int, mirroring the is_array_type? size rule above.
      if node.name == "size" && (node.args == nil || node.args.size() == 0)
        return :i64
    if recv_t == :hash
      if node.name in ("keys" "values") && (node.args == nil || node.args.size() == 0)
        return :array
      if node.name in ("has_key?" "key?" "empty?" "include?")
        return :bool
      if node.name in ("size" "length") && (node.args == nil || node.args.size() == 0)
        return :i64
      if node.name in ("merge" "merge!" "update" "dup" "invert" "transform_values" "transform_keys")
        return :hash
    return nil
  when :binary_op
    lt = infer_type(node.left, var_types, fn_return_types, infer_maps)
    rt = infer_type(node.right, var_types, fn_return_types, infer_maps)
    if node.op in (:DOT_PLUS :DOT_MINUS :DOT_STAR :DOT_SLASH :DOT_PIPE :DOT_AMP :DOT_CARET :DOT_LSHIFT :DOT_RSHIFT) && is_typed_array_type?(lt)
      return lt
    if node.op == :DOT_PRODUCT && is_typed_array_type?(lt) && is_typed_array_type?(rt)
      if lt in (:typed_array_i8 :typed_array_u8) && rt in (:typed_array_i8 :typed_array_u8)
        return :int
      return :float
    if node.op == :CROSS_PRODUCT && is_typed_array_type?(lt) && is_typed_array_type?(rt)
      return lt
    if node.op == :LSHIFT && lt == :string_buffer
      return :string_buffer
    if node.op == :LSHIFT && lt == :array
      return :array
    if node.op == :LSHIFT && lt == :string
      return :string
    # Concatenation result is text — keeps the :string fact flowing so a
    # following .size()/+ takes the direct routes instead of IC dispatch.
    # Strict String `+` either returns text or raises TypeError, so a known
    # :string LHS guarantees a :string result for chained concats too.
    if node.op == :PLUS && lt == :string
      return :string
    # `String * Int` repeats — a text result. Typing it keeps the :string
    # fact flowing (a following `+`/.size takes the direct routes) and lets
    # the ownership pass free the repeat at scope close instead of leaking
    # it through the generic __w_mul_fast path.
    if node.op == :STAR && lt == :string && is_integer_like_type(rt)
      return :string
    if node.op == :PERCENT && lt == :string
      return :string
    # `int ** int` is intentionally NOT typed :int. w_pow returns a *boxed*
    # WValue that promotes to a BigInt whenever the result exceeds i48 (already
    # true at 2**60). Typing it :int authorizes the inline machine-int path for
    # a following op — e.g. `2**607 - 1` lowered to `sub i64` on the unboxed
    # bigint, truncating it to garbage. Falling through to nil routes downstream
    # arithmetic through the boxed, bigint-promoting runtime path, which is the
    # same path the variable form (`2 ** x - 1`) already takes correctly.
    #
    # `LIT << x` mirrors that rule: a bare literal base would infer :i64
    # through the machine map below, authorizing the inline machine path
    # downstream even though the untyped shift lowers through the boxed
    # __w_shl_fast and may yield a BigInt — `(1 << 200) + 999` unboxed the
    # BigInt result and answered 999. A bare literal carries no machine-type
    # opt-in, so the result is nil (boxed). Declared machine bases
    # (`## i64`/`## u64` slots) keep their machine result type below.
    if node.op == :LSHIFT && node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :int
      if node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int
        lv = node.left.value
        rv = node.right.value
        if lv >= 0 && lv <= 140737488355327 && rv >= 0 && rv <= 46 && lv <= (140737488355327 >> rv)
          return :i64
        return nil
      # Inside a typed definition (declared parameter types), a
      # machine-typed shift amount (`1 << n` with n an i64 parameter or an
      # i32[] element) is machine context: the shift runs at 64 bits and
      # wraps, like `one << n` with `one = 1 ## i64`. Elsewhere, and for an
      # amount of no machine type, the result keeps promoting to BigInt
      # (`1 << (64 * i - 1)` at top level).
      if infer_maps[:typed_def] == true && lt == :i64 && rt != :int && infer_maps[:boxed_mode] != true && (is_machine_int64_type(rt) || is_small_int_type(rt) || rt in (:raw_int :raw_i64 :raw_u64))
        return :i64
      return nil
    lhs_machine_shift64 = !(node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :int) && lt != nil && lt != :int && is_machine_int64_type(lt)
    lhs_machine_shift128 = !(node.left != nil && is_ast_node?(node.left) && ast_kind(node.left) == :int) && lt != nil && lt != :int && is_machine_int128_type(lt)
    if node.op == :LSHIFT && node.right != nil && is_ast_node?(node.right) && ast_kind(node.right) == :int && (node.right.value < 0 || node.right.value > (lhs_machine_shift128 ? 127 : (lhs_machine_shift64 ? 63 : 62)))
      return nil
    if is_integer_like_type(lt) && is_integer_like_type(rt)
      int_ops = infer_maps[:int_op_map]
      cmp_ops = infer_maps[:cmp_op_map]
      if int_ops[node.op] != nil
        # A `:int` operand is boxed and may hold a BigInt, and the guarded
        # arms' runtime fallbacks then produce a BigInt RESULT — so the
        # result must stay `:int` too. machine_int_result_type ignores
        # `:int` (it only ranks machine widths), and letting the other
        # operand's :i64 label the result authorized the machine path for
        # the ENCLOSING op: `(0 - <big literal>) * 3` kept the guarded
        # subtract but then ran `mul i64` on its possibly-boxed result.
        # Mirrors lower_binary_op's promotable_int_operand exclusion.
        if lt == :int || rt == :int || infer_maps[:boxed_mode] == true
          return :int
        mt = machine_int_result_type(lt, rt)
        if mt != nil
          return mt
        return :int
      if cmp_ops[node.op] != nil
        return :bool
    if (lt == :float || lt == :f64) && (rt == :float || rt == :f64)
      float_ops = infer_maps[:float_op_map]
      fcmp_ops = infer_maps[:fcmp_op_map]
      if float_ops[node.op] != nil
        if lt == :f64 || rt == :f64
          return :f64
        return :float
      if fcmp_ops[node.op] != nil
        return :bool
    # int op float → float (promotion); a raw f64 operand keeps the result
    # raw f64 (`x * g` with x f64 and g i64, `a[i] * s` over an i32[]).
    if ((lt == :float || lt == :f64) && is_integer_like_type(rt)) || (is_integer_like_type(lt) && (rt == :float || rt == :f64))
      float_ops = infer_maps[:float_op_map]
      if float_ops[node.op] != nil
        if lt == :f64 || rt == :f64
          return :f64
        return :float
  when :in_test
    return :bool
  when :unary_op
    op = node.op
    if op in (:PLUS :MINUS) && node.operand != nil
      # A float operand stays a float, so `-~1.0 / ~0.0` takes the same
      # IEEE fdiv as `~1.0 / ~0.0`. An int operand keeps its own type.
      ot = infer_type(node.operand, var_types, fn_return_types, infer_maps)
      # A negated 64-bit hex literal is signed, or beyond every machine type.
      if op == :MINUS && ot == :u64 && ast_kind(node.operand) == :int
        magnitude = node.operand.value
        return magnitude >= 0 && (magnitude >> 62) < 2 ? :i64 : :int
      if ot == :float || ot == :f64 || ast_kind(node.operand) == :int || (ot != nil && is_machine_int_type(ot))
        return ot
  # The value of a two-way conditional (`c ? a : b`, or an if/else whose arms
  # are single expressions) is one of its arms (closed-form). When both arms
  # are the same 64-bit machine int, so is the result; lower_expression then
  # merges the arms raw (lower_if_expr's machine path) and a following
  # `q * q` stays a native multiply. Without this a ternary over `i64[]`
  # loads boxed its result, and every operation it fed went through the
  # promoting w_* helpers, turning values past 2^47 into heap BigInts.
  when :if
    then_body = node.then_body
    else_body = node.else_body
    elsifs = node.elsif_clauses
    if (elsifs == nil || elsifs.size() == 0) && then_body != nil && then_body.size() == 1 && else_body != nil && else_body.size() == 1
      tt = infer_type(then_body[0], var_types, fn_return_types, infer_maps)
      et = infer_type(else_body[0], var_types, fn_return_types, infer_maps)
      if tt in (:i64 :u64) && et == tt
        return tt
      if tt in (:float :f64) && et in (:float :f64)
        return (tt == :f64 || et == :f64) ? :f64 : :float
      if tt == :f32 && et == :f32
        return :f32
      # Arms of a 64-bit signed or narrower machine type (an i32[] or u16[]
      # element against a literal) merge as raw i64: every value of those
      # types fits, so `v = c ? a[i] : 0` stays a machine local.
      if (tt == :i64 || (is_small_int_type(tt) && tt != :char)) && (et == :i64 || (is_small_int_type(et) && et != :char)) && (tt == :i64 || et == :i64 || tt != et)
        return :i64
      if is_small_int_type(tt) && tt != :char && et == tt
        return :i64
      if tt != nil && et == tt && (tt in (:string :bool :symbol :array :hash) || is_typed_array_type?(tt))
        return tt
    return nil
  else
    nil

-> infer_fn_return_type(node, infer_maps = nil)
  body = node.body
  if body == nil || body.size() == 0
    return nil
  last = body[body.size() - 1]
  if ast_kind(last) == :return && last.value != nil
    last = last.value
  # A machine-int `## hint` on the tail expression is authoritative — the
  # general inferencer does not track hints, which loses u64-ness and later
  # boxes the raw return through the signed int fast path.
  last_hint = is_ast_node?(last) ? ast_get(last, :type_hint) : nil
  if last_hint != nil
    if last_hint in ("i64" "u64" "i128" "u128")
      return normalize_type_symbol(last_hint)
  infer_type(last, {}, {}, infer_maps)

# TUNGSTEN_INFER=boxed — the reference oracle described in the header.
-> infer_boxed_mode?
  env("TUNGSTEN_INFER") == "boxed"
