# Read-only explanation of lowering decisions and their resulting WIRE.
# Inspection runs before mid-end/LLVM optimization and must not change codegen.
use core/json

-> elementwise_advice(site, reason)
  case reason
  when :fused
    return ["One loop writes the " + site[:output_type].to_s() + " result.",
            "Check the buffer and GPU decisions for this loop."]
  when :single_operator
    return ["A single dot operator uses the existing array kernel.",
            "Fusion needs at least two dot operators or a supported array math call."]
  when :scalar_lhs
    return ["The left operand of a dot operator is scalar.",
            "Put the array on the left when the operation permits it."]
  when :mixed_arrays
    return ["The tree mixes integer and floating-point arrays.",
            "Check the intended precision before converting either input."]
  when :integer_float_scalar
    return ["An integer array has a floating-point scalar operand.",
            "Use an integer scalar only if it preserves the intended arithmetic."]
  when :float_bitwise
    return ["Bitwise and shift operators cannot fuse on floating-point arrays.",
            "Check the element types and the operator."]
  when :unsupported_dtype
    return ["Fusion does not support " + site[:operand_type].to_s().replace("typed_array_", "") + " array storage.",
            "Supported arrays use f32, f64 or fixed-width integers of 8 to 64 bits."]
  when :unsupported_math
    return ["The math call requires a floating-point array receiver and zero arguments to fuse.",
            "Check the receiver type and argument count."]
  when :unknown_type
    return ["An operand lacks a supported array or numeric scalar type at lowering.",
            "Check the producer's inferred type or the function signature."]
  when :no_array_input, :not_elementwise
    return ["Lowering found no elementwise tree with an array input.",
            "Check which expression supplies the array."]
  when :first_assignment
    return ["The first assignment creates the destination buffer.",
            "Later updates may reuse it while the local stays unique."]
  when :top_level
    return ["Automatic reuse is limited to function-local destinations. This assignment is at top level.",
            "Keep repeated updates in a function with a local buffer."]
  when :no_destination
    return ["The fused result is not the entire right-hand side of a local assignment.",
            "Only a direct reassignment can consume an old destination."]
  when :no_fresh_seed
    return ["No initial assignment proves that this local owns a fresh array.",
            "Check for a copied input, parameter or conditional initialization."]
  when :possible_alias
    return ["Another use of the destination may alias or expose its buffer.",
            "Check for slices, copies, call arguments, captures, stores or returns in this scope."]
  when :unsafe_receiver
    return ["A method call on the destination prevents the uniqueness proof.",
            "Only scalar indexing, size and length reads are recognized as safe here."]
  when :unsupported_update
    return ["An assignment in this scope falls outside the automatic reuse proof.",
            "Check for explicit reuse or an update outside the supported elementwise operations."]
  when :unknown_use, :no_previous_buffer
    return ["Lowering could not prove a previous buffer is safe to consume here.",
            "Check the control flow and uses of the destination."]
  when :explicit_reuse
    return ["The explicit ## reuse annotation selects a persistent output buffer.",
            "Live slices force a fresh buffer. Ensure no other reference needs the previous contents."]
  when :unique_destination
    return ["The local is unique. Reuse depends on ownership, element width and outstanding views.",
            "Measure allocations at runtime to see whether the guard succeeds."]
  when :libm_promotes_f64
    return [site[:math_method] + "() produces f64 array values. The Metal path supports only f32 arithmetic.",
            "Keep the CPU path when the calculation requires this precision."]
  when :non_f32_output
    return ["The fused output is " + site[:output_type].to_s() + ". GPU dispatch requires f32 output.",
            "Check the required output precision before changing the array type."]
  when :non_f32_input
    return ["The output is f32 but an input array is f64.",
            "All input arrays must be f32 for the Metal path."]
  when :runtime_dispatch
    return ["The f32 loop can use Metal if runtime checks pass. A stable output buffer keeps it on the CPU.",
            "Check Metal availability and the TUNGSTEN_FUSED_GPU_MIN and TUNGSTEN_FUSED_GPU_MAX size limits."]

-> append_elementwise_row(rows, site, category, decision, reason)
  name = site[:method]
  if name == nil
    name = "<entry>"
  if site[:class_name] != nil
    name = site[:class_name] + "#" + name
  advice = elementwise_advice(site, reason)
  rows.push({category: category, decision: decision, reason: reason.to_s(),
    function: name, file: site[:file], line: site[:line], column: site[:column],
    location_kind: site[:location_kind], block: site[:block], instruction: nil,
    target: site[:target], destination: site[:destination],
    explanation: advice[0], suggestion: advice[1]})

-> append_elementwise_decisions(rows, decisions)
  if decisions == nil
    return nil
  i = 0
  while i < decisions.size()
    site = decisions[i]
    if site[:rejection] != nil
      # Reuse and offload are considered only after fusion succeeds.
      append_elementwise_row(rows, site, "fusion", "declined", site[:rejection])
    else
      append_elementwise_row(rows, site, "fusion", "applied", :fused)
      reuse = site[:reuse]
      status = "declined"
      if reuse == :explicit_reuse
        status = "applied"
      elsif reuse == :unique_destination
        status = "guarded"
      append_elementwise_row(rows, site, "buffer_reuse", status, reuse)
      if site[:gpu_rejection] == nil
        append_elementwise_row(rows, site, "gpu_dispatch", "guarded", :runtime_dispatch)
      else
        append_elementwise_row(rows, site, "gpu_dispatch", "declined", site[:gpu_rejection])
    i += 1

