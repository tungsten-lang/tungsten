#!/usr/bin/env ruby
# frozen_string_literal: true

# Runtime-backed Core values can bypass ordinary source-class dispatch. Their
# native inline-cache tables and compiler direct-call whitelists therefore form
# one public-method contract. This gate checks the table structure globally and
# pins Quantity's complete three-way source/lowering/runtime surface, the first
# class migrated to an exhaustive contract.

ROOT = File.expand_path("..", __dir__)
RUNTIME_PATH = File.join(ROOT, "runtime", "runtime.c")
W_OBJECTS_PATH = File.join(ROOT, "core", "runtime", "objects.w")
W_WVALUE_PATH = File.join(ROOT, "core", "runtime", "wvalue.w")
QUANTITY_PATH = File.join(ROOT, "core", "quantity.w")
LOWERING_PATH = File.join(ROOT, "compiler", "lib", "lowering", "receiver_values.w")
LOADER_PATH = File.join(ROOT, "compiler", "lib", "loader.w")
TYPES_PATH = File.join(ROOT, "compiler", "lib", "lowering", "types.w")

# Every instance method on these runtime-backed classes must be classified.
# `native_ic` methods are intercepted by the runtime table even when the
# receiver's concrete type is erased. `source_fallback` methods deliberately
# dispatch through the loaded Core class. `dual_dispatch` names an intentional
# overlap where static/source dispatch and erased/native dispatch use different
# implementations (packed regex literals versus Regex objects, or Float#sqrt,
# for example). `native_declaration` is reserved for constructor/lowering
# contracts that do not use an instance IC row. A bodyless method may only be
# native-backed or an explicit abstract protocol declaration; listing it as a
# source fallback is never enough. Adding a source method or IC row without
# choosing one of those contracts is a gate failure.
RUNTIME_CLASS_CONTRACTS = {
  "Mmap" => {
    path: "core/mmap.w",
    table: "w_ic_mmap_table",
    dispatch_key: "0x91",
    native_ic: %w[[] byte_at close view_at],
    source_fallback: %w[as_f32 as_f64 as_i16 as_i32 as_i64 as_i8 as_u16 as_u32 as_u64 as_u8 size]
  },
  "Atomic" => {
    path: "core/atomic.w",
    table: nil,
    retired_table: "w_ic_atomic_table",
    dispatch_key: "0x01",
    native_ic: [],
    autoload_guard: "atomic_source_method_unresolved",
    source_fallback: %w[add cas compare_exchange decrement exchange fetch_add fetch_sub get increment load set store]
  },
  "Socket" => {
    path: "core/socket.w",
    table: "w_ic_socket_table",
    native_ic: %w[accept alpn_protocol close read read_exact read_into serve_http set_timeout shutdown write write_bytes write_slice],
    source_fallback: []
  },
  "Thread" => {
    path: "core/thread.w",
    table: nil,
    retired_table: "w_ic_thread_table",
    dispatch_key: "0x81",
    native_ic: [],
    native_declaration: %w[new],
    autoload_guard: "thread_source_method_unresolved",
    source_fallback: %w[alive? join kill]
  },
  "Channel" => {
    path: "core/channel.w",
    table: nil,
    retired_table: "w_ic_channel_table",
    dispatch_key: "0x84",
    native_ic: [],
    autoload_guard: "channel_source_method_unresolved",
    autoload_methods: %w[close receive receive_result recv send try_receive try_receive_result try_send],
    source_fallback: %w[close each receive receive_result recv send try_receive try_receive_result try_send]
  },
  "BigArray" => {
    path: "core/big_array.w",
    table: "w_ic_big_array_table",
    dispatch_key: "0x92",
    native_ic: %w[[] []= get length push set subview],
    native_only: %w[[] []= get push set subview],
    dual_dispatch: %w[length],
    source_fallback: %w[__enumerable_iteration_mode __replace_elements cap each empty? freeze frozen? length mergesort! rotate rotate! shuffle shuffle! size sort sort!]
  },
  "SmallArray" => {
    path: "core/small_array.w",
    table: "w_ic_small_array_table",
    dispatch_key: "0x09",
    native_ic: %w[[] []= get length set],
    native_only: %w[[] []= get set],
    dual_dispatch: %w[length],
    source_fallback: %w[__enumerable_iteration_mode cap each empty? length rotate shuffle size sort]
  },
  "IPv4" => {
    path: "core/ipv4.w",
    table: nil,
    retired_table: "w_ic_ipv4_table",
    dispatch_key: "0xE5",
    native_ic: [],
    source_fallback: %w[[] a b broadcast broadcast? c cidr? contains? d global? include? inspect link_local? loopback? mask multicast? netmask network octet octets prefix private? reserved? to_i to_s unspecified? with_prefix]
  },
  "IPv6" => {
    path: "core/ipv6.w",
    table: nil,
    retired_table: "w_ic_ipv6_table",
    dispatch_key: "0x86",
    native_ic: [],
    source_fallback: %w[[] byte bytes cidr? contains? global? include? inspect link_local? loopback? multicast? network prefix private? to_s unique_local? unspecified? with_prefix]
  },
  "MAC" => {
    path: "core/mac.w",
    table: nil,
    retired_table: "w_ic_mac_table",
    dispatch_key: "0x85",
    native_ic: [],
    source_fallback: %w[[] broadcast? byte bytes inspect local? multicast? to_s unicast? universal?]
  },
  "Hash" => {
    path: "core/hash.w",
    table: "w_ic_hash_table",
    dispatch_key: "0x05",
    native_ic: %w[[] []= delete each get has_key? keys merge! set values],
    native_only: %w[[] []= delete each get has_key? keys set values],
    source_fallback: %w[__enumerable_each __enumerable_iteration_mode __enumerable_yields_pair? dup each_pair empty? fetch freeze frozen? include? invert key? length merge size transform_keys transform_values update]
  },
  "StringBuffer" => {
    path: "core/string_buffer.w",
    table: "w_ic_strbuf_table",
    dispatch_key: "0x0B",
    native_ic: %w[<< [] append clear include? starts_with? to_s],
    native_declaration: %w[new],
    source_fallback: %w[byte_size empty? length size]
  },
  "Regex" => {
    path: "core/regex.w",
    table: nil,
    retired_table: "w_ic_regex_table",
    dispatch_key: nil,
    native_ic: [],
    source_fallback: %w[
      === =~ advance_cp ascii_only? ast_length_bounds at_end? at_word_boundary? branch_can_start_with?
      build_offsets build_result byte_position can_upgrade_rep_nb? cat_match? characters_before
      class_match? class_match_slow? clex clex_cp collect_first collect_second_ascii compile_alt
      compile_node compile_opt compile_plus compile_rep compile_star compile_subroutines
      compute_prefilter consume_at? contiguous_subject count decode_subject downcase_cp downcase_lex_cp
      emit eval_lookbehind find_required_lit find_saved find_saved_from fold_pair_cp group_reference
      gsub hex_val index intern_ref_name last_match_data last_start lazy_int literal_prefix
      make_class_ast make_lit_node make_saved match match? match_backref match_data match_data_from
      match_data_until match_exact? match_special new new_ast normalize_prop_name nullable? options
      parse_alt parse_atom parse_brace parse_bracketed_ref parse_class parse_condition parse_escape
      parse_escape_cp parse_group parse_hex_fixed parse_int parse_pattern parse_quantifier parse_repeat
      parse_seq parse_u_braced_cps parse_unicode_property peek_cp push_class_single read_prop_spec
      resolve_group_ref resolve_prop_cat_mask resolve_prop_cp_ranges rindex run run_assert_cap scan_all
      set_match? set_split single_consuming? skip_ext slice slice_pattern_cps span_str split
      starts_with? sub subject_characters to_s upcase_cp word_lex?
    ]
  },
  "RegexMatch" => {
    path: "core/regex.w",
    table: nil,
    retired_table: "w_ic_regex_match_table",
    dispatch_key: nil,
    native_ic: [],
    native_declaration: %w[new],
    autoload_guard: "regex_match_source_method_unresolved",
    autoload_methods: %w[match_data named_captures named_offsets post_match pre_match string to_regex],
    source_fallback: %w[[] begin_offset captures end_offset group_index match named_captures named_offsets names offset post_match pre_match size span_str string to_a to_s]
  },
  "BigInt" => {
    path: "core/numeric/big_int.w",
    table: nil,
    retired_table: "w_ic_bigint_table",
    dispatch_key: "0x02",
    native_ic: [],
    source_fallback: %w[% & * + - / << >> ^ abs abs! binomial bit_count bit_length bit_set? cdiv cdivmod choose chr clrbit cmod cmpabs combit congruent? divexact divisible? divisible_by? divmod double_factorial even? factorial fdiv fdivmod fib fib2 fmod gcd gcdext hamdist hamming_distance invmod iroot iroot_rem isqrt isqrt_rem jacobi kronecker lcm lucas lucas2 modpow multifactorial neg! negative? next next_prime nextprime odd? perfect_power? perfect_square? popcount positive? powmod prev prev_prime prevprime prime? prime_12k? prime_30k? primorial remove_factor scan0 scan1 setbit size_in_base sizeinbase sqrt succ tdiv tdivmod tmod to_bytes to_f to_i to_s trailing_zeros tstbit zero? |]
  },
  "Float" => {
    path: "core/numeric/float.w",
    table: nil,
    retired_table: "w_ic_float_table",
    dispatch_key: "0xFF",
    native_ic: [],
    autoload_guard: "float_source_method_unresolved",
    source_fallback: %w[abs ceil finite? floor infinite? nan? negate round sq sqrt to_f to_i to_s truncate]
  },
  "Decimal" => {
    path: "core/numeric/decimal.w",
    table: nil,
    retired_table: "w_ic_decimal_table",
    dispatch_key: "0xFD",
    native_ic: [],
    autoload_guard: "decimal_source_method_unresolved",
    source_fallback: %w[abs arccos arccosh arcsin arcsinh arctan arctanh ceil cos cosh floor inv negate normalize reciprocal round sin sinh sq sqrt tan tanh to_d to_f to_i to_s]
  },
  "Date" => {
    path: "core/date.w",
    table: nil,
    retired_table: "w_ic_date_table",
    dispatch_key: "0xE4",
    native_ic: [],
    source_fallback: %w[
      __strftime_num asctime century ctime cwday cweek cwyear day day_abbr
      day_name day_of_month day_of_quarter day_of_week day_of_year days_in_month
      days_in_year decade decade_abbr first_of_century first_of_decade
      first_of_millenium first_of_millennium first_of_month first_of_quarter
      first_of_week first_of_year hour inspect jd last_of_century last_of_decade
      last_of_millenium last_of_millennium last_of_month last_of_quarter
      last_of_week last_of_year leap? leap_year? millenium millennium minute
      month month_abbr month_name quarter quarter_abbr require_calendar second
      strftime to_s tz unresolved? wday week wvalue_bits yday year
      year_with_quarter
    ]
  },
  "String" => {
    path: "core/string.w",
    table: "w_ic_string_table",
    dispatch_key: "0xF9",
    native_ic: %w[
      [] << =~ append codes concat gsub include? index lchs
      length ltrim match? prepend repeat replace rindex rtrim size slice split
      strip to_d to_f to_i to_sym valid_utf8?
    ],
    native_only: %w[
      [] << =~ append codes concat gsub include? index lchs
      ltrim match? prepend repeat replace rindex rtrim slice split
      strip to_d to_f to_i to_sym valid_utf8?
    ],
    dual_dispatch: %w[length size],
    autoload_guard: "string_source_method_unresolved",
    source_fallback: %w[
      []= __astral_cp __bytes_array __cut_at_character __replacement_text __translit_fold ascii? astralize
      between? bidi_direction bidi_safe? blank? byte_at bytes camelize
      canonicalize canonically_equivalent? capitalize casecmp casecmp? casefold
      caseless_equal? center characters chars chomp clamp codepoints compat_equivalent?
      confusable? confusable_skeleton constantize contains? count dasherize
      dedent delete delete_prefix delete_suffix display_width downcase
      each_byte each_character each_codepoint each_grapheme each_line empty?
      encode encoding ends_with? graphemes humanize includes? indent
      length levenshtein lf line_breaks lines ljust lowercase lpad mixed_script?
      nfc nfd nfkc nfkc_casefold nfkd normalize normalize_newlines normalized?
      ord parameterize partition remove_prefix remove_suffix reverse rjust
      rpad rpartition rsplit_once scan scripts sentences size snakecase
      split_once squeeze starts_with? stream_safe strip_prefix strip_suffix
      sub swapcase to_byte_array to_regex to_s tr
      transliterate underscore unicode_downcase unicode_titlecase unicode_upcase
      unicode_words upcase uppercase valid_identifier? valid_unicode?
      verify_unicode! words
    ]
  },
  "Array" => {
    path: "core/array.w",
    table: "w_ic_array_table",
    dispatch_key: "0x0A",
    native_ic: %w[
      [] []= all? any? cos count dot each exp fastsum
      find_index get has? include? index last_index length log max
      min none? pop push replace_byte! set shift sin slice
      sort sqrt stable_sort sum sumsq tan unshift view
    ],
    native_only: %w[
      [] []= all? any? cos count dot exp fastsum find_index
      get has? include? index last_index log max min none? pop
      push replace_byte! set shift sin slice sqrt
      sum sumsq tan unshift view
    ],
    dual_dispatch: %w[each length sort stable_sort],
    autoload_guard: "array_source_method_unresolved",
    autoload_methods: %w[clear compact copy delete_at drop dup flatten insert join minmax reverse take uniq],
    source_fallback: %w[
      __enumerable_append_to __enumerable_iteration_mode __flatten_into __mergesort_copy
      __replace_elements cap chunk_while clear compact concat copy cross csort data delete delete_at drop
      dup each each_index empty? fill first flatten freeze frozen? insert ipnsort join last length map! matmul_i8 matvec_i8 mean median mergesort! minmax
      norm normalize pythagorean raw_ptr reverse rotate rotate! scale scale! shuffle shuffle! size
      skasort slice_view sort sort! stable_sort stdev take to_a to_f32 to_f64 transpose
      tsort uniq variance wolfsort
    ]
  },
  "Integer" => {
    path: "core/integer.w",
    table: nil,
    native_ic: [],
    abstract_declaration: %w[+ prime? prime_12k? prime_30k? to_s],
    source_fallback: %w[
      binomial bit_count bit_length bit_set? cdiv cdivmod choose clrbit cmod
      cmpabs combit congruent? digits divexact divisible? divisible_by? divmod
      double_factorial each_digit even? factor factorial fdiv fdivmod fib fib2
      fmod four? gcd gcdext hamdist hamming_distance invmod iroot iroot_rem
      isqrt isqrt_rem jacobi kronecker lcm legendre lucas lucas2 modpow
      multifactorial next next_prime nextprime odd? perfect_power?
      perfect_square? popcount pow powmod prev prev_prime prevprime primorial
      remove_factor scan0 scan1 setbit size_in_base sizeinbase succ tdiv tdivmod
      tetrate three? tmod to_bytes to_f trailing_zeros tstbit two?
    ]
  },
  "Int" => {
    path: "core/numeric/int.w",
    table: "w_ic_int_table",
    dispatch_key: "0xFA",
    native_ic: %w[each times to_d],
    native_only: %w[each times to_d],
    source_fallback: %w[
      abs binomial bit_count bit_length bit_set? cdiv cdivmod choose chr clrbit
      cmod cmpabs combit congruent? digits divexact divisible? divisible_by?
      divmod double_factorial even? factor factorial fdiv fdivmod fib fib2 fmod
      gcd gcdext hamdist hamming_distance invmod iroot iroot_rem isqrt
      isqrt_rem kronecker lcm legendre lucas lucas2 modpow multifactorial
      negate negative? next next_prime nextprime odd? perfect_power? perfect_square?
      popcount positive? pow powmod prev prev_prime prevprime prime?
      prime_12k? prime_30k? primorial
      remove_factor scan0 scan1 setbit size_in_base sizeinbase sq sqrt succ
      tdiv tdivmod tetrate tmod to_bytes to_f to_i to_s trailing_zeros tstbit
      zero?
    ]
  }
}.freeze

