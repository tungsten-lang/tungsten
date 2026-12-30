# Algebra, Lie Representations, Weyl Characters & FLT (`import algebra.*`)

Optional prelude modules for Lie algebras, highest-weight modules, Weyl characters, Laurent polynomials, and Fermat/shell descent theorems.

See [Prelude Index](../PRELUDE.md) for directory counts and axiom totals.

* `import polynomial_union_decision` decides whether f(x) ≥ 0 or
  g(x) ≥ 0 at each point of a closed interval. Coefficients are in
  ascending order. The arguments after the two lists are the depth,
  left endpoint and right endpoint.

  ```text
  import polynomial_union_decision

  #eval ic.solve_either [2,0,-1] [-2,0,1] 0 1 2
  #eval ic.solve_either [4,-3] [-5,3] 0 1 2
  #eval ic.solve_either [4,-3] [-5,3] 1 1 2
  ```

  The first answer is `ic_yes` even though the signs switch at √2.
  The next two are `ic_more` and `ic_no 3/2`. At 3/2 both polynomials
  are negative. Use `ic.either_yes` and `ic.either_no` to turn answers
  into theorems. [`ic.solve_either_complete`](../../prelude/polynomial_union_decision.sat)
  proves eventual termination with increasing depth for l ≤ h.
* `import polyline` constructs a piecewise-affine function from its knots,
  slopes and starting value. Given ordered knots, bare `auto` finds the
  increment inside a piece and recovers prescribed values at the knots from
  their successive differences. `polyline.increment_le` bounds the change
  between arbitrary covered times using only slopes on pieces whose interiors
  meet the open interval. Repeated knots contribute zero.
  [Examples](../../spec/polyline.sat)
* `import polyline_curve` gives one function `polyline.curve t m v` for an
  infinite sequence of ordered knots. A proof of `x ≤ t n` lets `auto`
  identify its value at `x` with the finite prefix ending at knot `n`.
  `polyline.curve_increment_le` bounds its change on any covered interval.
  [Examples](../../spec/polyline_curve.sat)
* `import poly`: Laurent polynomials as `(exponent, coefficient)` lists; `poly_at1 poly_at_neg1
  poly_d1 poly_d2 poly_d3 poly_mirror poly_neg_var poly_within`. Conditions on knot polynomials and generating
  functions then close by `decide` (e.g. the purely-cosmetic-surgery sieve in `~/math/openai/families/306-cosmetic-surgery`).
* `import fermat_descent`: arbitrary-exponent coprime power factorization (`nat.coprime_mul_eq_pow` via `padic`),
  primitive Pythagorean parameterization (`pythagorean.primitive_param`), Fermat's infinite-descent proof of
  `flt.exp_four_sq` / `flt.exp_four`, and prime exponent reduction `flt.reduce_to_three_and_primes_ge_5` (0 custom axioms).
* `import hurwitz_quaternion`: definite quaternion algebra $B_{2,\infty}$ and maximal Hurwitz order $\mathcal{O}_{\mathrm{Hur}}$
  in $\mathbb{Z}$-basis $\{\rho, i, j, k\}$, Euler norm multiplicativity, $\frac{1}{2}$-Euclidean division
  (`hurwitz.left_euclidean_div`), left-ideal principality $\#\mathrm{Cl}(\mathcal{O}_{\mathrm{Hur}}) = 1$
  (`hurwitz.left_ideal_principal`), 24-unit classification, Eichler mass $\frac{1}{12}$, and 0D cusp-form vanishing
  `hurwitz.cusp_forms_level2_zero` (0 custom axioms).
* `import eisenstein`: Eisenstein integers $\mathbb{Z}[\omega]$ with hexagonal $A_2 = \mathbb{Z}^3/\mathbb{Z}(1,1,1)$
  shell quotient (`eis.shell_A2_quotient`), $\frac{3}{4}$-Euclidean division (`eis.euclidean_div`), Bézout GCD,
  unique cube factorization (`eis.coprime_three_eq_unit_cube`), Gauss $\lambda = 1 - \omega$ infinite descent
  (`eis.gauss_lambda_descent`), `flt.exp_three`, and `flt.reduce_to_primes_ge_5` (0 custom axioms).
* `import dirichlet_five`: golden integers $\mathbb{Z}[\phi]$ ($\phi^2 - \phi - 1 = 0$), sharp $\frac{5}{16}$-Euclidean
  division (`gi5.euclidean_div`), Bézout GCD, Pell mod-5 unit fifth-power characterization (`gi5.unit_fifth_of_mod5`),
  Dirichlet–Legendre 1825 infinite descent (`dirichlet.quartic_fifth_descent`), all-case `flt.exp_five`, and all-exponent
  reduction `flt.reduce_to_primes_ge_7` (0 custom axioms).
* `import frey_elliptic`: bundled `WeierstrassCurve` invariants & coordinate-change minimality (`wc.minimal_of_semistable`),
  hexagonal $A_2$ cubic-shell resolvent bridge (`frey.shell_A2_invariants_bridge`: $N(\pi(A,B,C)) = 3c_4(E)$ and
  $2304\Delta(E) = (A^3+B^3+C^3)^2$), prime-by-prime global semistability of the Frey–Hellegouarch curve
  (`frey.globally_semistable`), mod-2 non-split tangent cone & non-split Tamagawa $p$-torsion obstructions
  (`frey.mod2_nonsplit_tangent_cone`, `frey.nonsplit_odd_or_two_kills_p`, `frey.serre_minimal_level2_valuations`),
  elementary $\le 2\ell + 1$ point-count elimination of Mazur across all of Case I and all $3 \nmid abc$ triples
  (`frey.case1_irreducible_zero_mazur`, `frey.irreducible_of_three_ndvd`, `frey.good_odd_prime_ge_2p`), norm-Euclidean
  $\mathbb{Z}[i], \mathbb{Z}[\sqrt{-2}], \mathbb{Z}[\sqrt{2}]$ and mod-2 $\mathrm{GL}_2(\mathbb{F}_2) \simeq S_3$
  non-existence unramified outside $\{2, \infty\}$ (`mod2_level2.no_s3_unramified_outside_2`), and Kummer's diagonal-shell
  Case-I congruence elimination (`kummer.shell_case1_contradiction`, 0 custom axioms).
