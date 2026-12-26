# tungsten-json: JSON.parse with Float fractions.
#
# Conforms to the JSON contract in core/json.w and parses with core's own
# loop, so the accepted grammar and the errors are the same by construction.
# The one thing it changes is the value of a short fraction: core makes `0.25`
# an exact Decimal, this bit makes it a Float, which takes a fraction of the
# time and is what most numeric code wants.
#
# This file used to walk the offsets of the SIMD classifier
# (runtime/json_simd.c). A strict parse has to look at every byte between two
# structural characters anyway, so the classifier's pass was extra work: core's
# loop with Float fractions is as fast on every document measured. The
# classifier still backs the lexers in this bit.

use core/json

+ JSON
  # The caller passes at most 14 digits, 6 of them after the point, so both
  # operands are exact Floats and the one division rounds correctly.
  -> .short_fraction_b(mantissa_in, frac_digits_in, neg)
    mantissa = mantissa_in ## i64
    frac_digits = frac_digits_in ## i64
    scale = 1 ## i64
    while frac_digits > 0
      scale *= 10
      frac_digits -= 1
    scale = 0 - scale if neg  # not the mantissa: -0.0 keeps its sign
    mantissa.to_f / scale.to_f
