#!/usr/bin/env ruby
# frozen_string_literal: true

# Verify the compiler/runtime foreign-call boundary without introducing a
# second hand-maintained signature list. Contracts are derived from:
#
#   * compiler/lib/emitter/primitives.w (`wv` means boxed WValue; literal LLVM types raw)
#   * declare_runtime()'s actual output
#   * the `Tungsten.export!` definitions in core/runtime/*.w, which are the
#     runtime: they decide each symbol's arity and physical LLVM types
#   * runtime/runtime.h, which says which of those i64 words are boxed WValues
#
# `--json` prints the resulting machine-readable registry. The default mode
# checks symbol presence, arity, boxed-value/raw ABI, and physical LLVM types.

require "json"
require "open3"

ROOT = File.expand_path("..", __dir__)
EMITTER = File.join(ROOT, "compiler/lib/emitter/primitives.w")
RUNTIME_H = File.join(ROOT, "runtime/runtime.h")
RUNTIME_W = "core/runtime/*.w"
DUMP_SOURCE = File.join(ROOT, "compiler/test/dump_runtime_declarations.w")
COMPILER = ENV.fetch("TUNGSTEN_COMPILER", File.join(ROOT, "bin/tungsten-compiler"))
REGISTRY_PATH = File.join(ROOT, "data/ccall_contracts.json")

Type = Struct.new(:llvm, :abi, keyword_init: true) do
  def to_h
    { "llvm" => llvm, "abi" => abi }
  end
end

Contract = Struct.new(:symbol, :return_type, :args, :source, keyword_init: true) do
  def to_h
    {
      "symbol" => symbol,
      "return" => return_type.to_h,
      "args" => args.map(&:to_h),
      "arity" => args.size,
      # The file only: with its line, every edit above a declaration would make
      # the stored contracts stale.
      "source" => source.sub(/:\d+\z/, "")
    }
  end
end

CallSite = Struct.new(:mode, :symbol, :arity, :source, :statement, :sign_extended, keyword_init: true) do
  def to_h
    { "mode" => mode, "symbol" => symbol, "arity" => arity, "source" => source }
  end
end

CALL_MODES = %w[ccall ccall_nobox ccall_rawargs].freeze

def split_top_level(text, separator = ",")
  parts = []
  current = +""
  depth = 0
  quote = nil
  escaped = false
  text.each_char do |char|
    if quote
      current << char
      if escaped
        escaped = false
      elsif char == "\\"
        escaped = true
      elsif char == quote
        quote = nil
      end
      next
    end
    if char == '"' || char == "'"
      quote = char
      current << char
    elsif char == "("
      depth += 1
      current << char
    elsif char == ")"
      depth -= 1
      current << char
    elsif char == separator && depth.zero?
      parts << current.strip
      current = +""
    else
      current << char
    end
  end
  parts << current.strip unless current.strip.empty?
  parts
end

def llvm_raw_types(text)
  text = text.strip
  return [] if text.empty?
  split_top_level(text).map do |type|
    type = type.sub(/\Apreserve_mostcc\s+/, "").strip
    Type.new(llvm: type, abi: type == "void" ? "void" : "raw")
  end
end

