# frozen_string_literal: true

require "bigdecimal"
require_relative "runtime/compiler_intrinsics"
require_relative "runtime/udp_sockets"
require_relative "runtime/operators"
require_relative "near_match"

module Tungsten
  # Control-flow signals use throw/catch instead of raise/rescue for performance.
  # throw/catch bypasses rescue clause checking during stack unwinding.
  BREAK_SIGNAL  = :w_break
  NEXT_SIGNAL   = :w_next
  RECASE_SIGNAL = :w_recase

  # Ruby-host adapter for the structured Core RegexMatch contract. Keep this
  # separate from ::MatchData so embedding Tungsten does not monkeypatch Ruby's
  # global regular-expression classes.
  class RegexMatchValue
    def initialize(match_data)
      @match_data = match_data
    end

    def [](key)
      @match_data[normalize_key(key)]
    rescue IndexError, TypeError
      nil
    end

    def offset(key)
      span = @match_data.offset(normalize_key(key))
      span[0].nil? ? nil : span
    rescue IndexError, TypeError
      nil
    end

    def begin_offset(key = 0)
      offset(key)&.[](0)
    end

    def end_offset(key = 0)
      offset(key)&.[](1)
    end

    def match
      @match_data[0]
    end

    def size
      @match_data.size
    end

    def captures
      @match_data.captures
    end

    def names
      @match_data.names
    end

    def named_captures
      @match_data.named_captures
    end

    def named_offsets
      @match_data.names.to_h { |name| [name, offset(name)] }
    end

    def pre_match
      @match_data.pre_match
    end

    def post_match
      @match_data.post_match
    end

    def to_a
      @match_data.to_a
    end

    def to_s
      match
    end

    def class_name
      "RegexMatch"
    end

    private

    def normalize_key(key)
      key.is_a?(Symbol) ? key.to_s : key
    end
  end

  class Interpreter < Visitor
    include Runtime::CompilerIntrinsics
    include Runtime::TextMethods
    include Runtime::UdpSockets
    include Runtime::Operators

    W_NIL           = 0x0000_0000_0000_0000
    W_FALSE         = 0x0000_0000_0000_0001
    W_TRUE          = 0x0000_0000_0000_0002
    W_UNDEF         = 0x0000_0000_0000_0003
    W_MEMO_MISS     = 0x0000_0000_0000_0004

    W_DOUBLE_BIAS   = 0x0001_0000_0000_0000

    W_TAG_INSTANT   = 0xFFF8_0000_0000_0000
    W_TAG_STRINGSYM = 0xFFF9_0000_0000_0000
    W_TAG_INT       = 0xFFFA_0000_0000_0000
    W_TAG_BIGINT    = 0xFFFB_0000_0000_0000
    W_TAG_CHAR      = 0xFFFC_0000_0000_0000
    W_TAG_DECIMAL   = 0xFFFD_0000_0000_0000
    W_TAG_PACKED    = 0xFFFE_0000_0000_0000
    W_TAG_DURATION  = 0xFFFF_0000_0000_0000

    W_PAYLOAD_MASK  = 0x0000_FFFF_FFFF_FFFF
    # v4: exact ceiling — NaNs canonicalize to qNaN before biasing, so the
    # largest boxable raw double is -inf and biased doubles end at
    # 0xFFF1_0000_0000_0000.
    W_DOUBLE_MAX    = 0xFFF1_0000_0000_0000
    W_TAG_MASK      = 0xFFFF_0000_0000_0000

    W_INT48_MAX = (1 << 47) - 1
    W_INT48_MIN = -(1 << 47)
    W_DECIMAL_SIG_MAX = (1 << 38) - 1
    W_DECIMAL_SIG_MIN = -(1 << 38)
    W_DECIMAL_SCALE_MAX = 63
    W_DECIMAL_SCALE_MIN = -64
    W_CURRENCY_SIG_MAX = (1 << 36) - 1
    W_CURRENCY_SIG_MIN = -(1 << 36)
    W_CURRENCY_SCALE_MAX = 15
    W_CURRENCY_SCALE_MIN = -16
    W_QUANTITY_SIG_MAX = (1 << 30) - 1
    W_QUANTITY_SIG_MIN = -(1 << 30)
    W_DURATION_NS_MAX = (1 << 46) - 1
    W_DURATION_NS_MIN = -(1 << 46)
    W_DURATION_MONTHS_MAX = (1 << 14) - 1
    W_DURATION_MONTHS_MIN = -(1 << 14)

    BUILTIN_METHODS = %w[to_s class class_name nil? is_a? respond_to? itself hash].freeze
    # What every value and class answers.
    UNIVERSAL_METHODS = %w[to_s hash nil? == != <=> is_a? respond_to? class class_name].to_h { |name| [name, true] }.freeze
    MACHINE_INT_HINTS = %w[i8 i16 i32 i64 i128 u8 u16 u32 u64 u128].freeze
    HIDDEN_RUBY_OBJECT_METHODS = {
      "object_id" => true,
      "__id__" => true,
      "equal?" => true
    }.freeze
    # Integer methods of call_primitive_method_from_nodes that Ruby's Integer lacks.
    INTEGER_ONLY_METHODS = %w[
      prev tetrate factorial primorial prime? nextprime next_prime prevprime prev_prime
    ].to_h { |name| [ name, true ] }.freeze
    PADDING_METHODS = { "ljust" => true, "rjust" => true, "center" => true }.freeze
    TYPE_INFO_METHODS = {
      "class" => true,
      "class_name" => true,
      "superclass" => true,
      "ancestors" => true
    }.freeze
    MEMO_MAX_SIZE = 10_000
    PROFILE_REPORT_LIMIT = 40
    UNSUPPORTED_CASE_LITERAL = Object.new.freeze
    NO_LITERAL_CASE_LOOKUP = Object.new.freeze
    BYTECODE_ENABLED = ENV["TUNGSTEN_BYTECODE"] == "1"
    DISPATCH_PROFILE_ENABLED = ENV["TUNGSTEN_PROFILE_CALLS"] == "1" || ENV["TUNGSTEN_PROFILE_DISPATCH"] == "1"
    NEXTS  = 1
    BREAKS = 2
    SIMPLE_WHILE_UNSUPPORTED = Object.new.freeze
    SIMPLE_WHILE_ALWAYS_TRUE = Object.new.freeze
    SIMPLE_METHOD_UNSUPPORTED = Object.new.freeze
    SIMPLE_W_METHOD_UNSUPPORTED = Object.new.freeze
    SIMPLE_BLOCK_UNSUPPORTED = Object.new.freeze
    STATIC_CONDITION_UNKNOWN = Object.new.freeze
    WYHASH_U64_MASK = 0xFFFF_FFFF_FFFF_FFFF
    WYHASH_S1 = 0xE703_7ED1_A0B4_28DB
    SIMPLE_WHILE_COMPARE_OPS = {
      :== => true,
      :!= => true,
      :< => true,
      :> => true,
      :<= => true,
      :>= => true
    }.freeze
    SIMPLE_WHILE_ARITH_OPS = {
      :+ => true,
      :- => true,
      :* => true,
      :/ => true,
      :% => true,
      :** => true,
      :& => true,
      :| => true,
      :^ => true,
      :<< => true,
      :>> => true
    }.freeze

    # Pre-compute once per method body whether it contains a Return node.
    # Avoids the overhead of `catch` (~3% of total) on every call when the
    # method never returns early. A `return` in a lambda leaves the method too.
    def self.body_has_return?(node)
      return false unless node
      return true if node.is_a?(AST::Return)
      return false if (node.is_a?(AST::Def) && node.name) || node.is_a?(AST::ClassDef) ||
                      node.is_a?(AST::ModuleDef) || node.is_a?(AST::TraitDef)

      node.children { |c| return true if body_has_return?(c) }
      false
    end

    def self.body_has_break?(node)
      body_has_control_signal?(node, AST::Break, :@has_break) do |child|
        child.is_a?(AST::Def) || child.is_a?(AST::Fn) || child.is_a?(AST::Block) ||
          child.is_a?(AST::While) || child.is_a?(AST::With)
      end
    end

    def self.body_has_next?(node)
      body_has_control_signal?(node, AST::Next, :@has_next) do |child|
        child.is_a?(AST::Def) || child.is_a?(AST::Fn) || child.is_a?(AST::Block) ||
          child.is_a?(AST::While) || child.is_a?(AST::With)
      end
    end

    # What else than its end ends a block or a lambda with this body.
    def self.exit_flags(body)
      (body_has_next?(body) ? NEXTS : 0) | (body_has_break?(body) ? BREAKS : 0)
    end

    def self.body_has_control_signal?(node, signal_class, cache_ivar, &boundary)
      return false unless node
      return true if node.is_a?(signal_class)
      return false if boundary.call(node)
      return node.instance_variable_get(cache_ivar) if node.instance_variable_defined?(cache_ivar)

      has_signal = false
      node.children do |child|
        if body_has_control_signal?(child, signal_class, cache_ivar, &boundary)
          has_signal = true
          break
        end
      end

      node.instance_variable_set(cache_ivar, has_signal)
      has_signal
    end
    private_class_method :body_has_control_signal?

    BUILTIN_TYPES = %w[
      String Integer Int Float Boolean Nil
      Array SmallArray Hash Symbol Range Decimal Rational Tuple
      Class Tungsten
    ].freeze
    BUILTIN_CONSTANT_NAMES = %w[
      π τ ϕ φ ℯ ℇ ∞ ℎ ℏ c G g₀ Nₐ kB e₀ R ε₀ μ₀ µ₀ σ α mₑ mₚ a₀ Eₕ Ry 𝐹
    ].freeze
    TUNGSTEN_KEYWORDS = %w[
      begin break case else elsif ensure exit extern false if in is loop module nil next parallel
      raise recase rescue return self super then trait true unless until use when while with yield
    ].to_h { |word| [ word, true ] }.freeze
    TUNGSTEN_TYPE_NAME_WORDS = %w[
      bool int integer string string_buffer
      i1 i4 i8 i16 i32 i64 i128
      u1 u4 u8 u16 u32 u64 u128
      w64
      f16 f32 f64 f80 f128 f256
      d128 c32 c64 c128
      bigint bigdecimal
      bf16 tf32 fp8 fp4 nf4 f8_e4m3 f8_e5m2
      mxfp8 mxfp6 mxfp4 mxint8
      posit8 posit16 posit32 posit64
    ].to_h { |word| [ word, true ] }.freeze
    LEXER_VALUE_TOKEN_TYPES = %i[
      INT FLOAT DECIMAL STRING STRING_INTERP REGEX REGEX_CAPTURE SYMBOL NAME CONSTANT TYPE ID IVAR CVAR GLOBAL RPAREN
      RBRACKET RBRACE MAGIC_FILE MAGIC_LINE MAGIC_DIR UUID CURRENCY QUANTITY DURATION WVALUE BYTE_ARRAY
      BYTE_ARRAY_INTERP DATE DATETIME TIME MONTH IP4 CIDR4 IP6 CIDR6 RATIONAL CHAR CODEPOINT KEY WORD_ARRAY SYMBOL_ARRAY
      BASE32 BASE58 BASE64 PARG SUPERSCRIPT EXPONENT COLOR SELF_REF
    ].to_h { |type| [ type, true ] }.freeze
    LEXER_OP_TYPES = {
      "<-" => :PRINT_OP,
      "<!" => :RAISE_OP,
      "=>" => :FAT_ARROW,
      "==" => :EQ,
      "=~" => :MATCH,
      "!=" => :NEQ,
      "<=" => :LTE,
      ">>" => :RSHIFT,
      ">=" => :GTE,
      "&." => :SAFE_NAV,
      "&&" => :AND,
      "||=" => :OR_ASSIGN,
      "||" => :OR,
      "|>" => :PIPE_FWD,
      "++" => :PLUS_PLUS,
      "+=" => :PLUS_EQ,
      "--" => :MINUS_MINUS,
      "-=" => :MINUS_EQ,
      "**" => :POW,
      "*=" => :STAR_EQ,
      "/=" => :SLASH_EQ,
      "%=" => :PERCENT_EQ,
      "-" => :MINUS,
      "*" => :STAR,
      "/" => :SLASH,
      "·" => :DOT_PRODUCT,
      "⋅" => :DOT_PRODUCT,
      "×" => :CROSS_PRODUCT,
      "%" => :PERCENT,
      "<" => :LT,
      ">" => :GT,
      "=" => :ASSIGN,
      "!" => :BANG,
      "..." => :DOTDOTDOT,
      ".." => :DOTDOT,
      ".+" => :DOT_PLUS,
      ".-" => :DOT_MINUS,
      ".*" => :DOT_STAR,
      "./" => :DOT_SLASH,
      ".|" => :DOT_PIPE,
      ".&" => :DOT_AMP,
      ".^" => :DOT_CARET,
      ".<<" => :DOT_LSHIFT,
      ".>>" => :DOT_RSHIFT,
      "." => :DOT,
      "," => :COMMA,
      "&(" => :BLOCK_CALL,
      "&" => :AMPERSAND,
      "|" => :PIPE,
      "^" => :CARET,
      "(" => :LPAREN,
      ")" => :RPAREN,
      "{" => :LBRACE,
      "}" => :RBRACE,
      "[" => :LBRACKET,
      "]" => :RBRACKET,
      "?" => :QUESTION,
      ":" => :COLON,
      ";" => :SEMICOLON
    }.freeze

    def initialize(argv: nil, sandbox: false)
      @env = Environment.new
      @root_env = @env
      @classes = {}
      @modules = {}
      @orphan_classes = {}
      @self_stack = [nil]
      @call_methods = []
      @call_locations = []
      @builtins = {}
      @method_builtins = {}
      @globals = {}
      @argv = (argv || ARGV).map(&:to_s)
      @dispatch = {}.compare_by_identity

      @loaded_files = {}
      # Files whose top level is executing right now, outermost first. A
      # `use` that resolves to one of them closes a cycle (E_LOAD_CYCLE).
      @use_stack = []
      @deprecation_warnings = {}
      @current_file = nil
      @source = nil
      @file_sources = {}  # file_path => source_code

      @profile_enabled = ENV["TUNGSTEN_PROFILE_CALLS"] == "1"
      @profile_reported = false
      @profile_caller_stack = ["<top-level>"]
      @profile_visit_calls_by_caller = Hash.new(0)
      @profile_visit_calls_by_target = Hash.new(0)
      @profile_binary_ops = Hash.new(0)
      @profile_dispatch_counts = Hash.new { |h, k| h[k] = Hash.new(0) }

      @sandbox = sandbox
      init_compiler_intrinsics
      Runtime::Builtins.setup(self, sandbox: sandbox)
      BUILTIN_TYPES.each { |name| @classes[name] ||= Runtime::WClass.new(name, nil) }
      # Ruby has one Integer representation. Give the heap continuation
      # its own method table while retaining inherited Int methods.
      @classes["BigInt"] = Runtime::WClass.new("BigInt", @classes.fetch("Int"))
    end

    # When sandbox is true, dangerous builtins are stubbed or blocked.
    # Used for running untrusted code (e.g. AI-generated output from `tungsten ai`).
    attr_reader :sandbox

    def define_builtin(name, &block)
      @builtins[name] = block
    end

    def define_method_builtin(name, &block)
      @method_builtins[name] = block
    end

    def argv
      @argv.dup
    end

    def argv=(values)
      @argv = values.map(&:to_s)
    end

    def profile_enabled?
      @profile_enabled
    end

    def profile_caller_label
      @profile_caller_stack.last || "<top-level>"
    end

    def profile_callable_label(func)
      case func
      when Runtime::WMethod
        owner = func.defining_class&.name || "<?>"
        "#{owner}##{func.name}"
      when AST::Def, AST::Fn
        loc = func.location
        file_label = loc&.file ? File.basename(loc.file) : "<?>"
        func.name ? "#{file_label}::#{func.name}" : "#{file_label}::<lambda>"
      else
        func.class.name.split("::").last
      end
    end

    def with_profile_callable(func)
      return yield unless profile_enabled?

      @profile_caller_stack.push(profile_callable_label(func))
      yield
    ensure
      @profile_caller_stack.pop
    end

    def profile_visit_call(target_label)
      return unless profile_enabled?

      @profile_visit_calls_by_caller[profile_caller_label] += 1
      @profile_visit_calls_by_target[target_label] += 1
    end

    def profile_binary_op(operator)
      return unless profile_enabled?

      @profile_binary_ops[operator] += 1
    end

    def profile_dispatch_path(table, key)
      return unless DISPATCH_PROFILE_ENABLED

      @profile_dispatch_counts[table][key] += 1
    end

    def print_profile_table(io, title, table)
      io.puts title
      io.puts "  (none)" if table.empty?
      table.sort_by { |name, count| [-count, name.to_s] }.first(PROFILE_REPORT_LIMIT).each do |name, count|
        io.puts format("  %9d  %s", count, name)
      end
    end

    def print_profile_report
      return unless profile_enabled? || DISPATCH_PROFILE_ENABLED
      return if @profile_reported

      @profile_reported = true
      io = $stderr
      io.puts
      io.puts "== Ruby Interpreter Counters =="
      print_profile_table(io, "visit_call by caller", @profile_visit_calls_by_caller)
      io.puts
      print_profile_table(io, "visit_call by target", @profile_visit_calls_by_target)
      io.puts
      print_profile_table(io, "visit_binary_op by operator", @profile_binary_ops)
      @profile_dispatch_counts.each do |title, table|
        io.puts
        print_profile_table(io, title, table)
      end
    end

    def set_variable(name, value)
      @env.set(name, value)
    end

    def run(source, file_path: nil)
      @current_file = File.expand_path(file_path) if file_path
      @use_stack = [@current_file] if file_path
      @source = source
      @file_sources[@current_file] = source if @current_file
      ast = parse_with_file(source, @current_file)
      catch(@env) { refuse_stray_transfers { evaluate(ast) } }
    rescue Tungsten::Error => e
      e.call_stack ||= build_call_stack
      raise
    rescue NoMethodError, ZeroDivisionError, SystemStackError, TypeError, ::FrozenError => e
      raise runtime_error_from_exception(e)
    ensure
      print_profile_report
    end

    def save_state
      {
        env: @env,
        classes: @classes.dup,
        modules: @modules.dup,
        self_stack: @self_stack.dup,
        call_methods: @call_methods.dup,
        call_locations: @call_locations.dup,
        globals: @globals.dup,
        loaded_files: @loaded_files.dup,
        current_file: @current_file,
        source: @source,
        file_sources: @file_sources.dup,
        runtime_class_state: snapshot_runtime_class_state
      }
    end

    def restore_state(snapshot)
      restore_runtime_class_state(snapshot[:runtime_class_state])
      @env = snapshot[:env]
      @classes = snapshot[:classes]
      @modules = snapshot[:modules]
      @self_stack = snapshot[:self_stack]
      @call_methods = snapshot[:call_methods]
      @call_locations = snapshot[:call_locations]
      @globals = snapshot[:globals]
      @loaded_files = snapshot[:loaded_files]
      @current_file = snapshot[:current_file]
      @source = snapshot[:source]
      @file_sources = snapshot[:file_sources]
    end

    def evaluate_isolated(source, file_path: nil)
      snapshot = save_state
      outer_program = @program_env
      @env = @program_env = Environment.new(@env, barrier: true)
      run(source, file_path: file_path)
    ensure
      @program_env = outer_program
      restore_state(snapshot)
    end

    def snapshot_runtime_class_state
      seen = {}.compare_by_identity
      (@classes.values + @modules.values).each do |klass|
        next unless klass.is_a?(Runtime::WClass)
        next if seen.key?(klass)

        seen[klass] = {
          superclass: klass.superclass,
          methods: klass.methods.dup,
          method_overloads: klass.method_overloads.transform_values(&:dup),
          traits: klass.traits.dup,
          version: klass.version,
          class_vars: klass.class_vars.dup
        }
      end
      seen
    end

    def restore_runtime_class_state(snapshot)
      return unless snapshot

      snapshot.each do |klass, state|
        klass.superclass = state[:superclass]
        klass.methods = state[:methods]
        klass.method_overloads = state[:method_overloads]
        klass.traits = state[:traits]
        klass.version = state[:version]
        klass.class_vars = state[:class_vars]
      end
    end

    def reload_module(path)
      path = File.expand_path(path)
      source = File.read(path)
      prev_file = @current_file
      @current_file = path
      @source = source
      @file_sources[path] = source
      ast = parse_with_file(source, path)
      evaluate(ast)
    ensure
      @current_file = prev_file
    end

    def evaluate(node)
      node.eval_in(self)
    end

    def evaluate_fallback(node)
      klass = node.class
      __send__(@dispatch[klass] ||= klass.visitor_method, node)
    end

    def read_ivar(name)
      @self_stack.last.instance_vars[name]
    end

    def runtime_error(msg, node: nil, length: nil)
      raise build_runtime_error(msg, node: node, length: length)
    end

    # A name nothing defines, in the words of undefined_name_message in
    # compiler/lib/name_hints.w.
    def undefined_name(name, node)
      name = name.to_s
      class_like = name.match?(/\A[A-Z].*[a-z]/)
      message = class_like ? "Undefined class '#{name}'" : "Undefined variable or method '#{name}'"
      message += foreign_name_hint(name) || NearMatch.help(name, class_like ? class_names : names_in_reach)
      raise undefined_error("NameError", message, node, name)
    end

    # A call to a function nothing defines.
    def unknown_function(name, node)
      name = name.to_s
      functions = @env.visible_names.select { |known| @env.get(known).is_a?(Tungsten::AST::Def) }
      message = "unknown function '#{name}'#{foreign_name_hint(name) || NearMatch.help(name, functions)}"
      raise undefined_error("NoMethodError", message, node, name)
    end

    # In a compiled program this is an error before it runs, reported without
    # the class that `rescue` sees here.
    def undefined_error(class_name, message, node, name)
      err = typed_runtime_error(class_name, message, node: node, length: name.length)
      err.raised_class = nil
      err
    end

    # Variables and functions, then methods on self.
    def names_in_reach
      owner = @self_stack.last
      owner = owner.w_class if owner.is_a?(Runtime::WObject)
      owner = nil unless owner.is_a?(Runtime::WClass)
      @env.visible_names + class_chain(owner).flat_map { |klass| klass.methods.keys }
    end

    def class_names
      @classes.keys + @modules.keys + (@core_autoload_table || {}).keys
    end

    # The Tungsten spelling of a familiar name from another language, from the
    # table the other engines use.
    def foreign_name_hint(name)
      @foreign_name_hints ||= begin
        table = File.expand_path("../../../../compiler/lib/name_hints.w", __dir__)
        rows = File.exist?(table) ? File.read(table).scan(/^    "(\w+)" => "((?:\\.|[^"\\])*)"$/) : []
        rows.to_h { |known, hint| [ known, hint.gsub(/\\(.)/, '\1') ] }
      end
      hint = @foreign_name_hints[name]
      " — #{hint}" if hint
    end

    # Say where an error happened, unless it already does.
    def place_error(err, node)
      return err if err.location

      err.location = node&.location
      err.source_code = source_for(node&.location&.file)
      err.file_path = node&.location&.file || @current_file
      err
    end

    def build_runtime_error(msg, node: nil, length: nil)
      err = place_error(Tungsten::Error.new(msg), node)
      err.name_length = length
      err.call_stack = build_call_stack
      err
    end

    # Native Ruby exceptions a builtin can raise, in subclass-first order,
    # mapped to the Core error class (core/errors/) a compiled program raises
    # for the same failure. Anything else in the StandardError family maps
    # to Error.
    NATIVE_ERROR_CLASSES = [
      [ ::KeyError, "KeyError" ],
      [ ::StopIteration, "StopIteration" ],
      [ ::IndexError, "IndexError" ],
      [ ::FrozenError, "FrozenError" ],
      [ ::NoMethodError, "NoMethodError" ],
      [ ::NameError, "NameError" ],
      [ ::ZeroDivisionError, "ZeroDivisionError" ],
      [ ::RangeError, "RangeError" ],
      [ ::ArgumentError, "ArgumentError" ],
      [ ::TypeError, "TypeError" ],
      [ ::EOFError, "EndOfFile" ],
      [ ::Errno::ENOENT, "FileNotFound" ],
      [ ::Errno::EACCES, "PermissionDenied" ],
      [ ::Errno::ECONNREFUSED, "ConnectionRefused" ],
      [ ::IOError, "IOError" ],
      [ ::SystemCallError, "IOError" ]
    ].freeze

    # A runtime error whose rescued value is an instance of the Core error
    # class `class_name`, as if the program had run `raise class_name, msg`.
    def typed_runtime_error(class_name, msg, node: nil, length: nil)
      err = build_runtime_error(msg, node: node, length: length)
      w_class = @classes[class_name] || try_autoload_core(class_name)
      err.raised_value = instantiate(w_class, [ msg ]) if w_class.is_a?(Runtime::WClass)
      err.raised_class = class_name
      err
    end

    # The arity-contract failure every engine raises for a fixed-signature
    # method (compiler/lib/builtin_arity.w, runtime.c w_arity_contract_error).
    # `expected` is a number or a range of numbers.
    def check_arity!(method_name, count, expected)
      return if expected === count

      noun = expected == 1 ? "argument" : "arguments"
      raise typed_runtime_error(
        "ArgumentError",
        "'#{method_name}' takes #{expected} #{noun}, got #{count} — arguments are never silently dropped or padded"
      )
    end

    def runtime_error_from_exception(error, node: nil)
      raise error unless error.is_a?(::StandardError) || error.is_a?(::SystemStackError)
      return build_runtime_error("stack level too deep (infinite recursion?)", node: node) if error.is_a?(::SystemStackError)

      class_name = NATIVE_ERROR_CLASSES.find { |klass, _| error.is_a?(klass) }&.last || "Error"
      typed_runtime_error(class_name, native_error_message(error), node: node)
    end

    def native_error_message(error)
      case error
      when ::NoMethodError
        receiver = begin
          error.receiver
        rescue ::ArgumentError
          nil
        end
        # A receiver can contain the entire interpreter through its captured
        # environments. Avoid traversing that graph while reporting an error.
        label = case receiver
                when Runtime::WObject then receiver.to_s
                when ::String then receiver[0, 120].inspect
                when ::Integer, ::Float, ::Symbol, true, false then receiver.inspect
                when nil then nil
                else "#<#{receiver.class}>"
                end
        "undefined method '#{error.name}'#{label ? " for #{label}" : ""}"
      when ::ZeroDivisionError
        "division by zero"
      when ::FrozenError
        error.receiver.is_a?(::Array) ? "can't modify frozen Array" : error.message
      else
        error.message
      end
    end

    # A call to a method that `recv` does not have, in the words of the other
    # engines (w_method_dispatch in core/runtime/objects.w).
    def undefined_method(recv, node)
      name = node.name.to_s
      # Of equally close names the alphabetically first, as in compiled programs.
      message = "undefined method '#{name}' for #{receiver_label(recv)}#{NearMatch.help(name, method_names(recv).map(&:to_s).sort)}"
      raise typed_runtime_error("NoMethodError", message, node: node, length: name.length)
    end

    def receiver_label(recv)
      case recv
      when Runtime::WObject then recv.w_class ? recv.w_class.name : recv.to_s
      when Runtime::WClass then "class #{recv.name}"
      else primitive_runtime_class(recv)&.name || tungsten_class_name(recv)
      end
    end

    def method_names(recv)
      case recv
      when Runtime::WObject then class_chain(recv.w_class).flat_map { |klass| klass.methods.keys }
      when Runtime::WClass then [ "new" ] + class_chain(recv).flat_map { |klass| klass.class_methods.keys }
      when nil then []
      else
        class_chain(primitive_runtime_class(recv)).flat_map { |klass| klass.methods.keys } + builtin_method_names(recv)
      end
    end

    # The methods of a built-in type, from the lists of __near_builtin_methods.
    def builtin_method_names(recv)
      @builtin_method_names ||= begin
        lists = File.expand_path("../../../../core/runtime/near_match.w", __dir__)
        rows = File.exist?(lists) ? File.read(lists).scan(/__wv_is_(\w+)\?\(recv\)\n\s+return wvalue_bits\("([^"]+)"\)/) : []
        rows.to_h { |type, names| [ type, names.split ] }
      end
      type = case recv
             when ::String then "stringy"
             when ::Array then "array"
             when ::Hash then "hash"
             when ::Integer then "int"
             when ::Float then "double"
             end
      @builtin_method_names.fetch(type, [])
    end

    def class_chain(w_class)
      chain = []
      while w_class
        chain << w_class
        w_class = w_class.superclass
      end
      chain
    end

    def source_for(file)
      return @source unless file
      @file_sources[file] || @source
    end

    def resolve_cached_local(node, name)
      shape = @env.layout_shape
      return @env.slot_values[node.cached_slot] if node.cached_layout_shape == shape

      if (ce = node.cached_env)
        return ce.slot_values[node.cached_slot] if ce.equal?(@env)
        return ce.slot_values[node.cached_slot] if node.cached_miss_shape == shape && @env.parent.equal?(ce)
      end

      idx = @env.slot_index(name)
      if idx
        node.cached_env = @env
        node.cached_slot = idx
        node.cached_layout_shape = shape
        return @env.slot_values[idx]
      end

      parent = @env.parent
      env = parent
      while env
        idx = env.slot_index(name)
        if idx
          node.cached_env = env
          node.cached_slot = idx
          node.cached_layout_shape = 1
          node.cached_miss_shape = env.equal?(parent) ? shape : 1
          return env.slot_values[idx]
        end

        env = env.parent
      end

      Environment::UNDEFINED
    end

    def cached_w_method(node, owner)
      return nil unless owner
      return nil unless (cached_owner = node.cached_dispatch_owner)&.equal?(owner)
      return nil unless node.cached_dispatch_version == ((Runtime::WClass.hierarchy_epoch << 16) ^ owner.version)

      node.cached_w_method
    end

    def cache_w_method(node, owner, method)
      node.cached_dispatch_owner = owner
      node.cached_dispatch_version = (Runtime::WClass.hierarchy_epoch << 16) ^ owner.version
      node.cached_w_method = method
    end

    def resolve_w_method(node, owner, name)
      return nil unless owner

      ver = (Runtime::WClass.hierarchy_epoch << 16) ^ owner.version
      if (cached_owner = node.cached_dispatch_owner)&.equal?(owner) &&
         node.cached_dispatch_version == ver
        return node.cached_w_method
      end

      call_args = node.is_a?(AST::Call) ? node.args : nil
      method = owner.lookup_method(name, argc: (call_args || EMPTY_ARGS).size)
      node.cached_dispatch_owner = owner
      node.cached_dispatch_version = ver
      node.cached_w_method = method
      method
    end

    # ---- Typed overloads ------------------------------------------------
    #
    # `-> combine(other) (BigInt)` / `-> combine(other) (Number)` sibling
    # definitions select by the ARGUMENT's runtime type at dispatch,
    # mirroring the self-hosted interpreter's select_typed_overload /
    # overload_matches_args? / exact_tag_overload_name? chain
    # (compiler/lib/interpreter.w; parity guard:
    # spec/compiler/overload_exact_tag_parity_spec.w). Names without typed
    # overloads never enter this path — the WClass.typed_overload_names
    # gate is a single hash probe — so untyped dispatch (including its
    # per-node inline caches and simple-method plans, which memoize one
    # callee per name and would otherwise serve a stale pick) is unchanged.

    I48_MIN = -(2**47)
    I48_MAX = (2**47) - 1

    def self.integer_class_name(value)
      value < I48_MIN || value > I48_MAX ? "BigInt" : "Int"
    end

    # Numeric-tower ancestry hardcoded so specificity ordering works even
    # when the core class files are not loaded (mirrors interpreter.w's
    # class_name_subtype? Number fallback philosophy).
    TYPED_OVERLOAD_TOWER = {
      "BigInt" => %w[Int Integer Real Number].freeze,
      "Int" => %w[Integer Real Number].freeze,
      "Integer" => %w[Real Number].freeze,
      "Float" => %w[Real Number].freeze,
      "Decimal" => %w[Real Number].freeze
    }.freeze

    def typed_overload_group(owner, name)
      return nil unless owner && Runtime::WClass.typed_overload_names.key?(name)

      owner.typed_overloads_for(name)
    end

    def dispatch_typed_overload(recv, owner, overloads, node, block)
      args = evaluate_args(node.args)
      method = select_typed_overload(overloads, args.size, args)

      unless method
        # No typed match — the last-definition pick, exactly as untyped
        # dispatch would resolve it.
        method = owner.lookup_method(node.name, argc: args.size)
        unless method
          undefined_method(recv, node)
        end

        # Preserve implicit construction from the receiver's class (see
        # the untyped WObject dispatch path in visit_call).
        if recv.is_a?(Runtime::WObject) && args.size > 1 &&
           (method.params || EMPTY_ARGS).size == 1 && method.splat_index.nil?
          constructor = owner.lookup_method("new", argc: args.size)
          if constructor && (constructor.params || EMPTY_ARGS).size == args.size
            return call_w_method(recv, method, [ instantiate(owner, args) ], block, call_node: node)
          end
        end
      end

      call_w_method(recv, method, args, block, call_node: node)
    end

    # Among same-arity typed overloads whose declared parameter types all
    # match the evaluated arguments' runtime types, the most specific wins.
    def select_typed_overload(overloads, argc, args)
      best = nil
      overloads.each do |m|
        pts = m.param_types
        next unless pts
        next unless m.splat_index.nil? && (m.params || EMPTY_ARGS).size == argc
        next unless typed_overload_args_match?(pts, args)

        best = m if best.nil? || param_types_more_specific?(pts, best.param_types)
      end
      best
    end

    def typed_overload_args_match?(pts, args)
      pts.each_with_index do |pt, j|
        return false if j >= args.size
        return false unless typed_overload_arg_matches?(args[j], pt.to_s)
      end
      true
    end

    def typed_overload_arg_matches?(value, type_name)
      # Exact-tag rule, mirroring interpreter.w's exact_tag_overload_name?:
      # "BigInt" matches by magnitude alone (outside the i48 inline range)
      # — unless some interpreted class DESCENDS from BigInt, in which
      # case ancestry routes subclass instances to the arm written for
      # them and plain integers keep the same magnitude test below.
      if type_name == "BigInt" && bigint_exact_tag_overload?
        return value.is_a?(::Integer) && (value < I48_MIN || value > I48_MAX)
      end

      typed_overload_value_matches?(value, type_name)
    end

    def bigint_exact_tag_overload?
      @classes.each_value do |klass|
        next unless klass.is_a?(Runtime::WClass)

        sup = klass.superclass
        guard = 0
        while sup && guard < 64
          return false if sup.name == "BigInt"

          sup = sup.superclass
          guard += 1
        end
      end
      true
    end

    def typed_overload_value_matches?(value, type_name)
      case value
      when Runtime::WObject
        klass = value.w_class
        while klass
          return true if klass.name == type_name

          klass = klass.superclass
        end
        # Load-order-tolerant fallback mirroring class_name_subtype?: an
        # instance whose class the table cannot resolve still matches the
        # universal numeric-tower base.
        type_name == "Number" && !@classes.key?(value.w_class.name)
      when ::Integer
        case type_name
        when "Int", "Integer", "Real", "Number" then true
        when "BigInt" then value < I48_MIN || value > I48_MAX
        else false
        end
      when ::Float
        type_name == "Float" || type_name == "Real" || type_name == "Number"
      when ::BigDecimal
        type_name == "Decimal" || type_name == "Real" || type_name == "Number"
      when ::String then type_name == "String"
      when ::Symbol then type_name == "Symbol"
      when Tungsten::CharValue then type_name == "Codepoint" || (type_name == "Char" && value.ascii?)
      when Tungsten::SmallArrayValue then type_name == "SmallArray"
      when ::Array then type_name == "Array"
      when ::Hash then type_name == "Hash"
      when true, false then type_name == "Boolean"
      else
        false
      end
    end

    # `a` is at least as specific as `b` when each declared type is the
    # same as, or a subclass of, `b`'s — so `(VecLike)` beats `(Number)`
    # for a Vec3 argument while `(Number)` stays the base fallback.
    def param_types_more_specific?(a, b)
      return true if b.nil?

      a.each_with_index do |pt, j|
        return true if j >= b.size
        return false unless class_name_subtype?(pt.to_s, b[j].to_s)
      end
      true
    end

    # Is the class named `a_name` the same as, or a descendant of,
    # `b_name`? Walks the class table's superclass chain; Number is the
    # universal numeric-tower base (load-order tolerant).
    def class_name_subtype?(a_name, b_name)
      return true if a_name == b_name

      klass = @classes[a_name]
      guard = 0
      while klass.is_a?(Runtime::WClass) && guard < 64
        return true if klass.name == b_name

        klass = klass.superclass
        guard += 1
      end
      return true if b_name == "Number"

      supers = TYPED_OVERLOAD_TOWER[a_name]
      !supers.nil? && supers.include?(b_name)
    end

    def build_call_stack
      @call_methods.each_with_index.map do |method, i|
        recv = method.defining_class&.name
        name = method.name
        label = recv ? "#{recv}##{name}" : name.to_s
        loc = @call_locations[i]
        loc = loc.location if loc.is_a?(AST::Node)
        { label: label, location: loc }
      end
    end

    def parse_with_file(source, file)
      with_gc_paused_for_parse do
        parser = Tungsten::Parser.new(source)
        parser.file = file if file
        parser.parse.set_parents!
      end
    end

    def inspect_wvalue_literal(raw)
      load_inspection_support
      inspect_wvalue_literal(raw)
    end

    def inspect_runtime_value(value)
      load_inspection_support
      inspect_runtime_value(value)
    end

    def completion_names
      load_inspection_support
      completion_names
    end

    def inline_signature_for(source)
      load_inspection_support
      inline_signature_for(source)
    end

    def method_reference(ref)
      load_inspection_support
      method_reference(ref)
    end

    private

    def load_inspection_support
      require "tungsten/interpreter/inspection"
    end

    def load_quantity_support
      require "tungsten/interpreter/quantity_support"
    end

    def load_builtin_constant_support
      require "tungsten/interpreter/builtin_constants"
    end

    def with_gc_paused_for_parse
      already_disabled = GC.disable
      yield
    ensure
      return if already_disabled

      GC.enable
      # Parsing creates a burst of short-lived lexer/parser objects.
      # Collect once before interpretation so the next GC runs later.
      GC.start(full_mark: false, immediate_mark: false, immediate_sweep: true)
    end

    def visit_w_value(node)
      decode_w_value(node.value, node.raw)
    end

    def decode_w_value(bits, raw = nil)
      bits = bits.to_i

      case bits
      when W_NIL then return nil
      when W_FALSE then return false
      when W_TRUE then return true
      end

      return decode_w_value_double(bits) if w_value_double?(bits)

      case bits & W_TAG_MASK
      when W_TAG_INT
        sign_extend(bits & W_PAYLOAD_MASK, 48)
      when W_TAG_STRINGSYM
        decode_w_value_stringy(bits, raw)
      when W_TAG_CHAR
        decode_w_value_char(bits, raw)
      else
        Runtime::RawWValue.new(bits, raw)
      end
    end

    def w_value_double?(bits)
      bits >= W_DOUBLE_BIAS && bits <= W_DOUBLE_MAX
    end

    def decode_w_value_double(bits)
      ieee_bits = bits - W_DOUBLE_BIAS
      [ ieee_bits ].pack("Q>").unpack1("G")
    end

    def decode_w_value_stringy(bits, raw)
      mode = (bits >> 1) & 0x7
      is_symbol = (bits & 1) == 1
      return Runtime::RawWValue.new(bits, raw) if mode > 5

      bytes = []
      mode.times do |i|
        bytes << ((bits >> (4 + (8 * i))) & 0xFF)
      end

      text = bytes.pack("C*").force_encoding(Encoding::UTF_8)
      is_symbol ? text.to_sym : text
    end

    def decode_w_value_char(bits, raw)
      subtype = (bits >> 46) & 0x3
      return Runtime::RawWValue.new(bits, raw) unless subtype == 3

      Tungsten::CharValue.new(bits & 0x1F_FFFF)
    rescue RangeError
      Runtime::RawWValue.new(bits, raw)
    end

    def sign_extend(value, width)
      sign_bit = 1 << (width - 1)
      mask = 1 << width
      value >= sign_bit ? value - mask : value
    end

    def visit_boolean(node)
      node.value
    end

    def visit_nil(node)
      nil
    end

    def visit_string_literal(node)
      node.value
    end

    def visit_regex_literal(node)
      node.value
    end

    # Matches and leaves the groups in `$~`, `$0`, `$1`, ...
    def regex_matches?(regex, subject)
      match = regex.find(subject)
      return false unless match

      @globals["$~"] = match
      @globals["$0"] = match[0]
      match.captures.each_with_index { |capture, i| @globals["$#{i + 1}"] = capture }
      true
    end

    def visit_symbol(node)
      node.eval_in(self)
    end

    def visit_string_interpolation(node)
      node.parts.map { |part| w_to_s(part.eval_in(self)) }.join
    end

    def visit_char(node)
      Tungsten::CharValue.new(node.value)
    end

    def visit_magic_constant(node)
      case node.value
      when :__LINE__
        node.location&.row || 0
      when :__FILE__
        @current_file || "(eval)"
      when :__DIR__
        @current_file ? File.dirname(@current_file) : Dir.pwd
      end
    end

    def visit_array_literal(node)
      result = []
      node.list.each do |e|
        if e.is_a?(Tungsten::AST::Splat)
          result.concat(Array(e.exp.eval_in(self)))
        else
          result << e.eval_in(self)
        end
      end
      result
    end

    def visit_tuple(node)
      node.elements.map { |e| e.eval_in(self) }.freeze
    end

    def visit_hash_literal(node)
      result = {}
      node.entries.each do |key_node, value_node|
        result[canonical_hash_key(key_node.eval_in(self))] = value_node.eval_in(self)
      end
      result
    end

    def visit_range_literal(node)
      from = node.from.eval_in(self)
      if node.to.nil?
        return node.exclusive ? (from...) : (from..)
      end
      to = node.to.eval_in(self)
      node.exclusive ? (from...to) : (from..to)
    end

    def visit_ip4(node)          = IP4.new(node.value)
    def visit_ip6(node)          = IP6.new(node.value)
    def visit_cidr4(node)        = CIDR4.new(node.value)
    def visit_cidr6(node)        = CIDR6.new(node.value)
    def visit_date(node)         = Date.new(node.value)
    def visit_date_time(node)    = DateTime.new(node.value)
    def visit_time_literal(node) = Time.new(node.value)
    def visit_set_literal(node)      = SetLiteral.new(node.elements.map { |e| e.eval_in(self) })
    def visit_multiset_literal(node) = MultisetLiteral.new(node.elements.map { |e| e.eval_in(self) })
    def visit_uuid(node)         = UUID.new(node.value)
    def visit_color_literal(node) = Color.new(node.r, node.g, node.b, node.a)
    def visit_rational_literal(node) = node.value
    def visit_duration(node)     = Duration.parse(node.value)
    def visit_month(node)        = node.value
    def visit_week(node)         = node.value

    def visit_key_literal(node)
      Tungsten::Key.parse(node.value)
    end

    def visit_byte_array_literal(node)
      Tungsten::ByteArray.new(node.value)
    end

    def visit_typed_array(node)
      size = node.size.eval_in(self).to_i
      case node.element_type.to_s
      when "u8"
        U8Array.new(size, 0)
      when "bool"
        TypedArrayValue.new(size, false)
      when "f32", "f64", "f8_e4m3", "f8_e5m2"
        TypedArrayValue.new(size, 0.0)
      else
        TypedArrayValue.new(size, 0)
      end
    end

    def visit_byte_array_interpolation(node)
      result = []
      node.parts.each do |part|
        val = part.eval_in(self)
        case val
        when Tungsten::ByteArray
          result.concat(val.bytes)
        when Integer
          runtime_error("byte value #{val} out of range (0-255)", node: node) unless val >= 0 && val <= 255
          result << val
        else
          runtime_error(
            "byte array interpolation must produce Integer or ByteArray, got #{tungsten_class_name(val)}",
            node: node
          )
        end
      end
      Tungsten::ByteArray.new(result)
    end

    def visit_currency_literal(node)
      value = BigDecimal(node.value_str.to_s.delete("_"))
      Tungsten::Currency.new(value, node.symbol)
    end

    def visit_percentage_literal(node)
      value = case node.num_type
              when :FLOAT   then node.value_str.delete("~").to_f
              when :DECIMAL then BigDecimal(node.value_str)
              else               node.value_str.to_f
              end
      Tungsten::Percentage.new(value)
    end

    def visit_measurement_literal(node)
      value = node.number.eval_in(self)
      measurement_literal(value, node.uncertainty)
    end

    def measurement_operand(value)
      return value.value if value.is_a?(Tungsten::Measurement)
      if value.is_a?(Runtime::WObject) && value.w_class.name == "Measurement"
        return call_w_method(value, value.w_class.lookup_method("value"), [])
      end
      value
    end

    def measurement_literal(value, sigma)
      klass = @classes["Measurement"]
      return instantiate(klass, [value, sigma]) if klass&.lookup_method("new", argc: 2)
      Tungsten::Measurement.new(value, sigma)
    end

    # The Ruby embedding exposes native Measurement literals. If a later
    # import or constructor loads the core class, adopt earlier readings and
    # their signed contributions into the same core representation.
    def core_reading(reading)
      klass = @classes["Measurement"]
      return reading unless klass&.lookup_method("new", argc: 2)
      @adopted_readings ||= ObjectSpace::WeakKeyMap.new
      key = reading.identity_token
      return @adopted_readings[key] if @adopted_readings.key?(key)

      result = instantiate(klass, [reading.value, reading.uncertainty,
                                   reading.lower_uncertainty, reading.upper_uncertainty,
                                   reading.coverage_factor, reading.confidence,
                                   reading.degrees_of_freedom, reading.provenance])
      sources = instantiate(@classes.fetch("MeasurementSources"), [])
      add = sources.w_class.lookup_method("add")
      reading.source_terms.each do |token, contribution|
        call_w_method(sources, add, [token, contribution, 0.0, 0.0])
      end
      call_w_method(result, klass.lookup_method("with_sources"), [sources])
      @adopted_readings[key] = result
    end

    def visit_quantity_literal(node)
      load_quantity_support
      visit_quantity_literal(node)
    end

    def visit_list(node)
      items = node.list
      len = items.length
      return nil if len == 0
      return items[0].eval_in(self) if len == 1

      result = nil
      i = 0
      while i < len
        result = items[i].eval_in(self)
        i += 1
      end
      result
    end

    # Exact-tower equality: Integer/Rational/Decimal (BigDecimal) cross-
    # equal by mathematical value, which plain Ruby == already provides.
    # Binary Floats are approximations and equal only other Floats —
    # ordering crosses the boundary, equality deliberately does not
    # (matching the native runtime's w_eq).
    def tungsten_eq(left, right)
      return left == right if left.is_a?(Integer) && right.is_a?(Integer)
      return left.equal?(right) if left.is_a?(::Symbol) || right.is_a?(::Symbol) || left.nil? || right.nil?

      if left.is_a?(Float)
        return left == right if right.is_a?(Float)
        return false if right.is_a?(Numeric)
      elsif right.is_a?(Float)
        return false if left.is_a?(Numeric)
      end
      return right == left if right.is_a?(Tungsten::CharValue) && left.is_a?(Integer)
      if (left.is_a?(::Hash) && right.is_a?(::Hash)) ||
         (left.is_a?(::Array) && right.is_a?(::Array))
        return container_eq(left, right, {})
      end
      left == right
    end

    # Structural container equality with symbol/string key indifference —
    # this engine stores label-literal keys as strings but subscript symbol
    # writes as symbols, so raw ::Hash#== would see two spellings of the
    # same Tungsten hash as unequal. Mirrors native w_eq's container arms:
    # hash equality is order-independent, nested scalars keep exact-tower
    # semantics (float isolation), and a pair already under comparison is
    # presumed equal so reference cycles terminate.
    def container_eq(a, b, seen)
      pair = [a.object_id, b.object_id]
      return true if seen[pair]
      seen[pair] = true
      begin
        if a.is_a?(::Array) && b.is_a?(::Array)
          return false unless a.length == b.length
          a.each_index do |i|
            return false unless container_element_eq(a[i], b[i], seen)
          end
          true
        elsif a.is_a?(::Hash) && b.is_a?(::Hash)
          return false unless a.size == b.size
          a.each do |k, v|
            if b.key?(k)
              bk = k
            elsif k.is_a?(::Symbol) && b.key?(k.name)
              bk = k.name
            elsif k.is_a?(String) && b.key?(k.to_sym)
              bk = k.to_sym
            else
              return false
            end
            return false unless container_element_eq(v, b[bk], seen)
          end
          true
        else
          false
        end
      ensure
        seen.delete(pair)
      end
    end

    def container_element_eq(x, y, seen)
      if (x.is_a?(::Hash) && y.is_a?(::Hash)) || (x.is_a?(::Array) && y.is_a?(::Array))
        container_eq(x, y, seen)
      else
        tungsten_eq(x, y)
      end
    end

    # Exactness-gated literal adaptation (matches the native w_eq_lit):
    # an int/decimal LITERAL operand adapts to a Float operand iff its
    # value is exactly representable as a double — `~x == 0`, `~x == 0.5`,
    # `case ~x when 2` hit; `~x == 0.3` stays false; variables never adapt,
    # and neither does an int beyond the machine integers.
    def numeric_lit_node?(n)
      n.is_a?(Tungsten::AST::Int) || n.is_a?(Tungsten::AST::Decimal)
    end

    LITERAL_ADAPT_LIMIT = 9_200_000_000_000_000_000

    def exactly_double?(v)
      return false unless v.is_a?(Integer) || v.is_a?(BigDecimal)
      return false if v.is_a?(Integer) && v.abs >= LITERAL_ADAPT_LIMIT

      f = v.to_f
      f.finite? && f.to_r == v.to_r
    end

    def adaptive_eq(literal_adjacent, l, r)
      if literal_adjacent
        return l == r.to_f if l.is_a?(Float) && exactly_double?(r)
        return r == l.to_f if r.is_a?(Float) && exactly_double?(l)
      end
      tungsten_eq(l, r)
    end

    # `a ≈ b` — approximate equality: |a-b| <= 1e-12 · max(1, |a|, |b|),
    # matching the native runtime's w_approx_eq. Every numeric coerces
    # through the same double path (so ~2.0 ≈ 2 is true where == is not);
    # quantities compare in SI after a dimension check; non-numeric pairs
    # fall back to exact equality.
    def tungsten_approx_eq(left, right)
      if left.is_a?(Quantity) && right.is_a?(Quantity)
        return false unless left.unit.compatible?(right.unit)
        a = left.to_si.to_f
        b = right.to_si.to_f
      elsif left.is_a?(Numeric) && right.is_a?(Numeric)
        a = left.to_f
        b = right.to_f
      else
        return tungsten_eq(left, right)
      end
      return true if a == b
      (a - b).abs <= 1e-12 * [1.0, a.abs, b.abs].max
    end

    # Native integer `/` and `%` truncate toward zero (C remainder, sign of
    # the dividend). Ruby's `/` and `%` on Integer are floor-div. `**` of a
    # negative exponent is a Float on the native engines, not a Rational.
    def tungsten_div(left, right)
      return left / right if left.is_a?(::Integer) && right.is_a?(::Integer) && left >= 0 && right.positive?

      if integer_value?(left) && integer_value?(right)
        a = left.to_i
        b = right.to_i
        q = a / b
        q += 1 if a.negative? != b.negative? && !a.modulo(b).zero?
        q
      elsif left.is_a?(::Array)
        each_element(left, :/, right)
      elsif left.is_a?(::Range)
        range_steps(left, right)
      else
        left / right
      end
    end

    def tungsten_mod(left, right)
      return left % right if left.is_a?(::Integer) && right.is_a?(::Integer) && left >= 0 && right.positive?

      if integer_value?(left) && integer_value?(right)
        a = left.to_i
        b = right.to_i
        a - (tungsten_div(a, b) * b)
      else
        raise ::TypeError if left.is_a?(::Range) # Range#% is a stepper of Ruby

        left % right
      end
    end

    # A power with a Decimal is a Float, as is a negative power of an integer.
    def tungsten_pow(left, right)
      return left**right unless left.is_a?(Numeric) && right.is_a?(Numeric)

      if left.is_a?(BigDecimal) || right.is_a?(BigDecimal)
        power = left.to_f**right.to_f
        power.is_a?(Complex) ? Float::NAN : power
      elsif integer_value?(left) && integer_value?(right) && right.negative?
        left.to_f**right
      else
        left**right
      end
    end

    def integer_value?(value)
      value.is_a?(Integer)
    end

    def percent_value?(value)
      return true if value.is_a?(Tungsten::Percentage)
      value.is_a?(Tungsten::Quantity) && value.unit_name == "%"
    rescue
      false
    end

    def percent_fraction(pct)
      if pct.is_a?(Tungsten::Percentage)
        return pct.value / BigDecimal("100")
      end
      pct.value / BigDecimal("100")
    end

    def apply_percent_ruby(base, pct, mode)
      frac = percent_fraction(pct)
      factor = mode == 0 ? frac : (mode > 0 ? (1 + frac) : (1 - frac))
      if base.is_a?(Tungsten::Quantity) || base.is_a?(Tungsten::Currency)
        return base * factor
      end
      runtime_error("cannot apply percent to non-numeric") unless base.is_a?(Numeric)

      prod = base * factor
      prod = prod.to_i if prod.is_a?(Numeric) && prod == prod.to_i
      prod
    end

    WOBJECT_BINARY_OP_NAMES = {
      :+ => "+", :- => "-", :* => "*", :/ => "/", :** => "**", :% => "%", :⊙ => "⊙", :⊗ => "⊗",
      :| => "|", :& => "&", :^ => "^", :== => "==", :!= => "==",
      :<=> => "<=>", :< => "<", :<= => "<=", :> => ">", :>= => ">=", :<< => "<<", :>> => ">>"
    }.freeze

    def visit_binary_op(node)
      op = node.operator
      @profile_binary_ops[op] += 1 if @profile_enabled
      if op == :/ && node.right.is_a?(AST::Int) && node.left.is_a?(AST::Var) && (func = named_function(node.left))
        return function_as_lambda(node, func)
      end

      left = node.left.eval_in(self)

      if op == :|
        if left.is_a?(Quantity)
          return convert_quantity_pipe(left, node.right)
        end
        if left.is_a?(Numeric) && !node.right.is_a?(AST::Int) && !unit_pipe_rhs_shadowed?(node.right)
          load_quantity_support
          rhs = node.right
          fmt = nil
          unit_str = nil
          if rhs.is_a?(AST::Call) && rhs.obj.nil? && rhs.args.size == 1 && rhs.args[0].is_a?(AST::Int)
            fmt = rhs.args[0].value
            unit_str = rhs.name
          else
            unit_str = begin
              ast_to_unit_string(rhs)
            rescue Tungsten::Error
              nil
            end
          end
          unit = unit_str ? (Tungsten::Units.parse(unit_str) rescue nil) : nil
          if unit
            qty = Tungsten::Quantity.new(left, unit)
            qty.display_format = fmt if fmt
            return qty
          end
        end
      elsif op == :"»"
        runtime_error("» requires a Quantity on the left", node: node) unless left.is_a?(Quantity)
        return convert_quantity_pipe(left, node.right)
      end

      right = node.right.eval_in(self)
      evaluated = true

      left = core_reading(left) if left.is_a?(Tungsten::Measurement)
      right = core_reading(right) if right.is_a?(Tungsten::Measurement)

      # Source-defined objects own their arithmetic and set operators as they do
      # in the self-hosted interpreter and native lowering. Ruby cannot apply
      # primitive arithmetic directly to Runtime::WObject.
      if left.is_a?(Runtime::WObject)
        operator_name = WOBJECT_BINARY_OP_NAMES[op]
        if operator_name && (method = object_operator_method(left, operator_name))
          args = [right]
          if (overloads = typed_overload_group(left.w_class, operator_name))
            method = select_typed_overload(overloads, 1, args) || method
          end
          result = call_w_method(left, method, args, call_node: node)
          return op == :!= ? result != true : result
        end
        raise undefined_operator(operator_name, left, node) if SIMPLE_WHILE_ARITH_OPS[op]
      end

      case op
      when :==
        return left == right if left.is_a?(Integer) && right.is_a?(Integer)
        return left.equal?(right) if left.is_a?(::Symbol) || right.is_a?(::Symbol) || left.nil? || right.nil?
        if left.is_a?(Float) || right.is_a?(Float)
          return adaptive_eq(numeric_lit_node?(node.left) || numeric_lit_node?(node.right), left, right)
        end
        tungsten_eq(left, right)
      when :≈   then tungsten_approx_eq(left, right)
      when :<, :<=, :>, :>=
        return left.public_send(op, right) if left.is_a?(Integer) && right.is_a?(Integer)

        compare(left, op, right, node)
      when :!=
        return left != right if left.is_a?(Integer) && right.is_a?(Integer)
        return !left.equal?(right) if left.is_a?(::Symbol) || right.is_a?(::Symbol) || left.nil? || right.nil?
        if left.is_a?(Float) || right.is_a?(Float)
          return !adaptive_eq(numeric_lit_node?(node.left) || numeric_lit_node?(node.right), left, right)
        end
        !tungsten_eq(left, right)
      when :"=~"
        return regex_matches?(left, right) if left.is_a?(Regex)

        unless right.is_a?(Regex) || left.is_a?(::String) || left.is_a?(::Symbol) || left.is_a?(Tungsten::CharValue)
          runtime_error("=~ requires a regex operand", node: node)
        end
        regex_matches?(pattern_argument(right), left)
      when :+
        return left + right if left.is_a?(Integer) && right.is_a?(Integer)
        if percent_value?(right) && !percent_value?(left)
          return apply_percent_ruby(left, right, +1)
        elsif percent_value?(left) && !percent_value?(right)
          return apply_percent_ruby(right, left, +1)
        end
        plus(left, right)
      when :*
        return left * right if left.is_a?(Integer) && right.is_a?(Integer)
        if percent_value?(right) && !percent_value?(left)
          return apply_percent_ruby(left, right, 0)
        elsif percent_value?(left) && !percent_value?(right)
          return apply_percent_ruby(right, left, 0)
        end
        times(left, right)
      when :<<  then shift_left(left, right)
      when :±
        # `5.0 ± 0.1` → Measurement(5.0, 0.1).
        # If either side already carries uncertainty, that's a layered situation
        # (e.g. `(a ± b) ± c`) — treat it as updating the sigma rather than nesting.
        l_val = measurement_operand(left)
        r_val = measurement_operand(right)
        measurement_literal(l_val, r_val.abs)
      when :-
        return left - right if left.is_a?(Integer) && right.is_a?(Integer)
        if percent_value?(right) && !percent_value?(left)
          return apply_percent_ruby(left, right, -1)
        end
        minus(left, right)
      when :/   then tungsten_div(left, right)
      when :%   then tungsten_mod(left, right)
      when :**  then tungsten_pow(left, right)
      when :<=> then left <=> right
      when :>>  then shift_right(left, right)
      when :&, :|, :^ then bitwise(left, op, right)
      when :".+", :".-", :".*", :"./", :".|", :".&", :".^", :".<<", :".>>"
        # Dot-prefix elementwise operators. Mirrors the runtime
        # `w_array_*_elem` kernels — lhs is array, rhs is array (paired)
        # or scalar (broadcast). Returns a fresh array with values
        # computed pair-by-pair.
        op = node.operator
        scalar = case op
                 when :".+"  then ->(a, b) { a + b }
                 when :".-"  then ->(a, b) { a - b }
                 when :".*"  then ->(a, b) { a * b }
                 when :"./"  then ->(a, b) { b == 0 ? 0 : a / b }
                 when :".|"  then ->(a, b) { a.to_i | b.to_i }
                 when :".&"  then ->(a, b) { a.to_i & b.to_i }
                 when :".^"  then ->(a, b) { a.to_i ^ b.to_i }
                 when :".<<" then ->(a, b) { a.to_i << b.to_i }
                 when :".>>" then ->(a, b) { a.to_i >> b.to_i }
                 end
        runtime_error("dot-prefix operator requires array on the left", node: node) unless left.is_a?(::Array)
        if right.is_a?(::Array)
          runtime_error("elementwise op: lhs.size != rhs.size", node: node) unless left.size == right.size
          left.each_with_index.map { |v, i| scalar.call(v, right[i]) }
        else
          left.map { |v| scalar.call(v, right) }
        end
      else runtime_error("unknown operator: #{node.operator}", node: node)
      end
    rescue ::NoMethodError, ::TypeError, ::ZeroDivisionError => e
      raise unless evaluated && !left.is_a?(Runtime::WObject)

      raise operator_error(e, op, left, right, node)
    rescue DimensionError => e
      raise dimension_error(e, op, left, right, node)
    end

    def convert_quantity_pipe(qty, node)
      load_quantity_support
      convert_quantity_pipe(qty, node)
    end

    def unit_pipe_rhs_shadowed?(rhs)
      case rhs
      when AST::StringLiteral, AST::Int
        false
      when AST::Var
        name = rhs.name.to_s
        @env.defined?(name) || @root_env.defined?(name)
      when AST::Call
        return true unless rhs.obj.nil?
        name = rhs.name.to_s
        return true if @env.defined?(name) || @root_env.defined?(name) || @builtins.key?(name)
        rhs.args.any? { |a| unit_pipe_rhs_shadowed?(a) }
      when AST::BinaryOp
        return true unless %i[/ * **].include?(rhs.operator)
        unit_pipe_rhs_shadowed?(rhs.left) || unit_pipe_rhs_shadowed?(rhs.right)
      else
        true
      end
    end

    def visit_global_var(node)
      return @self_stack.last if node.name == "$value"
      if (node.name == "$size" || node.name == "$cap") && @self_stack.last.is_a?(::Array)
        return @self_stack.last.size
      end
      if node.name == "$encoding_id" && @self_stack.last.is_a?(Tungsten::ByteArray)
        return @self_stack.last.encoding_id
      end
      if node.name.to_s.match?(/\A\$\d+\z/)
        return @globals[node.name.to_s]
      end
      @globals[node.name]
    end

    def visit_instance_var(node)
      obj = @self_stack.last
      runtime_error("instance variable '#{node.name}' outside object", node: node) unless obj.is_a?(Runtime::WObject)
      obj.instance_vars[node.name]
    end

    def visit_class_var(node)
      w_class = find_current_class
      runtime_error("class variable '#{node.name}' outside class", node: node) unless w_class
      w_class.class_vars[node.name]
    end

    def visit_self(node)
      @self_stack.last
    end

    def visit_assign(node)
      value = apply_type_hint(node.value.eval_in(self), node.type_hint)
      target = node.name

      if target.is_a?(Tungsten::AST::ArrayLiteral)
        destructure_assign(target, value, node)
      else
        assign_target(target, value, node)
      end

      value
    end

    # Multiple assignment: spread `value` over the targets of `pattern` (an
    # ArrayLiteral). An Array spreads (missing values are nil), anything else
    # is a one-element list; a Splat target takes an Array of what the others
    # leave, and a nested ArrayLiteral destructures again.
    def destructure_assign(pattern, value, node)
      values = value.is_a?(::Array) ? value : [ value ]
      targets = pattern.list
      splat_index = targets.index { |t| t.is_a?(Tungsten::AST::Splat) }
      unless splat_index
        targets.each_with_index { |t, i| bind_multi_assign_target(t, values[i], node) }
        return
      end

      after = targets.size - splat_index - 1
      rest_end = [ values.size - after, splat_index ].max
      targets.each_with_index do |t, i|
        if i < splat_index
          bind_multi_assign_target(t, values[i], node)
        elsif i == splat_index
          bind_multi_assign_target(t.exp, values[splat_index...rest_end] || [], node)
        else
          bind_multi_assign_target(t, values[rest_end + i - splat_index - 1], node)
        end
      end
    end

    # A Call target is a setter template whose last argument reads the
    # hidden local the parser names (Parser::MULTI_ASSIGN_VALUE).
    def bind_multi_assign_target(target, value, node)
      if target.is_a?(Tungsten::AST::ArrayLiteral)
        destructure_assign(target, value, node)
      elsif target.is_a?(Tungsten::AST::Call)
        @env.set(Tungsten::Parser::MULTI_ASSIGN_VALUE, value)
        target.eval_in(self)
      else
        assign_target(target, value, node)
      end
    end

    def fold_hint_text?(text)
      s = text.to_s.strip
      s == "fold" || s.start_with?("fold ")
    end

    def fold_hint_rest_type(text)
      s = text.to_s.strip
      return nil if s == "fold"
      return nil unless s.start_with?("fold ")
      rest = s[5..].strip
      rest.empty? ? nil : rest
    end

    def visit_type_hint(node)
      hint = node.hint
      inner = node.value
      value = if fold_hint_text?(hint) && inner.is_a?(AST::Def) && inner.name.nil?
                inner.body.eval_in(self)
              else
                inner.eval_in(self)
              end
      if fold_hint_text?(hint)
        rest = fold_hint_rest_type(hint)
        return rest ? apply_type_hint(value, rest) : value
      end
      apply_type_hint(value, hint)
    end

    def apply_type_hint(value, hint)
      return value unless hint

      text = hint.to_s
      if value.is_a?(::Array) && text.match?(/\A(?:f32|f64)\[[^\]]*\]\z/)
        return value.map { |element| element.is_a?(Numeric) ? element.to_f : element }
      end
      return value.to_f if %w[f32 f64].include?(text) && value.is_a?(Numeric)
      # A machine-int hint converts a Float's value, truncating toward zero.
      return Runtime::Floats.to_machine_integer(value, text) if value.is_a?(Float) && MACHINE_INT_HINTS.include?(text)
      # A boolean converts to 1 / 0, as compiled code zero-extends a comparison.
      return value ? 1 : 0 if (value == true || value == false) && MACHINE_INT_HINTS.include?(text)
      # A Decimal or a fraction converts exactly, and is then like any integer.
      value = value.to_i if exact_fraction?(value) && MACHINE_INT_HINTS.include?(text)
      return value unless value.is_a?(Integer)

      case text
      when "u64"
        wrap_unsigned_bits(value, 64)
      when "i64"
        wrap_signed_bits(value, 64)
      when "u128"
        wrap_unsigned_bits(value, 128)
      when "i128"
        wrap_signed_bits(value, 128)
      else
        value
      end
    end

    def exact_fraction?(value)
      value.is_a?(::Rational) || (value.is_a?(BigDecimal) && value.finite?)
    end

    def wrap_unsigned_bits(value, bits)
      modulus = 1 << bits
      wrapped = value % modulus
      wrapped += modulus if wrapped.negative?
      wrapped
    end

    def wrap_signed_bits(value, bits)
      modulus = 1 << bits
      wrapped = wrap_unsigned_bits(value, bits)
      sign_bit = 1 << (bits - 1)
      wrapped >= sign_bit ? wrapped - modulus : wrapped
    end

    def find_current_class
      @self_stack.reverse_each do |obj|
        return obj if obj.is_a?(Runtime::WClass)
        return obj.w_class if obj.is_a?(Runtime::WObject) && obj.respond_to?(:w_class)
      end
      nil
    end

    def assign_target(target, value, node)
      if target.is_a?(Tungsten::AST::InstanceVar)
        name = target.name.to_s
        obj = @self_stack.last
        runtime_error("instance variable '#{name}' outside object", node: node) unless obj.is_a?(Runtime::WObject)
        obj.set_ivar(name, value)
      elsif target.is_a?(Tungsten::AST::ClassVar)
        w_class = find_current_class
        runtime_error("class variable '#{target.name}' outside class", node: node) unless w_class
        w_class.class_vars[target.name.to_s] = value
      elsif target.is_a?(Tungsten::AST::GlobalVar)
        if target.name.to_s == "$encoding_id" && @self_stack.last.is_a?(Tungsten::ByteArray)
          @self_stack.last.encoding_id = value.to_i & 0xFF
        else
          @globals[target.name.to_s] = value
        end
      elsif target.is_a?(Tungsten::AST::Var) && target.cached_layout_shape == @env.layout_shape
        @env.slot_values[target.cached_slot] = value
      elsif target.is_a?(Tungsten::AST::Var) && (ce = target.cached_env) && ce.equal?(@env)
        # Inline cache hit for assignment — same env, same slot
        ce.slot_values[target.cached_slot] = value
      elsif target.is_a?(Tungsten::AST::Var)
        name = target.name.to_s
        @env.set(name, value)
        if (idx = @env.slot_index(name))
          target.cached_env = @env
          target.cached_slot = idx
          target.cached_layout_shape = @env.layout_shape
        end
      else
        @env.set(target.name.to_s, value)
      end
    end

    def compound_value(current, right, node)
      current = core_reading(current) if current.is_a?(Tungsten::Measurement)
      right = core_reading(right) if right.is_a?(Tungsten::Measurement)
      if current.is_a?(Runtime::WObject)
        return object_operator(current, node.operator, right, node)
      end
      runtime_error("unknown compound operator: #{node.operator}", node: node) unless SIMPLE_WHILE_ARITH_OPS[node.operator]

      arithmetic(current, node.operator, right, node)
    rescue DimensionError => e
      raise dimension_error(e, node.operator, current, right, node)
    end

    def visit_assign_op(node)
      target = node.name
      right = node.value.eval_in(self)

      if target.is_a?(Tungsten::AST::Var) && target.cached_layout_shape == @env.layout_shape
        slot = target.cached_slot
        slots = @env.slot_values
        current = slots[slot]
        result = compound_value(current, right, node)
        slots[slot] = result
        return result
      end

      if target.is_a?(Tungsten::AST::Var) && (ce = target.cached_env) && ce.equal?(@env)
        slot = target.cached_slot
        slots = ce.slot_values
        current = slots[slot]
        result = compound_value(current, right, node)
        slots[slot] = result
        return result
      end

      if target.is_a?(Tungsten::AST::InstanceVar)
        name = target.name.to_s
        obj = @self_stack.last
        runtime_error("instance variable '#{name}' outside object", node: node) unless obj.is_a?(Runtime::WObject)
        current = obj.get_ivar(name)
      elsif target.is_a?(Tungsten::AST::ClassVar)
        name = target.name.to_s
        w_class = find_current_class
        runtime_error("class variable '#{name}' outside class", node: node) unless w_class
        current = w_class.class_vars[name]
      elsif target.is_a?(Tungsten::AST::GlobalVar)
        name = target.name.to_s
        current = @globals[name]
      else
        name = target.name.to_s
        current = if (ce = target.cached_env) && ce.equal?(@env)
                    ce.slot_values[target.cached_slot]
                  else
                    resolved = resolve_cached_local(target, name)
                    if resolved.equal?(Environment::UNDEFINED)
                      runtime_error("Undefined variable '#{name}'", node: node, length: name.length)
                    end
                    resolved
                  end
      end

      result = compound_value(current, right, node)

      if target.is_a?(Tungsten::AST::InstanceVar)
        obj.set_ivar(name, result)
      elsif target.is_a?(Tungsten::AST::ClassVar)
        w_class.class_vars[name] = result
      elsif target.is_a?(Tungsten::AST::GlobalVar)
        @globals[name] = result
      elsif (ce = target.cached_env)
        # AssignOp is read-modify-write: write back to whichever env the
        # read found the slot in (may be an outer captured scope across a
        # barrier). The cache was just refreshed by resolve_cached_local
        # in the read path above.
        ce.slot_values[target.cached_slot] = result
      else
        @env.set(name, result)
      end

      result
    end

    def visit_print(node)
      node.args.each do |arg|
        value = arg.eval_in(self)
        $stdout.puts(w_to_s(value))
      end
      nil
    end

    def visit_write(node)
      node.args.each do |arg|
        value = arg.eval_in(self)
        $stdout.print(w_to_s(value))
      end
      nil
    end

    def warn_deprecated(name, message)
      warning = "warning: #{name} is deprecated. #{message.tr("\r\n", " ")}"
      return if @deprecation_warnings[warning]

      @deprecation_warnings[warning] = true
      warn warning
    end

    def referenced_class(klass)
      warn_deprecated(klass.name, klass.deprecation) if klass.deprecation
      klass
    end

    def register_deprecation(klass, node)
      return unless node.deprecation

      klass.deprecation = node.deprecation
      referenced_class(klass) if @loaded_files.key?(@current_file) && @use_stack.last == @current_file
    end

    def visit_class_def(node)
      # Class re-open: if a class with this name already exists, merge the
      # new methods/accessors/traits into it. First-declaration wins for
      # superclass; last-registered method wins on name collision
      # (handled by define_method's hash-keyed storage).
      existing = @classes[node.name] || autoload_core_for_reopen(node.name)
      if existing
        w_class = existing
        link_builtin_superclass(w_class, node.superclass)
      else
        superclass = if node.superclass
          # An explicit `< Super` wins; any `[role]` alongside it (e.g.
          # `< Node [slab]`) is a compiler annotation the interpreter ignores.
          @classes[node.superclass] || resolve_unique_namespaced_constant(node.superclass) || try_autoload_core(node.superclass)
        elsif node.class_role
          # Legacy form: a bare `[Role]` that resolves to a class names the
          # superclass (e.g. `+ Foo [Global]`). A role that doesn't resolve to
          # a class is a compiler-only annotation (e.g. a standalone `[slab]`)
          # and leaves the class with no superclass.
          role_name = node.class_role
          resolved = begin; @env.get(role_name); rescue; nil; end
          resolved ||= @classes[role_name]
          resolved.is_a?(Runtime::WClass) ? resolved : (resolved && @classes[resolved.to_s])
        end

        w_class = Runtime::WClass.new(node.name, superclass)
        @classes[node.name] = w_class
        await_superclass(w_class, node.superclass) if node.superclass && !superclass
        @orphan_classes.delete(node.name.to_s)&.each { |orphan| link_superclass(orphan, w_class) }
      end
      w_class.defining_env ||= @env
      register_deprecation(w_class, node)
      core = core_source?(@current_file)

      effective_body = expand_on_guards(node.body)

      @self_stack.push(w_class)
      begin
        effective_body.each do |expr|
          case expr
          when Tungsten::AST::Def
            body = register_trailing_accessors(expr, w_class)
            class_method = !expr.receiver.nil?
            w_method = Runtime::WMethod.new(expr.name, expr.args, body, w_class,
                                            splat_index: expr.splat_index, param_types: expr.param_types,
                                            class_method: class_method, block_param: expr.block,
                                            defining_env: @env, core: core)
            w_method.deprecation = expr.deprecation
            if class_method
              w_class.define_class_method(expr.name.to_s, w_method)
            else
              w_class.define_method(expr.name.to_s, w_method)
            end
          when Tungsten::AST::Is
            trait = @modules[expr.trait_name]
            if trait.nil?
              try_autoload_core(expr.trait_name.to_s)
              trait = @modules[expr.trait_name]
            end
            runtime_error("unknown trait '#{expr.trait_name}'", node: expr) unless trait
            w_class.include_trait(trait)
          when Tungsten::AST::Call
            if accessor_declaration?(expr)
              define_accessor(w_class, expr)
            elsif !runtime_declaration?(expr)
              evaluate(expr)
            end
          when Tungsten::AST::Assign
            # A class-body constant (`ROWS = [...]`) also lives on the class
            # so its methods can read it regardless of who called them.
            value = evaluate(expr)
            target = expr.name
            if target.is_a?(Tungsten::AST::Var) && target.constant?
              cname = target.name.to_s
              w_class.constants[cname] = value
              (@class_constant_names ||= {})[cname] = true
            end
          else
            evaluate(expr)
          end
        end
      ensure
        @self_stack.pop
      end

      w_class
    end

    # Whether `file` belongs to the standard library, core/ of the toolchain.
    def core_source?(file)
      return false unless file

      (@core_sources ||= {}).fetch(file) do
        path = File.expand_path(file)
        root = find_core_root(File.dirname(path))
        @core_sources[file] = !root.nil? && path.start_with?(File.join(root, "core", ""))
      end
    end

    # The engine makes the classes of built-in values itself, without parents.
    # `+ Int < Integer` in core/ is where Int gets its place among the numbers.
    def link_builtin_superclass(w_class, superclass_name)
      return unless superclass_name && w_class.superclass.nil? && w_class.defining_env.nil?

      parent = @classes[superclass_name]
      if parent.nil? || parent.defining_env.nil?
        parent = try_autoload_core(superclass_name) || @classes[superclass_name]
      end
      return if parent.nil? || parent.equal?(w_class)

      w_class.superclass = parent
      Runtime::WClass.hierarchy_epoch += 1
    end

    # `-> new(@x, @y) ro` — a bare ro/rw body statement on a method with
    # @-bound params generates accessors for those params (readers for ro,
    # readers + writers for rw); the marker itself is stripped from the
    # body. Mirrors the compiled tree-walker's register_trailing_accessors.
    # Returns the (possibly rewritten) method body.
    def register_trailing_accessors(node, w_class)
      body = node.body
      ivar_args = node.args ? node.args.select { |a| a.is_a?(AST::Arg) && a.ivar } : []
      return body if ivar_args.empty? || body.nil?

      statements = body.is_a?(AST::List) ? body.list : [body]
      marker = nil
      kept = []
      statements.each do |st|
        if marker.nil? && accessor_marker?(st)
          marker = st.name.to_s
        else
          kept << st
        end
      end
      return body unless marker

      writable = marker == "rw"
      ivar_args.each do |arg|
        field = arg.name.to_s
        ivar = "@#{field}"

        unless w_class.methods.key?(field)
          getter = Runtime::WMethod.new(field, nil, AST::InstanceVar.new(ivar), w_class)
          w_class.define_method(field, getter)
        end

        next unless writable

        setter_name = "#{field}="
        next if w_class.methods.key?(setter_name)

        setter_body = AST::Assign.new(AST::InstanceVar.new(ivar), AST::Var.new("value"))
        setter = Runtime::WMethod.new(setter_name, [AST::Arg.new("value")], setter_body, w_class)
        w_class.define_method(setter_name, setter)
      end

      AST::List.from(kept)
    end

    # A bare `ro` / `rw` statement: a Var read or a receiverless,
    # argument-less Call by that name.
    def accessor_marker?(st)
      case st
      when AST::Var
        %w[ro rw].include?(st.name.to_s)
      when AST::Call
        st.obj.nil? && %w[ro rw].include?(st.name.to_s) && (st.args.nil? || st.args.empty?)
      else
        false
      end
    end

    # A standalone class- or trait-body `ro :name` / `rw :name, :other`.
    def accessor_declaration?(expr)
      expr.is_a?(Tungsten::AST::Call) && expr.obj.nil? && %w[ro rw].include?(expr.name.to_s) &&
        expr.args&.first.is_a?(Tungsten::AST::Symbol)
    end

    # `runtime :[], :[]=` lists methods the runtime implements itself.
    def runtime_declaration?(expr)
      expr.obj.nil? && expr.name.to_s == "runtime" && expr.args&.first.is_a?(Tungsten::AST::Symbol)
    end

    def define_accessor(w_class, expr)
      writable = expr.name.to_s == "rw"

      expr.args.each do |arg|
        field = arg.is_a?(Tungsten::AST::Symbol) ? arg.value.to_s.delete_prefix(":") : arg.to_s
        ivar = "@#{field}"

        # Getter: -> field; @field
        getter_body = if expr.default
          AST::List.new([
            AST::If.new(
              AST::BinaryOp.new(AST::InstanceVar.new(ivar), :==, AST::Nil.new),
              AST::Assign.new(AST::InstanceVar.new(ivar), expr.default),
              nil
            ),
            AST::InstanceVar.new(ivar)
          ])
        else
          AST::InstanceVar.new(ivar)
        end
        getter = Runtime::WMethod.new(field, nil, getter_body, w_class)
        w_class.define_method(field, getter)

        next unless writable

        # Setter: -> field=(value); @field = value
        setter_arg = AST::Arg.new("value")
        setter_body = AST::Assign.new(AST::InstanceVar.new(ivar), AST::Var.new("value"))
        setter = Runtime::WMethod.new("#{field}=", [setter_arg], setter_body, w_class)
        w_class.define_method("#{field}=", setter)
      end
    end

    def visit_def(node)
      if node.name.nil? || !@env.equal?(@root_env)
        cached_param_slot_names(node, node.args || EMPTY_ARGS) unless node.slot_names_template
        cached_simple_method_plan(node) unless node.simple_method_plan
        node.has_return = Interpreter.body_has_return?(node.body) if node.has_return.nil?
        node.exit_flags = Interpreter.exit_flags(node.body) if node.name.nil? && node.exit_flags == -1
        slot_names = lambda_slot_names(node) if node.name.nil?
        node = node.dup
        node.slot_names_template = slot_names if slot_names
      end
      node.closure_env = @env
      node.closure_self = @self_stack.last
      # Anonymous arrows use Def syntax but share the lexical yield
      # binding of a trailing Block, even after the method returns.
      node.closure_block = @current_block if node.name.nil?
      @env.set(node.name.to_s, node) if node.name
      node
    end

    # A lambda writes the variables of the scope around it. Its own are its
    # parameters and the names that this scope does not have yet.
    def lambda_slot_names(node)
      names = node.slot_names_template
      count = (node.args || EMPTY_ARGS).size
      captured = names.keys.drop(count).select { |name| @env.assigned?(name) }
      return names if captured.empty?

      # The same template for the same names: inline caches go by its identity.
      (node.captured_slot_names ||= {})[captured] ||= (names.keys - captured).each_with_index.to_h.freeze
    end

    # The function that a bare name stands for: not a variable, not even one
    # that holds a lambda.
    def named_function(var)
      value = resolve_cached_local(var, var.name)
      value if value.is_a?(AST::Def) && value.name.to_s == var.name
    end

    # `add/2`: the function `add` as a lambda of two arguments.
    def function_as_lambda(node, func)
      arity = node.right.value
      params = func.args || EMPTY_ARGS
      required = params.each_with_index.count { |param, i| param.default.nil? && i != func.splat_index }
      check_arity!("#{func.name}/#{arity}", arity, required) if arity < required
      check_arity!("#{func.name}/#{arity}", arity, params.size) if arity > params.size && func.splat_index.nil?

      names = Array.new(arity) { |i| "__mr#{i + 1}" }
      call = AST::Call.new(nil, func.name, names.map { |name| AST::Var.new(name) }).copy_location_from(node)
      visit_def(AST::Def.new(nil, names.map { |name| AST::Arg.new(name) }, call))
    end

    def bind_closure_block(block, receiver = @self_stack.last)
      return nil unless block

      cached_param_slot_names(block, block.args || EMPTY_ARGS) unless block.slot_names_template
      cached_simple_block_plan(block) unless block.simple_block_plan
      block.exit_flags = Interpreter.exit_flags(block.body) if block.exit_flags == -1
      bound = block.dup
      if block.exit_flags >= BREAKS && @block_call
        bound.owner_call = @block_call
        @block_call.receiver = receiver
      end
      bound.closure_env = @env
      bound.closure_self = @self_stack.last
      bound.closure_block = @current_block
      bound
    end

    def visit_fn(node)
      node.closure_env = @env
      node.closure_self = @self_stack.last

      # Build name_map: self-name → "SELF", arg names → positional, known fn's → SHA
      name_map = {}
      name_map[node.name] = "SELF" if node.name
      node.args&.each_with_index { |arg, i| name_map[arg.name] = "arg_#{i}" }
      @fn_shas&.each { |fn_name, sha| name_map[fn_name] = "function_#{sha}" }

      sha = node.ast_sha(name_map)

      # Track SHA for downstream fn's
      @fn_shas ||= {}
      @fn_shas[node.name] = sha if node.name

      # Load persistent cache (silent degrade on any error)
      cache_path = File.join(Dir.home, ".tungsten", "cache", "#{sha}.memo")
      memo = begin
        if File.exist?(cache_path)
          payload = Tungsten::Runtime::CacheIntegrity.unwrap(File.binread(cache_path))
          payload ? Marshal.load(payload) : {}
        else
          {}
        end
      rescue
        {}
      end
      memo = {} unless memo.is_a?(Hash)

      node.memo_cache = memo
      node.cache_path = cache_path
      @env.set(node.name.to_s, node) if node.name
      node
    end

    def eval_sigma(node)
      runtime_error("Σ needs bounds: Σ(2x² + x, 1..10) or (1..10)/Σ(2x² + x)", node: node) unless node.args && node.args.size == 2
      f = node.args[0]
      r = evaluate(node.args[1])
      lo, hi = sigma_range_bounds(r, node)
      f = bind_closure_block(f) if f.is_a?(AST::Block)
      terms = sigma_poly_extract(f)
      return sigma_terms_sum(terms, lo, hi) if terms
      acc = 0
      x = lo
      while x <= hi
        acc += invoke_block(f, [x])
        x += 1
      end
      acc
    end

    def sigma_range_bounds(r, node)
      runtime_error("Σ(f, range): the second argument must be a range, e.g. Σ(2x² + x, 1..10)", node: node) unless r.is_a?(Range)
      lo = r.begin
      hi = r.end
      hi -= 1 if r.exclude_end?
      [lo, hi]
    end

    def sigma_poly_extract(f)
      return nil unless f.is_a?(AST::Block)
      params = f.args
      return nil unless params && params.size == 1
      body = f.body
      stmts = body.is_a?(AST::List) ? body.list : Array(body)
      return nil unless stmts.size == 1
      vn = params[0].is_a?(AST::Arg) ? params[0].name.to_s : params[0].to_s
      terms = []
      sigma_poly_terms(stmts[0], vn, 1, terms) ? terms : nil
    end

    def sigma_terms_sum(terms, lo, hi)
      acc = 0
      terms.each do |coeff, power|
        acc += coeff * sigma_range_pow_sum(lo, hi, power)
      end
      acc
    end

    def sigma_range_pow_sum(lo, hi, power)
      return 0 if hi < lo
      total = 0
      if lo <= -1
        b = hi < -1 ? hi : -1
        s = sigma_faulhaber(-lo, power) - sigma_faulhaber(-b - 1, power)
        total += power.even? ? s : -s
      end
      total += 1 if power == 0 && lo <= 0 && hi >= 0
      if hi >= 1
        a = lo > 1 ? lo : 1
        total += sigma_faulhaber(hi, power) - sigma_faulhaber(a - 1, power)
      end
      total
    end

    def sigma_faulhaber(n, p)
      return 0 if n <= 0
      s = Array.new(p + 1)
      s[0] = n
      (1..p).each do |q|
        mp1 = n + 1
        term = 1
        (0..q).each { term *= mp1 }
        term -= 1
        (0...q).each { |j| term -= sigma_binom(q + 1, j) * s[j] }
        s[q] = term / (q + 1)
      end
      s[p]
    end

    def sigma_binom(n, k)
      return 0 if k < 0 || k > n
      k = n - k if k > n - k
      r = 1
      k.times { |i| r = r * (n - i) / (i + 1) }
      r
    end

    def sigma_poly_terms(node, vn, sign, terms)
      case node
      when AST::Int
        terms << [sign * node.value, 0]
        true
      when AST::Var
        return false unless node.name.to_s == vn
        terms << [sign, 1]
        true
      when AST::UnaryOp
        return false unless node.operator == :-
        sigma_poly_terms(node.right, vn, -sign, terms)
      when AST::Call
        if node.name.to_s == "-" && (node.args.nil? || node.args.empty?) && node.obj
          return sigma_poly_terms(node.obj, vn, -sign, terms)
        end
        false
      when AST::BinaryOp
        op = node.operator
        if op == :+ || op == :PLUS
          sigma_poly_terms(node.left, vn, sign, terms) && sigma_poly_terms(node.right, vn, sign, terms)
        elsif op == :- || op == :MINUS
          sigma_poly_terms(node.left, vn, sign, terms) && sigma_poly_terms(node.right, vn, -sign, terms)
        elsif op == :** || op == :POW
          p = sigma_pow_of(node, vn)
          return false if p < 0
          terms << [sign, p]
          true
        elsif op == :* || op == :STAR
          c = nil
          powed = nil
          if node.left.is_a?(AST::Int)
            c = node.left.value
            powed = node.right
          elsif node.right.is_a?(AST::Int)
            c = node.right.value
            powed = node.left
          else
            return false
          end
          p = sigma_pow_of(powed, vn)
          return false if p < 0
          terms << [sign * c, p]
          true
        else
          false
        end
      else
        false
      end
    end

    def sigma_pow_of(node, vn)
      return 1 if node.is_a?(AST::Var) && node.name.to_s == vn
      if node.is_a?(AST::BinaryOp) && (node.operator == :** || node.operator == :POW) &&
         node.left.is_a?(AST::Var) && node.left.name.to_s == vn && node.right.is_a?(AST::Int)
        return node.right.value
      end
      -1
    end

    # The call of a block with `break`: where it goes, and what `each` gives then.
    BlockCall = Struct.new(:receiver)

    # A `break` in a block ends the call that the block belongs to, however deep
    # below it the block runs. The call gives nil, and `each` its receiver.
    def visit_block_call(node)
      return visit_call(node) unless Interpreter.body_has_break?(node.block.body)

      outer = @block_call
      @block_call = ended = BlockCall.new
      begin
        catch(ended) { return visit_call(node) }
      ensure
        @block_call = outer
      end
      ended.receiver if node.name == "each" && no_call_args?(node.args) && !ended.receiver.is_a?(::Range)
    end

    def visit_call(node)
      if node.obj
        # Match the Tungsten tree walker. Code generation directives do
        # not resolve a receiver or evaluate arguments at run time.
        if node.obj.is_a?(AST::Var) && node.obj.name == "Tungsten" &&
           %w[noinline! inline! alwaysinline! cold! export!].include?(node.name)
          return nil
        end

        recv = node.obj.eval_in(self)
        return nil if recv.nil? && node.safe

        return interpreted_value_bits(recv) if node.name == "$value"

        if recv.is_a?(Tungsten::Measurement)
          try_autoload_core("Measurement") if node.name == "correlate"
          recv = core_reading(recv)
        end
        block = node.block

        if !@profile_enabled && !block && recv.is_a?(Runtime::WObject) &&
           node.name != "-" && node.name != "+" && (!node.args || node.args.empty?)
          owner = recv.w_class
          method = resolve_w_method(node, owner, node.name)
          if method
            if (method.params || EMPTY_ARGS).empty? && (plan = cached_simple_w_method_plan(method))
              result = execute_simple_w_method_plan(recv, plan)
              return result unless result.equal?(SIMPLE_W_METHOD_UNSUPPORTED)
            end
          end
        end

        if @profile_enabled
          profile_visit_call(
            if recv.is_a?(Runtime::WObject)
              "#{recv.w_class.name}##{node.name}"
            elsif recv.is_a?(Runtime::WClass)
              "#{recv.name}.#{node.name}"
            else
              "#{tungsten_class_name(recv)}##{node.name}"
            end
          )
        end
        block = bind_closure_block(block, recv) if block

        if recv.is_a?(Quantity) && node.name == "of"
          substance = node.args[0].eval_in(self).to_s
          substance = "burned #{substance}" if recv.instance_variable_get(:@burned)
          return substance_mass(recv, substance)
        end

        cname = node.name
        if (cname == "-" || cname == "+") && recv.is_a?(Runtime::WObject)
          unary = recv.w_class.lookup_method("#{cname}@", argc: 0)
          return call_w_method(recv, unary, [], call_node: node) if unary
        end
        if cname == "-"
          return negate(recv, node)
        elsif cname == "+"
          return +recv
        end

        # nil? is a universal identity predicate, including nil and class values.
        if node.name == "nil?" && !block && small_arg_length_without_splat(node.args) == 0
          return recv.nil?
        end

        # Tungsten `is_a?(Int)` passes the Int WClass, which is not a Ruby
        # Class/Module. Integer#is_a? then raises TypeError ("class or module
        # required") and core methods such as Date.ordinal never reach their
        # Ruby fallback. Answer the check with Tungsten type names instead.
        if node.name == "is_a?" && !block && small_arg_length_without_splat(node.args) == 1
          target = node.args[0]
          # Every value is an Object. This parser cannot read core/object.w.
          return true if target.is_a?(Tungsten::AST::Var) && target.name == "Object" && !@classes.key?("Object")

          return tungsten_is_a?(recv, target.eval_in(self))
        end

        if node.name == "respond_to?" && recv.is_a?(Runtime::WClass) && !block &&
           small_arg_length_without_splat(node.args) == 1
          return value_responds?(recv, node.args[0].eval_in(self).to_s)
        end

        # Anonymous arrows are represented as nameless Def nodes by the Ruby
        # reference parser. They retain their defining environment and expose
        # the same call surface as compiled Block values.
        if node.name == "call"
          return call_method(recv, node.args, block) if recv.is_a?(Tungsten::AST::Def)
          return invoke_block_from_nodes(recv, node.args) if recv.is_a?(Tungsten::AST::Block)
        end

        if recv.is_a?(Runtime::WObject)
          owner = recv.w_class
          if (overloads = typed_overload_group(owner, node.name))
            return dispatch_typed_overload(recv, owner, overloads, node, block)
          end

          method = resolve_w_method(node, owner, node.name)
          if method
            # Implicit construction from the receiver's class: a one-param
            # method called with N>1 args wraps them in receiver.class.new(...)
            # when that constructor takes N args —
            # p.distance(2, 3, 4) ≡ p.distance(Point.new(2, 3, 4)).
            if node.args && node.args.size > 1 &&
               (method.params || EMPTY_ARGS).size == 1 && method.splat_index.nil?
              constructor = owner.lookup_method("new", argc: node.args.size)
              if constructor && (constructor.params || EMPTY_ARGS).size == node.args.size
                instance = instantiate_from_nodes(owner, node.args)
                return call_w_method(recv, method, [instance], block, call_node: node)
              end
            end
            call_w_method_from_nodes(recv, method, node.args, block, call_node: node)
          elsif (method_builtin = @method_builtins[node.name]) && Runtime::Builtins.applies?(recv, node.name)
            args = evaluate_args(node.args)
            invoke_method_builtin(method_builtin, recv, args, block)
          else
            result = call_builtin_from_nodes(recv, node.name, node.args)
            if result.equal?(NO_DIRECT_CALL)
              args = evaluate_args(node.args)
              result = call_builtin(recv, node.name, args)
            end
            if result.nil? && !BUILTIN_METHODS.include?(node.name)
              undefined_method(recv, node)
            end
            result
          end
        elsif recv.is_a?(Runtime::WClass)
          if recv.name == "Tungsten" && %w[PROTECT_THE_CORE! STOP_THE_PRESS! LOCK_THE_DOORS!].include?(node.name.to_s)
            return nil
          elsif recv.name == "Tungsten" && node.name == "root" && no_call_args?(node.args)
            root_builtin = @builtins["__project_root"]
            Tungsten::PathValue.new(root_builtin ? root_builtin.call(nil, EMPTY_ARGS, nil) : Dir.pwd)
          elsif (class_method = recv.lookup_class_method(node.name.to_s, argc: (node.args || EMPTY_ARGS).size))
            # `-> .parse` / `-> .new` live on the class, distinct from
            # instance constructors (`-> new(@x)`). Date.new is the former
            # and returns a packed scalar via ccall.
            begin
              call_w_method_from_nodes(recv, class_method, node.args, block, call_node: node)
            rescue Tungsten::Error
              # A block may already have run and raised. Retrying without
              # it swallows the error and repeats side effects like File.open.
              raise if block

              ruby_class = ruby_constant_for_w_class(recv.name)
              if !hidden_ruby_object_method?(node.name) && ruby_class&.respond_to?(node.name)
                args = evaluate_args(node.args)
                return ruby_class.send(node.name, *args)
              end
              raise
            end
          elsif node.name == "new"
            if recv.name == "Array"
              construct_array(evaluate_args(node.args), block, node)
            elsif recv.name == "SmallArray"
              construct_small_array(evaluate_args(node.args), block, node)
            elsif recv.name == "Atomic"
              args = evaluate_args(node.args)
              runtime_error("Atomic.new expects one argument", node: node) unless args.size == 1
              Tungsten::Atomic.new(args[0])
            elsif recv.name == "ByteArray"
              args = evaluate_args(node.args)
              case args[0]
              when ::Array then Tungsten::ByteArray.new(args[0])
              when Tungsten::ByteArray then Tungsten::ByteArray.new(args[0].bytes)
              when ::Integer then Tungsten::ByteArray.new([0] * args[0])
              else Tungsten::ByteArray.new
              end
            elsif recv.name == "Regex"
              Regex.new(*evaluate_args(node.args).first(2))
            else
              instantiate_from_nodes(recv, node.args, block)
            end
          elsif node.name == "methods"
            (recv.methods.keys + @method_builtins.keys + BUILTIN_METHODS).uniq.sort.map(&:to_sym)
          elsif node.name == "class"
            class_class_singleton
          elsif node.name == "class_name"
            "Class"
          elsif node.name == "name"
            recv.name
          elsif recv.name == "Math" && %w[sin cos tan].include?(node.name) && node.args&.size == 1 && @builtins[node.name]
            # The trig builtins are π-quantity-aware (to_radians + exact
            # symbolic matching), so Math.sin(2π) routes through them rather
            # than raw ::Math, which rejects Quantities.
            @builtins[node.name].call(nil, [evaluate(node.args[0])], nil)
          elsif recv.name == "Math" && %w[abs floor ceil expm1 log1p asin acos atan cbrt].include?(node.name) && node.args&.size == 1
            # Keep the Ruby tree-walker on the same native math paths as the
            # primary interpreter/compiler. Math.abs, floor and ceil return
            # floats even when the input is an integer.
            number = evaluate(node.args[0]).to_f
            begin
              case node.name
              when "abs" then number.abs
              when "floor" then number.floor.to_f
              when "ceil" then number.ceil.to_f
              when "expm1" then Math.expm1(number)
              when "log1p" then Math.log1p(number)
              when "asin" then Math.asin(number)
              when "acos" then Math.acos(number)
              when "atan" then Math.atan(number)
              else Math.cbrt(number)
              end
            rescue Math::DomainError
              Float::NAN
            end
          elsif recv.name == "Math" && node.name == "pow" && node.args&.size == 2
            base = evaluate(node.args[0]).to_f
            exponent = evaluate(node.args[1]).to_f
            power = base**exponent
            power.is_a?(Complex) ? Float::NAN : power
          elsif recv.name == "Math" && %w[atan2 hypot].include?(node.name) && node.args&.size == 2
            left = evaluate(node.args[0]).to_f
            right = evaluate(node.args[1]).to_f
            node.name == "atan2" ? Math.atan2(left, right) : Math.hypot(left, right)
          else
            method = resolve_w_method(node, recv, node.name)
            unless method
              try_autoload_core(recv.name)
              method = recv.lookup_class_method(node.name.to_s, argc: (node.args || EMPTY_ARGS).size) || resolve_w_method(node, recv, node.name)
            end
            if method
              begin
                call_w_method_from_nodes(recv, method, node.args, block, call_node: node)
              rescue Tungsten::Error => e
                # ccall methods fail in interpreter — try Ruby class fallback
                raise if block

                ruby_class = ruby_constant_for_w_class(recv.name)
                if !hidden_ruby_object_method?(node.name) && ruby_class&.respond_to?(node.name)
                  args = evaluate_args(node.args)
                  return ruby_class.send(node.name, *args)
                end
                raise
              end
            else
              # ccall-backed core class methods (Math.sqrt, Math.exp, …)
              # have no .w body in the interpreter — try Ruby class fallback
              ruby_class = ruby_constant_for_w_class(recv.name)
              if !hidden_ruby_object_method?(node.name) && ruby_class&.respond_to?(node.name)
                args = evaluate_args(node.args)
                if ruby_class == ::Math
                  # π-quantities evaluate to value·π at the Math boundary;
                  # ::Math itself rejects Quantity arguments.
                  args = args.map { |a| a.is_a?(Tungsten::Quantity) && a.pi_multiple? ? a.to_f : a }
                end
                return ruby_class.send(node.name, *args)
              end
              undefined_method(recv, node)
            end
          end
        else
          if !recv.is_a?(::String) && !(recv.is_a?(Tungsten::CharValue) && recv.respond_to?(node.name)) && (w_class = primitive_runtime_class(recv))
            source_result = call_primitive_source_method(recv, w_class, node, block)
            return source_result unless source_result.equal?(NO_DIRECT_CALL)

            if recv.is_a?(Runtime::PackedNode)
              argc = (node.args || EMPTY_ARGS).length
              if argc == 0 && (mm = w_class.lookup_method("method_missing", argc: 1))
                return call_w_method(recv, mm, [node.name.to_sym], block, call_node: node)
              elsif argc == 1 && node.name.to_s.end_with?("=") &&
                    (mms = w_class.lookup_method("method_missing_set", argc: 2))
                return call_w_method(
                  recv, mms, [node.name.to_s.chomp("=").to_sym, evaluate(node.args[0])], block, call_node: node
                )
              end
            end
          end

          direct_result = call_primitive_method_from_nodes(recv, node.name, node.args, block)
          return direct_result unless direct_result.equal?(NO_DIRECT_CALL)

          if TYPE_INFO_METHODS[node.name]
            tungsten_type_info(recv, node.name)
          elsif (method_builtin = @method_builtins[node.name]) && Runtime::Builtins.applies?(recv, node.name)
            args = evaluate_args(node.args)
            args.each { |arg| text_argument(arg) if block_value?(arg) } if text_method?(recv, node.name)
            invoke_method_builtin(method_builtin, recv, args, block)
          elsif recv.nil?
            undefined_method(recv, node)
          elsif hidden_ruby_object_method?(node.name)
            undefined_method(recv, node)
          else
            unless ruby_method?(recv, node.name)
              if (w_class = primitive_runtime_class(recv))
                try_autoload_core(w_class.name)
                source_result = call_primitive_source_method(recv, primitive_runtime_class(recv), node, block)
                return source_result unless source_result.equal?(NO_DIRECT_CALL)
              end
              undefined_method(recv, node)
            end
            direct_result = call_ruby_method_from_nodes(recv, node.name, node.args, block)
            return direct_result unless direct_result.equal?(NO_DIRECT_CALL)

            args = evaluate_args(node.args)
            if block
              recv.public_send(node.name, *args) { |*bargs| invoke_block(block, bargs) }
            else
              without_enumerator(recv.public_send(node.name, *args))
            end
          end
        end
      else
        name = node.name
        if (special = node.special_bare_call) != 0
          case special
          when 1
            return dispatch_interpreted_ccall(evaluate_args(node.args), node)
          when 2
            return dispatch_slab_alloc_init(evaluate_args(node.args))
          when 3
            val = node.args && !node.args.empty? ? node.args[0].eval_in(self) : nil
            return interpreted_value_bits(val) if node.name == "wvalue_bits"

            return sign_extend(val & W_PAYLOAD_MASK, 48) if val.is_a?(Integer) && val >> 48 == -6

            if val.is_a?(Integer) && val >> 48 == -7 && ((val >> 1) & 7) <= 5
              length = (val >> 1) & 7
              str = [val >> 4].pack("Q<").byteslice(0, length).force_encoding(Encoding::UTF_8)
              return val.odd? ? str.to_sym : str
            end
            if val.is_a?(Integer) &&
               ((val >> 48) & 0xFFFF) == 0xFFFE && ((val >> 45) & 0x7).zero? && (val & 1).zero?
              return Tungsten::Color.new((val >> 36) & 0xFF, (val >> 28) & 0xFF, (val >> 20) & 0xFF, (val >> 12) & 0xFF)
            end
            return val
          when 4
            return eval_sigma(node)
          end
        end

        return node.args[0].eval_in(self) if name == "&" # `&block` as an argument

        if node.constant_name && !method_hides_class?(node, name)
          # Class constructor call: Dog("Rex") → Dog.new("Rex")
          if (w_class = @classes[name])
            profile_visit_call("#{name}.new") if @profile_enabled
            return instantiate_from_nodes(w_class, node.args, node.block && bind_closure_block(node.block))
          end

          # Module method call: Greetable.method
          if (w_module = @modules[name])
            profile_visit_call("module #{name}") if @profile_enabled
            return referenced_class(w_module)
          end
        end

        # `new(...)` in a class method.
        if name == "new" && @self_stack.last.is_a?(Runtime::WClass)
          return instantiate_from_nodes(@self_stack.last, node.args, node.block && bind_closure_block(node.block))
        end

        local_miss_cached = !@profile_enabled &&
                            (miss_shape = node.cached_local_miss_shape) &&
                            miss_shape == @env.lookup_shape

        if local_miss_cached
          self_obj = @self_stack.last
          if self_obj.is_a?(Runtime::WClass)
            if (overloads = typed_overload_group(self_obj, name))
              block = node.block
              block = bind_closure_block(block) if block
              return dispatch_typed_overload(self_obj, self_obj, overloads, node, block)
            end

            method = self_obj.lookup_class_method(name.to_s, argc: (node.args || EMPTY_ARGS).size) ||
                     resolve_w_method(node, self_obj, name)
            if method
              block = node.block
              block = bind_closure_block(block) if block
              return call_w_method_from_nodes(self_obj, method, node.args, block, call_node: node)
            end
          elsif self_obj.is_a?(Runtime::WObject)
            owner = self_obj.w_class
            if (overloads = typed_overload_group(owner, name))
              block = node.block
              block = bind_closure_block(block) if block
              return dispatch_typed_overload(self_obj, owner, overloads, node, block)
            end

            method = resolve_w_method(node, owner, name)
            if method
              block = node.block
              block = bind_closure_block(block) if block
              return call_w_method_from_nodes(self_obj, method, node.args, block, call_node: node)
            end
          end
        end

        func = local_miss_cached ? Environment::UNDEFINED : resolve_cached_local(node, name)

        unless func.equal?(Environment::UNDEFINED)
          if func.is_a?(Tungsten::AST::Def)
            profile_visit_call("local #{name}") if @profile_enabled
            block = node.block
            block = bind_closure_block(block) if block
            return call_method(func, node.args, block)
          end
          # `block(x)` where the method takes `&block`.
          return invoke_block_from_nodes(func, node.args) if func.is_a?(Tungsten::AST::Block)
        end

        # Implicit self dispatch: bare method call inside a class or instance method
        self_obj = @self_stack.last
        if self_obj.is_a?(Runtime::WClass)
          if (overloads = typed_overload_group(self_obj, name))
            profile_visit_call("#{self_obj.name}##{name}") if @profile_enabled
            block = node.block
            block = bind_closure_block(block) if block
            return dispatch_typed_overload(self_obj, self_obj, overloads, node, block)
          end

          method = self_obj.lookup_class_method(name.to_s, argc: (node.args || EMPTY_ARGS).size) ||
                   resolve_w_method(node, self_obj, name)
          if method
            profile_visit_call("#{self_obj.name}##{name}") if @profile_enabled
            if !@profile_enabled && @env.barrier? && !@env.defined_locally_or_in_scope?(name)
              node.cached_local_miss_shape = @env.lookup_shape
            end
            block = node.block
            block = bind_closure_block(block) if block
            return call_w_method_from_nodes(self_obj, method, node.args, block, call_node: node)
          end
        elsif self_obj.is_a?(Runtime::WObject)
          owner = self_obj.w_class
          if (overloads = typed_overload_group(owner, name))
            profile_visit_call("#{owner.name}##{name}") if @profile_enabled
            block = node.block
            block = bind_closure_block(block) if block
            return dispatch_typed_overload(self_obj, owner, overloads, node, block)
          end

          method = resolve_w_method(node, owner, name)
          if method
            profile_visit_call("#{owner.name}##{name}") if @profile_enabled
            if !@profile_enabled && @env.barrier? && !@env.defined_locally_or_in_scope?(name)
              node.cached_local_miss_shape = @env.lookup_shape
            end
            block = node.block
            block = bind_closure_block(block) if block
            return call_w_method_from_nodes(self_obj, method, node.args, block, call_node: node)
          end
        end

        if (builtin = @builtins[name])
          profile_visit_call("builtin #{name}") if @profile_enabled
          block = node.block
          block = bind_closure_block(block) if block
          args = evaluate_args(node.args)
          return invoke_builtin(builtin, nil, args, block)
        end

        return visit_call(node.self_call) if builtin_self_answers?(name)

        # String methods written in Core can call native operations on
        # implicit self, e.g. the two-argument replace in dasherize.
        if self_obj.is_a?(::String) && node.has_parens && !node.block
          result = call_primitive_method_from_nodes(self_obj, name, node.args, nil)
          return result unless result.equal?(NO_DIRECT_CALL)
        end

        # Δ-prefixed identifier: an UNDEFINED `Δx` reads as `x - x'`
        # (x - @1.x) — the prime-notation delta. Mirrors the compiled
        # lowering's lower_var fallback; a real Δx variable or method
        # resolves through the normal paths above and never reaches this.
        if !node.has_parens && name.to_s.start_with?("Δ") && name.to_s.length > 1
          base = name.to_s.delete_prefix("Δ")
          delta = Tungsten::AST::BinaryOp.new(
            Tungsten::AST::Call.new(nil, base),
            :-,
            Tungsten::AST::Call.new(Tungsten::AST::Var.new("__arg1"), base)
          )
          return evaluate(delta)
        end

        if name.to_s.match?(/\A[[:upper:]]/)
          w_class = resolve_unique_namespaced_constant(name) || try_autoload_core(name.to_s)
          if w_class.is_a?(Runtime::WClass)
            return instantiate_from_nodes(w_class, node.args, node.block && bind_closure_block(node.block))
          end

          undefined_name(name, node)
        elsif node.has_parens
          # A variable that holds no block, such as a `&block` that got none.
          missing_block(node) unless func.equal?(Environment::UNDEFINED)
          undefined_method(self_obj, node) if self_obj

          unknown_function(name, node)
        else
          undefined_name(name, node)
        end
      end
    end

    # Runs what a class body says about a built-in value, or answers
    # NO_DIRECT_CALL. Core's source works on the native layout ($size, the bits
    # of $value), so for a method the engine has itself the engine's own one
    # answers; the source fills the gaps. A program's own `+ Array` comes first.
    def call_primitive_source_method(recv, w_class, node, block)
      if (overloads = typed_overload_group(w_class, node.name)) &&
         !(overloads.any?(&:core) && own_method?(recv, node.name))
        return dispatch_typed_overload(recv, w_class, overloads, node, block)
      end

      method = resolve_w_method(node, w_class, node.name)
      if method&.core
        return NO_DIRECT_CALL if own_method?(recv, node.name)

        # Int's source reads a 48-bit payload; a wider integer answers with
        # what Integer and its parents say.
        if method.defining_class.name == "Int" && recv.is_a?(::Integer) && !recv.between?(W_INT48_MIN, W_INT48_MAX)
          method = method.defining_class.superclass&.lookup_method(node.name, argc: (node.args || EMPTY_ARGS).size)
        end
        method = nil if method&.abstract?
      end
      return NO_DIRECT_CALL unless method

      begin
        call_w_method_from_nodes(recv, method, node.args, block, call_node: node)
      rescue Tungsten::Error => e
        raise unless e.message.include?("undefined method 'ccall'") && ruby_method?(recv, node.name)

        recv.public_send(node.name, *evaluate_args(node.args))
      end
    end

    # Whether a bare name is a call on the built-in value whose method is
    # running, as `include?(sub)` is in String#contains?.
    def builtin_self_answers?(name)
      recv = @self_stack.last
      return false if recv.nil? || recv.is_a?(Runtime::WObject) || recv.is_a?(Runtime::WClass)
      return true if own_method?(recv, name)

      w_class = primitive_runtime_class(recv)
      return false unless w_class

      try_autoload_core(w_class.name) unless w_class.lookup_method(name)
      !w_class.lookup_method(name).nil?
    end

    def value_responds?(recv, name)
      return true if UNIVERSAL_METHODS.key?(name)

      case recv
      when Runtime::WObject then !recv.w_class.lookup_method(name).nil?
      when Runtime::WClass then !recv.lookup_class_method(name).nil?
      else own_method?(recv, name) || !primitive_runtime_class(recv)&.lookup_method(name).nil?
      end
    end

    # Whether the engine answers `name` for a built-in value without core's source.
    def own_method?(recv, name)
      return true if TYPE_INFO_METHODS.key?(name) || ruby_method?(recv, name)
      return true if recv.is_a?(::Integer) && INTEGER_ONLY_METHODS.key?(name)

      @method_builtins.key?(name) && Runtime::Builtins.applies?(recv, name)
    end

    # BigDecimal#sign answers a code for the kind of number (2, -2, 3, ...), and
    # Ruby pads a text to a number of characters, not of bytes.
    def ruby_method?(recv, name)
      return false if hidden_ruby_object_method?(name) || (name == "sign" && recv.is_a?(::BigDecimal))
      return false if recv.is_a?(::String) && PADDING_METHODS.key?(name)

      recv.respond_to?(name)
    end

    def call_method(func, arg_nodes, block = nil)
      warn_deprecated(func.name, func.deprecation) if func.deprecation
      if !@profile_enabled && !block
        intrinsic_result = call_function_intrinsic_from_nodes(func, arg_nodes)
        return intrinsic_result unless intrinsic_result.equal?(NO_DIRECT_CALL)
      end

      if !@profile_enabled && func.param_types.nil? && (plan = cached_simple_method_plan(func))
        result = execute_simple_method_plan_from_nodes(plan, arg_nodes)
        return result unless result.equal?(SIMPLE_METHOD_UNSUPPORTED)
      end

      closure_env = func.closure_env || @env
      params = func.args || EMPTY_ARGS
      method_env = new_param_env(closure_env, params, func, barrier: func.name ? true : :lambda)

      if func.param_types.nil? && !func.block &&
         bind_exact_small_args_from_nodes(method_env, params, arg_nodes, func.splat_index, func.memo_cache)
        return execute_callable_body(func, method_env, block)
      end

      args = evaluate_args(arg_nodes)

      # A mutable array (for example a lexer buffer) changes the hash of
      # its argument tuple in place. It can also pull the entire interpreter
      # into Marshal.dump. Only use immutable scalar keys and values.
      memo = func.memo_cache
      memo = nil if memo && !args.all? { |arg| memo_scalar?(arg) }
      if memo && memo.key?(args)
        memo[args] = memo.delete(args) # LRU: move to end on hit
        return memo[args]
      end

      count = args.size
      args, block = bind_block_param(method_env, func.block, params, args, func.splat_index, block) if func.block
      bind_params(method_env, params, args, func.splat_index, func.param_types, func.closure_self)

      if func.splat_index.nil? && args.size > params.size
        raise Tungsten::Error, "too many arguments for '#{func.name}' (#{count} for #{params.size})"
      end

      result = execute_callable_body(func, method_env, block)

      if memo && memo_scalar?(result)
        memo[args] = result

        # LRU eviction: Ruby Hash is insertion-ordered, shift removes oldest
        memo.shift while memo.size > MEMO_MAX_SIZE

        # Persist (silent degrade on any error)
        if (cache_path = func.cache_path)
          begin
            require "fileutils"
            FileUtils.mkdir_p(File.dirname(cache_path))
            payload = Marshal.dump(memo)
            File.binwrite(cache_path, Tungsten::Runtime::CacheIntegrity.wrap(payload))
          rescue
            # Cache write failure is non-fatal — in-memory memo still works
          end
        end
      end

      result
    end

    FUNCTION_INTRINSIC_IDS = {
      "wyhash64_string" => 1,
      "is_keyword?" => 2,
      "is_type_name?" => 3,
      "is_value_type?" => 4,
      "lc_cp" => 5,
      "is_digit?" => 6,
      "is_lower?" => 7,
      "is_upper?" => 8,
      "is_alpha?" => 9,
      "is_ident_start?" => 10,
      "is_ident_char?" => 11,
      "is_name_char?" => 12,
      "is_currency_suffix?" => 13
    }.freeze

    def memo_scalar?(value)
      case value
      when ::Integer, ::Float, ::Symbol, true, false, nil then true
      when ::String then value.frozen?
      else false
      end
    end

    def call_function_intrinsic_from_nodes(func, arg_nodes)
      fid = FUNCTION_INTRINSIC_IDS[func.name]
      return NO_DIRECT_CALL unless fid

      arg = one_call_arg_node(arg_nodes)
      return NO_DIRECT_CALL unless arg

      case fid
      when 1
        text = arg.eval_in(self)
        text.is_a?(::String) ? wyhash64_string_value(text) : NO_DIRECT_CALL
      when 2
        TUNGSTEN_KEYWORDS[arg.eval_in(self)] == true
      when 3
        TUNGSTEN_TYPE_NAME_WORDS[arg.eval_in(self)] == true
      when 4
        LEXER_VALUE_TOKEN_TYPES[arg.eval_in(self)] == true
      when 5
        (arg.eval_in(self) >> 18) & 0x1FFFFF
      when 6
        cp = (arg.eval_in(self) >> 18) & 0x1FFFFF
        cp >= 48 && cp <= 57
      when 7
        cp = (arg.eval_in(self) >> 18) & 0x1FFFFF
        cp >= 97 && cp <= 122
      when 8
        cp = (arg.eval_in(self) >> 18) & 0x1FFFFF
        cp >= 65 && cp <= 90
      when 9
        cp = (arg.eval_in(self) >> 18) & 0x1FFFFF
        (cp >= 97 && cp <= 122) || (cp >= 65 && cp <= 90)
      when 10
        (arg.eval_in(self) & 64) != 0
      when 11
        (arg.eval_in(self) & 32) != 0
      when 12
        lc = arg.eval_in(self)
        cp = (lc >> 18) & 0x1FFFFF
        (lc & 32) != 0 || (cp >= 65 && cp <= 90)
      when 13
        ch = arg.eval_in(self)
        ch == "¢" || ch == "円" || ch == "元"
      else
        NO_DIRECT_CALL
      end
    end

    def cached_simple_method_plan(func)
      plan = func.simple_method_plan
      if plan
        return plan.equal?(SIMPLE_METHOD_UNSUPPORTED) ? nil : plan
      end

      plan = build_simple_method_plan(func) || SIMPLE_METHOD_UNSUPPORTED
      func.simple_method_plan = plan
      plan.equal?(SIMPLE_METHOD_UNSUPPORTED) ? nil : plan
    end

    def build_simple_method_plan(func)
      return nil if func.splat_index || func.memo_cache

      params = func.args || EMPTY_ARGS
      return nil if params.any?(&:default)

      body = func.body.list
      return nil unless body.length == 1

      param_slots = {}
      params.each_with_index { |param, i| param_slots[param.name] = i }
      expression = simple_method_expression(body[0], param_slots)
      return nil unless expression

      [params.length, expression]
    end

    def simple_method_expression(node, param_slots)
      case node
      when AST::Var
        slot = param_slots[node.name]
        return nil unless slot

        [:arg, slot]
      when AST::Int, AST::Float, AST::Decimal
        [:literal, node.value]
      when AST::BinaryOp
        return nil unless SIMPLE_WHILE_ARITH_OPS[node.operator] || SIMPLE_WHILE_COMPARE_OPS[node.operator]

        left = simple_method_expression(node.left, param_slots)
        right = simple_method_expression(node.right, param_slots)
        return nil unless left && right

        [:binary, node.operator, left, right]
      end
    end

    def execute_simple_method_plan_from_nodes(plan, arg_nodes)
      param_count, expression = plan
      arg_count = arg_nodes ? arg_nodes.length : 0
      return SIMPLE_METHOD_UNSUPPORTED unless arg_count == param_count

      case param_count
      when 0
        return simple_method_value3(nil, nil, nil, expression)
      when 1
        arg0 = simple_call_arg_value(arg_nodes[0])
        return SIMPLE_METHOD_UNSUPPORTED unless arg0.is_a?(Numeric)

        return simple_method_value3(arg0, nil, nil, expression)
      when 2
        arg0 = simple_call_arg_value(arg_nodes[0])
        arg1 = simple_call_arg_value(arg_nodes[1])
        return SIMPLE_METHOD_UNSUPPORTED unless arg0.is_a?(Numeric) && arg1.is_a?(Numeric)

        return simple_method_value3(arg0, arg1, nil, expression)
      when 3
        arg0 = simple_call_arg_value(arg_nodes[0])
        arg1 = simple_call_arg_value(arg_nodes[1])
        arg2 = simple_call_arg_value(arg_nodes[2])
        return SIMPLE_METHOD_UNSUPPORTED unless arg0.is_a?(Numeric) && arg1.is_a?(Numeric) && arg2.is_a?(Numeric)

        return simple_method_value3(arg0, arg1, arg2, expression)
      end

      args = Array.new(arg_count)
      i = 0
      while i < arg_count
        value = simple_call_arg_value(arg_nodes[i])
        return SIMPLE_METHOD_UNSUPPORTED unless value.is_a?(Numeric)

        args[i] = value
        i += 1
      end

      simple_method_value(args, expression)
    end

    def simple_call_arg_value(node)
      case node
      when AST::Var
        if (ce = node.cached_env) && ce.equal?(@env)
          ce.get_slot(node.cached_slot)
        elsif (slot = @env.slot_index(node.name))
          node.cached_env = @env
          node.cached_slot = slot
          @env.get_slot(slot)
        else
          SIMPLE_METHOD_UNSUPPORTED
        end
      when AST::Int, AST::Float, AST::Decimal
        node.value
      when AST::BinaryOp
        return SIMPLE_METHOD_UNSUPPORTED unless SIMPLE_WHILE_ARITH_OPS[node.operator]

        left = simple_call_arg_value(node.left)
        right = simple_call_arg_value(node.right)
        return SIMPLE_METHOD_UNSUPPORTED unless left.is_a?(Numeric) && right.is_a?(Numeric)

        arithmetic(left, node.operator, right)
      else
        SIMPLE_METHOD_UNSUPPORTED
      end
    end

    def simple_method_value(args, expr)
      case expr[0]
      when :arg
        args[expr[1]]
      when :literal
        expr[1]
      when :binary
        left = simple_method_value(args, expr[2])
        right = simple_method_value(args, expr[3])
        if SIMPLE_WHILE_ARITH_OPS[expr[1]]
          arithmetic(left, expr[1], right)
        else
          simple_while_compare(left, expr[1], right)
        end
      end
    end

    def simple_method_value3(arg0, arg1, arg2, expr)
      case expr[0]
      when :arg
        case expr[1]
        when 0 then arg0
        when 1 then arg1
        when 2 then arg2
        end
      when :literal
        expr[1]
      when :binary
        left = simple_method_value3(arg0, arg1, arg2, expr[2])
        right = simple_method_value3(arg0, arg1, arg2, expr[3])
        if SIMPLE_WHILE_ARITH_OPS[expr[1]]
          arithmetic(left, expr[1], right)
        else
          simple_while_compare(left, expr[1], right)
        end
      end
    end

    def simple_method_numeric_expression?(expr)
      case expr[0]
      when :arg
        true
      when :literal
        expr[1].is_a?(Numeric)
      when :binary
        SIMPLE_WHILE_ARITH_OPS[expr[1]] &&
          simple_method_numeric_expression?(expr[2]) &&
          simple_method_numeric_expression?(expr[3])
      else
        false
      end
    end

    def visit_yield(node)
      missing_block(node) unless @current_block
      return call_method(@current_block, node.args) if @current_block.is_a?(AST::Def)

      invoke_block_from_nodes(@current_block, node.args)
    end

    def invoke_block(block, args)
      closure_env = block.closure_env || @env
      params = block.args || EMPTY_ARGS
      if params.empty? && args.any?
        free_vars = block.free_var_cache ||= collect_free_vars(block.body, closure_env)
        block_env = new_free_var_env(closure_env, block, free_vars)
        free_vars.each_index do |i|
          break if i >= args.length
          block_env.set_slot(i, args[i])
        end
      else
        # Ruby-style destructuring: a multi-param block receiving a single
        # Array element spreads it across the params (missing -> nil).
        args = args[0] if params.length > 1 && args.length == 1 && args[0].is_a?(::Array)
        block_env = new_param_env(closure_env, params, block)
        params.each_index do |i|
          block_env.set_slot(i, args[i])
        end
      end

      execute_bound_block(block, block_env)
    end

    def invoke_block_from_nodes(block, arg_nodes)
      if !@profile_enabled && (plan = cached_simple_block_plan(block))
        result = execute_simple_block_plan_from_nodes(block, plan, arg_nodes)
        return result unless result.equal?(SIMPLE_BLOCK_UNSUPPORTED)
      end

      closure_env = block.closure_env || @env
      params = block.args || EMPTY_ARGS
      block_env = new_param_env(closure_env, params, block)

      if bind_exact_small_args_from_nodes(block_env, params, arg_nodes, nil, nil)
        return execute_bound_block(block, block_env)
      end

      args = evaluate_args(arg_nodes)
      invoke_block(block, args)
    end

    def cached_simple_block_plan(block)
      plan = block.simple_block_plan
      if plan
        return plan.equal?(SIMPLE_BLOCK_UNSUPPORTED) ? nil : plan
      end

      plan = build_simple_block_plan(block) || SIMPLE_BLOCK_UNSUPPORTED
      block.simple_block_plan = plan
      plan.equal?(SIMPLE_BLOCK_UNSUPPORTED) ? nil : plan
    end

    def build_simple_block_plan(block)
      return nil if Interpreter.body_has_next?(block.body)

      params = block.args || EMPTY_ARGS
      return nil if params.length > 3 || params.any?(&:default)

      param_slots = EMPTY_SLOT_NAMES
      unless params.empty?
        param_slots = {}
        params.each_with_index { |param, i| param_slots[param.name] = i }
      end

      env_names = {}
      nodes = block.body.is_a?(AST::List) ? block.body.list : [block.body]
      return nil if nodes.empty?

      steps = []
      nodes.each do |node|
        step = simple_block_statement(node, param_slots, env_names)
        return nil unless step

        steps << step
      end

      [params.length, steps.length == 1 ? steps[0] : [:sequence, steps], env_names.keys]
    end

    def simple_block_statement(node, param_slots, env_names)
      case node
      when AST::Assign
        return nil unless node.name.is_a?(AST::Var)
        return nil if node.type_hint
        return nil if param_slots.key?(node.name.name)

        expr = simple_block_expression(node.value, param_slots, env_names)
        expr && [:assign_env, node.name.name, expr]
      when AST::AssignOp
        return nil unless node.name.is_a?(AST::Var)
        return nil unless SIMPLE_WHILE_ARITH_OPS[node.operator]
        return nil if param_slots.key?(node.name.name)

        expr = simple_block_expression(node.value, param_slots, env_names)
        expr && [:assign_env_op, node.name.name, node.operator, expr]
      else
        expr = simple_block_expression(node, param_slots, env_names)
        expr && [:value, expr]
      end
    end

    def simple_block_expression(node, param_slots, env_names)
      case node
      when AST::Var
        if (slot = param_slots[node.name])
          [:arg, slot]
        else
          env_names[node.name] = true
          [:env, node.name]
        end
      when AST::Int, AST::Float, AST::Decimal, AST::StringLiteral, AST::Boolean
        [:literal, node.value]
      when AST::Char
        [ :literal, Tungsten::CharValue.new(node.value) ]
      when AST::Nil
        [:literal, nil]
      when AST::BinaryOp
        return nil unless SIMPLE_WHILE_ARITH_OPS[node.operator] || SIMPLE_WHILE_COMPARE_OPS[node.operator]

        left = simple_block_expression(node.left, param_slots, env_names)
        right = simple_block_expression(node.right, param_slots, env_names)
        return nil unless left && right

        [:binary, node.operator, left, right]
      end
    end

    def execute_simple_block_plan_from_nodes(block, plan, arg_nodes)
      param_count, steps, env_names = plan
      arg_count = small_arg_length_without_splat(arg_nodes)
      return SIMPLE_BLOCK_UNSUPPORTED unless arg_count == param_count

      closure_env = block.closure_env || @env
      return SIMPLE_BLOCK_UNSUPPORTED unless simple_block_env_ready?(closure_env, env_names)

      case arg_count
      when 0
        execute_simple_block_plan(closure_env, steps)
      when 1
        execute_simple_block_plan(closure_env, steps, arg_nodes[0].eval_in(self))
      when 2
        execute_simple_block_plan(closure_env, steps, arg_nodes[0].eval_in(self), arg_nodes[1].eval_in(self))
      when 3
        execute_simple_block_plan(
          closure_env, steps, arg_nodes[0].eval_in(self), arg_nodes[1].eval_in(self), arg_nodes[2].eval_in(self)
        )
      else
        SIMPLE_BLOCK_UNSUPPORTED
      end
    end

    def execute_simple_block_plan(env, step, arg0 = nil, arg1 = nil, arg2 = nil)
      case step[0]
      when :value
        simple_block_value(env, step[1], arg0, arg1, arg2)
      when :assign_env
        value = simple_block_value(env, step[2], arg0, arg1, arg2)
        return value if value.equal?(SIMPLE_BLOCK_UNSUPPORTED)

        simple_block_env_assign(env, step[1], value)
      when :assign_env_op
        right = simple_block_value(env, step[3], arg0, arg1, arg2)
        return right if right.equal?(SIMPLE_BLOCK_UNSUPPORTED)

        simple_block_env_assign_op(env, step[1], step[2], right)
      when :sequence
        result = nil
        steps = step[1]
        i = 0
        while i < steps.length
          result = execute_simple_block_plan(env, steps[i], arg0, arg1, arg2)
          return result if result.equal?(SIMPLE_BLOCK_UNSUPPORTED)

          i += 1
        end
        result
      else
        SIMPLE_BLOCK_UNSUPPORTED
      end
    end

    def simple_block_value(env, expr, arg0 = nil, arg1 = nil, arg2 = nil)
      case expr[0]
      when :arg
        case expr[1]
        when 0 then arg0
        when 1 then arg1
        when 2 then arg2
        end
      when :env
        simple_block_env_value(env, expr[1])
      when :literal
        expr[1]
      when :binary
        left = simple_block_value(env, expr[2], arg0, arg1, arg2)
        return left if left.equal?(SIMPLE_BLOCK_UNSUPPORTED)

        right = simple_block_value(env, expr[3], arg0, arg1, arg2)
        return right if right.equal?(SIMPLE_BLOCK_UNSUPPORTED)

        if SIMPLE_WHILE_ARITH_OPS[expr[1]]
          arithmetic(left, expr[1], right)
        else
          simple_while_compare(left, expr[1], right)
        end
      end
    end

    def simple_block_env_ready?(env, names)
      i = 0
      while i < names.length
        return false unless simple_block_env_bound?(env, names[i])

        i += 1
      end
      true
    end

    def simple_block_env_bound?(env, name)
      while env
        return true if env.slot_index(name)

        env = env.parent
      end
      false
    end

    def simple_block_env_value(env, name)
      while env
        if (idx = env.slot_index(name))
          return env.get_slot(idx)
        end

        env = env.parent
      end
      SIMPLE_BLOCK_UNSUPPORTED
    end

    def simple_block_env_assign(env, name, value)
      while env
        if (idx = env.slot_index(name))
          env.set_slot(idx, value)
          return value
        end

        env = env.parent
      end
      SIMPLE_BLOCK_UNSUPPORTED
    end

    def simple_block_env_assign_op(env, name, op, right)
      while env
        if (idx = env.slot_index(name))
          result = arithmetic(env.get_slot(idx), op, right)
          env.set_slot(idx, result)
          return result
        end

        env = env.parent
      end
      SIMPLE_BLOCK_UNSUPPORTED
    end

    def execute_bound_block(block, env)
      old_env = @env
      old_block = @current_block
      @env = env
      @current_block = block.closure_block if block.closure_env
      @self_stack.push(block.closure_self) if block.closure_env
      begin
        flags = block.exit_flags
        flags = block.exit_flags = Interpreter.exit_flags(block.body) if flags == -1
        case flags
        when 0 then block.body.eval_in(self)
        when NEXTS then catch(NEXT_SIGNAL) { block.body.eval_in(self) }
        else execute_breaking_block(block)
        end
      ensure
        @self_stack.pop if block.closure_env
        @current_block = old_block
        @env = old_env
      end
    end

    # `break` ends the call that the block belongs to.
    def execute_breaking_block(block)
      catch(BREAK_SIGNAL) do
        return catch(NEXT_SIGNAL) { block.body.eval_in(self) }
      end
      leave_scope(block.owner_call)
    end

    # `next` and `break` end a lambda, which belongs to no call.
    def execute_lambda_body(func, env)
      body = func.body
      catch(env) do
        catch(NEXT_SIGNAL) do
          catch(BREAK_SIGNAL) { return body.eval_in(self) }
          nil
        end
      end
    end

    def leave_scope(scope, value = nil)
      throw scope, value
    rescue ::UncaughtThrowError
      raise typed_runtime_error("RuntimeError", "cannot return from block after enclosing function has exited")
    end

    # `return` leaves the function or method around it, also from a block or a
    # lambda. Outside of functions it leaves the lambda, or the program.
    def return_scope
      env = @env
      lambda_env = nil
      while env.parent && !env.equal?(@program_env)
        return env if env.barrier?

        lambda_env ||= env if env.lambda?
        env = env.parent
      end
      lambda_env || env
    end

    def collect_free_vars(node, env)
      vars = []
      seen = {}
      walk_free_vars(node, env, vars, seen)
      vars
    end

    def walk_free_vars(node, env, vars, seen)
      return unless node

      case node
      when AST::Var
        name = node.name.to_s
        if name.end_with?("!") && name.size > 1 && !(env.defined?(name) && env.get(name).is_a?(AST::Def))
          name = name.delete_suffix("!")
        end
        unless seen[name] || node.constant? || name.start_with?("@") || env.defined_locally_or_in_scope?(name)
          seen[name] = true
          vars << name
        end
      when AST::Assign
        walk_free_vars(node.value, env, vars, seen)
        seen[node.name.name.to_s] = true if node.name.is_a?(AST::Var)
      when AST::AssignOp
        walk_free_vars(node.value, env, vars, seen)
        walk_free_vars(node.name, env, vars, seen)
      when AST::Block
        # Don't descend into nested blocks
      else
        node.children { |child| walk_free_vars(child, env, vars, seen) }
      end
    end

    def call_w_method(recv, method, args, block = nil, call_node: nil)
      if !@profile_enabled && !block && args.empty? && (method.params || EMPTY_ARGS).empty? &&
         (plan = cached_simple_w_method_plan(method))
        result = execute_simple_w_method_plan(recv, plan)
        return result unless result.equal?(SIMPLE_W_METHOD_UNSUPPORTED)
      end

      params = method.params || EMPTY_ARGS
      parent_env = method.defining_env || method.defining_class&.defining_env || @root_env
      method_env = new_param_env(parent_env, params, method, barrier: true)

      if method.block_param
        args, block = bind_block_param(method_env, method.block_param, params, args, method.splat_index, block)
      end

      bind_params(method_env, params, args, method.splat_index, method.param_types, recv)

      execute_bound_w_method(recv, method, method_env, block, call_node)
    end

    def call_w_method_from_nodes(recv, method, arg_nodes, block = nil, call_node: nil)
      if DISPATCH_PROFILE_ENABLED && !block
        result = call_self_hosted_parser_intrinsic_from_nodes(recv, method, arg_nodes)
        return result unless result.equal?(NO_DIRECT_CALL)
      end

      if !@profile_enabled && !block && (!arg_nodes || arg_nodes.empty?) && (method.params || EMPTY_ARGS).empty? &&
         (plan = cached_simple_w_method_plan(method))
        result = execute_simple_w_method_plan(recv, plan)
        return result unless result.equal?(SIMPLE_W_METHOD_UNSUPPORTED)
      end

      params = method.params || EMPTY_ARGS
      parent_env = method.defining_env || method.defining_class&.defining_env || @root_env
      method_env = new_param_env(parent_env, params, method, barrier: true)

      if !method.block_param && bind_exact_small_args_from_nodes(method_env, params, arg_nodes, method.splat_index, nil)
        return execute_bound_w_method(recv, method, method_env, block, call_node)
      end

      args = evaluate_args(arg_nodes)
      if method.block_param
        args, block = bind_block_param(method_env, method.block_param, params, args, method.splat_index, block)
      end
      bind_params(method_env, params, args, method.splat_index, method.param_types, recv)

      execute_bound_w_method(recv, method, method_env, block, call_node)
    end

    def cached_simple_w_method_plan(method)
      return if method.deprecation

      plan = method.simple_w_method_plan
      if plan
        return plan.equal?(SIMPLE_W_METHOD_UNSUPPORTED) ? nil : plan
      end

      plan = build_simple_w_method_plan(method) || SIMPLE_W_METHOD_UNSUPPORTED
      method.simple_w_method_plan = plan
      plan.equal?(SIMPLE_W_METHOD_UNSUPPORTED) ? nil : plan
    end

    def build_simple_w_method_plan(method)
      params = method.params || EMPTY_ARGS
      return nil if method.splat_index

      param_slots = EMPTY_SLOT_NAMES
      unless params.empty?
        return nil if params.any?(&:default)

        param_slots = {}
        params.each_with_index { |param, i| param_slots[param.name] = i }
      end

      body = method.body
      nodes = body.is_a?(AST::List) ? body.list : [body]
      return nil if nodes.empty?

      steps = []
      nodes.each do |node|
        step = simple_w_method_statement(node, method, param_slots)
        return nil unless step

        steps << step
      end

      steps.length == 1 ? steps[0] : [:sequence, steps]
    end

    def simple_w_method_statement(node, method, param_slots)
      case node
      when AST::InstanceVar
        expr = simple_w_method_expression(node, param_slots)
        expr && [:value, expr]
      when AST::Assign
        return nil unless node.name.is_a?(AST::InstanceVar)
        return nil if node.type_hint

        expr = simple_w_method_expression(node.value, param_slots)
        expr && [:assign_ivar, node.name.name.to_s, expr]
      when AST::AssignOp
        return nil unless node.name.is_a?(AST::InstanceVar)
        return nil unless SIMPLE_WHILE_ARITH_OPS[node.operator]

        name = node.name.name.to_s
        expr = simple_w_method_expression(node.value, param_slots)
        expr && [:assign_ivar_op, name, node.operator, expr]
      when AST::Var
        owner = method.defining_class
        return nil unless owner&.lookup_method(node.name)

        [:call_self, owner, node.name, nil, nil]
      end
    end

    def simple_w_method_expression(node, param_slots)
      case node
      when AST::InstanceVar
        [:ivar, node.name.to_s]
      when AST::Var
        slot = param_slots[node.name]
        slot.nil? ? nil : [:arg, slot]
      when AST::Int, AST::Float, AST::Decimal, AST::StringLiteral, AST::Boolean
        [:literal, node.value]
      when AST::Char
        [ :literal, Tungsten::CharValue.new(node.value) ]
      when AST::Nil
        [:literal, nil]
      when AST::Symbol
        [:literal, node.value.to_sym]
      when AST::BinaryOp
        return nil unless SIMPLE_WHILE_ARITH_OPS[node.operator] || SIMPLE_WHILE_COMPARE_OPS[node.operator]

        left = simple_w_method_expression(node.left, param_slots)
        right = simple_w_method_expression(node.right, param_slots)
        return nil unless left && right

        [:binary, node.operator, left, right]
      end
    end

    def execute_simple_w_method_plan(recv, plan)
      return SIMPLE_W_METHOD_UNSUPPORTED unless recv.is_a?(Runtime::WObject)
      return SIMPLE_W_METHOD_UNSUPPORTED unless simple_w_method_plan_ready?(plan)

      execute_simple_w_method_plan_on_ivars(recv, recv.instance_vars, plan)
    end

    def simple_w_method_plan_ready?(plan, depth = 0)
      return false if depth > 32

      case plan[0]
      when :sequence
        steps = plan[1]
        i = 0
        while i < steps.length
          return false unless simple_w_method_plan_ready?(steps[i], depth + 1)

          i += 1
        end
        true
      when :call_self
        owner = plan[1]
        if plan[3] != owner.version || plan[4].nil?
          method = owner.lookup_method(plan[2])
          return false unless method

          callee_plan = cached_simple_w_method_plan(method)
          return false unless callee_plan && !callee_plan.equal?(plan)

          plan[3] = owner.version
          plan[4] = callee_plan
        end
        simple_w_method_plan_ready?(plan[4], depth + 1)
      else
        true
      end
    end

    def execute_simple_w_method_plan_on_ivars(recv, ivars, plan, arg0 = nil, arg1 = nil, arg2 = nil)
      case plan[0]
      when :value
        simple_w_method_value(ivars, plan[1], arg0, arg1, arg2)
      when :assign_ivar
        value = simple_w_method_value(ivars, plan[2], arg0, arg1, arg2)
        ivars[plan[1]] = value
      when :assign_ivar_op
        value = arithmetic(
          ivars[plan[1]], plan[2], simple_w_method_value(ivars, plan[3], arg0, arg1, arg2)
        )
        ivars[plan[1]] = value
      when :sequence
        result = nil
        steps = plan[1]
        i = 0
        while i < steps.length
          result = execute_simple_w_method_plan_on_ivars(recv, ivars, steps[i], arg0, arg1, arg2)
          return result if result.equal?(SIMPLE_W_METHOD_UNSUPPORTED)

          i += 1
        end
        result
      when :call_self
        execute_simple_w_method_plan_on_ivars(recv, ivars, plan[4], arg0, arg1, arg2)
      else
        SIMPLE_W_METHOD_UNSUPPORTED
      end
    end

    def simple_w_method_value(ivars, expr, arg0 = nil, arg1 = nil, arg2 = nil)
      case expr[0]
      when :ivar
        ivars[expr[1]]
      when :arg
        case expr[1]
        when 0 then arg0
        when 1 then arg1
        when 2 then arg2
        end
      when :literal
        expr[1]
      when :binary
        left = simple_w_method_value(ivars, expr[2], arg0, arg1, arg2)
        right = simple_w_method_value(ivars, expr[3], arg0, arg1, arg2)
        if SIMPLE_WHILE_ARITH_OPS[expr[1]]
          arithmetic(left, expr[1], right)
        else
          simple_while_compare(left, expr[1], right)
        end
      end
    end

    def execute_bound_w_method(recv, method, env, block, call_node)
      if method.deprecation
        separator = method.class_method ? "." : "#"
        warn_deprecated("#{method.defining_class.name}#{separator}#{method.name}", method.deprecation)
      end
      old_env = @env
      old_block = @current_block
      @env = env
      @current_block = block
      @self_stack.push(recv)
      @call_methods.push(method)
      @call_locations.push(call_node)

      begin
        body = method.body
        hr = method.has_return
        if hr.nil?
          hr = Interpreter.body_has_return?(body)
          method.has_return = hr
        end
        flags = (method.exit_flags ||= Interpreter.exit_flags(body))
        if flags != 0
          catch(env) { refuse_stray_transfers { body.eval_in(self) } }
        elsif @profile_enabled
          with_profile_callable(method) do
            hr ? catch(env) { body.eval_in(self) } : body.eval_in(self)
          end
        else
          hr ? catch(env) { body.eval_in(self) } : body.eval_in(self)
        end
      ensure
        @call_locations.pop
        @call_methods.pop
        @self_stack.pop
        @current_block = old_block
        @env = old_env
      end
    end

    def instantiate(w_class, args)
      return Rational(*args) if w_class.name == "Rational"

      check_superclass(w_class) if w_class.awaited_superclass
      obj = Runtime::WObject.new(w_class)
      constructor = w_class.lookup_method("new", argc: args.size)
      call_w_method(obj, constructor, args) if constructor
      obj
    end

    def construct_array(args, block, node)
      runtime_error("Array.new does not accept a block", node: node) if block
      unless args.size <= 2
        runtime_error("Array.new expects zero, one, or two arguments", node: node)
      end

      count = args.empty? ? 0 : args[0]
      runtime_error("Array.new size must be an Integer", node: node) unless count.is_a?(Integer)
      runtime_error("Array.new size must be non-negative", node: node) if count.negative?
      runtime_error("Array.new size exceeds INT32_MAX — use BigArray", node: node) if count > 2_147_483_647

      Array.new(count, args.size == 2 ? args[1] : nil)
    end

    def construct_small_array(args, block, node)
      runtime_error("SmallArray.new does not accept a block", node: node) if block
      unless args.size == 2
        runtime_error("SmallArray.new expects element type and size", node: node)
      end

      Tungsten::SmallArrayValue.new(args[0], args[1])
    rescue Tungsten::Error => e
      runtime_error(e.message, node: node)
    end

    def visit_begin(node)
      result = nil
      begin
        result = node.body.eval_in(self)
      rescue Tungsten::Error => e
        result = evaluate_begin_rescue(node, e)
      rescue ::UncaughtThrowError
        # break/next/return unwind with throw; one with no matching catch is
        # an implementation bug, never a Tungsten error to rescue.
        raise
      rescue ::StandardError, ::SystemStackError => e
        # A builtin backed by a Ruby method raised natively (Array#insert's
        # IndexError, Integer#/'s ZeroDivisionError, ...): rescue it as the
        # matching Core error, like the compiled runtime does.
        result = evaluate_begin_rescue(node, runtime_error_from_exception(e, node: node))
      ensure
        node.ensure_body.eval_in(self) if node.ensure_body && !node.ensure_body.empty?
      end
      result
    end

    def evaluate_begin_rescue(node, error)
      if node.rescue_body && !node.rescue_body.empty?
        if node.rescue_var
          rv = error.respond_to?(:raised_value) && !error.raised_value.nil? && !error.raised_value.is_a?(String) ? error.raised_value : error.message
          @env.set(node.rescue_var, rv)
        end
        node.rescue_body.eval_in(self)
      else
        raise error
      end
    end

    def visit_raise(node)
      value = node.value ? node.value.eval_in(self) : "runtime error"
      msg = if value.is_a?(Hash) && (m = hash_indifferent_get(value, :message))
              file = hash_indifferent_get(value, :file)
              row = hash_indifferent_get(value, :row)
              col = hash_indifferent_get(value, :col)
              file ? "#{file}:#{row}:#{col}: #{m}" : m.to_s
            elsif value.is_a?(Runtime::WObject) && value.get_ivar("@message")
              "#{value.w_class.name}: #{value.get_ivar("@message")}"
            else
              value.to_s
            end
      begin
        runtime_error(msg, node: node)
      rescue Tungsten::Error => e
        e.raised_value = value
        raise e
      end
    end

    def visit_use(node)
      return nil if SKIP_COMPILER_CORE_USE_PATHS[node.path.to_s]

      path = resolve_use_path(node.path)

      # Cycle: the used file is still executing its own top level (a.w ->
      # b.w -> a.w). Mirrors the self-hosted loader's and interpreter's
      # E_LOAD_CYCLE; the dedup below would silently drop the use.
      cycle_start = @use_stack.index(path)
      if cycle_start
        chain = @use_stack[cycle_start..] + [path]
        runtime_error("E_LOAD_CYCLE: circular use: #{chain.join(" -> ")}", node: node)
      end

      return nil if @loaded_files.key?(path)
      @loaded_files[path] = true

      source = File.read(path)
      @file_sources[path] = source
      prev_file = @current_file
      @current_file = path
      @use_stack.push(path)
      begin
        ast = parse_with_file(source, path)
        evaluate(ast)
      ensure
        @current_file = prev_file
        @use_stack.pop
      end
    end

    # Resolve a use path by searching:
    # 1. `core/<name>` prefix — always resolves to <project_root>/core/<name>.w
    # 2. Relative to the current file
    # 3. bits/<name>/lib/<name>.w (exact bit match)
    # 4. bits/tungsten-<name>/lib/<name>.w (tungsten-prefixed bit)
    # 5. namespaced bit modules: bits/tungsten-<name>/lib/<name>/<path>.w
    # 6. core/<path>.w (stdlib fallback for bare names)
    # 7. lib/<path>.w (legacy stdlib, backward compat during migration)
    #
    # For paths like "tungsten-hammer", strips the prefix for the entry point:
    #   bits/tungsten-hammer/lib/hammer.w
    def resolve_use_path(use_path)
      base_dir = @current_file ? File.dirname(@current_file) : Dir.pwd

      # `core/` prefix: always resolves to <project_root>/core/<rest>.w.
      # This is the explicit path a bit uses to reach core classes.
      if use_path.start_with?("core/")
        core_root = find_core_root(base_dir)
        if core_root
          explicit_core = File.join(core_root, "#{use_path}.w")
          return explicit_core if File.exist?(explicit_core)
        end
      end

      candidate = File.expand_path(use_path, base_dir)
      candidate += ".w" unless candidate.end_with?(".w")
      return candidate if File.exist?(candidate)

      project_root = find_project_root(base_dir)
      if project_root
        bit_name = use_path.split("/").first.downcase
        sub_path = use_path.split("/")[1..].join("/")

        # If the name starts with tungsten-, resolve directly to that bit
        # e.g. use "tungsten-hammer" → bits/tungsten-hammer/lib/hammer.w
        if bit_name.start_with?("tungsten-")
          entry = bit_name.delete_prefix("tungsten-")
          entry_file = sub_path.empty? ? "#{entry}.w" : "#{sub_path}.w"
          bit_path = File.join(project_root, "bits", bit_name, "lib", entry_file)
          return bit_path if File.exist?(bit_path)
          unless sub_path.empty?
            namespaced_path = File.join(project_root, "bits", bit_name, "lib", entry, "#{sub_path}.w")
            return namespaced_path if File.exist?(namespaced_path)
          end
        else
          # Try exact bit match first: bits/<name>/lib/<name>.w
          entry_file = sub_path.empty? ? "#{bit_name}.w" : "#{sub_path}.w"
          exact_path = File.join(project_root, "bits", bit_name, "lib", entry_file)
          return exact_path if File.exist?(exact_path)
          unless sub_path.empty?
            namespaced_exact = File.join(project_root, "bits", bit_name, "lib", bit_name, "#{sub_path}.w")
            return namespaced_exact if File.exist?(namespaced_exact)
          end

          # Then try tungsten-prefixed: bits/tungsten-<name>/lib/<name>.w
          prefixed_path = File.join(project_root, "bits", "tungsten-#{bit_name}", "lib", entry_file)
          return prefixed_path if File.exist?(prefixed_path)
          unless sub_path.empty?
            namespaced_prefixed = File.join(project_root, "bits", "tungsten-#{bit_name}", "lib", bit_name, "#{sub_path}.w")
            return namespaced_prefixed if File.exist?(namespaced_prefixed)
          end
        end

        # Core library: core/<path>.w, from the toolchain's core root
        core_root = find_core_root(base_dir) || project_root
        core_path = File.join(core_root, "core", "#{use_path}.w")
        return core_path if File.exist?(core_path)

        # Standard library (legacy): lib/<path>.w
        lib_path = File.join(project_root, "lib", "#{use_path}.w")
        return lib_path if File.exist?(lib_path)
      end

      # Match the native loader's last-resort bundled-bit lookup. Installed
      # command packages can import Bit:Command without checkout-relative paths.
      toolchain = ENV["TUNGSTEN_ROOT"]
      if toolchain && toolchain != project_root && !use_path.start_with?(".", "/")
        bit_name, *parts = use_path.split("/")
        namespace = bit_name.delete_prefix("tungsten-")
        sub_path = parts.join("/")
        entry_file = sub_path.empty? ? "#{namespace}.w" : "#{sub_path}.w"
        [bit_name, "tungsten-#{namespace}"].uniq.each do |package|
          lib = File.join(toolchain, "bits", package, "lib")
          bundled = File.join(lib, entry_file)
          return bundled if File.file?(bundled)
          namespaced = File.join(lib, namespace, "#{sub_path}.w")
          return namespaced if !sub_path.empty? && File.file?(namespaced)
        end
      end

      # Fall back to the original (may raise on File.read)
      candidate
    end

    def try_autoload_core(name)
      key = name.to_s
      if key == "BigInt"
        # Its methods are those that it inherits from Int.
        try_autoload_core("Int")
        return @classes.fetch(key)
      end

      base_dir = @current_file ? ((@dirname_cache ||= {})[@current_file] ||= File.dirname(@current_file)) : Dir.pwd
      root = find_core_root(base_dir)
      return nil unless root

      failed_for_root = ((@failed_autoloads ||= {})[root] ||= {})
      return nil if failed_for_root.key?(key)

      # The autoload manifest (core/tungsten.w's `auto :Name, "path"` table)
      # is the authority on where a stdlib class or trait lives — e.g.
      # Comparable is core/traits/comparable.w, not core/comparable.w. Fall
      # back to the flat downcased filename for names outside the table.
      relative = core_autoload_table(root)[key]
      core_path = File.join(root, "core", "#{relative || key.downcase}.w")
      if @loaded_files.key?(core_path) || !File.exist?(core_path)
        failed_for_root[key] = true
        return nil
      end

      @loaded_files[core_path] = true
      source = File.read(core_path)
      @file_sources[core_path] = source
      prev_file = @current_file
      prev_env = @env
      @current_file = core_path
      # Native execute_program always evaluates autoloaded core in the
      # interpreter root env. Evaluating here in a method frame would bind
      # class constants such as Calendar::SKIP_ROWS on that frame, then
      # drop them when the caller returns — Date.in then dies looking them
      # up. Keep autoload at top level, matching the self-hosted walker.
      @env = @root_env
      begin
        ast = parse_with_file(source, core_path)
        evaluate(ast)
      ensure
        @current_file = prev_file
        @env = prev_env
      end

      resolved = @classes[name] || @modules[name]
      failed_for_root[key] = true unless resolved
      resolved
    end

    # `+ Name` naming a core autoload entry reopens the core class, as the
    # compiled loader does (compiler/lib/loader.w collect_autoload_refs): the
    # core definition loads first and the user's body layers on top of it.
    # Defining a fresh class instead would let a later lazy autoload of the
    # core file reopen the user's class with core's body, so core methods
    # would override the user's. Only manifest entries count (not the
    # downcased-filename fallback), and a core file that is already loaded is
    # left alone. Declarations inside core itself are skipped: a core worker
    # (core/combinatorics/support.w) declares classes its orchestrator
    # (core/combinatorics.w) is registered for, and loading the orchestrator
    # mid-file would `use` the worker again, a cycle. The compiled loader
    # autoloads only after the whole `use` graph is spliced, so it never
    # meets that state. A core file that fails to load is an error, as in the
    # compiled loader.
    def autoload_core_for_reopen(name)
      key = name.to_s
      base_dir = @current_file ? File.dirname(@current_file) : Dir.pwd
      root = find_core_root(base_dir)
      return nil unless root
      return nil if @current_file && File.expand_path(@current_file).start_with?(File.join(root, "core", ""))

      relative = core_autoload_table(root)[key]
      return nil unless relative
      return nil if @loaded_files.key?(File.join(root, "core", "#{relative}.w"))

      try_autoload_core(key)
    end

    def core_autoload_table(root)
      @core_autoload_table ||= begin
        table = {}
        manifest = File.join(root, "core", "tungsten.w")
        if File.exist?(manifest)
          File.read(manifest).scan(/^\s*auto\s+:(\w+),\s*"([^"]+)"/) do |name, path|
            table[name] ||= path
          end
        end
        table
      end
    end

    def ruby_constant_for_w_class(name)
      name.to_s.split(":").reduce(Tungsten) { |mod, part| mod.const_get(part) }
    rescue NameError
      nil
    end

    # Where core/ comes from. An explicit TUNGSTEN_ROOT wins, as it does in the
    # compiled loader (compiler/lib/loader.w find_core_root) and for the
    # runtime: a source inside another checkout, or under an older install's
    # tree, runs against the core of the toolchain running it. Without one,
    # the source's nearest project root.
    def find_core_root(dir)
      configured_root = ENV["TUNGSTEN_ROOT"]
      if configured_root && !configured_root.empty? && File.file?(File.join(configured_root, "core", "tungsten.w"))
        return File.expand_path(configured_root)
      end
      find_project_root(dir)
    end

    def find_project_root(dir)
      cache = (@project_root_cache ||= {})
      return cache[dir] if cache.key?(dir)

      d = dir
      found = nil
      10.times do
        if File.directory?(File.join(d, "bits")) || File.directory?(File.join(d, "bit"))
          found = d
          break
        end
        parent = File.dirname(d)
        break if parent == d

        d = parent
      end
      if found.nil?
        configured_root = ENV["TUNGSTEN_ROOT"]
        if configured_root && File.directory?(File.join(configured_root, "core"))
          found = File.expand_path(configured_root)
        end
      end

      cache[dir] = found
    end

    def cached_literal_case_lookup(node)
      lookup = node.literal_case_lookup
      if lookup
        return lookup.equal?(NO_LITERAL_CASE_LOOKUP) ? nil : lookup
      end

      lookup = build_literal_case_lookup(node) || NO_LITERAL_CASE_LOOKUP
      node.literal_case_lookup = lookup
      lookup.equal?(NO_LITERAL_CASE_LOOKUP) ? nil : lookup
    end

    def build_literal_case_lookup(node)
      return nil unless node.receiver

      lookup = {}

      node.whens.each do |conditions, body|
        conditions.each do |cond|
          value = literal_case_value(cond)
          return nil if value.equal?(UNSUPPORTED_CASE_LITERAL)

          exact_matches = (lookup[value.class] ||= {})
          exact_matches[value] ||= body
        end
      end

      lookup
    end

    def literal_case_value(node)
      case node
      when AST::Int, AST::Float, AST::Decimal, AST::Boolean, AST::StringLiteral
        node.value
      when AST::Char
        Tungsten::CharValue.new(node.value)
      when AST::Symbol
        node.value.to_sym
      when AST::Nil
        nil
      else
        UNSUPPORTED_CASE_LITERAL
      end
    end

    def visit_recase(node)
      throw RECASE_SIGNAL, node.value
    end

    def visit_case_expr(node)
      subject = node.receiver ? node.receiver.eval_in(self) : :no_subject
      while true
        recase_expr = catch(RECASE_SIGNAL) do
          return visit_case_expr_dispatch(node, subject)
        end
        if recase_expr.nil?
          subject = node.receiver ? node.receiver.eval_in(self) : :no_subject
        else
          subject = recase_expr.eval_in(self)
        end
      end
    end

    def visit_case_expr_dispatch(node, subject)
      if subject != :no_subject
        receiver_val = subject
        if (lookup = cached_literal_case_lookup(node))
          exact_matches = lookup[receiver_val.class]
          if exact_matches&.key?(receiver_val)
            return exact_matches[receiver_val].eval_in(self)
          end
        end

        node.whens.each do |conditions, body|
          conditions.each do |cond|
            cond_val = cond.eval_in(self)
            if cond_val.is_a?(Regex)
              return body.eval_in(self) if regex_matches?(cond_val, receiver_val)
            elsif cond_val.is_a?(Numeric)
              # Numeric when-matching follows == semantics: exact tower
              # crosses, floats isolated, literal whens adapt when exact.
              # (Ranges/Classes are non-Numeric and keep === below.)
              return body.eval_in(self) if adaptive_eq(numeric_lit_node?(cond), cond_val, receiver_val)
            elsif cond_val === receiver_val || cond_val == receiver_val
              return body.eval_in(self)
            end
          end
        end
      else
        # Condition-less case: each when condition is a boolean guard
        node.whens.each do |conditions, body|
          if conditions.any? { |cond| truthy?(cond.eval_in(self)) }
            return body.eval_in(self)
          end
        end
      end
      node.else_body && !node.else_body.empty? ? node.else_body.eval_in(self) : nil
    end

    def visit_not(node)
      !truthy?(node.exp.eval_in(self))
    end

    def visit_if(node)
      if truthy?(node.condition.eval_in(self))
        node.then_block.eval_in(self)
      elsif (else_block = node.else_block) && !else_block.empty?
        else_block.eval_in(self)
      end
    end

    def compute_while_loop_flags(node)
      loop_body = node.check_first == true ? node.body : node.check_first
      flags = 0
      flags |= 1 if Interpreter.body_has_next?(loop_body)
      flags |= 2 if Interpreter.body_has_break?(loop_body)
      st = static_condition_truth(node.condition)
      if st == true
        flags |= 4
      elsif st == false
        flags |= 8
      end
      node.loop_flags = flags
      flags
    end

    def visit_while(node)
      if !@profile_enabled && (plan = cached_simple_while_plan(node))
        result = execute_simple_while_plan(plan)
        return result unless result.equal?(SIMPLE_WHILE_UNSUPPORTED)
      end

      flags = node.loop_flags
      flags = compute_while_loop_flags(node) if flags == -1

      if flags == 0 && node.check_first == true
        cond = node.condition
        body = node.body
        result = nil
        while truthy?(cond.eval_in(self))
          result = body.eval_in(self)
        end
        return result
      end

      if (flags & 2) != 0
        catch(BREAK_SIGNAL) { execute_general_while(node, flags) }
      else
        execute_general_while(node, flags)
      end
    end

    def execute_general_while(node, flags)
      has_next = (flags & 1) != 0
      always_true = (flags & 4) != 0
      always_false = (flags & 8) != 0
      result = nil

      if node.check_first == true
        body = node.body
        if always_true
          if has_next
            while true
              result = catch(NEXT_SIGNAL) { body.eval_in(self) }
            end
          else
            while true
              result = body.eval_in(self)
            end
          end
        elsif always_false
          result
        elsif has_next
          cond = node.condition
          while truthy?(cond.eval_in(self))
            result = catch(NEXT_SIGNAL) { body.eval_in(self) }
          end
        else
          cond = node.condition
          while truthy?(cond.eval_in(self))
            result = body.eval_in(self)
          end
        end
      else
        # suffix while — body is in check_first
        body = node.check_first
        cond = node.condition
        if always_true
          if has_next
            while true
              catch(NEXT_SIGNAL) { result = body.eval_in(self) }
            end
          else
            while true
              result = body.eval_in(self)
            end
          end
        else
          while true
            if has_next
              did_next = true
              catch(NEXT_SIGNAL) do
                result = body.eval_in(self)
                did_next = false
              end
              next if did_next
            else
              result = body.eval_in(self)
            end
            break if always_false
            break unless truthy?(cond.eval_in(self))
          end
        end
      end
      result
    end

    def static_condition_truth(node)
      value = static_condition_literal_value(node)
      return truthy?(value) unless value.equal?(STATIC_CONDITION_UNKNOWN)

      return STATIC_CONDITION_UNKNOWN unless node.is_a?(AST::BinaryOp)
      return STATIC_CONDITION_UNKNOWN unless SIMPLE_WHILE_COMPARE_OPS[node.operator]

      left = static_condition_literal_value(node.left)
      return STATIC_CONDITION_UNKNOWN if left.equal?(STATIC_CONDITION_UNKNOWN)

      right = static_condition_literal_value(node.right)
      return STATIC_CONDITION_UNKNOWN if right.equal?(STATIC_CONDITION_UNKNOWN)

      static_condition_compare(left, node.operator, right)
    end

    def static_condition_literal_value(node)
      case node
      when AST::Int, AST::Float, AST::Decimal, AST::StringLiteral, AST::Boolean
        node.value
      when AST::Char
        Tungsten::CharValue.new(node.value)
      when AST::Nil
        nil
      when AST::Symbol
        node.value.to_sym
      else
        STATIC_CONDITION_UNKNOWN
      end
    end

    def static_condition_compare(left, op, right)
      case op
      when :== then left == right
      when :!= then left != right
      when :<  then left < right
      when :>  then left > right
      when :<= then left <= right
      when :>= then left >= right
      end
    rescue StandardError
      STATIC_CONDITION_UNKNOWN
    end

    def cached_simple_while_plan(node)
      plan = node.simple_while_plan
      if plan
        return plan.equal?(SIMPLE_WHILE_UNSUPPORTED) ? nil : plan
      end

      plan = build_simple_while_plan(node) || SIMPLE_WHILE_UNSUPPORTED
      node.simple_while_plan = plan
      plan.equal?(SIMPLE_WHILE_UNSUPPORTED) ? nil : plan
    end

    def build_simple_while_plan(node)
      return nil unless node.check_first == true

      condition = node.condition
      names = {}
      condition_truth = static_condition_truth(condition)
      if condition_truth == true
        condition_op = SIMPLE_WHILE_ALWAYS_TRUE
        left = nil
        right = nil
      elsif condition_truth == false
        return nil
      else
        return nil unless condition.is_a?(AST::BinaryOp)
        return nil unless SIMPLE_WHILE_COMPARE_OPS[condition.operator]

        condition_op = condition.operator
        left = simple_while_expression(condition.left, names)
        right = simple_while_expression(condition.right, names)
        return nil unless left && right
      end

      body = node.body.list
      return nil if body.empty?

      steps = []
      body.each do |expr|
        step = simple_while_step(expr, names)
        return nil unless step

        steps << step
      end

      [condition_op, left, right, steps, names.keys]
    end

    def simple_while_step(node, names)
      case node
      when AST::Assign
        return nil if node.type_hint
        return nil unless node.name.is_a?(AST::Var)

        target = node.name.name
        value = simple_while_expression(node.value, names)
        return nil unless value

        names[target] = true
        [:assign, target, value]
      when AST::AssignOp
        return nil unless node.name.is_a?(AST::Var)
        return nil unless SIMPLE_WHILE_ARITH_OPS[node.operator]

        target = node.name.name
        value = simple_while_expression(node.value, names)
        return nil unless value

        names[target] = true
        [:assign, target, [:binary, node.operator, [:var, target], value]]
      when AST::If
        return nil unless node.else_block.empty?
        return nil unless node.then_block.list.length == 1

        branch = node.then_block.list[0]
        return nil unless branch.is_a?(AST::Break)

        condition = simple_while_condition_expression(node.condition, names)
        return nil unless condition

        value = branch.value && simple_while_expression(branch.value, names)
        return nil if branch.value && !value

        [:break_if, condition, value]
      when AST::Call
        return nil unless node.obj
        return nil if node.block || node.safe

        receiver = simple_while_receiver_expression(node.obj, names)
        return nil unless receiver

        args = node.args || EMPTY_ARGS
        return nil if args.length > 3

        expressions = []
        args.each do |arg|
          return nil if arg.is_a?(AST::Splat)

          expression = simple_while_expression(arg, names)
          return nil unless expression

          expressions << expression
        end
        [:w_call, receiver, node.name.to_s, expressions]
      when AST::Yield
        args = node.args || EMPTY_ARGS
        return nil if args.length > 3

        expressions = []
        args.each do |arg|
          return nil if arg.is_a?(AST::Splat)

          expression = simple_while_expression(arg, names)
          return nil unless expression

          expressions << expression
        end
        [:yield, expressions]
      end
    end

    def simple_while_condition_expression(node, names)
      literal = static_condition_literal_value(node)
      return [:literal_condition, literal] unless literal.equal?(STATIC_CONDITION_UNKNOWN)

      return nil unless node.is_a?(AST::BinaryOp)
      return nil unless SIMPLE_WHILE_COMPARE_OPS[node.operator]

      left = simple_while_expression(node.left, names)
      right = simple_while_expression(node.right, names)
      return nil unless left && right

      [:compare, node.operator, left, right]
    end

    def simple_while_receiver_expression(node, names)
      case node
      when AST::Var
        names[node.name] = true
        [:var, node.name]
      end
    end

    def simple_while_expression(node, names)
      case node
      when AST::Var
        names[node.name] = true
        [:var, node.name]
      when AST::Int, AST::Float, AST::Decimal
        [:literal, node.value]
      when AST::BinaryOp
        return nil unless SIMPLE_WHILE_ARITH_OPS[node.operator]

        left = simple_while_expression(node.left, names)
        right = simple_while_expression(node.right, names)
        return nil unless left && right

        [:binary, node.operator, left, right]
      when AST::Call
        return nil if node.obj || node.block

        args = node.args || EMPTY_ARGS
        return nil if args.length > 3

        expressions = []
        args.each do |arg|
          return nil if arg.is_a?(AST::Splat)

          expression = simple_while_expression(arg, names)
          return nil unless expression

          expressions << expression
        end
        [:local_call, node.name.to_s, expressions]
      end
    end

    def execute_simple_while_plan(plan)
      bound = bind_simple_while_plan(plan)
      return SIMPLE_WHILE_UNSUPPORTED unless bound

      slots, condition_op, left, right, steps, assign_only = bound
      if assign_only
        result = nil
        if condition_op.equal?(SIMPLE_WHILE_ALWAYS_TRUE)
          while true
            i = 0
            while i < steps.length
              step = steps[i]
              result = simple_while_value(slots, step[1])
              slots[step[0]] = result
              i += 1
            end
          end
        end

        while simple_while_compare(simple_while_value(slots, left), condition_op, simple_while_value(slots, right))
          i = 0
          while i < steps.length
            step = steps[i]
            result = simple_while_value(slots, step[1])
            slots[step[0]] = result
            i += 1
          end
        end
        return result
      end

      execute_mixed_simple_while_plan(slots, condition_op, left, right, steps)
    end

    def execute_mixed_simple_while_plan(slots, condition_op, left, right, steps)
      result = nil
      if condition_op.equal?(SIMPLE_WHILE_ALWAYS_TRUE)
        while true
          result = execute_mixed_simple_while_steps(slots, steps)
          return result if @simple_while_break_taken
        end
      end

      while simple_while_compare(simple_while_value(slots, left), condition_op, simple_while_value(slots, right))
        result = execute_mixed_simple_while_steps(slots, steps)
        return result if @simple_while_break_taken
      end
      result
    end

    def bind_simple_while_plan(plan)
      condition_op, left, right, steps, names = plan
      env = @env
      slot_map = {}
      names.each do |name|
        slot = env.slot_index(name)
        return nil unless slot

        slot_map[name] = slot
      end

      slots = env.slot_values

      bound_left = nil
      bound_right = nil
      unless condition_op.equal?(SIMPLE_WHILE_ALWAYS_TRUE)
        bound_left = bind_simple_while_expression(left, slot_map, env, slots)
        bound_right = bind_simple_while_expression(right, slot_map, env, slots)
        return nil unless bound_left && bound_right
      end

      assign_only = true
      i = 0
      while i < steps.length
        if steps[i][0] != :assign
          assign_only = false
          break
        end
        i += 1
      end

      bound_steps = []
      steps.each do |step|
        case step[0]
        when :assign
          bound_value = bind_simple_while_expression(step[2], slot_map, env, slots)
          return nil unless bound_value

          if assign_only
            bound_steps << [slot_map[step[1]], bound_value]
          else
            bound_steps << [:assign, slot_map[step[1]], bound_value]
          end
        when :break_if
          bound_condition = bind_simple_while_condition_expression(step[1], slot_map, env, slots)
          return nil unless bound_condition

          bound_value = step[2] && bind_simple_while_expression(step[2], slot_map, env, slots)
          return nil if step[2] && !bound_value

          bound_steps << [:break_if, bound_condition, bound_value]
        when :w_call
          bound_receiver = bind_simple_while_receiver_expression(step[1], slot_map)
          return nil unless bound_receiver

          recv = slots[bound_receiver]
          return nil unless recv.is_a?(Runtime::WObject)
          # Typed overloads select per-call by argument type — a plan
          # memoizing one callee for the name would bypass selection.
          return nil if typed_overload_group(recv.w_class, step[2])

          method = recv.w_class.lookup_method(step[2])
          return nil unless method
          params = method.params || EMPTY_ARGS
          args = step[3] || EMPTY_ARGS
          return nil unless params.length == args.length

          plan = cached_simple_w_method_plan(method)
          return nil unless plan && simple_w_method_plan_ready?(plan)

          bound_args = []
          args.each do |arg|
            bound_arg = bind_simple_while_expression(arg, slot_map, env, slots)
            return nil unless bound_arg

            bound_args << bound_arg
          end
          bound_steps << [:w_call, bound_receiver, plan, bound_args]
        when :yield
          block = @current_block
          return nil unless block

          block_plan = cached_simple_block_plan(block)
          return nil unless block_plan && block_plan[0] == step[1].length

          closure_env = block.closure_env || @env
          return nil unless simple_block_env_ready?(closure_env, block_plan[2])

          bound_args = []
          step[1].each do |arg|
            bound_arg = bind_simple_while_expression(arg, slot_map, env, slots)
            return nil unless bound_arg

            bound_args << bound_arg
          end
          bound_steps << [:yield, closure_env, block_plan[1], bound_args]
        else
          return nil
        end
      end

      [slots, condition_op, bound_left, bound_right, bound_steps, assign_only]
    end

    def bind_simple_while_condition_expression(expr, slot_map, env, slots)
      case expr[0]
      when :literal_condition
        expr
      when :compare
        left = bind_simple_while_expression(expr[2], slot_map, env, slots)
        right = bind_simple_while_expression(expr[3], slot_map, env, slots)
        return nil unless left && right

        [:compare, expr[1], left, right]
      end
    end

    def bind_simple_while_receiver_expression(expr, slot_map)
      case expr[0]
      when :var
        slot_map.fetch(expr[1])
      end
    end

    def bind_simple_while_expression(expr, slot_map, env, slots = nil)
      slots ||= env.slot_values
      case expr[0]
      when :var
        slot = slot_map.fetch(expr[1])
        return nil unless slots[slot].is_a?(Numeric)

        [:slot, slot]
      when :literal
        return nil unless expr[1].is_a?(Numeric)

        expr
      when :binary
        left = bind_simple_while_expression(expr[2], slot_map, env, slots)
        right = bind_simple_while_expression(expr[3], slot_map, env, slots)
        return nil unless left && right

        [:binary, expr[1], left, right]
      when :local_call
        func = env.fetch(expr[1])
        return nil unless func.is_a?(AST::Def)

        method_plan = cached_simple_method_plan(func)
        return nil unless method_plan && method_plan[0] == expr[2].length
        return nil unless simple_method_numeric_expression?(method_plan[1])

        args = []
        expr[2].each do |arg|
          bound_arg = bind_simple_while_expression(arg, slot_map, env, slots)
          return nil unless bound_arg

          args << bound_arg
        end
        [:local_call, method_plan, args]
      end
    end

    def execute_mixed_simple_while_steps(slots, steps)
      @simple_while_break_taken = false
      result = nil
      i = 0
      while i < steps.length
        step = steps[i]
        case step[0]
        when :assign
          result = simple_while_value(slots, step[2])
          slots[step[1]] = result
        when :break_if
          if simple_while_condition_value(slots, step[1])
            @simple_while_break_taken = true
            return step[2] ? simple_while_value(slots, step[2]) : nil
          end
        when :w_call
          recv = slots[step[1]]
          args = step[3]
          case args.length
          when 0
            result = execute_simple_w_method_plan_on_ivars(recv, recv.instance_vars, step[2])
          when 1
            result = execute_simple_w_method_plan_on_ivars(
              recv, recv.instance_vars, step[2], simple_while_value(slots, args[0])
            )
          when 2
            result = execute_simple_w_method_plan_on_ivars(
              recv,
              recv.instance_vars,
              step[2],
              simple_while_value(slots, args[0]),
              simple_while_value(slots, args[1])
            )
          when 3
            result = execute_simple_w_method_plan_on_ivars(
              recv,
              recv.instance_vars,
              step[2],
              simple_while_value(slots, args[0]),
              simple_while_value(slots, args[1]),
              simple_while_value(slots, args[2])
            )
          end
        when :yield
          args = step[3]
          case args.length
          when 0
            result = execute_simple_block_plan(step[1], step[2])
          when 1
            result = execute_simple_block_plan(step[1], step[2], simple_while_value(slots, args[0]))
          when 2
            result = execute_simple_block_plan(
              step[1], step[2], simple_while_value(slots, args[0]), simple_while_value(slots, args[1])
            )
          when 3
            result = execute_simple_block_plan(
              step[1],
              step[2],
              simple_while_value(slots, args[0]),
              simple_while_value(slots, args[1]),
              simple_while_value(slots, args[2])
            )
          end
        end
        i += 1
      end
      result
    end

    def simple_while_condition_value(slots, expr)
      case expr[0]
      when :literal_condition
        truthy?(expr[1])
      when :compare
        simple_while_compare(simple_while_value(slots, expr[2]), expr[1], simple_while_value(slots, expr[3]))
      end
    end

    def simple_while_value(slots, expr)
      case expr[0]
      when :slot
        slots[expr[1]]
      when :literal
        expr[1]
      when :binary
        left = simple_while_value(slots, expr[2])
        right = simple_while_value(slots, expr[3])
        if left.is_a?(::Integer) && right.is_a?(::Integer)
          case expr[1]
          when :+ then return left + right
          when :- then return left - right
          when :* then return left * right
          end
        end
        arithmetic(left, expr[1], right)
      when :local_call
        plan = expr[1]
        args = expr[2]
        case plan[0]
        when 0
          simple_method_value3(nil, nil, nil, plan[1])
        when 1
          simple_method_value3(simple_while_value(slots, args[0]), nil, nil, plan[1])
        when 2
          simple_method_value3(
            simple_while_value(slots, args[0]),
            simple_while_value(slots, args[1]),
            nil,
            plan[1]
          )
        when 3
          simple_method_value3(
            simple_while_value(slots, args[0]),
            simple_while_value(slots, args[1]),
            simple_while_value(slots, args[2]),
            plan[1]
          )
        end
      end
    end

    def arithmetic(left, op, right, node = nil)
      if left.is_a?(::Integer) && right.is_a?(::Integer)
        case op
        when :+ then return left + right
        when :- then return left - right
        when :* then return left * right
        end
      end

      case op
      when :+  then plus(left, right)
      when :-  then minus(left, right)
      when :*  then times(left, right)
      when :/  then tungsten_div(left, right)
      when :%  then tungsten_mod(left, right)
      when :** then tungsten_pow(left, right)
      when :&, :|, :^ then bitwise(left, op, right)
      when :<< then shift_left(left, right)
      when :>> then shift_right(left, right)
      end
    rescue ::NoMethodError, ::TypeError, ::ZeroDivisionError => e
      raise operator_error(e, op, left, right, node)
    rescue DimensionError => e
      raise dimension_error(e, op, left, right, node)
    end

    def simple_while_compare(left, op, right)
      if left.is_a?(::Integer) && right.is_a?(::Integer)
        case op
        when :<  then return left < right
        when :<= then return left <= right
        when :>  then return left > right
        when :>= then return left >= right
        end
      end

      left = left.codepoint if left.is_a?(Tungsten::CharValue) && right.is_a?(Integer)
      right = right.codepoint if right.is_a?(Tungsten::CharValue) && left.is_a?(Integer)
      case op
      when :== then left == right
      when :!= then left != right
      else compare(left, op, right)
      end
    end

    def visit_until(node)
      flags = node.loop_flags
      if flags == -1
        loop_body = node.check_first == true ? node.body : node.check_first
        flags = 0
        flags |= 1 if Interpreter.body_has_next?(loop_body)
        flags |= 2 if Interpreter.body_has_break?(loop_body)
        node.loop_flags = flags
      end

      if flags == 0 && node.check_first == true
        cond = node.condition
        body = node.body
        result = nil
        until truthy?(cond.eval_in(self))
          result = body.eval_in(self)
        end
        return result
      end

      if (flags & 2) != 0
        catch(BREAK_SIGNAL) { execute_general_until(node, (flags & 1) != 0) }
      else
        execute_general_until(node, (flags & 1) != 0)
      end
    end

    def execute_general_until(node, has_next)
      result = nil
      cond = node.condition
      if node.check_first == true
        body = node.body
        until truthy?(cond.eval_in(self))
          result = has_next ? catch(NEXT_SIGNAL) { body.eval_in(self) } : body.eval_in(self)
        end
      else
        body = node.check_first
        while true
          result = has_next ? catch(NEXT_SIGNAL) { body.eval_in(self) } : body.eval_in(self)
          break if truthy?(cond.eval_in(self))
        end
      end
      result
    end

    def visit_with(node)
      body_has_next = Interpreter.body_has_next?(node.body)

      catch_break_if_needed(node.body) do
        collections = node.bindings.map { |_var, expr| expr.eval_in(self) }
        result = nil
        iterate_with(node.bindings, collections, 0, node.body, body_has_next:) { |r| result = r }
        result
      end
    end

    def visit_on_guard(node)
      return nil unless Tungsten::Target.matches?(node.predicate, node.capabilities)

      result = nil
      node.body.each { |expr| result = expr.eval_in(self) }
      result
    end

    # Expand OnGuard nodes: matching guards inline their body, non-matching are dropped.
    # Guarded defs override unguarded fallback defs with the same name.
    # Two matching guards defining the same method name is a compile-time error.
    def expand_on_guards(body)
      # First pass: collect guarded method names, detecting duplicates across guards
      guarded_names = {}
      body.each do |expr|
        next unless expr.is_a?(Tungsten::AST::OnGuard)
        next unless Tungsten::Target.matches?(expr.predicate, expr.capabilities)

        expr.body.each do |inner|
          next unless inner.is_a?(Tungsten::AST::Def)
          name = inner.name.to_s
          if guarded_names[name]
            runtime_error(
              "ambiguous platform guard: multiple guarded definitions of '#{name}' match the current target",
              node: expr
            )
          end
          guarded_names[name] = true
        end
      end

      # Second pass: inline matching guards, drop unguarded defs overridden by guards
      body.flat_map do |expr|
        if expr.is_a?(Tungsten::AST::OnGuard)
          if Tungsten::Target.matches?(expr.predicate, expr.capabilities)
            expr.body.to_a
          else
            []
          end
        elsif expr.is_a?(Tungsten::AST::Def) && guarded_names[expr.name.to_s]
          []
        else
          [expr]
        end
      end
    end

    def visit_and(node)
      left = node.left.eval_in(self)
      truthy?(left) ? node.right.eval_in(self) : left
    end

    def visit_or(node)
      left = node.left.eval_in(self)
      truthy?(left) ? left : node.right.eval_in(self)
    end

    def visit_in_test(node)
      lhs = node.lhs.eval_in(self)
      node.elements.any? { |el| tungsten_eq(el.eval_in(self), lhs) }
    end

    def visit_break(_node)
      throw BREAK_SIGNAL
    end

    # `break` and `next` need a loop or a block around them in the same method,
    # function or program; `yield` runs such a body.
    def refuse_stray_transfers
      word = "next"
      catch(NEXT_SIGNAL) do
        catch(BREAK_SIGNAL) { return yield }
        word = "break"
      end
      raise typed_runtime_error("RuntimeError", "#{word} outside of a loop or block")
    end

    def visit_next(node)
      throw NEXT_SIGNAL, (node.value ? node.value.eval_in(self) : nil)
    end

    def visit_return(node)
      leave_scope(return_scope, node.value ? node.value.eval_in(self) : nil)
    end

    def visit_var(node)
      if (base = node.bang_base) && @env.defined?(base) && !@env.get(base).is_a?(AST::Def)
        return evaluate(AST::Call.new(AST::Var.new(base), "factorial", []))
      end

      if !node.constant_name
        shape = @env.layout_shape
        if node.cached_layout_shape == shape
          value = @env.slot_values[node.cached_slot]
          return value if !value.equal?(Environment::UNDEFINED) && !value.is_a?(Tungsten::AST::Def)
        end

        # A later global must not capture a bare method read, including
        # one inherited from a base class. Parameters and block captures
        # still take precedence. Check before using a cached parent slot.
        receiver = @self_stack.last
        if receiver.is_a?(Runtime::WObject) && !node.is_self &&
           !@env.defined_locally_or_in_scope?(node.name) &&
           (method = resolve_w_method(node, receiver.w_class, node.name))
          return call_w_method_from_nodes(receiver, method, [], nil, call_node: node)
        end

        if (ce = node.cached_env)
          if ce.equal?(@env) || (node.cached_miss_shape == shape && @env.parent.equal?(ce))
            value = ce.slot_values[node.cached_slot]
            return value if !value.equal?(Environment::UNDEFINED) && !value.is_a?(Tungsten::AST::Def)
          end
        end

        return @self_stack.last if node.is_self
      else
        const_ver = (@classes.size << 20) ^ (@modules.size << 8) ^ (@class_constant_names ? @class_constant_names.size : 0)
        if node.cached_const_env_version != const_ver
          name = node.name
          # A bound constant such as OS = "linux" shadows a core autoload.
          return @env.get(name) if @env.defined_locally_or_in_scope?(name)

          w_class = @classes[name] || try_autoload_core(name)
          return referenced_class(w_class) if w_class

          w_module = @modules[name]
          return referenced_class(w_module) if w_module

          namespaced = resolve_unique_namespaced_constant(name)
          return referenced_class(namespaced) if namespaced

          if @class_constant_names&.key?(name)
            value = resolve_class_constant(name)
            return value unless value.equal?(Environment::UNDEFINED)
          else
            node.cached_const_env_version = const_ver
          end
        end
      end

      name ||= node.name
      value = resolve_cached_local(node, name)
      unless value.equal?(Environment::UNDEFINED)
        # A bare name calls a function. A lambda is a value, also without parameters.
        if value.is_a?(Tungsten::AST::Def) && value.name && (value.args.nil? || value.args.all? { |a| a.default })
          return call_method(value, [])
        end
        return value
      end

      builtin_constant = resolve_builtin_constant(name)
      unless builtin_constant.equal?(Environment::UNDEFINED)
        @env.set(name, builtin_constant)
        return builtin_constant
      end

      # Bare class.new builds the concrete receiver, including inherited methods.
      self_obj = @self_stack.last
      if name == "class"
        return self_obj.w_class if self_obj.is_a?(Runtime::WObject)
        return self_obj if self_obj.is_a?(Runtime::WClass)
      end

      # Implicit self dispatch for bare names (no parens) inside class/instance methods
      if self_obj.is_a?(Runtime::WClass)
        method = self_obj.lookup_class_method(name.to_s, argc: 0) || resolve_w_method(node, self_obj, name)
        if method
          return call_w_method_from_nodes(self_obj, method, [], nil, call_node: node)
        end
      elsif self_obj.is_a?(Runtime::WObject)
        owner = self_obj.w_class
        method = resolve_w_method(node, owner, name)
        if method
          return call_w_method_from_nodes(self_obj, method, [], nil, call_node: node)
        end
      end

      builtin = @builtins[name]
      return builtin.call(nil, [], nil) if builtin

      return visit_call(node.self_call) if builtin_self_answers?(name)

      # Δ-prefixed identifier: an UNDEFINED `Δx` reads as `x - x'`
      # (x - @1.x) — the prime-notation delta. Mirrors the compiled
      # lowering's lower_var fallback; a real Δx resolves above.
      if name.to_s.start_with?("Δ") && name.to_s.length > 1
        base = name.to_s.delete_prefix("Δ")
        delta = Tungsten::AST::BinaryOp.new(
          Tungsten::AST::Call.new(nil, base),
          :-,
          Tungsten::AST::Call.new(Tungsten::AST::Var.new("__arg1"), base)
        )
        return evaluate(delta)
      end

      undefined_name(name, node)
    end

    # A bare constant inside a method body resolves against the class that
    # DEFINES the executing method (and its traits/superclasses), then the
    # current self's class, then the defining classes of outer frames — the
    # last covers blocks yielded from another class's method, since blocks
    # push neither self nor a call frame. Callers fall back to lexical and
    # builtin lookups when this misses.
    def resolve_class_constant(name)
      return Environment::UNDEFINED unless @class_constant_names&.key?(name)

      seen = nil
      innermost = @call_methods.last&.defining_class
      self_class = find_current_class
      [innermost, self_class].each do |klass|
        next unless klass
        next if seen&.key?(klass)

        value = klass.lookup_constant(name)
        return value unless value.equal?(Environment::UNDEFINED)

        (seen ||= {}.compare_by_identity)[klass] = true
      end

      i = @call_methods.length - 2
      while i >= 0
        klass = @call_methods[i].defining_class
        if klass && !seen&.key?(klass)
          value = klass.lookup_constant(name)
          return value unless value.equal?(Environment::UNDEFINED)

          (seen ||= {}.compare_by_identity)[klass] = true
        end
        i -= 1
      end

      Environment::UNDEFINED
    end

    def resolve_unique_namespaced_constant(name)
      version = (@classes.size << 16) ^ @modules.size
      cache = (@namespaced_const_cache ||= {})
      if @namespaced_const_version != version
        cache.clear
        @namespaced_const_version = version
      elsif cache.key?(name)
        return cache[name]
      end

      suffix = ":#{name}"
      matches = []
      @classes.each { |constant_name, value| matches << value if constant_name.to_s.end_with?(suffix) }
      @modules.each { |constant_name, value| matches << value if constant_name.to_s.end_with?(suffix) }
      cache[name] = matches.size == 1 ? matches.first : nil
    end

    def visit_trait_def(node)
      w_trait = Runtime::WClass.new(node.name)
      w_trait.defining_env = @env
      @modules[node.name] = w_trait

      expand_on_guards(node.body).each do |expr|
        if expr.is_a?(Tungsten::AST::Def)
          w_method = Runtime::WMethod.new(expr.name, expr.args, expr.body, w_trait,
                                          splat_index: expr.splat_index, block_param: expr.block,
                                          defining_env: @env, core: core_source?(@current_file))
          w_method.deprecation = expr.deprecation
          w_trait.define_method(expr.name.to_s, w_method)
        elsif accessor_declaration?(expr)
          define_accessor(w_trait, expr)
        end
      end

      w_trait
    end

    def visit_is(node)
      # `is TraitName` inside a class body — mix in the trait's methods
      trait = @modules[node.trait_name]
      if trait.nil?
        try_autoload_core(node.trait_name.to_s)
        trait = @modules[node.trait_name]
      end
      runtime_error("unknown trait '#{node.trait_name}'", node: node) unless trait

      # Find the class being defined (the current self's class, or the class on the stack)
      obj = @self_stack.last
      w_class = if obj.is_a?(Runtime::WClass)
                  obj
                elsif obj.is_a?(Runtime::WObject)
                  obj.w_class
                end

      runtime_error("'is' must be used inside a class definition", node: node) unless w_class

      w_class.include_trait(trait)
      nil
    end

    def visit_module_def(node)
      w_module = Runtime::WClass.new(node.name)
      w_module.defining_env = @env
      @modules[node.name] = w_module
      register_deprecation(w_module, node)

      expand_on_guards(node.body).each do |expr|
        if expr.is_a?(Tungsten::AST::Def)
          w_method = Runtime::WMethod.new(expr.name, expr.args, expr.body, w_module,
                                          splat_index: expr.splat_index, block_param: expr.block,
                                          class_method: true, defining_env: @env)
          w_method.deprecation = expr.deprecation
          w_module.define_method(expr.name.to_s, w_method)
        else
          evaluate(expr)
        end
      end

      w_module
    end

    def visit_super(node)
      method = @call_methods.last
      runtime_error("super called outside method", node: node) unless method

      owner = method.defining_class
      args = evaluate_args(node.args)
      recv = @self_stack.last
      super_method = inherited_method(owner&.superclass, method.name.to_s, args, recv.is_a?(Runtime::WClass))
      return call_w_method(recv, super_method, args, call_node: node) if super_method
      # A class without a constructor is built from no arguments.
      return if owner&.superclass && args.empty? && method.name.to_s == "new" && !recv.is_a?(Runtime::WClass)

      missing = if owner&.superclass
        "#{owner.superclass.name} has no #{method.name}/#{args.size}"
      else
        "#{owner&.name} has no superclass"
      end
      raise typed_runtime_error("NoMethodError", "super: #{missing}", node: node)
    end

    def inherited_method(superclass, name, args, of_class)
      return unless superclass

      lookup = of_class ? :lookup_class_method : :lookup_method
      if block_value?(args.last)
        method = superclass.public_send(lookup, name, argc: args.size - 1)
        return method if method&.block_param
      end
      superclass.public_send(lookup, name, argc: args.size)
    end

    # A superclass may be defined after its class, but before the first object.
    def await_superclass(w_class, name)
      w_class.awaited_superclass = name.to_s
      (@orphan_classes[name.to_s] ||= []) << w_class
    end

    def link_superclass(w_class, superclass)
      w_class.superclass = superclass
      w_class.awaited_superclass = nil
      Runtime::WClass.hierarchy_epoch += 1
    end

    def check_superclass(w_class)
      name = w_class.awaited_superclass
      superclass = @classes[name] || resolve_unique_namespaced_constant(name)
      undefined_name(name, nil) unless superclass
      link_superclass(w_class, superclass)
    end

    def visit_path(node)
      # Try the full namespaced name first (e.g., "Argon:Result")
      full_name = node.names.join(":")
      if node.names.length > 1
        found = @classes[full_name] || @modules[full_name] || resolve_unique_namespaced_constant(full_name)
        return referenced_class(found) if found
      end

      name = node.names.first
      result = @classes[name] || @modules[name]

      # Autoload: try core/<name>.w on first reference
      if result.nil?
        result = try_autoload_core(name)
      end

      undefined_name(name, node) unless result
      referenced_class(result)

      node.names[1..].each do |n|
        runtime_error("'#{name}' is not a module", node: node) unless result.is_a?(Runtime::WClass)
        method = result.lookup_method(n)
        if method
          result = method
        else
          runtime_error("undefined constant '#{n}' in #{name}", node: node, length: n.length)
        end
        name = n
      end

      result
    end

    def visit_alias(node)
      new_name = node.to.to_s
      old_name = node.from.to_s

      obj = @self_stack.last
      if obj.is_a?(Runtime::WObject)
        method = obj.w_class.lookup_method(old_name)
        runtime_error("undefined method '#{old_name}' for alias", node: node) unless method
        obj.w_class.define_method(new_name, method)
      elsif @env.defined?(old_name)
        @env.set(new_name, @env.get(old_name))
      else
        runtime_error("undefined method or variable '#{old_name}' for alias", node: node)
      end

      nil
    end

    def visit_splat(node)
      node.exp.eval_in(self)
    end

    EMPTY_ARGS = [].freeze
    EMPTY_SLOT_NAMES = {}.freeze
    NO_DIRECT_CALL = Object.new.freeze
    HASH_MISS = Object.new.freeze

    def evaluate_args(arg_nodes)
      return EMPTY_ARGS unless arg_nodes
      len = arg_nodes.size
      len -= 1 if missing_block_argument?(arg_nodes)
      return EMPTY_ARGS if len == 0
      args = Array.new(len)
      i = 0
      has_splat = false
      while i < len
        a = arg_nodes[i]
        if a.is_a?(Tungsten::AST::Splat)
          has_splat = true
          break
        end
        args[i] = a.eval_in(self)
        i += 1
      end
      if has_splat
        # Rare path: rebuild with splat expansion
        result = args[0, i]
        while i < len
          a = arg_nodes[i]
          if a.is_a?(Tungsten::AST::Splat)
            result.concat(Array(a.exp.eval_in(self)))
          else
            result << a.eval_in(self)
          end
          i += 1
        end
        result
      else
        args
      end
    end

    def small_arg_length_without_splat(arg_nodes)
      return 0 unless arg_nodes

      len = arg_nodes.length
      return nil if len > 3

      i = 0
      while i < len
        return nil if arg_nodes[i].is_a?(Tungsten::AST::Splat)
        i += 1
      end

      len
    end

    def no_call_args?(arg_nodes)
      !arg_nodes || arg_nodes.empty?
    end

    def one_call_arg_node(arg_nodes)
      return nil unless arg_nodes && arg_nodes.length == 1

      arg = arg_nodes[0]
      arg.is_a?(Tungsten::AST::Splat) ? nil : arg
    end

    def cached_symbol_value(node)
      return node.instance_variable_get(:@runtime_symbol) if node.instance_variable_defined?(:@runtime_symbol)

      value = node.value.to_sym
      node.instance_variable_set(:@runtime_symbol, value)
      value
    end

    def direct_arg_value(node)
      case node
      when AST::Symbol
        cached_symbol_value(node)
      when AST::Int, AST::Float, AST::Decimal, AST::StringLiteral, AST::Boolean
        node.value
      when AST::Char
        Tungsten::CharValue.new(node.value)
      when AST::Nil
        nil
      else
        evaluate(node)
      end
    end

    # Int#prime? — tiered deterministic primality, mirroring the compiled
    # runtime intrinsic (runtime/runtime.c `w_prime_test_u64`): a small-prime
    # screen, then prime trial division up to 1e8, then Miller-Rabin with
    # smaller deterministic witness sets for mid-sized integers.
    # Ruby's bignum Integer#pow(d, n) keeps the modular arithmetic exact at any
    # size. The 7-base witness set is deterministic for n < 3.317e24 (Sinclair),
    # a strong-probable-prime test above that.
    PRIME_MR_BASES = [ 2, 325, 9375, 28178, 450775, 9780504, 1795265022 ].freeze
    PRIME_MR_BASES_32 = [ 2, 7, 61 ].freeze
    PRIME_MR_BASES_1T = [ 2, 13, 23, 1_662_803 ].freeze
    PRIME_SMALL = [ 2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37 ].freeze
    PRIME_TRIAL_DIVISORS = begin
      divisors = []
      41.step(10_000, 2) do |candidate|
        composite = PRIME_SMALL.any? { |p| (candidate % p).zero? }
        divisors.each do |p|
          break if composite || p * p > candidate

          composite = true if (candidate % p).zero?
        end
        divisors << candidate unless composite
      end
      divisors.freeze
    end

    def tungsten_int_prime?(n)
      return false if n < 2

      PRIME_SMALL.each { |p| return n == p if (n % p).zero? }
      return true if n < 1681 # no factor <= 37 and below 41^2 => prime

      if n <= 100_000_000
        PRIME_TRIAL_DIVISORS.each do |p|
          break if p * p > n

          return false if (n % p).zero?
        end
        return true
      end

      d = n - 1
      s = 0
      while d.even?
        d >>= 1
        s += 1
      end

      bases =
        if n < 4_759_123_141
          PRIME_MR_BASES_32
        elsif n < 1_122_004_669_633
          PRIME_MR_BASES_1T
        else
          PRIME_MR_BASES
        end
      bases.each do |base|
        a = base % n
        next if a.zero?

        x = a.pow(d, n)
        next if x == 1 || x == n - 1

        composite = true
        (s - 1).times do
          x = x.pow(2, n)
          if x == n - 1
            composite = false
            break
          end
        end
        return false if composite
      end
      # MR-7 is an exact proof through 2^64; above it, confirm with a strong
      # Lucas test -> Baillie-PSW (no known counterexample at any size).
      return true if n <= (1 << 64)

      lucas_strong_prp?(n)
    end

    # Jacobi symbol (a / n) for odd n > 0.
    def tungsten_jacobi(a, n)
      a %= n
      result = 1
      while a != 0
        while a.even?
          a >>= 1
          result = -result if [3, 5].include?(n % 8)
        end
        a, n = n, a # reciprocity swap
        result = -result if a % 4 == 3 && n % 4 == 3
        a %= n
      end
      n == 1 ? result : 0
    end

    # Strong Lucas probable-prime test, Selfridge parameters (D = first of
    # 5, -7, 9, -11, ... with Jacobi(D, n) = -1; P = 1, Q = (1 - D) / 4).
    def lucas_strong_prp?(n)
      d = 5
      loop do
        j = tungsten_jacobi(d, n)
        return false if j.zero? # gcd(d, n) > 1 => composite

        break if j == -1

        d = d.positive? ? -(d + 2) : -(d - 2)
      end
      q = (1 - d) / 4

      m = n + 1 # delta = n - Jacobi(D,n) = n + 1
      s = 0
      while m.even?
        m >>= 1
        s += 1
      end

      # Lucas ladder over the bits of m below the leading 1 (P = 1). Ruby's
      # floored % keeps every residue in [0, n) without sign correction.
      u = 1
      v = 1
      qk = q % n
      (m.bit_length - 2).downto(0) do |i|
        u = u * v % n
        v = (v * v - 2 * qk) % n
        qk = qk * qk % n
        next unless m[i] == 1

        nu = (u + v) % n
        nv = (d * u + v) % n
        nu += n if nu.odd?
        nv += n if nv.odd?
        u = nu / 2 % n
        v = nv / 2 % n
        qk = qk * q % n
      end

      return true if (u % n).zero?

      s.times do
        return true if (v % n).zero?

        v = (v * v - 2 * qk) % n
        qk = qk * qk % n
      end
      false
    end

    PRIMITIVE_METHOD_IDS = {
      "[]" => 1,
      "[]=" => 2,
      "length" => 3,
      "size" => 3,
      "empty?" => 4,
      "first" => 5,
      "last" => 6,
      "push" => 7,
      "pop" => 8,
      "shift" => 9,
      "to_s" => 10,
      "to_i" => 11,
      "to_f" => 12,
      "chr" => 13,
      "prev" => 14,
      "next" => 15,
      "succ" => 15,
      "tetrate" => 16,
      "factorial" => 17,
      "primorial" => 17,
      "prime?" => 18,
      "nextprime" => 19,
      "next_prime" => 19,
      "prevprime" => 20,
      "prev_prime" => 20,
      "chars" => 21,
      "bytes" => 22,
      "starts_with?" => 23,
      "includes?" => 24,
      "replace" => 25,
      "keys" => 26,
      "values" => 27,
      "has_key?" => 28,
      "key?" => 28,
      "slice" => 29,
      "copy" => 30,
      "sort" => 31,
      "sort!" => 32,
      "mergesort!" => 32,
      "shuffle" => 33,
      "shuffle!" => 34,
      "rotate" => 35,
      "rotate!" => 36,
      "join" => 37,
      "ord" => 38,
      "respond_to?" => 39
    }.freeze

    # A surrogate, half of a UTF-16 pair, becomes its three bytes.
    def character(codepoint)
      raise ::RangeError, "#{codepoint} out of char range" unless codepoint.between?(0, 0x10FFFF)

      [codepoint].pack("U")
    end

    def call_primitive_method_from_nodes(recv, name, arg_nodes, block)
      return NO_DIRECT_CALL if block

      pid = PRIMITIVE_METHOD_IDS[name]
      return NO_DIRECT_CALL unless pid

      case pid
      when 1
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless arg

        key = arg.eval_in(self)
        case recv
        when ::Hash
          recv[canonical_hash_key(key)]
        when Runtime::WireRecord
          recv.load(key)
        when ::Array
          key.is_a?(::Range) ? Runtime::SharedArray.slice(recv, key) : recv[key]
        when Runtime::WireSequence, Tungsten::ByteArray
          recv[key]
        when ::String
          text_slice(recv, key)
        else
          NO_DIRECT_CALL
        end
      when 2
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 2

        key = arg_nodes[0].eval_in(self)
        value = arg_nodes[1].eval_in(self)
        case recv
        when ::Hash
          recv[canonical_hash_key(key)] = value
        when Runtime::WireRecord
          recv.store(key, value)
        when Runtime::WireSequence, ::Array, Tungsten::ByteArray
          recv[key] = value
        else
          NO_DIRECT_CALL
        end
      when 3
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        case recv
        when ::String
          recv.bytesize
        when Runtime::WireSequence, ::Array, ::Hash, Tungsten::ByteArray
          recv.length
        else
          NO_DIRECT_CALL
        end
      when 4
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        recv.respond_to?(:empty?) ? recv.empty? : NO_DIRECT_CALL
      when 5
        recv.is_a?(::Array) && no_call_args?(arg_nodes) ? recv.first : NO_DIRECT_CALL
      when 6
        recv.is_a?(::Array) && no_call_args?(arg_nodes) ? recv.last : NO_DIRECT_CALL
      when 7
        return NO_DIRECT_CALL unless recv.is_a?(::Array)

        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len

        case len
        when 0
          recv.push
        when 1
          recv.push(arg_nodes[0].eval_in(self))
        when 2
          recv.push(arg_nodes[0].eval_in(self), arg_nodes[1].eval_in(self))
        when 3
          recv.push(arg_nodes[0].eval_in(self), arg_nodes[1].eval_in(self), arg_nodes[2].eval_in(self))
        end
      when 8
        recv.is_a?(::Array) && no_call_args?(arg_nodes) ? recv.pop : NO_DIRECT_CALL
      when 9
        recv.is_a?(::Array) && no_call_args?(arg_nodes) ? recv.shift : NO_DIRECT_CALL
      when 10
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 0 || len == 1

        if len == 1 && recv.is_a?(::Integer)
          recv.to_s(arg_nodes[0].eval_in(self).to_i)
        elsif len == 0
          recv.nil? ? "" : value_to_s(recv)
        else
          NO_DIRECT_CALL
        end
      when 11
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        Runtime::Builtins.fraction?(recv) ? Runtime::Floats.to_i(recv) : recv.to_i
      when 12
        recv.is_a?(::Integer) && no_call_args?(arg_nodes) ? recv.to_f : NO_DIRECT_CALL
      when 13
        if recv.is_a?(::Integer) && no_call_args?(arg_nodes)
          character(recv)
        else
          NO_DIRECT_CALL
        end
      when 14
        recv.is_a?(::Integer) && no_call_args?(arg_nodes) ? recv - 1 : NO_DIRECT_CALL
      when 15
        recv.is_a?(::Integer) && no_call_args?(arg_nodes) ? recv + 1 : NO_DIRECT_CALL
      when 16
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless recv.is_a?(::Integer) && arg
        height = arg.eval_in(self)
        runtime_error("tetration height must be a nonnegative integer") unless height.is_a?(::Integer) && height >= 0
        runtime_error("tetration base must be a nonnegative integer") if recv.negative?
        return 1 if height.zero? || recv == 1
        return height.even? ? 1 : 0 if recv.zero?

        height.times.reduce(1) { |tower, _| recv ** tower }
      when 17
        return NO_DIRECT_CALL unless recv.is_a?(::Integer) && no_call_args?(arg_nodes)
        runtime_error("Int##{name}: negative receiver") if recv.negative?

        (2..recv).reduce(1) do |acc, item|
          name == "factorial" || tungsten_int_prime?(item) ? acc * item : acc
        end
      when 18
        recv.is_a?(::Integer) && no_call_args?(arg_nodes) ? tungsten_int_prime?(recv) : NO_DIRECT_CALL
      when 19
        recv.is_a?(::Integer) && no_call_args?(arg_nodes) ? tungsten_nextprime(recv) : NO_DIRECT_CALL
      when 20
        recv.is_a?(::Integer) && no_call_args?(arg_nodes) ? tungsten_prevprime(recv) : NO_DIRECT_CALL
      when 21
        recv.is_a?(::String) && no_call_args?(arg_nodes) ? recv.chars : NO_DIRECT_CALL
      when 22
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        case recv
        when Tungsten::Key then recv.bytes
        when Tungsten::ByteArray then recv
        when Tungsten::CharValue then recv.bytes
        when ::String then Tungsten::ByteArray.new(recv.bytes)
        when ::Symbol then Tungsten::ByteArray.new(recv.to_s.bytes)
        else NO_DIRECT_CALL
        end
      when 23
        return NO_DIRECT_CALL unless recv.is_a?(::String)

        arg = one_call_arg_node(arg_nodes)
        arg ? text_starts_with?(recv, [ arg.eval_in(self) ]) : NO_DIRECT_CALL
      when 24
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless arg

        return text_include?(recv, arg.eval_in(self)) if recv.is_a?(::String)

        recv.respond_to?(:include?) ? recv.include?(arg.eval_in(self)) : NO_DIRECT_CALL
      when 25
        return NO_DIRECT_CALL unless recv.is_a?(::String)

        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 2

        pattern = arg_nodes[0].eval_in(self)
        text_replace_all(recv, pattern, arg_nodes[1].eval_in(self))
      when 26
        recv.is_a?(::Hash) && no_call_args?(arg_nodes) ? recv.keys : NO_DIRECT_CALL
      when 27
        recv.is_a?(::Hash) && no_call_args?(arg_nodes) ? recv.values : NO_DIRECT_CALL
      when 28
        return NO_DIRECT_CALL unless recv.is_a?(::Hash)

        arg = one_call_arg_node(arg_nodes)
        arg ? recv.key?(canonical_hash_key(arg.eval_in(self))) : NO_DIRECT_CALL
      when 29
        return NO_DIRECT_CALL unless recv.is_a?(::String)

        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len

        case len
        when 1
          text_slice(recv, arg_nodes[0].eval_in(self))
        when 2
          text_part(recv, arg_nodes[0].eval_in(self), arg_nodes[1].eval_in(self))
        else
          NO_DIRECT_CALL
        end
      when 30
        return NO_DIRECT_CALL unless recv.is_a?(::Array)

        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len

        case len
        when 1
          start = arg_nodes[0].eval_in(self)
          recv.slice(start, recv.length - start.to_i)
        when 2
          recv.slice(arg_nodes[0].eval_in(self), arg_nodes[1].eval_in(self))
        else
          NO_DIRECT_CALL
        end
      when 31
        if recv.is_a?(::Array) && no_call_args?(arg_nodes)
          Runtime::Builtins.array_mergesort_copy(recv)
        else
          NO_DIRECT_CALL
        end
      when 32
        if recv.is_a?(::Array) && no_call_args?(arg_nodes)
          Runtime::Builtins.array_mergesort_in_place!(recv)
        else
          NO_DIRECT_CALL
        end
      when 33
        return NO_DIRECT_CALL unless recv.is_a?(::Array)

        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len

        case len
        when 0
          Runtime::Builtins.array_shuffle_copy(recv)
        when 1
          return NO_DIRECT_CALL if arg_nodes[0].is_a?(Tungsten::AST::HashLiteral)

          indexes = arg_nodes[0].eval_in(self)
          indexes.is_a?(::Hash) ? NO_DIRECT_CALL : Runtime::Builtins.array_gather(recv, indexes)
        else
          NO_DIRECT_CALL
        end
      when 34
        if recv.is_a?(::Array) && no_call_args?(arg_nodes)
          Runtime::Builtins.array_shuffle_in_place!(recv)
        else
          NO_DIRECT_CALL
        end
      when 35
        return NO_DIRECT_CALL unless recv.is_a?(::Array)

        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 0 || len == 1

        Runtime::Builtins.array_rotate_copy(recv, len == 0 ? 1 : arg_nodes[0].eval_in(self))
      when 36
        return NO_DIRECT_CALL unless recv.is_a?(::Array)

        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 0 || len == 1

        Runtime::Builtins.array_rotate_in_place!(recv, len == 0 ? 1 : arg_nodes[0].eval_in(self))
      when 37
        return NO_DIRECT_CALL unless recv.is_a?(::Array)

        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 0 || len == 1

        join_values(recv, len == 0 ? "" : arg_nodes[0].eval_in(self))
      when 38
        if (recv.is_a?(::String) || recv.is_a?(Tungsten::CharValue)) && no_call_args?(arg_nodes)
          recv.ord
        else
          NO_DIRECT_CALL
        end
      when 39
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless arg

        value_responds?(recv, arg.eval_in(self).to_s)
      else
        NO_DIRECT_CALL
      end
    end

    def call_self_hosted_parser_intrinsic_from_nodes(recv, method, arg_nodes)
      owner = method.defining_class&.name
      call_self_hosted_intrinsic_by_name(recv, owner, method.name, arg_nodes)
    end

    def call_self_hosted_intrinsic_by_name(recv, owner, name, arg_nodes)
      return call_self_hosted_lexer_intrinsic_from_nodes(recv, name, arg_nodes) if owner == "Lexer"
      return NO_DIRECT_CALL unless owner == "Parser"

      # Like the lexer intrinsic, these parser fast paths predate the packed
      # token migration: they read materialized token hashes from @tokens
      # (sync_current does @tokens[@pos]), but the parser now consumes the
      # packed i64 stream and has no @tokens. Every method parser.w actually
      # calls (sync_current / advance / skip_* / expect_method_name) is defined
      # in parser.w against the packed stream; the intrinsic-only arms
      # (current / peek / at? / at_any? / match? / expect) are dead (parser.w
      # never calls them). Fall back to parser.w's real methods.
      return NO_DIRECT_CALL

      ivars = recv.instance_vars
      case name
      when "current"
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        ivars["@current_token"]
      when "sync_current"
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        sync_self_hosted_parser_current_token(ivars)
      when "advance"
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        pos = ivars["@pos"]
        token_count = ivars["@token_count"]
        return ivars["@eof_token"] if pos >= token_count

        tok = ivars["@current_token"]
        ivars["@pos"] = pos + 1
        sync_self_hosted_parser_current_token(ivars)
        tok
      when "peek"
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 0 || len == 1

        offset = len == 0 ? 1 : direct_arg_value(arg_nodes[0])
        idx = ivars["@pos"] + offset
        idx < ivars["@token_count"] ? ivars["@tokens"][idx] : ivars["@eof_token"]
      when "at?"
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 1 || len == 2

        return false unless ivars["@current_type"] == direct_arg_value(arg_nodes[0])
        return true if len == 1

        ivars["@current_value"] == direct_arg_value(arg_nodes[1])
      when "at_any?"
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless arg

        direct_arg_value(arg).include?(ivars["@current_type"])
      when "match?"
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 1 || len == 2

        return false unless ivars["@current_type"] == direct_arg_value(arg_nodes[0])
        return false if len == 2 && ivars["@current_value"] != direct_arg_value(arg_nodes[1])

        ivars["@pos"] += 1
        sync_self_hosted_parser_current_token(ivars)
        true
      when "expect"
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 1 || len == 2

        tok = ivars["@current_token"]
        return NO_DIRECT_CALL unless ivars["@current_type"] == direct_arg_value(arg_nodes[0])
        return NO_DIRECT_CALL if len == 2 && ivars["@current_value"] != direct_arg_value(arg_nodes[1])

        ivars["@pos"] += 1
        sync_self_hosted_parser_current_token(ivars)
        tok
      when "expect_method_name"
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        tok = ivars["@current_token"]
        type = ivars["@current_type"]
        return NO_DIRECT_CALL unless type == :ID || type == :KEYWORD

        ivars["@pos"] += 1
        sync_self_hosted_parser_current_token(ivars)
        tok
      when "skip_newlines"
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        skip_self_hosted_parser_tokens(ivars, :NEWLINE, nil, :TYPE_HINT)
      when "skip_statement_end"
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        skip_self_hosted_parser_tokens(ivars, :NEWLINE, :SEMICOLON, :TYPE_HINT)
      when "skip_block_whitespace"
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        skip_self_hosted_parser_tokens(ivars, :NEWLINE, :SEMICOLON, :INDENT, :DEDENT)
      else
        NO_DIRECT_CALL
      end
    end

    def call_self_hosted_lexer_intrinsic_from_nodes(recv, name, arg_nodes)
      # These fast paths were written for an older Lexer that materialized
      # token hashes into an @tokens array. The lexer now emits a packed i64
      # token stream (@packed_tokens + a parallel @values array) and has no
      # @tokens — so the intrinsics are stale and would push onto a nil
      # @tokens. lexer.w defines real implementations of every method these
      # intercepted (build_line_index/push_token/emit_at/materialize_*/…), so
      # fall back to running them. (Re-introduce packed-aware intrinsics here
      # if interpreter bootstrap speed needs it.)
      return NO_DIRECT_CALL

      ivars = recv.instance_vars

      case name
      when "build_line_index"
        return NO_DIRECT_CALL unless no_call_args?(arg_nodes)

        chars = ivars["@chars"]
        char_count = ivars["@char_count"]
        line_at = []
        col_at = []
        line = 1
        col = 1
        i = 0
        while i < char_count
          line_at << line
          col_at << col
          if chars[i] == "\n"
            line += 1
            col = 1
          else
            col += 1
          end
          i += 1
        end
        line_at << line
        col_at << col
        ivars["@line_at"] = line_at
        ivars["@col_at"] = col_at
        nil
      when "packed_type_id"
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless arg

        (direct_arg_value(arg) >> 40) & 0x3F
      when "packed_offset"
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless arg

        (direct_arg_value(arg) >> 4) & 0xFFFFFF
      when "packed_length"
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless arg

        (direct_arg_value(arg) >> 28) & 0xFFF
      when "slice_chars"
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 2

        off = direct_arg_value(arg_nodes[0])
        count = direct_arg_value(arg_nodes[1])
        source = ivars["@source"]
        source.slice(off, count) || ""
      when "reset_scan_position"
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless arg

        off = direct_arg_value(arg)
        ivars["@pos"] = off
        ivars["@line"] = ivars["@line_at"][off]
        ivars["@col"] = ivars["@col_at"][off]
        nil
      when "push_token"
        arg = one_call_arg_node(arg_nodes)
        return NO_DIRECT_CALL unless arg

        push_self_hosted_lexer_token(ivars, direct_arg_value(arg))
      when "emit_at"
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 3

        type = direct_arg_value(arg_nodes[0])
        value = direct_arg_value(arg_nodes[1])
        off = direct_arg_value(arg_nodes[2])
        push_self_hosted_lexer_token(
          ivars,
          { type: type, value: value, line: ivars["@line_at"][off], col: ivars["@col_at"][off], file: ivars["@file"] }
        )
      when "materialize_id"
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 2

        materialize_self_hosted_lexer_id(ivars, direct_arg_value(arg_nodes[0]), direct_arg_value(arg_nodes[1]))
      when "materialize_op"
        len = small_arg_length_without_splat(arg_nodes)
        return NO_DIRECT_CALL unless len == 2

        materialize_self_hosted_lexer_op(ivars, direct_arg_value(arg_nodes[0]), direct_arg_value(arg_nodes[1]))
      else
        NO_DIRECT_CALL
      end
    end

    def push_self_hosted_lexer_token(ivars, tok)
      ivars["@tokens"].push(tok)
      ivars["@token_count"] += 1
      ivars["@last_token"] = tok
      type = hash_indifferent_get(tok, :type)
      ivars["@last_token_type"] = type
      ivars["@regex_capture_scope"] = true if type == :REGEX
      ivars["@regex_capture_scope"] = false if type == :NEWLINE || type == :SEMICOLON
      nil
    end

    def emit_self_hosted_lexer_token(ivars, type, value, off)
      push_self_hosted_lexer_token(
        ivars,
        { type: type, value: value, line: ivars["@line_at"][off], col: ivars["@col_at"][off], file: ivars["@file"] }
      )
    end

    def materialize_self_hosted_lexer_id(ivars, raw, off)
      if raw.start_with?("$")
        return emit_self_hosted_lexer_token(ivars, :GLOBAL, raw, off)
      end
      return NO_DIRECT_CALL if raw.start_with?("u0x") && raw.length == 19

      if raw == "and"
        emit_self_hosted_lexer_token(ivars, :AND, raw, off)
      elsif raw == "or"
        emit_self_hosted_lexer_token(ivars, :OR, raw, off)
      elsif TUNGSTEN_KEYWORDS[raw] || self_hosted_contextual_keyword_at?(ivars, raw, off)
        emit_self_hosted_lexer_token(ivars, :KEYWORD, raw, off)
      elsif TUNGSTEN_TYPE_NAME_WORDS[raw]
        emit_self_hosted_lexer_token(ivars, :TYPE, raw, off)
      else
        emit_self_hosted_lexer_token(ivars, :ID, raw, off)
      end
    end

    # Mirrors contextual_keyword_at? in
    # languages/tungsten/lexers/regex_helpers.w: `go`, `fn` and `on` are
    # keywords only where their grammar applies (see ContextualKeywords in
    # lexer.rb for `fn`/`on`); `go` only before `->`. None after `.`/`&.`.
    def self_hosted_contextual_keyword_at?(ivars, raw, off)
      return false unless raw == "go" || raw == "fn" || raw == "on"

      last_type = ivars["@last_token_type"]
      return false if last_type == :DOT || last_type == :SAFE_NAV

      source = ivars["@source"]
      start = source[0, off].bytesize
      finish = start + 2
      if raw == "go"
        pos = ContextualKeywords.skip_blanks(source, finish)
        return source.byteslice(pos, 2) == "->"
      end
      statement_start = last_type.nil? || %i[NEWLINE INDENT DEDENT SEMICOLON].include?(last_type)
      ContextualKeywords.keyword_at?(raw, source, start, finish, statement_start)
    end

    def materialize_self_hosted_lexer_op(ivars, raw, off)
      if raw == "->" || raw.start_with?("->/")
        type = raw.start_with?("->/") ? :LAMBDA_ARITY : :ARROW
        return emit_self_hosted_lexer_token(ivars, type, raw, off)
      end

      last_type = ivars["@last_token_type"]
      if raw == "<<"
        type = LEXER_VALUE_TOKEN_TYPES[last_type] ? :LSHIFT : :PUTS_OP
        return emit_self_hosted_lexer_token(ivars, type, raw, off)
      end
      if raw == "+"
        type = LEXER_VALUE_TOKEN_TYPES[last_type] ? :PLUS : :CLASS_DEF
        return emit_self_hosted_lexer_token(ivars, type, raw, off)
      end
      if raw == "/" && !LEXER_VALUE_TOKEN_TYPES[last_type]
        lc = ivars["@lc"]
        if off + 1 < ivars["@char_count"] && (lc[off + 1] & 64) != 0
          return emit_self_hosted_lexer_token(ivars, :MAP, raw, off)
        end
      end

      type = LEXER_OP_TYPES[raw]
      return NO_DIRECT_CALL unless type

      emit_self_hosted_lexer_token(ivars, type, raw, off)
    end

    def sync_self_hosted_parser_current_token(ivars)
      if ivars["@pos"] < ivars["@token_count"]
        tok = ivars["@tokens"][ivars["@pos"]]
        ivars["@current_token"] = tok
        ivars["@current_type"] = hash_indifferent_get(tok, :type)
        ivars["@current_value"] = hash_indifferent_get(tok, :value)
        return tok
      end

      tok = ivars["@eof_token"]
      ivars["@current_token"] = tok
      ivars["@current_type"] = :EOF
      ivars["@current_value"] = nil
      tok
    end

    def skip_self_hosted_parser_tokens(ivars, type0, type1, type2, type3 = nil)
      loop do
        type = ivars["@current_type"]
        break unless type == type0 || type == type1 || type == type2 || type == type3

        if type == :TYPE_HINT
          ivars["@pending_type_hints"].push(ivars["@current_value"])
        end
        ivars["@pos"] += 1
        sync_self_hosted_parser_current_token(ivars)
      end
      nil
    end

    BUILTIN_METHOD_IDS = {
      "to_s" => 1,
      "class" => 2,
      "class_name" => 3,
      "nil?" => 4,
      "itself" => 5,
      "is_a?" => 6,
      "respond_to?" => 7,
      "hash" => 8
    }.freeze

    def call_builtin_from_nodes(recv, name, arg_nodes)
      bid = BUILTIN_METHOD_IDS[name]
      return NO_DIRECT_CALL unless bid

      len = small_arg_length_without_splat(arg_nodes)
      return NO_DIRECT_CALL unless len

      case bid
      when 1
        len == 0 ? recv.to_s : NO_DIRECT_CALL
      when 2
        len == 0 ? class_object_for(recv) : NO_DIRECT_CALL
      when 3
        len == 0 ? class_object_for(recv).name : NO_DIRECT_CALL
      when 4
        len == 0 ? false : NO_DIRECT_CALL
      when 5
        len == 0 ? recv : NO_DIRECT_CALL
      when 6
        return NO_DIRECT_CALL unless len == 1

        tungsten_is_a?(recv, arg_nodes[0].eval_in(self))
      when 7
        return NO_DIRECT_CALL unless len == 1

        value_responds?(recv, arg_nodes[0].eval_in(self).to_s)
      when 8
        len == 0 ? recv.hash : NO_DIRECT_CALL
      else
        NO_DIRECT_CALL
      end
    end

    def call_ruby_method_from_nodes(recv, name, arg_nodes, block)
      return NO_DIRECT_CALL if hidden_ruby_object_method?(name)

      arg_nodes = arg_nodes[0...-1] if missing_block_argument?(arg_nodes)
      len = small_arg_length_without_splat(arg_nodes)
      return NO_DIRECT_CALL unless len

      case len
      when 0
        return recv.public_send(name) { |*bargs| invoke_block(block, bargs) } if block

        without_enumerator(recv.public_send(name))
      when 1
        arg0 = arg_nodes[0].eval_in(self)
        return send_with_lambda(recv, name, [], arg0) if !block && block_value?(arg0)

        return recv.public_send(name, arg0) { |*bargs| invoke_block(block, bargs) } if block

        without_enumerator(recv.public_send(name, arg0))
      when 2
        arg0 = arg_nodes[0].eval_in(self)
        arg1 = arg_nodes[1].eval_in(self)
        if block
          recv.public_send(name, arg0, arg1) { |*bargs| invoke_block(block, bargs) }
        elsif block_value?(arg1)
          send_with_lambda(recv, name, [ arg0 ], arg1)
        else
          without_enumerator(recv.public_send(name, arg0, arg1))
        end
      when 3
        arg0 = arg_nodes[0].eval_in(self)
        arg1 = arg_nodes[1].eval_in(self)
        arg2 = arg_nodes[2].eval_in(self)
        if block
          recv.public_send(name, arg0, arg1, arg2) { |*bargs| invoke_block(block, bargs) }
        elsif block_value?(arg2)
          send_with_lambda(recv, name, [ arg0, arg1 ], arg2)
        else
          without_enumerator(recv.public_send(name, arg0, arg1, arg2))
        end
      end
    end

    # `list.group_by(-> (x) x % 2)`: a lambda in last place is the block, and
    # so is the block that `list.map(&block)` hands on.
    def send_with_lambda(recv, name, args, lambda)
      recv.public_send(name, *args) { |*values| call_block_value(lambda, values) }
    end

    def block_value?(value)
      value.is_a?(AST::Def) || value.is_a?(AST::Block)
    end

    def call_block_value(block, values)
      block.is_a?(AST::Def) ? call_lambda_with_values(block, values) : invoke_block(block, values)
    end

    # `list.map(&block)` where `block` is nil is `list.map`.
    def missing_block_argument?(arg_nodes)
      passed = arg_nodes&.last
      passed.is_a?(AST::Call) && passed.name == "&" && passed.obj.nil? && passed.args[0].eval_in(self).nil?
    end

    def hidden_ruby_object_method?(name)
      HIDDEN_RUBY_OBJECT_METHODS.key?(name.to_s)
    end

    # `Tag(...)` where the object at hand has a method called Tag.
    def method_hides_class?(node, name)
      owner = @self_stack.last
      case owner
      when Runtime::WObject then resolve_w_method(node, owner.w_class, name)
      when Runtime::WClass then owner.lookup_class_method(name.to_s, argc: (node.args || EMPTY_ARGS).size)
      end
    end

    def instantiate_from_nodes(w_class, arg_nodes, block = nil)
      referenced_class(w_class)
      return Rational(*evaluate_args(arg_nodes)) if w_class.name == "Rational"

      check_superclass(w_class) if w_class.awaited_superclass
      argc = (arg_nodes || EMPTY_ARGS).size
      class_ctor = w_class.lookup_class_method("new", argc: argc)
      if class_ctor
        return call_w_method_from_nodes(w_class, class_ctor, arg_nodes, block)
      end

      obj = Runtime::WObject.new(w_class)
      constructor = w_class.lookup_method("new", argc: argc)
      call_w_method_from_nodes(obj, constructor, arg_nodes, block) if constructor
      obj
    end

    def tungsten_nextprime(n)
      return 2 if n < 2
      return 3 if n == 2
      cand = (n + 1) | 1
      cand += 2 until tungsten_int_prime?(cand)
      cand
    end

    def tungsten_prevprime(n)
      raise Tungsten::DomainError, "prevprime requires argument > 2" if n <= 2
      return 2 if n == 3
      cand = (n - 1) | 1
      cand -= 2 if cand >= n
      cand -= 2 while cand >= 3 && !tungsten_int_prime?(cand)
      cand
    end

    def tungsten_factorial(n)
      raise Tungsten::DomainError, "factorial of negative number" if n < 0
      return 1 if n <= 1
      (2..n).reduce(1, :*)
    end

    def tungsten_primorial(n)
      raise Tungsten::DomainError, "primorial of negative number" if n < 0
      return 1 if n < 2
      (2..n).reduce(1) { |acc, item| tungsten_int_prime?(item) ? acc * item : acc }
    end

    def interpreted_value_bits(value)
      case value
      when Tungsten::CharValue
        Tungsten::CharValue.packed_bits(value.codepoint)
      when String, Symbol
        bytes = value.to_s
        tag = (-7 << 48) | (value.is_a?(Symbol) ? 1 : 0)
        # Strings of 0-5 bytes are inline. For longer strings the host only
        # needs an identity token. Byte loads use the managed string itself.
        return tag | ((value.object_id << 4) & 0xFFFF_FFFF_FFF0) | 12 if bytes.bytesize > 5

        bits = tag | (bytes.bytesize << 1)
        bytes.each_byte.with_index { |b, i| bits |= b << (4 + 8 * i) }
        bits
      when Runtime::WObject, Runtime::WClass, Array, Hash
        value.object_id
      else
        value
      end
    end

    def dispatch_interpreted_ccall(args, node = nil)
      runtime_error("ccall requires a runtime function name", node: node) if args.empty?
      cname = args[0].to_s
      compiler_result = dispatch_compiler_ccall(cname, args)
      return compiler_result unless compiler_result.equal?(COMPILER_CCALL_MISS)

      case cname
      when "w_array_view"
        runtime_error("w_array_view expects array, start, count", node: node) unless args.size == 4
        Runtime::SharedArray.view(args[1], args[2], args[3])
      when "w_value_free_w"
        runtime_error("w_value_free_w expects one value", node: node) unless args.size == 2
        # Native disposal is a lifetime hint. Ruby environments and containers
        # retain their references and Ruby's collector owns the backing values.
        0
      when "w_date_new_w"
        runtime_error("w_date_new_w expects seven fields", node: node) unless args.size == 8
        Date.new(args[1], args[2], args[3], args[4], args[5], args[6], args[7])
      when "w_date_parse"
        runtime_error("w_date_parse expects one string", node: node) unless args.size == 2
        Date.parse(args[1].to_s)
      when "w_date_today"
        runtime_error("w_date_today expects no arguments", node: node) unless args.size == 1
        Date.today
      when "w_num_to_float"
        args[1].to_f
      when "w_text_argument"
        text_argument(args[1])
      when "w_decimal_round"
        Runtime::Floats.round(args[1], args[2])
      when "w_float_to_int"
        Runtime::Floats.to_i(args[1])
      when "w_decimal_to_int"
        number = Runtime::Floats.finite!(args[1])
        case args[2]
        when 0 then number.to_i
        when -1 then number.floor
        when 1 then number.ceil
        else number.round
        end
      when "w_bigint_gcd"
        args[1].gcd(args[2])
      when "w_bigint_lcm"
        args[1].lcm(args[2])
      when "bigint_powmod_any"
        args[1].modpow(args[2], args[3])
      when "w_bigint_prime_q"
        tungsten_int_prime?(args[1])
      when "bigint_isqrt_any"
        args[1].isqrt
      when "w_bigint_shl", "w_bit_shl"
        args[1] << args[2]
      when "w_bigint_shr", "w_bit_shr"
        args[1] >> args[2]
      when "w_bigint_divmod"
        args[1].fdivmod(args[2])
      when "w_bigint_tdiv"
        args[1].tdiv(args[2])
      when "w_bigint_tmod"
        args[1].tmod(args[2])
      when "w_bigint_tdivmod"
        args[1].tdivmod(args[2])
      when "w_bigint_fdiv"
        args[1].fdiv(args[2])
      when "w_bigint_fmod"
        args[1].fmod(args[2])
      when "w_bigint_fdivmod"
        args[1].fdivmod(args[2])
      when "w_bigint_cdiv"
        args[1].cdiv(args[2])
      when "w_bigint_cmod"
        args[1].cmod(args[2])
      when "w_bigint_cdivmod"
        args[1].cdivmod(args[2])
      when "w_bigint_divexact"
        args[1].divexact(args[2])
      when "w_bigint_divisible_p"
        args[1].divisible?(args[2])
      when "w_bigint_congruent_p"
        args[1].congruent?(args[2], args[3])
      when "w_bigint_isqrt_rem"
        args[1].isqrt_rem
      when "w_bigint_iroot"
        args[1].iroot(args[2])
      when "w_bigint_iroot_rem"
        args[1].iroot_rem(args[2])
      when "w_bigint_perfect_square_p"
        args[1].perfect_square?
      when "w_bigint_perfect_power_p"
        args[1].perfect_power?
      when "w_bigint_gcdext"
        args[1].gcdext(args[2])
      when "w_bigint_invmod"
        args[1].invmod(args[2])
      when "w_bigint_jacobi"
        args[1].jacobi(args[2])
      when "w_bigint_kronecker"
        args[1].kronecker(args[2])
      when "w_bigint_nextprime"
        tungsten_nextprime(args[1])
      when "w_bigint_prevprime"
        tungsten_prevprime(args[1])
      when "w_bigint_remove"
        args[1].remove_factor(args[2])
      when "w_bigint_fac_ui"
        tungsten_factorial(args[1])
      when "w_bigint_2fac_ui"
        args[1].double_factorial
      when "w_bigint_mfac_uiui"
        args[1].multifactorial(args[2])
      when "w_bigint_primorial_ui"
        tungsten_primorial(args[1])
      when "w_bigint_bin_ui"
        args[1].binomial(args[2])
      when "w_bigint_fib_ui"
        args[1].fib
      when "w_bigint_fib2_ui"
        args[1].fib2
      when "w_bigint_lucnum_ui"
        args[1].lucas
      when "w_bigint_lucnum2_ui"
        args[1].lucas2
      when "w_bigint_bit_length"
        args[1].bit_length
      when "w_bigint_sizeinbase"
        args[1].sizeinbase(args[2])
      when "w_bigint_popcount"
        args[1].popcount
      when "w_bigint_hamdist"
        args[1].hamdist(args[2])
      when "w_bigint_scan1"
        args[1].scan1(args[2])
      when "w_bigint_scan0"
        args[1].scan0(args[2])
      when "w_bigint_trailing_zeros"
        args[1].trailing_zeros
      when "w_bigint_tstbit"
        args[1].tstbit(args[2])
      when "w_bigint_bit_set_p"
        args[1].bit_set?(args[2])
      when "w_bigint_setbit"
        args[1].setbit(args[2])
      when "w_bigint_clrbit"
        args[1].clrbit(args[2])
      when "w_bigint_combit"
        args[1].combit(args[2])
      when "w_bigint_cmpabs"
        args[1].cmpabs(args[2])
      when "w_bigint_to_bytes"
        args[1].to_bytes(args[2])
      when "w_bigint_from_bytes"
        Integer.from_bytes(args[1], args[2])
      # UDPSocket (core/udp_socket.w): the handle is a Ruby UDPSocket here.
      when *UDP_CCALLS
        dispatch_udp_ccall(cname, args, node)
      when "__w_capture", "__w_system", "__w_read_file", "__w_read_file_bytes", "__w_file_size",
           "__w_file_mtime_ns", "__w_file_read_dir", "__w_write_file"
        name = cname == "__w_file_read_dir" ? "read_dir" : cname.delete_prefix("__w_")
        begin
          result = invoke_builtin(@builtins.fetch(name), nil, args.drop(1), nil)
          name == "write_file" ? true : result
        rescue SystemCallError
          name == "write_file" ? false : nil
        end
      # FileHandle (core/file.w): the handle is a Ruby IO here.
      when "__w_file_handle_open"
        begin
          ::File.open(Runtime::Builtins.path_string(args[1]), args[2].to_s)
        rescue SystemCallError
          nil
        end
      when "__w_file_handle_write"
        case args[2]
        when String then args[1].write(args[2])
        when U8Array then args[1].write(args[2].pack("C*"))
        when Tungsten::ByteArray then args[1].write(args[2].bytes.pack("C*"))
        end
      when "__w_file_handle_read"
        args[2].nil? ? args[1].read : args[1].read(args[2].to_i)
      when "__w_file_handle_gets"
        line = args[1].gets
        line && args[2] ? line.chomp : line
      when "__w_file_handle_flush"
        args[1].flush
        true
      when "__w_file_handle_close"
        args[1].close
        true
      when "__w_file_handle_seek"
        args[1].seek(args[2].to_i, args[3].to_i).zero?
      when "__w_file_handle_tell"
        args[1].tell
      when "__w_file_handle_eof"
        args[1].eof?
      when "w_string_data_ptr"
        args[1].to_s
      when "w_string_is_ascii"
        args[1].to_s.ascii_only? ? 1 : 0
      when "w_u8_live_data_ptr"
        args[1]
      when "w_string_from_codes"
        args[1].slice(args[2], args[3]).map { |word| (word >> 25) & 0x1F_FFFF }.pack("U*")
      when "w_string_bytes_view"
        U8Array.new(args[1].to_s.bytes)
      when "w_string_from_byte_array"
        b = args[1]
        bytes = b.is_a?(Tungsten::ByteArray) ? b.bytes : b.to_a
        bytes.pack("C*").force_encoding(Encoding::UTF_8)
      when "w_char_new", "w_box_char"
        v = args[1]
        v.is_a?(Tungsten::CharValue) ? v : Tungsten::CharValue.new(v.to_i)
      when "w_string_grapheme_next"
        str = args[1].to_s
        byte_pos = args[2].to_i
        if byte_pos >= str.bytesize
          str.bytesize
        else
          rest = str.byteslice(byte_pos..-1)
          cluster = rest ? rest.each_grapheme_cluster.first : nil
          byte_pos + (cluster ? cluster.bytesize : 1)
        end
      when "w_string_normalize"
        str = args[1].to_s
        form = %i[nfc nfd nfkc nfkd][args[2].to_i] || :nfc
        str.unicode_normalize(form)
      else
        runtime_error("undefined method 'ccall' (#{cname})", node: node, length: 5)
      end
    end

    def bind_exact_small_args_from_nodes(env, params, arg_nodes, splat_index, memo)
      return false if memo || splat_index

      arg_len = arg_nodes ? arg_nodes.length : 0
      return false unless arg_len == params.length && arg_len <= 3

      case arg_len
      when 0
        true
      when 1
        param0 = params[0]
        arg0 = arg_nodes[0]
        return false if param0.default || arg0.is_a?(Tungsten::AST::Splat)

        env.slot_values[0] = arg0.eval_in(self)
        true
      when 2
        param0 = params[0]
        param1 = params[1]
        arg0 = arg_nodes[0]
        arg1 = arg_nodes[1]
        return false if param0.default || param1.default
        return false if arg0.is_a?(Tungsten::AST::Splat) || arg1.is_a?(Tungsten::AST::Splat)

        slots = env.slot_values
        slots[0] = arg0.eval_in(self)
        slots[1] = arg1.eval_in(self)
        true
      when 3
        param0 = params[0]
        param1 = params[1]
        param2 = params[2]
        arg0 = arg_nodes[0]
        arg1 = arg_nodes[1]
        arg2 = arg_nodes[2]
        return false if param0.default || param1.default || param2.default
        return false if arg0.is_a?(Tungsten::AST::Splat) || arg1.is_a?(Tungsten::AST::Splat) || arg2.is_a?(Tungsten::AST::Splat)

        slots = env.slot_values
        slots[0] = arg0.eval_in(self)
        slots[1] = arg1.eval_in(self)
        slots[2] = arg2.eval_in(self)
        true
      else
        false
      end
    end

    def new_param_env(parent, params, owner, barrier: false)
      slot_names = cached_param_slot_names(owner, params)
      return Environment.new(parent, barrier:) if slot_names.empty?

      Environment.new(parent, barrier:, slot_names:, undefined_from: params.length)
    end

    def new_free_var_env(parent, block, free_vars)
      return Environment.new(parent) if free_vars.empty?

      Environment.new(parent, slot_names: cached_free_var_slot_names(block, free_vars))
    end

    def cached_param_slot_names(owner, params)
      tmpl = owner.slot_names_template
      return tmpl if tmpl

      slot_names = {}
      i = 0
      while i < params.length
        slot_names[params[i].name] = i
        i += 1
      end
      # A block is a child scope, not a method barrier. Assignments to names
      # already present in its captured frame must therefore write through
      # Environment#set instead of being shadowed by preallocated slots.
      # Explicit block parameters still own local slots. Methods/functions
      # retain eager local-slot collection because their barrier owns every
      # local assignment.
      collect_local_slot_names(callable_body(owner), slot_names) unless owner.is_a?(AST::Block)
      slot_names.freeze
      owner.slot_names_template = slot_names
    end

    def callable_body(owner)
      owner.respond_to?(:body) ? owner.body : nil
    end

    def collect_local_slot_names(node, slot_names)
      return unless node

      case node
      when AST::Assign
        collect_assign_target_slot_names(node.name, slot_names)
        collect_local_slot_names(node.value, slot_names)
      when AST::AssignOp
        # `x += y` requires `x` to already exist; do not pre-allocate a local
        # slot here, or it shadows captured outer vars in lambdas/methods.
        collect_local_slot_names(node.value, slot_names)
      when AST::With
        node.bindings.each do |var, expr|
          collect_assign_target_slot_names(var, slot_names)
          collect_local_slot_names(expr, slot_names)
        end
        collect_local_slot_names(node.body, slot_names)
      when AST::Def, AST::Fn
        add_local_slot_name(node.name, slot_names) if node.name
      when AST::Block, AST::ClassDef, AST::ModuleDef, AST::TraitDef
        nil
      else
        node.children { |child| collect_local_slot_names(child, slot_names) }
      end
    end

    def collect_assign_target_slot_names(target, slot_names)
      case target
      when AST::Var
        add_local_slot_name(target.name, slot_names) unless target.constant?
      when AST::Splat
        collect_assign_target_slot_names(target.exp, slot_names)
      when AST::ArrayLiteral
        target.list.each { |entry| collect_assign_target_slot_names(entry, slot_names) }
      end
    end

    def add_local_slot_name(name, slot_names)
      name = name.to_s
      slot_names[name] = slot_names.size unless slot_names.key?(name)
    end

    def cached_free_var_slot_names(block, free_vars)
      return EMPTY_SLOT_NAMES if free_vars.empty?

      tmpl = block.free_var_slot_names_template
      return tmpl if tmpl

      slot_names = {}
      i = 0
      while i < free_vars.length
        slot_names[free_vars[i]] = i
        i += 1
      end
      slot_names.freeze
      block.free_var_slot_names_template = slot_names
    end

    def execute_callable_body(func, env, block)
      # Arguments are evaluated on the caller. The body resolves bare
      # methods and instance variables on its lexical receiver.
      @self_stack.push(func.closure_self)
      execute_bound_callable(func, env, block || func.closure_block)
    ensure
      @self_stack.pop
    end

    def execute_bound_callable(func, env, block)
      old_env = @env
      old_block = @current_block
      @env = env
      @current_block = block

      body = func.body

      # The bytecode VM is still experimental and is slower than the tree
      # walker for common numeric loops, so keep it opt-in while tuning.
      if BYTECODE_ENABLED
        if !block && !func.instance_variable_get(:@bc_checked)
          func.instance_variable_set(:@bc_checked, true)
          bc = Bytecode::Compiler.new(func.args || EMPTY_ARGS).compile(body)
          func.instance_variable_set(:@bytecode, bc) if bc
        end

        bc = func.instance_variable_get(:@bytecode)
        if bc
          begin
            return with_profile_callable(func) { (@bc_vm ||= Bytecode::VM.new(self)).execute(bc, env) }
          rescue => _e
            # Bytecode execution failed (e.g. unsupported op hit) — fall through to tree-walker
            func.instance_variable_set(:@bytecode, nil)
          ensure
            @current_block = old_block
            @env = old_env
          end
        end
      end

      hr = func.has_return
      if hr.nil?
        hr = Interpreter.body_has_return?(body)
        func.has_return = hr
      end
      begin
        func.exit_flags = Interpreter.exit_flags(body) if func.exit_flags == -1
        if func.exit_flags != 0
          return execute_lambda_body(func, env) if func.name.nil?

          catch(env) { refuse_stray_transfers { body.eval_in(self) } }
        elsif @profile_enabled
          with_profile_callable(func) do
            hr ? catch(env) { body.eval_in(self) } : body.eval_in(self)
          end
        else
          hr ? catch(env) { body.eval_in(self) } : body.eval_in(self)
        end
      ensure
        @current_block = old_block
        @env = old_env
      end
    end

    def coerce_machine_param_value(val, pt_name)
      return val unless val.is_a?(Integer)

      case pt_name
      when "u8" then val & 0xFF
      when "i8"
        v = val & 0xFF
        v >= 0x80 ? v - 0x100 : v
      when "u16" then val & 0xFFFF
      when "i16"
        v = val & 0xFFFF
        v >= 0x8000 ? v - 0x10000 : v
      when "u32" then val & 0xFFFFFFFF
      when "i32"
        v = val & 0xFFFFFFFF
        v >= 0x80000000 ? v - 0x100000000 : v
      when "u64" then val & 0xFFFFFFFFFFFFFFFF
      when "i64"
        v = val & 0xFFFFFFFFFFFFFFFF
        v >= 0x8000000000000000 ? v - 0x10000000000000000 : v
      when "u128" then val & ((1 << 128) - 1)
      when "i128"
        v = val & ((1 << 128) - 1)
        v >= (1 << 127) ? v - (1 << 128) : v
      else
        val
      end
    end

    # Binds `&block`, and answers the arguments that are left and the block that
    # `yield` runs. One argument more than the parameters takes the block's
    # place. If it is no block, only calling it is an error.
    def bind_block_param(env, block_param, params, args, splat_index, block)
      value = block
      if !block && args.size > params.size && (splat_index.nil? || args.last.is_a?(AST::Def))
        value = args.last
        args = args[0...-1]
        block = value if block_value?(value)
      end
      env.set(block_param.name.to_s, value) unless block_param.name.to_s == "&"
      [args, block]
    end

    def bind_params(env, params, args, splat_index, param_types, receiver)
      len = params.size
      if splat_index
        i = 0
        while i < len
          param = params[i]
          if i < splat_index
            val = args[i]
          elsif i == splat_index
            splat_count = [args.size - len + 1, 0].max
            val = args[i, splat_count]
          else
            val = args[args.size - len + i]
          end
          val = default_argument(env, param, receiver) if val.nil? && param.default
          val = coerce_machine_param_value(val, param_types[i].to_s) if param_types && i < param_types.size
          env.set_slot(i, val)
          i += 1
        end
      else
        i = 0
        while i < len
          param = params[i]
          val = args[i]
          if val.nil? && param.default # nil stands for the default
            val = default_argument(env, param, receiver)
          elsif i >= args.size
            raise Tungsten::Error, "missing argument: #{param.name}"
          end
          val = coerce_machine_param_value(val, param_types[i].to_s) if param_types && i < param_types.size
          env.set_slot(i, val)
          i += 1
        end
      end
    end

    # Defaults share the body's receiver and previously bound parameters.
    # Explicit arguments were evaluated on the caller.
    def default_argument(env, param, receiver)
      old_env = @env
      @self_stack.push(receiver)
      @env = env
      param.default.eval_in(self)
    ensure
      @self_stack.pop
      @env = old_env
    end

    def invoke_method_builtin(method_builtin, recv, args, block)
      invoke_builtin(method_builtin, recv, args, block)
    end

    def invoke_builtin(builtin, recv, args, block)
      # Auto-convert a lambda argument to a block if no block is given
      block = args.pop if !block && block_value?(args.last)
      blk = proc { |*bargs| call_block_value(block, bargs) } if block
      without_enumerator(builtin.call(recv, args, blk))
    rescue ::NoMethodError => error
      raise if blk || !error.receiver.nil? || error.name != :call

      missing_block
    end

    # An iterator of Ruby that gets no block answers an Enumerator, which no
    # program can use. It runs instead, up to the first call of the block.
    def without_enumerator(result)
      case result
      when ::Enumerator::ArithmeticSequence then result.to_a # (1..10).step(3)
      when ::Enumerator then result.each { missing_block }
      else result
      end
    end

    def missing_block(node = nil)
      runtime_error("no block given", node: node)
    end

    def call_lambda_with_values(func, values)
      closure_env = func.closure_env || @env
      params = func.args || EMPTY_ARGS
      # One array for several parameters is spread over them, as in invoke_block.
      values = values[0] if params.size > 1 && values.size == 1 && values[0].is_a?(Array)
      method_env = new_param_env(closure_env, params, func, barrier: func.name ? true : :lambda)
      params.each_index do |i|
        method_env.set_slot(i, i < values.size ? values[i] : nil)
      end

      execute_callable_body(func, method_env, nil)
    end

    # Exact-tower key canonicalization, matching the native runtime's
    # unified hashing: integer-valued Decimals/Rationals key as their
    # Integer, fractional Decimals as their lowest-terms Rational — so
    # {2 => v}[2.0] and {0.5 => v}[1/2] hit. Floats stay themselves
    # (equality-isolated). Ruby Hash uses type-strict eql?, hence the
    # explicit canonical form.
    def canonical_hash_key(key)
      if key.is_a?(BigDecimal)
        r = key.to_r
        return r.denominator == 1 ? r.numerator : r
      end
      return key.numerator if key.is_a?(::Rational) && key.denominator == 1
      key
    end

    # Host compiler records and error payloads arrive in either spelling.
    # Language-level Hash access keeps String and Symbol keys distinct.
    def hash_indifferent_get(hash, key)
      key = canonical_hash_key(key)
      val = hash.fetch(key, HASH_MISS)
      return val unless val.equal?(HASH_MISS)

      # Try alternate key form (symbol ↔ string only)
      if key.is_a?(::Symbol)
        hash[key.name]
      elsif key.is_a?(String)
        hash[key.to_sym]
      end
    end

    def wyhash_mix_u64_value(a, b)
      product = (a & WYHASH_U64_MASK) * (b & WYHASH_U64_MASK)
      ((product >> 64) ^ product) & WYHASH_U64_MASK
    end

    def wyhash_read_u32_value(text, offset)
      text.getbyte(offset) |
        (text.getbyte(offset + 1) << 8) |
        (text.getbyte(offset + 2) << 16) |
        (text.getbyte(offset + 3) << 24)
    end

    def wyhash_read_u64_value(text, offset)
      text.getbyte(offset) |
        (text.getbyte(offset + 1) << 8) |
        (text.getbyte(offset + 2) << 16) |
        (text.getbyte(offset + 3) << 24) |
        (text.getbyte(offset + 4) << 32) |
        (text.getbyte(offset + 5) << 40) |
        (text.getbyte(offset + 6) << 48) |
        (text.getbyte(offset + 7) << 56)
    end

    def wyhash64_string_value(text)
      len = text.bytesize
      s0 = 0xA076_1D64_78BD_642F
      s1 = WYHASH_S1
      s2 = 0x8EBC_6AF0_9C88_C6E3
      s3 = 0x5899_65CC_7537_4CC3
      seed = 0x1234_5678_90AB_CDEF
      a = 0
      b = 0

      if len <= 16
        if len >= 4
          head_offset = (len >> 3) << 2
          tail_offset = len - 4
          tail_head_offset = len - 4 - head_offset
          a = (wyhash_read_u32_value(text, 0) << 32) | wyhash_read_u32_value(text, head_offset)
          b = (wyhash_read_u32_value(text, tail_offset) << 32) | wyhash_read_u32_value(text, tail_head_offset)
        elsif len.positive?
          first = text.getbyte(0)
          middle = text.getbyte(len >> 1)
          last = text.getbyte(len - 1)
          a = (first << 16) | (middle << 8) | last
        end
      else
        i = len
        offset = 0
        if i > 48
          s0v = seed
          s1v = seed
          s2v = seed
          while i > 48
            d0 = wyhash_read_u64_value(text, offset)
            d1 = wyhash_read_u64_value(text, offset + 8)
            d2 = wyhash_read_u64_value(text, offset + 16)
            d3 = wyhash_read_u64_value(text, offset + 24)
            d4 = wyhash_read_u64_value(text, offset + 32)
            d5 = wyhash_read_u64_value(text, offset + 40)
            s0v = wyhash_mix_u64_value(d0 ^ s1, d1 ^ s0v)
            s1v = wyhash_mix_u64_value(d2 ^ s2, d3 ^ s1v)
            s2v = wyhash_mix_u64_value(d4 ^ s3, d5 ^ s2v)
            offset += 48
            i -= 48
          end
          seed = s0v ^ s1v ^ s2v
        end
        while i > 16
          d0 = wyhash_read_u64_value(text, offset)
          d1 = wyhash_read_u64_value(text, offset + 8)
          seed = wyhash_mix_u64_value(d0 ^ s1, d1 ^ seed)
          offset += 16
          i -= 16
        end
        a = wyhash_read_u64_value(text, offset + i - 16)
        b = wyhash_read_u64_value(text, offset + i - 8)
      end

      wyhash_mix_u64_value(s1 ^ len, wyhash_mix_u64_value(a ^ s1, b ^ seed))
    end

    TUNGSTEN_TYPE_NAMES = {
      Integer    => "Int",
      ::Float    => "Float",
      BigDecimal => "Decimal",
      ::Rational => "Rational",
      ::String   => "String",
      ::Symbol   => "Symbol",
      Tungsten::SmallArrayValue => "SmallArray",
      ::Array    => "List",
      ::Hash     => "Map",
      ::Range    => "Range",
      TrueClass  => "Boolean",
      FalseClass => "Boolean",
      NilClass   => "Nil",
    }.freeze

    def tungsten_class_name(recv)
      case recv
      when Tungsten::Atomic       then "Atomic"
      when Tungsten::Regex        then "Regex"
      when Tungsten::RegexMatchValue then "RegexMatch"
      when Tungsten::SmallArrayValue then "SmallArray"
      when Tungsten::ByteArray    then "ByteArray"
      when Tungsten::CharValue    then "Char"
      when Tungsten::StringBuffer then "StringBuffer"
      when Tungsten::PathValue    then "Path"
      when Tungsten::Literal      then recv.class.name.split("::").last
      when Tungsten::Quantity     then "Quantity"
      when Tungsten::Currency     then "Currency"
      when Tungsten::Duration     then "Duration"
      when Tungsten::Percentage   then "Quantity"
      when Tungsten::Key          then "Key"
      else TUNGSTEN_TYPE_NAMES[recv.class] || recv.class.name.split("::").last
      end
    end

    def primitive_runtime_class(recv)
      case recv
      when ::Integer
        return @classes["Token"] || try_autoload_core("Token") if packed_token_int?(recv)

        @classes[Interpreter.integer_class_name(recv)]
      when ::Array then @classes["Array"]
      when ::String then @classes["String"]
      when ::Hash then @classes["Hash"]
      when Runtime::PackedNode then @classes["Tungsten:AST:Node"] || @classes["Node"]
      when ::Symbol then @classes["Symbol"]
      when TrueClass, FalseClass then @classes["Boolean"]
      when NilClass then @classes["Nil"]
      when ::Float then @classes["Float"]
      when ::BigDecimal then @classes["Decimal"]
      when Tungsten::CharValue
        try_autoload_core("Codepoint") unless @classes["Codepoint"]
        recv.ascii? ? (@classes["Char"] || @classes["Codepoint"]) : (@classes["Codepoint"] || @classes["Char"])
      when Tungsten::ByteArray
        try_autoload_core("ByteArray") if !@classes["ByteArray"] || @classes["ByteArray"].methods.empty?
        @classes["ByteArray"]
      when Tungsten::SmallArrayValue then @classes["SmallArray"]
      when Tungsten::Atomic then @classes["Atomic"]
      end
    end

    # The class object for `.class` dispatch. Returns the WClass for
    # WObject instances, the auto-created WClass stub for primitives
    # (populated at boot from BUILTIN_TYPES), or a freshly-cached stub
    # if neither path finds one. Always returns a WClass so callers
    # can chain `.name`, `.superclass`, etc.
    #
    # Receiver is itself a WClass → return the singleton "Class" WClass
    # (Class.class == Class, Integer.class == Class). The fixpoint matches
    # Ruby: Class.class.class.class is the same identity.
    def class_object_for(recv)
      return class_class_singleton if recv.is_a?(Tungsten::Runtime::WClass)
      return recv.w_class if recv.respond_to?(:w_class) && recv.w_class
      return @classes["Regex"] || try_autoload_core("Regex") if recv.is_a?(Regex)
      primitive_runtime_class(recv) || begin
        cname = tungsten_class_name(recv)
        @class_stub_cache ||= {}
        @class_stub_cache[cname] ||= Tungsten::Runtime::WClass.new(cname)
      end
    end

    def class_class_singleton
      @classes["Class"] ||= Tungsten::Runtime::WClass.new("Class")
    end

    def tungsten_type_info(recv, method)
      case method
      when "class"
        class_object_for(recv)
      when "class_name"
        class_object_for(recv).name
      when "superclass"
        nil
      when "ancestors"
        [tungsten_class_name(recv)]
      end
    end

    def tungsten_is_a?(recv, target)
      type_name = target.is_a?(Runtime::WClass) ? target.name : target.to_s
      if recv.is_a?(Runtime::WObject)
        klass = recv.w_class
        while klass
          return true if klass.name == type_name

          klass = klass.superclass
        end
        return false
      end
      if recv.is_a?(Runtime::WClass)
        return type_name == "Class" || recv.name == type_name
      end
      if recv.is_a?(Tungsten::CharValue)
        return type_name == "Codepoint" || (type_name == "Char" && recv.ascii?) || type_name == "Object"
      end

      typed_overload_value_matches?(recv, type_name) ||
        tungsten_class_name(recv) == type_name
    end

    def call_builtin(recv, name, args)
      case BUILTIN_METHOD_IDS[name]
      when 1 then recv.to_s
      when 2 then class_object_for(recv)
      when 3 then class_object_for(recv).name
      when 4 then false
      when 5 then recv
      when 6
        tungsten_is_a?(recv, args[0])
      when 7
        value_responds?(recv, args[0].to_s)
      when 8 then recv.hash
      end
    end

    def catch_break_if_needed(body)
      if Interpreter.body_has_break?(body)
        catch(BREAK_SIGNAL) { yield }
      else
        yield
      end
    end

    def catch_next_if_needed(body)
      if Interpreter.body_has_next?(body)
        catch(NEXT_SIGNAL) { yield }
      else
        yield
      end
    end

    def iterate_with(bindings, collections, depth, body, body_has_next:)
      var, = bindings[depth]
      collections[depth].each do |val|
        @env.set(var.name, val)
        if depth + 1 < bindings.size
          iterate_with(bindings, collections, depth + 1, body, body_has_next:) { |r| yield r }
        else
          body_has_next ? catch(NEXT_SIGNAL) { yield body.eval_in(self) } : yield(body.eval_in(self))
        end
      end
    end

    def substance_mass(qty, substance)
      load_quantity_support
      substance_mass(qty, substance)
    end

    def truthy?(value)
      value != false && !value.nil?
    end

    def w_to_s(value)
      case value
      when nil then ""
      when BigDecimal
        # BigDecimal#to_s defaults to engineering notation ("0.15e1"); print the
        # plain form to match the compiled path (1.5, 0.3), with whole values as
        # integers (100.0 -> "100"). Guard non-finite so #to_i can't raise.
        value.finite? && value.frac.zero? ? value.to_i.to_s : value.to_s("F")
      when Float then Runtime::Floats.text(value)
      when Array
        "[" + value.map { |v| container_elem_s(v) }.join(", ") + "]"
      when Hash
        inner = value.map { |k, v| hash_pair_s(k, v) }.join(", ")
        "{#{inner}}"
      when Runtime::WObject
        method = value.w_class.lookup_method("to_s")
        method ? call_w_method(value, method, [], call_node: nil).to_s : value.to_s
      else value.to_s
      end
    end

    # The text that `to_s`, `puts` and `print` make of a value.
    def value_to_s(value)
      case value
      when nil, ::Float, ::BigDecimal, ::Array, ::Hash then w_to_s(value)
      else value.to_s
      end
    end

    def join_values(values, separator)
      values.map { |value| container_elem_s(value) }.join(separator)
    end

    def container_elem_s(value)
      case value
      when String then value
      when Symbol then value.to_s
      else w_to_s(value)
      end
    end

    def hash_pair_s(key, value)
      "#{container_elem_s(key)}: #{container_elem_s(value)}"
    end

    def resolve_builtin_constant(name)
      name = name.to_s
      case name
      when "ARGV" then argv
      when "SecureRandom"
        require "securerandom"
        SecureRandom
      when "π" then Math::PI
      when "τ" then Math::PI * 2
      when "ϕ", "φ" then (1 + Math.sqrt(5)) / 2.0
      when "ℯ" then Math::E
      when "ℇ" then 0.5772156649015329
      when "∞" then Float::INFINITY
      when "α" then 7.2973525643e-3
      when "ℎ", "ℏ", "c", "G", "g₀", "Nₐ", "kB", "e₀", "R", "ε₀", "μ₀", "µ₀", "σ", "mₑ", "mₚ", "a₀", "Eₕ", "Ry", "𝐹"
        load_builtin_constant_support
        resolve_physical_constant(name)
      else Environment::UNDEFINED
      end
    end

    public :value_to_s, :join_values, :arithmetic
    public :decode_w_value, :cached_symbol_value, :visit_alias, :visit_and, :visit_array_literal,
           :visit_assign, :visit_assign_op, :visit_begin, :visit_binary_op, :visit_boolean,
           :visit_block_call, :visit_break, :visit_byte_array_interpolation, :visit_byte_array_literal, :visit_call,
           :visit_case_expr, :visit_case_expr_dispatch, :visit_char, :visit_cidr4, :visit_cidr6,
           :visit_class_def, :visit_class_var, :visit_color_literal, :visit_currency_literal,
           :visit_date, :visit_date_time, :visit_def, :visit_duration, :visit_fn, :visit_global_var,
           :visit_hash_literal, :visit_if, :visit_in_test, :visit_instance_var, :visit_ip4,
           :visit_ip6, :visit_is, :visit_key_literal, :visit_list, :visit_magic_constant,
           :visit_measurement_literal, :visit_module_def, :visit_month, :visit_multiset_literal,
           :visit_next, :visit_nil, :visit_not, :visit_on_guard, :visit_or, :visit_path,
           :visit_percentage_literal, :visit_print, :visit_quantity_literal, :visit_raise,
           :visit_range_literal, :visit_rational_literal, :visit_recase, :visit_regex_literal,
           :visit_return, :visit_self, :visit_set_literal, :visit_splat, :visit_string_interpolation,
           :visit_string_literal, :visit_super, :visit_symbol, :visit_time_literal, :visit_trait_def,
           :visit_tuple, :visit_type_hint, :visit_typed_array, :visit_until, :visit_use, :visit_uuid,
           :visit_var, :visit_w_value, :visit_week, :visit_while, :visit_with, :visit_write,
           :visit_yield

    if DISPATCH_PROFILE_ENABLED
      module DispatchProfiling
        def evaluate(node)
          profile_dispatch_path("evaluate node class", node.class.name)
          super
        end

        def visit_call(node)
          profile_dispatch_path("visit_call form", node.obj ? "receiver" : "bare")
          profile_dispatch_path("visit_call name", node.name.to_s)
          super
        end

        def visit_binary_op(node)
          profile_dispatch_path("visit_binary_op operator", node.operator)
          super
        end

        def visit_assign_op(node)
          profile_dispatch_path("visit_assign_op operator", node.operator)
          super
        end

        def call_function_intrinsic_from_nodes(func, arg_nodes)
          profile_dispatch_path("function intrinsic dispatch", func.name.to_s)
          super
        end

        def arithmetic(left, op, right, node = nil)
          profile_dispatch_path("arithmetic operator", op)
          super
        end

        def simple_while_compare(left, op, right)
          profile_dispatch_path("simple_while_compare operator", op)
          super
        end

        def direct_arg_value(node)
          profile_dispatch_path("direct_arg_value node class", node.class.name)
          super
        end

        def call_primitive_method_from_nodes(recv, name, arg_nodes, block)
          profile_dispatch_path("primitive method dispatch", name)
          super
        end

        def call_self_hosted_parser_intrinsic_from_nodes(recv, method, arg_nodes)
          profile_dispatch_path("self_hosted_parser_intrinsic", method.name)
          super
        end

        def call_builtin_from_nodes(recv, name, arg_nodes)
          profile_dispatch_path("w_object builtin dispatch", name)
          super
        end

        def call_builtin(recv, name, args)
          profile_dispatch_path("w_object builtin fallback dispatch", name)
          super
        end
      end

      prepend DispatchProfiling
    end
  end
end
