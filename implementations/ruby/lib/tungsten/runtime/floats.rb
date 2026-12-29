# frozen_string_literal: true

module Tungsten
  module Runtime
    # Floats as text and as integers, in the way of the compiled runtime.
    module Floats
      # Whole numbers up to here are printed with all their digits.
      PLAIN_LIMIT = 9e18

      module_function

      # The shortest digits that read back as the same number.
      def text(value)
        return "nan" if value.nan?
        return value.positive? ? "inf" : "-inf" if value.infinite?
        return "-0" if value.zero? && (1 / value).negative?
        return value.to_i.to_s if value.abs <= PLAIN_LIMIT && value % 1 == 0

        value.to_s.sub(".0e", "e")
      end

      # A Float or Decimal without its fraction, with every digit.
      def to_i(value)
        finite!(value).to_i
      end

      # The nearest integer; a half goes away from zero. With a number of
      # digits it stays a number of its kind.
      def round(value, digits = nil)
        return finite!(value).round if digits.nil? || digits.zero? || (digits.negative? && value.is_a?(::BigDecimal))
        return value.round(digits) if value.is_a?(::BigDecimal)

        scale = 10.0**digits
        scaled = value * scale
        (scaled.finite? ? scaled.round.to_f : scaled) / scale
      end

      # A machine integer stops at its limits and has no NaN.
      def to_machine_integer(value, type)
        return 0 if value.nan?

        bits = type.end_with?("128") ? 128 : 64
        limits = %w[u64 u128].include?(type) ? [ 0, 2**bits - 1 ] : [ -(2**(bits - 1)), 2**(bits - 1) - 1 ]
        return value.positive? ? limits.last : limits.first if value.infinite?

        value.to_i.clamp(*limits)
      end

      def finite!(value)
        value.finite? ? value : raise(::RangeError, "cannot convert #{value} to an integer")
      end
    end
  end
end
