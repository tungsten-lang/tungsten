module Tungsten::AST
  class Float < Value
    def initialize(value)
      @value = value.to_s.delete("~").tr("−", "-").to_f
    end

    def eval_in(_interp)
      @value
    end
  end
end
