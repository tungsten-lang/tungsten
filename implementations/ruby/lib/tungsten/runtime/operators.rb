# frozen_string_literal: true

module Tungsten
  module Runtime
    # The arithmetic operators on built-in values, as w_add, w_sub, w_mul, w_div,
    # w_mod and w_neg in core/runtime/bigint_rt.w have them. An array works
    # element by element with a number, a text repeats, a range steps, and what
    # has no meaning is a TypeError that names both operands.
    module Operators
      OPERAND_ERRORS = {
        :- => "cannot subtract %<right>s from %<left>s",
        :* => "cannot multiply %<left>s by %<right>s",
        :/ => "cannot divide %<left>s by %<right>s",
        :% => "cannot take the remainder of %<left>s by %<right>s",
        :<< => "cannot shift %<left>s by %<right>s",
        :>> => "cannot shift %<left>s by %<right>s"
      }.freeze

      BITWISE_OPERATORS = %i[& | ^].freeze

      # A class without `<<` or `>>` of its own answers through `+` or `-`.
      SHIFT_FALLBACKS = { "<<" => "+", ">>" => "-" }.freeze

      # `a < b` as `b > a`.
      MIRRORED = { :< => :>, :<= => :>=, :> => :<, :>= => :<= }.freeze

      # A character added to a text is text.
      def plus(left, right)
        return object_operator(right, :+, left) if right.is_a?(WObject) && !left.is_a?(::String)
        return each_element(left, :+, right) if left.is_a?(::Array) && !right.is_a?(::Array)

        right = right.to_s if right.is_a?(CharValue) && left.is_a?(::String)
        left + right
      end

      def minus(left, right)
        raise ::TypeError if right.is_a?(::String) || (right.is_a?(CharValue) && !left.is_a?(CharValue))

        left.is_a?(::Array) ? each_element(left, :-, right) : left - right
      end

      def times(left, right)
        if left.is_a?(::Numeric) && right.is_a?(WObject) && object_operator_method(right, "left_multiply")
          return object_operator(right, :left_multiply, left)
        end

        case left
        when ::Array then each_element(left, :*, right)
        when ::String, ::Symbol, CharValue then repeat_text(left, right)
        else
          raise ::TypeError if right.is_a?(CharValue)

          left * right
        end
      end

      # `&`, `|` and `^` are for integers and sets.
      def bitwise(left, operator, right)
        raise ::TypeError if left.nil? || left == true || left == false || left.is_a?(::Array)

        left.public_send(operator, right)
      end

      # `text << value` appends to the text, other values shift or push.
      def shift_left(left, right)
        return text_append(left, right) if left.is_a?(::String)
        raise ::TypeError if left.is_a?(::Integer) && !right.is_a?(::Integer)

        left << right
      end

      def shift_right(left, right)
        raise ::TypeError if left.is_a?(::Integer) && !right.is_a?(::Integer)

        left >> right
      end

      # `<`, `<=`, `>` and `>=` by `<=>`, also of an object on the right. Values
      # without an order, such as a number and a text, give false.
      def compare(left, operator, right, node = nil)
        case left
        when WObject then compare_object(left, operator, right, node)
        when ::Comparable, ::Array, Literal
          return in_order?(object_order(right, left, node), MIRRORED[operator]) if right.is_a?(WObject)
          return false if right.is_a?(CharValue) && left.is_a?(::Numeric) && !left.is_a?(::Integer)

          in_order?(left <=> right, operator)
        else false
        end
      end

      def negate(value, node)
        return -value if value.is_a?(::Numeric)
        raise undefined_operator("-@", value, node) if value.is_a?(WObject) || value.is_a?(Regex)
        raise ::NoMethodError if value.is_a?(::String)

        -value
      rescue ::NoMethodError
        raise typed_runtime_error("TypeError", "cannot negate #{type_label(value)}", node: node)
      end

      # `object op other` in the object's class. Nil if it has no such method.
      def object_operator_method(object, name)
        object.w_class.lookup_method(name, argc: 1) ||
          (SHIFT_FALLBACKS.key?(name) && object.w_class.lookup_method(SHIFT_FALLBACKS[name], argc: 1)) || nil
      end

      def object_operator(object, operator, other, node = nil)
        method = object_operator_method(object, operator.to_s) || raise(undefined_operator(operator.to_s, object, node))
        call_w_method(object, method, [ other ], call_node: node)
      end

      # `left op right` failed inside Ruby: name the operands by their Tungsten types.
      def operator_error(error, operator, left, right, node)
        return runtime_error_from_exception(error, node: node) if error.is_a?(::ZeroDivisionError)
        return runtime_error_from_exception(error, node: node) if domain_value?(left) && domain_value?(right)
        return undefined_operator(operator.to_s, left, node) if left.is_a?(Regex)
        return build_runtime_error("expected numeric type", node: node) if operator == :**
        if BITWISE_OPERATORS.include?(operator)
          return build_runtime_error("bitwise operation requires integer arguments", node: node)
        end

        names = { left: type_label(left), right: type_label(right) }
        message = operator == :+ ? addition_error(left, right) : OPERAND_ERRORS[operator]
        return runtime_error_from_exception(error, node: node) unless message

        typed_runtime_error("TypeError", format(message, names), node: node)
      end

      # Units that do not go together say so themselves. A plain operand that has
      # no place there is a TypeError, as between any other values.
      def dimension_error(error, operator, left, right, node)
        return place_error(error, node) if operator == :| # a conversion

        plain = [ left, right ].reject { |value| domain_value?(value) }
        plain.reject! { |value| value.is_a?(::Numeric) } unless %i[+ -].include?(operator)
        plain.empty? ? place_error(error, node) : operator_error(error, operator, left, right, node)
      end

      private

      def compare_object(object, operator, other, node)
        return object_operator(object, operator, other, node) if object_operator_method(object, operator.to_s)

        in_order?(object_order(object, other, node), operator)
      end

      def object_order(object, other, node)
        method = object_operator_method(object, "<=>")
        call_w_method(object, method, [ other ], call_node: node) if method
      end

      def in_order?(order, operator)
        order.is_a?(::Integer) && order.public_send(operator, 0)
      end

      def each_element(list, operator, right)
        raise ::TypeError unless right.is_a?(::Integer) || right.is_a?(::Float) || right.is_a?(::BigDecimal)

        list.map do |value|
          value.is_a?(WObject) ? object_operator(value, operator, right) : arithmetic(value, operator, right)
        end
      end

      def repeat_text(text, count)
        raise ::TypeError unless count.is_a?(::Integer) && count.bit_length < 48 # no BigInt
        raise typed_runtime_error("ArgumentError", "repeat count must be non-negative") if count.negative?

        text.to_s * count
      end

      # `(1..9) / 2`: every second value.
      def range_steps(range, step)
        raise ::TypeError unless step.is_a?(::Integer) && step.bit_length < 48

        runtime_error("range step must be positive") unless step.positive?
        range.step(step).to_a
      end

      def addition_error(left, right)
        if left.is_a?(::String) then "no implicit conversion of %<right>s into String"
        elsif right.is_a?(::String) then "String can't be coerced into %<left>s"
        else "cannot add %<left>s and %<right>s"
        end
      end

      def undefined_operator(name, receiver, node)
        name = SHIFT_FALLBACKS.fetch(name, name)
        typed_runtime_error("NoMethodError", "undefined method '#{name}' for #{type_label(receiver)}", node: node)
      end

      # Values with a unit say themselves why two of them do not go together.
      def domain_value?(value)
        case value
        when Quantity, Currency, Percentage, Duration, Tungsten::Date, Tungsten::DateTime, Tungsten::Time then true
        else false
        end
      end
    end
  end
end
