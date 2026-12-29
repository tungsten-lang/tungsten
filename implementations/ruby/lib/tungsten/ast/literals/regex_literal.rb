module Tungsten::AST
  class RegexLiteral < Value
    attr_reader :pattern, :options

    def initialize(pattern, options = "")
      @pattern = pattern.to_s
      @options = options.to_s
      @value = Tungsten::Regex.new(@pattern, @options)
    end

    def eval_in(_interp)
      @value
    end
  end
end