class EmitterContracts
  attr_reader :contracts

  def initialize(path, actual)
    @actual = actual
    @lines = File.readlines(path, chomp: true)
    @source_path = path.delete_prefix(ROOT + "/")
    @env = {}
    @narrow_params = parse_narrow_param_types
    @contracts = {}
    parse
  end

  private

  def parse_narrow_param_types
    table = {}
    start = @lines.index { |line| line.start_with?("-> narrow_runtime_param_types(") }
    return table unless start
    current_names = []
    @lines[(start + 1)..].each do |line|
      break if line.start_with?("-> ")
      stripped = line.strip
      if stripped =~ /\Awhen\s+(.+)\z/
        current_names = split_top_level(Regexp.last_match(1)).filter_map { |s| parse_string(s) }
      elsif stripped =~ /\Areturn\s+\[(.*)\]\z/ && !current_names.empty?
        types = split_top_level(Regexp.last_match(1)).filter_map { |s| parse_string(s) }
        current_names.each { |n| table[n] = types }
        current_names = []
      end
    end
    table
  end

  def parse
    start = @lines.index { |line| line.start_with?("-> declare_runtime") }
    finish = @lines.index.with_index { |line, index| index > start && line.start_with?("-> declare_fn(") }
    raise "could not locate declare_runtime in #{EMITTER}" unless start && finish

    @lines[(start + 1)...finish].each_with_index do |line, offset|
      stripped = line.strip
      source = "#{@source_path}:#{start + offset + 2}"
      if stripped =~ /\A([a-z][a-z0-9_]*)\s*=\s*(.+)\z/ && !stripped.start_with?("out =")
        name = Regexp.last_match(1)
        expression = Regexp.last_match(2)
        # `wv` is physically i64 but semantically a boxed WValue.  Preserve
        # that distinction through all of the derived argument-list helpers;
        # a literal "i64" at a declaration site remains a raw integer.
        value = if name == "wv"
          [Type.new(llvm: "i64", abi: "value")]
        else
          evaluate(expression)
        end
        @env[name] = value if value
      end
      # The shared runtime table emits all-boxed signatures. Read their
      # arity from declare_runtime and compare with the independent export
      # and header below, just as for the explicit declarations.
      if (match = stripped.match(/\Aout << declare_boxed_call\("([a-z0-9_]+)"\)\z/))
        symbol = match[1]
        boxed = Type.new(llvm: "i64", abi: "value")
        args = Array.new(@actual.fetch(symbol).args.size, boxed)
        @contracts[symbol] = Contract.new(symbol: symbol, return_type: boxed, args: args, source: source)
        next
      end
      next unless stripped =~ /\Aout << declare_fn(?:_attrs|_noreturn)?\((.*)\)\z/

      fields = split_top_level(Regexp.last_match(1))
      next if fields.size < 3
      symbol = parse_string(fields[0])
      next unless symbol
      return_types = evaluate(fields[1])
      arg_types = evaluate(fields[2])
      raise "cannot evaluate emitter contract for #{symbol} at #{source}" unless return_types && arg_types
      raise "invalid return contract for #{symbol} at #{source}" unless return_types.size == 1
      contract = Contract.new(symbol: symbol, return_type: return_types.first, args: arg_types, source: source)
      prior = @contracts[symbol]
      if prior && signature(prior) != signature(contract)
        raise "conflicting emitter declarations for #{symbol}: #{prior.source} and #{source}"
      end
      @contracts[symbol] = contract
    end
  end

  def signature(contract)
    [contract.return_type.llvm, contract.return_type.abi, contract.args.map { |arg| [arg.llvm, arg.abi] }]
  end

  def parse_string(expression)
    expression = expression.strip
    return nil unless expression.start_with?('"') && expression.end_with?('"')
    JSON.parse(expression)
  rescue JSON::ParserError
    nil
  end

  def evaluate(expression)
    expression = expression.strip
    if expression.start_with?('"') && expression.end_with?('"')
      value = parse_string(expression)
      return nil unless value
      return llvm_raw_types(value)
    end
    if expression =~ /\Anarrow_runtime_param_types\((.*)\)\.join\(", "\)\z/
      target = parse_string(Regexp.last_match(1))
      types = target && @narrow_params[target]
      return types ? types.map { |t| Type.new(llvm: t, abi: "raw") } : nil
    end
    if expression =~ /\Ajoin_arg_types\d+\((.*)\)\z/
      return split_top_level(Regexp.last_match(1)).flat_map { |part| evaluate(part) || [] }
    end
    pieces = split_top_level(expression, "+")
    if pieces.size > 1
      result = []
      pieces.each do |piece|
        literal = parse_string(piece)
        next if literal == ", " || literal == "preserve_mostcc "
        evaluated = evaluate(piece)
        return nil unless evaluated
        result.concat(evaluated)
      end
      return result
    end
    return @env[expression].map(&:dup) if @env.key?(expression)
    nil
  end