def instance_method_bodies(class_body)
  lines = class_body.lines
  methods = Hash.new { |hash, key| hash[key] = [] }

  lines.each_with_index do |line, index|
    match = line.match(/^  ->\s+(?!\.)([^\s(]+)/)
    next if match.nil?

    name = match[1]
    name = name.sub(%r{/.*\z}, "") unless name == "/"
    has_body = false
    cursor = index + 1
    while cursor < lines.size
      candidate = lines[cursor]
      stripped = candidate.strip
      if stripped.empty? || stripped.start_with?("#")
        cursor += 1
        next
      end
      has_body = candidate.start_with?("    ")
      break
    end
    methods[name] << has_body
  end

  methods
end

has_c_runtime = File.exist?(RUNTIME_PATH)
runtime = has_c_runtime ? File.read(RUNTIME_PATH, encoding: "utf-8") : nil
quantity = File.read(QUANTITY_PATH, encoding: "utf-8")
lowering = File.read(LOWERING_PATH, encoding: "utf-8")
loader = File.read(LOADER_PATH, encoding: "utf-8")
types = File.read(TYPES_PATH, encoding: "utf-8")
errors = []

dispatch_keys = types.scan(/^\s*"([^"]+)"\s*=>\s*(0x[0-9A-Fa-f]+)/).to_h