* `import coupled_shells`: coupled three-orientation $n$-sided shell rigidity for primitive Fermat triples: automatic
  2-adic Hellegouarch–Frey normalization (`cshell.primitive_frey_normalization`: $a^p = 4u+1$, $c^p = 16v$ with $v$ even,
  $\gcd(c_4, \Delta) = 1$), coupled Case-II $p^2$-divisibility (`cshell.case2_coupled_p_sq_dvd`: $p \mid z \implies p^2 \mid z \land p^2 \mid (x+y)$
  for all odd primes $p \ge 3$), general Wendt auxiliary-prime Case-I obstruction (`cshell.wendt_aux_prime_case1`) and
  complete `0`-custom-axiom Case-I FLT across all 28 odd primes $3 \le p \le 109$ including irregular primes
  $37, 59, 67, 101, 103$ (`cshell.first_case_all_primes_le_109`), and the Cauchy–Lamé–Lebesgue degree-7 coupled Case-II
  Hensel smoothness barrier (`cshell.case2_coupled_hensel_barrier`, 0 custom axioms).
* `import kubert_torsion`: Kleinian integers $\mathbb{Z}\left[\frac{1+\sqrt{-7}}{2}\right]$ with unit group $\{\pm 1\}$
  (`klein7.units_pm1`) and constructive $\frac{11}{16}$-Euclidean division (`klein7.euclidean_div`), 2-step integer
  infinite descent on both odd/even quartic covers (`kubert.x1_14_odd_quartic_descent`, `kubert.x1_14_even_quartic_unique`),
  and complete rational-point classification of the modular curve $X_1(14)$ (`14a4`: $y^2 + xy + y = x^3 - x$,
  `kubert.x1_14_affine_points_all_cusps`), proving $Y_1(14)(\mathbb{Q}) = \emptyset$ and eliminating Mazur 1977/1978
  at $p = 7$ (0 custom axioms).
* `import shell_seven`: pure-$\mathbb{Z}$ coupled 7-sided shell proof of all-case $\mathrm{FLT}(7)$
  (`shell7.lame_to_E49_identity`, `shell7.no_Q1`, `shell7.E49_no_nonzero_rational_point`, `flt.exp_seven` via
  2-isogeny infinite descent on $\mathcal{S}_7 \cong X_0(49) = 49a1$ — zero cyclotomic fields, zero Mazur, zero
  modularity) and all-exponent reduction `flt.reduce_to_primes_ge_11`; coupled degree-3 Case I (`shell7.coupled_deg3_case1`),
  single-shell $p = 7$ Gram-eigenvalue Mordell identity (`shell7.gram_eigenvalue_mordell_identity`:
  $28 f_4^3 - p_6^2 = 27 Q_7^2$) and prime-to-7 Bézout semistability (`shell7.gram_f4_coprime_Q7_away_from_7`),
  coupled degree-11 quotient identity (`shell7.coupled_deg11_identity`), genus-1 uniqueness of $\mathcal{S}_p = F_p / S_3$
  at $p = 7$ (`shell7.genus_Sp_eq_one_iff_seven`), and lower-stratum power deficit law (`shell7.lower_power_deficit`,
  0 custom axioms).
* `import shell_thirteen`: nearby shell roads (31 theorems, 0 custom axioms): universal all-$a$ cyclic-shell identity
  (`shell13.cyclic_shell_identity`: $u^a v + v^a w + w^a u = (xyz)^a (x^{a^2-a+1} + y^{a^2-a+1} + z^{a^2-a+1})$)
  unifying $H_3 / A_3 \cong X_0(49)$ ($p = 7$) and $Q_{13} = H_4 / A_3$ ($p = 13$); complete zero-cyclotomic reduction
  of all-case $\mathrm{FLT}(13)$ to affine $s \ne 0$ points on the minimal genus-2 curve $Q_{13}$ ($\Delta_{\min} = 13^3$,
  `shell13.flt13_implies_Q13_nonzero_s`, including all three degenerate edge cases `no_e1_zero`, `no_s_eq_one`,
  `no_s_eq_zero`, plus `Q13_no_rational_weierstrass_root` and `Q13_mod2_only_even_or_infty`); closed-form rational
  Gram Frey curve $E^+_{R,L}$ and $D = -4$ twist (`shell13.gram_curve_p7_invariants`,
  `shell13.gram_curve_p7_semistable_away_14`); and exact Frey split-reduction $c_6$ character congruences plus
  Zero-Mazur mod-8 irreducibility (`shell13.frey_split_char_mod_odd_prime`, `shell13.frey_pm3_mod8_forces_u_odd`,
  `shell13.split_at_2_forces_odd_pm1_mod8`).
  [Spec](../../spec/flt_prelude_spec.sat) · [Shorter FLT Route](../../examples/flt_shorter_route.sat)
