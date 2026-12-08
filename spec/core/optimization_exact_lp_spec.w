# Exact rational linear programming (core/optimization/exact_lp.w).
#   bin/tungsten run spec/core/optimization_exact_lp_spec.w

use core/optimization/exact_lp

-> lp_check(name, condition)
  raise "FAIL " + name if !condition
  << "PASS " + name

-> qq(p, q)
  Rational.new(p, q)

# A small program with a unique vertex optimum: max x + y, x + 2y ≤ 4, 3x + y ≤ 6 → (8/5, 6/5), value 14/5, dual (2/5, 1/5).
r = ExactLP.maximize([1, 1], [[1, 2], [3, 1]], [4, 6])
lp_check("vertex.status", r[:status] == :optimal)
lp_check("vertex.value", r[:value] == qq(14, 5))
lp_check("vertex.x", r[:x][0] == qq(8, 5) && r[:x][1] == qq(6, 5))
lp_check("vertex.dual", r[:y][0] == qq(2, 5) && r[:y][1] == qq(1, 5))
lp_check("vertex.certified", r[:certified])
lp_check("certify.rejects_wrong_dual", !ExactLP.certify([1, 1], [[1, 2], [3, 1]], [4, 6], r[:x], [qq(1, 5), qq(2, 5)]))
lp_check("certify.rejects_infeasible_x", !ExactLP.certify([1, 1], [[1, 2], [3, 1]], [4, 6], [qq(2, 1), qq(2, 1)], r[:y]))

# Phase 1 (a negative right-hand side): max −x with x ≥ 2.
r = ExactLP.maximize([-1], [[-1]], [-2])
lp_check("phase1.status", r[:status] == :optimal)
lp_check("phase1.value", r[:value] == qq(-2, 1) && r[:x][0] == qq(2, 1))
lp_check("phase1.certified", r[:certified])

# Infeasible and unbounded programs.
lp_check("infeasible", ExactLP.maximize([1], [[1]], [-1])[:status] == :infeasible)
lp_check("infeasible.pair", ExactLP.maximize([1, 0], [[1, 1], [-1, -1]], [1, -2])[:status] == :infeasible)
lp_check("unbounded", ExactLP.maximize([1, 1], [[1, -1]], [1])[:status] == :unbounded)

# Beale's example, on which Dantzig's rule cycles; Bland's rule reaches the optimum 5/4 at x = (1, 0, 1, 0).
r = ExactLP.maximize([qq(3, 4), -20, qq(1, 2), -6],
                     [[qq(1, 4), -8, -1, 9], [qq(1, 2), -12, qq(-1, 2), 3], [0, 0, 1, 0]], [0, 0, 1])
lp_check("beale.status", r[:status] == :optimal)
lp_check("beale.value", r[:value] == qq(5, 4))
lp_check("beale.certified", r[:certified])

# An exponent-bookkeeping program (strict inequalities entered as non-strict; the optimum is their supremum):
# variables d, qQ, mH, mJ, mG, mb, mK, mU, a, cw, t0 and twelve constraints of a wave-packet construction; sup d = 1/37,
# with the dual multipliers (3, 8, 7, 3, 2, 1, 3, 2, 4, 2, 1) that combine them into 37d ≤ 1.
c = [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
a = [[2, -1, 0, 0, 0, 0, 0, 0, 0, 0, 0],
     [3, 0, -1, 0, 0, 0, 0, 0, 0, 0, 0],
     [1, 0, 0, -1, 0, 0, 0, 0, 0, 0, 0],
     [0, 0, 0, 1, -1, 0, 0, 0, 0, 0, 0],
     [0, 0, 1, 0, 0, 1, 0, -1, 0, 0, 0],
     [0, 0, 0, 1, 0, -2, 1, 0, 0, 0, 0],
     [0, 0, 2, 1, 0, 0, -1, 0, 0, 0, 0],
     [0, 0, 0, 0, 0, 0, 1, -1, 0, 0, 0],
     [0, 0, 0, 0, 0, 0, 0, 1, -1, 0, 0],
     [0, 1, 0, 0, 1, 0, 0, 0, 1, -1, 0],
     [0, 1, 0, 0, 1, 0, 0, 0, 2, 2, 1]]
b = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
r = ExactLP.maximize(c, a, b)
lp_check("exponents.value", r[:value] == qq(1, 37))
lp_check("exponents.certified", r[:certified])
lp_check("exponents.dual", r[:y][0] == qq(3, 37) && r[:y][1] == qq(8, 37) && r[:y][10] == qq(1, 37))