method_names = {}
tables = {}
row_arities = {}
assignments = Hash.new { |hash, key| hash[key] = {} }

if has_c_runtime
  runtime.scan(/^#define\s+(WN_\w+)\s+W_M\d+\("([^"]+)"\)/) do |constant, name|
    method_names[constant] = name
  end
  runtime.scan(/^\s*(WN_\w+)\s*=\s*w_string\("([^"]+)"\);/) do |constant, name|
    method_names[constant] = name
  end

  runtime.scan(/^static WICEntry\s+(w_ic_\w+_table)\[\]\s*=\s*\{(.*?)^\};/m) do |table_name, body|
    rows = body.scan(/^\s*\{0,\s*([A-Za-z_][A-Za-z0-9_]*|NULL)(?:,\s*(-?\d+),\s*(-?\d+))?\s*\}/)
    handlers = rows.map(&:first)
    if handlers.empty? || handlers.last != "NULL"
      errors << "#{table_name}: missing terminal NULL handler"
    end
    live = rows.take_while { |row| row[0] != "NULL" }
    tables[table_name] = live.map(&:first)
    row_arities[table_name] = live.each_with_index.map do |(handler, min_text, max_text), index|
      if min_text.nil?
        errors << "#{table_name}[#{index}] (#{handler}): row lacks an arity contract {name, fn, min, max}"
        nil
      else
        [Integer(min_text, 10), Integer(max_text, 10)]
      end
    end
  end

  runtime.scan(/^\s*(w_ic_\w+_table)\[(\d+)\]\.name\s*=\s*([^;]+);/) do |table_name, index_text, expression|
    index = Integer(index_text, 10)
    handlers = tables[table_name]
    if handlers.nil?
      errors << "#{table_name}[#{index}]: initializer names an unknown table"
      next
    end
    if index >= handlers.size
      errors << "#{table_name}[#{index}]: initializer exceeds #{handlers.size} live handlers"
      next
    end
    if assignments[table_name].key?(index)
      errors << "#{table_name}[#{index}]: duplicate name initializer"
      next
    end

    name = if (match = expression.match(/\Aw_string\("([^"]+)"\)\z/))
             match[1]
           else
             method_names[expression.strip]
           end
    if name.nil?
      errors << "#{table_name}[#{index}]: unresolved method-name expression #{expression.strip.inspect}"
      next
    end
    assignments[table_name][index] = name
  end
else
  w_objects = File.exist?(W_OBJECTS_PATH) ? File.read(W_OBJECTS_PATH, encoding: "utf-8") : ""
  w_wvalue = File.exist?(W_WVALUE_PATH) ? File.read(W_WVALUE_PATH, encoding: "utf-8") : ""
  errors << "pure-W runtime missing w_method_dispatch in core/runtime/objects.w" unless w_objects.include?("fn w_method_dispatch(")
  errors << "pure-W runtime missing w_dispatch_key in core/runtime/wvalue.w" unless w_wvalue.include?("fn w_dispatch_key(")
end

quantity_methods = quantity.scan(/^  ->\s+([^\s(]+)/).flatten
quantity_methods.concat(quantity.scan(/^  alias_method\s+:([^\s\/]+)\/\d+,/).flatten)
quantity_methods = quantity_methods.uniq.sort

quantity_gate = lowering.match(
  /if recv_is_known_quantity[^\n]*method_name in \((?<names>[^\n]+)\)/
)
if quantity_gate.nil?
  errors << "lowering: missing recv_is_known_quantity method whitelist"
  lowered_quantity_methods = []
else
  lowered_quantity_methods = quantity_gate[:names].scan(/"([^"]+)"/).flatten.uniq.sort
end

quantity_checks = { "compiler Quantity whitelist" => lowered_quantity_methods }
if has_c_runtime
  quantity_checks["runtime Quantity IC table"] = assignments.fetch("w_ic_quantity_table", {}).values.uniq.sort
end
quantity_checks.each do |label, actual|
  missing = quantity_methods - actual
  stale = actual - quantity_methods
  errors << "#{label}: missing #{missing.join(', ')}" unless missing.empty?
  errors << "#{label}: not declared by core/quantity.w: #{stale.join(', ')}" unless stale.empty?
end

RUNTIME_CLASS_CONTRACTS.each do |class_name, contract|
  source = File.read(File.join(ROOT, contract[:path]), encoding: "utf-8")
  actual_dispatch_key = dispatch_keys[class_name]
  if contract[:dispatch_key] && actual_dispatch_key != contract[:dispatch_key]
    errors << "#{class_name}: compiler dispatch key #{actual_dispatch_key.inspect}, expected #{contract[:dispatch_key]}"
  end
  sections = source.scan(/^\+ #{Regexp.escape(class_name)}(?:\s+<[^\n]+)?\s*$\n(.*?)(?=^\+ |\z)/m)
  if sections.empty?
    errors << "#{class_name}: missing class declaration in #{contract[:path]}"
    next
  end
  # A class may be reopened after intervening top-level definitions (e.g. raw
  # limb helpers in big_int.w); every section contributes methods.
  body = sections.flatten.join

  method_bodies = instance_method_bodies(body)
  source_methods = method_bodies.keys.sort
  native_methods = contract[:native_ic].uniq.sort
  native_only = contract.fetch(:native_only, []).uniq.sort
  native_declarations = contract.fetch(:native_declaration, []).uniq.sort
  abstract_declarations = contract.fetch(:abstract_declaration, []).uniq.sort
  fallback_methods = contract[:source_fallback].uniq.sort
  dual_dispatch = contract.fetch(:dual_dispatch, []).uniq.sort
  declared_native = native_methods - native_only
  classified = (declared_native + native_declarations + abstract_declarations + fallback_methods).uniq.sort
  overlap = native_methods & fallback_methods
  unexpected_overlap = overlap - dual_dispatch
  missing_overlap = dual_dispatch - overlap
  unless unexpected_overlap.empty?
    errors << "#{class_name}: methods classified as both native IC and source fallback without a dual-dispatch contract: #{unexpected_overlap.join(', ')}"
  end
  unless missing_overlap.empty?
    errors << "#{class_name}: dual-dispatch methods do not overlap native IC and source fallback: #{missing_overlap.join(', ')}"
  end
  invalid_native_only = native_only - native_methods
  errors << "#{class_name}: native-only methods without IC classification: #{invalid_native_only.join(', ')}" unless invalid_native_only.empty?
  declared_native_only = native_only & source_methods
  errors << "#{class_name}: native-only methods also have source declarations: #{declared_native_only.join(', ')}" unless declared_native_only.empty?

  unbacked_bodyless = method_bodies.filter_map do |name, bodies|
    name if bodies.include?(false) && !(native_methods + native_declarations + abstract_declarations).include?(name)
  end.sort
  unless unbacked_bodyless.empty?
    errors << "#{class_name}: bodyless declarations lack a native contract: #{unbacked_bodyless.join(', ')}"
  end

  unclassified = source_methods - classified
  stale = classified - source_methods
  errors << "#{class_name}: unclassified source methods: #{unclassified.join(', ')}" unless unclassified.empty?
  errors << "#{class_name}: classifications not declared in #{contract[:path]}: #{stale.join(', ')}" unless stale.empty?

  if contract[:autoload_guard]
    guard = Regexp.escape(contract[:autoload_guard])
    trigger = loader.match(/if\s+@#{guard}[^\n]*call_name in \((?<names>[^\n]+)\)\n\s*consider_autoload_name\("#{Regexp.escape(class_name)}"/)
    if trigger.nil?
      errors << "#{class_name}: missing loader trigger for @#{contract[:autoload_guard]}"
    else
      trigger_methods = trigger[:names].scan(/"([^"]+)"/).flatten.uniq.sort
      expected_trigger_methods = contract.fetch(:autoload_methods, fallback_methods).uniq.sort
      missing_trigger = expected_trigger_methods - trigger_methods
      stale_trigger = trigger_methods - expected_trigger_methods
      errors << "#{class_name}: source fallbacks missing loader triggers: #{missing_trigger.join(', ')}" unless missing_trigger.empty?
      errors << "#{class_name}: loader triggers without source fallbacks: #{stale_trigger.join(', ')}" unless stale_trigger.empty?
    end
  end

  if has_c_runtime
    if contract[:table] == nil
      retired_table = contract[:retired_table]
      if retired_table != nil && tables.key?(retired_table)
        errors << "#{class_name}: retired runtime IC table still exists: #{retired_table}"
      end
      actual_ic = []
    else
      actual_ic = assignments.fetch(contract[:table], {}).values.uniq.sort
    end
    missing_ic = native_methods - actual_ic
    stale_ic = actual_ic - native_methods
    errors << "#{class_name}: native IC classification missing runtime rows: #{missing_ic.join(', ')}" unless missing_ic.empty?
    errors << "#{class_name}: runtime IC rows not classified native: #{stale_ic.join(', ')}" unless stale_ic.empty?
    if contract[:table] && contract[:dispatch_key]
      table_case = /case\s+#{Regexp.escape(contract[:dispatch_key])}:\s*\*label = "[^"]+";\s*return\s+#{Regexp.escape(contract[:table])};/
      errors << "#{class_name}: runtime dispatch key #{contract[:dispatch_key]} does not select #{contract[:table]}" unless runtime.match?(table_case)
    end
  end
end

# ── Methods of the numbers ───────────────────────────────────────────────────
# A number carries no class reference, so the loader goes by the name of the
# method called. A method missing in its lists is undefined in a program that
# loads the class for no other reason.
NUMBER_LOADER_CONTRACTS = {
  "integer_source_method_unresolved" => {
    classes: %w[Int BigInt],
    paths: %w[core/numeric/int.w core/numeric/big_int.w core/integer.w core/numeric/real.w core/number.w core/traits/comparable.w],
    native: %w[each times]
  },
  "real_source_method_unresolved" => {
    classes: %w[Float Decimal],
    paths: %w[core/numeric/real.w core/number.w core/traits/comparable.w],
    # In the lists of Float and Decimal themselves.
    native: %w[abs negate sq to_s]
  }
}.freeze

NUMBER_LOADER_CONTRACTS.each do |guard, contract|
  trigger = loader.match(/if\s+@#{guard}[^\n]*call_name in \((?<names>[^\n]+)\)\n(?<loads>(?:\s*consider_autoload_name\([^\n]+\n)+)/)
  if trigger.nil?
    errors << "missing loader trigger for @#{guard}"
    next
  end
  listed = trigger[:names].scan(/"([^"]+)"/).flatten.uniq
  loaded = trigger[:loads].scan(/consider_autoload_name\("([^"]+)"/).flatten
  source = contract[:paths].map { |path| File.read(File.join(ROOT, path), encoding: "utf-8") }.join("\n")
  defined_methods = source.scan(/^  -> ([a-z][A-Za-z0-9_]*[?!]?)/).flatten.uniq - %w[new] - contract[:native]
  missing = defined_methods - listed
  stale = listed - defined_methods
  errors << "@#{guard}: methods missing in the loader's list: #{missing.sort.join(', ')}" unless missing.empty?
  errors << "@#{guard}: names in the loader's list that no class defines: #{stale.sort.join(', ')}" unless stale.empty?
  errors << "@#{guard}: loads #{loaded.join(', ')}, expected #{contract[:classes].join(', ')}" unless loaded == contract[:classes]
end

if dispatch_keys["Quantity"] != "0xC1" || (has_c_runtime && !runtime.match?(/case 0xC1:\s*\*label = "Quantity";\s*return w_ic_quantity_table;/))
  errors << "Quantity: compiler/runtime semantic dispatch key must be 0xC1"
end

# ── Arity contracts ──────────────────────────────────────────────────────────
# Every runtime IC row carries [min_argc, max_argc] — the argument count the
# native handler consumes, a trailing block counted as one argument, -1 for
# variadic. compiler/lib/builtin_arity.w mirrors the rows for the compile-time
# (E_LOWER_ARITY) and interpreter checks, so the two tables must agree row for
# row; and where the Core `.w` file declares the same instance method (bodied
# or bodiless, including alias_method arities), that declaration is the source
# of truth for both.
BUILTIN_ARITY_PATH = File.join(ROOT, "compiler", "lib", "builtin_arity.w")
builtin_arity = File.read(BUILTIN_ARITY_PATH, encoding: "utf-8")

table_labels = {}
runtime_arity = Hash.new { |hash, key| hash[key] = {} }
if has_c_runtime
  runtime.scan(/\*label\s*=\s*"([^"]+)";\s*return\s+(w_ic_\w+_table);/) do |label, table_name|
    table_labels[table_name] = label
  end

  assignments.each do |table_name, by_index|
    label = table_labels[table_name]
    if label.nil?
      errors << "#{table_name}: no dispatch key selects it in w_ic_table_for_key"
      next
    end
    by_index.each do |index, name|
      contract = row_arities.fetch(table_name, [])[index]
      next if contract.nil?
      previous = runtime_arity[label][name]
      if previous && previous != contract
        errors << "#{label}##{name}: runtime rows disagree on arity (#{previous.inspect} vs #{contract.inspect})"
      end
      runtime_arity[label][name] = contract
    end
  end
end

# The Tungsten runtime states its counts in one table, __builtin_arity in
# core/runtime/objects.w: `return 0xLOHI if __arity_names?(wvalue_bits("..."))`
# under each class label.
unless has_c_runtime
  table = File.read(W_OBJECTS_PATH, encoding: "utf-8")[/^fn __builtin_arity\(.*?(?=^fn )/m].to_s
  table.split(/^  if label == wvalue_bits\("(\w+)"\)\n/).drop(1).each_slice(2) do |label, rows|
    runtime_arity[label] = {}
    rows.scan(/^    return 0x(\h)(\h\h) if __arity_names\?\(wvalue_bits\("(.*)"\), name\)$/) do |low, high, names|
      names.gsub(/\\(.)/, '\1').split.each { |name| runtime_arity[label][name] = [low.hex, high.hex] }
    end
  end
  errors << "core/runtime/objects.w: __builtin_arity has no rows" if runtime_arity.empty?
end

mirror_dispatch = builtin_arity.scan(/^\s*"([^"]+)"\s*=>\s*(builtin_arity_\w+)\(method_name\)/).to_h
mirror_fns = Hash.new { |hash, key| hash[key] = {} }
builtin_arity.scan(/^-> (builtin_arity_\w+)\(name\)\n(.*?)(?=^-> |\z)/m) do |fn, body|
  body.scan(/^\s*"((?:\\.|[^"\\])+)"\s*=>\s*\[\s*(-?\d+)\s*,\s*(-?\d+)\s*\]/) do |name, min_text, max_text|
    mirror_fns[fn][name.gsub(/\\(.)/, '\1')] = [Integer(min_text, 10), Integer(max_text, 10)]
  end