end

def parse_actual_emitter
  stdout, stderr, status = Open3.capture3(COMPILER, "run", DUMP_SOURCE, chdir: ROOT)
  abort "ccall-contracts: declaration emitter failed:\n#{stderr}" unless status.success?
  contracts = {}
  stdout.each_line.with_index(1) do |line, line_number|
    next unless line =~ /\Adeclare\s+(?:preserve_mostcc\s+)?(<[^>]*>|\S+)\s+@([A-Za-z0-9_.$]+)\(([^)]*)\)/
    return_type = Type.new(llvm: Regexp.last_match(1), abi: "physical")
    symbol = Regexp.last_match(2)
    args = llvm_raw_types(Regexp.last_match(3))
    contracts[symbol] = Contract.new(
      symbol: symbol,
      return_type: return_type,
      args: args,
      source: "declare_runtime output:#{line_number}"
    )
  end
  contracts
end

def strip_c_comments(source)
  source.gsub(%r{/\*.*?\*/}m, " ").gsub(%r{//.*$}, " ")
end

def c_type(type, return_position: false, value_names: ["WValue"])
  type = type.gsub(/__attribute__\s*\(\(.*?\)\)/m, " ")
             .gsub(/\b(?:extern|static|inline|const|volatile|restrict|_Noreturn)\b/, " ")
             .gsub(/\s+/, " ").strip
  return Type.new(llvm: "void", abi: "void") if return_position && type == "void"
  return Type.new(llvm: "ptr", abi: "raw") if type.include?("(*") || type.include?("*") || type.end_with?("]")
  return Type.new(llvm: "ptr", abi: "raw") if type.match?(/\b[A-Za-z_][A-Za-z0-9_]*(?:Fn|Callback)\b/)
  return Type.new(llvm: "i64", abi: "value") if type.match?(/\b(?:#{value_names.join('|')})\b/)
  return Type.new(llvm: "double", abi: "raw") if type.match?(/\bdouble\b/)
  return Type.new(llvm: "float", abi: "raw") if type.match?(/\bfloat\b/)
  return Type.new(llvm: "i128", abi: "raw") if type.include?("__int128")
  if type.match?(/\b(?:int64_t|uint64_t|size_t|ssize_t|uintptr_t|intptr_t)\b/) || type == "long" || type == "unsigned long"
    return Type.new(llvm: "i64", abi: "raw")
  end
  Type.new(llvm: "i32", abi: "raw")
end

def remove_parameter_name(parameter)
  parameter = parameter.strip
  return parameter if parameter.include?("(*")
  parameter.sub(/\s+[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?\s*\z/, "")
end

# Names a bit gives WValue (`typedef WValue V;`), wherever its sources declare them.
def value_type_names(paths)
  ["WValue"] + paths.flat_map { |path| File.read(path).scan(/^\s*typedef\s+WValue\s+([A-Za-z_]\w*)\s*;/).flatten }.uniq
end

def parse_c_contracts(path, value_names: ["WValue"])
  source = strip_c_comments(File.read(path))
  source.gsub!(/^\s*#.*$/, " ")
  # One level of nested parentheses covers callback parameters such as
  # WValue (*fn)(WValue). Attributes were stripped by c_type after capture.
  # Keep the leading declaration delimiter outside the match. Consuming it
  # would make adjacent prototypes alternate between parsed and skipped.
  pattern = /(?:\A|(?<=[;{}]))\s*([^;{}]*?)\b((?:w_|__w_|bigint_)[A-Za-z0-9_]+)\s*\(((?:[^()]|\([^()]*\))*)\)\s*(?:__attribute__\s*\(\(.*?\)\)\s*)?(?=[;{])/m
  contracts = {}
  source.scan(pattern) do |return_text, symbol, args_text|
    return_text = return_text.gsub(/\s+/, " ").strip
    next if return_text.empty? || return_text.include?("=")
    next if return_text.match?(/\b(?:return|if|else|while|for|switch|case)\b/)
    args = split_top_level(args_text)
    args = [] if args == ["void"] || args.empty?
    arg_types = args.map { |arg| c_type(remove_parameter_name(arg), value_names: value_names) }
    contract = Contract.new(
      symbol: symbol,
      return_type: c_type(return_text, return_position: true, value_names: value_names),
      args: arg_types,
      source: path.delete_prefix(ROOT + "/")
    )
    contracts[symbol] = contract
  end
  contracts
end

# Contracts of the symbols a Tungsten file exports. The types mirror
# emit_export_seam_wrapper_ir in compiler/lib/emitter/primitives.w: the export's
# own signature wins, and a parameter it leaves out is an i64. Tungsten source
# does not say whether an i64 is boxed, so its ABI is "word" until a header does.
def parse_export_contracts(path)
  contracts = {}
  arity = nil
  File.foreach(path, encoding: "utf-8", chomp: true).with_index(1) do |line, number|
    if (definition = line.match(/\A\s*(?:fn|->) [A-Za-z0-9_?!]+(?:\((.*?)\))?(?=\s|\z)/))
      arity = split_top_level(definition[1].to_s).map(&:strip).reject(&:empty?).size
      next
    end
    export = line.match(/\A\s+Tungsten\.export!\("([^"]+)"(?:,\s*"([^"]+)")?/)
    next unless export && arity

    spec = (export[2] || "i64").delete_prefix("preserve_mostcc ")
    return_llvm, listed = spec.match(/\A(\w+)(?:\((.*)\))?\z/)&.captures
    raise "#{path}:#{number}: cannot read export signature #{export[2].inspect}" unless return_llvm

    listed = listed.to_s.split(",").map(&:strip)
    # An i128 travels as two i64 parameters behind a one-argument symbol.
    wide = arity == 2 && listed.size == 1 && (listed == ["i128"] || return_llvm == "i128")
    args = wide ? listed : Array.new(arity) { |index| listed[index] || "i64" }
    contract = Contract.new(
      symbol: export[1],
      return_type: export_type(return_llvm),
      args: args.map { |llvm| export_type(llvm) },
      source: path.delete_prefix(ROOT + "/")
    )
    # One definition per architecture is fine; two shapes for a symbol are not.
    previous = contracts[export[1]]
    if previous && signature(previous) != signature(contract)
      raise "#{path}:#{number}: #{export[1]} is exported with two different signatures"
    end
    contracts[export[1]] = contract
  end
  contracts
end

def export_type(llvm)
  abi = { "i64" => "word", "void" => "void" }.fetch(llvm, "raw")
  Type.new(llvm: llvm, abi: abi)
end

# The definition's physical types with the header's boxed/raw reading of them.
def with_header_abi(definition, header)
  return definition unless header && header.args.size == definition.args.size

  merge = ->(type, declared) { type.llvm == declared.llvm ? declared : type }
  Contract.new(
    symbol: definition.symbol,
    return_type: merge.call(definition.return_type, header.return_type),
    args: definition.args.zip(header.args).map { |type, declared| merge.call(type, declared) },
    source: definition.source
  )
end

def abi_conflict?(left, right)
  left.abi != right.abi && ![left.abi, right.abi].include?("word")
end

def tracked_files(*pathspecs)
  stdout, status = Open3.capture2("git", "ls-files", "-z", *pathspecs, chdir: ROOT)
  raise "git ls-files failed" unless status.success?
  stdout.split("\0").reject(&:empty?).map { |path| File.join(ROOT, path) }.select { |path| File.file?(path) }
end

def ascii_space?(byte)
  byte == 9 || byte == 10 || byte == 13 || byte == 32
end

def ascii_alpha?(byte)
  (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95
end

def ascii_alnum?(byte)
  ascii_alpha?(byte) || (byte >= 48 && byte <= 57)
end

def parse_quoted_string(source, offset)
  return [nil, offset] unless source.getbyte(offset) == 34
  index = offset + 1
  escaped = false
  while index < source.size
    char = source.getbyte(index)
    if escaped
      escaped = false
    elsif char == 92
      escaped = true
    elsif char == 34
      literal = source.byteslice(offset, index - offset + 1)
      begin
        return [JSON.parse(literal), index + 1]
      rescue JSON::ParserError
        return [literal.byteslice(1, literal.bytesize - 2), index + 1]
      end
    end
    index += 1
  end
  [nil, index]
end

def ccall_shape(source, open_paren)
  index = open_paren + 1
  index += 1 while index < source.size && ascii_space?(source.getbyte(index))
  symbol, = parse_quoted_string(source, index)
  return nil unless symbol

  stack = [41]
  commas = 0
  index = open_paren + 1
  while index < source.size
    char = source.getbyte(index)
    if char == 34 || char == 39
      quote = char
      index += 1
      escaped = false
      while index < source.size
        inner = source.getbyte(index)
        if escaped
          escaped = false
        elsif inner == 92
          escaped = true
        elsif inner == quote
          break
        end
        index += 1
      end
    elsif char == 35
      if source.getbyte(index + 1) == 35
        # `## type` is a Tungsten type annotation, not a line comment. Skip
        # the sigil as syntax and keep scanning later arguments on this line.
        index += 2
        next
      end
      index += 1
      index += 1 while index < source.size && source.getbyte(index) != 10
      next
    elsif char == 40
      stack << 41
    elsif char == 91
      stack << 93
    elsif char == 123
      stack << 125
    elsif char == stack.last
      stack.pop
      return [symbol, commas] if stack.empty?
    elsif char == 44 && stack.size == 1
      commas += 1
    end
    index += 1
  end
  nil
end

def scan_ccalls(path)
  source = File.binread(path)
  relative = path.delete_prefix(ROOT + "/")
  calls = []
  index = 0
  line = 1
  while index < source.size
    char = source.getbyte(index)
    if char == 10
      line += 1
      index += 1
      next
    end
    if char == 34 || char == 39
      quote = char
      index += 1
      escaped = false
      while index < source.size
        inner = source.getbyte(index)
        line += 1 if inner == 10
        if escaped
          escaped = false
        elsif inner == 92
          escaped = true
        elsif inner == quote
          index += 1
          break
        end
        index += 1
      end
      next
    end
    if char == 35
      if source.getbyte(index + 1) == 35
        # Preserve scanning after a Tungsten `## type` annotation. Treating
        # its second `#` as a comment hides subsequent ccall arguments.
        index += 2
        next
      end
      index += 1
      index += 1 while index < source.size && source.getbyte(index) != 10
      next
    end
    unless ascii_alpha?(char)
      index += 1
      next
    end

    start = index
    index += 1
    index += 1 while index < source.size && ascii_alnum?(source.getbyte(index))
    mode = source.byteslice(start, index - start)
    next unless CALL_MODES.include?(mode)
    cursor = index
    cursor += 1 while cursor < source.size && ascii_space?(source.getbyte(cursor))
    next unless source.getbyte(cursor) == 40
    shape = ccall_shape(source, cursor)
    next unless shape
    calls << CallSite.new(
      mode: mode,
      symbol: shape[0],
      arity: shape[1],
      source: "#{relative}:#{line}",
      statement: source.byteslice(0, start).match?(/(?:\A|\n)[ \t]*\z/n),
      sign_extended: source.byteslice([start - 16, 0].max...start).end_with?("sext32(")
    )
  end
  calls
end

def signature(contract, semantic: true)
  values = [[contract.return_type.llvm, semantic ? contract.return_type.abi : nil]]
  values + contract.args.map { |arg| [arg.llvm, semantic ? arg.abi : nil] }
end

actual = parse_actual_emitter
emitter = EmitterContracts.new(EMITTER, actual).contracts
header = parse_c_contracts(RUNTIME_H)
exports = tracked_files(RUNTIME_W).sort.map { |path| parse_export_contracts(path) }.reduce({}, :merge)
abort "ccall-contracts: no exported runtime definitions in #{RUNTIME_W}" if exports.empty?
runtime = exports.to_h { |symbol, definition| [symbol, with_header_abi(definition, header[symbol])] }
errors = []

emitter.each do |symbol, declared|
  generated = actual[symbol]
  unless generated
    errors << "#{symbol}: absent from declare_runtime output (source #{declared.source})"
    next
  end
  if signature(declared, semantic: false) != signature(generated, semantic: false)
    errors << "#{symbol}: emitter source physical signature #{signature(declared, semantic: false).inspect} != generated #{signature(generated, semantic: false).inspect}"
  end

  # libc/libm functions are intentionally supplied by the platform rather than
  # the runtime. Every Tungsten runtime spelling must have an exported definition.
  next unless symbol.start_with?("w_", "__w_", "bigint_")
  implementation = runtime[symbol]
  unless implementation
    errors << "#{symbol}: emitted runtime symbol has no exported definition in #{RUNTIME_W}"
    next
  end
  if declared.args.size != implementation.args.size
    errors << "#{symbol}: emitter arity #{declared.args.size} != runtime arity #{implementation.args.size}"
    next
  end
  if abi_conflict?(declared.return_type, implementation.return_type)
    errors << "#{symbol}: emitter return ABI #{declared.return_type.abi} != runtime #{implementation.return_type.abi}"
  end
  if declared.return_type.llvm != implementation.return_type.llvm
    errors << "#{symbol}: emitter return type #{declared.return_type.llvm} != runtime #{implementation.return_type.llvm}"
  end
  declared.args.zip(implementation.args).each_with_index do |(wire_arg, runtime_arg), index|
    if abi_conflict?(wire_arg, runtime_arg)
      errors << "#{symbol}: arg #{index + 1} emitter ABI #{wire_arg.abi} != runtime #{runtime_arg.abi}"
    end
    if wire_arg.llvm != runtime_arg.llvm
      errors << "#{symbol}: arg #{index + 1} emitter type #{wire_arg.llvm} != runtime #{runtime_arg.llvm}"
    end
  end
end

exports.each do |symbol, definition|
  declared = header[symbol]
  next if declared.nil? || declared.args.size == definition.args.size
  errors << "#{symbol}: runtime/runtime.h arity #{declared.args.size} != #{definition.source} arity #{definition.args.size}"
end

# Source-level foreign calls also reach native bridges that bits ship.
native_contracts = {}
native_files = tracked_files(
  "runtime/*.h",
  "bits/*/lib/*.h", "bits/*/lib/*.c", "bits/*/lib/*.m", "bits/*/lib/*.mm",
  "bits/*/native/*.h", "bits/*/native/*.c", "bits/*/native/*.m", "bits/*/native/*.mm",
  "bits/*/runtime/*.h", "bits/*/runtime/*.c", "bits/*/runtime/*.m", "bits/*/runtime/*.mm"
)
native_files.group_by { |path| path.delete_prefix(ROOT + "/").split("/").first(2) }.each_value do |paths|
  value_names = value_type_names(paths)
  paths.each { |path| native_contracts.merge!(parse_c_contracts(path, value_names: value_names)) }
end
# The runtime's own definitions are authoritative over any declaration of them.
native_contracts.merge!(runtime)

# Helpers materialized as private LLVM bodies have no C symbol by design but
# still participate in the same physical call contract.
%w[
  __w_bit_ctpop_u32 __w_bit_ctpop_u64
  __w_bit_ctlz_u32 __w_bit_ctlz_u64
  __w_bit_cttz_u32 __w_bit_cttz_u64
].each do |symbol|
  native_contracts[symbol] = Contract.new(
    symbol: symbol,
    return_type: Type.new(llvm: "i64", abi: "raw"),
    args: [Type.new(llvm: "i64", abi: "raw")],
    source: "#{EMITTER.delete_prefix(ROOT + "/")} generated intrinsic"
  )
end

production_w_files = tracked_files("*.w").select do |path|
  relative = path.delete_prefix(ROOT + "/")
  relative.start_with?("bin/", "compiler/", "core/", "apps/api/") ||
    relative.match?(%r{\Abits/[^/]+/lib/})
end.reject { |path| path.include?("/compiler/test/") }
all_call_sites = production_w_files.flat_map { |path| scan_ccalls(path) }

# glibc keeps these in libc_nonshared.a, which Cinder does not link: a program
# that calls one builds, and then the Linux loader refuses to start it.
STATIC_IN_GLIBC = {
  "atexit" => "call __cxa_atexit(function, argument, 0)",
  "at_quick_exit" => "call __cxa_at_quick_exit(function, 0)",
  "pthread_atfork" => "call __register_atfork(prepare, parent, child, 0)"
}.freeze
all_call_sites.each do |call|
  instead = STATIC_IN_GLIBC[call.symbol]
  errors << "#{call.source}: glibc does not export #{call.symbol} to programs: #{instead}" if instead
end

call_sites = all_call_sites.select { |call| call.symbol.start_with?("w_", "__w_", "bigint_") }
call_sites.each do |call|
  contract = native_contracts[call.symbol]
  unless contract
    errors << "#{call.source}: #{call.mode} target #{call.symbol.inspect} has no tracked native contract"
    next
  end
  if call.arity != contract.args.size
    errors << "#{call.source}: #{call.symbol} call arity #{call.arity} != native arity #{contract.args.size} (#{contract.source})"
  end
  # All three current WIRE instructions are physically `call i64`. Whether
  # those bits are treated as a boxed WValue or a raw integer is the explicit
  # distinction between ccall and ccall_nobox; both are ABI-compatible i64.
  # A pointer fills the same register, a call that is a whole statement may
  # discard a void one, and a caller may sign-extend an i32 itself.
  usable = case contract.return_type.llvm
           when "i64", "ptr" then true
           when "void" then call.statement
           when "i32" then call.sign_extended
           else false
           end
  unless usable
    errors << "#{call.source}: #{call.mode} emits an i64 result but #{call.symbol} returns #{contract.return_type.llvm} (#{contract.source})"
  end
end

registry = emitter.keys.sort.filter_map do |symbol|
  next unless runtime[symbol]
  {
    "symbol" => symbol,
    "compiler" => emitter.fetch(symbol).to_h,
    "runtime" => runtime.fetch(symbol).to_h
  }
end


calls_by_symbol = call_sites.group_by(&:symbol)
foreign_registry = calls_by_symbol.keys.sort.filter_map do |symbol|
  contract = native_contracts[symbol]
  next unless contract
  {
    "symbol" => symbol,
    "native" => contract.to_h,
    "call_modes" => calls_by_symbol.fetch(symbol).map(&:mode).uniq.sort
  }
end

document = {
  "schema" => 1,
  "runtime_declarations" => registry,
  "foreign_calls" => foreign_registry
}
generated_json = JSON.pretty_generate(document) + "\n"

json_output = ARGV.delete("--json")
write_registry = ARGV.delete("--write")
abort "usage: #{$PROGRAM_NAME} [--json | --write]" unless ARGV.empty?

if errors.any?
  warn "ccall-contracts: FAIL (#{errors.size} disagreement#{errors.size == 1 ? '' : 's'})"
  errors.each { |error| warn "  - #{error}" }
  exit 1
end

if json_output
  print generated_json
elsif write_registry
  File.write(REGISTRY_PATH, generated_json)
end

unless write_registry || json_output
  unless File.file?(REGISTRY_PATH) && File.binread(REGISTRY_PATH) == generated_json
    warn "ccall-contracts: #{REGISTRY_PATH.delete_prefix(ROOT + '/')} is stale; run #{$PROGRAM_NAME} --write"
    exit 1
  end
end

unless json_output || write_registry
  puts "ccall-contracts: PASS (#{registry.size} runtime declarations, #{foreign_registry.size} foreign targets verified)"
end