-> optimization_report(mod)
  rows = []
  append_elementwise_decisions(rows, mod[:elementwise_decisions])
  source = mod[:source_path]
  fi = 0
  while fi < mod[:functions].size()
    func = mod[:functions][fi]
    path = func[:source_path]
    if path == source || (path != nil && file_expand_path(path) == file_expand_path(source))
      name = func[:source_method]
      if name == nil
        name = "<entry>"
      if func[:source_class] != nil
        name = func[:source_class] + "#" + name
      strings = {}
      bi = 0
      while bi < func[:blocks].size()
        block = func[:blocks][bi]
        line = func[:source_line]
        col = nil
        ii = 0
        while ii < block[:instructions].size()
          inst = block[:instructions][ii]
          kind = wire_kind(inst)
          if kind == :string_i64
            strings[wire_get(inst, :temp)] = mod[:strings][wire_get(inst, :string_id)][:text]
          if kind == :call_loc_set_col
            line = wire_get(inst, :line)
            col = wire_get(inst, :col)
          category = nil
          target = nil
          detail = nil
          advice = nil
          if kind == :call_method_i64
            encoded = wire_get(inst, :method_name_val)
            target = strings[encoded]
            if target == nil && encoded != nil && encoded.starts_with?("u0xfff9")
              # Parse only the 48-bit payload: String#to_i saturates when the
              # full unsigned tag exceeds signed i64. Lowering emits SSO here.
              payload = encoded.slice(7, 12).to_i(16) ## i64
              bits = (w_tag_stringsym + payload) ## i64
              target = wvalue_from_bits(bits)
            if wire_get(inst, :devirt_fn) != nil || wire_get(inst, :construct_fn) != nil
              category = "guarded_dispatch"
              detail = "A direct fast path has a runtime guard and a generic fallback."
              advice = "Profile guard misses before changing this call."
            else
              category = "dynamic_dispatch"
              detail = "Lowering retained runtime method lookup at this call."
              advice = "Check receiver type facts and block/overload constraints; use --tags for overload decisions."
              if mod[:method_tables_locked] != true
                advice = advice + " Method tables remain open, so unconditional devirtualization requires an explicit closed-world contract."
          elsif kind == :call_direct_i64
            target = wire_get(inst, :name)
            if target in ("w_array_to_f32" "w_array_to_f64")
              category = "array_conversion"
              detail = "This helper allocates converted array storage."
              advice = "Create the required element type at the producer, or use a checked borrowed-view contract when no conversion is intended."
            elsif target in ("w_add" "w_sub" "w_mul" "w_div" "w_mod" "w_pow")
              category = "generic_arithmetic"
              detail = "A generic numeric runtime helper remains in this block; it may be a guarded fallback."
              advice = "Inspect operand representations and --tags; a machine-width hint changes overflow semantics and must match the intended contract."
            elsif target in ("w_array_new_empty" "w_array_new" "w_array_new_uninit_sized" "w_array_new_inline_uninit_sized" "w_array_zeros" "w_hash_new" "w_rt_hash_new_with_cap")
              category = "allocation_request"
              detail = "Lowering requests storage here; later ownership/LLVM passes may eliminate or reuse it."
              advice = "Measure surviving allocations before introducing caller-owned output or reuse."
          if category != nil
            site_line = wire_get(inst, :src_line)
            site_col = wire_get(inst, :src_col)
            site_col = site_col & 0xFFFF if site_col != nil
            location_kind = "call"
            if site_line == nil
              site_line = line
              site_col = col
              location_kind = col == nil ? "function" : "preceding_location"
            rows.push({category: category, function: name, file: path,
              line: site_line, column: site_col, location_kind: location_kind,
              block: block[:label], instruction: kind.to_s(), target: target,
              explanation: detail, suggestion: advice})
          ii += 1
        bi += 1
    fi += 1
  {schema_version: 1, phase: "lowered_wire_before_mid_end", source: source,
    limitation: "Static sites are not measured hotspots. Guarded paths and allocation requests may be optimized later.", sites: rows}

-> optimization_report_text(report)
  out = StringBuffer(256)
  out << "Optimization report: " << report[:source] << "\n"
  out << report[:limitation] << "\n"
  rows = report[:sites]
  i = 0
  while i < rows.size()
    row = rows[i]
    # A fusion row starts each expression. Its optional reuse and GPU rows
    # share the same location and destination.
    if row[:decision] == nil || row[:category] == "fusion"
      out << "\n" << row[:file].to_s()
      if row[:line] != nil
        out << ":" << row[:line].to_s()
      if row[:column] != nil
        out << ":" << row[:column].to_s()
      out << "  " << row[:function]
    if row[:decision] == nil
      out << "  " << row[:category] << "  " << row[:target].to_s() << "\n"
      out << "  " << row[:explanation] << "\n  " << row[:suggestion] << "\n"
    else
      if row[:category] == "fusion"
        out << "  " << row[:target]
        if row[:destination] != nil
          out << " -> " << row[:destination]
        out << "\n"
      out << "  " << row[:category] << " " << row[:decision] << " (" << row[:reason] << ")  " << row[:explanation] << "\n"
      if row[:category] == "gpu_dispatch" || row[:decision] == "declined" || row[:reason] == "explicit_reuse"
        out << "    " << row[:suggestion] << "\n"
    i += 1
  if rows.size() == 0
    out << "\nNo covered lowering costs found in the entry source.\n"
  out.to_s()