end
mirror_arity = {}
mirror_dispatch.each do |label, fn|
  errors << "builtin_arity.w: #{label} dispatches to undefined #{fn}" unless mirror_fns.key?(fn)
  mirror_arity[label] = mirror_fns.fetch(fn, {})
end

arity_labels = runtime_arity.keys | mirror_arity.keys
# w_rt_ic_quantity counts Quantity's arguments itself.
arity_labels.delete("Quantity") unless has_c_runtime
arity_labels.sort.each do |label|
  runtime_rows = runtime_arity.fetch(label, {})
  mirror_rows = mirror_arity[label]
  if mirror_rows.nil?
    errors << "#{label}: runtime IC table has no compiler mirror in builtin_arity.w"
    next
  end
  missing = runtime_rows.keys - mirror_rows.keys
  stale = mirror_rows.keys - runtime_rows.keys
  errors << "#{label}: runtime rows missing from builtin_arity.w: #{missing.sort.join(', ')}" unless missing.empty?
  errors << "#{label}: builtin_arity.w rows without a runtime row: #{stale.sort.join(', ')}" unless stale.empty?
  (runtime_rows.keys & mirror_rows.keys).sort.each do |name|
    next if runtime_rows[name] == mirror_rows[name]
    errors << "#{label}##{name}: runtime row #{runtime_rows[name].inspect} vs builtin_arity.w #{mirror_rows[name].inspect}"
  end
