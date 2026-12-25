# frozen_string_literal: true

# A small, closed Satori fragment. No Lean term, identifier or command is
# spliced from tactic text. Only explicit witnesses survive proof search.
require "strscan"
require "set"

module SatoriLean
  class Unsupported < StandardError; end

  Block = Struct.new(:header, :witnesses)
  Decl = Struct.new(:name, :kind, :field, :arity, :code, :dependencies, :exists, :witnesses)

  def self.blocks(source)
    out = []
    proof = false
    source.each_line.with_index(1) do |raw, line|
      raw = raw.sub(/--.*/, "").rstrip
      next if raw.empty?

      if raw.start_with?("+ ", "-> ")
        out << Block.new(raw, [])
        proof = false
      elsif !raw.start_with?(" ") || out.empty?
        raise Unsupported, "unsupported declaration at line #{line}"
      elsif raw.match?(/\A  (?:use|ring|simp|intro|constructor|rw|exact|decide|rfl|norm_num|auto|grind)\b/)
        raise Unsupported, "proof after a definition" unless out.last.header.start_with?("+ ")
        proof = true
        raise Unsupported, "admission at line #{line}" if raw.match?(/\b(?:admit|sorry|sorryAx)\b/)
        out.last.witnesses << raw.strip.delete_prefix("use ") if raw.start_with?("  use ")
      elsif proof
        raise Unsupported, "unsupported proof line #{line}"
      else
        out.last.header << " " << raw.strip
      end
    end
    raise Unsupported, "empty input" if out.empty?
    out
  end

  class Parser
    ID = /[a-zA-Z][a-zA-Z_0-9]*(?:\.[a-zA-Z][a-zA-Z_0-9]*)*/
    TOKEN = /#{ID}|\d+|->|=>|:=|[∃∀→∧ℚℝ():,=<>≤≥+\-*\/^]/
    PREC = { "∧" => 1, "=" => 2, "<" => 2, "≤" => 2, ">" => 2, "≥" => 2, "+" => 3, "-" => 3, "*" => 4, "/" => 4 }.freeze

    def initialize(defs, block)
      @defs = defs
      @block = block
      @locals = {}
      @deps = Set.new
      @exists = []
      @serial = 0
    end

    def tokenize(text)
      # Satori treats spaced unary minus as an argument and can lex a/b as
      # a single rational. Fail closed where spacing could change the parse.
      if text.match?(/[a-zA-Z0-9_)]\s+-(?=[a-zA-Z0-9(])/)
        raise Unsupported, "parenthesize ambiguous subtraction or fraction"
      end
      s = StringScanner.new(text)
      @tokens = []
      until s.eos?
        spaced = s.skip(/\s+/)
        tight = !spaced && %w[^ / *].include?(@tokens.last)
        token = s.scan(TOKEN)
        raise Unsupported, "unrecognized syntax near #{s.peek(25).inspect}" unless token
        if !tight && token.match?(/\A\d+\z/) && (den = s.check(%r{/\d+(?![\d^/.])})) && den[1..].to_i.positive?
          token += s.scan(%r{/\d+})
        end
        @tokens << token
      end
      @pos = 0
    end

    def peek = @tokens[@pos]

    def pop
      value = peek
      raise Unsupported, "unexpected end" unless value
      @pos += 1
      value
    end

    def eat(token)
      return false unless peek == token
      pop
    end

    def expect(token)
      raise Unsupported, "expected #{token.inspect}, got #{peek.inspect}" unless eat(token)
    end

    def done
      raise Unsupported, "unexpected token #{peek.inspect}" if peek
    end

    def identifier
      name = pop
      raise Unsupported, "invalid identifier #{name}" unless /\A#{ID}\z/.match?(name)
      name
    end

    def names
      group = [identifier]
      group << identifier until eat(":")
      raise Unsupported, "invalid binders" if group.uniq != group || group.any? { |v| v.include?(".") }
      group
    end

    def bind(name, arity)
      @serial += 1
      @locals[name] = ["v#{@serial}", arity]
      @locals[name].first
    end

    def scalar
      expect(@field)
      @type
    end

    def atom(argument: false)
      if eat("(")
        result = expression
        expect(")")
        return "(#{result})"
      end
      return "(#{pop} : #{@type})" if peek&.match?(/\A\d+\z/)
      if peek&.match?(%r{\A\d+/\d+\z})
        n, d = pop.split("/")
        return "((#{n} : #{@type}) / (#{d} : #{@type}))"
      end

      name = identifier
      term, arity = @locals[name]
      unless term
        d = @defs[name]
        raise Unsupported, "unknown scalar or function #{name}" unless d && @field == d.field
        @deps.merge(d.dependencies).add(d.name)
        term = d.field == "ℝ" ? "(#{d.name} (K := K))" : d.name
        arity = d.arity
      end
      return term if arity.zero?
      raise Unsupported, "parenthesize function arguments" if argument
      args = Array.new(arity) { atom(argument: true) }
      "(#{term} #{args.join(' ')})"
    end

    def unary
      return "(-#{unary})" if eat("-")
      term = atom
      if eat("^")
        power = pop
        raise Unsupported, "expected a natural literal exponent" unless /\A\d+\z/.match?(power)
        term = "(#{term} ^ #{power})"
      end
      term
    end

    def expression(min = 1)
      if %w[∀ ∃].include?(peek)
        quantifier = pop
        vars = names
        old = @locals.dup
        types = [scalar]
        types << scalar while eat("→")
        expect(",")
        bound = vars.map { |v| bind(v, types.length - 1) }
        @exists.concat([types.length - 1] * vars.size) if quantifier == "∃"
        body = expression
        @locals = old
        return "(#{quantifier} #{bound.join(' ')} : #{types.join(' → ')}, #{body})"
      end
      lhs = unary
      while (prec = PREC[peek]) && prec >= min
        op = pop
        if prec == 2 && op != "=" && @field != "ℚ"
          raise Unsupported, "ordered comparisons require rational scalars"
        end
        if op == "/" && !peek&.match?(/\A[1-9]\d*\z/)
          raise Unsupported, "expected a positive literal denominator"
        end
        rhs = expression(op == "∧" ? prec : prec + 1)
        lhs = "(#{lhs} #{op} #{rhs})"
      end
      lhs
    end

    def witnesses
      return [] if @block.witnesses.empty?
      tokenize(@block.witnesses.join(", "))
      values = @exists.map.with_index do |arity, i|
        expect(",") if i.positive?
        if arity.zero?
          expression
        else
          expect("fun")
          old = @locals.dup
          vars = Array.new(arity) { identifier }
          raise Unsupported, "duplicate witness argument" unless vars == vars.uniq
          args = vars.map { |v| bind(v, 0) }
          expect("=>")
          body = expression
          @locals = old
          "(fun #{args.join(' ')} => #{body})"
        end
      end
      done
      values
    end

    def parse
      tokenize(@block.header)
      kind = pop == "->" ? :def : :theorem
      source_name = identifier
      # A component without binders (e.g. an associator witness) inherits
      # its field from referenced definitions.
      fields = @tokens.filter_map { |t| %w[ℝ ℚ].include?(t) ? t : @defs[t]&.field }.uniq
      raise Unsupported, "expected one scalar field" unless fields.size == 1
      @field = fields.first
      @type = @field == "ℚ" ? "Rat" : "K"
      name = "s_" + source_name.gsub("_", "__").gsub(".", "_d")
      binders = []
      if @field == "ℝ"
        binders << "{K : Type} [Field K]"
        binders << "[IsCharP K 0]" if kind == :theorem
      end
      arity = 0
      while eat("(")
        group = names
        if peek == @field
          scalar
          arity += group.size
          binders << "(#{group.map { |v| bind(v, 0) }.join(' ')} : #{@type})"
        else
          raise Unsupported, "expected theorem hypothesis" unless kind == :theorem && group.size == 1
          binders << "(h#{binders.size} : #{expression})"
        end
        expect(")")
      end
      expect(":")
      prefix = "#{kind} #{name} #{binders.join(' ')} : "
      if kind == :def
        scalar
        expect(":=")
        prefix << "#{@type} := "
      end
      code = prefix + expression
      done
      values = witnesses
      Decl.new(name, kind, @field, arity, code, @deps.to_a, @exists, values)
    rescue Unsupported => e
      raise Unsupported, "#{source_name}: #{e.message}"
    end
  end

  class FileProof
    PREAMBLE = <<~LEAN
      import Lean
      open Lean.Grind
      set_option autoImplicit false
      set_option linter.unusedSimpArgs false
      set_option linter.unusedVariables false
      set_option maxHeartbeats 4000000
      namespace SatoriCheck
    LEAN
    attr_reader :decls

    def initialize(source, against: nil)
      blocks = SatoriLean.blocks(source)
      if against
        original = SatoriLean.blocks(against).map(&:header)
        raise Unsupported, "different problem statement" unless blocks.map(&:header) == original
      end
      defs = {}
      @decls = {}
      blocks.each do |block|
        name = block.header.split[1].delete_suffix(":")
        raise Unsupported, "duplicate declaration #{name}" if @decls.key?(name)
        decl = Parser.new(defs, block).parse
        @decls[name] = decl
        defs[name] = decl if decl.kind == :def
      end
      raise Unsupported, "no theorem to verify" if theorems.empty?
    end

    def theorems
      @decls.values.select { |d| d.kind == :theorem }
    end

    def render
      lines = [PREAMBLE]
      @decls.each do |name, d|
        lines << "-- #{name} (#{d.field})"
        if d.kind == :def
          lines << d.code
          next
        end
        lines << d.code + " := by"
        tactic = yield(d) if block_given?
        if tactic
          lines << tactic
        else
          raise Unsupported, "missing witnesses for #{name}" if d.witnesses.size != d.exists.size
          lines << "  refine ⟨#{d.witnesses.join(', ')}, ?_⟩" unless d.witnesses.empty?
          simplify = d.dependencies.empty? ? "" : "simp only [#{d.dependencies.join(', ')}] at * <;> "
          lines << "  #{simplify}grind"
        end
        lines << "#print axioms #{d.name}"
      end
      (lines << "end SatoriCheck").join("\n") + "\n"
    end
  end
end