end

# [min, max] accepted by one `-> name…` declaration line, in the runtime's
# convention: leading plain parameters are required, defaults and keyword
# parameters are optional, a `&` block parameter is one optional trailing
# slot, a splat makes the maximum open (-1). Returns [name, [min, max]] or
# nil for lines that are not instance-method declarations.
def declaration_arity(line)
  match = line.match(/^  ->\s+(?!\.)(.*)$/)
  return nil if match.nil?
  rest = match[1]
  if rest.start_with?("/")
    name = "/"
    rest = rest[1..]
  else
    name_match = rest.match(/\A([^\s(\/]+)/)
    return nil if name_match.nil?
    name = name_match[1]
    rest = rest[name.size..]
  end
  if (slash = rest.match(/\A\/(\d+)?(&)?/))
    fixed = slash[1] ? Integer(slash[1], 10) : 0
    return [name, [fixed, fixed + (slash[2] ? 1 : 0)]]
  end
  return [name, [0, 0]] unless rest.start_with?("(")
  depth = 0
  params = []
  current = +""
  rest[1..].each_char do |char|
    if depth == 0 && char == ")"
      params << current
      break
    end
    if depth == 0 && char == ","
      params << current
      current = +""
      next
    end
    depth += 1 if "([{".include?(char)
    depth -= 1 if ")]}".include?(char)
    current << char
  end
  min = 0
  max = 0
  params.map(&:strip).reject(&:empty?).each do |param|
    if param.start_with?("*")
      max = -1
    elsif param.start_with?("&") || param.include?("=") || param.match?(/\A\w+:/)
      max += 1 unless max == -1
    else
      min += 1
      max += 1 unless max == -1
    end
  end
  [name, [min, max]]
end

def merge_arity(contracts, name, contract)
  previous = contracts[name]
  if previous.nil?
    contracts[name] = contract
  else
    low = [previous[0], contract[0]].min
    high = (previous[1] < 0 || contract[1] < 0) ? -1 : [previous[1], contract[1]].max
    contracts[name] = [low, high]
  end
end

def declared_arity_contracts(class_body)
  contracts = {}
  class_body.each_line do |line|
    if (alias_match = line.match(/^  alias_method\s+:([^\s\/,]+)\/(\d+),/))
      fixed = Integer(alias_match[2], 10)
      merge_arity(contracts, alias_match[1], [fixed, fixed])
      next
    end
    decl = declaration_arity(line)
    merge_arity(contracts, decl[0], decl[1]) if decl
  end
  contracts
end

declaration_sources = RUNTIME_CLASS_CONTRACTS.filter_map do |class_name, contract|
  next if contract[:table].nil?
  [table_labels[contract[:table]] || class_name, contract[:path]]
end
declaration_sources << ["Quantity", "core/quantity.w"]
declaration_sources.each do |label, path|
  source = File.read(File.join(ROOT, path), encoding: "utf-8")
  sections = source.scan(/^\+ #{Regexp.escape(label)}(?:\s+<[^\n]+)?\s*$\n(.*?)(?=^\+ |\z)/m)
  next if sections.empty?
  declared = declared_arity_contracts(sections.flatten.join)
  checked_rows = has_c_runtime ? runtime_arity.fetch(label, {}) : mirror_arity.fetch(label, {})
  checked_rows.sort.each do |name, contract|
    decl = declared[name]
    next if decl.nil? || decl == contract
    errors << "#{label}##{name}: arity contract #{contract.inspect} disagrees with #{path} declaration #{decl.inspect} (the declaration is the source of truth)"
  end
end

if errors.empty?
  initialized = assignments.values.sum(&:size)
  classified = RUNTIME_CLASS_CONTRACTS.size
  mirrored = mirror_arity.values.sum(&:size)
  if has_c_runtime
    puts "core dispatch contracts: #{tables.size} IC tables, #{initialized} named rows, #{mirrored} arity contracts mirrored, #{quantity_methods.size} Quantity methods, #{classified} runtime classes consistent"
  else
    puts "core dispatch contracts (pure-W runtime): #{mirrored} arity contracts checked, #{quantity_methods.size} Quantity methods, #{classified} runtime classes consistent"
  end
else
  warn "core dispatch contracts: FAIL (#{errors.size} disagreement#{errors.size == 1 ? '' : 's'})"
  errors.each { |error| warn "  - #{error}" }
  exit 1
end
